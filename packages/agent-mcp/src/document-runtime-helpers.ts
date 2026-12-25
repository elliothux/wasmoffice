import { randomBytes } from "node:crypto";
import { stat } from "node:fs/promises";
import { AgentError, measureSerializedBytes } from "@wasmoffice/agent-core";
import {
  openDocument,
  type ExtractedBlock,
  type OfficeDocumentSession,
  type TransactionPreview as NodeTransactionPreview,
} from "@wasmoffice/node";
import { inferFormatFromPath, type WorkspaceGuard } from "./workspace.js";

export const MAX_CACHED_SESSIONS = 8;
export const MAX_PENDING_PREVIEWS = 16;
export const MAX_PREVIEW_CHARS = 500;
export const CONSERVATIVE_MAX_COUNT = 999_999_999;
const MAX_SUMMARY_CHARS = 256;
const MIN_CONSERVATIVE_RECEIPT_ID = "rcpt_999999999";

const runtimeCandidateEpoch = `${Date.now().toString(36)}${randomBytes(3).toString("hex")}`;
let candidateSeq = 1;

export function mintCandidateToken(): string {
  return `mcp_cand_${runtimeCandidateEpoch}_${candidateSeq++}`;
}

export function conservativeReceiptId(peekId: string): string {
  return peekId.length >= MIN_CONSERVATIVE_RECEIPT_ID.length
    ? peekId
    : MIN_CONSERVATIVE_RECEIPT_ID;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function canonicalizeJsonValue(value: unknown): unknown {
  if (value === null || typeof value !== "object") return value;
  if (Array.isArray(value)) {
    return value.map((item) =>
      item === undefined ? null : canonicalizeJsonValue(item),
    );
  }
  const obj = value as Record<string, unknown>;
  const sortedKeys = Object.keys(obj).sort((a, b) =>
    a < b ? -1 : a > b ? 1 : 0,
  );
  const out: Record<string, unknown> = {};
  for (const key of sortedKeys) {
    const prop = obj[key];
    if (prop !== undefined) {
      out[key] = canonicalizeJsonValue(prop);
    }
  }
  return out;
}

export function canonicalizeCommandsJson(commands: readonly unknown[]): string {
  return JSON.stringify(canonicalizeJsonValue(commands));
}

export interface FileFingerprint {
  readonly dev: number;
  readonly ino: number;
  readonly size: number;
  readonly mtimeMs: number;
  readonly ctimeMs: number;
}

export interface PendingCandidate {
  readonly token: string;
  readonly documentId: string;
  readonly fullPath: string;
  readonly sessionGeneration: number;
  readonly baseRevision: number;
  readonly label: string;
  readonly canonicalCommandsJson: string;
  readonly preview: NodeTransactionPreview;
}

export interface CachedSession {
  readonly fullPath: string;
  readonly session: OfficeDocumentSession;
  readonly revisionOffset: number;
  sessionGeneration: number;
  fingerprint: FileFingerprint;
  hasUndoHistory: boolean;
  inUse: number;
  readonly pendingPreviews: Map<string, PendingCandidate>;
}

export function externalRevisionOf(entry: CachedSession): number {
  return entry.revisionOffset + entry.session.revision;
}

export function rewriteLocationRevision(
  item: unknown,
  externalRev: number,
): unknown {
  if (!isRecord(item) || !isRecord(item.location)) return item;
  if (typeof item.location.revision !== "number") return item;
  if (item.location.revision === externalRev) return item;
  return {
    ...item,
    location: { ...item.location, revision: externalRev },
  };
}

export async function readFingerprint(
  fullPath: string,
): Promise<FileFingerprint> {
  const s = await stat(fullPath);
  return {
    dev: s.dev,
    ino: s.ino,
    size: s.size,
    mtimeMs: s.mtimeMs,
    ctimeMs: s.ctimeMs,
  };
}

export function sameFingerprint(
  a: FileFingerprint,
  b: FileFingerprint,
): boolean {
  return (
    a.dev === b.dev &&
    a.ino === b.ino &&
    a.size === b.size &&
    a.mtimeMs === b.mtimeMs &&
    a.ctimeMs === b.ctimeMs
  );
}

function sameIntArray(a: readonly number[], b: readonly number[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i += 1) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

export function projectSummaryWithinBudget(
  summary: unknown,
  remainingBytes: number,
): unknown {
  if (summary === undefined || remainingBytes <= 2) return undefined;
  if (measureSerializedBytes(summary) <= remainingBytes) return summary;
  const raw =
    typeof summary === "string" ? summary : (JSON.stringify(summary) ?? "");
  const compact = { truncated: true, preview: raw.slice(0, MAX_SUMMARY_CHARS) };
  if (measureSerializedBytes(compact) <= remainingBytes) return compact;
  return undefined;
}

export function assertOutputBudget(
  payload: unknown,
  maxOutputBytes: number,
  toolName: string,
): void {
  const bytes = measureSerializedBytes(payload);
  if (bytes > maxOutputBytes) {
    throw new AgentError(
      "BUDGET_EXCEEDED",
      `Tool "${toolName}" response (${bytes} bytes) exceeds maxOutputBytes (${maxOutputBytes}) before mutating document`,
      {
        details: { name: toolName, bytes, maxOutputBytes },
        retryable: false,
      },
    );
  }
}

export interface LocationPreviewFilters {
  readonly part?: string | undefined;
  readonly sheet?: string | undefined;
  readonly sheetId?: string | undefined;
  readonly sheetName?: string | undefined;
  readonly row?: number | undefined;
  readonly col?: number | undefined;
  readonly a1?: string | undefined;
  readonly matchField?: string | undefined;
  readonly objectId?: string | undefined;
  readonly slideIndex?: number | undefined;
  readonly path?: readonly number[] | undefined;
  readonly page?: number | undefined;
}

function resolveXlsxCellText(
  cell: {
    readonly value: unknown;
    readonly formula: string | null;
    readonly displayValue: string;
  },
  matchField: string | undefined,
): string | undefined {
  if (matchField === undefined) {
    return cell.displayValue;
  }
  switch (matchField) {
    case "display":
      return cell.displayValue;
    case "formula": {
      if (cell.formula === null || cell.formula === undefined) {
        return undefined;
      }
      return cell.formula.startsWith("=") ? cell.formula : `=${cell.formula}`;
    }
    case "raw":
    case "value": {
      if (cell.value === null || cell.value === undefined) return "";
      if (typeof cell.value === "string") return cell.value;
      if (typeof cell.value === "number" || typeof cell.value === "boolean") {
        return String(cell.value);
      }
      return JSON.stringify(cell.value);
    }
    case "text":
      return (
        cell.displayValue || (typeof cell.value === "string" ? cell.value : "")
      );
    default:
      return undefined;
  }
}

function findPptxObjectById(
  objects: readonly unknown[],
  objectId: string,
): Record<string, unknown> | undefined {
  for (const raw of objects) {
    if (!isRecord(raw)) continue;
    if (raw.id === objectId || raw.objectPath === objectId) {
      return raw;
    }
    if (Array.isArray(raw.children)) {
      const child = findPptxObjectById(raw.children, objectId);
      if (child) return child;
    }
  }
  return undefined;
}

export function blockMatchesLocation(
  block: ExtractedBlock,
  filters: LocationPreviewFilters,
): boolean {
  if (filters.part !== undefined) {
    const matchesPart =
      block.format === "docx"
        ? block.part === filters.part
        : block.format === "pptx"
          ? block.slidePart === filters.part
          : block.format === "xlsx"
            ? block.sheetId === filters.part || block.sheetName === filters.part
            : block.location.anchor.part === filters.part ||
              block.pageId === filters.part ||
              block.id === filters.part;
    if (!matchesPart) return false;
  }
  if (filters.sheet !== undefined) {
    if (
      block.format !== "xlsx" ||
      (block.sheetId !== filters.sheet && block.sheetName !== filters.sheet)
    ) {
      return false;
    }
  }
  if (filters.sheetId !== undefined) {
    if (block.format !== "xlsx" || block.sheetId !== filters.sheetId) {
      return false;
    }
  }
  if (filters.sheetName !== undefined) {
    if (block.format !== "xlsx" || block.sheetName !== filters.sheetName) {
      return false;
    }
  }
  if (filters.row !== undefined) {
    if (block.format !== "xlsx" || block.row !== filters.row) return false;
  }
  if (filters.path !== undefined) {
    if (block.format !== "docx" || !sameIntArray(block.path, filters.path)) {
      return false;
    }
  }
  if (filters.slideIndex !== undefined) {
    if (block.format !== "pptx" || block.slideIndex !== filters.slideIndex) {
      return false;
    }
  }
  if (filters.page !== undefined) {
    if (block.format === "pdf" && block.page !== filters.page + 1) return false;
    if (block.format === "pptx" && block.slideIndex !== filters.page + 1) {
      return false;
    }
    if (block.format === "xlsx" && block.sheetIndex !== filters.page) {
      return false;
    }
  }
  return true;
}

export interface ResolvedBlockTarget {
  readonly text: string;
  readonly location: ExtractedBlock["location"];
  readonly exactTarget: boolean;
}

export function resolveBlockTarget(
  block: ExtractedBlock,
  filters: LocationPreviewFilters,
): ResolvedBlockTarget | undefined {
  const hasXlsxCellSelector =
    filters.row !== undefined ||
    filters.col !== undefined ||
    filters.a1 !== undefined ||
    filters.matchField !== undefined;

  if (hasXlsxCellSelector) {
    if (block.format !== "xlsx") return undefined;
    const upperA1 = filters.a1?.toUpperCase();
    for (const cell of block.cells) {
      if (filters.row !== undefined && cell.row !== filters.row) continue;
      if (filters.col !== undefined && cell.col !== filters.col) continue;
      if (upperA1 !== undefined && cell.a1.toUpperCase() !== upperA1) continue;
      const cellText = resolveXlsxCellText(cell, filters.matchField);
      if (cellText === undefined) continue;
      return {
        text: cellText,
        location: {
          ...block.location,
          anchor: {
            sheetId: block.sheetId,
            row: cell.row,
            col: cell.col,
            a1: cell.a1,
            ...(filters.matchField !== undefined
              ? { matchField: filters.matchField }
              : {}),
          },
        },
        exactTarget: true,
      };
    }
    return undefined;
  }

  if (filters.objectId !== undefined) {
    if (block.format !== "pptx") return undefined;
    const obj = findPptxObjectById(block.objects, filters.objectId);
    if (!obj) return undefined;
    const text = typeof obj.text === "string" ? obj.text : "";
    const objectPath =
      typeof obj.objectPath === "string"
        ? obj.objectPath
        : block.location.anchor.objectPath;
    return {
      text,
      location: {
        ...block.location,
        anchor: {
          ...block.location.anchor,
          objectPath,
        },
      },
      exactTarget: true,
    };
  }

  return {
    text: block.text,
    location: block.location,
    exactTarget: false,
  };
}

export function validateBatchCommands(commands: readonly unknown[]): void {
  for (const cmd of commands) {
    if (
      !isRecord(cmd) ||
      typeof cmd.operation !== "string" ||
      cmd.operation.length === 0
    ) {
      throw new AgentError(
        "INVALID_INPUT",
        'Each batch command must be an object with a non-empty string "operation"',
      );
    }
  }
}

export async function executeLocationPreview(
  sessionCache: SessionCacheManager,
  args: Readonly<Record<string, unknown>>,
  signal: AbortSignal | undefined,
): Promise<{
  readonly data: Record<string, unknown>;
  readonly untrustedContent: true;
}> {
  const documentId = String(args.documentId);
  const requestedRev = Number(args.revision);
  const requestedContentVersion =
    typeof args.contentVersion === "string" ? args.contentVersion : undefined;
  const part = typeof args.part === "string" ? args.part : undefined;
  const sheet = typeof args.sheet === "string" ? args.sheet : undefined;
  const sheetId = typeof args.sheetId === "string" ? args.sheetId : undefined;
  const sheetName =
    typeof args.sheetName === "string" ? args.sheetName : undefined;
  const row = typeof args.row === "number" ? args.row : undefined;
  const col = typeof args.col === "number" ? args.col : undefined;
  const a1 = typeof args.a1 === "string" ? args.a1 : undefined;
  const matchField =
    typeof args.matchField === "string" ? args.matchField : undefined;
  const objectId =
    typeof args.objectId === "string" ? args.objectId : undefined;
  const slideIndex =
    typeof args.slideIndex === "number" ? args.slideIndex : undefined;
  const path =
    Array.isArray(args.path) && args.path.every((n) => typeof n === "number")
      ? (args.path as readonly number[])
      : undefined;
  const targetPage = typeof args.page === "number" ? args.page : undefined;
  const startUtf16 =
    typeof args.startUtf16 === "number" ? args.startUtf16 : undefined;
  const endUtf16 =
    typeof args.endUtf16 === "number" ? args.endUtf16 : undefined;

  if (endUtf16 !== undefined && startUtf16 === undefined) {
    throw new AgentError(
      "INVALID_INPUT",
      "endUtf16 requires startUtf16 to be specified",
    );
  }
  if (
    startUtf16 !== undefined &&
    endUtf16 !== undefined &&
    endUtf16 < startUtf16
  ) {
    throw new AgentError(
      "INVALID_INPUT",
      `Invalid UTF-16 range: endUtf16 (${endUtf16}) < startUtf16 (${startUtf16})`,
    );
  }

  return await sessionCache.withSession(documentId, signal, async (entry) => {
    const { session } = entry;
    const currentRev = externalRevisionOf(entry);
    if (requestedRev !== currentRev) {
      throw new AgentError(
        "STALE_CITATION",
        `Citation revision ${requestedRev} does not match current revision ${currentRev}`,
        { details: { expected: currentRev, actual: requestedRev } },
      );
    }

    const filters: LocationPreviewFilters = {
      part,
      sheet,
      sheetId,
      sheetName,
      row,
      col,
      a1,
      matchField,
      objectId,
      slideIndex,
      path,
      page: targetPage,
    };
    const hasExactSelector =
      row !== undefined ||
      col !== undefined ||
      a1 !== undefined ||
      matchField !== undefined ||
      objectId !== undefined ||
      path !== undefined ||
      part !== undefined;
    let matchedLocationBlockCount = 0;
    let matchedLocation: ExtractedBlock["location"] | undefined;
    let sliceText = "";
    let resolvedStart = 0;
    let resolvedEnd = 0;
    let truncated = false;
    let sawContentVersionMismatch = false;

    try {
      const startSlide =
        targetPage !== undefined
          ? targetPage + 1
          : slideIndex !== undefined && slideIndex >= 1
            ? slideIndex
            : undefined;
      const iter = session.blocks({
        ...(targetPage !== undefined
          ? {
              startPage: targetPage + 1,
              startSheetIndex: targetPage,
            }
          : {}),
        ...(startSlide !== undefined ? { startSlide } : {}),
        ...(signal !== undefined ? { signal } : {}),
      });
      for await (const block of iter) {
        if (targetPage !== undefined) {
          if (block.format === "pdf" && block.page > targetPage + 1) break;
          if (block.format === "pptx" && block.slideIndex > targetPage + 1) {
            break;
          }
          if (block.format === "xlsx" && block.sheetIndex > targetPage) break;
        }
        if (
          slideIndex !== undefined &&
          block.format === "pptx" &&
          block.slideIndex > slideIndex
        ) {
          break;
        }
        if (!blockMatchesLocation(block, filters)) continue;
        if (
          requestedContentVersion !== undefined &&
          block.location.contentVersion !== requestedContentVersion
        ) {
          sawContentVersionMismatch = true;
          continue;
        }
        const resolved = resolveBlockTarget(block, filters);
        if (!resolved) continue;
        matchedLocationBlockCount += 1;
        const text = resolved.text;
        if (startUtf16 !== undefined) {
          const sliceEnd = endUtf16 ?? text.length;
          if (startUtf16 > text.length || sliceEnd > text.length) {
            continue;
          }
          matchedLocation = resolved.location;
          const rawSlice = text.slice(startUtf16, sliceEnd);
          truncated = rawSlice.length > MAX_PREVIEW_CHARS;
          sliceText = truncated
            ? rawSlice.slice(0, MAX_PREVIEW_CHARS)
            : rawSlice;
          resolvedStart = startUtf16;
          resolvedEnd = sliceEnd;
          break;
        }
        if (text.length > 0 || hasExactSelector || resolved.exactTarget) {
          matchedLocation = resolved.location;
          truncated = text.length > MAX_PREVIEW_CHARS;
          sliceText = truncated ? text.slice(0, MAX_PREVIEW_CHARS) : text;
          resolvedStart = 0;
          resolvedEnd = text.length;
          break;
        }
      }
    } catch (error) {
      if (error instanceof AgentError) throw error;
      const msg = error instanceof Error ? error.message : String(error);
      if (msg.includes("out of range") || msg.includes("invalid-page")) {
        throw new AgentError(
          "STALE_CITATION",
          `Citation page ${targetPage} is out of range`,
        );
      }
      throw error;
    }

    if (!matchedLocation) {
      if (sawContentVersionMismatch && matchedLocationBlockCount === 0) {
        throw new AgentError(
          "STALE_CITATION",
          "Citation contentVersion does not match current document version",
          { details: { contentVersion: requestedContentVersion } },
        );
      }
      if (matchedLocationBlockCount > 0 && startUtf16 !== undefined) {
        throw new AgentError(
          "INVALID_INPUT",
          `UTF-16 range [${startUtf16}, ${endUtf16 ?? "end"}] is out of bounds for matching block(s)`,
        );
      }
      throw new AgentError(
        "STALE_CITATION",
        "Citation location could not be resolved in current document",
        {
          details: {
            documentId,
            revision: currentRev,
            ...(part !== undefined ? { part } : {}),
            ...(sheet !== undefined ? { sheet } : {}),
            ...(sheetId !== undefined ? { sheetId } : {}),
            ...(sheetName !== undefined ? { sheetName } : {}),
            ...(row !== undefined ? { row } : {}),
            ...(col !== undefined ? { col } : {}),
            ...(a1 !== undefined ? { a1 } : {}),
            ...(matchField !== undefined ? { matchField } : {}),
            ...(objectId !== undefined ? { objectId } : {}),
            ...(slideIndex !== undefined ? { slideIndex } : {}),
            ...(path !== undefined ? { path } : {}),
            ...(targetPage !== undefined ? { page: targetPage } : {}),
          },
        },
      );
    }

    const responseLocation =
      matchedLocation.revision !== undefined
        ? { ...matchedLocation, revision: currentRev }
        : matchedLocation;
    return {
      data: {
        documentId,
        revision: currentRev,
        ...(responseLocation.contentVersion !== undefined
          ? { contentVersion: responseLocation.contentVersion }
          : {}),
        preview: sliceText,
        startUtf16: resolvedStart,
        endUtf16: resolvedEnd,
        truncated,
        location: responseLocation,
      },
      untrustedContent: true,
    };
  });
}

export function storePendingPreview(
  entry: CachedSession,
  preview: NodeTransactionPreview,
  meta: {
    readonly documentId: string;
    readonly fullPath: string;
    readonly label: string;
    readonly canonicalCommandsJson: string;
  },
): PendingCandidate | undefined {
  if (preview.candidateId === undefined) return undefined;
  const token = mintCandidateToken();
  const record: PendingCandidate = {
    token,
    documentId: meta.documentId,
    fullPath: meta.fullPath,
    sessionGeneration: entry.sessionGeneration,
    baseRevision: preview.baseRevision,
    label: meta.label,
    canonicalCommandsJson: meta.canonicalCommandsJson,
    preview,
  };
  while (entry.pendingPreviews.size >= MAX_PENDING_PREVIEWS) {
    const oldest = entry.pendingPreviews.keys().next();
    if (oldest.done) break;
    entry.pendingPreviews.delete(oldest.value);
  }
  entry.pendingPreviews.set(token, record);
  return record;
}

export function takeVerifiedPendingCandidate(
  entry: CachedSession,
  params: {
    readonly candidateId: string;
    readonly documentId: string;
    readonly fullPath: string;
    readonly label: string;
    readonly canonicalCommandsJson: string;
  },
): PendingCandidate {
  const pending = entry.pendingPreviews.get(params.candidateId);
  if (!pending) {
    throw new AgentError(
      "STALE_REVISION",
      `Candidate "${params.candidateId}" is missing or expired; re-run apply_batch with dryRun: true`,
      { details: { candidateId: params.candidateId } },
    );
  }
  if (
    pending.sessionGeneration !== entry.sessionGeneration ||
    pending.documentId !== params.documentId ||
    pending.fullPath !== params.fullPath
  ) {
    entry.pendingPreviews.delete(params.candidateId);
    throw new AgentError(
      "STALE_REVISION",
      `Candidate "${params.candidateId}" belongs to a closed or different session; re-run apply_batch with dryRun: true`,
      { details: { candidateId: params.candidateId } },
    );
  }
  if (pending.baseRevision !== entry.session.revision) {
    entry.pendingPreviews.delete(params.candidateId);
    const expectedExt = entry.revisionOffset + pending.baseRevision;
    const currentExt = externalRevisionOf(entry);
    throw new AgentError(
      "STALE_REVISION",
      `Candidate "${params.candidateId}" baseRevision ${expectedExt} does not match current revision ${currentExt}`,
    );
  }
  if (pending.label !== params.label) {
    throw new AgentError(
      "INVALID_INPUT",
      `Candidate "${params.candidateId}" label "${pending.label}" does not match "${params.label}"`,
    );
  }
  if (pending.canonicalCommandsJson !== params.canonicalCommandsJson) {
    throw new AgentError(
      "INVALID_INPUT",
      `Candidate "${params.candidateId}" commands do not match previewed commands`,
    );
  }
  entry.pendingPreviews.delete(params.candidateId);
  return pending;
}

export interface SessionCacheManager {
  withSession<T>(
    documentId: string,
    signal: AbortSignal | undefined,
    fn: (entry: CachedSession, fullPath: string) => Promise<T>,
  ): Promise<T>;
  isCurrent(entry: CachedSession): boolean;
  recordRevision(entry: CachedSession): void;
  evictAndClose(entry: CachedSession): Promise<void>;
  dispose(): Promise<void>;
}

/**
 * Bounded LRU cache of open `@wasmoffice/node` document sessions with
 * per-path serialization, external modification detection via file fingerprint,
 * and monotonic logical revisions across reloads/evictions.
 */
export function createSessionCache(
  workspace: WorkspaceGuard,
  maxSessions = MAX_CACHED_SESSIONS,
): SessionCacheManager {
  const cache = new Map<string, CachedSession>();
  const pathLocks = new Map<string, Promise<void>>();
  const pathRevisionOffsets = new Map<string, number>();
  const pathMaxExternalRevisions = new Map<string, number>();
  let nextSessionGeneration = 1;
  let disposed = false;

  const recordExternalRevision = (
    fullPath: string,
    externalRev: number,
  ): void => {
    const prev = pathMaxExternalRevisions.get(fullPath);
    if (prev === undefined || externalRev > prev) {
      pathMaxExternalRevisions.set(fullPath, externalRev);
    }
  };

  const recordRevision = (entry: CachedSession): void => {
    recordExternalRevision(entry.fullPath, externalRevisionOf(entry));
  };

  const closeEntry = async (entry: CachedSession): Promise<void> => {
    recordRevision(entry);
    entry.sessionGeneration += 1;
    entry.pendingPreviews.clear();
    entry.hasUndoHistory = false;
    await entry.session.close().catch(() => undefined);
  };

  const evictAndClose = async (entry: CachedSession): Promise<void> => {
    if (cache.get(entry.fullPath) === entry) {
      cache.delete(entry.fullPath);
    }
    await closeEntry(entry);
  };

  const evictIdle = async (): Promise<void> => {
    const victims: CachedSession[] = [];
    while (cache.size > maxSessions) {
      let victim: CachedSession | undefined;
      for (const candidate of cache.values()) {
        if (candidate.inUse === 0) {
          victim = candidate;
          break;
        }
      }
      if (!victim) break;
      cache.delete(victim.fullPath);
      victims.push(victim);
    }
    if (victims.length > 0) {
      await Promise.allSettled(victims.map((entry) => closeEntry(entry)));
    }
  };

  const withPathLock = async <T>(
    fullPath: string,
    fn: () => Promise<T>,
  ): Promise<T> => {
    const prev = pathLocks.get(fullPath) ?? Promise.resolve();
    let release!: () => void;
    const current = new Promise<void>((resolve) => {
      release = resolve;
    });
    const tail = prev.then(
      () => current,
      () => current,
    );
    pathLocks.set(fullPath, tail);
    await prev.catch(() => undefined);
    try {
      return await fn();
    } finally {
      release();
      if (pathLocks.get(fullPath) === tail) {
        pathLocks.delete(fullPath);
      }
    }
  };

  return {
    async withSession<T>(
      documentId: string,
      signal: AbortSignal | undefined,
      fn: (entry: CachedSession, fullPath: string) => Promise<T>,
    ): Promise<T> {
      if (disposed) {
        throw new AgentError("CANCELLED", "Document runtime is disposed", {
          retryable: false,
        });
      }
      const fullPath = await workspace.resolveReadPath(documentId);
      const fmt = inferFormatFromPath(fullPath);
      if (fmt === "unknown") {
        throw new AgentError(
          "INVALID_INPUT",
          `Unsupported document format: ${documentId}`,
        );
      }
      return await withPathLock(fullPath, async () => {
        if (disposed) {
          throw new AgentError("CANCELLED", "Document runtime is disposed", {
            retryable: false,
          });
        }
        const diskFp = await readFingerprint(fullPath);
        let entry = cache.get(fullPath);
        if (
          entry &&
          (entry.session.isClosed ||
            !sameFingerprint(entry.fingerprint, diskFp))
        ) {
          cache.delete(fullPath);
          await closeEntry(entry);
          entry = undefined;
        }
        if (!entry) {
          const openOpts = signal !== undefined ? { signal } : undefined;
          const session = await openDocument(fullPath, openOpts);
          const prevMax = pathMaxExternalRevisions.get(fullPath);
          const revisionOffset =
            prevMax === undefined ? 0 : Math.max(prevMax + 1, 1);
          pathRevisionOffsets.set(fullPath, revisionOffset);
          entry = {
            fullPath,
            session,
            revisionOffset,
            sessionGeneration: nextSessionGeneration++,
            fingerprint: diskFp,
            hasUndoHistory: false,
            inUse: 0,
            pendingPreviews: new Map(),
          };
          recordRevision(entry);
        } else {
          cache.delete(fullPath);
        }
        cache.set(fullPath, entry);
        entry.inUse += 1;
        try {
          await evictIdle();
          return await fn(entry, fullPath);
        } finally {
          recordRevision(entry);
          entry.inUse = Math.max(0, entry.inUse - 1);
          if (!disposed) {
            await evictIdle();
          }
        }
      });
    },
    isCurrent: (entry: CachedSession) => cache.get(entry.fullPath) === entry,
    recordRevision,
    evictAndClose,
    async dispose(): Promise<void> {
      disposed = true;
      await Promise.allSettled(pathLocks.values());
      const entries = [...cache.values()];
      cache.clear();
      await Promise.allSettled(entries.map((e) => closeEntry(e)));
    },
  };
}
