import { useState } from "react";
import { messages } from "@wasmoffice/ui/messages";
import {
  graphicEffectKinds,
  type PptxEffectKind,
  type PptxEffectSettings,
  type PptxGraphicEffects,
} from "../core/pptx-effect.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";

export function PptxEffects({
  effects,
  controller,
  editor,
  state,
  disabled,
}: {
  effects: PptxGraphicEffects;
  controller: EditorController;
  editor: PresentationEditor;
  state: UiSnapshot;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const zh = state.locale.startsWith("zh");
  const [kind, setKind] = useState<PptxEffectKind>("glow");
  const [draft, setDraft] = useState<PptxEffectSettings>();
  const current = effects[kind];
  const initial = {
    radius: current?.radius ?? 4,
    color: current?.color || (kind === "glow" ? "f89328" : "000000"),
    opacity: current?.opacity ?? 0.55,
    distance: current?.distance ?? 3,
    direction: current?.direction ?? 90,
  };
  const value = draft ?? initial;
  const labels = zh
    ? ["发光", "内阴影", "外阴影", "倒影", "柔化边缘"]
    : ["Glow", "Inner shadow", "Outer shadow", "Reflection", "Soft edges"];
  const color = kind === "glow" || kind === "innerShdw" || kind === "outerShdw";
  const offset =
    kind === "innerShdw" || kind === "outerShdw" || kind === "reflection";
  const softBlocked = kind === "softEdge" && !effects.softEdgeAllowed;
  const apply = (value: PptxEffectSettings | null) => {
    const target = controller.commands.captureTarget();
    if (!target) return;
    controller.run(async () => {
      await editor.editObjects({ action: "graphicEffect", kind, value }, () =>
        controller.commands.assertTarget(target),
      );
      setDraft(undefined);
    });
  };
  const fields = [
    [
      "radius",
      zh ? "半径（磅）" : "Radius (pt)",
      128,
      0.01,
      kind !== "reflection",
    ],
    ["opacity", zh ? "不透明度" : "Opacity", 1, 0.01, kind !== "softEdge"],
    ["distance", zh ? "距离（磅）" : "Distance (pt)", 128, 0.01, offset],
    [
      "direction",
      zh ? "方向（度）" : "Direction (degrees)",
      359.99,
      0.01,
      offset,
    ],
  ] as const;
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        apply(value);
      }}
    >
      <fieldset disabled={disabled || !!effects.reason}>
        <legend>{zh ? "图形特效" : "Graphic effects"}</legend>
        {effects.reason && <p>{effects.reason}</p>}
        <label>
          {zh ? "特效" : "Effect"}
          <select
            value={kind}
            onChange={(event) => {
              const name = event.currentTarget.value;
              const next = graphicEffectKinds.find((item) => item === name);
              if (next) setKind(next);
              setDraft(undefined);
            }}
          >
            {graphicEffectKinds.map((name, index) => (
              <option key={name} value={name}>
                {labels[index]}
              </option>
            ))}
          </select>
        </label>
        {color && (
          <label>
            {zh ? "颜色" : "Color"}
            <input
              type="color"
              value={`#${value.color}`}
              onChange={(event) =>
                setDraft({
                  ...value,
                  color: event.currentTarget.value.slice(1),
                })
              }
            />
          </label>
        )}
        {fields.map(
          ([key, label, max, step, visible]) =>
            visible && (
              <label key={key}>
                {label}
                <input
                  type="number"
                  value={Number.isFinite(value[key]) ? value[key] : ""}
                  min={0}
                  max={max}
                  step={step}
                  required
                  onChange={(event) =>
                    setDraft({
                      ...value,
                      [key]: event.currentTarget.valueAsNumber,
                    })
                  }
                />
              </label>
            ),
        )}
        {softBlocked && (
          <p>
            {zh
              ? "柔化边缘需要拉伸位图或无描边的纯色形状"
              : "Soft edges require a stretched raster picture or solid unstroked shape"}
          </p>
        )}
        <button type="submit" disabled={softBlocked}>
          {t.apply}
        </button>
        <button type="button" disabled={!current} onClick={() => apply(null)}>
          {zh ? "移除特效" : "Remove effect"}
        </button>
      </fieldset>
    </form>
  );
}
