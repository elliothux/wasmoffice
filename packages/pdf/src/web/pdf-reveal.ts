import { DocumentError } from "@wasmoffice/wasm/abi/session";
import type {
  DocumentLocation,
  PdfAnchor,
  PdfDocumentLocation,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import {
  RevealOverlay,
  resolveEffectiveRevealViewPolicy,
  resolveRevealHostPolicy,
  validateRevealLocation,
  type HighlightRect,
  type RevealHostPolicy,
  type RevealOptions,
  type RevealValidationContext,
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
  readonly client: PdfClient;
  readonly signal: AbortSignal;
  state(): PdfQuery;
  layout(): PdfLayout | undefined;
  snapshot(): EditorSnapshot<PdfEditorData>;
  contentVersion(): string | undefined;
  readonly initialRevision: number;
  recoveredFromJournal(): boolean;
  revealPolicy(): RevealHostPolicy;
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
  paintPage(pageId: string, shouldRun: () => boolean): Promise<boolean>;
}

interface ActivePdfReveal {
  readonly revision: number;
  readonly location: PdfDocumentLocation;
  readonly pageId: string;
  readonly pageNumber: number;
  readonly extracted: PdfExtractBlocksResult;
  readonly userQuads: readonly (readonly number[])[];
  readonly pageOnly: boolean;
  overlay: RevealOverlay;
  showing: boolean;
}

const overlayContainers = new WeakMap<RevealOverlay, HTMLElement>();
const maxPdfBlockBatches = 256;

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

function isPositiveRect(
  rect: HighlightRect | undefined,
): rect is HighlightRect {
  return (
    rect !== undefined &&
    Number.isFinite(rect.x) &&
    Number.isFinite(rect.y) &&
    Number.isFinite(rect.width) &&
    Number.isFinite(rect.height) &&
    rect.width > 0 &&
    rect.height > 0
  );
}

function computeDisplayRects(
  host: PdfRevealHost,
  pageId: string,
  extracted: PdfExtractBlocksResult,
  userQuads: readonly (readonly number[])[],
  pageOnly: boolean,
): {
  readonly rawRects: HighlightRect[];
  readonly displayRects: HighlightRect[];
  readonly canvas: HTMLCanvasElement;
  readonly container: HTMLElement;
} {
  const readingPage = host.reading()?.get(pageId);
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
      ].filter(isPositiveRect)
    : userQuads
        .map((quad) =>
          transformPdfQuadToHighlightRect(
            quad,
            extracted.displayMatrix,
            renderedScale,
          ),
        )
        .filter(isPositiveRect);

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
  return { rawRects, displayRects, canvas, container };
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

export class PdfRevealController {
  private active: ActivePdfReveal | undefined;
  private scrollBound = false;
  private disposed = false;

  constructor(private readonly host: PdfRevealHost) {}

  private buildContext(): RevealValidationContext {
    return {
      format: "pdf",
      contentVersion: this.host.contentVersion(),
      sessionId: this.host.snapshot().documentId,
      revision: this.host.state().revision,
      initialRevision: this.host.initialRevision,
      recoveredFromJournal: this.host.recoveredFromJournal(),
      dirty: this.host.dirty(),
      ...resolveRevealHostPolicy(this.host.revealPolicy()),
    };
  }

  private ensureScrollListener(): void {
    if (this.scrollBound || this.disposed || this.host.signal.aborted) return;
    this.scrollBound = true;
    this.host.viewport.addEventListener("scroll", () => this.sync(), {
      signal: this.host.signal,
      passive: true,
    });
  }

  sync(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    if (!active.overlay.isActive && active.showing) {
      this.active = undefined;
      return;
    }
    const state = this.host.state();
    if (state.revision !== active.revision || state.page !== active.pageId) {
      this.active = undefined;
      active.overlay.clear(false);
      return;
    }
    const { displayRects, container } = computeDisplayRects(
      this.host,
      active.pageId,
      active.extracted,
      active.userQuads,
      active.pageOnly,
    );
    if (displayRects.length === 0) {
      this.active = undefined;
      active.overlay.clear(false);
      return;
    }
    const nextOverlay = this.host.overlayFor(container);
    if (nextOverlay !== active.overlay) {
      active.overlay = nextOverlay;
      nextOverlay.show(displayRects, `Revealed PDF page ${active.pageNumber}`);
    } else {
      active.overlay.updateRects(displayRects);
    }
    active.showing = true;
  }

  onPolicyChange(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    if (validateRevealLocation(active.location, this.buildContext()) !== null) {
      this.active = undefined;
      active.overlay.clear(false);
    }
  }

  async reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> {
    if (this.disposed) throw new Error("PDF viewer is closed");
    const callerSignal = options?.signal;
    const combinedSignal = callerSignal
      ? AbortSignal.any([this.host.signal, callerSignal])
      : this.host.signal;
    combinedSignal.throwIfAborted();

    const preContext = this.buildContext();
    const validationError = validateRevealLocation(location, preContext);
    if (validationError) return validationError;
    if (location.format !== "pdf") {
      return {
        status: "unsupported",
        reason: "Document location format does not match current document",
        location,
      };
    }

    const pdfLocation: PdfDocumentLocation = location;
    const effective = resolveEffectiveRevealViewPolicy(
      pdfLocation.viewPolicy,
      preContext,
    );
    const { anchor } = pdfLocation;
    const state = this.host.state();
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

    const generation = this.host.nextGeneration();
    const isStillCurrent = () =>
      !this.disposed &&
      !combinedSignal.aborted &&
      this.host.isCurrent(generation);

    try {
      const inspect = await this.host.client.execute({
        operation: "inspectPdfFull",
      });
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
      if (
        error instanceof DocumentError &&
        error.code === "permission-denied"
      ) {
        return {
          status: "forbidden",
          reason: error.message,
          location,
        };
      }
      throw error;
    }

    combinedSignal.throwIfAborted();
    if (this.disposed || !this.host.isCurrent(generation)) {
      return {
        status: "stale",
        reason: "Reveal superseded by a newer request",
        location,
      };
    }
    const postInspectCheck = validateRevealLocation(
      location,
      this.buildContext(),
    );
    if (postInspectCheck) return postInspectCheck;

    const executeExtract = async (
      startIndex?: number,
      limit?: number,
    ): Promise<PdfExtractBlocksResult | RevealResult> => {
      try {
        return await this.host.client.execute({
          operation: "extractPdfBlocks",
          page: anchor.page,
          includeHidden: effective.includeHidden,
          ...(startIndex !== undefined ? { startIndex } : {}),
          ...(limit !== undefined ? { limit } : {}),
        });
      } catch (error) {
        if (
          error instanceof DocumentError &&
          error.code === "permission-denied"
        ) {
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
    };

    const isRevealResult = (
      value: PdfExtractBlocksResult | RevealResult,
    ): value is RevealResult => "status" in value;

    const hasBlockRef =
      anchor.blockId !== undefined || anchor.blockIndex !== undefined;
    const hasTextRange =
      anchor.startUtf16 !== undefined || anchor.endUtf16 !== undefined;

    let extracted: PdfExtractBlocksResult | undefined;
    let resolvedBlock: PdfExtractedBlock | undefined;

    if (anchor.blockIndex !== undefined) {
      if (!Number.isInteger(anchor.blockIndex) || anchor.blockIndex < 0) {
        return {
          status: "not-found",
          reason: "Target PDF block index is invalid",
          location,
        };
      }
      const batch = await executeExtract(anchor.blockIndex, 1);
      if (isRevealResult(batch)) return batch;
      combinedSignal.throwIfAborted();
      if (this.disposed || !this.host.isCurrent(generation)) {
        return {
          status: "stale",
          reason: "Reveal superseded by a newer request",
          location,
        };
      }
      const postExtractCheck = validateRevealLocation(
        location,
        this.buildContext(),
      );
      if (postExtractCheck) return postExtractCheck;
      if (batch.pageId !== pageInfo.id) {
        return {
          status: "not-found",
          reason: "Target PDF pageId does not match extracted page",
          location,
        };
      }
      const candidate = batch.blocks[0];
      if (
        !candidate ||
        (anchor.blockId !== undefined && candidate.id !== anchor.blockId)
      ) {
        return {
          status: "not-found",
          reason: "Target PDF block does not exist",
          location,
        };
      }
      extracted = batch;
      resolvedBlock = candidate;
    } else if (anchor.blockId !== undefined) {
      let startIndex = 0;
      for (let attempt = 0; attempt < maxPdfBlockBatches; attempt++) {
        if (attempt > 0) {
          combinedSignal.throwIfAborted();
          if (this.disposed || !this.host.isCurrent(generation)) {
            return {
              status: "stale",
              reason: "Reveal superseded by a newer request",
              location,
            };
          }
          const iterCheck = validateRevealLocation(
            location,
            this.buildContext(),
          );
          if (iterCheck) return iterCheck;
        }
        const batch = await executeExtract(startIndex);
        if (isRevealResult(batch)) return batch;
        combinedSignal.throwIfAborted();
        if (this.disposed || !this.host.isCurrent(generation)) {
          return {
            status: "stale",
            reason: "Reveal superseded by a newer request",
            location,
          };
        }
        const postExtractCheck = validateRevealLocation(
          location,
          this.buildContext(),
        );
        if (postExtractCheck) return postExtractCheck;
        if (batch.pageId !== pageInfo.id) {
          return {
            status: "not-found",
            reason: "Target PDF pageId does not match extracted page",
            location,
          };
        }
        const candidate = batch.blocks.find(
          (block) => block.id === anchor.blockId,
        );
        if (candidate) {
          extracted = batch;
          resolvedBlock = candidate;
          break;
        }
        if (
          !batch.hasMore ||
          batch.nextIndex === null ||
          batch.nextIndex <= startIndex
        ) {
          return {
            status: "not-found",
            reason: "Target PDF block does not exist",
            location,
          };
        }
        startIndex = batch.nextIndex;
      }
      if (!extracted || !resolvedBlock) {
        return {
          status: "not-found",
          reason: "Target PDF block does not exist",
          location,
        };
      }
    } else {
      const batch = await executeExtract();
      if (isRevealResult(batch)) return batch;
      combinedSignal.throwIfAborted();
      if (this.disposed || !this.host.isCurrent(generation)) {
        return {
          status: "stale",
          reason: "Reveal superseded by a newer request",
          location,
        };
      }
      const postExtractCheck = validateRevealLocation(
        location,
        this.buildContext(),
      );
      if (postExtractCheck) return postExtractCheck;
      if (batch.pageId !== pageInfo.id) {
        return {
          status: "not-found",
          reason: "Target PDF pageId does not match extracted page",
          location,
        };
      }
      extracted = batch;
    }

    let userQuads: readonly (readonly number[])[] = [];
    let pageOnly = false;

    if (hasBlockRef) {
      const block = resolvedBlock ?? resolveBlock(extracted.blocks, anchor);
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
      userQuads = collectBlockQuads(block, anchor.startUtf16, anchor.endUtf16);
    } else if (hasTextRange) {
      const singleBlock =
        extracted.blocks.length === 1 && !extracted.hasMore
          ? extracted.blocks[0]
          : undefined;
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

    // Verify non-empty valid geometry before mutating active page or selection.
    const preRects = pageOnly
      ? extracted.width > 0 && extracted.height > 0
        ? [{ x: 0, y: 0, width: extracted.width, height: extracted.height }]
        : []
      : userQuads
          .map((quad) =>
            transformPdfQuadToHighlightRect(quad, extracted.displayMatrix, 1),
          )
          .filter(isPositiveRect);
    if (preRects.length === 0) {
      return {
        status: "not-found",
        reason: "Target PDF geometry is unavailable",
        location,
      };
    }

    const readingBefore = this.host.reading();
    const needsPaint =
      this.host.state().page !== pageInfo.id ||
      !this.host.layout() ||
      (readingBefore && !readingBefore.get(pageInfo.id));
    let committedPaint = false;
    if (needsPaint) {
      const painted = await this.host.paintPage(pageInfo.id, () => {
        if (!isStillCurrent()) return false;
        return validateRevealLocation(location, this.buildContext()) === null;
      });
      if (!painted) {
        if (combinedSignal.aborted) {
          callerSignal?.throwIfAborted();
          throw new DOMException("Aborted", "AbortError");
        }
        const staleCheck = validateRevealLocation(
          location,
          this.buildContext(),
        );
        return (
          staleCheck ?? {
            status: "stale",
            reason: "Reveal superseded by a newer request",
            location,
          }
        );
      }
      committedPaint = true;
    } else {
      await this.host.whenIdle();
    }

    if (!committedPaint) combinedSignal.throwIfAborted();
    if (this.disposed || !this.host.isCurrent(generation)) {
      return {
        status: "stale",
        reason: "Reveal superseded by a newer request",
        location,
      };
    }
    const postPaintCheck = validateRevealLocation(
      location,
      this.buildContext(),
    );
    if (postPaintCheck) return postPaintCheck;

    const { rawRects, displayRects, canvas, container } = computeDisplayRects(
      this.host,
      pageInfo.id,
      extracted,
      userQuads,
      pageOnly,
    );
    if (displayRects.length === 0) {
      return {
        status: "not-found",
        reason: "Target PDF geometry is unavailable",
        location,
      };
    }

    scrollRectsIntoViewport(this.host.viewport, canvas, rawRects);
    if (!committedPaint) combinedSignal.throwIfAborted();
    if (this.disposed || !this.host.isCurrent(generation)) {
      return {
        status: "stale",
        reason: "Reveal superseded by a newer request",
        location,
      };
    }

    const overlay = this.host.overlayFor(container);
    if (options?.highlight === false) {
      this.active = undefined;
      overlay.clear(false);
    } else {
      this.ensureScrollListener();
      this.active = {
        revision: this.host.state().revision,
        location: pdfLocation,
        pageId: pageInfo.id,
        pageNumber: anchor.page,
        extracted,
        userQuads,
        pageOnly,
        overlay,
        showing: true,
      };
      overlay.show(displayRects, `Revealed PDF page ${anchor.page}`);
    }
    return { status: "revealed", location };
  }

  dispose(): void {
    this.disposed = true;
    this.active = undefined;
  }
}
