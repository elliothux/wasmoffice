import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";
import { useLayoutEffect, useRef } from "react";
import type { UiSnapshot } from "./context.js";
import {
  conditionalThresholds,
  type XlsxConditionalFormat,
  type XlsxConditionalStop,
} from "@wasmoffice/xlsx/web";

const hexColor = /^[0-9A-Fa-f]{6}$/;

function ColorFields({
  label,
  pickerLabel,
  value,
  update,
}: {
  label: string;
  pickerLabel: string;
  value: string;
  update: (value: string) => void;
}) {
  const picker = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => {
    if (picker.current && hexColor.test(value)) {
      picker.current.value = `#${value}`;
    }
  }, [value]);

  return (
    <div className="wasmoffice-conditional-color">
      <label>
        {label}
        <input
          aria-label={label}
          required
          pattern={hexColor.source}
          value={value}
          onChange={(e) => update(e.currentTarget.value)}
        />
      </label>
      <input
        ref={picker}
        type="color"
        aria-label={pickerLabel}
        onChange={(e) => update(e.currentTarget.value.slice(1))}
      />
    </div>
  );
}

function NumericThreshold({
  label,
  value,
  bounded,
  update,
}: {
  label: string;
  value: string;
  bounded: boolean;
  update: (value: string) => void;
}) {
  const field = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => {
    // Preserve the browser's edit buffer for partial numbers such as "-".
    if (field.current && field.current.value !== value) {
      field.current.value = value;
    }
  }, [value]);

  return (
    <input
      ref={field}
      aria-label={label}
      type="number"
      required
      step="any"
      min={bounded ? 0 : undefined}
      max={bounded ? 100 : undefined}
      defaultValue={value}
      onInput={(e) => update(e.currentTarget.value)}
    />
  );
}

export function scaleStops(): XlsxConditionalStop[] {
  return [
    { kind: "min", value: "", color: "ff0000" },
    { kind: "max", value: "", color: "00ff00" },
  ];
}

export function VisualRuleFields({
  rule,
  update,
  locale,
}: {
  rule: XlsxConditionalFormat;
  update: (rule: XlsxConditionalFormat) => void;
  locale: UiSnapshot["locale"];
}) {
  const t = messages(locale),
    bar = rule.bar,
    stops = bar
      ? [
          { ...bar.minimum, color: bar.color },
          { ...bar.maximum, color: bar.color },
        ]
      : (rule.stops ?? scaleStops());
  const labels = [
    t.conditionalMin,
    t.conditionalMax,
    t.conditionalNumber,
    t.conditionalPercent,
    t.conditionalPercentile,
    t.conditionalFormula,
  ];
  const set = (index: number, patch: Partial<XlsxConditionalStop>) =>
    update(
      bar
        ? {
            ...rule,
            bar: {
              ...bar,
              [index === 0 ? "minimum" : "maximum"]: {
                kind: patch.kind ?? stops[index]!.kind,
                value: patch.value ?? stops[index]!.value,
              },
            },
          }
        : {
            ...rule,
            stops: stops.map((stop, i) =>
              i === index ? { ...stop, ...patch } : stop,
            ),
          },
    );
  return (
    <fieldset>
      <legend>
        <Icon name="magic-wand" />
        {bar ? t.conditionalDataBar : t.conditionalColorScale}
      </legend>
      {!bar && (
        <label>
          {t.conditionalStopCount}
          <select
            aria-label={t.conditionalStopCount}
            value={stops.length}
            onChange={(e) =>
              update({
                ...rule,
                stops:
                  e.currentTarget.value === "3"
                    ? [
                        stops[0]!,
                        { kind: "percentile", value: "50", color: "ffff00" },
                        stops[stops.length - 1]!,
                      ]
                    : [stops[0]!, stops[stops.length - 1]!],
              })
            }
          >
            <option value="2">2</option>
            <option value="3">3</option>
          </select>
        </label>
      )}
      {stops.map((stop, index) => (
        <fieldset key={index}>
          <legend>
            {t.conditionalThreshold} {index + 1}
          </legend>
          <label>
            {t.conditionalThreshold}
            <select
              aria-label={`${t.conditionalThreshold} ${index + 1}`}
              value={stop.kind}
              onChange={(e) => {
                const kind = conditionalThresholds.find(
                  (k) => k === e.currentTarget.value,
                );
                if (kind)
                  set(index, {
                    kind,
                    value:
                      kind === "min" || kind === "max"
                        ? ""
                        : stop.value || "50",
                  });
              }}
            >
              {conditionalThresholds.map((kind, i) => (
                <option key={kind} value={kind}>
                  {labels[i]}
                </option>
              ))}
            </select>
          </label>
          {stop.kind !== "min" && stop.kind !== "max" && (
            <label>
              {t.conditionalThresholdValue}
              {stop.kind === "formula" ? (
                <input
                  type="text"
                  aria-label={`${t.conditionalThresholdValue} ${index + 1}`}
                  required
                  value={stop.value}
                  onChange={(e) => set(index, { value: e.currentTarget.value })}
                />
              ) : (
                <NumericThreshold
                  key={stop.kind}
                  label={`${t.conditionalThresholdValue} ${index + 1}`}
                  value={stop.value}
                  bounded={
                    stop.kind === "percent" || stop.kind === "percentile"
                  }
                  update={(value) => set(index, { value })}
                />
              )}
            </label>
          )}
          {!bar && (
            <ColorFields
              label={`${t.conditionalStopColor} ${index + 1}`}
              pickerLabel={`${t.conditionalStopColorPicker} ${index + 1}`}
              value={stop.color}
              update={(color) => set(index, { color })}
            />
          )}
        </fieldset>
      ))}
      {bar && (
        <>
          <ColorFields
            label={t.conditionalBarColor}
            pickerLabel={t.conditionalBarColorPicker}
            value={bar.color}
            update={(color) => update({ ...rule, bar: { ...bar, color } })}
          />
          <label>
            <input
              type="checkbox"
              checked={bar.showValue}
              onChange={(e) =>
                update({
                  ...rule,
                  bar: { ...bar, showValue: e.currentTarget.checked },
                })
              }
            />
            {t.conditionalShowValue}
          </label>
          {(
            [
              ["minLength", t.conditionalMinLength],
              ["maxLength", t.conditionalMaxLength],
            ] as const
          ).map(([key, label]) => (
            <label key={key}>
              {label}
              <input
                type="number"
                required
                min={
                  key === "maxLength" && Number.isFinite(bar.minLength)
                    ? bar.minLength
                    : 0
                }
                max={
                  key === "minLength" && Number.isFinite(bar.maxLength)
                    ? bar.maxLength
                    : 100
                }
                step="1"
                aria-label={label}
                value={Number.isFinite(bar[key]) ? bar[key] : ""}
                onChange={(e) =>
                  update({
                    ...rule,
                    bar: { ...bar, [key]: e.currentTarget.valueAsNumber },
                  })
                }
              />
            </label>
          ))}
        </>
      )}
    </fieldset>
  );
}
