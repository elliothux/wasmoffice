import { useTargetDraftState } from "@open-document/ui/target-draft";
import { PptxTileSettings } from "./pptx-tile-settings.js";
import { pptxReason } from "../web/presentation-messages.js";
import { PresentationInputError } from "../web/presentation-input-error.js";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import { useId, useState } from "react";
import { gradientStopCount } from "@open-document/wasm/engine-source";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxCap, PptxJoin, PptxBackgroundFill } from "../web/pptx.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { PptxOpacityInput } from "./pptx-opacity-input.js";
import { messages } from "@open-document/ui/messages";
import { PptxLineEnds } from "./pptx-line-ends.js";
import { PptxDashFields } from "./pptx-dash.js";
import { Icon } from "@open-document/ui/icons";

type Stops = Extract<PptxBackgroundFill, { kind: "linear" }>["stops"];

export function GradientStops({
  stops,
  onChange,
  state,
  disabled,
  firstLabel,
}: {
  stops: Stops;
  onChange: (stops: Stops) => void;
  state: UiSnapshot;
  disabled?: boolean;
  firstLabel: string;
}) {
  const t = messages(state.locale);
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="adjust" />
        {t.gradientStops}
      </legend>
      {stops.map((stop, index) => (
        <div key={index}>
          <label>
            {index === 0
              ? firstLabel
              : index === stops.length - 1
                ? t.gradientEnd
                : `${t.gradientColor} ${index + 1}`}
            <input
              type="color"
              value={`#${stop.color}`}
              onChange={(event) =>
                onChange(
                  stops.map((item, i) =>
                    i === index
                      ? { ...item, color: event.currentTarget.value.slice(1) }
                      : item,
                  ),
                )
              }
            />
          </label>
          <label>
            {t.fillOpacity} {index + 1}
            <input
              type="number"
              required
              min={0}
              max={100}
              step={0.001}
              value={Number.isFinite(stop.opacity) ? stop.opacity * 100 : ""}
              onChange={(event) =>
                onChange(
                  stops.map((item, i) =>
                    i === index
                      ? {
                          ...item,
                          opacity: event.currentTarget.valueAsNumber / 100,
                        }
                      : item,
                  ),
                )
              }
            />
          </label>
          <label>
            {t.gradientPosition} {index + 1}
            <input
              type="number"
              required
              min={(stops[index - 1]?.position ?? 0) * 100}
              max={(stops[index + 1]?.position ?? 1) * 100}
              step={0.001}
              value={Number.isFinite(stop.position) ? stop.position * 100 : ""}
              onChange={(event) =>
                onChange(
                  stops.map((item, i) =>
                    i === index
                      ? {
                          ...item,
                          position: event.currentTarget.valueAsNumber / 100,
                        }
                      : item,
                  ),
                )
              }
            />
          </label>
          <button
            type="button"
            disabled={stops.length <= 2}
            aria-label={`${t.removeGradientStop} ${index + 1}`}
            onClick={() => onChange(stops.filter((_, i) => i !== index))}
          >
            <Icon name="trash" />
            {t.removeGradientStop}
          </button>
        </div>
      ))}
      <button
        type="button"
        disabled={stops.length >= gradientStopCount}
        onClick={() => {
          const last = stops[stops.length - 1]!,
            previous = stops[stops.length - 2]!;
          onChange([
            ...stops.slice(0, -1),
            {
              position: (last.position + previous.position) / 2,
              color: last.color,
              opacity: (last.opacity + previous.opacity) / 2,
            },
            last,
          ]);
        }}
      >
        <Icon name="plus" />
        {t.addGradientStop}
      </button>
    </fieldset>
  );
}

export function PptxPaint({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    query = editor.getSnapshot().data;
  const { selection } = query;
  const objects = query.objects.filter((object) =>
    selection.objects.includes(object.id),
  );
  const first = objects[0]?.appearance;
  const [fill, setFill] = useTargetDraftState(
    "",
    `#${first?.gradient?.stops[0]?.color ?? first?.fill ?? "336699"}`,
  );
  const [fillType, setFillType] = useState<
    "solid" | "linear" | "radial" | "image"
  >(first?.imageFill ? "image" : (first?.gradient?.kind ?? "solid"));
  const [uploadMode, setUploadMode] = useState<"stretch" | "tile">(
    first?.imageFillMode ?? "stretch",
  );
  const [stops, setStops] = useTargetDraftState<Stops>(
    "",
    first?.gradient?.stops.map((stop) => ({ ...stop })) ?? [
      { opacity: 1, position: 0, color: fill.slice(1) },
      { opacity: 1, position: 1, color: "ffffff" },
    ],
  );
  const [angle, setAngle] = useTargetDraftState(
    "",
    String(first?.gradient?.kind === "linear" ? first.gradient.angle : 0),
  );
  const [scaled, setScaled] = useTargetDraftState(
    "",
    first?.gradient?.kind === "linear" ? first.gradient.scaled : true,
  );
  const [stroke, setStroke] = useTargetDraftState(
    "",
    `#${first?.stroke ?? "000000"}`,
  );
  const [noFill, setNoFill] = useTargetDraftState(
    "",
    first?.fill === null && !first?.gradient && !first?.imageFill,
  );
  const [noStroke, setNoStroke] = useTargetDraftState(
    "",
    first?.stroke === null,
  );
  const [width, setWidth] = useTargetDraftState("", String(first?.width ?? 1));
  const [cap, setCap] = useState<PptxCap>(first?.cap ?? "flat");
  const [join, setJoin] = useTargetDraftState<PptxJoin>(
    "",
    first?.join ?? "round",
  );
  const [miter, setMiter] = useTargetDraftState(
    "",
    String(first?.miterLimit ?? 8),
  );
  const penReason = objects.find((object) => object.appearance.penReason)
    ?.appearance.penReason;
  const caps = [
    ["flat", t.capFlat],
    ["rnd", t.capRound],
    ["sq", t.capSquare],
  ] as const;
  const joins = [
    ["round", t.capRound],
    ["bevel", t.joinBevel],
    ["miter", t.joinMiter],
  ] as const;
  const dashReason = objects.find((object) => object.appearance.dashReason)
    ?.appearance.dashReason;
  const reason = objects.find((object) => object.appearance.reason)?.appearance
    .reason;
  const imageReason = objects.find(
    (object) => object.appearance.imageFillReason,
  )?.appearance.imageFillReason;
  const hasImageFills =
    objects.length > 0 &&
    objects.every((object) => !!object.appearance.imageFill);
  const modeDescription = useId();
  const inheritedReason = hasImageFills
    ? objects.find(({ appearance }) => appearance.imageFillModeReason)
        ?.appearance.imageFillModeReason
    : undefined;
  const modeReason = imageReason || inheritedReason;
  const imageMode =
    hasImageFills &&
    objects.every(
      ({ appearance }) => appearance.imageFillMode === first?.imageFillMode,
    )
      ? first?.imageFillMode
      : null;
  const unavailable =
    panelEditingUnavailable(state, { keepFocusDuringSave: true }) ||
    objects.length === 0 ||
    selection.mode !== "object" ||
    !!reason;
  const modeBusy =
    disabled || state.saving || editor.pendingDocumentCommands > 0;
  const firstPattern = first?.dashPattern;
  const mixedDash = objects.slice(1).some(({ appearance }) => {
    if (appearance.dash !== first?.dash) return true;
    if (appearance.dash !== "custom") return false;
    const pattern = appearance.dashPattern;
    return (
      !pattern ||
      !firstPattern ||
      pattern.length !== firstPattern.length ||
      pattern.some((segment, index) => segment !== firstPattern[index])
    );
  });
  const mixed =
    mixedDash ||
    objects.some(
      (object) =>
        object.appearance.fill !== first?.fill ||
        object.appearance.imageFill !== first?.imageFill ||
        object.appearance.imageFillMode !== first?.imageFillMode ||
        JSON.stringify(object.appearance.gradient) !==
          JSON.stringify(first?.gradient) ||
        object.appearance.stroke !== first?.stroke ||
        object.appearance.width !== first?.width ||
        object.appearance.fillOpacity !== first?.fillOpacity ||
        object.appearance.strokeOpacity !== first?.strokeOpacity ||
        object.appearance.cap !== first?.cap ||
        object.appearance.join !== first?.join ||
        object.appearance.miterLimit !== first?.miterLimit,
    );
  return (
    <fieldset disabled={unavailable}>
      <legend>
        <Icon name="paint-bucket" />
        {t.shapeAppearance}
      </legend>
      {mixed && <p>{t.mixed}</p>}
      {(["fillOpacity", "strokeOpacity"] as const).map((property) => {
        const reasonKey =
          property === "fillOpacity"
            ? "fillOpacityReason"
            : "strokeOpacityReason";
        const message = objects.find(({ appearance }) => appearance[reasonKey])
          ?.appearance[reasonKey];
        const common =
          first &&
          objects.every(
            ({ appearance }) => appearance[property] === first[property],
          );
        return (
          <PptxOpacityInput
            key={property}
            action={property}
            value={common ? first[property] : null}
            reason={message}
            controller={controller}
            editor={editor}
            state={state}
          />
        );
      })}
      <label>
        {t.shapeFillType}
        <select
          aria-label={t.shapeFillType}
          aria-disabled={disabled || undefined}
          value={fillType}
          onChange={(event) => {
            if (disabled) return;
            if (event.currentTarget.value === "image") setNoFill(false);
            if (
              ["linear", "radial"].includes(event.currentTarget.value) &&
              fillType === "solid"
            )
              setStops(
                stops.map((stop, index) =>
                  index === 0 ? { ...stop, color: fill.slice(1) } : stop,
                ),
              );
            setFillType(
              event.currentTarget.value === "image"
                ? "image"
                : event.currentTarget.value === "linear"
                  ? "linear"
                  : event.currentTarget.value === "radial"
                    ? "radial"
                    : "solid",
            );
          }}
        >
          <option value="solid">{t.solidColor}</option>
          <option value="linear">{t.linearGradient}</option>
          <option value="radial">{t.radialGradient}</option>
          <option value="image" disabled={!!imageReason}>
            {t.imageFill}
          </option>
        </select>
      </label>
      {fillType === "image" && !noFill && (
        <label>
          {t.imageFillMode}
          <select
            aria-label={t.imageFillMode}
            value={hasImageFills ? (imageMode ?? "") : uploadMode}
            disabled={!!modeReason}
            aria-describedby={modeReason ? modeDescription : undefined}
            aria-disabled={modeBusy || undefined}
            onChange={(event) => {
              const mode = event.currentTarget.value;
              if (
                unavailable ||
                modeReason ||
                modeBusy ||
                editor.pendingDocumentCommands > 0 ||
                (mode !== "stretch" && mode !== "tile")
              )
                return;
              if (!hasImageFills) {
                setUploadMode(mode);
                return;
              }
              if (mode === imageMode) return;
              controller.run(() =>
                editor.editObjects({ action: "imageFillMode", mode }, () => {
                  const current = editor.getSnapshot().data;
                  assertPresentationSelection(selection, current.selection);
                  for (const id of selection.objects) {
                    const appearance = current.objects.find(
                      (object) => object.id === id,
                    )?.appearance;
                    if (
                      !appearance?.imageFill ||
                      appearance.imageFillReason ||
                      appearance.imageFillModeReason
                    )
                      throw new PresentationInputError(
                        appearance?.imageFillReason ||
                          appearance?.imageFillModeReason ||
                          t.commandUnavailable,
                      );
                  }
                }),
              );
            }}
          >
            {hasImageFills && !imageMode && (
              <option value="" disabled>
                {t.mixed}
              </option>
            )}
            <option value="stretch">{t.imageStretch}</option>
            <option value="tile">{t.imageTile}</option>
          </select>
        </label>
      )}
      {fillType === "image" && !noFill && modeReason && (
        <p id={modeDescription}>{pptxReason(state.locale, modeReason)}</p>
      )}
      {fillType === "image" && !noFill && (
        <PptxTileSettings
          controller={controller}
          state={state}
          editor={editor}
          placement="shape"
        />
      )}
      <fieldset disabled={disabled} style={{ display: "contents" }}>
        <form
          onSubmit={(event) => {
            event.preventDefault();
            if (fillType === "image" && !noFill) return;
            controller.run(() =>
              editor.editObjects(
                fillType === "radial" && !noFill
                  ? { action: "radialGradientFill", stops }
                  : fillType === "linear" && !noFill
                    ? {
                        action: "gradientFill",
                        stops,
                        angle: Number(angle),
                        scaled,
                      }
                    : {
                        action: "fill",
                        color: noFill ? null : fill.slice(1),
                      },
              ),
            );
          }}
        >
          {fillType === "image" && !noFill && (
            <label>
              <Icon name="upload" />
              {t.shapeFillImage}
              <input
                type="file"
                accept=".png,.jpg,.jpeg,image/png,image/jpeg"
                disabled={!!imageReason}
                aria-describedby={imageReason ? modeDescription : undefined}
                onChange={(event) => {
                  const file = event.currentTarget.files?.[0];
                  event.currentTarget.value = "";
                  if (!file) return;
                  const targets = [...selection.objects];
                  const mode = imageMode ?? uploadMode;
                  controller.run(async () => {
                    if (!file.size || file.size > editor.inputLimits.imageBytes)
                      throw new Error(t.imageInputLimit);
                    await editor.editObjects({
                      action: "imageFill",
                      objects: targets,
                      bytes: new Uint8Array(await file.arrayBuffer()),
                      mode,
                    });
                  });
                }}
              />
            </label>
          )}
          {(fillType === "solid" || fillType === "image") && (
            <label>
              {t.shapeFill}
              <input
                type="color"
                value={fill}
                disabled={noFill || fillType === "image"}
                onChange={(event) => setFill(event.currentTarget.value)}
              />
            </label>
          )}
          {(fillType === "linear" || fillType === "radial") && (
            <GradientStops
              stops={stops}
              onChange={setStops}
              state={state}
              disabled={noFill}
              firstLabel={t.shapeFill}
            />
          )}
          {fillType === "linear" && (
            <>
              <label>
                {t.gradientAngle}
                <input
                  type="number"
                  min={0}
                  max={360}
                  step="any"
                  required
                  disabled={noFill}
                  value={angle}
                  onChange={(event) => setAngle(event.currentTarget.value)}
                />
              </label>
              <label>
                <input
                  type="checkbox"
                  checked={scaled}
                  disabled={noFill}
                  onChange={(event) => setScaled(event.currentTarget.checked)}
                />
                {t.shapeGradientScaled}
              </label>
            </>
          )}
          <label>
            <input
              type="checkbox"
              checked={noFill}
              onChange={(event) => setNoFill(event.currentTarget.checked)}
            />
            {t.noShapeFill}
          </label>
          <button type="submit" disabled={fillType === "image" && !noFill}>
            {t.apply} {t.shapeFill}
          </button>
        </form>
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(() =>
              editor.editObjects({
                action: "stroke",
                color: noStroke ? null : stroke.slice(1),
                width: Number(width),
              }),
            );
          }}
        >
          <label>
            {t.shapeStroke}
            <input
              type="color"
              value={stroke}
              disabled={noStroke}
              onChange={(event) => setStroke(event.currentTarget.value)}
            />
          </label>
          <label>
            {t.shapeLineWidth}
            <input
              type="number"
              min={0.1}
              max={1000}
              step="any"
              required
              value={width}
              onChange={(event) => setWidth(event.currentTarget.value)}
            />
          </label>
          <label>
            <input
              type="checkbox"
              checked={noStroke}
              onChange={(event) => setNoStroke(event.currentTarget.checked)}
            />
            {t.noShapeStroke}
          </label>
          <button type="submit">
            {t.apply} {t.shapeStroke}
          </button>
        </form>
        <PptxDashFields
          controller={controller}
          state={state}
          editor={editor}
          value={mixedDash ? "mixed" : (first?.dash ?? "solid")}
          reason={dashReason ?? ""}
        />
        <fieldset disabled={!!penReason}>
          <legend>
            <Icon name="pen" />
            {t.shapeLinePen}
          </legend>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(() =>
                editor.editObjects({ action: "strokeCap", cap }),
              );
            }}
          >
            <label>
              {t.shapeLineCap}
              <select
                aria-label={t.shapeLineCap}
                value={cap}
                onChange={(event) => {
                  const option = caps.find(
                    ([value]) => value === event.currentTarget.value,
                  );
                  if (option) setCap(option[0]);
                }}
              >
                {caps.map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
            <button type="submit">
              {t.apply} {t.shapeLineCap}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(() =>
                  editor.editObjects({ action: "strokeCap", cap: null }),
                )
              }
            >
              <Icon name="undo" />
              {t.resetLineCap}
            </button>
          </form>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(() =>
                editor.editObjects(
                  join === "miter"
                    ? { action: "strokeJoin", join, miterLimit: Number(miter) }
                    : { action: "strokeJoin", join },
                ),
              );
            }}
          >
            <label>
              {t.shapeLineJoin}
              <select
                aria-label={t.shapeLineJoin}
                value={join}
                onChange={(event) => {
                  const option = joins.find(
                    ([value]) => value === event.currentTarget.value,
                  );
                  if (option) setJoin(option[0]);
                }}
              >
                {joins.map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
            <label>
              {t.lineMiterLimit}
              <input
                type="number"
                required
                min={1}
                max={1000}
                step="any"
                disabled={join !== "miter"}
                value={miter}
                onChange={(event) => setMiter(event.currentTarget.value)}
              />
            </label>
            <button type="submit">
              {t.apply} {t.shapeLineJoin}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(() =>
                  editor.editObjects({ action: "strokeJoin", join: null }),
                )
              }
            >
              <Icon name="undo" />
              {t.resetLineJoin}
            </button>
          </form>
          {penReason && <p>{pptxReason(state.locale, penReason)}</p>}
        </fieldset>
        <PptxLineEnds
          key={objects.map(({ id }) => id).join("\0")}
          editor={editor}
          controller={controller}
          state={state}
          disabled={disabled}
        />
      </fieldset>
      {reason && <p>{pptxReason(state.locale, reason)}</p>}
    </fieldset>
  );
}
