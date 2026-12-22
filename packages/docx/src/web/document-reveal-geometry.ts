import type {
  DocxAnchor,
  DocxDocumentLocation,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import type {
  EffectiveRevealViewPolicy,
  HighlightRect,
  RevealHostPolicy,
} from "@wasmoffice/web-core/reveal";
import type { DocxSelection } from "../core/foundation.js";
import type { PageLayout, SemanticPage } from "../core/preview.js";
import type { FoundationClient } from "./foundation.js";
import type { PageCanvas } from "./page-canvas.js";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import type { EditState } from "../core/foundation.js";
import type { RevealOverlay } from "@wasmoffice/web-core/reveal";

export type SemanticLine = SemanticPage["lines"][number];
export type StoryBucket = "body" | "header" | "footer" | "note" | "comment";

export interface ExtractedDocxBlock {
  readonly kind: string;
  readonly story: string;
  readonly part: string;
  readonly path: readonly number[];
  readonly text: string;
}

export interface ExtractBlocksPage {
  readonly blocks: readonly ExtractedDocxBlock[];
  readonly nextIndex: number;
  readonly done: boolean;
}

export interface DocxPageRect {
  readonly page: number;
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

export interface SemanticParagraphLine {
  readonly page: number;
  readonly line: SemanticLine;
  readonly textStart: number;
  readonly textEnd: number;
}

export interface SemanticParagraph {
  readonly paragraph: number;
  readonly container: number;
  readonly text: string;
  readonly normalizedText: string;
  readonly lines: readonly SemanticParagraphLine[];
}

export interface MatchedBlockResolution {
  readonly block: ExtractedDocxBlock;
  readonly occurrenceIndex: number;
  readonly bucketTotalCount: number;
  readonly bucket: StoryBucket;
  readonly previousBlock: ExtractedDocxBlock | undefined;
  readonly commentIndex: number;
}

export interface ActiveDocxReveal {
  readonly revision: number;
  readonly location: DocxDocumentLocation;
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
  recoveredFromJournal(): boolean;
  revealPolicy(): RevealHostPolicy;
  generation(): number;
  nextGeneration(): number;
  overlay(): RevealOverlay;
  read<T>(operation: () => Promise<T>): Promise<T>;
  showPage(page: number): Promise<void>;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

export function samePath(a: readonly number[], b: readonly number[]): boolean {
  if (a.length !== b.length) return false;
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) return false;
  }
  return true;
}

export function isValidDocxAnchor(anchor: DocxAnchor): boolean {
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

export function checkAnchorPartPolicy(
  anchor: DocxAnchor,
  effective: EffectiveRevealViewPolicy,
  location: DocxDocumentLocation,
): RevealResult | null {
  const part = anchor.part.toLowerCase();
  if (/^word\/comments(?:extended|ids|extensible)?\.xml$/.test(part)) {
    if (!effective.includeComments) {
      return {
        status: "forbidden",
        reason: "Comments are excluded by current view policy",
        location,
      };
    }
  } else if (/^word\/(?:footnotes|endnotes)\.xml$/.test(part)) {
    if (!effective.includeFootnotes) {
      return {
        status: "forbidden",
        reason: "Footnotes and endnotes are excluded by current view policy",
        location,
      };
    }
  } else if (/^word\/(?:header|footer)\d*\.xml$/.test(part)) {
    if (!effective.includeHeadersFooters) {
      return {
        status: "forbidden",
        reason: "Headers and footers are excluded by current view policy",
        location,
      };
    }
  }
  return null;
}

export function checkBlockPolicy(
  block: ExtractedDocxBlock,
  effective: EffectiveRevealViewPolicy,
  location: DocxDocumentLocation,
): RevealResult | null {
  if (
    (block.kind === "comment" || block.story === "comment") &&
    !effective.includeComments
  ) {
    return {
      status: "forbidden",
      reason: "Comments are excluded by current view policy",
      location,
    };
  }
  if (
    (block.kind === "footnote" ||
      block.kind === "endnote" ||
      block.story === "footnote" ||
      block.story === "endnote") &&
    !effective.includeFootnotes
  ) {
    return {
      status: "forbidden",
      reason: "Footnotes and endnotes are excluded by current view policy",
      location,
    };
  }
  if (
    (block.kind === "header" ||
      block.kind === "footer" ||
      block.story === "header" ||
      block.story === "footer") &&
    !effective.includeHeadersFooters
  ) {
    return {
      status: "forbidden",
      reason: "Headers and footers are excluded by current view policy",
      location,
    };
  }
  if (
    (block.kind === "deleted" || block.story === "deleted") &&
    !effective.includeDeleted
  ) {
    return {
      status: "forbidden",
      reason: "Deleted revisions are excluded by current view policy",
      location,
    };
  }
  return null;
}

export function parseExtractBlocksPage(raw: unknown): ExtractBlocksPage {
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

export function normalizeMatchText(text: string): string {
  return text
    .replaceAll("\ufffc", "")
    .replaceAll("\r\n", "\n")
    .replaceAll("\r", "\n");
}

export function storyBucket(block: ExtractedDocxBlock): StoryBucket {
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

export function collectSemanticParagraphs(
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

/**
 * Deterministically maps a structurally resolved block to its layout paragraph.
 * Returns undefined if the exact normalized text occurrence count does not match.
 */
export function matchSemanticParagraph(
  layout: PageLayout,
  resolution: MatchedBlockResolution,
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
  if (exactMatches.length === 0) return undefined;
  if (resolution.bucket === "header" || resolution.bucket === "footer") {
    if (resolution.occurrenceIndex < 0) return undefined;
    if (exactMatches.length === 1 && resolution.bucketTotalCount === 1) {
      return exactMatches[0];
    }
    if (
      resolution.bucketTotalCount > 1 &&
      exactMatches.length === resolution.bucketTotalCount &&
      resolution.occurrenceIndex < exactMatches.length
    ) {
      return exactMatches[resolution.occurrenceIndex];
    }
    return undefined;
  }
  if (exactMatches.length !== resolution.bucketTotalCount) {
    return undefined;
  }
  if (
    resolution.occurrenceIndex < 0 ||
    resolution.occurrenceIndex >= exactMatches.length
  ) {
    return undefined;
  }
  return exactMatches[resolution.occurrenceIndex];
}

export function mapNormalizedOffsetToParagraph(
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

export function computeLineHighlightRects(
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
  return rects;
}

export async function resolveAnchorBlock(
  host: DocxRevealHost,
  anchor: DocxAnchor,
  effective: EffectiveRevealViewPolicy,
  generation: number,
  signal: AbortSignal,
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
  let matched:
    | {
        block: ExtractedDocxBlock;
        occurrenceIndex: number;
        bucket: StoryBucket;
        normText: string;
        previousBlock: ExtractedDocxBlock | undefined;
        commentIndex: number;
      }
    | undefined;

  for (;;) {
    signal.throwIfAborted();
    if (generation !== host.generation()) return undefined;
    const raw = await host.client.execute({
      operation: "extractDocxBlocks",
      startIndex,
      limit: 256,
      includeHeadersFooters: effective.includeHeadersFooters,
      includeFootnotes: effective.includeFootnotes,
      includeComments: effective.includeComments,
      includeDeleted: effective.includeDeleted,
    });
    signal.throwIfAborted();
    if (generation !== host.generation()) return undefined;
    const page = parseExtractBlocksPage(raw);
    for (const block of page.blocks) {
      const bucket = storyBucket(block);
      if (
        !matched &&
        block.part === anchor.part &&
        samePath(block.path, anchor.path)
      ) {
        const occTarget =
          block.kind === "image" && previousBlock
            ? previousBlock.text
            : block.text;
        const occBucket =
          block.kind === "image" && previousBlock
            ? storyBucket(previousBlock)
            : bucket;
        const normText = normalizeMatchText(occTarget);
        const occurrenceIndex =
          block.kind === "image" && previousBlock
            ? Math.max(0, (counts.get(occBucket)?.get(normText) ?? 1) - 1)
            : countInBucket(bucket, block.text);
        matched = {
          block,
          occurrenceIndex,
          bucket: occBucket,
          normText,
          previousBlock,
          commentIndex,
        };
        if (block.kind !== "image" && block.kind !== "comment") {
          previousBlock = block;
        }
        if (block.kind === "comment") commentIndex += 1;
        continue;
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

  if (!matched) return undefined;
  const bucketTotalCount =
    counts.get(matched.bucket)?.get(matched.normText) ?? 0;
  return {
    block: matched.block,
    occurrenceIndex: matched.occurrenceIndex,
    bucketTotalCount,
    bucket: matched.bucket,
    previousBlock: matched.previousBlock,
    commentIndex: matched.commentIndex,
  };
}

export async function resolveDocxGeometry(
  host: DocxRevealHost,
  layout: PageLayout,
  resolution: MatchedBlockResolution,
  anchor: DocxAnchor,
  revision: number,
  signal: AbortSignal,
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
    signal.throwIfAborted();
    if (generation !== host.generation()) return undefined;
    const commentItem = comments.items[resolution.commentIndex];
    if (!commentItem || commentItem.text !== resolution.block.text) {
      return undefined;
    }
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
      signal.throwIfAborted();
      if (generation !== host.generation()) return undefined;
      if (geometry.rects.length > 0) {
        return { rects: geometry.rects, selection: commentItem.selection };
      }
    }
    return undefined;
  }

  const para = matchSemanticParagraph(layout, resolution);
  if (!para) return undefined;

  const targetText =
    resolution.block.kind === "image" && resolution.previousBlock
      ? resolution.previousBlock.text
      : resolution.block.text;
  const startUtf16 = resolution.block.kind === "image" ? 0 : anchor.startUtf16;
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
      const geometry = await host.client.execute({
        operation: "selectionGeometry",
        layoutId: layout.id,
        selection,
      });
      signal.throwIfAborted();
      if (generation !== host.generation()) return undefined;
      if (geometry.rects.length > 0) {
        return { rects: geometry.rects, selection };
      }
    }
  }

  const lineRects = computeLineHighlightRects(
    para,
    startUtf16,
    endUtf16,
    targetText,
  );
  if (lineRects.length === 0) return undefined;
  return { rects: lineRects, selection: undefined };
}

export function toContainerHighlightRects(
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

export function scrollDocxTargetIntoView(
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
