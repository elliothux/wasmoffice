import { existsSync } from "node:fs";
import { readdir, readFile, realpath } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  AgentError,
  isPathWithinWorkspace,
  stripYamlFrontmatter,
} from "@wasmoffice/agent-core";
import {
  OFFICE_ROUTE_RANK,
  type DshSkillProvider,
  type DshSkillRecord,
  type DshSkillResource,
} from "./types.js";

const BUNDLED_SKILLS_DIR = fileURLToPath(new URL("./skills", import.meta.url));
export const DEFAULT_SKILLS_DIR = existsSync(BUNDLED_SKILLS_DIR)
  ? BUNDLED_SKILLS_DIR
  : fileURLToPath(new URL("../../../skills", import.meta.url));
const SKILL_PROVIDER_NAME = "wasmoffice-skills";
const INVOCATION = Object.freeze({
  modelInvocable: true as const,
  userInvocable: true as const,
});
const ALLOWED_RESOURCE_ROOTS: ReadonlySet<string> = new Set([
  "guides",
  "references",
  "assets",
]);
const SCHEME_PATTERN = /^[a-zA-Z][a-zA-Z0-9+.-]*:/;

export interface LoadDshSkillsOptions {
  readonly skillsDir?: string | undefined;
}

export interface LoadedDshSkills {
  readonly skillsDir: string;
  readonly skills: readonly DshSkillRecord[];
  readResource(
    nameOrId: string,
    relativePath: string,
  ): Promise<DshSkillResource>;
}

function resourceContentType(relativePath: string): string {
  const ext = path.extname(relativePath).toLowerCase();
  if (ext === ".md") return "text/markdown; charset=utf-8";
  if (ext === ".json") return "application/json; charset=utf-8";
  if (ext === ".svg") return "image/svg+xml; charset=utf-8";
  if (ext === ".yml" || ext === ".yaml") return "text/yaml; charset=utf-8";
  return "text/plain; charset=utf-8";
}

function toPosixRelative(rootDir: string, fullPath: string): string {
  return path.relative(rootDir, fullPath).split(path.sep).join("/");
}

async function collectResourceFiles(
  skillRootReal: string,
  subdir: string,
): Promise<string[]> {
  const startDir = path.join(skillRootReal, subdir);
  const results: string[] = [];
  const walk = async (currentDir: string): Promise<void> => {
    let entries;
    try {
      entries = await readdir(currentDir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (entry.name.startsWith(".")) continue;
      const fullPath = path.join(currentDir, entry.name);
      if (entry.isDirectory()) {
        await walk(fullPath);
      } else if (entry.isFile()) {
        const real = await realpath(fullPath);
        if (isPathWithinWorkspace(skillRootReal, real)) {
          results.push(toPosixRelative(skillRootReal, fullPath));
        }
      }
    }
  };
  await walk(startDir);
  results.sort();
  return results;
}

async function collectSkillFiles(skillsRootReal: string): Promise<string[]> {
  const found: string[] = [];
  const walk = async (currentDir: string): Promise<void> => {
    const entries = await readdir(currentDir, { withFileTypes: true });
    for (const entry of entries) {
      if (entry.name.startsWith(".")) continue;
      const fullPath = path.join(currentDir, entry.name);
      if (entry.isDirectory()) {
        await walk(fullPath);
      } else if (entry.isFile() && entry.name === "SKILL.md") {
        const real = await realpath(fullPath);
        if (isPathWithinWorkspace(skillsRootReal, real)) {
          found.push(real);
        }
      }
    }
  };
  await walk(skillsRootReal);
  found.sort();
  return found;
}

function assertSafeResourcePath(rawRelativePath: string): string {
  if (
    rawRelativePath.length === 0 ||
    rawRelativePath.includes("\0") ||
    rawRelativePath.startsWith("/") ||
    rawRelativePath.startsWith("\\") ||
    SCHEME_PATTERN.test(rawRelativePath)
  ) {
    throw new AgentError(
      "FORBIDDEN",
      `Skill resource path "${rawRelativePath}" is not allowed`,
      { details: { relativePath: rawRelativePath }, retryable: false },
    );
  }
  const normalized = path.posix.normalize(
    rawRelativePath.replaceAll("\\", "/"),
  );
  if (
    normalized.length === 0 ||
    normalized === "." ||
    normalized.startsWith("/") ||
    normalized === ".." ||
    normalized.startsWith("../")
  ) {
    throw new AgentError(
      "FORBIDDEN",
      `Skill resource path "${rawRelativePath}" escapes skill directory`,
      { details: { relativePath: rawRelativePath }, retryable: false },
    );
  }
  const firstSegment = normalized.split("/")[0] ?? "";
  if (!ALLOWED_RESOURCE_ROOTS.has(firstSegment)) {
    throw new AgentError(
      "FORBIDDEN",
      `Skill resource path "${normalized}" must stay within the "guides", "references", or "assets" directory`,
      { details: { relativePath: normalized }, retryable: false },
    );
  }
  return normalized;
}

/**
 * Load all `SKILL.md` entries under `skillsDir`, parse and strip YAML
 * frontmatter with `@wasmoffice/agent-core`, reject duplicate skill names,
 * and return an on-demand traversal-safe resource reader.
 */
export async function loadDshSkills(
  options?: LoadDshSkillsOptions,
): Promise<LoadedDshSkills> {
  const requestedDir = path.resolve(options?.skillsDir ?? DEFAULT_SKILLS_DIR);
  const skillsRootReal = await realpath(requestedDir);
  const skillPaths = await collectSkillFiles(skillsRootReal);

  const records: DshSkillRecord[] = [];
  const byName = new Map<string, DshSkillRecord>();
  const byId = new Map<string, DshSkillRecord>();

  for (const skillPath of skillPaths) {
    const raw = await readFile(skillPath, "utf8");
    const parsed = stripYamlFrontmatter(raw);
    const directory = path.dirname(skillPath);
    const fallbackName = path.basename(directory);
    const name = parsed.frontmatter.name?.trim() || fallbackName;
    if (byName.has(name)) {
      throw new AgentError(
        "DUPLICATE_SKILL",
        `Duplicate skill name "${name}" found at ${skillPath}`,
        { details: { name, skillPath }, retryable: false },
      );
    }
    const id = name;
    const version = parsed.frontmatter.version?.trim();
    const description = parsed.frontmatter.description?.trim() ?? "";
    const guides = await collectResourceFiles(directory, "guides");
    const legacyRefs = await collectResourceFiles(directory, "references");
    const references = [...guides, ...legacyRefs].sort();
    const assets = await collectResourceFiles(directory, "assets");
    const record: DshSkillRecord = Object.freeze({
      id,
      name,
      description,
      body: parsed.body.trim(),
      ...(version ? { version } : {}),
      routeRank: OFFICE_ROUTE_RANK,
      directory,
      skillPath,
      references: Object.freeze(references),
      assets: Object.freeze(assets),
      source: "bundled" as const,
      invocation: INVOCATION,
    });
    records.push(record);
    byName.set(name, record);
    byId.set(id, record);
  }

  records.sort((a, b) => a.name.localeCompare(b.name));

  const readResource = async (
    nameOrId: string,
    relativePath: string,
  ): Promise<DshSkillResource> => {
    const record = byName.get(nameOrId) ?? byId.get(nameOrId);
    if (!record) {
      throw new AgentError("INVALID_INPUT", `Unknown skill "${nameOrId}"`, {
        details: { skill: nameOrId },
        retryable: false,
      });
    }
    const safeRelative = assertSafeResourcePath(relativePath);
    const candidatePath = path.resolve(record.directory, safeRelative);
    if (!isPathWithinWorkspace(record.directory, candidatePath)) {
      throw new AgentError(
        "FORBIDDEN",
        `Skill resource path "${relativePath}" escapes skill directory`,
        { details: { skill: record.name, relativePath }, retryable: false },
      );
    }
    const resolvedReal = await realpath(candidatePath);
    if (!isPathWithinWorkspace(record.directory, resolvedReal)) {
      throw new AgentError(
        "FORBIDDEN",
        `Skill resource symlink "${relativePath}" escapes skill directory`,
        { details: { skill: record.name, relativePath }, retryable: false },
      );
    }
    const content = await readFile(resolvedReal, "utf8");
    return Object.freeze({
      relativePath: safeRelative,
      content,
      contentType: resourceContentType(safeRelative),
    });
  };

  return {
    skillsDir: skillsRootReal,
    skills: Object.freeze(records),
    readResource,
  };
}

/**
 * Create a lazily cached DSH skill provider backed by `skills/<name>/SKILL.md`
 * and on-demand "references" and "assets" directory reads.
 */
export function createDshSkillProvider(
  options?: LoadDshSkillsOptions,
): DshSkillProvider {
  let cached: Promise<LoadedDshSkills> | undefined;
  const ensureLoaded = (): Promise<LoadedDshSkills> => {
    cached ??= loadDshSkills(options).catch((error: unknown) => {
      cached = undefined;
      throw error;
    });
    return cached;
  };
  return {
    name: SKILL_PROVIDER_NAME,
    async list(): Promise<readonly DshSkillRecord[]> {
      return (await ensureLoaded()).skills;
    },
    async get(nameOrId: string): Promise<DshSkillRecord | undefined> {
      const loaded = await ensureLoaded();
      return loaded.skills.find(
        (entry) => entry.name === nameOrId || entry.id === nameOrId,
      );
    },
    async readResource(
      nameOrId: string,
      relativePath: string,
    ): Promise<DshSkillResource> {
      return (await ensureLoaded()).readResource(nameOrId, relativePath);
    },
  };
}
