import { readFile } from "node:fs/promises";
import { resolve } from "node:path";
import {
  AgentError,
  AgentOrchestrator,
  PROVIDER_PRESETS,
  createOpenAiCompatibleTransport,
  createReplayTransport,
  redactSecrets,
  toAgentError,
  type ProviderId,
  type ReplayStep,
  type ToolMode,
} from "@wasmoffice/agent-core";
import { runDeckCommand, type ParsedDeckFlags } from "./cli-deck.js";
import { createDocumentRuntime } from "./document-runtime.js";
import { McpServer } from "./mcp-server.js";
import { loadSkillsFromDirectory } from "./skills-fs.js";
import { WorkspaceGuard } from "./workspace.js";

export interface CliIo {
  readonly stdin?: NodeJS.ReadableStream | undefined;
  readonly stdout?: NodeJS.WritableStream | undefined;
  readonly stderr?: NodeJS.WritableStream | undefined;
  readonly env?: Readonly<Record<string, string | undefined>> | undefined;
  readonly cwd?: string | undefined;
}

const USAGE = `\
wasmoffice-agent — local MCP server, CLI, and deck workflow runner

USAGE:
  wasmoffice-agent tools [--mode compact|full] [--allow-writes] [--allow-screenshots] [--workspace <dir>] [--doc <path>] [--json]
  wasmoffice-agent skills [--skills-dir <dir>] [--get <name>] [--json]
  wasmoffice-agent mcp [--workspace <dir>] [--doc <path>...] [--allow-writes] [--allow-screenshots] [--mode compact|full] [--skills-dir <dir>]
  wasmoffice-agent deck build --spec <file> --out <pptx> [--style <preset|file>] [--outline <file>] [--render-dir <dir>] [--scale <n>] [--font-pack <dir>] [--json]
  wasmoffice-agent deck start --style <preset|file> --outline <file> --state <state.json> [--json]
  wasmoffice-agent deck page --state <state.json> --index <n> (--spec <file> | --svg <file>) [--json]
  wasmoffice-agent deck commit --state <state.json> --out <pptx> [--render-dir <dir>] [--json]
  wasmoffice-agent deck replace --state <state.json> --index <n> (--spec <file> | --svg <file>) --out <pptx> [--json]
  wasmoffice-agent deck audit --state <state.json> [--json]
  wasmoffice-agent deck render --input <pptx> --out-dir <dir> [--scale <n>] [--font-pack <dir>] [--json]
  wasmoffice-agent chat --prompt <text> [--provider deepseek|openai|custom] [--model <id>] [--base-url <url>] [--api-key-env <name>] [--mock-script <file>] [--workspace <dir>] [--doc <path>] [--allow-writes] [--max-turns <n>] [--skills-dir <dir>] [--skill <name>] [--json]
`;

const BOOLEAN_FLAGS: ReadonlySet<string> = new Set([
  "allow-writes",
  "allow-screenshots",
  "json",
  "debug",
  "help",
]);

function parseFlags(
  args: readonly string[],
  allowedValueFlags: ReadonlySet<string>,
  allowedBoolFlags: ReadonlySet<string>,
): ParsedDeckFlags {
  const flags = new Map<string, string[]>();
  const booleans = new Set<string>();
  for (let i = 0; i < args.length; i += 1) {
    const token = args[i] ?? "";
    if (!token.startsWith("--")) {
      throw new AgentError(
        "INVALID_INPUT",
        `Unexpected positional argument: "${token}"`,
      );
    }
    const eqIdx = token.indexOf("=");
    const name = eqIdx >= 0 ? token.slice(2, eqIdx) : token.slice(2);
    const inlineVal = eqIdx >= 0 ? token.slice(eqIdx + 1) : undefined;

    if (allowedBoolFlags.has(name)) {
      if (inlineVal !== undefined) {
        throw new AgentError(
          "INVALID_INPUT",
          `Boolean flag --${name} does not accept a value`,
        );
      }
      booleans.add(name);
      continue;
    }
    if (!allowedValueFlags.has(name)) {
      throw new AgentError("INVALID_INPUT", `Unknown flag: --${name}`);
    }
    let value: string;
    if (inlineVal !== undefined) {
      value = inlineVal;
    } else {
      i += 1;
      const next = args[i];
      if (next === undefined) {
        throw new AgentError(
          "INVALID_INPUT",
          `Flag --${name} requires a value`,
        );
      }
      value = next;
    }
    const list = flags.get(name);
    if (list) {
      list.push(value);
    } else {
      flags.set(name, [value]);
    }
  }
  return { flags, booleans };
}

function getOne(parsed: ParsedDeckFlags, name: string): string | undefined {
  return parsed.flags.get(name)?.[0];
}

function parseMode(raw: string | undefined): ToolMode {
  if (raw === undefined || raw === "compact") return "compact";
  if (raw === "full") return "full";
  throw new AgentError(
    "INVALID_INPUT",
    `--mode must be "compact" or "full" (got "${raw}")`,
  );
}

function writeOut(stream: NodeJS.WritableStream, text: string): void {
  stream.write(text.endsWith("\n") ? text : `${text}\n`);
}

function emitOutput(
  stream: NodeJS.WritableStream,
  data: unknown,
  asJson: boolean,
): void {
  if (asJson) {
    writeOut(stream, JSON.stringify(data));
  } else {
    writeOut(stream, JSON.stringify(data, null, 2));
  }
}

function defaultKeyEnvForProvider(provider: ProviderId): string {
  switch (provider) {
    case "deepseek":
      return "DEEPSEEK_API_KEY";
    case "openai":
      return "OPENAI_API_KEY";
    case "custom":
      return "OPENAI_API_KEY";
  }
}

/**
 * Execute the `wasmoffice-agent` CLI with injectable stdio/env/cwd for unit tests.
 */
export async function runCli(
  argv: readonly string[],
  io?: CliIo,
): Promise<number> {
  const stdin = io?.stdin ?? process.stdin;
  const stdout = io?.stdout ?? process.stdout;
  const stderr = io?.stderr ?? process.stderr;
  const env = io?.env ?? process.env;
  const cwd = io?.cwd ?? process.cwd();

  let secretToRedact: string | undefined;

  try {
    const command = argv[0];
    if (
      !command ||
      command === "help" ||
      command === "--help" ||
      command === "-h"
    ) {
      writeOut(stderr, USAGE);
      return command ? 0 : 2;
    }
    const rest = argv.slice(1);

    if (command === "tools") {
      const parsed = parseFlags(
        rest,
        new Set(["mode", "workspace", "doc", "skills-dir"]),
        BOOLEAN_FLAGS,
      );
      const workspaceDir = resolve(cwd, getOne(parsed, "workspace") ?? cwd);
      const docs = parsed.flags.get("doc");
      const allowWrites = parsed.booleans.has("allow-writes");
      const allowScreenshots = parsed.booleans.has("allow-screenshots");
      const mode = parseMode(getOne(parsed, "mode"));
      const workspace = new WorkspaceGuard({
        rootDir: workspaceDir,
        ...(docs !== undefined ? { allowedFiles: docs } : {}),
        allowWrites,
      });
      const { registry } = await loadSkillsFromDirectory({
        skillsDir: getOne(parsed, "skills-dir"),
      });
      const runtime = createDocumentRuntime({ workspace, skills: registry });
      try {
        const policy = await runtime.buildPolicy({
          allowWrites,
          allowScreenshots,
        });
        const tools = runtime.catalog.list(policy, mode);
        emitOutput(
          stdout,
          { mode, allowWrites, allowScreenshots, count: tools.length, tools },
          parsed.booleans.has("json"),
        );
        return 0;
      } finally {
        await runtime.dispose();
      }
    }

    if (command === "skills") {
      const parsed = parseFlags(
        rest,
        new Set(["skills-dir", "get"]),
        BOOLEAN_FLAGS,
      );
      const result = await loadSkillsFromDirectory({
        skillsDir: getOne(parsed, "skills-dir"),
      });
      const getName = getOne(parsed, "get");
      if (getName !== undefined) {
        const skill = result.registry.load(getName);
        emitOutput(stdout, skill, parsed.booleans.has("json"));
      } else {
        const skills = result.registry.list({ approvedOnly: true });
        emitOutput(
          stdout,
          { skillsDir: result.skillsDir, count: skills.length, skills },
          parsed.booleans.has("json"),
        );
      }
      return 0;
    }

    if (command === "mcp") {
      const parsed = parseFlags(
        rest,
        new Set(["workspace", "doc", "mode", "skills-dir", "font-pack"]),
        BOOLEAN_FLAGS,
      );
      const workspaceDir = resolve(cwd, getOne(parsed, "workspace") ?? cwd);
      const docs = parsed.flags.get("doc");
      const allowWrites = parsed.booleans.has("allow-writes");
      const allowScreenshots = parsed.booleans.has("allow-screenshots");
      const mode = parseMode(getOne(parsed, "mode"));
      const workspace = new WorkspaceGuard({
        rootDir: workspaceDir,
        ...(docs !== undefined ? { allowedFiles: docs } : {}),
        allowWrites,
      });
      const { registry } = await loadSkillsFromDirectory({
        skillsDir: getOne(parsed, "skills-dir"),
      });
      const runtime = createDocumentRuntime({
        workspace,
        skills: registry,
        fontPack: getOne(parsed, "font-pack"),
      });
      const policy = await runtime.buildPolicy({
        allowWrites,
        allowScreenshots,
      });
      const server = new McpServer({
        catalog: runtime.catalog,
        policy,
        skills: registry,
        workspace,
        mode,
        debug: parsed.booleans.has("debug"),
        errorOutput: stderr,
        onDispose: () => runtime.dispose(),
      });
      await server.serveStdio(stdin, stdout);
      return 0;
    }

    if (command === "deck") {
      const subcommand = rest[0];
      if (!subcommand) {
        throw new AgentError(
          "INVALID_INPUT",
          "Missing deck subcommand (expected build, start, page, commit, replace, audit, or render)",
        );
      }
      const parsed = parseFlags(
        rest.slice(1),
        new Set([
          "spec",
          "svg",
          "out",
          "out-dir",
          "style",
          "outline",
          "state",
          "index",
          "render-dir",
          "scale",
          "font-pack",
          "input",
        ]),
        BOOLEAN_FLAGS,
      );
      const result = await runDeckCommand(subcommand, parsed, cwd);
      emitOutput(stdout, result, parsed.booleans.has("json"));
      return 0;
    }

    if (command === "chat") {
      const parsed = parseFlags(
        rest,
        new Set([
          "prompt",
          "provider",
          "model",
          "base-url",
          "api-key-env",
          "mock-script",
          "workspace",
          "doc",
          "max-turns",
          "skills-dir",
          "skill",
          "mode",
        ]),
        BOOLEAN_FLAGS,
      );
      const prompt = getOne(parsed, "prompt");
      if (!prompt) {
        throw new AgentError("INVALID_INPUT", "chat requires --prompt <text>");
      }
      const providerRaw = getOne(parsed, "provider") ?? "deepseek";
      if (
        providerRaw !== "deepseek" &&
        providerRaw !== "openai" &&
        providerRaw !== "custom"
      ) {
        throw new AgentError(
          "INVALID_INPUT",
          `--provider must be "deepseek", "openai", or "custom" (got "${providerRaw}")`,
        );
      }
      const provider: ProviderId = providerRaw;
      const preset = PROVIDER_PRESETS[provider];
      const model =
        getOne(parsed, "model") ?? (preset.defaultModel || "deepseek-flash");
      const mockScriptPath = getOne(parsed, "mock-script");
      const workspaceDir = resolve(cwd, getOne(parsed, "workspace") ?? cwd);
      const docs = parsed.flags.get("doc");
      const allowWrites = parsed.booleans.has("allow-writes");
      const mode = parseMode(getOne(parsed, "mode"));
      const maxTurnsRaw = getOne(parsed, "max-turns");
      const maxTurns = maxTurnsRaw !== undefined ? Number(maxTurnsRaw) : 8;
      if (!Number.isInteger(maxTurns) || maxTurns <= 0) {
        throw new AgentError(
          "INVALID_INPUT",
          `--max-turns must be a positive integer (got "${maxTurnsRaw}")`,
        );
      }

      let transport;
      if (mockScriptPath !== undefined) {
        const rawScript = await readFile(resolve(cwd, mockScriptPath), "utf8");
        const steps = JSON.parse(rawScript) as readonly ReplayStep[];
        transport = createReplayTransport(steps);
      } else {
        const keyEnv =
          getOne(parsed, "api-key-env") ?? defaultKeyEnvForProvider(provider);
        const apiKey = env[keyEnv];
        if (!apiKey || apiKey.trim().length === 0) {
          throw new AgentError(
            "PROVIDER_ERROR",
            `Missing API key in environment variable ${keyEnv}`,
          );
        }
        secretToRedact = apiKey;
        const baseUrl = getOne(parsed, "base-url") ?? preset.baseUrl;
        if (!baseUrl) {
          throw new AgentError(
            "INVALID_INPUT",
            "Custom provider requires --base-url <url>",
          );
        }
        transport = createOpenAiCompatibleTransport({
          baseUrl,
          apiKey,
          model,
          supportsVision: preset.supportsVision,
        });
      }

      const workspace = new WorkspaceGuard({
        rootDir: workspaceDir,
        ...(docs !== undefined ? { allowedFiles: docs } : {}),
        allowWrites,
      });
      const { registry } = await loadSkillsFromDirectory({
        skillsDir: getOne(parsed, "skills-dir"),
      });
      const runtime = createDocumentRuntime({ workspace, skills: registry });
      try {
        const policy = await runtime.buildPolicy({ allowWrites });
        const orchestrator = new AgentOrchestrator({
          transport,
          catalog: runtime.catalog,
          policy,
          skills: registry,
          model,
          toolMode: mode,
          maxTurns,
        });
        const activeSkillIds = parsed.flags.get("skill");
        const runRes = await orchestrator.run({
          userPrompt: prompt,
          workspaceRoot: workspace.rootDir,
          ...(activeSkillIds !== undefined ? { activeSkillIds } : {}),
        });
        emitOutput(
          stdout,
          {
            text: runRes.text,
            model: runRes.model,
            turns: runRes.turns,
            stoppedReason: runRes.stoppedReason,
            claimStatus: runRes.claimStatus,
            usage: runRes.usage,
            toolRecords: runRes.toolRecords,
          },
          parsed.booleans.has("json"),
        );
        return 0;
      } finally {
        await runtime.dispose();
      }
    }

    throw new AgentError("INVALID_INPUT", `Unknown command: "${command}"`);
  } catch (cause) {
    const err = toAgentError(cause);
    const safeMsg = redactSecrets(err.message, secretToRedact);
    writeOut(stderr, JSON.stringify({ code: err.code, message: safeMsg }));
    if (err.code === "INVALID_INPUT") return 2;
    if (err.code === "FORBIDDEN") return 3;
    if (err.code === "BUDGET_EXCEEDED") return 5;
    return 1;
  }
}
