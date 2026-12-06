import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { messages } from "@open-document/ui/messages";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { XlsxShape, XlsxShapeSettings } from "../core/xlsx-shapes.js";
import type { EditorController, UiSnapshot } from "./context.js";

type FrameField = "x" | "y" | "width" | "height";

function frameEdit(shape: XlsxShape, key: FrameField, value: number) {
  if (shape.locks?.select || !Number.isFinite(value) || value === shape[key])
    return shape;
  if (key === "x" || key === "y")
    return !shape.locks?.move && value >= 0 && value <= 1e9
      ? { ...shape, [key]: value }
      : shape;

  if (shape.locks?.resize || (shape.locks?.aspect && shape[key] === 0))
    return shape;
  const other = key === "width" ? "height" : "width";
  const paired = shape.locks?.aspect
    ? (value / shape[key]) * shape[other]
    : shape[other];
  const min = shape.kind === "line" ? 0 : 0.1;
  if (
    value < min ||
    value > 14400 ||
    paired < min ||
    paired > 14400 ||
    Math.max(value, paired) < 0.1
  )
    return shape;
  return { ...shape, [key]: value, [other]: paired };
}

export function shapeProperties(
  current: XlsxShape,
  draft: XlsxShape,
): XlsxShapeSettings {
  const expand = current.kind === "line" && draft.kind !== "line";
  return {
    ...draft,
    x: current.x,
    y: current.y,
    width: expand ? Math.max(0.1, current.width) : current.width,
    height: expand ? Math.max(0.1, current.height) : current.height,
    align: current.align,
    vertical: current.vertical,
  };
}

export function XlsxShapeFrame({
  shape,
  sheet,
  state,
  controller,
  editor,
  disabled,
}: {
  shape: XlsxShape;
  sheet: string;
  state: UiSnapshot;
  controller: EditorController;
  editor: SpreadsheetEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  return (
    <>
      {shape.locks?.move && <p>{t.xlsxDrawingPositionLocked}</p>}
      {shape.locks?.resize && <p>{t.xlsxDrawingSizeLocked}</p>}
      {(
        [
          ["x", t.objectX],
          ["y", t.objectY],
          ["width", t.objectWidth],
          ["height", t.objectHeight],
        ] as const
      ).map(([key, label]) => {
        const size = key === "width" || key === "height";
        return (
          <label
            key={JSON.stringify([
              state.document?.documentId,
              sheet,
              shape.id,
              key,
            ])}
          >
            {label}
            <CommitNumberInput
              value={shape[key]}
              min={size && shape.kind !== "line" ? 0.1 : 0}
              max={size ? 14400 : 1e9}
              disabled={
                !!shape.locks?.select ||
                (size
                  ? !!shape.locks?.resize ||
                    (!!shape.locks?.aspect && shape[key] === 0)
                  : !!shape.locks?.move)
              }
              readOnly={disabled}
              preserveFocusedDraft
              pendingCommands={state.document?.busy}
              step="any"
              accept={(value) =>
                value === shape[key] || frameEdit(shape, key, value) !== shape
              }
              apply={(value) => {
                if (editor.currentState.sheet !== sheet) return;
                const write = editor.objects.setShape(shape.id, (current) =>
                  frameEdit(current, key, value),
                );
                controller.run(() => write);
                return write;
              }}
            />
          </label>
        );
      })}
    </>
  );
}
