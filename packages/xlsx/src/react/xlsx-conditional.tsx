import { EditorPanelHeading } from "@open-document/ui/panel-heading";
import { xlsxMessage } from "./xlsx-message.js";
import { VisualRuleFields, scaleStops } from "./conditional-visual.js";
import { useLayoutEffect, useMemo, useRef, useState } from "react";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  validationOperators,
  xlsxNumberFormats,
  type XlsxConditionalFormat,
  type XlsxCellFormat,
  type XlsxSheetEdit,
  conditionalDatePeriods,
} from "../web/xlsx.js";
import {
  preserveGridDraft,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@open-document/ui/messages";
import { ConditionalStatisticsFields } from "./conditional-statistics.js";
import {
  ConditionalIconFields,
  initialConditionalIcons,
} from "./conditional-icons.js";
import { Icon } from "@open-document/ui/icons";

export function XlsxConditional({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    query = editor.currentState,
    current = query.conditionalFormats;
  const signature = useMemo(() => JSON.stringify(current), [current]);
  const [source, setSource] = useState(signature);
  const writing = useRef(false);
  const panel = useRef<HTMLElement>(null);
  const [focusAfterEdit, setFocusAfterEdit] = useState<HTMLElement>();
  useLayoutEffect(() => {
    if (!focusAfterEdit || disabled) return;
    setFocusAfterEdit(undefined);
    const root = panel.current?.getRootNode();
    if (
      (root instanceof ShadowRoot || root instanceof Document) &&
      (!root.activeElement || root.activeElement === document.body)
    ) {
      const target =
        focusAfterEdit.isConnected && !focusAfterEdit.matches(":disabled")
          ? focusAfterEdit
          : panel.current?.querySelector("select");
      target?.focus({ preventScroll: true });
    }
  }, [disabled, focusAfterEdit]);
  const lastInput = useRef<HTMLInputElement>(null);
  const [feedback, setFeedback] = useState("");
  const [priority, setPriority] = useState<number | null>(null);
  // The active query lists the selected A1 ranges in selection order.
  const selectedRanges = query.statistics.range.replaceAll(",", " ");
  const [ranges, setRanges] = useState(selectedRanges);
  const fresh = (): XlsxConditionalFormat => ({
    kind: "cellIs",
    operator: "greaterThan",
    formula1: "0",
    formula2: "",
    stopIfTrue: false,
    format: { fill: "fff2cc" },
  });
  const [rule, setRule] = useState<XlsxConditionalFormat>(fresh);
  const kinds: Record<XlsxConditionalFormat["kind"], string> = {
    cellIs: t.conditionalValue,
    expression: t.conditionalFormula,
    colorScale: t.conditionalColorScale,
    dataBar: t.conditionalDataBar,
    iconSet: t.conditionalIconSet,
    top10: t.conditionalRank,
    aboveAverage: t.conditionalAverage,
    duplicateValues: t.conditionalDuplicates,
    uniqueValues: t.conditionalUnique,
    containsBlanks: t.conditionalBlanks,
    notContainsBlanks: t.conditionalNonblanks,
    containsErrors: t.conditionalErrors,
    notContainsErrors: t.conditionalNonerrors,
    containsText: t.conditionalContains,
    notContainsText: t.conditionalNotContains,
    beginsWith: t.conditionalBegins,
    endsWith: t.conditionalEnds,
    timePeriod: t.conditionalDate,
  };
  const selected = current.rules.find((r) => r.priority === priority);
  const reason = current.readOnlyReason || selected?.readOnlyReason || "";
  const setFormat = <K extends keyof XlsxCellFormat>(
    key: K,
    value: XlsxCellFormat[K],
  ) =>
    setRule((old) => {
      const format = { ...old.format };
      if (value === undefined) delete format[key];
      else format[key] = value;
      return { ...old, format };
    });
  const operators = [
    t.validationBetween,
    t.validationNotBetween,
    t.validationEqual,
    t.validationNotEqual,
    t.validationLess,
    t.validationLessEqual,
    t.validationGreater,
    t.validationGreaterEqual,
  ];
  const pair =
    rule.kind === "cellIs" && ["between", "notBetween"].includes(rule.operator);
  const load = (
    item: (typeof current.rules)[number] | undefined,
    source: string,
  ) => {
    setSource(source);
    setPriority(item?.priority ?? null);
    setRanges(item?.ranges ?? selectedRanges);
    setRule(item?.rule ?? fresh());
    setFeedback("");
  };
  if (!writing.current && source !== signature) load(undefined, signature);
  const choose = (value: string) =>
    load(
      current.rules.find((r) => r.priority === Number(value)),
      signature,
    );
  const write = (
    change: XlsxSheetEdit,
    didEdit: (updated: typeof current) => void,
  ) =>
    controller.run(async () => {
      if (writing.current) return;
      const origin = panel.current?.querySelector<HTMLElement>(":focus");
      writing.current = true;
      try {
        await editor.objects.editSheet(change, query.sheet, {
          focusGrid: false,
        });
        didEdit(editor.currentState.conditionalFormats);
      } finally {
        writing.current = false;
        if (origin) setFocusAfterEdit(origin);
      }
    });
  const apply = (settings: XlsxConditionalFormat | null, target = priority) =>
    write(
      {
        action: "conditionalRule",
        ranges: target === null && settings === null ? selectedRanges : ranges,
        priority: target,
        rule: settings,
        sourceRevision: query.revision,
      },
      (updated) => {
        const item =
          settings === null
            ? undefined
            : target === null
              ? updated.rules.at(-1)
              : updated.rules.find((r) => r.priority === target);
        load(item, JSON.stringify(updated));
      },
    );
  return (
    <section
      ref={panel}
      aria-label={t.conditionalFormatting}
      onMouseDown={preserveGridDraft}
    >
      <fieldset disabled={disabled}>
        <EditorPanelHeading as="legend">
          <Icon name="magic-wand" />
          {t.conditionalFormatting}
        </EditorPanelHeading>
        <label>
          {t.conditionalRules}
          <select
            aria-label={t.conditionalRules}
            value={priority ?? ""}
            onChange={(e) => choose(e.currentTarget.value)}
          >
            <option value="">{t.conditionalNew}</option>
            {current.rules.map((r) => (
              <option key={r.priority} value={r.priority}>
                {r.priority}: {r.ranges} —{" "}
                {r.rule.kind === "cellIs" || r.rule.kind === "expression"
                  ? r.rule.formula1
                  : kinds[r.rule.kind]}
              </option>
            ))}
          </select>
        </label>
        <button type="button" onClick={() => choose("")}>
          <Icon name="plus" />
          {t.conditionalNew}
        </button>
        {reason && <p role="status">{xlsxMessage(state.locale, reason)}</p>}
        <form
          noValidate
          onChange={(event) => {
            lastInput.current =
              event.target instanceof HTMLInputElement ? event.target : null;
            setFeedback("");
          }}
          onSubmit={(event) => {
            event.preventDefault();
            const form = event.currentTarget;
            const field =
              lastInput.current &&
              form.contains(lastInput.current) &&
              lastInput.current.matches(":invalid")
                ? lastInput.current
                : form.querySelector<HTMLInputElement>("input:invalid");
            if (field) {
              const label =
                field.getAttribute("aria-label") ||
                field.labels?.[0]?.textContent?.trim() ||
                "";
              const why =
                field.pattern &&
                (field.validity.patternMismatch || field.validity.valueMissing)
                  ? t.conditionalHexRequired
                  : field.validity.rangeUnderflow ||
                      field.validity.rangeOverflow
                    ? t.conditionalBounds
                        .replace("{min}", field.min)
                        .replace("{max}", field.max)
                    : t.conditionalInvalidValue;
              setFeedback(`${label} · ${why}`);
              field.focus();
              return;
            }
            if (!reason) apply(rule);
          }}
        >
          <fieldset disabled={!!reason}>
            <label>
              {t.conditionalRanges}
              <input
                required
                aria-label={t.conditionalRanges}
                value={ranges}
                onChange={(e) => setRanges(e.currentTarget.value)}
              />
            </label>
            <label>
              {t.conditionalKind}
              <select
                aria-label={t.conditionalKind}
                value={rule.kind}
                onChange={(e) => {
                  const kind = e.currentTarget.value;
                  if (kind === "iconSet") {
                    setRule({
                      kind,
                      operator: "",
                      formula1: "",
                      formula2: "",
                      stopIfTrue: false,
                      format: {},
                      icons: initialConditionalIcons(),
                    });
                    return;
                  }
                  if (
                    kind === "top10" ||
                    kind === "aboveAverage" ||
                    kind === "duplicateValues" ||
                    kind === "uniqueValues" ||
                    kind === "containsBlanks" ||
                    kind === "notContainsBlanks" ||
                    kind === "containsErrors" ||
                    kind === "notContainsErrors" ||
                    kind === "containsText" ||
                    kind === "notContainsText" ||
                    kind === "beginsWith" ||
                    kind === "endsWith" ||
                    kind === "timePeriod"
                  ) {
                    setRule({
                      kind,
                      operator: "",
                      formula1: "",
                      formula2: "",
                      stopIfTrue: rule.stopIfTrue,
                      format:
                        rule.kind === "colorScale" ||
                        rule.kind === "dataBar" ||
                        rule.kind === "iconSet"
                          ? { fill: "fff2cc" }
                          : rule.format,
                      ...(kind === "top10"
                        ? { rank: { rank: 10, percent: false, bottom: false } }
                        : kind === "aboveAverage"
                          ? {
                              average: { above: true, equal: false, stdDev: 0 },
                            }
                          : kind === "containsText" ||
                              kind === "notContainsText" ||
                              kind === "beginsWith" ||
                              kind === "endsWith"
                            ? { text: rule.text ?? "" }
                            : kind === "timePeriod"
                              ? { timePeriod: "today" }
                              : {}),
                    });
                    return;
                  }
                  setRule(
                    kind === "colorScale" || kind === "dataBar"
                      ? {
                          kind,
                          operator: "",
                          formula1: "",
                          formula2: "",
                          stopIfTrue: false,
                          format: {},
                          ...(kind === "colorScale"
                            ? { stops: scaleStops() }
                            : {
                                bar: {
                                  minimum: { kind: "min", value: "" },
                                  maximum: { kind: "max", value: "" },
                                  color: "638ec6",
                                  showValue: true,
                                  minLength: 10,
                                  maxLength: 90,
                                },
                              }),
                        }
                      : {
                          kind:
                            e.currentTarget.value === "expression"
                              ? "expression"
                              : "cellIs",
                          operator:
                            e.currentTarget.value === "expression"
                              ? ""
                              : "greaterThan",
                          formula1: rule.formula1 || "0",
                          formula2: "",
                          stopIfTrue: rule.stopIfTrue,
                          format:
                            rule.kind === "colorScale" ||
                            rule.kind === "dataBar" ||
                            rule.kind === "iconSet"
                              ? { fill: "fff2cc" }
                              : rule.format,
                        },
                  );
                }}
              >
                {Object.entries(kinds).map(([kind, label]) => (
                  <option key={kind} value={kind}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
            {rule.kind === "iconSet" ? (
              <ConditionalIconFields
                rule={rule}
                update={setRule}
                locale={state.locale}
              />
            ) : rule.kind === "colorScale" || rule.kind === "dataBar" ? (
              <VisualRuleFields
                rule={rule}
                update={setRule}
                locale={state.locale}
              />
            ) : (
              <>
                {rule.kind === "timePeriod" && (
                  <label>
                    {t.conditionalPeriod}
                    <select
                      aria-label={t.conditionalPeriod}
                      value={rule.timePeriod}
                      onChange={(e) => {
                        const period = conditionalDatePeriods.find(
                          (period) => period === e.currentTarget.value,
                        );
                        if (period) setRule({ ...rule, timePeriod: period });
                      }}
                    >
                      {conditionalDatePeriods.map((period, index) => (
                        <option key={period} value={period}>
                          {
                            [
                              t.filterRelativeYesterday,
                              t.filterRelativeToday,
                              t.filterRelativeTomorrow,
                              t.conditionalLast7Days,
                              t.filterRelativeLastWeek,
                              t.filterRelativeThisWeek,
                              t.filterRelativeNextWeek,
                              t.filterRelativeLastMonth,
                              t.filterRelativeThisMonth,
                              t.filterRelativeNextMonth,
                            ][index]
                          }
                        </option>
                      ))}
                    </select>
                  </label>
                )}
                {rule.text !== undefined && (
                  <label>
                    {t.conditionalText}
                    <input
                      aria-label={t.conditionalText}
                      required
                      value={rule.text}
                      onChange={(e) =>
                        setRule({ ...rule, text: e.currentTarget.value })
                      }
                    />
                  </label>
                )}
                {(rule.kind === "top10" || rule.kind === "aboveAverage") && (
                  <ConditionalStatisticsFields
                    rule={rule}
                    update={setRule}
                    locale={state.locale}
                  />
                )}
                {rule.kind === "cellIs" && (
                  <label>
                    {t.validationOperator}
                    <select
                      aria-label={t.validationOperator}
                      value={rule.operator}
                      onChange={(e) => {
                        const operator = validationOperators.find(
                          (o) => o === e.currentTarget.value,
                        );
                        if (operator)
                          setRule((old) => ({
                            ...old,
                            operator,
                            formula2: ["between", "notBetween"].includes(
                              operator,
                            )
                              ? old.formula2 || "10"
                              : "",
                          }));
                      }}
                    >
                      {validationOperators.map((o, i) => (
                        <option key={o} value={o}>
                          {operators[i]}
                        </option>
                      ))}
                    </select>
                  </label>
                )}
                {(rule.kind === "cellIs" || rule.kind === "expression") && (
                  <label>
                    {t.validationFormula1}
                    <input
                      required
                      aria-label={t.validationFormula1}
                      value={rule.formula1}
                      onChange={(e) =>
                        setRule({ ...rule, formula1: e.currentTarget.value })
                      }
                    />
                  </label>
                )}
                {pair && (
                  <label>
                    {t.validationFormula2}
                    <input
                      required
                      aria-label={t.validationFormula2}
                      value={rule.formula2}
                      onChange={(e) =>
                        setRule({
                          ...rule,
                          formula2: e.currentTarget.value,
                        })
                      }
                    />
                  </label>
                )}
                <label>
                  <input
                    type="checkbox"
                    checked={rule.stopIfTrue}
                    onChange={(e) =>
                      setRule({
                        ...rule,
                        stopIfTrue: e.currentTarget.checked,
                      })
                    }
                  />
                  {t.conditionalStop}
                </label>
                {(
                  [
                    ["color", t.textColor],
                    ["fill", t.cellFill],
                  ] as const
                ).map(([key, label]) => (
                  <label key={key}>
                    {label}
                    <input
                      aria-label={t.conditionalFormatting + ": " + label}
                      value={rule.format[key] ?? ""}
                      pattern="[0-9A-Fa-f]{6}"
                      onChange={(e) =>
                        setFormat(key, e.currentTarget.value || undefined)
                      }
                    />
                  </label>
                ))}
                <label>
                  <input
                    type="checkbox"
                    checked={rule.format.fill === ""}
                    onChange={(e) =>
                      setFormat(
                        "fill",
                        e.currentTarget.checked ? "" : undefined,
                      )
                    }
                  />
                  {t.noCellFill}
                </label>
                {(
                  [
                    ["bold", t.bold],
                    ["italic", t.italic],
                    ["wrap", t.wrap],
                  ] as const
                ).map(([key, label]) => (
                  <label key={key}>
                    {label}
                    <select
                      aria-label={t.conditionalFormatting + ": " + label}
                      value={
                        rule.format[key] === undefined
                          ? ""
                          : String(rule.format[key])
                      }
                      onChange={(e) =>
                        setFormat(
                          key,
                          e.currentTarget.value === ""
                            ? undefined
                            : e.currentTarget.value === "true",
                        )
                      }
                    >
                      <option value="">{t.keepStyleProperty}</option>
                      <option value="true">{t.styleOn}</option>
                      <option value="false">{t.styleOff}</option>
                    </select>
                  </label>
                ))}
                <label>
                  {t.fontSize}
                  <input
                    aria-label={t.conditionalFormatting + ": " + t.fontSize}
                    type="number"
                    min="1"
                    max="409"
                    step="any"
                    value={rule.format.size ?? ""}
                    onChange={(e) =>
                      setFormat(
                        "size",
                        e.currentTarget.value === ""
                          ? undefined
                          : e.currentTarget.valueAsNumber,
                      )
                    }
                  />
                </label>
                <label>
                  {t.cellNumberFormat}
                  <select
                    aria-label={
                      t.conditionalFormatting + ": " + t.cellNumberFormat
                    }
                    value={rule.format.numberFormat ?? ""}
                    onChange={(e) =>
                      setFormat(
                        "numberFormat",
                        e.currentTarget.value || undefined,
                      )
                    }
                  >
                    <option value="">{t.keepStyleProperty}</option>
                    {rule.format.numberFormat &&
                      !xlsxNumberFormats.some(
                        (code) => code === rule.format.numberFormat,
                      ) && (
                        <option value={rule.format.numberFormat}>
                          {rule.format.numberFormat}
                        </option>
                      )}
                    {xlsxNumberFormats.map((f) => (
                      <option key={f} value={f}>
                        {f}
                      </option>
                    ))}
                  </select>
                </label>
              </>
            )}
            {feedback && <p role="alert">{feedback}</p>}
            <button type="submit">
              <Icon name="check" />
              {t.conditionalApply}
            </button>
            <button
              type="button"
              disabled={priority === null}
              onClick={() => apply(null)}
            >
              <Icon name="trash" />
              {t.conditionalDelete}
            </button>
            <button type="button" onClick={() => load(selected, signature)}>
              {t.conditionalDiscard}
            </button>
          </fieldset>
        </form>
        <button
          type="button"
          disabled={!!current.readOnlyReason}
          onClick={() => apply(null, null)}
        >
          <Icon name="eraser" />
          {t.conditionalClear}
        </button>
        {[
          [-1, t.conditionalUp],
          [1, t.conditionalDown],
        ].map(([step, label]) => {
          const position =
            current.rules.findIndex((r) => r.priority === priority) +
            Number(step);
          return (
            <button
              key={String(step)}
              type="button"
              disabled={
                !!reason ||
                priority === null ||
                position < 0 ||
                position >= current.rules.length
              }
              onClick={() => {
                if (priority !== null)
                  write(
                    {
                      action: "conditionalPriority",
                      priority,
                      position,
                      sourceRevision: query.revision,
                    },
                    (updated) => {
                      setSource(JSON.stringify(updated));
                      setPriority(updated.rules[position]?.priority ?? null);
                      setFeedback("");
                    },
                  );
              }}
            >
              {label}
            </button>
          );
        })}
      </fieldset>
    </section>
  );
}
