import { useId } from "react";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { messages } from "@open-document/ui/messages";
import {
  isTileAlignment,
  tileAlignments,
  tileNumberBounds,
  type PptxImageTile,
  type PptxImageTileEdit,
} from "../core/pptx-image-tile.js";
import type { PptxObject } from "../core/pptx-query.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import { PresentationInputError } from "../web/presentation-input-error.js";
import { pptxReason } from "../web/presentation-messages.js";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";

function modeReason(object: PptxObject): string {
  return object.kind === "image"
    ? object.picture.modeReason
    : object.appearance.imageFillReason ||
        object.appearance.imageFillModeReason;
}

export function PptxTileSettings({
  controller,
  state,
  editor,
  placement,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  placement: "picture" | "shape";
}) {
  const description = useId();
  const t = messages(state.locale);
  const { data, revision } = editor.getSnapshot();
  const { selection } = data;
  const objects = data.objects.filter((object) =>
    selection.objects.includes(object.id),
  );
  const tiles = objects.flatMap(({ imageTile }) =>
    imageTile ? [imageTile] : [],
  );
  const first = tiles[0];
  const allTiled = !!first && tiles.length === objects.length;
  const canRotate = objects.every(
    (object) => object.imageRotatesWithShape != null,
  );
  const inPicture = objects.some((object) => object.kind === "image");
  if (
    selection.mode !== "object" ||
    objects.length === 0 ||
    objects.length !== selection.objects.length ||
    objects.some(({ kind }) => kind !== "image" && kind !== "shape") ||
    (!allTiled && !canRotate) ||
    inPicture !== (placement === "picture")
  )
    return null;

  const reason = objects.map(modeReason).find(Boolean);
  const unavailable =
    panelEditingUnavailable(state, { keepFocusDuringSave: true }) ||
    !!data.readOnlyReason ||
    !!reason;
  const pending = editor.pendingDocumentCommands;
  const readOnly = state.saving;
  const common = <K extends keyof PptxImageTile>(field: K) =>
    first && tiles.every((tile) => tile[field] === first[field])
      ? first[field]
      : null;
  const alignment = common("alignment");
  const alignmentLabel = {
    tl: t.tileAlignTl,
    t: t.tileAlignT,
    tr: t.tileAlignTr,
    l: t.tileAlignL,
    ctr: t.tileAlignCtr,
    r: t.tileAlignR,
    bl: t.tileAlignBl,
    b: t.tileAlignB,
    br: t.tileAlignBr,
  };
  const rotates = objects.every(
    (object) => object.imageRotatesWithShape === true,
  );
  const mixedRotation =
    canRotate &&
    !rotates &&
    objects.some((object) => object.imageRotatesWithShape === true);
  const choiceBusy = readOnly || pending > 0;
  const canChoose = () =>
    !unavailable && !readOnly && editor.pendingDocumentCommands === 0;
  const apply = (
    change:
      PptxImageTileEdit | { action: "imageRotateWithShape"; value: boolean },
  ) => {
    const write = editor.editObjects(change, () => {
      const current = editor.getSnapshot().data;
      assertPresentationSelection(selection, current.selection);
      for (const id of selection.objects) {
        const target = current.objects.find((object) => object.id === id);
        const reason = target && modeReason(target);
        const available =
          change.action === "imageTile"
            ? !!target?.imageTile
            : target?.imageRotatesWithShape != null;
        if (!available || reason || current.readOnlyReason)
          throw new PresentationInputError(
            reason || current.readOnlyReason || t.commandUnavailable,
          );
      }
    });
    controller.run(() => write);
    return write;
  };

  return (
    <fieldset
      disabled={unavailable}
      aria-describedby={reason ? description : undefined}
    >
      {allTiled && <legend>{t.tileSettings}</legend>}
      {canRotate && (
        <label>
          <input
            type="checkbox"
            checked={rotates}
            ref={(input) => {
              if (input) input.indeterminate = mixedRotation;
            }}
            aria-disabled={choiceBusy || undefined}
            onChange={(event) => {
              const input = event.currentTarget;
              const value = input.checked;
              input.indeterminate = mixedRotation;
              if (canChoose())
                void apply({ action: "imageRotateWithShape", value });
            }}
          />
          {t.imageRotateWithShape}
        </label>
      )}
      {allTiled &&
        (
          [
            ["offsetX", t.tileOffsetX],
            ["offsetY", t.tileOffsetY],
            ["scaleX", t.tileScaleX],
            ["scaleY", t.tileScaleY],
          ] as const
        ).map(([field, label]) => (
          <label key={field}>
            {label}
            <CommitNumberInput
              label={label}
              value={common(field)}
              {...tileNumberBounds[field]}
              step="any"
              placeholder={t.mixed}
              readOnly={readOnly || pending > 0}
              pendingCommands={readOnly ? undefined : pending}
              revision={revision}
              apply={(value) => apply({ action: "imageTile", field, value })}
            />
          </label>
        ))}
      {allTiled && (
        <label>
          {t.tileAlignment}
          <select
            value={alignment ?? ""}
            aria-disabled={choiceBusy || undefined}
            onChange={(event) => {
              const value = event.currentTarget.value;
              if (!canChoose() || !isTileAlignment(value)) return;
              void apply({ action: "imageTile", field: "alignment", value });
            }}
          >
            {alignment === null && (
              <option value="" disabled>
                {t.mixed}
              </option>
            )}
            {tileAlignments.map((code) => (
              <option key={code} value={code}>
                {alignmentLabel[code]}
              </option>
            ))}
          </select>
        </label>
      )}
      {reason && <p id={description}>{pptxReason(state.locale, reason)}</p>}
    </fieldset>
  );
}
