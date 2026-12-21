import { shapeProperties, XlsxShapeFrame } from "./xlsx-shape-frame.js";
import { useXlsxDrawingCatalog } from "./xlsx-drawing-catalog.js";
import { xlsxMessage } from "./xlsx-message.js";
import { editorFontProfile } from "@wasmoffice/ui/types";
import { useState } from "react";
import type { SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import {
  xlsxShapeKinds,
  checkXlsxShapeSettings,
  type XlsxShapeKind,
} from "@wasmoffice/xlsx/web";
import {
  preserveGridDraft,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import {
  xlsxDrawingDescriptionUnits,
  xlsxDrawingNameUnits,
  xlsxShapeTextUnits,
} from "@wasmoffice/wasm/engine-source";
import { Icon } from "@wasmoffice/ui/icons";

export function XlsxShapes({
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
  const [kind, setKind] = useState<XlsxShapeKind>("rect");
  const [size, setSize] = useState({ width: 120, height: 80 });
  const [text, setText] = useState("");
  const { catalog, draft, setDraft, stale, load } = useXlsxDrawingCatalog(
    controller,
    state,
    editor,
    "shapes",
    editor.objects.shapes,
    targetId,
    onTargetChange,
  );
  const names = {
    rect: t.rectangle,
    ellipse: t.ellipse,
    line: t.lineShape,
    textBox: t.textBox,
  };
  const shape = catalog?.items.find((item) => item.id === draft?.id);
  const locks = shape?.locks;
  let valid = !!draft && !!shape;
  if (draft && shape) {
    try {
      checkXlsxShapeSettings(shapeProperties(shape, draft));
    } catch {
      valid = false;
    }
  }
  const families = new Set(
    Object.keys(editorFontProfile(controller)).filter(
      (key) => !key.includes("|"),
    ),
  );
  if (draft) families.add(draft.font);
  return (
    <section
      aria-label={t.xlsxShapes}
      onMouseDown={targetId ? preserveGridDraft : undefined}
    >
      {!targetId && (
        <>
          <h3>
            <Icon name="shapes" />
            {t.xlsxShapes}
          </h3>
          <p>{t.xlsxShapeHint}</p>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(async () => {
                await editor.objects.insertShape(
                  kind,
                  size.width,
                  size.height,
                  kind === "line" ? "" : text,
                );
                await load(true);
              });
            }}
          >
            <fieldset disabled={disabled}>
              <legend>
                <Icon name="shapes" />
                {t.xlsxShapeInsert}
              </legend>
              <label>
                {t.objectKind}
                <select
                  aria-label={t.objectKind}
                  value={kind}
                  onChange={(event) => {
                    const next = xlsxShapeKinds.find(
                      (kind) => kind === event.currentTarget.value,
                    );
                    if (next) setKind(next);
                  }}
                >
                  {xlsxShapeKinds.map((kind) => (
                    <option key={kind} value={kind}>
                      {names[kind]}
                    </option>
                  ))}
                </select>
              </label>
              {(
                [
                  ["width", t.objectWidth],
                  ["height", t.objectHeight],
                ] as const
              ).map(([key, label]) => (
                <label key={key}>
                  {label}
                  <input
                    type="number"
                    min={kind === "line" ? 0 : 0.1}
                    max={14400}
                    step="any"
                    required
                    value={Number.isFinite(size[key]) ? size[key] : ""}
                    onChange={(event) => {
                      const value = event.currentTarget.valueAsNumber;
                      setSize((current) => ({ ...current, [key]: value }));
                    }}
                  />
                </label>
              ))}
              <label>
                {t.objectText}
                <textarea
                  value={text}
                  disabled={kind === "line"}
                  maxLength={xlsxShapeTextUnits}
                  onChange={(event) => setText(event.currentTarget.value)}
                />
              </label>
              <button
                type="submit"
                disabled={
                  kind === "line" && size.width === 0 && size.height === 0
                }
              >
                <Icon name="plus" />
                {t.xlsxShapeInsert}
              </button>
            </fieldset>
          </form>
          <button
            type="button"
            disabled={disabled}
            onClick={() => controller.run(() => load())}
          >
            <Icon name="refresh" />
            {t.xlsxShapeLoad}
          </button>
        </>
      )}
      {targetId && catalog && !stale && !draft && !catalog.reason && (
        <p>{t.worksheetShapeMissing}</p>
      )}
      {catalog?.reason && <p>{xlsxMessage(state.locale, catalog.reason)}</p>}
      {!targetId && !!catalog?.items.length && (
        <label>
          {t.xlsxShapeChoose}
          <select
            aria-label={t.xlsxShapeChoose}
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
      {locks?.text && <p>{t.xlsxShapeTextLocked}</p>}
      {draft && (
        <fieldset
          disabled={
            disabled || !!catalog?.reason || locks?.text || locks?.select
          }
        >
          <legend>{t.xlsxShapeTextAlignment}</legend>
          <label>
            {t.xlsxTextAlignment}
            <select
              aria-label={t.xlsxTextAlignment}
              value={draft.align}
              onChange={(event) => {
                const align = event.currentTarget.value;
                if (
                  align === "left" ||
                  align === "center" ||
                  align === "right" ||
                  align === "justify"
                )
                  controller.run(() =>
                    editor.objects.setShapeAlignment(draft.id, { align }),
                  );
              }}
            >
              <option value="left">{t.alignLeft}</option>
              <option value="center">{t.alignCenter}</option>
              <option value="right">{t.alignRight}</option>
              <option value="justify">{t.alignJustify}</option>
            </select>
          </label>
          <label>
            {t.textAnchor}
            <select
              aria-label={t.textAnchor}
              value={draft.vertical}
              onChange={(event) => {
                const vertical = event.currentTarget.value;
                if (
                  vertical === "top" ||
                  vertical === "center" ||
                  vertical === "bottom"
                )
                  controller.run(() =>
                    editor.objects.setShapeAlignment(draft.id, { vertical }),
                  );
              }}
            >
              <option value="top">{t.alignTop}</option>
              <option value="center">{t.alignMiddle}</option>
              <option value="bottom">{t.alignBottom}</option>
            </select>
          </label>
        </fieldset>
      )}
      {shape && catalog && (
        <XlsxShapeFrame
          shape={shape}
          sheet={catalog.sheet}
          state={state}
          controller={controller}
          editor={editor}
          disabled={disabled || !!catalog.reason}
        />
      )}
      {draft && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(async () => {
              await editor.objects.setShape(draft.id, (current) =>
                shapeProperties(current, draft),
              );
              await load();
            });
          }}
        >
          <fieldset
            disabled={
              disabled ||
              !!state.document?.blocking ||
              !!catalog?.reason ||
              locks?.select
            }
          >
            <legend>
              <Icon name="shapes" />
              {t.xlsxShapeApply}
            </legend>
            <label>
              {t.xlsxShapeName}
              <input
                value={draft.name}
                maxLength={xlsxDrawingNameUnits}
                required
                onChange={(event) =>
                  setDraft({ ...draft, name: event.currentTarget.value })
                }
              />
            </label>
            <label>
              {t.xlsxPictureAlt}
              <input
                value={draft.description}
                maxLength={xlsxDrawingDescriptionUnits}
                onChange={(event) =>
                  setDraft({ ...draft, description: event.currentTarget.value })
                }
              />
            </label>
            <label>
              {t.objectKind}
              <select
                aria-label={t.objectKind}
                disabled={locks?.preset}
                value={draft.kind}
                onChange={(event) => {
                  const kind = xlsxShapeKinds.find(
                    (kind) => kind === event.currentTarget.value,
                  );
                  if (kind)
                    setDraft({
                      ...draft,
                      kind,
                      text: kind === "line" ? "" : draft.text,
                    });
                }}
              >
                {xlsxShapeKinds.map((kind) => (
                  <option
                    key={kind}
                    value={kind}
                    disabled={
                      (kind === "line" && locks?.text && !!shape?.text) ||
                      (kind !== "line" &&
                        shape?.kind === "line" &&
                        (locks?.resize || locks?.aspect) &&
                        (shape.width < 0.1 || shape.height < 0.1))
                    }
                  >
                    {names[kind]}
                  </option>
                ))}
              </select>
            </label>
            <label>
              {t.xlsxShapeAnchor}
              <select
                aria-label={t.xlsxShapeAnchor}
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
            {(
              [
                ["lineWidth", t.shapeLineWidth],
                ["size", t.fontSize],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                {label}
                <input
                  type="number"
                  required
                  disabled={key === "size" && locks?.text}
                  min={key === "size" ? 1 : 0}
                  max={key === "size" ? 400 : 1000}
                  step="any"
                  value={Number.isFinite(draft[key]) ? draft[key] : ""}
                  onChange={(event) =>
                    setDraft({
                      ...draft,
                      [key]: event.currentTarget.valueAsNumber,
                    })
                  }
                />
              </label>
            ))}
            {(
              [
                ["fill", t.shapeFill, t.noShapeFill],
                ["stroke", t.shapeStroke, t.noShapeStroke],
              ] as const
            ).map(([key, label, none]) => (
              <div key={key}>
                <label>
                  {label}
                  <input
                    type="color"
                    value={`#${draft[key] ?? "000000"}`}
                    disabled={draft[key] === null}
                    onChange={(event) =>
                      setDraft({
                        ...draft,
                        [key]: event.currentTarget.value.slice(1),
                      })
                    }
                  />
                </label>
                <label>
                  <input
                    type="checkbox"
                    checked={draft[key] === null}
                    onChange={(event) =>
                      setDraft({
                        ...draft,
                        [key]: event.currentTarget.checked ? null : "000000",
                      })
                    }
                  />
                  {none}
                </label>
              </div>
            ))}
            <label>
              {t.objectText}
              <textarea
                value={draft.text}
                maxLength={xlsxShapeTextUnits}
                disabled={draft.kind === "line" || locks?.text}
                onChange={(event) =>
                  setDraft({ ...draft, text: event.currentTarget.value })
                }
              />
            </label>
            <label>
              {t.fontFamily}
              <select
                aria-label={t.fontFamily}
                disabled={locks?.text}
                value={draft.font}
                onChange={(event) =>
                  setDraft({ ...draft, font: event.currentTarget.value })
                }
              >
                {[...families].map((font) => (
                  <option key={font} value={font}>
                    {font}
                  </option>
                ))}
              </select>
            </label>
            <label>
              {t.textColor}
              <input
                type="color"
                disabled={locks?.text}
                value={`#${draft.color}`}
                onChange={(event) =>
                  setDraft({
                    ...draft,
                    color: event.currentTarget.value.slice(1),
                  })
                }
              />
            </label>
            {(
              [
                ["bold", t.bold],
                ["italic", t.italic],
                ["wrap", t.wrapFrameText],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                <input
                  type="checkbox"
                  disabled={locks?.text}
                  checked={draft[key]}
                  onChange={(event) =>
                    setDraft({ ...draft, [key]: event.currentTarget.checked })
                  }
                />
                {label}
              </label>
            ))}
            {(
              [
                ["left", t.textInsetLeft],
                ["top", t.textInsetTop],
                ["right", t.textInsetRight],
                ["bottom", t.textInsetBottom],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                {label}
                <input
                  type="number"
                  required
                  disabled={locks?.text}
                  min={0}
                  max={14400}
                  step="any"
                  value={
                    Number.isFinite(draft.insets[key]) ? draft.insets[key] : ""
                  }
                  onChange={(event) =>
                    setDraft({
                      ...draft,
                      insets: {
                        ...draft.insets,
                        [key]: event.currentTarget.valueAsNumber,
                      },
                    })
                  }
                />
              </label>
            ))}
            <button type="submit" disabled={!valid}>
              <Icon name="check" />
              {t.xlsxShapeApply}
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
                  await editor.objects.deleteShape(draft.id);
                  await load();
                })
              }
            >
              <Icon name="trash" />
              {t.deleteObject}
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
