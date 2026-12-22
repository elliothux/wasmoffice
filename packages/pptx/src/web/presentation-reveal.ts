import type {
  DocumentLocation,
  PptxAnchor,
  RevealResult,
} from "@wasmoffice/wasm/inspect";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import {
  validateRevealLocation,
  type HighlightRect,
  type RevealOptions,
  type RevealOverlay,
} from "@wasmoffice/web-core/reveal";
import type { PptxObject, PptxQuery, PptxSelection } from "../core/pptx.js";

export interface PresentationRevealHost {
  state(): PptxQuery;
  snapshot(): EditorSnapshot<PptxQuery>;
  contentVersion(): string | undefined;
  initialRevision: number;
  dirty(): boolean;
  scale(): number;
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

export function resolvePptxObjectByPath(
  objects: readonly PptxObject[],
  objectPath: string,
): PptxObject | undefined {
  const byId = new Map<string, PptxObject>();
  for (const object of objects) {
    if (!byId.has(object.id)) byId.set(object.id, object);
  }
  for (const object of objects) {
    const segments = [pptxObjectLocalId(object)];
    let parentId = object.parent;
    let depth = 0;
    while (parentId && depth < 32) {
      const parent = byId.get(parentId);
      if (!parent) break;
      segments.push(pptxObjectLocalId(parent));
      parentId = parent.parent;
      depth++;
    }
    const computedPath = `${pptxObjectSourcePrefix(object)}${segments.reverse().join("/")}`;
    if (computedPath === objectPath) return object;
  }
  return byId.get(objectPath);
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

export async function revealPresentation(
  host: PresentationRevealHost,
  location: DocumentLocation,
  options?: RevealOptions,
): Promise<RevealResult> {
  options?.signal?.throwIfAborted();
  const generation = host.nextGeneration();
  const validationError = validateRevealLocation(location, {
    format: "pptx",
    contentVersion: host.contentVersion(),
    sessionId: host.snapshot().documentId,
    revision: host.state().revision,
    initialRevision: host.initialRevision,
    dirty: host.dirty(),
    allowHidden: true,
    allowNotes: true,
  });
  if (validationError) return validationError;
  if (location.format !== "pptx") {
    return {
      status: "unsupported",
      reason: "Document location format does not match current document",
      location,
    };
  }

  const initialState = host.state();
  const resolvedSlide = resolveSlide(initialState, location.anchor);
  if (!resolvedSlide) {
    return {
      status: "not-found",
      reason: "Target slide does not exist",
      location,
    };
  }
  if (
    resolvedSlide.slide.hidden &&
    location.viewPolicy?.includeHidden !== true
  ) {
    return {
      status: "forbidden",
      reason: "Target slide is hidden",
      location,
    };
  }

  const previousSlide = initialState.slide;
  const previousSelection = structuredClone(initialState.selection);
  const switchedSlide = resolvedSlide.slide.id !== previousSlide;
  if (switchedSlide) {
    await host.showSlide(resolvedSlide.slide.id);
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

  const current = host.state();
  if (current.slide !== resolvedSlide.slide.id) {
    return {
      status: "not-found",
      reason: "Target slide is no longer available",
      location,
    };
  }

  const rollbackSlide = async (): Promise<void> => {
    if (switchedSlide && host.isCurrent(generation)) {
      await host.restoreSelection(previousSelection);
    }
  };

  const { objectPath, startUtf16, endUtf16 } = location.anchor;
  const scale = host.scale();
  let rects: HighlightRect[] = [];
  let announcement = `Revealed slide ${location.anchor.slideIndex}`;

  if (objectPath === "") {
    if (!validTextOffsets(startUtf16, endUtf16)) {
      await rollbackSlide();
      return {
        status: "not-found",
        reason: "Target text range is invalid",
        location,
      };
    }
    rects = [
      {
        x: 0,
        y: 0,
        width: current.width * scale,
        height: current.height * scale,
      },
    ];
    if (resolvedSlide.slide.title) {
      announcement = `Revealed slide ${location.anchor.slideIndex}: ${resolvedSlide.slide.title}`;
    }
  } else if (objectPath === "notes") {
    if (!validTextOffsets(startUtf16, endUtf16, current.notes.text.length)) {
      await rollbackSlide();
      return {
        status: "not-found",
        reason: "Target speaker notes range does not exist",
        location,
      };
    }
    announcement = `Revealed speaker notes on slide ${location.anchor.slideIndex}`;
  } else {
    if (typeof objectPath !== "string") {
      await rollbackSlide();
      return {
        status: "not-found",
        reason: "Invalid object path",
        location,
      };
    }
    const target = resolvePptxObjectByPath(current.objects, objectPath);
    if (!target) {
      await rollbackSlide();
      return {
        status: "not-found",
        reason: "Target object does not exist on slide",
        location,
      };
    }
    if (target.hidden && location.viewPolicy?.includeHidden !== true) {
      await rollbackSlide();
      return {
        status: "forbidden",
        reason: "Target object is hidden",
        location,
      };
    }
    if (!validTextOffsets(startUtf16, endUtf16)) {
      await rollbackSlide();
      return {
        status: "not-found",
        reason: "Target text range is invalid",
        location,
      };
    }
    const bounds = resolveObjectBounds(target, current.objects);
    if (!bounds) {
      await rollbackSlide();
      return {
        status: "unsupported",
        reason: "Target object bounds are unavailable",
        location,
      };
    }
    const scaledRect: HighlightRect = {
      x: bounds.x * scale,
      y: bounds.y * scale,
      width: bounds.width * scale,
      height: bounds.height * scale,
    };
    rects = [scaledRect];
    scrollRectIntoViewport(host.viewport, host.canvas, scaledRect);
    const label = target.name || target.kind;
    announcement = `Revealed ${label} on slide ${location.anchor.slideIndex}`;
  }

  options?.signal?.throwIfAborted();
  if (!host.isCurrent(generation)) {
    return {
      status: "stale",
      reason: "Reveal superseded by a newer request",
      location,
    };
  }
  host.overlay().show(options?.highlight === false ? [] : rects, announcement);
  return { status: "revealed", location };
}
