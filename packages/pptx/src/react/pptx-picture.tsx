import { PptxCanvasCrop } from "./pptx-canvas-crop.js";
import { PptxPictureAppearance } from "./pptx-picture-appearance.js";
import { PptxTileSettings } from "./pptx-tile-settings.js";
import { imageRectangleReason } from "../core/pptx-image-rectangle.js";
import { pptxReason } from "../web/presentation-messages.js";
import { PresentationInputError } from "../web/presentation-input-error.js";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import {
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
} from "react";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxObject } from "../core/pptx-query.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { PptxOpacityInput } from "./pptx-opacity-input.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";

export function ImageInsetsForm({
  controller,
  state,
  values,
  reason,
  disabled,
  onApply,
  label,
}: {
  controller: EditorController;
  state: UiSnapshot;
  values: readonly number[];
  reason: string;
  disabled: boolean;
  onApply: (insets: [number, number, number, number]) => Promise<void>;
  label?: string;
}) {
  const t = messages(state.locale);
  const [left, top, right, bottom] = values;
  const errorId = useId();
  const [draft, setDraft] = useState(
    values.map((value) => Math.round(value * 100000) / 1000),
  );
  useEffect(
    () =>
      setDraft(
        [left ?? 0, top ?? 0, right ?? 0, bottom ?? 0].map(
          (value) => Math.round(value * 100000) / 1000,
        ),
      ),
    [left, top, right, bottom],
  );
  const insets: [number, number, number, number] = [
    draft[0]! / 100,
    draft[1]! / 100,
    draft[2]! / 100,
    draft[3]! / 100,
  ];
  const error = imageRectangleReason("insets", insets);
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        if (!disabled && !reason && !error)
          controller.run(() => onApply(insets));
      }}
    >
      <fieldset
        disabled={disabled || !!reason}
        title={pptxReason(state.locale, reason)}
      >
        <legend>
          <Icon name="crop" />
          {label ?? t.imageInsets}
        </legend>
        {[
          t.imageInsetLeft,
          t.imageInsetTop,
          t.imageInsetRight,
          t.imageInsetBottom,
        ].map((label, index) => (
          <label key={label}>
            {label}
            <input
              type="number"
              min={-2147483.648}
              max={2147483.647}
              step={0.001}
              required
              aria-describedby={error ? errorId : undefined}
              value={Number.isFinite(draft[index]) ? draft[index] : ""}
              onChange={(event) => {
                const next = event.currentTarget.valueAsNumber;
                setDraft((values) =>
                  values.map((value, i) => (i === index ? next : value)),
                );
              }}
            />
          </label>
        ))}
        <button type="button" onClick={() => setDraft([0, 0, 0, 0])}>
          <Icon name="undo" />
          {t.resetImageInsets}
        </button>
        {error && <p id={errorId}>{pptxReason(state.locale, error)}</p>}
        <button type="submit" disabled={!!error}>
          {t.apply} {label ?? t.imageInsets}
        </button>
      </fieldset>
    </form>
  );
}

type PictureProps = {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
};

export function PptxPicture({
  controller,
  state,
  editor,
  disabled,
}: PictureProps) {
  const t = messages(state.locale),
    query = editor.getSnapshot().data;
  const { selection } = query;
  const tileSettings = (
    <PptxTileSettings
      controller={controller}
      state={state}
      editor={editor}
      placement="picture"
    />
  );
  if (selection.objects.length > 1) return tileSettings;
  const object = query.objects.find((o) => o.id === selection.object);
  const picture = object?.picture;
  const singleObject =
    selection.mode === "object" && selection.objects.length === 1;
  const modeUnavailable =
    panelEditingUnavailable(state, { keepFocusDuringSave: true }) ||
    !!query.readOnlyReason ||
    !singleObject ||
    !picture ||
    !!picture.modeReason;
  const modeBusy =
    disabled || state.saving || editor.pendingDocumentCommands > 0;
  return (
    <section aria-label={t.pictureProperties}>
      <fieldset
        disabled={modeUnavailable}
        title={pptxReason(state.locale, picture?.modeReason)}
      >
        <legend>
          <Icon name="image" />
          {t.pictureMode}
        </legend>
        <label>
          {t.imageFillMode}
          <select
            value={picture?.mode ?? "stretch"}
            aria-disabled={modeBusy || undefined}
            onChange={(event) => {
              const mode = event.currentTarget.value;
              if (
                modeUnavailable ||
                modeBusy ||
                editor.pendingDocumentCommands > 0 ||
                (mode !== "stretch" && mode !== "tile") ||
                mode === picture?.mode
              )
                return;
              controller.run(() =>
                editor.editObjects({ action: "imageMode", mode }, () => {
                  const current = editor.getSnapshot().data;
                  assertPresentationSelection(selection, current.selection);
                  const target = current.objects.find(
                    (item) => item.id === selection.object,
                  );
                  if (!target || target.picture.modeReason)
                    throw new PresentationInputError(
                      target?.picture.modeReason || t.commandUnavailable,
                    );
                }),
              );
            }}
          >
            <option value="stretch">{t.imageStretch}</option>
            <option value="tile">{t.imageTile}</option>
          </select>
        </label>
        {picture?.mode === "tile" && <p>{t.tileCropHint}</p>}
      </fieldset>
      {tileSettings}
      {singleObject && object?.kind === "image" && (
        <PptxPictureAppearance
          key={JSON.stringify([object.id, picture?.recolor])}
          controller={controller}
          state={state}
          editor={editor}
          object={object}
          disabled={modeBusy || !!query.readOnlyReason}
        />
      )}
      <PictureForms
        key={object?.id}
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
        object={object}
        singleObject={singleObject}
      />
    </section>
  );
}

function PictureForms({
  controller,
  state,
  editor,
  disabled,
  object,
  singleObject,
}: PictureProps & { object: PptxObject | undefined; singleObject: boolean }) {
  const t = messages(state.locale);
  const picture = object?.picture;
  const errorId = useId();
  const committed = useMemo(
    () => ({
      left: Math.round((picture?.left ?? 0) * 100000) / 1000,
      top: Math.round((picture?.top ?? 0) * 100000) / 1000,
      right: Math.round((picture?.right ?? 0) * 100000) / 1000,
      bottom: Math.round((picture?.bottom ?? 0) * 100000) / 1000,
    }),
    [picture?.left, picture?.top, picture?.right, picture?.bottom],
  );
  const [crop, setCrop] = useState(committed);
  const owner = useRef(Symbol()).current;
  useLayoutEffect(() => {
    setCrop(committed);
    return () => editor.appearancePreview.finish(owner);
  }, [committed, editor, owner]);
  const changed = (value: typeof crop) =>
    value.left !== committed.left ||
    value.top !== committed.top ||
    value.right !== committed.right ||
    value.bottom !== committed.bottom;
  const { selection } = editor.getSnapshot().data;
  const edges = (value: typeof crop): [number, number, number, number] => [
    value.left / 100,
    value.top / 100,
    value.right / 100,
    value.bottom / 100,
  ];
  const error = imageRectangleReason("crop", edges(crop));
  function updateCrop(next: typeof crop) {
    setCrop(next);
    const values = edges(next);
    if (!changed(next) || imageRectangleReason("crop", values))
      editor.appearancePreview.finish(owner);
    else
      editor.appearancePreview.update(
        owner,
        selection,
        { operation: "previewCropPptx", crop: values },
        (reason) => controller.report(reason),
      );
  }
  function applyCrop(next: typeof crop) {
    if (!changed(next)) {
      editor.appearancePreview.finish(owner);
      return;
    }
    const [left, top, right, bottom] = edges(next);
    const write = editor.editObjects(
      { action: "imageCrop", left, top, right, bottom },
      () =>
        assertPresentationSelection(
          selection,
          editor.getSnapshot().data.selection,
        ),
    );
    editor.appearancePreview.finish(owner, write);
    controller.run(() => write);
  }
  const blocked = disabled || !singleObject;
  const [cropRevision, setCropRevision] = useState<number | null>(null);
  const cropButton = useRef<HTMLButtonElement>(null);
  const revision = editor.getSnapshot().data.revision;
  const closeCanvasCrop = () => {
    setCropRevision(null);
    requestAnimationFrame(() =>
      cropButton.current?.focus({ preventScroll: true }),
    );
  };
  const cropBusy =
    disabled || state.saving || editor.pendingDocumentCommands > 0;
  const cropUnavailable =
    panelEditingUnavailable(state, { keepFocusDuringSave: true }) ||
    !singleObject ||
    !object ||
    !!picture?.cropReason;
  return (
    <>
      <fieldset disabled={blocked || !object || !!picture?.replaceReason}>
        <legend>
          <Icon name="image" />
          {object?.kind === "shape" && !picture?.replaceReason
            ? t.fillPicturePlaceholder
            : t.replaceImage}
        </legend>
        <label>
          <Icon name="upload" />
          {t.replacementFile}
          <input
            type="file"
            accept=".png,.jpg,.jpeg,image/png,image/jpeg"
            title={pptxReason(state.locale, picture?.replaceReason)}
            onChange={(event) => {
              const file = event.currentTarget.files?.[0];
              event.currentTarget.value = "";
              if (!file || !object) return;
              controller.run(async () => {
                if (!file.size || file.size > editor.inputLimits.imageBytes)
                  throw new Error(t.imageInputLimit);
                await editor.editObjects({
                  action: "replaceImage",
                  object: object.id,
                  bytes: new Uint8Array(await file.arrayBuffer()),
                });
              });
            }}
          />
        </label>
      </fieldset>
      {cropRevision === revision && !cropUnavailable && object?.geometry ? (
        <fieldset
          onKeyDown={(event) => {
            if (event.key === "Escape" && !event.nativeEvent.isComposing) {
              event.preventDefault();
              event.stopPropagation();
              closeCanvasCrop();
            }
          }}
        >
          <legend>{t.canvasCrop}</legend>
          <PptxCanvasCrop
            editor={editor}
            controller={controller}
            state={state}
            object={object}
            geometry={object.geometry}
            close={closeCanvasCrop}
          />
        </fieldset>
      ) : (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            if (!cropBusy && !cropUnavailable && !error) applyCrop(crop);
          }}
          onBlur={(event) => {
            const next = event.relatedTarget;
            const form = event.currentTarget;
            if (
              next instanceof HTMLElement &&
              !form.contains(next) &&
              form.closest("section")?.contains(next) &&
              !cropBusy &&
              !cropUnavailable &&
              !error &&
              changed(crop)
            )
              applyCrop(crop);
          }}
          onKeyDown={(event) => {
            if (
              event.key !== "Escape" ||
              event.nativeEvent.isComposing ||
              event.nativeEvent.keyCode === 229 ||
              !changed(crop)
            )
              return;
            event.preventDefault();
            setCrop(committed);
            editor.appearancePreview.finish(owner);
          }}
        >
          <fieldset
            disabled={cropUnavailable}
            title={pptxReason(state.locale, picture?.cropReason)}
          >
            <legend>
              <Icon name="crop" />
              {t.pictureCrop}
            </legend>
            <button
              type="button"
              ref={cropButton}
              title={
                picture &&
                (picture.mode !== "stretch" ||
                  object?.imageRotatesWithShape === false ||
                  object?.imageInsets.some((v) => v !== 0))
                  ? pptxReason(
                      state.locale,
                      "Canvas crop requires a stretched picture that rotates with its frame and has no destination insets",
                    )
                  : undefined
              }
              disabled={
                cropBusy ||
                changed(crop) ||
                !object?.geometry ||
                !!object.transformReason ||
                picture?.mode !== "stretch" ||
                object.imageRotatesWithShape === false ||
                object.imageInsets.some((v) => v !== 0) ||
                [picture.left, picture.top, picture.right, picture.bottom].some(
                  (v) => v < 0,
                )
              }
              onClick={() => setCropRevision(revision)}
            >
              <Icon name="crop" />
              {t.canvasCrop}
            </button>
            {(
              [
                ["left", t.cropLeft],
                ["top", t.cropTop],
                ["right", t.cropRight],
                ["bottom", t.cropBottom],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                {label}
                <input
                  type="number"
                  required
                  min={0}
                  max={99.999}
                  step={0.001}
                  aria-describedby={error ? errorId : undefined}
                  readOnly={cropBusy}
                  value={Number.isFinite(crop[key]) ? crop[key] : ""}
                  onChange={(event) =>
                    updateCrop({
                      ...crop,
                      [key]: event.currentTarget.valueAsNumber,
                    })
                  }
                />
              </label>
            ))}
            {error && <p id={errorId}>{pptxReason(state.locale, error)}</p>}
            <button
              type="submit"
              disabled={!!error}
              aria-disabled={cropBusy || !!error || undefined}
            >
              <Icon name="check" />
              {t.applyCrop}
            </button>
            <button
              type="button"
              aria-disabled={cropBusy || undefined}
              onClick={() => {
                if (cropBusy) return;
                const clear = { left: 0, top: 0, right: 0, bottom: 0 };
                setCrop(clear);
                applyCrop(clear);
              }}
            >
              <Icon name="undo" />
              {t.resetCrop}
            </button>
          </fieldset>
        </form>
      )}
      <fieldset
        disabled={
          panelEditingUnavailable(state, { keepFocusDuringSave: true }) ||
          !picture ||
          !singleObject
        }
      >
        <legend>
          <Icon name="eye" />
          {t.pictureOpacity}
        </legend>
        <PptxOpacityInput
          action="imageOpacity"
          value={picture?.opacity ?? null}
          reason={picture?.opacityReason}
          editor={editor}
          controller={controller}
          state={state}
        />
      </fieldset>
    </>
  );
}

export function InsertPicture({
  controller,
  state,
  editor,
  disabled,
  box,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
  box: { x: number; y: number; width: number; height: number };
}) {
  const t = messages(state.locale);
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="image" />
        {t.insertImage}
      </legend>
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
            const slide = editor.getSnapshot().data.slide;
            controller.run(async () => {
              if (!file.size || file.size > editor.inputLimits.imageBytes)
                throw new Error(t.imageInputLimit);
              await editor.editObjects(
                {
                  action: "insertImage",
                  bytes: new Uint8Array(await file.arrayBuffer()),
                  x: box.x,
                  y: box.y,
                  width: box.width,
                  height: box.height,
                },
                () => {
                  if (editor.getSnapshot().data.slide !== slide)
                    throw new PresentationInputError(
                      t.backgroundImageTargetChanged,
                    );
                },
              );
            });
          }}
        />
      </label>
    </fieldset>
  );
}
