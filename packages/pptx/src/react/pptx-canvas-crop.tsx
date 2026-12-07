import {
  useCallback,
  useLayoutEffect,
  useRef,
  useState,
  type PointerEvent,
} from "react";
import { createPortal } from "react-dom";
import { messages } from "@wasmoffice/ui/messages";
import { PointerTransformSession } from "@wasmoffice/web-core/interaction-session";
import type { PptxObject } from "../core/pptx-query.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import { PresentationInputError } from "../web/presentation-input-error.js";
import type { EditorController, UiSnapshot } from "./context.js";

type Crop = [number, number, number, number];
const grips = ["nw", "n", "ne", "e", "se", "s", "sw", "w"] as const;
type Grip = (typeof grips)[number] | "pan";
const clamp = (n: number, low: number, high: number) =>
  Math.max(low, Math.min(high, n));

function adjust(
  start: Crop,
  grip: Grip,
  dx: number,
  dy: number,
  sourceWidth: number,
  sourceHeight: number,
): Crop {
  // Round at the same 1/100000 increment written to DrawingML.
  const change = (
    near: number,
    far: number,
    delta: number,
    extent: number,
    fromNear: boolean,
    fromFar: boolean,
  ): [number, number] => {
    const d = Math.round((delta / extent) * 100000);
    const low = Math.round(near * 100000),
      high = Math.round(far * 100000);
    if (grip === "pan") {
      const shift = clamp(d, -low, high);
      return [(low + shift) / 100000, (high - shift) / 100000];
    }
    const max = 100000 - Math.max(1, Math.ceil(10000 / extent));
    return [
      fromNear ? clamp(low + d, 0, max - high) / 100000 : near,
      fromFar ? clamp(high - d, 0, max - low) / 100000 : far,
    ];
  };
  const [left, right] = change(
    start[0],
    start[2],
    dx,
    sourceWidth,
    grip.includes("w"),
    grip.includes("e"),
  );
  const [top, bottom] = change(
    start[1],
    start[3],
    dy,
    sourceHeight,
    grip.includes("n"),
    grip.includes("s"),
  );
  return [left, top, right, bottom];
}

export function PptxCanvasCrop({
  editor,
  controller,
  state,
  object,
  geometry,
  close,
}: {
  editor: PresentationEditor;
  controller: EditorController;
  state: UiSnapshot;
  object: PptxObject;
  geometry: NonNullable<PptxObject["geometry"]>;
  close(): void;
}) {
  const t = messages(state.locale),
    query = editor.getSnapshot().data;
  const { picture } = object;
  const [crop, setCrop] = useState<Crop>([
    picture.left,
    picture.top,
    picture.right,
    picture.bottom,
  ]);
  const [previewDrag] = useState(
    () => new PointerTransformSession<Crop>(setCrop),
  );
  const owner = useRef(Symbol()).current;
  const group = useRef<SVGGElement>(null);
  const drag = useRef<{
    pointer: number;
    handle: SVGElement;
    start: DOMPoint;
    crop: Crop;
    grip: Grip;
  } | null>(null);
  const target = useRef(query.selection).current;
  const revision = useRef(query.revision).current;
  const writing = useRef(false);
  const unavailable =
    state.saving ||
    !!state.document?.paused ||
    !!state.document?.recoveryNeeded ||
    state.mode === "view";
  const width = geometry.width / (1 - picture.left - picture.right),
    height = geometry.height / (1 - picture.top - picture.bottom);
  const left = (crop[0] - picture.left) * width,
    top = (crop[1] - picture.top) * height;
  const w = (1 - crop[0] - crop[2]) * width,
    h = (1 - crop[1] - crop[3]) * height;
  const { a, b, c, d, e, f } = geometry.matrix;
  const scale = ((editor.getSnapshot().zoom ?? 1) * 4) / 3;
  useLayoutEffect(() => {
    group.current
      ?.querySelector<SVGElement>('[tabindex="0"]')
      ?.focus({ preventScroll: true });
    return () => {
      previewDrag.finish();
      editor.appearancePreview.finish(owner);
    };
  }, [editor, owner, previewDrag]);
  const paint = useCallback(
    (next: Crop) => {
      setCrop(next);
      editor.appearancePreview.update(
        owner,
        target,
        { operation: "previewCropPptx", resizeFrame: true, crop: next },
        (reason) => controller.report(reason),
      );
    },
    [controller, editor, owner, target],
  );
  const cancelDrag = useCallback(() => {
    const session = drag.current;
    if (!session) return;
    drag.current = null;
    previewDrag.finish();
    if (session.handle.hasPointerCapture(session.pointer))
      session.handle.releasePointerCapture(session.pointer);
    if (!writing.current) setCrop(session.crop);
  }, [previewDrag]);
  useLayoutEffect(() => {
    const doc = editor.canvasContainer.ownerDocument;
    const onVisibilityChange = () => {
      if (doc.hidden) cancelDrag();
    };
    doc.defaultView?.addEventListener("blur", cancelDrag);
    doc.addEventListener("visibilitychange", onVisibilityChange);
    return () => {
      doc.defaultView?.removeEventListener("blur", cancelDrag);
      doc.removeEventListener("visibilitychange", onVisibilityChange);
    };
  }, [editor, cancelDrag]);
  function preview(next: Crop) {
    if (unavailable || writing.current || crop.every((v, i) => v === next[i]))
      return;
    paint(next);
  }
  function done() {
    if (unavailable || writing.current) return;
    if (
      crop[0] === picture.left &&
      crop[1] === picture.top &&
      crop[2] === picture.right &&
      crop[3] === picture.bottom
    ) {
      close();
      return;
    }
    writing.current = true;
    controller.run(async () => {
      try {
        const write = editor.editObjects(
          {
            action: "imageCrop",
            resizeFrame: true,
            left: crop[0],
            top: crop[1],
            right: crop[2],
            bottom: crop[3],
          },
          () => {
            const data = editor.getSnapshot().data;
            assertPresentationSelection(target, data.selection);
            if (data.revision !== revision)
              throw new PresentationInputError(
                "The selected objects have changed",
              );
          },
        );
        editor.appearancePreview.finish(owner, write);
        await write;
        close();
      } finally {
        writing.current = false;
      }
    });
  }
  const point = (event: PointerEvent) => {
    const matrix = group.current?.getScreenCTM();
    return (
      matrix &&
      new DOMPoint(event.clientX, event.clientY).matrixTransform(
        matrix.inverse(),
      )
    );
  };
  function begin(event: PointerEvent<SVGElement>, grip: Grip) {
    const start = point(event);
    if (
      !start ||
      event.button !== 0 ||
      !event.isPrimary ||
      drag.current ||
      unavailable
    )
      return;
    event.preventDefault();
    event.currentTarget.focus();
    event.currentTarget.setPointerCapture(event.pointerId);
    drag.current = {
      pointer: event.pointerId,
      handle: event.currentTarget,
      start,
      crop,
      grip,
    };
  }
  function move(event: PointerEvent) {
    const session = drag.current;
    if (session?.pointer !== event.pointerId) return;
    const end = point(event);
    if (end && !unavailable && !writing.current)
      previewDrag.update(
        adjust(
          session.crop,
          session.grip,
          end.x - session.start.x,
          end.y - session.start.y,
          width,
          height,
        ),
      );
  }
  const labels = t.cropGripLabels.split("|");
  const hit = 20 / scale,
    mark = 8 / scale;
  return (
    <>
      <button type="button" disabled={unavailable} onClick={done}>
        {t.finishCanvasCrop}
      </button>
      <button type="button" onClick={close}>
        {t.cancel}
      </button>
      {createPortal(
        <svg
          className="wasmoffice-pptx-crop-overlay"
          viewBox={`0 0 ${query.width} ${query.height}`}
          role="group"
          aria-label={t.canvasCrop}
          onKeyDown={(event) => {
            if (event.nativeEvent.isComposing) return;
            if (event.key === "Escape" || event.key === "Enter") {
              event.preventDefault();
              event.stopPropagation();
              if (event.key === "Escape") close();
              else done();
              return;
            }
            const grip =
              event.target instanceof SVGElement
                ? event.target.dataset.grip
                : undefined;
            if (
              !grip ||
              !["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown"].includes(
                event.key,
              )
            )
              return;
            event.preventDefault();
            event.stopPropagation();
            const step = event.shiftKey ? 10 : 1;
            const dx =
              event.key === "ArrowLeft"
                ? -step
                : event.key === "ArrowRight"
                  ? step
                  : 0;
            const dy =
              event.key === "ArrowUp"
                ? -step
                : event.key === "ArrowDown"
                  ? step
                  : 0;
            const determinant = a * d - b * c;
            if (determinant)
              preview(
                adjust(
                  crop,
                  grip as Grip,
                  (d * dx - c * dy) / determinant,
                  (a * dy - b * dx) / determinant,
                  width,
                  height,
                ),
              );
          }}
          onPointerMove={move}
          onPointerUp={(event) => {
            if (drag.current?.pointer === event.pointerId) {
              move(event);
              drag.current = null;
              const latest = previewDrag.finish();
              if (latest) paint(latest);
            }
          }}
          onPointerCancel={(event) => {
            if (drag.current?.pointer === event.pointerId) cancelDrag();
          }}
          onLostPointerCapture={(event) => {
            const session = drag.current;
            if (
              session?.pointer === event.pointerId &&
              !session.handle.hasPointerCapture(event.pointerId)
            )
              cancelDrag();
          }}
        >
          <g ref={group} transform={`matrix(${a} ${b} ${c} ${d} ${e} ${f})`}>
            <rect
              x={left}
              y={top}
              width={w}
              height={h}
              fill="transparent"
              stroke="white"
              strokeWidth={2 / scale}
              role="button"
              tabIndex={0}
              data-grip="pan"
              aria-label={t.moveCropFrame}
              style={{ cursor: "move" }}
              onPointerDown={(event) => begin(event, "pan")}
            />
            {grips.map((grip) => {
              const gx = grip.includes("w") ? -1 : grip.includes("e") ? 1 : 0;
              const gy = grip.includes("n") ? -1 : grip.includes("s") ? 1 : 0;
              const angle = Math.atan2(b * gx + d * gy, a * gx + c * gy);
              const index = (Math.round(angle / (Math.PI / 4)) + 11) % 8;
              const x =
                  left +
                  (grip.includes("w") ? 0 : grip.includes("e") ? w : w / 2),
                y =
                  top +
                  (grip.includes("n") ? 0 : grip.includes("s") ? h : h / 2);
              return (
                <g
                  key={grip}
                  transform={`translate(${x} ${y})`}
                  role="button"
                  aria-label={labels[index]}
                  tabIndex={0}
                  data-grip={grip}
                  style={{ cursor: `${grips[index]}-resize` }}
                  onPointerDown={(event) => begin(event, grip)}
                >
                  <rect
                    x={-hit / 2}
                    y={-hit / 2}
                    width={hit}
                    height={hit}
                    fill="transparent"
                  />
                  <rect
                    x={-mark / 2}
                    y={-mark / 2}
                    width={mark}
                    height={mark}
                    fill="#171717"
                    stroke="white"
                    strokeWidth={1.5 / scale}
                  />
                </g>
              );
            })}
          </g>
        </svg>,
        editor.canvasContainer,
      )}
    </>
  );
}
