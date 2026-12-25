import { realpathSync } from "node:fs";
import { lstat, readdir, realpath, stat } from "node:fs/promises";
import {
  basename,
  dirname,
  extname,
  isAbsolute,
  join,
  relative,
  resolve,
  sep,
} from "node:path";
import { AgentError } from "@wasmoffice/agent-core";

export const DEFAULT_MAX_FILE_BYTES = 64 * 1024 * 1024;
const SUPPORTED_EXTENSIONS: ReadonlySet<string> = new Set([
  ".docx",
  ".xlsx",
  ".pptx",
  ".pdf",
  ".md",
  ".markdown",
  ".html",
  ".htm",
]);

export interface WorkspaceGuardOptions {
  readonly rootDir: string;
  readonly allowedDocumentIds?: readonly string[] | undefined;
  readonly allowedFiles?: readonly string[] | undefined;
  readonly maxFileBytes?: number | undefined;
  readonly allowWrites?: boolean | undefined;
}

export interface WorkspaceDocumentInfo {
  readonly id: string;
  readonly path: string;
  readonly relativePath: string;
  readonly format: string;
  readonly sizeBytes: number;
}

function isContained(rootReal: string, candidate: string): boolean {
  if (candidate === rootReal) return true;
  const prefix = rootReal.endsWith(sep) ? rootReal : `${rootReal}${sep}`;
  if (!candidate.startsWith(prefix)) return false;
  const rel = relative(rootReal, candidate);
  return rel.length > 0 && !rel.startsWith("..") && !isAbsolute(rel);
}

function assertCleanPathInput(raw: string): void {
  if (raw.length === 0) {
    throw new AgentError("INVALID_INPUT", "Path must not be empty");
  }
  if (raw.includes("\0")) {
    throw new AgentError("FORBIDDEN", "Path must not contain null bytes", {
      details: { reason: "null-byte" },
    });
  }
}

export function inferFormatFromPath(filePath: string): string {
  const ext = extname(filePath).toLowerCase();
  switch (ext) {
    case ".docx":
      return "docx";
    case ".xlsx":
      return "xlsx";
    case ".pptx":
      return "pptx";
    case ".pdf":
      return "pdf";
    case ".md":
    case ".markdown":
      return "markdown";
    case ".html":
    case ".htm":
      return "html";
    default:
      return "unknown";
  }
}

/**
 * Enforces canonical filesystem containment, symlink safety, explicit document
 * allowlists, and file byte budgets for all agent file accesses.
 */
export class WorkspaceGuard {
  readonly rootDir: string;
  readonly maxFileBytes: number;
  readonly allowWrites: boolean;
  private readonly allowedDocumentIds: ReadonlySet<string> | null;
  private readonly allowedFilePaths: ReadonlySet<string> | null;
  private readonly docIdToPath = new Map<string, string>();
  private readonly pathToDocId = new Map<string, string>();

  constructor(options: WorkspaceGuardOptions) {
    assertCleanPathInput(options.rootDir);
    let rootReal: string;
    try {
      rootReal = realpathSync(resolve(options.rootDir));
    } catch (cause) {
      throw new AgentError(
        "INVALID_INPUT",
        `Workspace root directory does not exist or is inaccessible: ${options.rootDir}`,
        { cause },
      );
    }
    this.rootDir = rootReal;
    const maxBytes = options.maxFileBytes ?? DEFAULT_MAX_FILE_BYTES;
    if (!Number.isSafeInteger(maxBytes) || maxBytes <= 0) {
      throw new AgentError(
        "INVALID_INPUT",
        "maxFileBytes must be a positive safe integer",
      );
    }
    this.maxFileBytes = maxBytes;
    this.allowWrites = options.allowWrites ?? false;
    this.allowedDocumentIds =
      options.allowedDocumentIds !== undefined
        ? new Set(options.allowedDocumentIds)
        : null;

    if (options.allowedFiles !== undefined) {
      const normalized = new Set<string>();
      for (const file of options.allowedFiles) {
        assertCleanPathInput(file);
        const abs = isAbsolute(file)
          ? resolve(file)
          : resolve(this.rootDir, file);
        let resolved: string;
        try {
          resolved = realpathSync(abs);
        } catch {
          resolved = this.resolveAncestorSync(abs);
        }
        if (!isContained(this.rootDir, resolved)) {
          throw new AgentError(
            "FORBIDDEN",
            `Allowed file escapes workspace root: ${file}`,
            { details: { file, rootDir: this.rootDir } },
          );
        }
        normalized.add(resolved);
        const id = relative(this.rootDir, resolved).replaceAll(sep, "/");
        this.docIdToPath.set(id, resolved);
        this.pathToDocId.set(resolved, id);
      }
      this.allowedFilePaths = normalized;
    } else {
      this.allowedFilePaths = null;
    }
  }

  private resolveAncestorSync(absPath: string): string {
    let cursor = absPath;
    const suffix: string[] = [];
    while (true) {
      try {
        const real = realpathSync(cursor);
        return suffix.length > 0 ? join(real, ...suffix.reverse()) : real;
      } catch {
        const parent = dirname(cursor);
        if (parent === cursor) {
          throw new AgentError(
            "FORBIDDEN",
            `Cannot resolve path inside workspace: ${absPath}`,
          );
        }
        suffix.push(basename(cursor));
        cursor = parent;
      }
    }
  }

  private async resolveAncestor(absPath: string): Promise<string> {
    let cursor = absPath;
    const suffix: string[] = [];
    while (true) {
      try {
        const real = await realpath(cursor);
        return suffix.length > 0 ? join(real, ...suffix.reverse()) : real;
      } catch (cause) {
        const code =
          typeof cause === "object" && cause !== null && "code" in cause
            ? String((cause as { code?: unknown }).code)
            : "";
        if (code !== "ENOENT") {
          throw new AgentError(
            "FORBIDDEN",
            `Cannot access path inside workspace: ${absPath}`,
            { cause },
          );
        }
        const parent = dirname(cursor);
        if (parent === cursor) {
          throw new AgentError(
            "FORBIDDEN",
            `Cannot resolve path inside workspace: ${absPath}`,
          );
        }
        suffix.push(basename(cursor));
        cursor = parent;
      }
    }
  }

  toDocumentId(canonicalPath: string): string {
    const existing = this.pathToDocId.get(canonicalPath);
    if (existing !== undefined) return existing;
    const id = relative(this.rootDir, canonicalPath).replaceAll(sep, "/");
    return id.length > 0 ? id : basename(canonicalPath);
  }

  assertDocumentIdAllowed(documentId: string): void {
    if (
      this.allowedDocumentIds !== null &&
      !this.allowedDocumentIds.has(documentId)
    ) {
      throw new AgentError(
        "FORBIDDEN",
        `Document "${documentId}" is not in allowedDocumentIds`,
        { details: { documentId } },
      );
    }
  }

  /**
   * Resolve and validate a readable file path inside the workspace.
   * Rejects `..` traversal, prefix collisions, symlink escapes, allowlist misses,
   * non-regular files, and files exceeding `maxFileBytes`.
   */
  async resolveReadPath(input: string): Promise<string> {
    assertCleanPathInput(input);
    const mapped = this.docIdToPath.get(input);
    const abs =
      mapped ??
      (isAbsolute(input) ? resolve(input) : resolve(this.rootDir, input));
    if (!isContained(this.rootDir, abs)) {
      throw new AgentError(
        "FORBIDDEN",
        `Path escapes workspace root: ${input}`,
        { details: { input, rootDir: this.rootDir } },
      );
    }
    let real: string;
    try {
      real = await realpath(abs);
    } catch (cause) {
      throw new AgentError("INVALID_INPUT", `Document not found: ${input}`, {
        cause,
        details: { input },
      });
    }
    if (!isContained(this.rootDir, real)) {
      throw new AgentError(
        "FORBIDDEN",
        `Path escapes workspace root: ${input}`,
        { details: { input, rootDir: this.rootDir } },
      );
    }
    if (this.allowedFilePaths !== null && !this.allowedFilePaths.has(real)) {
      throw new AgentError(
        "FORBIDDEN",
        `File is not in workspace allowlist: ${input}`,
        { details: { input } },
      );
    }
    const docId = this.toDocumentId(real);
    this.assertDocumentIdAllowed(docId);

    const info = await stat(real);
    if (!info.isFile()) {
      throw new AgentError("FORBIDDEN", `Path is not a regular file: ${input}`);
    }
    if (info.size > this.maxFileBytes) {
      throw new AgentError(
        "BUDGET_EXCEEDED",
        `File "${docId}" (${info.size} bytes) exceeds maxFileBytes (${this.maxFileBytes})`,
        { details: { sizeBytes: info.size, maxFileBytes: this.maxFileBytes } },
      );
    }
    return real;
  }

  /**
   * Resolve and validate a writable file path inside the workspace.
   * Rejects writes when `allowWrites` is false, symlink escapes, and prefix collisions.
   */
  async resolveWritePath(input: string): Promise<string> {
    if (!this.allowWrites) {
      throw new AgentError(
        "FORBIDDEN",
        "Write operations are disabled for this workspace",
        {
          details: { input },
        },
      );
    }
    assertCleanPathInput(input);
    const abs = isAbsolute(input)
      ? resolve(input)
      : resolve(this.rootDir, input);

    // Check symlink target explicitly if target already exists as a symlink.
    try {
      const targetLstat = await lstat(abs);
      if (targetLstat.isSymbolicLink()) {
        const realTarget = await realpath(abs).catch(() => null);
        if (realTarget === null || !isContained(this.rootDir, realTarget)) {
          throw new AgentError(
            "FORBIDDEN",
            `Write symlink target escapes workspace root: ${input}`,
          );
        }
      } else if (targetLstat.isDirectory()) {
        throw new AgentError(
          "FORBIDDEN",
          `Write target is a directory: ${input}`,
        );
      }
    } catch (cause) {
      if (cause instanceof AgentError) throw cause;
      const code =
        typeof cause === "object" && cause !== null && "code" in cause
          ? String((cause as { code?: unknown }).code)
          : "";
      if (code !== "ENOENT") {
        throw new AgentError(
          "FORBIDDEN",
          `Cannot inspect write target: ${input}`,
          { cause },
        );
      }
    }

    const resolved = await this.resolveAncestor(abs);
    if (!isContained(this.rootDir, resolved)) {
      throw new AgentError(
        "FORBIDDEN",
        `Write path escapes workspace root: ${input}`,
        { details: { input, rootDir: this.rootDir } },
      );
    }
    const docId = this.toDocumentId(resolved);
    this.assertDocumentIdAllowed(docId);
    if (
      this.allowedFilePaths !== null &&
      !this.allowedFilePaths.has(resolved)
    ) {
      throw new AgentError(
        "FORBIDDEN",
        `Write target is not in workspace allowlist: ${input}`,
        { details: { input } },
      );
    }
    return resolved;
  }

  /**
   * Register an already-validated file path created by a deck build within the workspace
   * so subsequent reads in the same session can address it by document id.
   */
  registerGeneratedFile(canonicalPath: string): string {
    if (!isContained(this.rootDir, canonicalPath)) {
      throw new AgentError(
        "FORBIDDEN",
        "Generated file must reside inside workspace root",
      );
    }
    const id = this.toDocumentId(canonicalPath);
    this.docIdToPath.set(id, canonicalPath);
    this.pathToDocId.set(canonicalPath, id);
    return id;
  }

  /** Resolve a URI such as `wasmoffice://doc/<id>` or `file://...` to a safe workspace path. */
  async resolveDocumentUri(uri: string): Promise<string> {
    assertCleanPathInput(uri);
    if (uri.startsWith("wasmoffice://doc/")) {
      const encodedId = uri.slice("wasmoffice://doc/".length);
      const id = decodeURIComponent(encodedId);
      return await this.resolveReadPath(id);
    }
    if (uri.startsWith("file://")) {
      throw new AgentError(
        "FORBIDDEN",
        "Direct file:// URIs are not permitted; use wasmoffice://doc/<id>",
      );
    }
    return await this.resolveReadPath(uri);
  }

  /** List all authorized workspace documents. */
  async listDocuments(
    maxCount = 200,
  ): Promise<readonly WorkspaceDocumentInfo[]> {
    const out: WorkspaceDocumentInfo[] = [];
    if (this.allowedFilePaths !== null) {
      for (const fullPath of this.allowedFilePaths) {
        if (out.length >= maxCount) break;
        const docId = this.toDocumentId(fullPath);
        if (
          this.allowedDocumentIds !== null &&
          !this.allowedDocumentIds.has(docId)
        ) {
          continue;
        }
        try {
          const info = await stat(fullPath);
          if (!info.isFile()) continue;
          out.push({
            id: docId,
            path: fullPath,
            relativePath: docId,
            format: inferFormatFromPath(fullPath),
            sizeBytes: info.size,
          });
        } catch {
          // Skip missing or inaccessible allowlisted files until accessed.
        }
      }
      return out.sort((a, b) => a.id.localeCompare(b.id));
    }

    const walk = async (dir: string, depth: number): Promise<void> => {
      if (depth > 4 || out.length >= maxCount) return;
      let entries;
      try {
        entries = await readdir(dir, { withFileTypes: true });
      } catch {
        return;
      }
      for (const entry of entries) {
        if (out.length >= maxCount) break;
        if (entry.name.startsWith(".") || entry.name === "node_modules")
          continue;
        const child = join(dir, entry.name);
        if (entry.isDirectory()) {
          await walk(child, depth + 1);
          continue;
        }
        if (!entry.isFile() && !entry.isSymbolicLink()) continue;
        if (!SUPPORTED_EXTENSIONS.has(extname(entry.name).toLowerCase()))
          continue;
        try {
          const real = await realpath(child);
          if (!isContained(this.rootDir, real)) continue;
          const info = await stat(real);
          if (!info.isFile() || info.size > this.maxFileBytes) continue;
          const docId = this.toDocumentId(real);
          if (
            this.allowedDocumentIds !== null &&
            !this.allowedDocumentIds.has(docId)
          ) {
            continue;
          }
          out.push({
            id: docId,
            path: real,
            relativePath: docId,
            format: inferFormatFromPath(real),
            sizeBytes: info.size,
          });
        } catch {
          // Skip broken symlinks or inaccessible files.
        }
      }
    };

    await walk(this.rootDir, 0);
    return out.sort((a, b) => a.id.localeCompare(b.id));
  }
}
