import { useXlsxDrawingCatalog } from "./xlsx-drawing-catalog.js";
import { xlsxMessage } from "./xlsx-message.js";
import { useState } from "react";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  preserveGridDraft,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@open-document/ui/messages";
import {
  xlsxDrawingDescriptionUnits,
  xlsxDrawingNameUnits,
} from "@open-document/wasm/engine-source";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { Icon } from "@open-document/ui/icons";

export function XlsxPictures({
  controller,
  state,
  editor,
  disabled,
  targetId,
  onTargetChange,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
  targetId?: string;
  onTargetChange?(id: string): void;
}) {
  const t = messages(state.locale);
  const [size, setSize] = useState({ width: 120, height: 80 });
  const { catalog, draft, setDraft, stale, load } = useXlsxDrawingCatalog(
    controller,
    state,
    editor,
    "pictures",
    editor.objects.pictures,
    targetId,
    onTargetChange,
  );
  return (
    <section
      aria-label={t.pictureProperties}
      onMouseDown={targetId ? preserveGridDraft : undefined}
    >
      {!targetId && (
        <>
          <h3>
            <Icon name="image" />
            {t.pictureProperties}
          </h3>
          <p>{t.xlsxPictureHint}</p>
          <fieldset disabled={disabled}>
            <legend>
              <Icon name="image" />
              {t.insertImage}
            </legend>
            {(
              [
                ["width", t.insertPictureWidth],
                ["height", t.insertPictureHeight],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                {label}
                <input
                  type="number"
                  min={0.1}
                  max={14400}
                  step="any"
                  value={Number.isFinite(size[key]) ? size[key] : ""}
                  onChange={(event) => {
                    const value = event.currentTarget.valueAsNumber;
                    setSize((current) => ({ ...current, [key]: value }));
                  }}
                />
              </label>
            ))}
            <label>
              <Icon name="upload" />
              {t.pictureFile}
              <input
                type="file"
                accept=".png,.jpg,.jpeg,image/png,image/jpeg"
                onChange={(event) => {
                  const file = event.currentTarget.files?.[0];
                  event.currentTarget.value = "";
                  if (!file) return;
                  controller.run(async () => {
                    if (!file.size || file.size > editor.inputLimits.imageBytes)
                      throw new Error(t.xlsxPictureLimit);
                    await editor.objects.insertPicture(
                      new Uint8Array(await file.arrayBuffer()),
                      size.width,
                      size.height,
                      file.name,
                    );
                    await load(true);
                  });
                }}
              />
            </label>
          </fieldset>
          <button
            type="button"
            disabled={disabled}
            onClick={() => controller.run(() => load())}
          >
            <Icon name="refresh" />
            {t.loadPictures}
          </button>
        </>
      )}
      {targetId && catalog && !stale && !draft && !catalog.reason && (
        <p>{t.worksheetPictureMissing}</p>
      )}
      {catalog?.reason && <p>{xlsxMessage(state.locale, catalog.reason)}</p>}
      {!targetId && catalog && catalog.items.length > 0 && (
        <label>
          {t.choosePicture}
          <select
            aria-label={t.choosePicture}
            value={draft?.id ?? ""}
            onChange={(event) =>
              setDraft(
                catalog.items.find(
                  (item) => item.id === event.currentTarget.value,
                ),
              )
            }
          >
            {catalog.items.map((item) => (
              <option key={item.id} value={item.id}>
                {item.name}
              </option>
            ))}
          </select>
        </label>
      )}
      {draft && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(async () => {
              await editor.objects.setPicture(draft.id, (picture) => ({
                ...picture,
                anchor: draft.anchor,
                name: draft.name,
                description: draft.description,
                crop: draft.crop,
              }));
              await load();
            });
          }}
        >
          <fieldset
            disabled={
              disabled || !!catalog?.reason || draft.selectable === false
            }
          >
            <label>
              <Icon name="upload" />
              {t.xlsxReplacePicture}
              <input
                type="file"
                aria-disabled={stale || undefined}
                onClick={(event) => {
                  if (stale) event.preventDefault();
                }}
                accept=".png,.jpg,.jpeg,image/png,image/jpeg"
                onChange={(event) => {
                  const file = event.currentTarget.files?.[0];
                  event.currentTarget.value = "";
                  if (!file || stale) return;
                  controller.run(async () => {
                    const source = editor.currentState;
                    if (!file.size || file.size > editor.inputLimits.imageBytes)
                      throw new Error(t.xlsxPictureLimit);
                    const bytes = new Uint8Array(await file.arrayBuffer());
                    if (
                      editor.currentState.revision !== source.revision ||
                      editor.currentState.sheet !== source.sheet
                    )
                      throw new Error(t.xlsxPictureReload);
                    await editor.objects.replacePicture(draft.id, bytes);
                    await load();
                  });
                }}
              />
            </label>
            <label>
              {t.xlsxPictureName}
              <input
                readOnly={stale}
                value={draft.name}
                maxLength={xlsxDrawingNameUnits}
                onChange={(event) =>
                  setDraft({ ...draft, name: event.currentTarget.value })
                }
              />
            </label>
            <label>
              {t.xlsxPictureAlt}
              <input
                readOnly={stale}
                value={draft.description}
                maxLength={xlsxDrawingDescriptionUnits}
                onChange={(event) =>
                  setDraft({ ...draft, description: event.currentTarget.value })
                }
              />
            </label>
            <label>
              {t.xlsxPictureAnchor}
              <select
                aria-label={t.xlsxPictureAnchor}
                disabled={stale}
                value={draft.anchor}
                onChange={(event) => {
                  const anchor = event.currentTarget.value;
                  if (
                    anchor === "fixed" ||
                    anchor === "move" ||
                    anchor === "size"
                  )
                    setDraft({ ...draft, anchor });
                }}
              >
                <option value="fixed">{t.xlsxPictureFixed}</option>
                <option value="move">{t.xlsxPictureMove}</option>
                <option value="size">{t.xlsxPictureSize}</option>
              </select>
            </label>
          </fieldset>
          <fieldset disabled={!!catalog?.reason || draft.selectable === false}>
            <legend>{t.xlsxPictureFrame}</legend>
            {draft.canMove === false && <p>{t.xlsxDrawingPositionLocked}</p>}
            {draft.canResize === false && <p>{t.xlsxDrawingSizeLocked}</p>}
            {(
              [
                ["x", t.objectX],
                ["y", t.objectY],
                ["width", t.objectWidth],
                ["height", t.objectHeight],
              ] as const
            ).map(([key, label]) => {
              const size = key === "width" || key === "height";
              const other = key === "width" ? "height" : "width";
              return (
                <label key={JSON.stringify([catalog?.sheet, draft.id, key])}>
                  {label}
                  <CommitNumberInput
                    value={draft[key]}
                    min={size ? 0.1 : 0}
                    max={size ? 14400 : 1e9}
                    disabled={
                      (size ? draft.canResize : draft.canMove) === false
                    }
                    readOnly={disabled}
                    preserveFocusedDraft
                    pendingCommands={state.document?.busy}
                    step="any"
                    accept={(next) => {
                      if (!size) return true;
                      const paired = (next * draft[other]) / draft[key];
                      return paired >= 0.1 && paired <= 14400;
                    }}
                    apply={(next) => {
                      const write = editor.objects.setPicture(
                        draft.id,
                        (picture) => ({
                          ...picture,
                          [key]: next,
                          ...(size
                            ? {
                                [other]: (next * picture[other]) / picture[key],
                              }
                            : {}),
                        }),
                      );
                      controller.run(() => write);
                      return write;
                    }}
                  />
                </label>
              );
            })}
          </fieldset>
          <fieldset
            disabled={
              disabled ||
              stale ||
              !!catalog?.reason ||
              draft.selectable === false
            }
          >
            {[t.cropLeft, t.cropTop, t.cropRight, t.cropBottom].map(
              (label, index) => (
                <label key={label}>
                  {label}
                  <input
                    type="number"
                    min={0}
                    max={99.999}
                    step={0.001}
                    required
                    value={
                      Number.isFinite(draft.crop[index])
                        ? draft.crop[index]! * 100
                        : ""
                    }
                    onChange={(event) => {
                      const crop = [...draft.crop];
                      crop[index] = event.currentTarget.valueAsNumber / 100;
                      setDraft({ ...draft, crop });
                    }}
                  />
                </label>
              ),
            )}
            <button
              type="submit"
              disabled={
                draft.crop[0]! + draft.crop[2]! >= 1 ||
                draft.crop[1]! + draft.crop[3]! >= 1
              }
            >
              <Icon name="check" />
              {t.xlsxPictureApply}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(async () => {
                  await editor.objects.setPicture(draft.id, (current) => ({
                    ...current,
                    crop: [0, 0, 0, 0],
                  }));
                  await load();
                })
              }
            >
              <Icon name="undo" />
              {t.resetCrop}
            </button>
            {(
              [
                ["front", t.bringFront],
                ["back", t.sendBack],
                ["forward", t.bringForward],
                ["backward", t.sendBackward],
              ] as const
            ).map(([direction, label]) => (
              <button
                key={direction}
                type="button"
                onClick={() =>
                  controller.run(async () => {
                    await editor.objects.editSheet({
                      action: "drawingOrder",
                      objectId: draft.id,
                      direction,
                    });
                    await load();
                  })
                }
              >
                {label}
              </button>
            ))}
            <button
              type="button"
              onClick={() =>
                controller.run(async () => {
                  await editor.objects.deletePicture(draft.id);
                  await load();
                })
              }
            >
              <Icon name="trash" />
              {t.deletePicture}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(async () => {
                  await editor.objects.editSheet({
                    action: "duplicateDrawing",
                    objectId: draft.id,
                  });
                  await load(true);
                })
              }
            >
              <Icon name="copy" />
              {t.duplicateObject}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(() => editor.clipboard.cutDrawing(draft.id))
              }
            >
              <Icon name="cut" />
              {t.cutDrawing}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(() => editor.clipboard.copyDrawing(draft.id))
              }
            >
              <Icon name="copy" />
              {t.copyDrawing}
            </button>
          </fieldset>
        </form>
      )}
    </section>
  );
}
