import { existsSync } from "node:fs";
import { readFile, rename, unlink, writeFile } from "node:fs/promises";
import path from "node:path";
import {
  AgentError,
  decodeBase64,
  type SkillRegistry,
  type DeckSessionSnapshot,
  type ResolvedDeckElement,
  type ResolvedDeckPage,
  type ToolExecutionResult,
} from "@wasmoffice/agent-core";
import {
  WorkspaceGuard,
  buildDeckPptx,
  createDocumentRuntime,
  loadSkillsFromDirectory,
  type DocumentRuntime,
} from "@wasmoffice/agent-mcp";
import {
  inferLiveFormat,
  type LiveActivityState,
  type LiveDocumentEntry,
  type LiveDocumentFormat,
  type LiveSessionSnapshot,
  type LiveSessionStatus,
  type LiveSseEvent,
  type LiveTargetLocation,
  type LiveTimelineEntry,
} from "../live-protocol.js";

const MAX_TIMELINE_ENTRIES = 40;
const WRITE_TOOLS: ReadonlySet<string> = new Set([
  "deck_start",
  "deck_page",
  "deck_build",
  "deck_replace",
  "replace_text",
  "apply_batch",
]);

interface LiveDeckBytes {
  bytes: Uint8Array;
  revision: number;
  slideCount: number;
  name: string;
}

interface SessionBucket {
  readonly sessionId: string;
  openRev: number;
  revision: number;
  status: LiveSessionStatus;
  activeDocumentKey?: string | undefined;
  activity?: LiveActivityState | undefined;
  error?: string | undefined;
  workspaceRoot?: string | undefined;
  runtime?: DocumentRuntime | undefined;
  runtimeRoot?: string | undefined;
  readonly documents: Map<string, LiveDocumentEntry>;
  readonly timeline: LiveTimelineEntry[];
  readonly liveDeckBytes: Map<string, LiveDeckBytes>;
  readonly subscribers: Set<(event: LiveSseEvent) => void>;
}

export interface TrackToolCallParams {
  readonly sessionId: string;
  readonly workspaceRoot: string;
  readonly toolName: string;
  readonly sourceTool: string;
  readonly args: Readonly<Record<string, unknown>>;
  readonly callId: string;
  readonly run: () => Promise<ToolExecutionResult>;
}

export interface ReadDocumentBytesResult {
  readonly bytes: Uint8Array;
  readonly format: LiveDocumentFormat;
  readonly name: string;
  readonly revision: number;
}

export interface WriteDocumentBytesResult {
  readonly format: LiveDocumentFormat;
  readonly name: string;
  readonly relativePath: string;
  readonly revision: number;
}

export interface WasmOfficeLiveHubOptions {
  readonly skillsDir?: string | undefined;
  readonly clock?: (() => string) | undefined;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function sanitizeDeckFileName(title: string): string {
  const cleaned = title
    .trim()
    .replaceAll(/[\\/:*?"<>|]+/g, "-")
    .replaceAll(/\s+/g, "-")
    .replaceAll(/-+/g, "-")
    .replace(/^-|-$/g, "")
    .slice(0, 64);
  return cleaned.length > 0 ? `${cleaned}.pptx` : "deck.pptx";
}

function buildActivityLabel(
  sourceTool: string,
  args: Readonly<Record<string, unknown>>,
  existingDoc: LiveDocumentEntry | undefined,
): {
  label: string;
  targetLabel?: string;
  stepIndex?: number;
  stepTotal?: number;
} {
  if (sourceTool === "deck_start") {
    const title = typeof args.title === "string" ? args.title.trim() : "";
    const outline = Array.isArray(args.outline) ? args.outline.length : 0;
    return {
      label: title
        ? `正在初始化演示文稿：${title}（共 ${outline} 页）`
        : `正在初始化演示文稿（共 ${outline} 页）`,
      ...(outline > 0 ? { stepIndex: 0, stepTotal: outline } : {}),
    };
  }
  if (sourceTool === "deck_page" || sourceTool === "deck_replace") {
    const pageIndex =
      typeof args.pageIndex === "number" && Number.isFinite(args.pageIndex)
        ? Math.max(0, Math.floor(args.pageIndex))
        : 0;
    const total = existingDoc?.totalPlannedPages;
    const title = typeof args.title === "string" ? args.title.trim() : "";
    const verb = sourceTool === "deck_replace" ? "正在重绘" : "正在绘制";
    const progress =
      total !== undefined && total > 0
        ? `第 ${pageIndex + 1}/${total} 页`
        : `第 ${pageIndex + 1} 页`;
    return {
      label: title ? `${verb}${progress}：${title}` : `${verb}${progress}`,
      targetLabel: progress,
      stepIndex: pageIndex + 1,
      ...(total !== undefined ? { stepTotal: total } : {}),
    };
  }
  if (sourceTool === "deck_build") {
    return { label: "正在打包生成最终 PPTX 文件" };
  }
  if (sourceTool === "replace_text") {
    return { label: "正在执行文本替换" };
  }
  if (sourceTool === "apply_batch") {
    const label = typeof args.label === "string" ? args.label.trim() : "";
    return { label: label ? `正在应用批量修改：${label}` : "正在应用批量修改" };
  }
  return { label: `正在执行 ${sourceTool}` };
}

function restoreJsonSafePage(
  page: DeckSessionSnapshot["pages"][number]["page"],
): ResolvedDeckPage {
  return {
    ...page,
    elements: page.elements.map((el): ResolvedDeckElement => {
      if (el.type !== "image") return el;
      const hasBytes = "bytesBase64" in el && el.bytesBase64 !== undefined;
      const hasSvg = "svgBytesBase64" in el && el.svgBytesBase64 !== undefined;
      if (!hasBytes && !hasSvg) return el;
      const { bytesBase64, svgBytesBase64, ...rest } = el;
      const out: Extract<ResolvedDeckElement, { type: "image" }> = { ...rest };
      if (bytesBase64 !== undefined) out.bytes = decodeBase64(bytesBase64);
      if (svgBytesBase64 !== undefined) {
        out.svgBytes = decodeBase64(svgBytesBase64);
      }
      return out;
    }),
  };
}

function extractTargetLocation(
  format: LiveDocumentFormat,
  sourceTool: string,
  args: Readonly<Record<string, unknown>>,
): LiveTargetLocation | undefined {
  if (format === "pptx") {
    const slideIndex =
      typeof args.pageIndex === "number"
        ? args.pageIndex
        : typeof args.slideIndex === "number"
          ? args.slideIndex
          : undefined;
    return slideIndex !== undefined ? { format, slideIndex } : undefined;
  }
  if (format === "docx") {
    const query =
      typeof args.search === "string" && args.search.length > 0
        ? args.search
        : undefined;
    return query !== undefined ? { format, query } : { format };
  }
  if (format === "xlsx") {
    let sheetName =
      typeof args.sheetName === "string"
        ? args.sheetName
        : typeof args.sheet === "string"
          ? args.sheet
          : undefined;
    let cellRef =
      typeof args.a1 === "string"
        ? args.a1
        : typeof args.cell === "string"
          ? args.cell
          : undefined;
    if (sourceTool === "apply_batch" && Array.isArray(args.commands)) {
      const first = args.commands.find(isRecord);
      if (first) {
        if (!sheetName && typeof first.sheet === "string") {
          sheetName = first.sheet;
        }
        if (!cellRef && typeof first.cell === "string") {
          cellRef = first.cell;
        }
      }
    }
    return {
      format,
      ...(sheetName !== undefined ? { sheetName } : {}),
      ...(cellRef !== undefined ? { cellRef } : {}),
    };
  }
  const page = typeof args.page === "number" ? args.page : undefined;
  return page !== undefined ? { format, page } : { format };
}

function toPosixRelative(rootDir: string, filePath: string): string {
  return path.relative(rootDir, filePath).split(path.sep).join("/");
}

/**
 * Tracks per-session DSH WasmOffice runtimes, incrementally compiled PPTX deck
 * previews, live editing activity, and SSE fan-out subscribers.
 */
export class WasmOfficeLiveHub {
  private readonly buckets = new Map<string, SessionBucket>();
  private readonly clock: () => string;
  private readonly skillsDir: string | undefined;
  private skillRegistry: SkillRegistry | undefined;

  constructor(options: WasmOfficeLiveHubOptions = {}) {
    this.clock = options.clock ?? (() => new Date().toISOString());
    this.skillsDir = options.skillsDir;
  }

  private getOrCreateBucket(sessionId: string): SessionBucket {
    let bucket = this.buckets.get(sessionId);
    if (!bucket) {
      bucket = {
        sessionId,
        openRev: 0,
        revision: 0,
        status: "idle",
        documents: new Map(),
        timeline: [],
        liveDeckBytes: new Map(),
        subscribers: new Set(),
      };
      this.buckets.set(sessionId, bucket);
    }
    return bucket;
  }

  private buildSnapshot(bucket: SessionBucket): LiveSessionSnapshot {
    return {
      sessionId: bucket.sessionId,
      openRev: bucket.openRev,
      revision: bucket.revision,
      status: bucket.status,
      ...(bucket.activeDocumentKey !== undefined
        ? { activeDocumentKey: bucket.activeDocumentKey }
        : {}),
      ...(bucket.activity !== undefined ? { activity: bucket.activity } : {}),
      documents: [...bucket.documents.values()].sort((a, b) =>
        b.updatedAt.localeCompare(a.updatedAt),
      ),
      timeline: [...bucket.timeline],
      ...(bucket.error !== undefined ? { error: bucket.error } : {}),
    };
  }

  private emit(bucket: SessionBucket, event: LiveSseEvent): void {
    for (const listener of bucket.subscribers) {
      try {
        listener(event);
      } catch {
        /* Isolate subscriber errors from host tool execution. */
      }
    }
  }

  private pushTimeline(bucket: SessionBucket, entry: LiveTimelineEntry): void {
    bucket.timeline.push(entry);
    if (bucket.timeline.length > MAX_TIMELINE_ENTRIES) {
      bucket.timeline.splice(0, bucket.timeline.length - MAX_TIMELINE_ENTRIES);
    }
  }

  private async resolveSkills(): Promise<SkillRegistry | undefined> {
    if (this.skillRegistry) return this.skillRegistry;
    if (!this.skillsDir || !existsSync(this.skillsDir)) return undefined;
    try {
      const loaded = await loadSkillsFromDirectory({
        skillsDir: this.skillsDir,
        approved: true,
      });
      this.skillRegistry = loaded.registry;
      return this.skillRegistry;
    } catch {
      return undefined;
    }
  }

  getSnapshot(sessionId: string): LiveSessionSnapshot {
    return this.buildSnapshot(this.getOrCreateBucket(sessionId));
  }

  subscribe(
    sessionId: string,
    listener: (event: LiveSseEvent) => void,
  ): () => void {
    const bucket = this.getOrCreateBucket(sessionId);
    bucket.subscribers.add(listener);
    return () => {
      bucket.subscribers.delete(listener);
    };
  }

  async ensureRuntime(
    sessionId: string,
    workspaceRoot: string,
  ): Promise<DocumentRuntime> {
    const bucket = this.getOrCreateBucket(sessionId);
    const resolvedRoot = path.resolve(workspaceRoot);
    if (bucket.runtime && bucket.runtimeRoot === resolvedRoot) {
      return bucket.runtime;
    }
    if (bucket.runtime) {
      void bucket.runtime.dispose().catch(() => {});
    }
    const workspace = new WorkspaceGuard({
      rootDir: resolvedRoot,
      allowWrites: true,
    });
    const skills = await this.resolveSkills();
    const runtime = createDocumentRuntime({
      workspace,
      defaultRenderOutDir: ".wasmoffice-renders",
      ...(skills !== undefined ? { skills } : {}),
      clock: this.clock,
    });
    bucket.workspaceRoot = workspace.rootDir;
    bucket.runtimeRoot = resolvedRoot;
    bucket.runtime = runtime;
    return runtime;
  }

  async trackToolCall(
    params: TrackToolCallParams,
  ): Promise<ToolExecutionResult> {
    const bucket = this.getOrCreateBucket(params.sessionId);
    bucket.workspaceRoot = params.workspaceRoot;
    const isMutating = WRITE_TOOLS.has(params.sourceTool);
    const now = this.clock();

    const deckIdArg =
      typeof params.args.deckId === "string" ? params.args.deckId : undefined;
    const existingDoc = deckIdArg
      ? bucket.documents.get(`deck:${deckIdArg}`)
      : undefined;
    const activityInfo = buildActivityLabel(
      params.sourceTool,
      params.args,
      existingDoc,
    );

    const timelineEntry: LiveTimelineEntry = {
      id: params.callId,
      toolName: params.toolName,
      label: activityInfo.label,
      status: "running",
      ...(existingDoc ? { documentKey: existingDoc.key } : {}),
      startedAt: now,
    };

    if (isMutating) {
      bucket.status = "editing";
      bucket.error = undefined;
      bucket.openRev += 1;
      bucket.activity = {
        callId: params.callId,
        toolName: params.toolName,
        label: activityInfo.label,
        ...(activityInfo.targetLabel !== undefined
          ? { targetLabel: activityInfo.targetLabel }
          : {}),
        ...(activityInfo.stepIndex !== undefined
          ? { stepIndex: activityInfo.stepIndex }
          : {}),
        ...(activityInfo.stepTotal !== undefined
          ? { stepTotal: activityInfo.stepTotal }
          : {}),
        startedAt: now,
        updatedAt: now,
      };
      this.pushTimeline(bucket, timelineEntry);
      this.emit(bucket, {
        type: "state",
        snapshot: this.buildSnapshot(bucket),
      });
    }

    try {
      const result = await params.run();
      const finishedAt = this.clock();
      let updatedDocKey: string | undefined;

      if (isMutating) {
        updatedDocKey = await this.recordMutationResult(
          bucket,
          params,
          result,
          finishedAt,
        );
        const target = bucket.timeline.find((t) => t.id === params.callId);
        if (target) {
          const next: LiveTimelineEntry = {
            ...target,
            status: "done",
            ...(result.receipt?.summary !== undefined
              ? { summary: result.receipt.summary }
              : {}),
            ...(updatedDocKey !== undefined
              ? { documentKey: updatedDocKey }
              : {}),
            ...(updatedDocKey !== undefined &&
            bucket.documents.get(updatedDocKey)?.activePageIndex !== undefined
              ? {
                  activePageIndex:
                    bucket.documents.get(updatedDocKey)?.activePageIndex,
                }
              : {}),
            finishedAt,
          };
          const idx = bucket.timeline.indexOf(target);
          if (idx >= 0) bucket.timeline[idx] = next;
        }
        bucket.activity = undefined;
        bucket.status = "ready";
        if (updatedDocKey !== undefined) {
          this.emit(bucket, {
            type: "document_updated",
            snapshot: this.buildSnapshot(bucket),
            documentKey: updatedDocKey,
            revision: bucket.revision,
          });
        } else {
          this.emit(bucket, {
            type: "state",
            snapshot: this.buildSnapshot(bucket),
          });
        }
      }
      return result;
    } catch (error) {
      if (isMutating) {
        const finishedAt = this.clock();
        const message = error instanceof Error ? error.message : String(error);
        const target = bucket.timeline.find((t) => t.id === params.callId);
        if (target) {
          const idx = bucket.timeline.indexOf(target);
          if (idx >= 0) {
            bucket.timeline[idx] = {
              ...target,
              status: "error",
              summary: message,
              finishedAt,
            };
          }
        }
        bucket.activity = undefined;
        bucket.status = "error";
        bucket.error = message;
        this.emit(bucket, {
          type: "state",
          snapshot: this.buildSnapshot(bucket),
        });
      }
      throw error;
    }
  }

  private async recordMutationResult(
    bucket: SessionBucket,
    params: TrackToolCallParams,
    result: ToolExecutionResult,
    timestamp: string,
  ): Promise<string | undefined> {
    const data = isRecord(result.data) ? result.data : {};
    if (params.sourceTool === "deck_start") {
      const deckId = typeof data.deckId === "string" ? data.deckId : undefined;
      if (!deckId) return undefined;
      const key = `deck:${deckId}`;
      const title =
        typeof params.args.title === "string" ? params.args.title : deckId;
      const pageCount =
        typeof data.pageCount === "number" ? data.pageCount : undefined;
      bucket.revision += 1;
      bucket.activeDocumentKey = key;
      bucket.documents.set(key, {
        key,
        kind: "deck",
        format: "pptx",
        name: sanitizeDeckFileName(title),
        deckId,
        revision: bucket.revision,
        updatedAt: timestamp,
        slideCount: 0,
        ...(pageCount !== undefined ? { totalPlannedPages: pageCount } : {}),
      });
      return undefined;
    }

    if (
      params.sourceTool === "deck_page" ||
      params.sourceTool === "deck_replace"
    ) {
      const deckId =
        typeof params.args.deckId === "string"
          ? params.args.deckId
          : typeof data.deckId === "string"
            ? data.deckId
            : undefined;
      if (!deckId) return undefined;
      const key = `deck:${deckId}`;
      const deckState = bucket.runtime?.decks.get(deckId);
      const requestedPageIndex =
        typeof params.args.pageIndex === "number"
          ? params.args.pageIndex
          : undefined;
      const prev = bucket.documents.get(key);
      let slideCount = prev?.slideCount ?? 0;
      let activePageIndex = prev?.activePageIndex;

      if (deckState) {
        const snapshot = deckState.manager.snapshot();
        const sorted = [...snapshot.pages].sort(
          (a, b) => a.pageIndex - b.pageIndex,
        );
        slideCount = sorted.length;
        if (requestedPageIndex !== undefined) {
          const pos = sorted.findIndex(
            (p) => p.pageIndex === requestedPageIndex,
          );
          activePageIndex = pos >= 0 ? pos : requestedPageIndex;
        }
        try {
          let bytes: Uint8Array | undefined;
          if (
            params.sourceTool === "deck_replace" &&
            deckState.pptxBytes !== undefined
          ) {
            bytes = deckState.pptxBytes;
          } else if (sorted.length > 0) {
            const pages = sorted.map((entry) =>
              restoreJsonSafePage(entry.page),
            );
            const artifact = await buildDeckPptx(pages);
            bytes = artifact.pptxBytes;
          }
          if (bytes !== undefined) {
            bucket.revision += 1;
            const deckName =
              prev?.name ??
              sanitizeDeckFileName(snapshot.outline?.topic ?? deckId);
            bucket.liveDeckBytes.set(deckId, {
              bytes,
              revision: bucket.revision,
              slideCount,
              name: deckName,
            });
            bucket.activeDocumentKey = key;
            const pageTitle =
              typeof params.args.title === "string"
                ? params.args.title.trim()
                : "";
            const pageNum =
              activePageIndex !== undefined ? activePageIndex + 1 : slideCount;
            const lastChangeSummary = pageTitle
              ? `已更新第 ${pageNum} 页：${pageTitle}`
              : `已更新第 ${pageNum} 页`;
            bucket.documents.set(key, {
              ...(prev ?? {
                key,
                kind: "deck" as const,
                format: "pptx" as const,
                name: deckName,
                deckId,
              }),
              revision: bucket.revision,
              updatedAt: timestamp,
              slideCount,
              lastChangeSummary,
              ...(snapshot.outline?.pages.length !== undefined
                ? { totalPlannedPages: snapshot.outline.pages.length }
                : {}),
              ...(activePageIndex !== undefined ? { activePageIndex } : {}),
              targetLocation: {
                format: "pptx",
                ...(activePageIndex !== undefined
                  ? { slideIndex: activePageIndex }
                  : {}),
              },
            });
            return key;
          }
        } catch {
          /* Keep tool execution successful even if partial live preview fails. */
        }
      }
      return undefined;
    }

    if (params.sourceTool === "deck_build") {
      const deckId =
        typeof params.args.deckId === "string"
          ? params.args.deckId
          : typeof data.deckId === "string"
            ? data.deckId
            : undefined;
      if (!deckId) return undefined;
      const key = `deck:${deckId}`;
      const prev = bucket.documents.get(key);
      const deckState = bucket.runtime?.decks.get(deckId);
      const outputPath =
        typeof data.outputPath === "string"
          ? data.outputPath
          : deckState?.outputPath;
      const relativePath =
        outputPath && bucket.workspaceRoot
          ? toPosixRelative(bucket.workspaceRoot, outputPath)
          : undefined;
      const slideCount =
        typeof data.slideCount === "number"
          ? data.slideCount
          : (prev?.slideCount ?? 0);
      bucket.revision += 1;
      if (deckState?.pptxBytes !== undefined) {
        const deckName =
          (relativePath ? path.posix.basename(relativePath) : undefined) ??
          prev?.name ??
          `${deckId}.pptx`;
        bucket.liveDeckBytes.set(deckId, {
          bytes: deckState.pptxBytes,
          revision: bucket.revision,
          slideCount,
          name: deckName,
        });
      }
      const nextKey = relativePath ? `file:${relativePath}` : key;
      const entry: LiveDocumentEntry = {
        key: nextKey,
        kind: relativePath ? "file" : "deck",
        format: "pptx",
        name:
          (relativePath ? path.posix.basename(relativePath) : undefined) ??
          prev?.name ??
          `${deckId}.pptx`,
        ...(relativePath ? { relativePath } : {}),
        deckId,
        revision: bucket.revision,
        updatedAt: timestamp,
        slideCount,
        ...(prev?.totalPlannedPages !== undefined
          ? { totalPlannedPages: prev.totalPlannedPages }
          : {}),
        ...(prev?.activePageIndex !== undefined
          ? { activePageIndex: prev.activePageIndex }
          : {}),
      };
      bucket.documents.set(nextKey, entry);
      if (relativePath && bucket.documents.has(key)) {
        bucket.documents.delete(key);
      }
      bucket.activeDocumentKey = nextKey;
      return nextKey;
    }

    // Document edits: replace_text / apply_batch
    const docId =
      typeof params.args.documentId === "string"
        ? params.args.documentId
        : typeof data.documentId === "string"
          ? data.documentId
          : undefined;
    if (!docId) return undefined;
    let relativePath = docId;
    if (bucket.runtime && bucket.workspaceRoot) {
      try {
        const resolved = await bucket.runtime.workspace.resolveReadPath(docId);
        relativePath = toPosixRelative(bucket.workspaceRoot, resolved);
      } catch {
        /* Fallback to raw documentId if path lookup fails. */
      }
    }
    const format = inferLiveFormat(relativePath);
    if (!format) return undefined;
    const key = `file:${relativePath}`;
    bucket.revision += 1;
    bucket.activeDocumentKey = key;
    const targetLocation = extractTargetLocation(
      format,
      params.sourceTool,
      params.args,
    );
    const lastChangeSummary =
      params.sourceTool === "replace_text"
        ? "已执行文本替换"
        : typeof params.args.label === "string" && params.args.label.trim()
          ? `已应用：${params.args.label.trim()}`
          : "已更新文档内容";
    bucket.documents.set(key, {
      key,
      kind: "file",
      format,
      name: path.posix.basename(relativePath),
      relativePath,
      revision: bucket.revision,
      updatedAt: timestamp,
      lastChangeSummary,
      ...(targetLocation !== undefined ? { targetLocation } : {}),
    });
    return key;
  }

  observeSessionEvent(
    sessionId: string,
    workspaceRoot: string | undefined,
    event: unknown,
  ): void {
    if (!isRecord(event) || !workspaceRoot) return;
    const candidates: string[] = [];
    const scanValue = (val: unknown): void => {
      if (typeof val === "string") {
        if (/\.(?:pptx|docx|xlsx|pdf)$/i.test(val.trim())) {
          candidates.push(val.trim());
        }
        return;
      }
      if (isRecord(val)) {
        for (const field of ["path", "file", "filePath", "outputPath"]) {
          if (typeof val[field] === "string") scanValue(val[field]);
        }
      }
    };
    scanValue(event.args);
    scanValue(event.arguments);
    scanValue(event.result);
    if (candidates.length === 0) return;
    const bucket = this.getOrCreateBucket(sessionId);
    bucket.workspaceRoot = path.resolve(workspaceRoot);
    for (const candidate of candidates) {
      const abs = path.isAbsolute(candidate)
        ? path.resolve(candidate)
        : path.resolve(bucket.workspaceRoot, candidate);
      if (!existsSync(abs)) continue;
      const format = inferLiveFormat(abs);
      if (!format) continue;
      const rel = toPosixRelative(bucket.workspaceRoot, abs);
      if (rel.startsWith("..") || path.isAbsolute(rel)) continue;
      const key = `file:${rel}`;
      bucket.revision += 1;
      bucket.activeDocumentKey = key;
      bucket.documents.set(key, {
        key,
        kind: "file",
        format,
        name: path.posix.basename(rel),
        relativePath: rel,
        revision: bucket.revision,
        updatedAt: this.clock(),
      });
      this.emit(bucket, {
        type: "document_updated",
        snapshot: this.buildSnapshot(bucket),
        documentKey: key,
        revision: bucket.revision,
      });
      return;
    }
  }

  async readDocumentBytes(
    sessionId: string,
    workspaceRoot: string | undefined,
    query: {
      readonly key?: string | undefined;
      readonly path?: string | undefined;
    },
  ): Promise<ReadDocumentBytesResult> {
    const bucket = this.getOrCreateBucket(sessionId);
    const key = query.key;
    if (key?.startsWith("deck:")) {
      const deckId = key.slice("deck:".length);
      const cached = bucket.liveDeckBytes.get(deckId);
      if (cached) {
        return {
          bytes: cached.bytes,
          format: "pptx",
          name: cached.name,
          revision: cached.revision,
        };
      }
      const deckBytes = bucket.runtime?.decks.get(deckId)?.pptxBytes;
      if (deckBytes) {
        return {
          bytes: deckBytes,
          format: "pptx",
          name: bucket.documents.get(key)?.name ?? `${deckId}.pptx`,
          revision: bucket.revision,
        };
      }
      throw new AgentError(
        "INVALID_INPUT",
        `No compiled preview available for deck "${deckId}"`,
      );
    }

    const effectiveRoot = workspaceRoot ?? bucket.workspaceRoot;
    if (!effectiveRoot) {
      throw new AgentError(
        "FORBIDDEN",
        `No workspace root associated with session "${sessionId}"`,
      );
    }
    const targetPath =
      query.path ??
      (key?.startsWith("file:") ? key.slice("file:".length) : undefined);
    if (!targetPath) {
      throw new AgentError("INVALID_INPUT", "Missing document key or path");
    }
    const format = inferLiveFormat(targetPath);
    if (!format) {
      throw new AgentError(
        "FORBIDDEN",
        `Unsupported document format for preview: ${targetPath}`,
      );
    }
    const guard = new WorkspaceGuard({
      rootDir: path.resolve(effectiveRoot),
      allowWrites: false,
    });
    const resolved = await guard.resolveReadPath(targetPath);
    const bytes = new Uint8Array(await readFile(resolved));
    const entryKey = `file:${toPosixRelative(guard.rootDir, resolved)}`;
    const rev = bucket.documents.get(entryKey)?.revision ?? bucket.revision;
    return {
      bytes,
      format,
      name: path.basename(resolved),
      revision: rev,
    };
  }

  async writeDocumentBytes(
    sessionId: string,
    workspaceRoot: string | undefined,
    query: {
      readonly key?: string | undefined;
      readonly path?: string | undefined;
    },
    bytes: Uint8Array,
  ): Promise<WriteDocumentBytesResult> {
    if (query.key?.startsWith("deck:")) {
      throw new AgentError(
        "INVALID_INPUT",
        "Live draft deck cannot be saved directly before deck_build completes",
      );
    }
    if (bytes.byteLength === 0) {
      throw new AgentError("INVALID_INPUT", "Document payload is empty");
    }
    const bucket = this.getOrCreateBucket(sessionId);
    const effectiveRoot = workspaceRoot ?? bucket.workspaceRoot;
    if (!effectiveRoot) {
      throw new AgentError(
        "FORBIDDEN",
        `No workspace root associated with session "${sessionId}"`,
      );
    }
    const targetPath =
      query.path ??
      (query.key?.startsWith("file:")
        ? query.key.slice("file:".length)
        : undefined);
    if (!targetPath) {
      throw new AgentError("INVALID_INPUT", "Missing document key or path");
    }
    const format = inferLiveFormat(targetPath);
    if (!format) {
      throw new AgentError(
        "FORBIDDEN",
        `Unsupported document format for save: ${targetPath}`,
      );
    }
    const guard = new WorkspaceGuard({
      rootDir: path.resolve(effectiveRoot),
      allowWrites: true,
    });
    const resolved = await guard.resolveWritePath(targetPath);
    const tmpPath = `${resolved}.wo-save-${process.pid}-${Date.now()}.tmp`;
    try {
      await writeFile(tmpPath, bytes);
      await rename(tmpPath, resolved);
    } catch (error) {
      await unlink(tmpPath).catch(() => {});
      throw error;
    }
    const rel = toPosixRelative(guard.rootDir, resolved);
    const entryKey = `file:${rel}`;
    const name = path.basename(resolved);
    const existing = bucket.documents.get(entryKey);
    bucket.workspaceRoot = guard.rootDir;
    bucket.revision += 1;
    bucket.activeDocumentKey = entryKey;
    bucket.documents.set(entryKey, {
      ...(existing !== undefined ? existing : {}),
      key: entryKey,
      kind: "file",
      format,
      name,
      relativePath: rel,
      revision: bucket.revision,
      updatedAt: this.clock(),
      lastChangeSummary: "Saved manual edit",
    });
    this.emit(bucket, {
      type: "document_updated",
      snapshot: this.buildSnapshot(bucket),
      documentKey: entryKey,
      revision: bucket.revision,
    });
    return {
      format,
      name,
      relativePath: rel,
      revision: bucket.revision,
    };
  }

  async disposeSession(sessionId: string): Promise<void> {
    const bucket = this.buckets.get(sessionId);
    if (!bucket) return;
    this.buckets.delete(sessionId);
    bucket.subscribers.clear();
    bucket.liveDeckBytes.clear();
    if (bucket.runtime) {
      await bucket.runtime.dispose().catch(() => {});
    }
  }

  async disposeAll(): Promise<void> {
    const ids = [...this.buckets.keys()];
    await Promise.all(ids.map((id) => this.disposeSession(id)));
  }
}
