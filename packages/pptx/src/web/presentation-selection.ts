import type { PptxGeometry, PptxPoint } from "../core/pptx.js";
import { pptxObjectSelectionCount } from "@open-document/wasm/engine-source";
import { PresentationInputError } from "./presentation-input-error.js";
import type {
  PptxHit,
  PptxObject,
  PptxQuery,
  PptxSelection,
} from "../core/pptx.js";

export const adjustmentHandleRadius = 5;

export function checkSelectionSize(selection: PptxSelection): void {
  if (selection.objects.length > pptxObjectSelectionCount)
    throw new PresentationInputError(
      `Select up to ${pptxObjectSelectionCount} objects at a time`,
    );
}

export function canTransformSelection(
  objects: readonly PptxObject[],
  operation?: "move" | "resize",
): boolean {
  return (
    objects.length > 0 &&
    objects.every(
      (object) =>
        object.geometry !== null &&
        !object.transformReason &&
        !(
          operation === "move" &&
          object.readOnlyReason === "Picture position is locked"
        ) &&
        !(
          operation === "resize" &&
          object.readOnlyReason === "Picture size is locked"
        ) &&
        object.parent === objects[0]?.parent,
    )
  );
}

export function samePresentationSelection(
  before: PptxSelection,
  after: PptxSelection,
): boolean {
  return (
    before.slide === after.slide &&
    before.mode === after.mode &&
    before.object === after.object &&
    before.anchor === after.anchor &&
    before.focus === after.focus &&
    before.objects.length === after.objects.length &&
    before.objects.every((id, index) => id === after.objects[index])
  );
}

export function assertPresentationSelection(
  before: PptxSelection,
  after: PptxSelection,
): void {
  if (!samePresentationSelection(before, after))
    throw new PresentationInputError("The selected objects have changed");
}

export function exitTextSelection(state: PptxQuery): PptxSelection {
  const object = state.objects.find(
    (item) => item.id === state.selection.object,
  );
  if (state.selection.mode === "object" && !object?.parent)
    return state.selection;
  return objectSelection(
    state,
    object?.parent || state.selection.object,
    false,
  );
}

export function objectSelection(
  state: PptxQuery,
  object: string,
  extend: boolean,
  mode: PptxSelection["mode"] = "object",
  anchor = 0,
  focus = anchor,
): PptxSelection {
  const objects =
    extend && mode === "object"
      ? state.selection.objects.includes(object)
        ? state.selection.objects.filter((id) => id !== object)
        : [...state.selection.objects, ...(object ? [object] : [])]
      : object
        ? [object]
        : [];
  return {
    slide: state.slide,
    object: objects.includes(object) ? object : (objects.at(-1) ?? ""),
    objects,
    mode,
    anchor,
    focus,
  };
}

export function presentationRotationHandle(
  geometry: PptxGeometry,
  scale: number,
  page: Pick<PptxQuery, "width" | "height">,
): (PptxPoint & { anchor: PptxPoint }) | undefined {
  if (!geometry.rotationHandle) return;
  const [tl, tr, br, bl] = geometry.outline;
  const [, , , , top, right, bottom, left] = geometry.handles;
  if (!tl || !tr || !br || !bl || !top || !right || !bottom || !left) return;
  const margin = 5 / scale;
  const axisGrip = (
    near: PptxPoint,
    far: PptxPoint,
    edgeX: number,
    edgeY: number,
    clipped: boolean,
  ) => {
    const length = Math.hypot(edgeX, edgeY);
    if (!length) return;
    const direction = (near.x - far.x) * -edgeY + (near.y - far.y) * edgeX;
    const offset = (direction < 0 ? -24 : 24) / scale / length;
    for (const amount of [offset, -offset]) {
      for (const anchor of [near, far]) {
        const distance = anchor === near ? amount : -amount;
        const x = anchor.x - edgeY * distance;
        const y = anchor.y + edgeX * distance;
        if (
          x >= margin &&
          x <= page.width - margin &&
          y >= margin &&
          y <= page.height - margin
        )
          return { x, y, anchor };
        if (!clipped) continue;
        // Only part of this edge is on the slide. Center the grip on the visible span.
        const t = visibleEdgeMidpoint(x, y, edgeX, edgeY, page, margin);
        if (t !== undefined)
          return {
            x: x + t * edgeX,
            y: y + t * edgeY,
            anchor: { x: anchor.x + t * edgeX, y: anchor.y + t * edgeY },
          };
      }
    }
  };
  for (const clipped of [false, true]) {
    const grip =
      axisGrip(bottom, top, br.x - bl.x, br.y - bl.y, clipped) ??
      axisGrip(right, left, br.x - tr.x, br.y - tr.y, clipped);
    if (grip) return grip;
  }
}

function visibleEdgeMidpoint(
  x: number,
  y: number,
  dx: number,
  dy: number,
  page: Pick<PptxQuery, "width" | "height">,
  margin: number,
): number | undefined {
  let start = -0.5,
    end = 0.5;
  for (const [center, delta, limit] of [
    [x, dx, page.width],
    [y, dy, page.height],
  ] as const) {
    if (limit < 2 * margin) return;
    if (delta === 0) {
      if (center < margin || center > limit - margin) return;
    } else {
      const a = (margin - center) / delta;
      const b = (limit - margin - center) / delta;
      start = Math.max(start, Math.min(a, b));
      end = Math.min(end, Math.max(a, b));
    }
  }
  if (start <= end) return (start + end) / 2;
}

export function pointerSelection(
  state: PptxQuery,
  hit: PptxHit,
  handle: number,
  text: boolean,
  extend: boolean,
): PptxSelection {
  if (handle) return state.selection;
  const mode =
    hit.object &&
    !hit.textReadOnlyReason &&
    (text ||
      (state.selection.mode === "text" &&
        (hit.object === state.selection.object ||
          !!state.objects.find((object) => object.id === hit.object)?.parent)))
      ? "text"
      : "object";
  if (mode === "text")
    return {
      ...objectSelection(state, hit.object, false),
      mode,
      anchor:
        extend && hit.object === state.selection.object
          ? state.selection.anchor
          : hit.offset,
      focus: hit.offset,
    };
  if (
    !extend &&
    state.selection.mode === "object" &&
    state.selection.objects.includes(hit.object)
  )
    return { ...state.selection, object: hit.object };
  return objectSelection(state, hit.object, extend);
}
