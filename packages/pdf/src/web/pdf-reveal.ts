import { DocumentError } from "@wasmoffice/wasm/abi/session";
import type {
  DocumentLocation,
  PdfAnchor,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import {
  RevealOverlay,
  validateRevealLocation,
  type HighlightRect,
  type RevealOptions,
} from "@wasmoffice/web-core/reveal";
import type { PdfLayout, PdfQuery } from "../core/pdf.js";
import type {
  PdfExtractBlocksResult,
  PdfExtractedBlock,
} from "../core/pdf-p26-p28.js";
import type { ProtocolPdfMatrix } from "../core/protocol.generated.js";
import type { PdfClient } from "./pdf.js";
import type { PdfReading } from "./pdf-reading.js";
import type { PdfEditorData } from "./pdf-viewer-state.js";

export interface PdfRevealHost {
  state(): PdfQuery;
  layout(): PdfLayout | undefined;
  snapshot(): EditorSnapshot<PdfEditorData>;
  readonly client: PdfClient;
  contentVersion(): string | undefined;
  readonly initialRevision: number;
  dirty(): boolean;
  scale(): number;
  readonly viewport: HTMLElement;
  readonly element: HTMLElement;
  canvas(): HTMLCanvasElement;
  reading(): PdfReading | undefined;
  overlayFor(container: HTMLElement): RevealOverlay;
  nextGeneration(): number;
  isCurrent(generation: number): boolean;
  whenIdle(): Promise<void>;
  paintPage(pageId: string): Promise<void>;
}

const overlayContainers = new WeakMap<RevealOverlay, HTMLElement>();

export function acquireRevealOverlay(
  current: RevealOverlay | undefined,
  container: HTMLElement,
  assign: (next: RevealOverlay) => void,
): RevealOverlay {
  if (current && overlayContainers.get(current) === container) {
    return current;
  }
  current?.dispose();
  const next = new RevealOverlay(container);
  overlayContainers.set(next, container);
  assign(next);
  return next;
}

export function transformPdfQuadToHighlightRect(
  quad: readonly number[],
  matrix: ProtocolPdfMatrix,
  scale: number,
): HighlightRect | undefined {
  const points: [number, number][] = [];
  if (quad.length >= 8) {
    for (let i = 0; i + 1 < 8; i += 2) {
      const ux = quad[i];
      const uy = quad[i + 1];
      if (ux === undefined || uy === undefined) return undefined;
      points.push([ux, uy]);
    }
  } else if (quad.length === 4) {
    const [x0, y0, x2, y2] = quad;
    if (
      x0 === undefined ||
      y0 === undefined ||
      x2 === undefined ||
      y2 === undefined
    ) {
      return undefined;
    }
    points.push([x0, y0], [x2, y0], [x2, y2], [x0, y2]);
  } else {
    return undefined;
  }
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const [ux, uy] of points) {
    const dx = matrix.a * ux + matrix.c * uy + matrix.e;
    const dy = matrix.b * ux + matrix.d * uy + matrix.f;
    if (!Number.isFinite(dx) || !Number.isFinite(dy)) return undefined;
    minX = Math.min(minX, dx);
    minY = Math.min(minY, dy);
    maxX = Math.max(maxX, dx);
    maxY = Math.max(maxY, dy);
  }
  return {
    x: minX * scale,
    y: minY * scale,
    width: Math.max(0, (maxX - minX) * scale),
    height: Math.max(0, (maxY - minY) * scale),
  };
}

function readAnchorQuads(
  anchor: PdfAnchor,
): readonly (readonly number[])[] | undefined {
  if (!("quads" in anchor)) return undefined;
  const raw: unknown = (anchor as { readonly quads?: unknown }).quads;
  if (!Array.isArray(raw) || raw.length === 0) return undefined;
  const quads: (readonly number[])[] = [];
  for (const item of raw) {
    if (
      !Array.isArray(item) ||
      !item.every((v) => typeof v === "number" && Number.isFinite(v))
    ) {
      return undefined;
    }
    quads.push(item as readonly number[]);
  }
  return quads.length > 0 ? quads : undefined;
}

function collectBlockQuads(
  block: PdfExtractedBlock,
  startUtf16: number | undefined,
  endUtf16: number | undefined,
): readonly (readonly number[])[] {
  if (startUtf16 === undefined && endUtf16 === undefined) {
    if (block.quad.length >= 4) return [block.quad];
    return block.lines.map((line) => line.quad).filter((q) => q.length >= 4);
  }
  const start = startUtf16 ?? 0;
  const end = endUtf16 ?? block.text.length;
  const quads: (readonly number[])[] = [];
  for (const line of block.lines) {
    if (start === end) {
      if (line.startUtf16 <= start && line.endUtf16 >= start) {
        for (const glyph of line.glyphs) {
          if (
            glyph.startUtf16 <= start &&
            glyph.endUtf16 >= start &&
            glyph.quad.length >= 4
          ) {
            quads.push(glyph.quad);
          }
        }
      }
      continue;
    }
    if (line.endUtf16 <= start || line.startUtf16 >= end) continue;
    for (const glyph of line.glyphs) {
      if (
        glyph.endUtf16 > start &&
        glyph.startUtf16 < end &&
        glyph.quad.length >= 4
      ) {
        quads.push(glyph.quad);
      }
    }
  }
  if (quads.length > 0) return quads;
  for (const line of block.lines) {
    if (
      (start === end
        ? line.startUtf16 <= start && line.endUtf16 >= start
        : line.endUtf16 > start && line.startUtf16 < end) &&
      line.quad.length >= 4
    ) {
      quads.push(line.quad);
    }
  }
  if (quads.length > 0) return quads;
  return block.quad.length >= 4 ? [block.quad] : [];
}

function resolveBlock(
  blocks: readonly PdfExtractedBlock[],
  anchor: PdfAnchor,
): PdfExtractedBlock | undefined {
  if (anchor.blockId !== undefined) {
    const byId = blocks.find((block) => block.id === anchor.blockId);
    if (!byId) return undefined;
    if (
      anchor.blockIndex !== undefined &&
      blocks[anchor.blockIndex]?.id !== byId.id
    ) {
      return undefined;
    }
    return byId;
  }
  if (anchor.blockIndex !== undefined) {
    if (
      !Number.isInteger(anchor.blockIndex) ||
      anchor.blockIndex < 0 ||
      anchor.blockIndex >= blocks.length
    ) {
      return undefined;
    }
    return blocks[anchor.blockIndex];
  }
  return undefined;
}

function validRange(
  startUtf16: number | undefined,
  endUtf16: number | undefined,
  textLength: number,
): boolean {
  const start = startUtf16 ?? 0;
  const end = endUtf16 ?? textLength;
  return (
    Number.isInteger(start) &&
    Number.isInteger(end) &&
    start >= 0 &&
    end >= start &&
    end <= textLength
  );
}

function scrollRectsIntoViewport(
  viewport: HTMLElement,
  canvas: HTMLElement,
  rects: readonly HighlightRect[],
): void {
  if (
    rects.length === 0 ||
    viewport.clientWidth <= 0 ||
    viewport.clientHeight <= 0
  ) {
    return;
  }
  const vpRect = viewport.getBoundingClientRect();
  const canvasRect = canvas.getBoundingClientRect();
  if (vpRect.width <= 0 || vpRect.height <= 0) return;
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const rect of rects) {
    minX = Math.min(minX, rect.x);
    minY = Math.min(minY, rect.y);
    maxX = Math.max(maxX, rect.x + rect.width);
    maxY = Math.max(maxY, rect.y + rect.height);
  }
  const relLeft = canvasRect.left - vpRect.left + viewport.scrollLeft + minX;
  const relTop = canvasRect.top - vpRect.top + viewport.scrollTop + minY;
  const relRight = canvasRect.left - vpRect.left + viewport.scrollLeft + maxX;
  const relBottom = canvasRect.top - vpRect.top + viewport.scrollTop + maxY;
  let nextLeft = viewport.scrollLeft;
  let nextTop = viewport.scrollTop;
  const pad = 16;
  if (relLeft < nextLeft) {
    nextLeft = Math.max(0, relLeft - pad);
  } else if (relRight > nextLeft + viewport.clientWidth) {
    nextLeft = Math.max(0, relRight - viewport.clientWidth + pad);
  }
  if (relTop < nextTop) {
    nextTop = Math.max(0, relTop - pad);
  } else if (relBottom > nextTop + viewport.clientHeight) {
    nextTop = Math.max(0, relBottom - viewport.clientHeight + pad);
  }
  if (
    (nextLeft !== viewport.scrollLeft || nextTop !== viewport.scrollTop) &&
    typeof viewport.scrollTo === "function"
  ) {
    viewport.scrollTo({ left: nextLeft, top: nextTop });
  }
}

export async function revealPdf(
  host: PdfRevealHost,
  location: DocumentLocation,
  options?: RevealOptions,
): Promise<RevealResult> {
  options?.signal?.throwIfAborted();
  const generation = host.nextGeneration();
  const validationError = validateRevealLocation(location, {
    format: "pdf",
    contentVersion: host.contentVersion(),
    sessionId: host.snapshot().documentId,
    revision: host.state().revision,
    initialRevision: host.initialRevision,
    dirty: host.dirty(),
    allowHidden: true,
  });
  if (validationError) return validationError;
  if (location.format !== "pdf") {
    return {
      status: "unsupported",
      reason: "Document location format does not match current document",
      location,
    };
  }

  const state = host.state();
  const { anchor } = location;
  if (
    typeof anchor.page !== "number" ||
    !Number.isInteger(anchor.page) ||
    anchor.page < 1 ||
    anchor.page > state.pages.length
  ) {
    return {
      status: "not-found",
      reason: "Target PDF page is out of range",
      location,
    };
  }
  const pageInfo = state.pages[anchor.page - 1];
  if (
    !pageInfo ||
    typeof anchor.pageId !== "string" ||
    !anchor.pageId ||
    pageInfo.id !== anchor.pageId
  ) {
    return {
      status: "not-found",
      reason: "Target PDF pageId does not match page",
      location,
    };
  }

  try {
    const inspect = await host.client.execute({ operation: "inspectPdfFull" });
    if (
      inspect.permissions &&
      !inspect.permissions.can_extract &&
      !inspect.permissions.can_copy
    ) {
      return {
        status: "forbidden",
        reason: "PDF permissions forbid text and content extraction",
        location,
      };
    }
  } catch (error) {
    if (error instanceof DocumentError && error.code === "permission-denied") {
      return {
        status: "forbidden",
        reason: error.message,
        location,
      };
    }
  }
  options?.signal?.throwIfAborted();
  if (!host.isCurrent(generation)) {
    return {
      status: "stale",
      reason: "Reveal superseded by a newer request",
      location,
    };
  }

  let extracted: PdfExtractBlocksResult;
  try {
    extracted = await host.client.execute({
      operation: "extractPdfBlocks",
      page: anchor.page,
      includeHidden: location.viewPolicy?.includeHidden === true,
    });
  } catch (error) {
    if (error instanceof DocumentError && error.code === "permission-denied") {
      return {
        status: "forbidden",
        reason: error.message,
        location,
      };
    }
    if (error instanceof DocumentError && error.code === "invalid-page") {
      return {
        status: "not-found",
        reason: error.message,
        location,
      };
    }
    throw error;
  }
  options?.signal?.throwIfAborted();
  if (!host.isCurrent(generation)) {
    return {
      status: "stale",
      reason: "Reveal superseded by a newer request",
      location,
    };
  }
  if (extracted.pageId !== pageInfo.id) {
    return {
      status: "not-found",
      reason: "Target PDF pageId does not match extracted page",
      location,
    };
  }

  const anchorQuads = readAnchorQuads(anchor);
  const hasBlockRef =
    anchor.blockId !== undefined || anchor.blockIndex !== undefined;
  const hasTextRange =
    anchor.startUtf16 !== undefined || anchor.endUtf16 !== undefined;
  let userQuads: readonly (readonly number[])[] = [];
  let pageOnly = false;

  if (hasBlockRef) {
    const block = resolveBlock(extracted.blocks, anchor);
    if (!block) {
      return {
        status: "not-found",
        reason: "Target PDF block does not exist",
        location,
      };
    }
    if (
      hasTextRange &&
      !validRange(anchor.startUtf16, anchor.endUtf16, block.text.length)
    ) {
      return {
        status: "not-found",
        reason: "Target PDF text range is out of bounds",
        location,
      };
    }
    userQuads =
      anchorQuads ??
      collectBlockQuads(block, anchor.startUtf16, anchor.endUtf16);
  } else if (anchorQuads) {
    userQuads = anchorQuads;
  } else if (hasTextRange) {
    const singleBlock =
      extracted.blocks.length === 1 ? extracted.blocks[0] : undefined;
    if (
      !singleBlock ||
      !validRange(anchor.startUtf16, anchor.endUtf16, singleBlock.text.length)
    ) {
      return {
        status: "not-found",
        reason: "Target PDF text range could not be resolved",
        location,
      };
    }
    userQuads = collectBlockQuads(
      singleBlock,
      anchor.startUtf16,
      anchor.endUtf16,
    );
  } else {
    pageOnly = true;
  }

  const readingBefore = host.reading();
  if (
    host.state().page !== pageInfo.id ||
    !host.layout() ||
    (readingBefore && !readingBefore.get(pageInfo.id))
  ) {
    await host.paintPage(pageInfo.id);
  } else {
    await host.whenIdle();
  }
  options?.signal?.throwIfAborted();
  if (!host.isCurrent(generation)) {
    return {
      status: "stale",
      reason: "Reveal superseded by a newer request",
      location,
    };
  }

  const readingPage = host.reading()?.get(pageInfo.id);
  const renderedScale = readingPage?.scale ?? host.scale();
  const canvas = readingPage?.surface.canvas ?? host.canvas();
  const rawRects: HighlightRect[] = pageOnly
    ? [
        {
          x: 0,
          y: 0,
          width:
            (readingPage?.layout.regions[0]?.width ?? extracted.width) *
            renderedScale,
          height:
            (readingPage?.layout.regions[0]?.height ?? extracted.height) *
            renderedScale,
        },
      ]
    : userQuads
        .map((quad) =>
          transformPdfQuadToHighlightRect(
            quad,
            extracted.displayMatrix,
            renderedScale,
          ),
        )
        .filter((rect): rect is HighlightRect => rect !== undefined);

  scrollRectsIntoViewport(host.viewport, canvas, rawRects);

  const container = readingPage?.host ?? host.element;
  let displayRects = rawRects;
  if (!readingPage) {
    if (!container.style.position) {
      container.style.position = "relative";
    }
    const canvasBox = canvas.getBoundingClientRect();
    const containerBox = container.getBoundingClientRect();
    const dx = canvasBox.left - containerBox.left;
    const dy = canvasBox.top - containerBox.top;
    if (dx !== 0 || dy !== 0) {
      displayRects = rawRects.map((rect) => ({
        x: rect.x + dx,
        y: rect.y + dy,
        width: rect.width,
        height: rect.height,
      }));
    }
  }

  const announcement = `Revealed PDF page ${anchor.page}`;
  host
    .overlayFor(container)
    .show(options?.highlight === false ? [] : displayRects, announcement);
  return { status: "revealed", location };
}
