import { DocumentError } from "@wasmoffice/wasm/abi/session";
import type {
  DocumentLocation,
  PptxAnchor,
  PptxDocumentLocation,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import {
  resolveEffectiveRevealViewPolicy,
  resolveRevealHostPolicy,
  validateRevealLocation,
  type HighlightRect,
  type RevealHostPolicy,
  type RevealOptions,
  type RevealOverlay,
  type RevealValidationContext,
} from "@wasmoffice/web-core/reveal";
import type { PptxObject, PptxQuery, PptxSelection } from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";

export interface PresentationRevealHost {
  readonly client: PptxClient;
  readonly signal: AbortSignal;
  state(): PptxQuery;
  snapshot(): EditorSnapshot<PptxQuery>;
  contentVersion(): string | undefined;
  initialRevision: number;
  recoveredFromJournal(): boolean;
  revealPolicy(): RevealHostPolicy;
  dirty(): boolean;
  scale(): number;
  profile(): Record<string, string>;
  viewport: HTMLElement;
  canvas: HTMLCanvasElement;
  overlay(): RevealOverlay;
  nextGeneration(): number;
  isCurrent(generation: number): boolean;
  whenIdle(): Promise<void>;
  showSlide(slide: string): Promise<void>;
  restoreSelection(selection: PptxSelection): Promise<void>;
}

interface SlideResolution {
  readonly slide: PptxQuery["slides"][number];
  readonly index: number;
}

interface ActivePptxReveal {
  readonly revision: number;
  readonly slideId: string;
  readonly anchor: PptxAnchor;
  readonly location: PptxDocumentLocation;
  readonly measuredRects: readonly HighlightRect[] | undefined;
  readonly hasRects: boolean;
  showing: boolean;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function resolveSlide(
  state: PptxQuery,
  anchor: PptxAnchor,
): SlideResolution | undefined {
  if (
    typeof anchor.slideIndex !== "number" ||
    !Number.isInteger(anchor.slideIndex) ||
    anchor.slideIndex < 1 ||
    anchor.slideIndex > state.slides.length
  ) {
    return undefined;
  }
  if (typeof anchor.slidePart === "string" && anchor.slidePart.length > 0) {
    const byPart = state.slides.findIndex((s) => s.id === anchor.slidePart);
    if (byPart < 0 || byPart + 1 !== anchor.slideIndex) return undefined;
    const slide = state.slides[byPart];
    return slide ? { slide, index: byPart } : undefined;
  }
  const slide = state.slides[anchor.slideIndex - 1];
  return slide ? { slide, index: anchor.slideIndex - 1 } : undefined;
}

function pptxObjectLocalId(object: PptxObject): string {
  if (object.parent && object.id.startsWith(`${object.parent}/`)) {
    return object.id.slice(object.parent.length + 1);
  }
  const hash = object.id.indexOf("#");
  return hash >= 0 ? object.id.slice(hash + 1) : object.id;
}

function pptxObjectSourcePrefix(object: PptxObject): string {
  const hash = object.id.indexOf("#");
  if (hash < 0) return "";
  const part = object.id.slice(0, hash);
  if (part.includes("slideLayout")) return "layout:";
  if (part.includes("slideMaster")) return "master:";
  return "";
}

function computePptxObjectPath(
  object: PptxObject,
  byId: ReadonlyMap<string, PptxObject>,
): string {
  const segments = [pptxObjectLocalId(object)];
  let parentId = object.parent;
  for (let depth = 0; parentId && depth < 32; depth++) {
    const parent = byId.get(parentId);
    if (!parent) break;
    segments.push(pptxObjectLocalId(parent));
    parentId = parent.parent;
  }
  return `${pptxObjectSourcePrefix(object)}${segments.reverse().join("/")}`;
}

export function resolvePptxObjectByPath(
  objects: readonly PptxObject[],
  objectPath: string,
): PptxObject | undefined {
  const byId = new Map(objects.map((object) => [object.id, object]));
  return (
    objects.find((o) => computePptxObjectPath(o, byId) === objectPath) ??
    byId.get(objectPath)
  );
}

function canonicalPptxObjectPath(
  objects: readonly PptxObject[],
  object: PptxObject,
): string {
  return computePptxObjectPath(
    object,
    new Map(objects.map((entry) => [entry.id, entry])),
  );
}

function geometryBounds(
  geometry: NonNullable<PptxObject["geometry"]>,
): HighlightRect | undefined {
  const { a, b, c, d, e, f } = geometry.matrix;
  const corners = [
    [0, 0],
    [geometry.width, 0],
    [geometry.width, geometry.height],
    [0, geometry.height],
  ] as const;
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const [cx, cy] of corners) {
    const px = a * cx + c * cy + e;
    const py = b * cx + d * cy + f;
    if (!Number.isFinite(px) || !Number.isFinite(py)) return undefined;
    minX = Math.min(minX, px);
    minY = Math.min(minY, py);
    maxX = Math.max(maxX, px);
    maxY = Math.max(maxY, py);
  }
  return {
    x: minX,
    y: minY,
    width: Math.max(0, maxX - minX),
    height: Math.max(0, maxY - minY),
  };
}

function scaleMeasuredRects(
  measured: readonly HighlightRect[],
  scale: number,
): HighlightRect[] {
  return measured
    .filter(
      (rect) =>
        Number.isFinite(rect.x) &&
        Number.isFinite(rect.y) &&
        Number.isFinite(rect.width) &&
        Number.isFinite(rect.height) &&
        rect.width > 0 &&
        rect.height > 0,
    )
    .map((rect) => ({
      x: rect.x * scale,
      y: rect.y * scale,
      width: rect.width * scale,
      height: rect.height * scale,
    }))
    .filter((rect) => rect.width > 0 && rect.height > 0);
}

function resolveObjectBounds(
  target: PptxObject,
  objects: readonly PptxObject[],
): HighlightRect | undefined {
  if (target.geometry) return geometryBounds(target.geometry);
  const descendants = new Set<string>([target.id]);
  let expanded = true;
  while (expanded) {
    expanded = false;
    for (const item of objects) {
      if (
        item.parent &&
        descendants.has(item.parent) &&
        !descendants.has(item.id)
      ) {
        descendants.add(item.id);
        expanded = true;
      }
    }
  }
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  let found = false;
  for (const item of objects) {
    if (item.id === target.id || !descendants.has(item.id) || !item.geometry) {
      continue;
    }
    const box = geometryBounds(item.geometry);
    if (!box) continue;
    minX = Math.min(minX, box.x);
    minY = Math.min(minY, box.y);
    maxX = Math.max(maxX, box.x + box.width);
    maxY = Math.max(maxY, box.y + box.height);
    found = true;
  }
  return found
    ? {
        x: minX,
        y: minY,
        width: Math.max(0, maxX - minX),
        height: Math.max(0, maxY - minY),
      }
    : undefined;
}

function validTextOffsets(
  startUtf16: number | undefined,
  endUtf16: number | undefined,
  maxLength?: number,
): boolean {
  if (
    startUtf16 !== undefined &&
    (!Number.isInteger(startUtf16) || startUtf16 < 0)
  ) {
    return false;
  }
  if (
    endUtf16 !== undefined &&
    (!Number.isInteger(endUtf16) || endUtf16 < (startUtf16 ?? 0))
  ) {
    return false;
  }
  if (
    maxLength !== undefined &&
    ((startUtf16 !== undefined && startUtf16 > maxLength) ||
      (endUtf16 !== undefined && endUtf16 > maxLength))
  ) {
    return false;
  }
  return true;
}

function isMasterObjectPath(objectPath: string): boolean {
  return objectPath.startsWith("master:") || objectPath.startsWith("layout:");
}

function computeHighlightRectsForState(
  state: PptxQuery,
  anchor: PptxAnchor,
  scale: number,
): HighlightRect[] {
  if (anchor.objectPath === "") {
    const width = state.width * scale;
    const height = state.height * scale;
    if (width <= 0 || height <= 0) return [];
    return [{ x: 0, y: 0, width, height }];
  }
  if (anchor.objectPath === "notes") return [];
  const target = resolvePptxObjectByPath(state.objects, anchor.objectPath);
  if (!target) return [];
  const bounds = resolveObjectBounds(target, state.objects);
  if (!bounds) return [];
  const scaledRect: HighlightRect = {
    x: bounds.x * scale,
    y: bounds.y * scale,
    width: bounds.width * scale,
    height: bounds.height * scale,
  };
  return scaledRect.width > 0 && scaledRect.height > 0 ? [scaledRect] : [];
}

function matchExtractedObject(
  objects: readonly unknown[],
  objectPath: string,
): { hidden: boolean; text: string | undefined; path: string } | undefined {
  for (const raw of objects) {
    if (!isRecord(raw)) continue;
    const loc = isRecord(raw.location) ? raw.location : undefined;
    const anchor = isRecord(loc?.anchor) ? loc.anchor : undefined;
    const canonical =
      (typeof raw.objectPath === "string" && raw.objectPath) ||
      (typeof loc?.objectPath === "string" && loc.objectPath) ||
      (typeof anchor?.objectPath === "string" && anchor.objectPath) ||
      objectPath;
    if (
      raw.objectPath === objectPath ||
      loc?.objectPath === objectPath ||
      anchor?.objectPath === objectPath ||
      raw.id === objectPath
    ) {
      return {
        hidden: raw.hidden === true,
        text: typeof raw.text === "string" ? raw.text : undefined,
        path: canonical,
      };
    }
    if (Array.isArray(raw.children)) {
      const nested = matchExtractedObject(raw.children, objectPath);
      if (nested) return nested;
    }
  }
  return undefined;
}

function readExtractedNotesText(notes: unknown): string | undefined {
  if (typeof notes === "string") return notes;
  if (isRecord(notes) && typeof notes.text === "string") return notes.text;
  return undefined;
}

function scrollRectIntoViewport(
  viewport: HTMLElement,
  canvas: HTMLElement,
  rect: HighlightRect,
): void {
  if (viewport.clientWidth <= 0 || viewport.clientHeight <= 0) return;
  const vpRect = viewport.getBoundingClientRect();
  const canvasRect = canvas.getBoundingClientRect();
  if (vpRect.width <= 0 || vpRect.height <= 0) return;
  const relLeft = canvasRect.left - vpRect.left + viewport.scrollLeft + rect.x;
  const relTop = canvasRect.top - vpRect.top + viewport.scrollTop + rect.y;
  const relRight = relLeft + rect.width;
  const relBottom = relTop + rect.height;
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

export class PresentationRevealController {
  private active: ActivePptxReveal | undefined;
  private scrollBound = false;
  private committedGeneration = 0;
  private disposed = false;

  constructor(private readonly host: PresentationRevealHost) {}

  private buildContext(): RevealValidationContext {
    return {
      format: "pptx",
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
    const overlay = this.host.overlay();
    if (!overlay.isActive && active.showing) {
      this.active = undefined;
      return;
    }
    const state = this.host.state();
    if (state.revision !== active.revision || state.slide !== active.slideId) {
      this.active = undefined;
      overlay.clear(false);
      return;
    }
    if (!active.hasRects) return;
    const rects = active.measuredRects
      ? scaleMeasuredRects(active.measuredRects, this.host.scale())
      : computeHighlightRectsForState(state, active.anchor, this.host.scale());
    if (rects.length === 0) {
      this.active = undefined;
      overlay.clear(false);
      return;
    }
    active.showing = true;
    overlay.updateRects(rects);
  }

  onPolicyChange(): void {
    const active = this.active;
    if (!active || this.disposed || this.host.signal.aborted) return;
    if (validateRevealLocation(active.location, this.buildContext()) !== null) {
      this.active = undefined;
      this.host.overlay().clear(false);
    }
  }

  private async measureSubRange(
    slideIndex: number,
    objectPath: string,
    startUtf16: number,
    endUtf16: number,
    effective: ReturnType<typeof resolveEffectiveRevealViewPolicy>,
  ): Promise<readonly HighlightRect[] | null> {
    try {
      const measured = await this.host.client.execute({
        operation: "extractPptxBlocks",
        startSlide: slideIndex,
        limit: 1,
        includeHidden: effective.includeHidden,
        includeNotes: effective.includeNotes,
        includeMaster: effective.includeMaster,
        measureRange: { slideIndex, objectPath, startUtf16, endUtf16 },
        profile: this.host.profile(),
      });
      return measured.measuredRects ?? [];
    } catch (error) {
      if (
        error instanceof DocumentError &&
        (error.code === "invalid-object" ||
          error.code === "invalid-selection" ||
          error.code === "invalid-slide")
      ) {
        return null;
      }
      throw error;
    }
  }

  async reveal(
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> {
    if (this.disposed) throw new Error("Editor is disposed");
    const callerSignal = options?.signal;
    const combinedSignal = callerSignal
      ? AbortSignal.any([this.host.signal, callerSignal])
      : this.host.signal;
    combinedSignal.throwIfAborted();

    const preContext = this.buildContext();
    const validationError = validateRevealLocation(location, preContext);
    if (validationError) return validationError;
    if (location.format !== "pptx") {
      return {
        status: "unsupported",
        reason: "Document location format does not match current document",
        location,
      };
    }

    const pptxLocation: PptxDocumentLocation = location;
    const effective = resolveEffectiveRevealViewPolicy(
      pptxLocation.viewPolicy,
      preContext,
    );
    const { anchor } = pptxLocation;
    const { objectPath, startUtf16, endUtf16 } = anchor;
    if (typeof objectPath !== "string") {
      return {
        status: "not-found",
        reason: "Invalid object path",
        location,
      };
    }
    if (objectPath === "notes" && !effective.includeNotes) {
      return {
        status: "forbidden",
        reason: "Speaker notes are excluded by current view policy",
        location,
      };
    }
    if (isMasterObjectPath(objectPath) && !effective.includeMaster) {
      return {
        status: "forbidden",
        reason: "Master and layout objects are excluded by current view policy",
        location,
      };
    }

    const generation = this.host.nextGeneration();
    const stale = (): RevealResult => ({
      status: "stale",
      reason: "Reveal superseded by a newer request",
      location,
    });
    const initialState = this.host.state();
    const resolvedSlide = resolveSlide(initialState, anchor);
    if (!resolvedSlide) {
      return {
        status: "not-found",
        reason: "Target slide does not exist",
        location,
      };
    }
    if (resolvedSlide.slide.hidden && !effective.includeHidden) {
      return {
        status: "forbidden",
        reason: "Target slide is hidden",
        location,
      };
    }

    const previousSlide = initialState.slide;
    const previousSelection = structuredClone(initialState.selection);
    const switchedSlide = resolvedSlide.slide.id !== previousSlide;
    const isObjectAnchor = objectPath !== "" && objectPath !== "notes";
    const hasSubRange =
      isObjectAnchor && (startUtf16 !== undefined || endUtf16 !== undefined);
    let measuredRects: readonly HighlightRect[] | undefined;

    // Pre-validate cross-slide target before mutating the active slide/selection.
    if (switchedSlide) {
      const startSlide = resolvedSlide.index + 1;
      if (startSlide !== anchor.slideIndex) {
        return {
          status: "not-found",
          reason: "Target slide index does not match resolved slide",
          location,
        };
      }
      const extracted = await this.host.client.execute({
        operation: "extractPptxBlocks",
        startSlide,
        limit: 1,
        includeHidden: effective.includeHidden,
        includeNotes: effective.includeNotes,
        includeMaster: effective.includeMaster,
      });
      combinedSignal.throwIfAborted();
      if (this.disposed || !this.host.isCurrent(generation)) return stale();
      const recheck = validateRevealLocation(location, this.buildContext());
      if (recheck) return recheck;
      const slideBlock = extracted.blocks.find(
        (b) => b.slideIndex === anchor.slideIndex,
      );
      if (!slideBlock) {
        return {
          status: "not-found",
          reason: "Target slide does not exist",
          location,
        };
      }
      if (slideBlock.hidden && !effective.includeHidden) {
        return {
          status: "forbidden",
          reason: "Target slide is hidden",
          location,
        };
      }
      if (objectPath === "") {
        if (
          !validTextOffsets(
            startUtf16,
            endUtf16,
            slideBlock.text.length > 0 ? slideBlock.text.length : undefined,
          )
        ) {
          return {
            status: "not-found",
            reason: "Target text range is invalid",
            location,
          };
        }
      } else if (objectPath === "notes") {
        const notesText = readExtractedNotesText(slideBlock.notes);
        if (
          notesText === undefined ||
          !validTextOffsets(startUtf16, endUtf16, notesText.length)
        ) {
          return {
            status: "not-found",
            reason: "Target speaker notes range does not exist",
            location,
          };
        }
      } else {
        const extractedObj = matchExtractedObject(
          slideBlock.objects,
          objectPath,
        );
        if (extractedObj) {
          if (extractedObj.hidden && !effective.includeHidden) {
            return {
              status: "forbidden",
              reason: "Target object is hidden",
              location,
            };
          }
          if (
            extractedObj.text !== undefined &&
            !validTextOffsets(startUtf16, endUtf16, extractedObj.text.length)
          ) {
            return {
              status: "not-found",
              reason: "Target text range is out of bounds",
              location,
            };
          }
          if (hasSubRange) {
            if (!validTextOffsets(startUtf16, endUtf16)) {
              return {
                status: "not-found",
                reason: "Target text range is invalid",
                location,
              };
            }
            const rangeStart = startUtf16 ?? 0;
            const rangeEnd = endUtf16 ?? extractedObj.text?.length;
            if (rangeEnd !== undefined) {
              const measured = await this.measureSubRange(
                startSlide,
                extractedObj.path,
                rangeStart,
                rangeEnd,
                effective,
              );
              combinedSignal.throwIfAborted();
              if (this.disposed || !this.host.isCurrent(generation))
                return stale();
              const postMeasureCheck = validateRevealLocation(
                location,
                this.buildContext(),
              );
              if (postMeasureCheck) return postMeasureCheck;
              if (measured === null) {
                return {
                  status: "not-found",
                  reason: "Target text range is out of bounds",
                  location,
                };
              }
              measuredRects = measured;
            }
          }
        }
      }
    } else {
      await this.host.whenIdle();
      combinedSignal.throwIfAborted();
      if (this.disposed || !this.host.isCurrent(generation)) return stale();
      const recheck = validateRevealLocation(location, this.buildContext());
      if (recheck) return recheck;
      const sameSlideError = this.validateOnCurrentSlide(
        this.host.state(),
        anchor,
        effective,
        pptxLocation,
      );
      if (sameSlideError) return sameSlideError;
      if (hasSubRange) {
        const objects = this.host.state().objects;
        const target = resolvePptxObjectByPath(objects, objectPath)!;
        const measured = await this.measureSubRange(
          resolvedSlide.index + 1,
          canonicalPptxObjectPath(objects, target),
          startUtf16 ?? 0,
          endUtf16 ?? target.text.length,
          effective,
        );
        combinedSignal.throwIfAborted();
        if (this.disposed || !this.host.isCurrent(generation)) return stale();
        const postMeasureCheck = validateRevealLocation(
          location,
          this.buildContext(),
        );
        if (postMeasureCheck) return postMeasureCheck;
        if (measured === null) {
          return {
            status: "not-found",
            reason: "Target text range is out of bounds",
            location,
          };
        }
        measuredRects = measured;
      }
    }

    let didSwitchSlide = false;
    const rollbackSlide = async (): Promise<void> => {
      if (
        didSwitchSlide &&
        !this.disposed &&
        this.committedGeneration < generation &&
        this.host.state().slide === resolvedSlide.slide.id
      ) {
        didSwitchSlide = false;
        await this.host.restoreSelection(previousSelection).catch(() => {});
      }
    };

    const needsShowSlide = this.host.state().slide !== resolvedSlide.slide.id;
    if (needsShowSlide) {
      if (combinedSignal.aborted) {
        callerSignal?.throwIfAborted();
        throw new DOMException("Aborted", "AbortError");
      }
      if (this.disposed || !this.host.isCurrent(generation)) return stale();
      try {
        await this.host.showSlide(resolvedSlide.slide.id);
        didSwitchSlide = true;
      } catch (error) {
        if (this.host.state().slide === resolvedSlide.slide.id) {
          didSwitchSlide = true;
          await rollbackSlide();
        }
        throw error;
      }
    }

    if (combinedSignal.aborted) {
      await rollbackSlide();
      callerSignal?.throwIfAborted();
      throw new DOMException("Aborted", "AbortError");
    }
    if (this.disposed || !this.host.isCurrent(generation)) {
      await rollbackSlide();
      return stale();
    }

    const postSwitchCheck = validateRevealLocation(
      location,
      this.buildContext(),
    );
    if (postSwitchCheck) {
      await rollbackSlide();
      return postSwitchCheck;
    }

    const current = this.host.state();
    if (current.slide !== resolvedSlide.slide.id) {
      await rollbackSlide();
      return {
        status: "not-found",
        reason: "Target slide is no longer available",
        location,
      };
    }

    const currentCheck = this.validateOnCurrentSlide(
      current,
      anchor,
      effective,
      pptxLocation,
    );
    if (currentCheck) {
      await rollbackSlide();
      return currentCheck;
    }

    const scale = this.host.scale();
    let rects: HighlightRect[] = [];
    let announcement = `Revealed slide ${anchor.slideIndex}`;

    if (objectPath === "") {
      rects = computeHighlightRectsForState(current, anchor, scale);
      if (rects.length === 0) {
        await rollbackSlide();
        return {
          status: "unsupported",
          reason: "Slide dimensions are unavailable",
          location,
        };
      }
      if (resolvedSlide.slide.title) {
        announcement = `Revealed slide ${anchor.slideIndex}: ${resolvedSlide.slide.title}`;
      }
    } else if (objectPath === "notes") {
      announcement = `Revealed speaker notes on slide ${anchor.slideIndex}`;
    } else {
      const target = resolvePptxObjectByPath(current.objects, objectPath)!;
      if (hasSubRange && measuredRects === undefined) {
        const measured = await this.measureSubRange(
          resolvedSlide.index + 1,
          canonicalPptxObjectPath(current.objects, target),
          startUtf16 ?? 0,
          endUtf16 ?? target.text.length,
          effective,
        );
        if (combinedSignal.aborted) {
          await rollbackSlide();
          callerSignal?.throwIfAborted();
          throw new DOMException("Aborted", "AbortError");
        }
        if (this.disposed || !this.host.isCurrent(generation)) {
          await rollbackSlide();
          return stale();
        }
        const postMeasureCheck = validateRevealLocation(
          location,
          this.buildContext(),
        );
        if (postMeasureCheck) {
          await rollbackSlide();
          return postMeasureCheck;
        }
        if (measured === null) {
          await rollbackSlide();
          return {
            status: "not-found",
            reason: "Target text range is out of bounds",
            location,
          };
        }
        measuredRects = measured;
      }
      rects = hasSubRange
        ? scaleMeasuredRects(measuredRects ?? [], scale)
        : computeHighlightRectsForState(current, anchor, scale);
      if (rects.length === 0) {
        await rollbackSlide();
        return {
          status: "unsupported",
          reason: "Target object bounds are unavailable",
          location,
        };
      }
      scrollRectIntoViewport(this.host.viewport, this.host.canvas, rects[0]!);
      const label = target.name || target.kind;
      announcement = `Revealed ${label} on slide ${anchor.slideIndex}`;
    }

    if (combinedSignal.aborted) {
      await rollbackSlide();
      callerSignal?.throwIfAborted();
      throw new DOMException("Aborted", "AbortError");
    }
    if (this.disposed || !this.host.isCurrent(generation)) {
      await rollbackSlide();
      return stale();
    }

    this.committedGeneration = generation;
    const overlay = this.host.overlay();
    if (options?.highlight === false) {
      this.active = undefined;
      overlay.clear(false);
    } else {
      this.ensureScrollListener();
      this.active = {
        revision: current.revision,
        slideId: current.slide,
        anchor,
        location: pptxLocation,
        measuredRects: hasSubRange ? measuredRects : undefined,
        hasRects: rects.length > 0,
        showing: true,
      };
      overlay.show(rects, announcement);
    }
    return { status: "revealed", location };
  }

  private validateOnCurrentSlide(
    current: PptxQuery,
    anchor: PptxAnchor,
    effective: ReturnType<typeof resolveEffectiveRevealViewPolicy>,
    location: PptxDocumentLocation,
  ): RevealResult | null {
    const { objectPath, startUtf16, endUtf16 } = anchor;
    if (objectPath === "") {
      if (!validTextOffsets(startUtf16, endUtf16)) {
        return {
          status: "not-found",
          reason: "Target text range is invalid",
          location,
        };
      }
      return null;
    }
    if (objectPath === "notes") {
      if (!effective.includeNotes) {
        return {
          status: "forbidden",
          reason: "Speaker notes are excluded by current view policy",
          location,
        };
      }
      if (!validTextOffsets(startUtf16, endUtf16, current.notes.text.length)) {
        return {
          status: "not-found",
          reason: "Target speaker notes range does not exist",
          location,
        };
      }
      return null;
    }
    const target = resolvePptxObjectByPath(current.objects, objectPath);
    if (!target) {
      return {
        status: "not-found",
        reason: "Target object does not exist on slide",
        location,
      };
    }
    if (target.hidden && !effective.includeHidden) {
      return {
        status: "forbidden",
        reason: "Target object is hidden",
        location,
      };
    }
    if (!validTextOffsets(startUtf16, endUtf16, target.text.length)) {
      return {
        status: "not-found",
        reason: "Target text range is out of bounds",
        location,
      };
    }
    const bounds = resolveObjectBounds(target, current.objects);
    if (!bounds || bounds.width <= 0 || bounds.height <= 0) {
      return {
        status: "unsupported",
        reason: "Target object bounds are unavailable",
        location,
      };
    }
    return null;
  }

  dispose(): void {
    this.disposed = true;
    this.active = undefined;
  }
}
