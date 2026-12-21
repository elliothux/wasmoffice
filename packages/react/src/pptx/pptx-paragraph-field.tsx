import { useRef, useState } from "react";
import { CommitNumberInput } from "@wasmoffice/ui/commit-number-input";
import { messages } from "@wasmoffice/ui/messages";
import type { UiSnapshot } from "./context.js";
import type {
  PptxParagraphFormat,
  PptxTextSpacing,
} from "@wasmoffice/pptx/web";

type Property =
  | "left"
  | "right"
  | "first"
  | "before"
  | "after"
  | "line"
  | "listSize"
  | "defaultTab";
type Unit = PptxTextSpacing["unit"];

function bounds(property: Property, unit: Unit) {
  const step = unit === "point" ? 0.01 : 0.001;
  switch (property) {
    case "line":
    case "before":
    case "after":
      return {
        min: property === "line" ? step : 0,
        max: unit === "point" ? 1584 : 1000,
        step,
      };
    case "listSize":
      return { min: 1, max: unit === "point" ? 1024 : 400, step };
    default:
      return {
        min: property === "first" ? -4032 : 0,
        max: property === "defaultTab" ? 1584 : 4032,
        step: "any" as const,
      };
  }
}

export function ParagraphField({
  property,
  label,
  value,
  state,
  disabled,
  onApply,
}: {
  property: Property;
  label: string;
  value: number | PptxTextSpacing | null;
  state: UiSnapshot;
  disabled: boolean;
  onApply(format: PptxParagraphFormat): void | Promise<void>;
}) {
  const t = messages(state.locale);
  const revision = state.document?.revision;
  const hasUnit =
    property === "before" ||
    property === "after" ||
    property === "line" ||
    property === "listSize";
  const currentUnit =
    value && typeof value === "object"
      ? value.unit
      : property === "line"
        ? "percent"
        : "point";
  const current =
    value !== null && typeof value === "object" ? value.value : value;
  const [pending, setPending] = useState<{
    unit: Unit;
    revision: typeof revision;
  }>();
  const pendingUnit =
    pending && pending.revision === revision ? pending.unit : undefined;
  const unit = pendingUnit ?? currentUnit;
  const pendingCommands = state.file?.editor.pendingDocumentCommands;
  const busy = disabled || !!pendingCommands;
  const group = useRef<HTMLDivElement>(null);
  const numberField = (
    <label>
      {label}
      <CommitNumberInput
        label={label}
        value={pendingUnit ? null : current}
        placeholder={value === null && !pendingUnit ? t.mixed : ""}
        {...bounds(property, unit)}
        readOnly={busy}
        revision={revision}
        pendingCommands={pendingCommands}
        apply={(next) =>
          onApply(
            hasUnit
              ? { [property]: { unit, value: next } }
              : { [property]: next },
          )
        }
      />
    </label>
  );
  if (!hasUnit) return numberField;
  return (
    <div
      ref={group}
      onBlur={(event) => {
        if (!event.currentTarget.contains(event.relatedTarget))
          setPending(undefined);
      }}
      onKeyDownCapture={(event) => {
        if (
          event.key === "Escape" ||
          (event.key === "Enter" &&
            event.target instanceof HTMLInputElement &&
            !event.target.validity.valid)
        )
          setPending(undefined);
      }}
    >
      {numberField}
      <label>
        {t.spacingUnit}
        <select
          aria-label={`${label} ${t.spacingUnit}`}
          aria-disabled={busy || undefined}
          value={unit}
          onChange={(event) => {
            const next = event.currentTarget.value;
            if (busy || (next !== "point" && next !== "percent")) return;
            setPending(undefined);
            if (next === currentUnit && current !== null) return;
            const { min, max } = bounds(property, next);
            const factor = next === "point" ? 100 : 1000;
            if (
              current !== null &&
              current >= min &&
              current <= max &&
              Math.round(current * factor) / factor === current
            ) {
              onApply({ [property]: { unit: next, value: current } });
            } else {
              // A mixed or unrepresentable value needs a number in the chosen unit.
              setPending({ unit: next, revision });
              group.current?.querySelector("input")?.focus();
            }
          }}
        >
          <option value="point">{t.pointUnit}</option>
          <option value="percent">{t.percentUnit}</option>
        </select>
      </label>
    </div>
  );
}
