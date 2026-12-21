import { useState } from "react";
import {
  xlsxFormulaSourceUnits,
  xlsxPivotValueNameUnits,
} from "@wasmoffice/wasm/engine-source";
import type { XlsxPivotCalculatedField } from "@wasmoffice/xlsx/core";

export function XlsxCalculatedPivotFields({
  fields,
  disabled,
  locale,
  save,
}: {
  fields: readonly XlsxPivotCalculatedField[];
  disabled: boolean;
  locale: string;
  save(name: string, formula: string): void;
}) {
  const [name, setName] = useState("");
  const [formula, setFormula] = useState("");
  const zh = locale === "zh-CN";
  return (
    <fieldset disabled={disabled}>
      <legend>{zh ? "计算字段" : "Calculated fields"}</legend>
      {fields.length > 0 && (
        <label>
          {zh ? "现有字段" : "Existing field"}
          <select
            value={fields.some((field) => field.name === name) ? name : ""}
            onChange={(event) => {
              const field = fields.find(
                (item) => item.name === event.currentTarget.value,
              );
              setName(field?.name ?? "");
              setFormula(field?.formula ?? "");
            }}
          >
            <option value="">{zh ? "新字段" : "New field"}</option>
            {fields.map((field) => (
              <option key={field.field} value={field.name}>
                {field.name}
              </option>
            ))}
          </select>
        </label>
      )}
      <label>
        {zh ? "字段名称" : "Field name"}
        <input
          maxLength={xlsxPivotValueNameUnits}
          value={name}
          onChange={(event) => setName(event.target.value)}
        />
      </label>
      <label>
        {zh ? "字段公式" : "Field formula"}
        <input
          maxLength={xlsxFormulaSourceUnits}
          value={formula}
          onChange={(event) => setFormula(event.target.value)}
        />
      </label>
      <button
        type="button"
        disabled={!name.trim() || !formula.trim()}
        onClick={() => save(name, formula)}
      >
        {zh ? "保存计算字段" : "Save calculated field"}
      </button>
    </fieldset>
  );
}
