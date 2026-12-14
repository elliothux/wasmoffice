import { EditorPanelHeading } from "@wasmoffice/ui/panel-heading";
import { frameSizeBounds } from "../web/presentation-transform.js";
import { pptxReason } from "../web/presentation-messages.js";
import { CommitNumberInput } from "@wasmoffice/ui/commit-number-input";
import { useState } from "react";
import type { PresentationEditor } from "../web/presentation-editor.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";
import {
  canTransformSelection,
  assertPresentationSelection,
} from "../web/presentation-selection.js";

type Props = {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
};

export function PptxFrame({ controller, state, editor, disabled }: Props) {
  const [lockAspect, setLockAspect] = useState(false);
  const t = messages(state.locale);
  const {
    objects,
    selection,
    transformFrame: frame,
  } = editor.getSnapshot().data;
  if (!frame) return null;
  const selected = objects.filter((object) =>
    selection.objects.includes(object.id),
  );
  const multiple = selected.length > 1;
  const canLock =
    selected.length === 1 &&
    canTransformSelection(selected, "resize") &&
    !frame.line &&
    frame.width > 0 &&
    frame.height > 0;
  const locked = lockAspect && canLock;
  return (
    <fieldset
      disabled={
        panelEditingUnavailable(state) || !canTransformSelection(selected)
      }
    >
      <legend>
        <Icon name="ruler" />
        {t.pptxFrame}
      </legend>
      {(
        [
          ["x", t.objectX],
          ["y", t.objectY],
          ["width", t.objectWidth],
          ["height", t.objectHeight],
        ] as const
      ).map(([axis, label]) => {
        const size = axis === "width" || axis === "height";
        const bounds = size
          ? frameSizeBounds(frame, axis, multiple, locked)
          : { min: -14400, max: 14400 };
        const other = axis === "width" ? frame.height : frame.width;
        return (
          <label key={axis}>
            {label}
            <CommitNumberInput
              value={Number(frame[axis].toFixed(4))}
              {...bounds}
              step="any"
              disabled={
                !canTransformSelection(selected, size ? "resize" : "move") ||
                (size && multiple && frame[axis] === 0)
              }
              readOnly={disabled || editor.pendingDocumentCommands > 0}
              pendingCommands={editor.pendingDocumentCommands}
              accept={(next) =>
                !size || (frame.line ? next + other >= 0.1 : next > 0)
              }
              apply={(next) => {
                const write = editor.setFrameValue(axis, next, locked);
                controller.run(() => write);
                return write;
              }}
            />
          </label>
        );
      })}
      {canLock && (
        <label>
          <input
            type="checkbox"
            checked={lockAspect}
            onChange={(event) => setLockAspect(event.currentTarget.checked)}
          />
          {t.lockAspectRatio}
        </label>
      )}
    </fieldset>
  );
}

export function PptxTransform({ controller, state, editor, disabled }: Props) {
  const [dx, setDx] = useState("0"),
    [dy, setDy] = useState("0");
  const t = messages(state.locale),
    query = editor.getSnapshot().data;
  const horizontal = Number(dx);
  const vertical = Number(dy);
  const invalidDelta =
    dx.trim() === "" ||
    dy.trim() === "" ||
    !Number.isFinite(horizontal) ||
    !Number.isFinite(vertical) ||
    (horizontal === 0 && vertical === 0);
  const selected = query.objects.filter((object) =>
    query.selection.objects.includes(object.id),
  );
  const canMove = canTransformSelection(selected, "move");
  const canResize = canTransformSelection(selected, "resize");
  return (
    <fieldset
      disabled={
        disabled ||
        query.selection.mode !== "object" ||
        !canTransformSelection(selected)
      }
    >
      <legend>
        <Icon name="move" />
        {t.transform}
      </legend>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          if (canMove && !invalidDelta && !disabled)
            controller.run(() =>
              editor.transform(horizontal, vertical, 0, query.selection),
            );
        }}
      >
        <label>
          {t.deltaX}
          <input
            type="number"
            step="any"
            value={dx}
            onChange={(event) => setDx(event.currentTarget.value)}
          />
        </label>
        <label>
          {t.deltaY}
          <input
            type="number"
            step="any"
            value={dy}
            onChange={(event) => setDy(event.currentTarget.value)}
          />
        </label>
        <button type="submit" disabled={invalidDelta || !canMove}>
          <Icon name="move" />
          {t.move}
        </button>
        <button
          type="button"
          disabled={invalidDelta || !canResize}
          onClick={() =>
            controller.run(() =>
              editor.transform(horizontal, vertical, 3, query.selection),
            )
          }
        >
          <Icon name="ruler" />
          {t.resize}
        </button>
      </form>
    </fieldset>
  );
}

export function PptxArrange({ controller, state, editor, disabled }: Props) {
  const t = messages(state.locale),
    query = editor.getSnapshot().data;
  const object = query.objects.find(
    (object) => object.id === query.selection.object,
  );
  const objects = query.objects.filter((object) =>
    query.selection.objects.includes(object.id),
  );
  const rotation = object?.geometry?.rotation;
  const angle = objects.every((item) => item.geometry?.rotation === rotation)
    ? (rotation ?? 0)
    : null;
  const reason = objects.find((object) => object.arrangeReason)?.arrangeReason;
  const transformReason = objects.find(
    (object) => object.transformReason,
  )?.transformReason;
  const rotateReason = objects.find(
    (object) => object.rotateReason,
  )?.rotateReason;
  const table = objects.some((object) => object.kind === "table");
  const flipReason = table
    ? rotateReason
    : objects.find(
        (item) =>
          item.readOnlyReason === "Picture position is locked" ||
          item.readOnlyReason === "Picture size is locked",
      )?.readOnlyReason;
  const unavailable =
    panelEditingUnavailable(state) ||
    !object ||
    query.selection.mode !== "object" ||
    !!transformReason ||
    objects.some((item) => item.parent !== object.parent);
  const mergeActions =
    state.locale === "zh-CN"
      ? ([
          ["union", "联合"],
          ["combine", "组合"],
          ["fragment", "拆分"],
          ["intersect", "相交"],
          ["subtract", "剪除"],
        ] as const)
      : ([
          ["union", "Union"],
          ["combine", "Combine"],
          ["fragment", "Fragment"],
          ["intersect", "Intersect"],
          ["subtract", "Subtract"],
        ] as const);
  const canMerge =
    objects.length >= 2 &&
    objects.length <= 32 &&
    objects.every((item) => item.kind === "shape" && !item.readOnlyReason);
  return (
    <fieldset disabled={unavailable}>
      <EditorPanelHeading as="legend">
        <Icon name="layers" />
        {t.arrangeObjects}
      </EditorPanelHeading>
      <div className="wasmoffice-pptx-arrange-actions">
        {(
          [
            ["front", t.bringFront, "bring-to-front"],
            ["back", t.sendBack, "send-to-back"],
            ["forward", t.bringForward, "bring-forward"],
            ["backward", t.sendBackward, "send-backward"],
          ] as const
        ).map(([order, label, icon]) => (
          <button
            key={order}
            type="button"
            disabled={!!reason}
            aria-disabled={disabled || !!reason || undefined}
            title={pptxReason(state.locale, reason)}
            onClick={() => {
              if (!disabled)
                controller.run(() =>
                  editor.editObjects({ action: "layer", order }),
                );
            }}
          >
            <Icon name={icon} />
            <span>{label}</span>
          </button>
        ))}
      </div>
      {canMerge && (
        <fieldset disabled={disabled}>
          <legend>
            {state.locale === "zh-CN" ? "合并形状" : "Merge shapes"}
          </legend>
          <div className="wasmoffice-pptx-arrange-actions">
            {mergeActions.map(([operation, label]) => (
              <button
                key={operation}
                type="button"
                onClick={() =>
                  controller.run(() =>
                    editor.editObjects(
                      { action: "mergeShapes", operation },
                      () =>
                        assertPresentationSelection(
                          query.selection,
                          editor.getSnapshot().data.selection,
                        ),
                    ),
                  )
                }
              >
                {label}
              </button>
            ))}
          </div>
        </fieldset>
      )}
      {reason && <p>{pptxReason(state.locale, reason)}</p>}
      <label>
        {t.objectAngle}
        <CommitNumberInput
          value={angle}
          min={-360}
          max={360}
          step="any"
          disabled={!!rotateReason}
          readOnly={disabled || editor.pendingDocumentCommands > 0}
          pendingCommands={editor.pendingDocumentCommands}
          placeholder={t.mixed}
          apply={(angle) => {
            const write = editor.editObjects({ action: "rotate", angle }, () =>
              assertPresentationSelection(
                query.selection,
                editor.getSnapshot().data.selection,
              ),
            );
            controller.run(() => write);
            return write;
          }}
        />
      </label>
      {rotateReason && rotateReason !== reason && (
        <p>{pptxReason(state.locale, rotateReason)}</p>
      )}
      <button
        type="button"
        disabled={!!flipReason || table}
        aria-disabled={disabled || !!flipReason || table || undefined}
        title={pptxReason(state.locale, flipReason)}
        aria-pressed={
          objects.every(
            (item) => item.geometry?.flipX === object?.geometry?.flipX,
          )
            ? (object?.geometry?.flipX ?? false)
            : "mixed"
        }
        onClick={() => {
          if (!disabled)
            controller.run(() =>
              editor.editObjects({ action: "flip", axis: "horizontal" }),
            );
        }}
      >
        <Icon name="move" />
        {t.flipHorizontal}
      </button>
      <button
        type="button"
        disabled={!!flipReason || table}
        aria-disabled={disabled || !!flipReason || table || undefined}
        title={pptxReason(state.locale, flipReason)}
        aria-pressed={
          objects.every(
            (item) => item.geometry?.flipY === object?.geometry?.flipY,
          )
            ? (object?.geometry?.flipY ?? false)
            : "mixed"
        }
        onClick={() => {
          if (!disabled)
            controller.run(() =>
              editor.editObjects({ action: "flip", axis: "vertical" }),
            );
        }}
      >
        <Icon name="move" />
        {t.flipVertical}
      </button>
    </fieldset>
  );
}
