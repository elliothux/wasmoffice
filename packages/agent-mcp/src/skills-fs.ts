import { existsSync } from "node:fs";
import { readdir, readFile, realpath, stat } from "node:fs/promises";
import { dirname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";
import {
  AgentError,
  SkillRegistry,
  stripYamlFrontmatter,
} from "@wasmoffice/agent-core";

export interface LoadedSkillFile {
  readonly id: string;
  readonly name: string;
  readonly directory: string;
  readonly skillFile: string;
  readonly references: readonly string[];
}

export interface LoadSkillsOptions {
  readonly skillsDir?: string | undefined;
  readonly registry?: SkillRegistry | undefined;
  readonly approved?: boolean | undefined;
  readonly maxFileBytes?: number | undefined;
}

export interface LoadSkillsResult {
  readonly skillsDir: string;
  readonly registry: SkillRegistry;
  readonly loaded: readonly LoadedSkillFile[];
}

const DEFAULT_MAX_SKILL_BYTES = 512 * 1024;

function isInsideDir(rootReal: string, candidate: string): boolean {
  if (candidate === rootReal) return true;
  const prefix = rootReal.endsWith(sep) ? rootReal : `${rootReal}${sep}`;
  if (!candidate.startsWith(prefix)) return false;
  const rel = relative(rootReal, candidate);
  return rel.length > 0 && !rel.startsWith("..") && !isAbsolute(rel);
}

/** Default bundled `skills/` directory (packaged `dist/skills` or monorepo root). */
export function defaultSkillsDir(): string {
  const thisDir = dirname(fileURLToPath(import.meta.url));
  const bundled = resolve(thisDir, "skills");
  if (existsSync(bundled)) return bundled;
  return resolve(thisDir, "..", "..", "..", "skills");
}

async function collectReferenceFiles(
  skillRootReal: string,
  maxBytes: number,
): Promise<readonly string[]> {
  const refs: string[] = [];
  const walk = async (dir: string, depth: number): Promise<void> => {
    if (depth > 3 || refs.length >= 64) return;
    let entries;
    try {
      entries = await readdir(dir, { withFileTypes: true });
    } catch {
      return;
    }
    for (const entry of entries) {
      if (refs.length >= 64) break;
      if (entry.name.startsWith(".")) continue;
      const full = join(dir, entry.name);
      if (entry.isDirectory()) {
        await walk(full, depth + 1);
        continue;
      }
      if (!entry.isFile() || entry.name === "SKILL.md") continue;
      try {
        const real = await realpath(full);
        if (!isInsideDir(skillRootReal, real)) continue;
        const info = await stat(real);
        if (!info.isFile() || info.size > maxBytes) continue;
        refs.push(relative(skillRootReal, real).replaceAll(sep, "/"));
      } catch {
        // Ignore broken entries.
      }
    }
  };
  await walk(skillRootReal, 0);
  return refs.sort((a, b) => a.localeCompare(b));
}

/**
 * Safely read a referenced file contained strictly inside a skill directory.
 */
export async function readSkillReference(
  skillDirectory: string,
  referencePath: string,
  maxBytes = DEFAULT_MAX_SKILL_BYTES,
): Promise<string> {
  if (referencePath.length === 0 || referencePath.includes("\0")) {
    throw new AgentError("INVALID_INPUT", "Invalid skill reference path");
  }
  const rootReal = await realpath(resolve(skillDirectory));
  const targetAbs = isAbsolute(referencePath)
    ? resolve(referencePath)
    : resolve(rootReal, referencePath);
  let targetReal: string;
  try {
    targetReal = await realpath(targetAbs);
  } catch (cause) {
    throw new AgentError(
      "INVALID_INPUT",
      `Skill reference not found: ${referencePath}`,
      { cause },
    );
  }
  if (!isInsideDir(rootReal, targetReal)) {
    throw new AgentError(
      "FORBIDDEN",
      `Skill reference escapes skill directory: ${referencePath}`,
    );
  }
  const info = await stat(targetReal);
  if (!info.isFile()) {
    throw new AgentError(
      "FORBIDDEN",
      `Skill reference is not a regular file: ${referencePath}`,
    );
  }
  if (info.size > maxBytes) {
    throw new AgentError(
      "BUDGET_EXCEEDED",
      `Skill reference exceeds ${maxBytes} bytes: ${referencePath}`,
    );
  }
  return await readFile(targetReal, "utf8");
}

/**
 * Load approved `SKILL.md` files from `skillsDir`, strip YAML frontmatter via
 * `@wasmoffice/agent-core`, reject duplicate names/IDs, and populate `SkillRegistry`.
 */
export async function loadSkillsFromDirectory(
  options?: LoadSkillsOptions,
): Promise<LoadSkillsResult> {
  const skillsDir = resolve(options?.skillsDir ?? defaultSkillsDir());
  const registry = options?.registry ?? new SkillRegistry();
  const approved = options?.approved ?? true;
  const maxBytes = options?.maxFileBytes ?? DEFAULT_MAX_SKILL_BYTES;
  const loaded: LoadedSkillFile[] = [];

  let rootReal: string;
  try {
    rootReal = await realpath(skillsDir);
  } catch (cause) {
    if (options?.skillsDir !== undefined) {
      throw new AgentError(
        "INVALID_INPUT",
        `Skills directory not found: ${skillsDir}`,
        { cause },
      );
    }
    return { skillsDir, registry, loaded };
  }

  const entries = await readdir(rootReal, { withFileTypes: true });
  const sorted = [...entries].sort((a, b) => a.name.localeCompare(b.name));
  for (const entry of sorted) {
    if (entry.name.startsWith(".")) continue;
    const candidateDir = join(rootReal, entry.name);
    if (!entry.isDirectory() && !entry.isSymbolicLink()) continue;
    let skillDirReal: string;
    try {
      skillDirReal = await realpath(candidateDir);
    } catch {
      continue;
    }
    if (!isInsideDir(rootReal, skillDirReal)) {
      throw new AgentError(
        "FORBIDDEN",
        `Skill directory symlink escapes skills root: ${entry.name}`,
      );
    }
    const skillMdPath = join(skillDirReal, "SKILL.md");
    let skillMdReal: string;
    try {
      skillMdReal = await realpath(skillMdPath);
    } catch {
      continue;
    }
    if (!isInsideDir(skillDirReal, skillMdReal)) {
      throw new AgentError(
        "FORBIDDEN",
        `SKILL.md escapes skill directory: ${entry.name}`,
      );
    }
    const info = await stat(skillMdReal);
    if (!info.isFile()) continue;
    if (info.size > maxBytes) {
      throw new AgentError(
        "BUDGET_EXCEEDED",
        `SKILL.md exceeds ${maxBytes} bytes: ${entry.name}`,
      );
    }
    const raw = await readFile(skillMdReal, "utf8");
    const parsed = stripYamlFrontmatter(raw);
    const id = entry.name;
    const name = parsed.frontmatter.name?.trim() || id;
    const references = await collectReferenceFiles(skillDirReal, maxBytes);

    registry.registerMarkdown(id, raw, {
      source: skillMdReal,
      approved,
      name,
      references,
    });
    loaded.push({
      id,
      name,
      directory: skillDirReal,
      skillFile: skillMdReal,
      references,
    });
  }

  return { skillsDir: rootReal, registry, loaded };
}
