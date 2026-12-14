import { useState } from "react";
import { messages } from "@wasmoffice/ui/messages";
import type { GradientStop } from "@wasmoffice/wasm/abi/drawing";
import type {
  PptxEffectSettings,
  PptxTextAppearance,
} from "../core/pptx-effect.js";
import type { UiSnapshot } from "./context.js";
import { GradientStops } from "./pptx-paint.js";

const kinds = [
  "linear",
  "radial",
  "image",
  "outline",
  "outerShdw",
  "glow",
  "reflection",
] as const;
type Kind = (typeof kinds)[number];

export function PptxTextAppearanceFields({
  state,
  pictures,
  disabled,
  apply,
}: {
  state: UiSnapshot;
  pictures: string[];
  disabled: boolean;
  apply: (appearance: PptxTextAppearance) => void;
}) {
  const zh = state.locale.startsWith("zh");
  const t = messages(state.locale);
  const [kind, setKind] = useState<Kind>("linear");
  const [picture, setPicture] = useState("");
  const [stops, setStops] = useState<GradientStop[]>([
    { position: 0, color: "dd344b", opacity: 1 },
    { position: 1, color: "365bdb", opacity: 1 },
  ]);
  const [angle, setAngle] = useState(0);
  const [width, setWidth] = useState(1);
  const [effect, setEffect] = useState<PptxEffectSettings>({
    color: "202020",
    opacity: 0.6,
    radius: 3,
    distance: 2,
    direction: 90,
  });
  const key = pictures.includes(picture) ? picture : pictures[0];
  const gradient = kind === "linear" || kind === "radial";
  const labels = zh
    ? ["线性渐变", "径向渐变", "图片填充", "描边", "外阴影", "发光", "倒影"]
    : [
        "Linear gradient",
        "Radial gradient",
        "Picture fill",
        "Outline",
        "Outer shadow",
        "Glow",
        "Reflection",
      ];
  function submit() {
    switch (kind) {
      case "linear":
        apply({ kind, stops, angle, scaled: true });
        break;
      case "radial":
        apply({ kind, stops });
        break;
      case "image":
        if (key) apply({ kind, key });
        break;
      case "outline":
        apply({ kind, color: effect.color, width, opacity: effect.opacity });
        break;
      default:
        apply({ kind: "effect", effect: kind, value: effect });
    }
  }
  const fields = [
    [
      zh ? "角度（度）" : "Angle (degrees)",
      angle,
      setAngle,
      360,
      kind === "linear",
    ],
    [
      zh ? "宽度（磅）" : "Width (pt)",
      width,
      setWidth,
      128,
      kind === "outline",
    ],
    [
      zh ? "不透明度" : "Opacity",
      effect.opacity,
      (opacity: number) => setEffect({ ...effect, opacity }),
      1,
      !gradient && kind !== "image",
    ],
    [
      zh ? "半径（磅）" : "Radius (pt)",
      effect.radius,
      (radius: number) => setEffect({ ...effect, radius }),
      128,
      kind === "glow" || kind === "outerShdw",
    ],
    [
      zh ? "距离（磅）" : "Distance (pt)",
      effect.distance,
      (distance: number) => setEffect({ ...effect, distance }),
      128,
      kind === "outerShdw" || kind === "reflection",
    ],
    [
      zh ? "方向（度）" : "Direction (degrees)",
      effect.direction,
      (direction: number) => setEffect({ ...effect, direction }),
      359.99,
      kind === "outerShdw" || kind === "reflection",
    ],
  ] as const;
  return (
    <details>
      <summary>{zh ? "文字外观" : "Text appearance"}</summary>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          submit();
        }}
      >
        <fieldset disabled={disabled}>
          <label>
            {zh ? "外观" : "Appearance"}
            <select
              value={kind}
              onChange={(event) => {
                const next = kinds.find(
                  (item) => item === event.currentTarget.value,
                );
                if (next) setKind(next);
              }}
            >
              {kinds.map((item, i) => (
                <option key={item} value={item}>
                  {labels[i]}
                </option>
              ))}
            </select>
          </label>
          {gradient && (
            <GradientStops
              state={state}
              stops={stops}
              onChange={setStops}
              firstLabel={t.gradientStart}
            />
          )}
          {kind === "image" && (
            <label>
              {zh ? "幻灯片中的图片" : "Image on this slide"}
              <select
                value={key ?? ""}
                onChange={(event) => setPicture(event.currentTarget.value)}
              >
                {!key && (
                  <option value="">
                    {zh ? "本页无可用图片" : "No images on this slide"}
                  </option>
                )}
                {pictures.map((item) => (
                  <option key={item} value={item}>
                    {item.split("/").at(-1)}
                  </option>
                ))}
              </select>
            </label>
          )}
          {(kind === "outline" || kind === "glow" || kind === "outerShdw") && (
            <label>
              {zh ? "颜色" : "Color"}
              <input
                type="color"
                value={`#${effect.color}`}
                onChange={(event) => {
                  setEffect({
                    ...effect,
                    color: event.currentTarget.value.slice(1),
                  });
                }}
              />
            </label>
          )}
          {fields.map(
            ([label, value, update, max, visible]) =>
              visible && (
                <label key={label}>
                  {label}
                  <input
                    type="number"
                    min={0}
                    max={max}
                    step={0.01}
                    required
                    value={Number.isFinite(value) ? value : ""}
                    onChange={(event) =>
                      update(event.currentTarget.valueAsNumber)
                    }
                  />
                </label>
              ),
          )}
          <button type="submit" disabled={kind === "image" && !key}>
            {t.apply}
          </button>
          {(kind === "outerShdw" ||
            kind === "glow" ||
            kind === "reflection" ||
            kind === "outline") && (
            <button
              type="button"
              onClick={() => {
                apply(
                  kind === "outline"
                    ? { kind, color: null, width: 0, opacity: 0 }
                    : { kind: "effect", effect: kind, value: null },
                );
              }}
            >
              {zh ? "移除" : "Remove"}
            </button>
          )}
        </fieldset>
      </form>
    </details>
  );
}
