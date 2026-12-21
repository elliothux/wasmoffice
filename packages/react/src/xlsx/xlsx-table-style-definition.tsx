import { editorFontProfile } from "@wasmoffice/ui/types";
import { useEffect, useState } from "react";
import { xlsxTableStyleStripeSize } from "@wasmoffice/wasm/engine-source";
import {
  xlsxTableStyleRegions,
  xlsxBorderStyles,
  type XlsxTableStyleElement,
  type XlsxCellBorder,
} from "@wasmoffice/xlsx/web";
import type { PanelProps } from "./panels.js";
import { messages } from "@wasmoffice/ui/messages";
import { XlsxFormatFields } from "./xlsx-format-fields.js";
import { tableStyleLabel } from "./xlsx-table-style-label.js";
import { xlsxMessage } from "./xlsx-message.js";
import { tableStyleNames } from "./xlsx-table-style.js";
import { Icon } from "@wasmoffice/ui/icons";

export function XlsxTableStyleDefinitions(props: PanelProps) {
  const [original, setOriginal] = useState<string | null>(null),
    [name, setName] = useState(""),
    [elements, setElements] = useState<XlsxTableStyleElement[]>([]),
    [kind, setKind] = useState<XlsxTableStyleElement["kind"]>("wholeTable"),
    [replacement, setReplacement] = useState<string | null>(null);
  const query =
    props.file.format === "xlsx" ? props.file.editor.currentState : null;
  const selected = query?.tableStyles.find((style) => style.name === original);
  const actual = JSON.stringify(selected);
  useEffect(() => {
    if (selected) {
      setName(selected.name);
      setElements(selected.elements);
    } else if (original !== null) {
      setOriginal(null);
      setName("");
      setElements([]);
    }
  }, [actual, original]);
  if (props.file.format !== "xlsx" || !query) return null;
  const editor = props.file.editor,
    t = messages(props.state.locale),
    element = elements.find((element) => element.kind === kind);
  const protectedSheet = query.sheets.find(
    (sheet) => sheet.id === query.sheet,
  )?.protected;
  const reason =
    selected?.readOnlyReason ||
    query.sheetRenameReason ||
    query.readOnlyReason ||
    (protectedSheet ? "Worksheet is protected" : "");
  const disabled = props.disabled || !!reason;
  const choose = (name: string) => {
    const choice = query.tableStyles.find((style) => style.name === name);
    setOriginal(choice?.name ?? null);
    setName(choice?.name ?? "");
    setElements(choice?.elements ?? []);
    setReplacement(null);
  };
  const update = (next: XlsxTableStyleElement) =>
    setElements(
      elements.map((element) => (element.kind === kind ? next : element)),
    );
  const styles = [
    ...tableStyleNames
      .filter(
        (name) =>
          !query.tableStyles.some(
            (style) => style.name.toUpperCase() === name.toUpperCase(),
          ),
      )
      .map((name) => ({
        name,
        label: tableStyleLabel(name, props.state.locale),
      })),
    ...query.tableStyles
      .filter((style) => !style.readOnlyReason && style.name !== original)
      .map(({ name }) => ({ name, label: name })),
  ];
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="table-cells" />
        {t.tableStyleDefinition}
      </legend>
      {reason && <p role="status">{xlsxMessage(props.state.locale, reason)}</p>}
      <label>
        {t.tableChoice}
        <select
          aria-label={t.tableStyleDefinition + ": " + t.tableChoice}
          value={original ?? ""}
          onChange={(event) => choose(event.currentTarget.value)}
        >
          <option value="">{t.newTableStyle}</option>
          {query.tableStyles.map((style) => (
            <option
              key={style.name}
              value={style.name}
              disabled={!!style.readOnlyReason}
            >
              {style.name}
              {style.readOnlyReason
                ? ` (${xlsxMessage(props.state.locale, style.readOnlyReason)})`
                : ""}
            </option>
          ))}
        </select>
      </label>
      <button type="button" onClick={() => choose("")}>
        <Icon name="plus" />
        {t.newTableStyle}
      </button>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          props.controller.run(async () => {
            await editor.objects.editSheet({
              action: "tableStyleDefinition",
              original,
              name,
              elements,
            });
            setOriginal(name);
          });
        }}
      >
        <label>
          {t.tableStyleName}
          <input
            aria-label={t.tableStyleDefinition + ": " + t.tableStyleName}
            required
            maxLength={255}
            value={name}
            onChange={(event) => setName(event.currentTarget.value)}
          />
        </label>
        <label>
          {t.tableStyleRegion}
          <select
            aria-label={t.tableStyleRegion}
            value={kind}
            onChange={(event) =>
              setKind(
                event.currentTarget.value as XlsxTableStyleElement["kind"],
              )
            }
          >
            {xlsxTableStyleRegions.map((kind) => (
              <option key={kind} value={kind}>
                {t[`tableRegion_${kind}`]}
              </option>
            ))}
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={!!element}
            onChange={(event) =>
              setElements(
                event.currentTarget.checked
                  ? [
                      ...elements,
                      {
                        kind,
                        size: 1,
                        format: {},
                        vertical: null,
                        horizontal: null,
                      },
                    ]
                  : elements.filter((element) => element.kind !== kind),
              )
            }
          />
          {t.includeTableRegion}
        </label>
        <fieldset disabled={!element}>
          {element && (
            <>
              {kind.endsWith("Stripe") && (
                <label>
                  {t.tableStripeSize}
                  <input
                    type="number"
                    required
                    min={1}
                    max={xlsxTableStyleStripeSize}
                    step={1}
                    value={Number.isFinite(element.size) ? element.size : ""}
                    onChange={(event) =>
                      update({
                        ...element,
                        size: event.currentTarget.valueAsNumber,
                      })
                    }
                  />
                </label>
              )}
              <XlsxFormatFields
                format={element.format}
                onChange={(format) => update({ ...element, format })}
                state={props.state}
                families={Object.keys(
                  editorFontProfile(props.controller),
                ).filter((key) => !key.includes("|"))}
                prefix={t.tableStyleDefinition + ": "}
              />
              {(["vertical", "horizontal"] as const).map((side) => (
                <fieldset key={side}>
                  <legend>
                    {side === "vertical"
                      ? t.tableInnerVertical
                      : t.tableInnerHorizontal}
                  </legend>
                  <label>
                    {t.cellBorderStyle}
                    <select
                      aria-label={
                        (side === "vertical"
                          ? t.tableInnerVertical
                          : t.tableInnerHorizontal) +
                        ": " +
                        t.cellBorderStyle
                      }
                      value={element[side]?.style ?? ""}
                      onChange={(event) =>
                        update({
                          ...element,
                          [side]:
                            event.currentTarget.value === ""
                              ? null
                              : {
                                  style: event.currentTarget
                                    .value as XlsxCellBorder["style"],
                                  color: element[side]?.color ?? "000000",
                                },
                        })
                      }
                    >
                      <option value="">{t.keepStyleProperty}</option>
                      {xlsxBorderStyles.map((style) => (
                        <option key={style} value={style}>
                          {style}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label>
                    {t.textColor}
                    <input
                      aria-label={
                        (side === "vertical"
                          ? t.tableInnerVertical
                          : t.tableInnerHorizontal) +
                        ": " +
                        t.textColor
                      }
                      disabled={!element[side]}
                      pattern="[0-9A-Fa-f]{6}"
                      value={element[side]?.color ?? "000000"}
                      onChange={(event) =>
                        update({
                          ...element,
                          [side]: {
                            style: element[side]?.style ?? "thin",
                            color: event.currentTarget.value,
                          },
                        })
                      }
                    />
                  </label>
                </fieldset>
              ))}
            </>
          )}
        </fieldset>
        <button type="submit">
          <Icon name="save" />
          {t.saveTableStyle}
        </button>
      </form>
      <p>{t.deleteTableStyleHelp}</p>
      <label>
        {t.replacementTableStyle}
        <select
          aria-label={t.replacementTableStyle}
          value={replacement ?? ""}
          onChange={(event) =>
            setReplacement(event.currentTarget.value || null)
          }
        >
          <option value="">{t.tableStyleNone}</option>
          {styles.map(({ name, label }) => (
            <option key={name} value={name}>
              {label}
            </option>
          ))}
        </select>
      </label>
      <button
        type="button"
        disabled={!original}
        onClick={() => {
          if (original)
            props.controller.run(async () => {
              await editor.objects.editSheet({
                action: "deleteTableStyle",
                name: original,
                replacement,
              });
              choose("");
            });
        }}
      >
        <Icon name="trash" />
        {t.deleteTableStyle}
      </button>
    </fieldset>
  );
}
