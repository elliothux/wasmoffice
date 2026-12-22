import type {
  DocumentLocation,
  DocxAnchor,
  DocxDocumentLocation,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import {
  validateRevealLocation,
  type HighlightRect,
  type RevealOptions,
  type RevealOverlay,
} from "@wasmoffice/web-core/reveal";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import type { DocxSelection, EditState } from "../core/foundation.js";
import type { PageLayout, SemanticPage } from "../core/preview.js";
import type { FoundationClient } from "./foundation.js";
import type { PageCanvas } from "./page-canvas.js";

type SemanticLine = SemanticPage["lines"][number];
type StoryBucket = "body" | "header" | "footer" | "note" | "comment";

interface ExtractedDocxBlock {
  readonly kind: string;
  readonly story: string;
  readonly part: string;
  readonly path: readonly number[];
  readonly text: string;
}

interface ExtractBlocksPage {
  readonly blocks: readonly ExtractedDocxBlock[];
  readonly nextIndex: number;
  readonly done: boolean;
}

interface DocxPageRect {
  readonly page: number;
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

interface SemanticParagraphLine {
  readonly page: number;
  readonly line: SemanticLine;
  readonly textStart: number;
  readonly textEnd: number;
}

interface SemanticParagraph {
  readonly paragraph: number;
  readonly container: number;
  readonly text: string;
  readonly normalizedText: string;
  readonly lines: readonly SemanticParagraphLine[];
}

interface MatchedBlockResolution {
  readonly block: ExtractedDocxBlock;
  readonly occurrenceIndex: number;
  readonly bucket: StoryBucket;
  readonly previousBlock: ExtractedDocxBlock | undefined;
  readonly commentIndex: number;
}

interface ActiveDocxReveal {
  readonly revision: number;
  readonly anchor: DocxAnchor;
  readonly resolution: MatchedBlockResolution;
  readonly selection: DocxSelection | undefined;
  layoutId: number;
  rects: readonly DocxPageRect[];
  targetPage: number;
  showing: boolean;
}

export interface DocxRevealHost {
  readonly client: FoundationClient;
  readonly surface: PageCanvas;
  readonly container: HTMLElement;
  readonly viewport: HTMLElement;
  readonly signal: AbortSignal;
  assertOpen(): void;
  snapshot(): EditorSnapshot<EditState>;
  state(): EditState;
  layout(): PageLayout;
  layoutDirty(): boolean;
  page(): number;
  cssScale(): number;
  contentVersion(): string | undefined;
  initialRevision(): number;
  generation(): number;
  nextGeneration(): number;
  overlay(): RevealOverlay;
  read<T>(operation: () => Promise<T>): Promise<T>;
  showPage(page: number): Promise<void>;
}

const abortSentinel = Symbol("docx-reveal-aborted");

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function samePath(a: readonly number[], b: readonly number[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

function isValidDocxAnchor(anchor: DocxAnchor): boolean {
  return (
    typeof anchor.part === "string" &&
    anchor.part.length > 0 &&
    Array.isArray(anchor.path) &&
    anchor.path.every(
      (n) => typeof n === "number" && Number.isInteger(n) && n >= 0,
    ) &&
    typeof anchor.startUtf16 === "number" &&
    Number.isInteger(anchor.startUtf16) &&
    anchor.startUtf16 >= 0 &&
    typeof anchor.endUtf16 === "number" &&
    Number.isInteger(anchor.endUtf16) &&
    anchor.endUtf16 >= anchor.startUtf16
  );
}

function parseExtractBlocksPage(raw: unknown): ExtractBlocksPage {
  if (!isRecord(raw) || !Array.isArray(raw.blocks)) {
    throw new Error("Invalid extractDocxBlocks response");
  }
  const blocks: ExtractedDocxBlock[] = [];
  for (const item of raw.blocks) {
    if (!isRecord(item) || !Array.isArray(item.path)) continue;
    if (
      typeof item.kind !== "string" ||
      typeof item.story !== "string" ||
      typeof item.part !== "string" ||
      typeof item.text !== "string"
    ) {
      continue;
    }
    const path: number[] = [];
    let validPath = true;
    for (const part of item.path) {
      if (typeof part !== "number" || !Number.isInteger(part) || part < 0) {
        validPath = false;
        break;
      }
      path.push(part);
    }
    if (!validPath) continue;
    blocks.push({
      kind: item.kind,
      story: item.story,
      part: item.part,
      path,
      text: item.text,
    });
  }
  const nextIndex =
    typeof raw.nextIndex === "number" && Number.isInteger(raw.nextIndex)
      ? raw.nextIndex
      : 0;
  return { blocks, nextIndex, done: raw.done === true };
}

function normalizeMatchText(text: string): string {
  return text
    .replaceAll("\ufffc", "")
    .replaceAll("\r\n", "\n")
    .replaceAll("\r", "\n");
}

function storyBucket(block: ExtractedDocxBlock): StoryBucket {
  if (block.kind === "comment" || block.story === "comment") return "comment";
  if (block.kind === "header" || block.story === "header") return "header";
  if (block.kind === "footer" || block.story === "footer") return "footer";
  if (
    block.kind === "footnote" ||
    block.kind === "endnote" ||
    block.story === "footnote" ||
    block.story === "endnote"
  ) {
    return "note";
  }
  return "body";
}

function containerMatchesBucket(
  container: number,
  bucket: StoryBucket,
): boolean {
  switch (bucket) {
    case "header":
      return container === -1;
    case "footer":
      return container === -2;
    case "note":
      return container === -3;
    case "body":
      return container >= 0;
    case "comment":
      return false;
  }
}

function collectSemanticParagraphs(
  layout: PageLayout,
  bucket: StoryBucket,
): SemanticParagraph[] {
  const result: SemanticParagraph[] = [];
  let current:
    | {
        pageKey: number;
        paragraph: number;
        container: number;
        text: string;
        lines: SemanticParagraphLine[];
      }
    | undefined;

  const flush = () => {
    if (!current) return;
    result.push({
      paragraph: current.paragraph,
      container: current.container,
      text: current.text,
      normalizedText: normalizeMatchText(current.text),
      lines: current.lines,
    });
    current = undefined;
  };

  for (let pageIndex = 0; pageIndex < layout.semantics.length; pageIndex++) {
    const semPage = layout.semantics[pageIndex];
    if (!semPage) continue;
    for (const line of semPage.lines) {
      if (!containerMatchesBucket(line.container, bucket)) continue;
      const repeatedHeaderOrFooter =
        line.container === -1 || line.container === -2;
      const sameGroup =
        current !== undefined &&
        current.paragraph === line.paragraph &&
        current.container === line.container &&
        (!repeatedHeaderOrFooter || current.pageKey === pageIndex);
      if (!sameGroup) {
        flush();
        current = {
          pageKey: pageIndex,
          paragraph: line.paragraph,
          container: line.container,
          text: "",
          lines: [],
        };
      }
      const group = current!;
      const textStart = group.text.length;
      const nextText = group.text + line.text;
      group.lines.push({
        page: pageIndex,
        line,
        textStart,
        textEnd: nextText.length,
      });
      group.text = nextText;
    }
    if (bucket === "header" || bucket === "footer") flush();
  }
  flush();
  return result;
}

function matchSemanticParagraph(
  layout: PageLayout,
  resolution: MatchedBlockResolution,
  anchor: DocxAnchor,
): SemanticParagraph | undefined {
  const targetBlock =
    resolution.block.kind === "image" && resolution.previousBlock
      ? resolution.previousBlock
      : resolution.block;
  const paragraphs = collectSemanticParagraphs(layout, resolution.bucket);
  const targetNorm = normalizeMatchText(targetBlock.text);

  const exactMatches = paragraphs.filter(
    (para) => para.normalizedText === targetNorm,
  );
  if (exactMatches.length > 0) {
    return exactMatches[resolution.occurrenceIndex] ?? exactMatches[0];
  }

  const slice = normalizeMatchText(
    targetBlock.text.slice(anchor.startUtf16, anchor.endUtf16),
  );
  if (slice.length > 0) {
    const partialMatches = paragraphs.filter((para) =>
      para.normalizedText.includes(slice),
    );
    if (partialMatches.length > 0) {
      return partialMatches[resolution.occurrenceIndex] ?? partialMatches[0];
    }
  }
  return undefined;
}

function mapNormalizedOffsetToParagraph(
  para: SemanticParagraph,
  offsetInBlock: number,
  blockText: string,
): number {
  const firstLine = para.lines[0];
  if (!firstLine) return 0;
  const baseStart = firstLine.line.start;
  if (para.text === blockText) {
    return baseStart + Math.max(0, Math.min(offsetInBlock, para.text.length));
  }
  let blockPos = 0;
  let paraPos = 0;
  while (paraPos < para.text.length && blockPos < offsetInBlock) {
    if (para.text[paraPos] === "\ufffc" && blockText[blockPos] !== "\ufffc") {
      paraPos += 1;
      continue;
    }
    paraPos += 1;
    blockPos += 1;
  }
  return baseStart + paraPos;
}

function computeLineHighlightRects(
  para: SemanticParagraph,
  startOffsetInBlock: number,
  endOffsetInBlock: number,
  blockText: string,
): DocxPageRect[] {
  if (para.lines.length === 0) return [];
  const mappedStart = mapNormalizedOffsetToParagraph(
    para,
    startOffsetInBlock,
    blockText,
  );
  const mappedEnd = mapNormalizedOffsetToParagraph(
    para,
    endOffsetInBlock,
    blockText,
  );
  const rects: DocxPageRect[] = [];
  for (const entry of para.lines) {
    const { start: lineStart, end: lineEnd } = entry.line;
    const isCollapsed = mappedStart === mappedEnd;
    const overlaps = isCollapsed
      ? mappedStart >= lineStart && mappedStart <= lineEnd
      : mappedEnd > lineStart && mappedStart < lineEnd;
    if (!overlaps) continue;
    const lineSpan = Math.max(1, lineEnd - lineStart);
    const segStart = Math.max(lineStart, Math.min(lineEnd, mappedStart));
    const segEnd = Math.max(segStart, Math.min(lineEnd, mappedEnd));
    const fracStart = (segStart - lineStart) / lineSpan;
    const fracEnd = (segEnd - lineStart) / lineSpan;
    const lineWidth =
      entry.line.width > 0
        ? entry.line.width
        : Math.min(12, entry.line.areaWidth || 12);
    const x =
      (entry.line.width > 0 ? entry.line.x : entry.line.areaX) +
      lineWidth * fracStart;
    const rawWidth =
      entry.line.width > 0 ? lineWidth * (fracEnd - fracStart) : lineWidth;
    rects.push({
      page: entry.page,
      x,
      y: entry.line.y,
      width: Math.max(isCollapsed ? 2 : 4, rawWidth),
      height: Math.max(2, entry.line.height),
    });
  }
  if (rects.length === 0) {
    const fallback = para.lines[0]!;
    rects.push({
      page: fallback.page,
      x: fallback.line.width > 0 ? fallback.line.x : fallback.line.areaX,
      y: fallback.line.y,
      width: Math.max(4, fallback.line.width || 12),
      height: Math.max(2, fallback.line.height),
    });
  }
  return rects;
}

function checkBlockPolicy(
  block: ExtractedDocxBlock,
  location: DocxDocumentLocation,
): RevealResult | null {
  const policy = location.viewPolicy;
  if (block.kind === "comment" && policy.includeComments === false) {
    return {
      status: "forbidden",
      reason: "Comments are excluded by current view policy",
      location,
    };
  }
  if (
    (block.kind === "footnote" || block.kind === "endnote") &&
    (policy.includeNotes === false || policy.includeFootnotes === false)
  ) {
    return {
      status: "forbidden",
      reason: "Notes are excluded by current view policy",
      location,
    };
  }
  if (
    (block.kind === "header" || block.kind === "footer") &&
    policy.includeHeadersFooters === false
  ) {
    return {
      status: "forbidden",
      reason: "Headers and footers are excluded by current view policy",
      location,
    };
  }
  return null;
}

async function resolveAnchorBlock(
  host: DocxRevealHost,
  anchor: DocxAnchor,
  generation: number,
  signal: AbortSignal | undefined,
): Promise<MatchedBlockResolution | undefined> {
  const counts = new Map<StoryBucket, Map<string, number>>();
  const countInBucket = (bucket: StoryBucket, text: string): number => {
    let map = counts.get(bucket);
    if (!map) {
      map = new Map();
      counts.set(bucket, map);
    }
    const norm = normalizeMatchText(text);
    const count = map.get(norm) ?? 0;
    map.set(norm, count + 1);
    return count;
  };

  let startIndex = 0;
  let previousBlock: ExtractedDocxBlock | undefined;
  let commentIndex = 0;
  for (;;) {
    signal?.throwIfAborted();
    if (generation !== host.generation()) return undefined;
    const raw = await host.client.execute({
      operation: "extractDocxBlocks",
      startIndex,
      limit: 256,
      includeHeadersFooters: true,
      includeFootnotes: true,
      includeComments: true,
      includeDeleted: false,
    });
    signal?.throwIfAborted();
    if (generation !== host.generation()) return undefined;
    const page = parseExtractBlocksPage(raw);
    for (const block of page.blocks) {
      const bucket = storyBucket(block);
      if (block.part === anchor.part && samePath(block.path, anchor.path)) {
        const occTarget =
          block.kind === "image" && previousBlock
            ? previousBlock.text
            : block.text;
        const occBucket =
          block.kind === "image" && previousBlock
            ? storyBucket(previousBlock)
            : bucket;
        const occurrenceIndex =
          block.kind === "image" && previousBlock
            ? Math.max(
                0,
                (counts.get(occBucket)?.get(normalizeMatchText(occTarget)) ??
                  1) - 1,
              )
            : countInBucket(bucket, block.text);
        return {
          block,
          occurrenceIndex,
          bucket: occBucket,
          previousBlock,
          commentIndex,
        };
      }
      if (block.kind !== "image" && block.kind !== "comment") {
        countInBucket(bucket, block.text);
        previousBlock = block;
      }
      if (block.kind === "comment") commentIndex += 1;
    }
    if (page.done || page.nextIndex <= startIndex) break;
    startIndex = page.nextIndex;
  }
  return undefined;
}

async function resolveDocxGeometry(
  host: DocxRevealHost,
  layout: PageLayout,
  resolution: MatchedBlockResolution,
  anchor: DocxAnchor,
  revision: number,
  signal: AbortSignal | undefined,
  generation: number,
): Promise<
  | { rects: readonly DocxPageRect[]; selection: DocxSelection | undefined }
  | undefined
> {
  if (resolution.block.kind === "comment") {
    const comments = await host.client.execute({
      operation: "comments",
      revision,
    });
    signal?.throwIfAborted();
    if (generation !== host.generation()) return undefined;
    const byIndex = comments.items[resolution.commentIndex];
    const commentItem =
      byIndex?.text === resolution.block.text
        ? byIndex
        : comments.items.find((item) => item.text === resolution.block.text);
    if (!commentItem) return undefined;
    const commentLayout = layout.comments.items.find(
      (item) => item.id === commentItem.id,
    );
    if (commentLayout && commentLayout.rects.length > 0) {
      return {
        rects: commentLayout.rects,
        selection: commentItem.selection ?? undefined,
      };
    }
    if (commentItem.selection) {
      const geometry = await host.client.execute({
        operation: "selectionGeometry",
        layoutId: layout.id,
        selection: commentItem.selection,
      });
      signal?.throwIfAborted();
      if (generation !== host.generation()) return undefined;
      if (geometry.rects.length > 0) {
        return { rects: geometry.rects, selection: commentItem.selection };
      }
    }
    return undefined;
  }

  const para = matchSemanticParagraph(layout, resolution, anchor);
  if (para) {
    const targetText =
      resolution.block.kind === "image" && resolution.previousBlock
        ? resolution.previousBlock.text
        : resolution.block.text;
    const startUtf16 =
      resolution.block.kind === "image" ? 0 : anchor.startUtf16;
    const endUtf16 =
      resolution.block.kind === "image" ? targetText.length : anchor.endUtf16;
    if (para.container >= 0 && startUtf16 < endUtf16) {
      const startOff = mapNormalizedOffsetToParagraph(
        para,
        startUtf16,
        targetText,
      );
      const endOff = mapNormalizedOffsetToParagraph(para, endUtf16, targetText);
      if (startOff < endOff) {
        const selection: DocxSelection = {
          anchor: {
            paragraph: para.paragraph,
            offset: startOff,
            affinity: "after",
          },
          focus: {
            paragraph: para.paragraph,
            offset: endOff,
            affinity: "before",
          },
        };
        try {
          const geometry = await host.client.execute({
            operation: "selectionGeometry",
            layoutId: layout.id,
            selection,
          });
          signal?.throwIfAborted();
          if (generation !== host.generation()) return undefined;
          if (geometry.rects.length > 0)
            return { rects: geometry.rects, selection };
        } catch (error) {
          if (signal?.aborted) throw error;
        }
      }
    }
    return {
      rects: computeLineHighlightRects(para, startUtf16, endUtf16, targetText),
      selection: undefined,
    };
  }

  if (resolution.bucket === "body") {
    const query = resolution.block.text.slice(
      anchor.startUtf16,
      anchor.endUtf16,
    );
    if (query.length > 0) {
      const found = await host.client.execute({
        operation: "findDocx",
        revision,
        text: query,
        options: { matchCase: true, wholeWord: false },
      });
      signal?.throwIfAborted();
      if (generation !== host.generation()) return undefined;
      const match = found.matches[0];
      if (match) {
        const geometry = await host.client.execute({
          operation: "selectionGeometry",
          layoutId: layout.id,
          selection: match.selection,
        });
        signal?.throwIfAborted();
        if (generation !== host.generation()) return undefined;
        if (geometry.rects.length > 0)
          return { rects: geometry.rects, selection: match.selection };
      }
    }
  }
  return undefined;
}

function toContainerHighlightRects(
  rects: readonly DocxPageRect[],
  page: number,
  scale: number,
  canvas: HTMLCanvasElement,
  viewport: HTMLElement,
  container: HTMLElement,
): HighlightRect[] {
  const canvasBounds = canvas.getBoundingClientRect();
  const containerBounds = container.getBoundingClientRect();
  const hasLayout = containerBounds.width > 0 || containerBounds.height > 0;
  const originX = hasLayout
    ? canvasBounds.left - containerBounds.left
    : canvas.offsetLeft - viewport.scrollLeft;
  const originY = hasLayout
    ? canvasBounds.top - containerBounds.top
    : canvas.offsetTop - viewport.scrollTop;
  const out: HighlightRect[] = [];
  for (const rect of rects) {
    if (rect.page !== page) continue;
    out.push({
      x: originX + rect.x * scale,
      y: originY + rect.y * scale,
      width: Math.max(2, rect.width * scale),
      height: Math.max(2, rect.height * scale),
    });
  }
  return out;
}

function scrollDocxTargetIntoView(
  target: DocxPageRect,
  scale: number,
  canvas: HTMLCanvasElement,
  viewport: HTMLElement,
): void {
  const canvasBounds = canvas.getBoundingClientRect();
  const viewportBounds = viewport.getBoundingClientRect();
  if (viewportBounds.width > 0 || viewportBounds.height > 0) {
    viewport.scrollBy({
      top:
        canvasBounds.top -
        viewportBounds.top +
        target.y * scale -
        viewport.clientHeight / 3,
      left:
        canvasBounds.left -
        viewportBounds.left +
        target.x * scale -
        viewport.clientWidth / 3,
    });
  } else {
    viewport.scrollTop = Math.max(
      0,
      target.y * scale - viewport.clientHeight / 3,
    );
    viewport.scrollLeft = Math.max(
      0,
      target.x * scale - viewport.clientWidth / 3,
    );
  }
}

export class DocxRevealController {
  private active: ActiveDocxReveal | undefined;
  private scrollBound = false;

  constructor(private readonly host: DocxRevealHost) {}

  private ensureScrollListener(): void {
    if (this.scrollBound) return;
    this.scrollBound = true;
    this.host.viewport.addEventListener(
      "scroll",
      () => this.syncPositionOnly(),
      {
        signal: this.host.signal,
        passive: true,
      },
    );
  }

  private wasDismissedByEscape(active: ActiveDocxReveal): boolean {
    return (
      active.showing &&
      !this.host.container.querySelector("[data-wasmoffice-reveal-overlay]")
    );
  }

  private syncPositionOnly(): void {
    const active = this.active;
    if (!active) return;
    if (this.wasDismissedByEscape(active)) {
      this.active = undefined;
      return;
    }
    if (this.host.snapshot().revision !== active.revision) {
      this.active = undefined;
      this.host.overlay().clear(false);
      return;
    }
    if (this.host.page() !== active.targetPage) {
      active.showing = false;
      this.host.overlay().clear(false);
      return;
    }
    const scaled = toContainerHighlightRects(
      active.rects,
      this.host.page(),
      this.host.cssScale(),
      this.host.surface.canvas,
      this.host.viewport,
      this.host.container,
    );
    active.showing = scaled.length > 0;
    this.host.overlay().show(scaled);
  }

  sync(): void {
    const active = this.active;
    if (!active) return;
    if (this.wasDismissedByEscape(active)) {
      this.active = undefined;
      return;
    }
    if (this.host.snapshot().revision !== active.revision) {
      this.active = undefined;
      this.host.overlay().clear(false);
      return;
    }
    const layout = this.host.layout();
    if (layout.id !== active.layoutId) {
      active.layoutId = layout.id;
      const para = matchSemanticParagraph(
        layout,
        active.resolution,
        active.anchor,
      );
      if (para) {
        const targetText =
          active.resolution.block.kind === "image" &&
          active.resolution.previousBlock
            ? active.resolution.previousBlock.text
            : active.resolution.block.text;
        const startUtf16 =
          active.resolution.block.kind === "image"
            ? 0
            : active.anchor.startUtf16;
        const endUtf16 =
          active.resolution.block.kind === "image"
            ? targetText.length
            : active.anchor.endUtf16;
        const nextRects = computeLineHighlightRects(
          para,
          startUtf16,
          endUtf16,
          targetText,
        );
        if (nextRects.length > 0) {
          active.rects = nextRects;
          active.targetPage = nextRects[0]!.page;
        }
      }
      if (active.selection) {
        const captureRevision = active.revision;
        const captureGeneration = this.host.generation();
        void this.host.client
          .execute({
            operation: "selectionGeometry",
            layoutId: layout.id,
            selection: active.selection,
          })
          .then((geometry) => {
            if (
              this.active !== active ||
              this.host.snapshot().revision !== captureRevision ||
              this.host.generation() !== captureGeneration ||
              this.host.layout().id !== layout.id ||
              geometry.rects.length === 0
            ) {
              return;
            }
            active.rects = geometry.rects;
            active.targetPage = geometry.rects[0]!.page;
            this.syncPositionOnly();
          })
          .catch(() => {});
      }
    }
    this.syncPositionOnly();
  }

  async reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> {
    this.host.assertOpen();
    const snapshot = this.host.snapshot();
    const validationError = validateRevealLocation(location, {
      format: "docx",
      contentVersion: this.host.contentVersion(),
      sessionId: String(snapshot.documentId),
      revision: snapshot.revision,
      initialRevision: this.host.initialRevision(),
      dirty: snapshot.modified,
      allowHidden: false,
      allowComments: true,
      allowNotes: true,
      allowDeleted: false,
    });
    if (validationError) return validationError;

    const signal = options?.signal;
    signal?.throwIfAborted();
    const generation = this.host.nextGeneration();
    const docxLocation = location as DocxDocumentLocation;
    const anchor = docxLocation.anchor;

    if (!isValidDocxAnchor(anchor)) {
      return { status: "not-found", reason: "Target DOCX anchor not found" };
    }

    const result = await this.host.read(
      async (): Promise<RevealResult | typeof abortSentinel> => {
        try {
          signal?.throwIfAborted();
          if (generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }
          const resolution = await resolveAnchorBlock(
            this.host,
            anchor,
            generation,
            signal,
          );
          if (generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }
          if (!resolution) {
            return {
              status: "not-found",
              reason: "Target DOCX anchor not found",
            };
          }
          const policyFailure = checkBlockPolicy(
            resolution.block,
            docxLocation,
          );
          if (policyFailure) return policyFailure;
          if (anchor.endUtf16 > resolution.block.text.length) {
            return {
              status: "not-found",
              reason: "Target DOCX anchor not found",
            };
          }

          const currentLayout = this.host.layout();
          const currentSnapshot = this.host.snapshot();
          const resolved = await resolveDocxGeometry(
            this.host,
            currentLayout,
            resolution,
            anchor,
            currentSnapshot.revision,
            signal,
            generation,
          );
          if (generation !== this.host.generation()) {
            return {
              status: "stale",
              reason: "Superseded by a newer reveal request",
              location,
            };
          }
          if (!resolved || resolved.rects.length === 0) {
            return {
              status: "not-found",
              reason: "Target DOCX anchor not found",
            };
          }

          const targetPage = resolved.rects[0]!.page;
          if (this.host.page() !== targetPage || this.host.layoutDirty()) {
            await this.host.showPage(targetPage);
            signal?.throwIfAborted();
            if (generation !== this.host.generation()) {
              return {
                status: "stale",
                reason: "Superseded by a newer reveal request",
                location,
              };
            }
          }

          scrollDocxTargetIntoView(
            resolved.rects[0]!,
            this.host.cssScale(),
            this.host.surface.canvas,
            this.host.viewport,
          );

          const overlay = this.host.overlay();
          if (options?.highlight !== false) {
            this.ensureScrollListener();
            const scaled = toContainerHighlightRects(
              resolved.rects,
              this.host.page(),
              this.host.cssScale(),
              this.host.surface.canvas,
              this.host.viewport,
              this.host.container,
            );
            const excerpt =
              resolution.block.text
                .slice(anchor.startUtf16, anchor.endUtf16)
                .trim() || resolution.block.text.trim();
            const announcement = excerpt
              ? `Revealed on page ${targetPage + 1}: ${excerpt.slice(0, 120)}`
              : `Revealed on page ${targetPage + 1}`;
            this.active = {
              revision: currentSnapshot.revision,
              anchor,
              resolution,
              selection: resolved.selection,
              layoutId: this.host.layout().id,
              rects: resolved.rects,
              targetPage,
              showing: scaled.length > 0,
            };
            overlay.show(scaled, announcement);
          } else {
            this.active = undefined;
            overlay.clear(false);
          }

          return { status: "revealed", location };
        } catch (error) {
          if (signal?.aborted) return abortSentinel;
          throw error;
        }
      },
    );

    if (result === abortSentinel) {
      signal?.throwIfAborted();
      throw new DOMException("Aborted", "AbortError");
    }
    return result;
  }

  dispose(): void {
    this.active = undefined;
  }
}
