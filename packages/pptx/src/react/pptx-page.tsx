import { EditorPanelHeading } from "@wasmoffice/ui/panel-heading";
import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { preventImeLineBreak } from "@wasmoffice/web-core/text-input";
import { imageRectangleReason } from "../core/pptx-image-rectangle.js";
import { pptxReason } from "../web/presentation-messages.js";
import { useId, useLayoutEffect, useRef } from "react";
import { pptxNotesTextUnits } from "@wasmoffice/wasm/engine-source";
import type { PanelProps } from "./panels.js";
import { messages } from "@wasmoffice/ui/messages";
import { ImageInsetsForm } from "./pptx-picture.js";
import { GradientStops } from "./pptx-paint.js";
import type { PptxBackgroundFill } from "../web/pptx.js";
import { PptxPreview } from "./pptx-preview.js";
import { Icon } from "@wasmoffice/ui/icons";

export function PptxSlideLayout({
  controller,
  state,
  file,
  disabled,
}: PanelProps) {
  const group = useId();
  if (file.format !== "pptx") return null;
  const editor = file.editor;
  const {
    slide,
    slideLayout: layout,
    revision,
    width,
    height,
  } = editor.getSnapshot().data;
  const t = messages(state.locale);
  const masters = [...new Set(layout.choices.map((choice) => choice.master))];
  const choose = (id: string) => {
    const { data, blocking } = editor.getSnapshot();
    if (
      disabled ||
      blocking ||
      data.slide !== slide ||
      data.editView.kind !== "slide" ||
      data.slideLayout.reason ||
      id === data.slideLayout.current
    )
      return;
    controller.run(() => editor.editSlides({ action: "layout", id }, slide));
  };
  return (
    <>
      <fieldset disabled={disabled || !!layout.reason}>
        <EditorPanelHeading as="legend">
          <Icon name="presentation" />
          {t.slideLayout}
        </EditorPanelHeading>
        <div
          className="wasmoffice-slide-gallery"
          role="radiogroup"
          aria-label={t.chooseSlideLayout}
        >
          {layout.choices.map((choice, index) => (
            <label key={choice.id}>
              <input
                type="radio"
                name={group}
                value={choice.id}
                checked={layout.current === choice.id}
                onChange={() => choose(choice.id)}
              />
              <PptxPreview
                editor={editor}
                slide={choice.id}
                revision={revision}
                width={width}
                height={height}
              />
              <span>
                {choice.name || `${t.slideLayout} ${index + 1}`} /{" "}
                {choice.masterName ||
                  `${t.slideMaster} ${masters.indexOf(choice.master) + 1}`}
              </span>
            </label>
          ))}
        </div>
        <button
          type="button"
          onClick={() =>
            controller.run(() => editor.editSlides({ action: "resetLayout" }))
          }
        >
          <Icon name="undo" />
          {t.resetSlideLayout}
        </button>
      </fieldset>
      {layout.reason && <p>{pptxReason(state.locale, layout.reason)}</p>}
    </>
  );
}

export function PptxNotes({ controller, state, file, disabled }: PanelProps) {
  const editor = file.editor;
  const snapshot = editor.getSnapshot();
  const { slide, notes } = snapshot.data;
  const text = editor.notes.text;
  const input = useRef<HTMLTextAreaElement>(null);
  useLayoutEffect(() => {
    const field = input.current;
    if (field && !editor.notes.composing && field.value !== text)
      field.value = text;
  }, [editor, slide, text, snapshot.draft, snapshot.composition]);
  useLayoutEffect(() => {
    const field = input.current;
    if (!field) return;
    const beforeInput = (event: InputEvent) =>
      preventImeLineBreak(event, editor.notes.composing);
    field.addEventListener("beforeinput", beforeInput);
    return () => {
      field.removeEventListener("beforeinput", beforeInput);
      editor.notes.endComposition(slide);
    };
  }, [editor, slide]);
  const t = messages(state.locale);
  return (
    <>
      <fieldset
        disabled={(disabled && !editor.notes.composing) || !!notes.reason}
      >
        <textarea
          ref={input}
          aria-label={t.speakerNotes}
          maxLength={pptxNotesTextUnits}
          readOnly={editor.pendingDocumentCommands > 0}
          onCompositionStart={() => editor.notes.beginComposition(slide)}
          onCompositionEnd={(event) => {
            const field = event.currentTarget;
            editor.notes.endComposition(slide, field.value);
            if (!field.matches(":focus"))
              controller.run(() => editor.notes.commit(slide));
          }}
          onChange={(event) =>
            editor.notes.update(slide, event.currentTarget.value)
          }
          onBlur={() => {
            if (!editor.notes.composing && !editor.pendingDocumentCommands)
              controller.run(() => editor.notes.commit(slide));
          }}
        />
        <button
          type="button"
          disabled={disabled || (!notes.text && !snapshot.draft)}
          onClick={() => controller.run(() => editor.notes.clear(slide))}
        >
          <Icon name="eraser" />
          {t.clearNotes}
        </button>
      </fieldset>
      {notes.reason && <p>{pptxReason(state.locale, notes.reason)}</p>}
    </>
  );
}

export function PptxNotesBar(props: PanelProps) {
  const { file, state } = props;
  const query = file.editor.getSnapshot().data;
  if (query.editView.kind !== "slide") return null;
  return (
    <details
      className="wasmoffice-slide-notes"
      key={state.document?.documentId}
    >
      <summary>{messages(state.locale).speakerNotes}</summary>
      <PptxNotes {...props} />
    </details>
  );
}

export function PptxBackground({
  controller,
  state,
  file,
  disabled,
}: PanelProps) {
  const t = messages(state.locale);
  const background =
    file.format === "pptx" ? file.editor.query.background : undefined;
  const fill = background?.value;
  const [kind, setKind] = useTargetDraftState<
    "solid" | "linear" | "radial" | "image"
  >("", fill?.kind ?? "solid");
  const [mode, setMode] = useTargetDraftState<"stretch" | "tile">(
    "",
    fill?.kind === "image" ? fill.mode : "stretch",
  );
  const [opacity, setOpacity] = useTargetDraftState(
    "",
    (fill?.kind === "image" ? fill.opacity : 1) * 100,
  );
  const cropErrorId = useId();
  const [crop, setCrop] = useTargetDraftState("", {
    left: fill?.kind === "image" ? Math.round(fill.crop[0] * 100000) / 1000 : 0,
    top: fill?.kind === "image" ? Math.round(fill.crop[1] * 100000) / 1000 : 0,
    right:
      fill?.kind === "image" ? Math.round(fill.crop[2] * 100000) / 1000 : 0,
    bottom:
      fill?.kind === "image" ? Math.round(fill.crop[3] * 100000) / 1000 : 0,
  });
  const cropEdges: [number, number, number, number] = [
    crop.left / 100,
    crop.top / 100,
    crop.right / 100,
    crop.bottom / 100,
  ];
  const cropError = imageRectangleReason("crop", cropEdges);
  const invalidImage =
    fill?.kind !== "image" ||
    !!cropError ||
    !Number.isFinite(opacity) ||
    opacity < 0 ||
    opacity > 100;
  const [color, setColor] = useTargetDraftState(
    "",
    `#${fill?.kind === "solid" ? fill.color : fill?.kind === "linear" || fill?.kind === "radial" ? fill.stops[0]?.color : "ffffff"}`,
  );
  const [stops, setStops] = useTargetDraftState<
    Extract<PptxBackgroundFill, { kind: "linear" }>["stops"]
  >(
    "",
    fill?.kind === "linear" || fill?.kind === "radial"
      ? fill.stops
      : [
          { opacity: 1, position: 0, color: color.slice(1) },
          { opacity: 1, position: 1, color: "000000" },
        ],
  );
  const [angle, setAngle] = useTargetDraftState(
    "",
    fill?.kind === "linear" ? String(fill.angle) : "0",
  );
  const [scaled, setScaled] = useTargetDraftState(
    "",
    fill?.kind === "linear" ? fill.scaled : true,
  );
  if (file.format !== "pptx" || !background) return null;
  const editor = file.editor;
  return (
    <>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          if (kind === "image") {
            if (invalidImage) return;
            controller.run(() =>
              editor.editSlides({
                action: "backgroundImageFormat",
                mode,
                crop: cropEdges,
                opacity: opacity / 100,
              }),
            );
            return;
          }
          controller.run(() =>
            editor.editSlides({
              action: "background",
              value:
                kind === "solid"
                  ? { kind, color: color.slice(1) }
                  : kind === "radial"
                    ? { kind, stops }
                    : {
                        kind,
                        stops,
                        angle: Number(angle),
                        scaled,
                      },
            }),
          );
        }}
      >
        <fieldset disabled={disabled || !!background.reason}>
          <EditorPanelHeading as="legend">
            <Icon name="paint-bucket" />
            {t.slideBackground}
          </EditorPanelHeading>
          <label>
            {t.backgroundType}
            <select
              value={kind}
              onChange={(event) => {
                const value = event.currentTarget.value;
                if (["linear", "radial"].includes(value) && kind === "solid")
                  setStops(
                    stops.map((stop, index) =>
                      index === 0 ? { ...stop, color: color.slice(1) } : stop,
                    ),
                  );
                if (
                  value === "solid" ||
                  value === "linear" ||
                  value === "radial" ||
                  value === "image"
                )
                  setKind(value);
              }}
            >
              <option value="solid">{t.solidColor}</option>
              <option value="linear">{t.linearGradient}</option>
              <option value="radial">{t.radialGradient}</option>
              <option value="image">{t.imageFill}</option>
            </select>
          </label>
          {kind === "image" && (
            <>
              <label>
                {t.imageFillMode}
                <select
                  value={mode}
                  onChange={(event) =>
                    setMode(
                      event.currentTarget.value === "tile" ? "tile" : "stretch",
                    )
                  }
                >
                  <option value="stretch">{t.imageStretch}</option>
                  <option value="tile">{t.imageTile}</option>
                </select>
              </label>
              <fieldset disabled={fill?.kind !== "image"}>
                <legend>
                  <Icon name="crop" />
                  {t.pictureCrop}
                </legend>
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
                      aria-describedby={cropError ? cropErrorId : undefined}
                      value={Number.isFinite(crop[key]) ? crop[key] : ""}
                      onChange={(event) =>
                        setCrop({
                          ...crop,
                          [key]: event.currentTarget.valueAsNumber,
                        })
                      }
                    />
                  </label>
                ))}
                <button
                  type="button"
                  onClick={() =>
                    setCrop({ left: 0, top: 0, right: 0, bottom: 0 })
                  }
                >
                  <Icon name="undo" />
                  {t.resetCrop}
                </button>
                {cropError && (
                  <p id={cropErrorId}>{pptxReason(state.locale, cropError)}</p>
                )}
              </fieldset>
              {mode === "tile" && <p>{t.tileCropHint}</p>}
              <label>
                {t.opacityPercent}
                <input
                  type="number"
                  required
                  min={0}
                  max={100}
                  step={0.001}
                  value={Number.isFinite(opacity) ? opacity : ""}
                  onChange={(event) =>
                    setOpacity(event.currentTarget.valueAsNumber)
                  }
                  disabled={fill?.kind !== "image"}
                />
              </label>
              <label>
                <Icon name="upload" />
                {t.slideBackgroundPicture}
                <input
                  type="file"
                  accept=".png,.jpg,.jpeg,image/png,image/jpeg"
                  onChange={(event) => {
                    const input = event.currentTarget.files?.[0];
                    event.currentTarget.value = "";
                    if (!input) return;
                    const slide = editor.query.slide;
                    controller.run(async () => {
                      if (
                        !input.size ||
                        input.size > editor.inputLimits.imageBytes
                      )
                        throw new Error(t.imageInputLimit);
                      const bytes = new Uint8Array(await input.arrayBuffer());
                      if (editor.query.slide !== slide)
                        throw new Error(t.backgroundImageTargetChanged);
                      await editor.editSlides(
                        { action: "backgroundImage", bytes, mode },
                        slide,
                      );
                    });
                  }}
                />
              </label>
            </>
          )}
          {kind === "solid" && (
            <label>
              {t.slideBackground}
              <input
                type="color"
                value={color}
                onChange={(event) => setColor(event.currentTarget.value)}
              />
            </label>
          )}
          {(kind === "linear" || kind === "radial") && (
            <GradientStops
              stops={stops}
              onChange={setStops}
              state={state}
              firstLabel={t.gradientStart}
            />
          )}
          {kind === "linear" && (
            <>
              <label>
                {t.gradientAngle}
                <input
                  type="number"
                  required
                  min={0}
                  max={360}
                  step="any"
                  value={angle}
                  onChange={(event) => setAngle(event.currentTarget.value)}
                />
              </label>
              <label>
                <input
                  type="checkbox"
                  checked={scaled}
                  onChange={(event) => setScaled(event.currentTarget.checked)}
                />
                {t.gradientScaled}
              </label>
            </>
          )}
          <button
            type="submit"
            disabled={kind === "image" && invalidImage}
            onMouseDown={(event) => event.preventDefault()}
            aria-label={`${t.apply} ${t.slideBackground}`}
          >
            <Icon name="check" />
            {t.apply}
          </button>
          <button
            type="button"
            disabled={!background.explicit}
            onMouseDown={(event) => event.preventDefault()}
            onClick={() =>
              controller.run(() =>
                editor.editSlides({ action: "background", value: null }),
              )
            }
          >
            <Icon name="format-painter" />
            {t.inheritStyleProperty}
          </button>
        </fieldset>
        {background.reason && (
          <p>{pptxReason(state.locale, background.reason)}</p>
        )}
      </form>
      {fill?.kind === "image" && (
        <ImageInsetsForm
          label={`${t.slideBackground}: ${t.imageInsets}`}
          controller={controller}
          state={state}
          values={fill.insets}
          reason={background.reason}
          disabled={disabled || fill.mode !== "stretch"}
          onApply={(insets) =>
            editor.editSlides({ action: "backgroundImageInsets", insets })
          }
        />
      )}
    </>
  );
}

export function PptxSize({ controller, state, file, disabled }: PanelProps) {
  const [width, setWidth] = useTargetDraftState(
    "",
    file.format === "pptx" ? String(file.editor.query.width) : "",
  );
  const [height, setHeight] = useTargetDraftState(
    "",
    file.format === "pptx" ? String(file.editor.query.height) : "",
  );
  if (file.format !== "pptx") return null;
  const editor = file.editor,
    t = messages(state.locale),
    current = editor.getSnapshot().data;
  function applySize(width: number, height: number) {
    if (current.width === width && current.height === height) return;
    controller.run(() =>
      editor.editSlides(
        { action: "size", width, height },
        current.slide,
        current.revision,
      ),
    );
  }
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        applySize(Number(width), Number(height));
      }}
    >
      <fieldset disabled={disabled || !!editor.query.slideSizeReason}>
        <legend>
          <Icon name="ruler" />
          {t.slideSize}
        </legend>
        <p>{t.scaleSlideContents}</p>
        <label>
          {t.pageWidth}
          <input
            type="number"
            min="1"
            max="14400"
            step="any"
            required
            value={width}
            onChange={(event) => setWidth(event.currentTarget.value)}
          />
        </label>
        <label>
          {t.pageHeight}
          <input
            type="number"
            min="1"
            max="14400"
            step="any"
            required
            value={height}
            onChange={(event) => setHeight(event.currentTarget.value)}
          />
        </label>
        {(
          [
            ["16:9", 960],
            ["4:3", 720],
          ] as const
        ).map(([label, presetWidth]) => (
          <button
            key={label}
            type="button"
            aria-pressed={
              current.width === presetWidth && current.height === 540
            }
            onClick={() => {
              setWidth(String(presetWidth));
              setHeight("540");
              applySize(presetWidth, 540);
            }}
          >
            {label}
          </button>
        ))}
        <button
          type="submit"
          aria-label={`${t.apply} ${t.slideSize}`}
          disabled={
            Number(width) === current.width && Number(height) === current.height
          }
        >
          <Icon name="check" />
          {t.apply}
        </button>
      </fieldset>
      {editor.query.slideSizeReason && (
        <p>{pptxReason(state.locale, editor.query.slideSizeReason)}</p>
      )}
    </form>
  );
}
