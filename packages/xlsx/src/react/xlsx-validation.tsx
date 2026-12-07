import { EditorPanelHeading } from "@open-document/ui/panel-heading";
import { useTargetDraftState } from "@open-document/ui/target-draft";
import { hasMultipleAreas, singleRangeHelp } from "./xlsx-selection.js";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  validationKinds,
  validationOperators,
  type XlsxDataValidation,
} from "../web/xlsx.js";
import {
  preserveGridDraft,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@open-document/ui/messages";
import {
  xlsxValidationFormulaUnits,
  xlsxValidationMessageUnits,
  xlsxValidationTitleUnits,
} from "@open-document/wasm/engine-source";
import { Icon } from "@open-document/ui/icons";
import { xlsxMessage } from "./xlsx-message.js";

export function XlsxValidation({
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
    current = query.dataValidation;
  const multi = hasMultipleAreas(query.selection);
  const [rule, setRule] = useTargetDraftState<XlsxDataValidation>(
    "",
    current.rule ?? {
      kind: "whole",
      operator: "between",
      formula1: "1",
      formula2: "10",
      allowBlank: true,
      showErrorMessage: true,
      errorStyle: "stop",
      errorTitle: "",
      error: "",
      showInputMessage: false,
      promptTitle: "",
      prompt: "",
      showDropDown: false,
    },
  );
  const kinds = [
    t.validationAny,
    t.validationWhole,
    t.validationDecimal,
    t.validationDate,
    t.validationTime,
    t.validationLength,
    t.validationList,
    t.validationCustom,
  ];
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
  return (
    <section aria-label={t.dataValidation} onMouseDown={preserveGridDraft}>
      {current.promptVisible && current.rule && (
        <p role="status">
          {current.rule.promptTitle} {current.rule.prompt}
        </p>
      )}
      {current.rule?.kind === "list" && !current.rule.showDropDown && (
        <label>
          {t.validationChoices}
          <select
            aria-label={t.validationChoices}
            value=""
            disabled={
              multi ||
              disabled ||
              !!current.optionsReason ||
              !current.options.length
            }
            onChange={(event) => {
              const index = Number(event.currentTarget.value);
              if (Number.isInteger(index) && index >= 0)
                controller.run(() =>
                  editor.objects.editSheet({
                    action: "validationValue",
                    index,
                    sourceRevision: query.revision,
                  }),
                );
            }}
          >
            <option value="">{t.choose}</option>
            {current.options.map((value, index) => (
              <option key={index} value={index}>
                {value || t.validationBlank}
              </option>
            ))}
          </select>
        </label>
      )}
      {current.optionsReason && current.rule?.kind === "list" && (
        <p>{xlsxMessage(state.locale, current.optionsReason)}</p>
      )}
      <form
        onSubmit={(event) => {
          event.preventDefault();
          if (hasMultipleAreas(editor.currentState.selection)) return;
          controller.run(() =>
            editor.objects.editSheet({
              action: "validation",
              range: query.selection.address,
              rule,
            }),
          );
        }}
      >
        <fieldset disabled={multi || disabled || !!current.readOnlyReason}>
          <EditorPanelHeading as="legend">
            <Icon name="list-checks" />
            {t.dataValidation}
          </EditorPanelHeading>
          {multi && <p>{singleRangeHelp(state.locale)}</p>}
          {current.mixed && <p>{t.mixed}</p>}
          <label>
            {t.validationKind}
            <select
              aria-label={t.validationKind}
              value={rule.kind}
              onChange={(event) => {
                const kind = validationKinds.find(
                  (k) => k === event.currentTarget.value,
                );
                if (kind) setRule({ ...rule, kind });
              }}
            >
              {validationKinds.map((kind, index) => (
                <option key={kind} value={kind}>
                  {kinds[index]}
                </option>
              ))}
            </select>
          </label>
          <label>
            {t.validationOperator}
            <select
              aria-label={t.validationOperator}
              value={rule.operator}
              disabled={["none", "list", "custom"].includes(rule.kind)}
              onChange={(event) => {
                const operator = validationOperators.find(
                  (o) => o === event.currentTarget.value,
                );
                if (operator) setRule({ ...rule, operator });
              }}
            >
              {validationOperators.map((value, index) => (
                <option key={value} value={value}>
                  {operators[index]}
                </option>
              ))}
            </select>
          </label>
          {(["formula1", "formula2"] as const).map((key, index) => (
            <label key={key}>
              {index ? t.validationFormula2 : t.validationFormula1}
              <input
                value={rule[key]}
                maxLength={xlsxValidationFormulaUnits}
                disabled={
                  rule.kind === "none" ||
                  (index === 1 &&
                    (["list", "custom"].includes(rule.kind) ||
                      !["between", "notBetween"].includes(rule.operator)))
                }
                onChange={(event) =>
                  setRule({ ...rule, [key]: event.currentTarget.value })
                }
              />
            </label>
          ))}
          {(
            [
              ["allowBlank", t.validationAllowBlank],
              ["showErrorMessage", t.validationShowError],
              ["showInputMessage", t.validationShowPrompt],
              ["showDropDown", t.validationHideList],
            ] as const
          ).map(([key, label]) => (
            <label key={key}>
              <input
                type="checkbox"
                checked={rule[key]}
                onChange={(event) =>
                  setRule({ ...rule, [key]: event.currentTarget.checked })
                }
              />
              {label}
            </label>
          ))}
          <label>
            {t.validationErrorStyle}
            <select
              aria-label={t.validationErrorStyle}
              value={rule.errorStyle}
              onChange={(event) => {
                const errorStyle = event.currentTarget.value;
                if (
                  errorStyle === "stop" ||
                  errorStyle === "warning" ||
                  errorStyle === "information"
                )
                  setRule({ ...rule, errorStyle });
              }}
            >
              <option value="stop">{t.validationStop}</option>
              <option value="warning">{t.validationWarning}</option>
              <option value="information">{t.validationInformation}</option>
            </select>
          </label>
          {(
            [
              ["errorTitle", t.validationErrorTitle],
              ["error", t.validationError],
              ["promptTitle", t.validationPromptTitle],
              ["prompt", t.validationPrompt],
            ] as const
          ).map(([key, label]) => (
            <label key={key}>
              {label}
              <input
                maxLength={
                  key.endsWith("Title")
                    ? xlsxValidationTitleUnits
                    : xlsxValidationMessageUnits
                }
                value={rule[key]}
                onChange={(event) =>
                  setRule({ ...rule, [key]: event.currentTarget.value })
                }
              />
            </label>
          ))}
          <button type="submit">
            {t.apply} {t.dataValidation}
          </button>
          <button
            type="button"
            onClick={() =>
              controller.run(() =>
                editor.objects.editSheet({
                  action: "validation",
                  range: query.selection.address,
                  rule: null,
                }),
              )
            }
          >
            <Icon name="eraser" />
            {t.clearValidation}
          </button>
        </fieldset>
      </form>
      {current.readOnlyReason && (
        <p>{xlsxMessage(state.locale, current.readOnlyReason)}</p>
      )}
    </section>
  );
}
