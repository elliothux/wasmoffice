import { useState } from "react";
import { assertPresentationSelection } from "../web/presentation-selection.js";
import {
  isPictureCropPreset,
  type PptxPictureRecolor,
} from "../core/pptx-picture-appearance.js";
import type { PptxObject } from "../core/pptx-query.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { PptxShapeOptions } from "./pptx-shape-options.js";
import { messages } from "@wasmoffice/ui/messages";

type Props = {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  object: PptxObject;
  disabled: boolean;
};

const defaults = {
  grayscale: { kind: "grayscale" },
  luminance: { kind: "luminance", bright: 70000, contrast: -70000 },
  bilevel: { kind: "bilevel", threshold: 50000 },
  duotone: { kind: "duotone", dark: "000000", light: "ffffff" },
} satisfies {
  [K in PptxPictureRecolor["kind"]]: Extract<PptxPictureRecolor, { kind: K }>;
};

export function PptxPictureAppearance({
  controller,
  state,
  editor,
  object,
  disabled,
}: Props) {
  const t = messages(state.locale);
  const zh = state.locale === "zh-CN";
  const selection = editor.query.selection;
  const currentPreset = object.shapeAdjustments.preset;
  const [effect, setEffect] = useState<PptxPictureRecolor | null>(
    object.picture.recolor[0] ?? null,
  );
  const assertTarget = () =>
    assertPresentationSelection(selection, editor.query.selection);
  const rgb = (value: string) => `#${value}`;

  return (
    <>
      <label>
        {zh ? "裁剪为形状" : "Crop to shape"}
        <select
          aria-label={zh ? "裁剪为形状" : "Crop to shape"}
          disabled={disabled || !!object.picture.cropReason}
          value={isPictureCropPreset(currentPreset) ? currentPreset : ""}
          onChange={(event) => {
            const preset = event.currentTarget.value;
            if (isPictureCropPreset(preset)) {
              controller.run(() =>
                editor.editObjects(
                  { action: "imageCropShape", preset },
                  assertTarget,
                ),
              );
            }
          }}
        >
          {!isPictureCropPreset(currentPreset) && (
            <option value="" disabled>
              {t.objectKind}
            </option>
          )}
          <PptxShapeOptions t={t} closed />
        </select>
      </label>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.editObjects(
              {
                action: "imageRecolor",
                effects: [
                  ...(effect ? [effect] : []),
                  ...object.picture.recolor.slice(1),
                ],
              },
              assertTarget,
            ),
          );
        }}
      >
        <fieldset disabled={disabled || !!object.picture.opacityReason}>
          <legend>{zh ? "图片重新着色" : "Recolor picture"}</legend>
          <select
            aria-label={zh ? "重新着色效果" : "Recolor effect"}
            value={effect?.kind ?? "none"}
            onChange={(event) => {
              const name = event.currentTarget.value;
              switch (name) {
                case "grayscale":
                case "luminance":
                case "bilevel":
                case "duotone":
                  setEffect({ ...defaults[name] });
                  break;
                default:
                  setEffect(null);
              }
            }}
          >
            <option value="none">{zh ? "无" : "None"}</option>
            <option value="grayscale">{zh ? "灰度" : "Grayscale"}</option>
            <option value="luminance">
              {zh ? "亮度与对比度" : "Brightness and contrast"}
            </option>
            <option value="bilevel">{zh ? "黑白" : "Black and white"}</option>
            <option value="duotone">{zh ? "双色调" : "Duotone"}</option>
          </select>
          {effect?.kind === "luminance" &&
            (
              [
                ["bright", zh ? "亮度 (%)" : "Brightness (%)"],
                ["contrast", zh ? "对比度 (%)" : "Contrast (%)"],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                {label}
                <input
                  type="number"
                  required
                  min={-100}
                  max={100}
                  step={0.001}
                  value={Number.isFinite(effect[key]) ? effect[key] / 1000 : ""}
                  onChange={(event) => {
                    setEffect({
                      ...effect,
                      [key]: Math.round(
                        event.currentTarget.valueAsNumber * 1000,
                      ),
                    });
                  }}
                />
              </label>
            ))}
          {effect?.kind === "bilevel" && (
            <label>
              {zh ? "阈值 (%)" : "Threshold (%)"}
              <input
                type="number"
                required
                min={0}
                max={100}
                step={0.001}
                value={
                  Number.isFinite(effect.threshold)
                    ? effect.threshold / 1000
                    : ""
                }
                onChange={(event) => {
                  setEffect({
                    ...effect,
                    threshold: Math.round(
                      event.currentTarget.valueAsNumber * 1000,
                    ),
                  });
                }}
              />
            </label>
          )}
          {effect?.kind === "duotone" &&
            (
              [
                ["dark", zh ? "暗色" : "Dark color"],
                ["light", zh ? "亮色" : "Light color"],
              ] as const
            ).map(([key, label]) => (
              <label key={key}>
                {label}
                <input
                  type="color"
                  value={rgb(effect[key])}
                  onChange={(event) => {
                    setEffect({
                      ...effect,
                      [key]: event.currentTarget.value.slice(1),
                    });
                  }}
                />
              </label>
            ))}
          <button type="submit">{t.apply}</button>
        </fieldset>
      </form>
    </>
  );
}
