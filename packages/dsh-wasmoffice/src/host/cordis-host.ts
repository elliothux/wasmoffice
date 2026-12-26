import { pathToFileURL } from "node:url";
import {
  CORE_TOOL_DEFINITIONS,
  type ToolDefinition,
} from "@wasmoffice/agent-core";
import { WASMOFFICE_API_PREFIX } from "../live-protocol.js";
import { DEFAULT_SKILLS_DIR, loadDshSkills } from "../skills-loader.js";
import { OFFICE_ROUTE_RANK } from "../types.js";
import type {
  DshConnectionTrust,
  DshCordisContext,
  DshHostSkillProvider,
  DshHostToolDefinition,
  DshSandboxPolicyService,
  DshSessionPersistenceService,
  DshSessionProjectionsService,
  DshSessionRecord,
  DshSessionsService,
  DshToolExecContext,
} from "./dsh-host-types.js";
import { WasmofficeLiveHub } from "./live-hub.js";
import { createWasmofficeWebHandler } from "./web-routes.js";

export const WASMOFFICE_LIVE_SERVICE = "wasmoffice-live";
export const WASMOFFICE_SKILLS_SERVICE = "wasmoffice-skills";
export const WASMOFFICE_TOOLS_SERVICE = "wasmoffice-tools";

const DEFAULT_TOOL_PREFIX = "wasmoffice_";
const HOST_APPROVAL_TOOLS: ReadonlySet<string> = new Set([
  "replace_text",
  "apply_batch",
]);

function compactAuditForRender(
  audit: unknown,
): Record<string, unknown> | unknown {
  if (!isRecord(audit)) return audit;
  const warnings = Array.isArray(audit.warnings) ? audit.warnings : [];
  if (audit.ok === true && warnings.length === 0) {
    const { measured: _measured, ...rest } = audit;
    void _measured;
    return rest;
  }
  return audit;
}

function sanitizeToolRenderValue(sourceTool: string, value: unknown): unknown {
  if (!isRecord(value)) return value;
  if (sourceTool === "deck_render" && Array.isArray(value.slides)) {
    const slides = value.slides.map((entry) => {
      if (!isRecord(entry)) return entry;
      const {
        dataBase64: _imgB64,
        mimeType: _mime,
        crop,
        ...slideRest
      } = entry;
      void _imgB64;
      void _mime;
      if (isRecord(crop)) {
        const { dataBase64: _cropB64, mimeType: _cropMime, ...cropRest } = crop;
        void _cropB64;
        void _cropMime;
        return { ...slideRest, crop: cropRest };
      }
      return slideRest;
    });
    return {
      ...value,
      slides,
      hint: "Rendered slide PNGs saved to disk. Call read_image on each path to visually inspect every slide.",
    };
  }
  if (sourceTool === "deck_page" || sourceTool === "deck_replace") {
    return { ...value, audit: compactAuditForRender(value.audit) };
  }
  if (sourceTool === "deck_audit" && Array.isArray(value.pages)) {
    const pages = value.pages.map((entry) => {
      if (!isRecord(entry)) return entry;
      return { ...entry, audit: compactAuditForRender(entry.audit) };
    });
    return { ...value, pages };
  }
  return value;
}
const INVOCATION = Object.freeze({
  modelInvocable: true as const,
  userInvocable: true as const,
});
export interface WasmofficeSubPluginConfig {
  readonly hub?: WasmofficeLiveHub | undefined;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

const fallbackHubByContext = new WeakMap<object, WasmofficeLiveHub>();
let sharedFallbackHub: WasmofficeLiveHub | undefined;

function createOwnedHub(ctx: DshCordisContext): WasmofficeLiveHub {
  const hub = new WasmofficeLiveHub({
    skillsDir: DEFAULT_SKILLS_DIR,
  });
  fallbackHubByContext.set(ctx, hub);
  sharedFallbackHub = hub;
  ctx.effect?.(
    () => () => {
      fallbackHubByContext.delete(ctx);
      if (sharedFallbackHub === hub) sharedFallbackHub = undefined;
      void hub.disposeAll();
    },
    "wasmoffice: live hub",
  );
  return hub;
}

function resolveHub(
  ctx: DshCordisContext,
  config?: WasmofficeSubPluginConfig,
): WasmofficeLiveHub {
  if (config?.hub) return config.hub;
  const existing = fallbackHubByContext.get(ctx);
  if (existing) return existing;
  return createOwnedHub(ctx);
}

function workspaceFromRecord(
  record: DshSessionRecord | undefined,
): string | undefined {
  if (!record) return undefined;
  return (
    record.workspaceRoot ??
    record.workspace ??
    record.cwd ??
    record.root ??
    record.directory
  );
}

function optionalService<T>(
  ctx: DshCordisContext,
  key:
    | "connection"
    | "sessions"
    | "sandboxPolicy"
    | "sessionPersistence"
    | "sessionProjections",
): T | undefined {
  if (typeof ctx.get === "function") {
    return ctx.get(key) as T | undefined;
  }
  return ctx[key] as T | undefined;
}

async function resolveSessionWorkspace(
  ctx: DshCordisContext,
  sessionId: string,
  exec?: DshToolExecContext,
): Promise<string | undefined> {
  const fromExec = workspaceFromRecord(exec?.agent?.session);
  if (fromExec) return fromExec;

  const sessions = optionalService<DshSessionsService>(ctx, "sessions");
  const sandboxPolicy = optionalService<DshSandboxPolicyService>(
    ctx,
    "sandboxPolicy",
  );
  if (sessions) {
    try {
      const live = sessions.get?.(sessionId);
      if (live !== undefined) {
        const fromPolicy = sandboxPolicy?.resolve?.({
          session: live,
        })?.workspaceRoot;
        if (fromPolicy) return fromPolicy;
        const fromLive = workspaceFromRecord(live);
        if (fromLive) return fromLive;
      }
    } catch {
      /* Continue to fallback session workspace lookups. */
    }
    try {
      const direct =
        sessions.getWorkspace?.(sessionId) ??
        sessions.cwdOf?.(sessionId) ??
        workspaceFromRecord(sessions.find?.(sessionId));
      if (direct) return direct;
    } catch {
      /* Continue to persisted session lookup. */
    }
  }

  const sessionPersistence = optionalService<DshSessionPersistenceService>(
    ctx,
    "sessionPersistence",
  );
  if (sessionPersistence?.stat) {
    try {
      const stored = await sessionPersistence.stat(sessionId);
      if (stored !== undefined) {
        const projections = optionalService<DshSessionProjectionsService>(
          ctx,
          "sessionProjections",
        );
        const projected = projections?.getProjectionsFromCache?.(
          stored.header,
          ["workingDirectory"],
        )?.values?.workingDirectory;
        if (projected) return projected;
        if (stored.header?.cwd) return stored.header.cwd;
        if (sandboxPolicy?.workspaceRoot) return sandboxPolicy.workspaceRoot;
      }
    } catch {
      /* Ignore unreadable persistence metadata and return undefined. */
    }
  }
  return undefined;
}

function extractSessionId(exec: DshToolExecContext): string {
  return exec.agent?.session?.id ?? exec.agent?.id ?? "default";
}

function presentToolCall(
  prefixedName: string,
  sourceTool: string,
  args: unknown,
): Readonly<Record<string, unknown>> {
  const rec = isRecord(args) ? args : {};
  let title = prefixedName;
  if (sourceTool === "deck_start" && typeof rec.title === "string") {
    title = `Start deck: ${rec.title}`;
  } else if (sourceTool === "deck_page" && typeof rec.pageIndex === "number") {
    title = `Draw slide ${rec.pageIndex + 1}`;
  } else if (
    sourceTool === "deck_replace" &&
    typeof rec.pageIndex === "number"
  ) {
    title = `Replace slide ${rec.pageIndex + 1}`;
  } else if (sourceTool === "deck_build") {
    title = "Build PPTX deck";
  }
  return {
    card: "generic",
    title,
    kind: HOST_APPROVAL_TOOLS.has(sourceTool) ? "execute" : "other",
  };
}

function buildDshHostTool(
  ctx: DshCordisContext,
  hub: WasmofficeLiveHub,
  definition: ToolDefinition,
  callSeq: { next: number },
): DshHostToolDefinition {
  const prefixedName = `${DEFAULT_TOOL_PREFIX}${definition.name}`;
  return {
    name: prefixedName,
    description: definition.description,
    parameters: definition.parameters as unknown as Readonly<
      Record<string, unknown>
    >,
    output: {
      // DSH's tool pipeline validates every successful canonical value.
      // An empty schema accepts any lossless JSON value.
      schema: {},
      render: (_args: unknown, value: unknown) => {
        const rendered = sanitizeToolRenderValue(definition.name, value);
        return [
          {
            type: "text",
            text:
              typeof rendered === "string"
                ? rendered
                : JSON.stringify(rendered, null, 2),
          },
        ];
      },
    },
    presentCall: (args: unknown) =>
      presentToolCall(prefixedName, definition.name, args),
    async execute(args: unknown, exec: DshToolExecContext): Promise<unknown> {
      const sessionId = extractSessionId(exec);
      const workspaceRoot =
        (await resolveSessionWorkspace(ctx, sessionId, exec)) ?? process.cwd();
      const runtime = await hub.ensureRuntime(sessionId, workspaceRoot);
      const policy = await runtime.buildPolicy({
        allowWrites: true,
        allowScreenshots: true,
      });
      const callId = exec.callId ?? `wo-${++callSeq.next}`;
      const argRecord = isRecord(args) ? args : {};
      const result = await hub.trackToolCall({
        sessionId,
        workspaceRoot,
        toolName: prefixedName,
        sourceTool: definition.name,
        args: argRecord,
        callId,
        run: () =>
          runtime.catalog.execute(definition.name, args, {
            policy,
            signal: exec.signal,
            callId,
            workspaceRoot: runtime.workspace.rootDir,
          }),
      });
      return result.data;
    },
  };
}

/** Cordis host plugin providing `/wasmoffice-api` HTTP/SSE/asset endpoints. */
export const wasmofficeLiveService = Object.freeze({
  name: WASMOFFICE_LIVE_SERVICE,
  inject: Object.freeze(["webServer"] as const),
  apply(ctx: DshCordisContext, config?: WasmofficeSubPluginConfig): void {
    const webServer = ctx.webServer;
    if (!webServer) return;
    const hub = resolveHub(ctx, config);
    const handler = createWasmofficeWebHandler({
      liveHub: hub,
      connection: optionalService<DshConnectionTrust>(ctx, "connection"),
      resolveWorkspaceRoot: (sessionId) =>
        resolveSessionWorkspace(ctx, sessionId),
    });
    const disposeRoute = webServer.register({
      kind: "prefix",
      path: WASMOFFICE_API_PREFIX,
      handler,
    });
    ctx.effect?.(() => disposeRoute, "wasmoffice: live api routes");
    if (typeof ctx.on === "function") {
      const disposeEvent = ctx.on("session/event", (session, event) => {
        const rec = isRecord(session)
          ? (session as DshSessionRecord)
          : undefined;
        const sid = rec?.id;
        if (!sid) return;
        void resolveSessionWorkspace(ctx, sid).then((resolved) => {
          hub.observeSessionEvent(
            sid,
            resolved ?? workspaceFromRecord(rec),
            event,
          );
        });
      });
      if (typeof disposeEvent === "function") {
        ctx.effect?.(() => disposeEvent, "wasmoffice: session event observer");
      }
      const disposeClosed = ctx.on("session/disposed", (session) => {
        const rec = isRecord(session)
          ? (session as DshSessionRecord)
          : undefined;
        const sid = rec?.id;
        if (sid) void hub.disposeSession(sid);
      });
      if (typeof disposeClosed === "function") {
        ctx.effect?.(() => disposeClosed, "wasmoffice: session cleanup");
      }
    }
  },
});

/** Cordis host plugin registering WasmOffice bundled skills on DSH's skill seam. */
export const wasmofficeSkillsService = Object.freeze({
  name: WASMOFFICE_SKILLS_SERVICE,
  inject: Object.freeze(["skills"] as const),
  apply(ctx: DshCordisContext): void {
    const skills = ctx.skills;
    if (!skills) return;
    const loadedPromise = loadDshSkills();
    const provider: DshHostSkillProvider = {
      name: "wasmoffice-skills",
      async list() {
        const loaded = await loadedPromise;
        return loaded.skills.map((record) => ({
          name: record.name,
          description: record.description,
          invocation: INVOCATION,
          provider: "wasmoffice-skills",
          source: "bundled" as const,
          resourceBase: {
            kind: "directory" as const,
            path: record.directory,
          },
          rank: OFFICE_ROUTE_RANK,
          locator: pathToFileURL(record.skillPath),
        }));
      },
      async get(candidate) {
        const loaded = await loadedPromise;
        const record = loaded.skills.find(
          (skill) =>
            skill.name === candidate.name || skill.id === candidate.name,
        );
        if (!record) {
          throw new Error(`Unknown WasmOffice skill: ${candidate.name}`);
        }
        return {
          name: record.name,
          description: record.description,
          invocation: INVOCATION,
          provider: "wasmoffice-skills",
          source: "bundled" as const,
          resourceBase: {
            kind: "directory" as const,
            path: record.directory,
          },
          content: record.body,
        };
      },
    };
    const dispose = skills.registerProvider(() => provider);
    if (typeof dispose === "function") {
      ctx.effect?.(() => dispose, "wasmoffice: skills provider");
    }
  },
});

/** Cordis host plugin registering WasmOffice tools wired into `WasmofficeLiveHub`. */
export const wasmofficeToolsService = Object.freeze({
  name: WASMOFFICE_TOOLS_SERVICE,
  inject: Object.freeze(["tools", "skills"] as const),
  apply(ctx: DshCordisContext, config?: WasmofficeSubPluginConfig): void {
    const tools = ctx.tools;
    if (!tools) return;
    const hub = resolveHub(ctx, config);
    const callSeq = { next: 0 };
    const definitions = CORE_TOOL_DEFINITIONS.map((def) =>
      buildDshHostTool(ctx, hub, def, callSeq),
    );
    const byName = new Map(definitions.map((def) => [def.name, def]));
    const disposers: Array<() => void> = [];

    if (typeof tools.include === "function") {
      const dispose = tools.include({
        get: (name) => byName.get(name),
        getAll: () => definitions,
      });
      if (typeof dispose === "function") disposers.push(dispose);
    } else if (typeof tools.register === "function") {
      for (const def of definitions) {
        const dispose = tools.register(def);
        if (typeof dispose === "function") disposers.push(dispose);
      }
    }

    if (typeof ctx.on === "function") {
      const disposePreExec = ctx.on("tools/pre-execute", (exec, next) => {
        const rec = isRecord(exec) ? exec : undefined;
        const name = typeof rec?.name === "string" ? rec.name : "";
        const source = name.startsWith(DEFAULT_TOOL_PREFIX)
          ? name.slice(DEFAULT_TOOL_PREFIX.length)
          : "";
        if (HOST_APPROVAL_TOOLS.has(source)) {
          return Promise.resolve({
            kind: "ask",
            reason: `Approval required before modifying document with "${name}".`,
          });
        }
        return typeof next === "function" ? next() : undefined;
      });
      if (typeof disposePreExec === "function") {
        disposers.push(disposePreExec);
      }
    }

    ctx.effect?.(
      () => () => {
        for (const dispose of disposers) {
          try {
            dispose();
          } catch {
            /* Complete remaining disposers. */
          }
        }
      },
      "wasmoffice: tools",
    );
  },
});

export function getSharedLiveHub(): WasmofficeLiveHub | undefined {
  return sharedFallbackHub;
}

export const name = "@wasmoffice/dsh-wasmoffice";

/** Top-level Cordis plugin entrypoint composing live, skills, and tools services. */
export function apply(ctx: DshCordisContext): void {
  const hub = createOwnedHub(ctx);
  if (typeof ctx.plugin === "function") {
    ctx.plugin(wasmofficeLiveService, { hub });
    ctx.plugin(wasmofficeSkillsService);
    ctx.plugin(wasmofficeToolsService, { hub });
    return;
  }
  wasmofficeLiveService.apply(ctx, { hub });
  wasmofficeSkillsService.apply(ctx);
  wasmofficeToolsService.apply(ctx, { hub });
}
