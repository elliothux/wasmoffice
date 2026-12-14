import { useEffect, useRef, useState } from "react";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { XlsxGoalSeekResult } from "../web/xlsx.js";
import type { EditorController, UiSnapshot } from "./context.js";

interface WhatIfProps {
  editor: SpreadsheetEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}

function blocked(editor: SpreadsheetEditor, disabled: boolean): boolean {
  const snapshot = editor.getSnapshot();
  return (
    disabled ||
    snapshot.composition ||
    snapshot.dragging ||
    snapshot.paused ||
    snapshot.recoveryNeeded ||
    !!editor.currentState.readOnlyReason
  );
}

export function XlsxGoalSeek({
  editor,
  controller,
  state,
  disabled,
}: WhatIfProps) {
  const zh = state.locale === "zh-CN";
  const [targetCell, setTargetCell] = useState(
    editor.currentState.selection.anchor,
  );
  const [targetValue, setTargetValue] = useState("");
  const [variableCell, setVariableCell] = useState("");
  const [result, setResult] = useState<XlsxGoalSeekResult>();
  const active = useRef<AbortController>(null);
  const [pending, setPending] = useState(false);
  const [cancelled, setCancelled] = useState(false);
  const unavailable = blocked(editor, disabled) || pending;
  useEffect(() => () => active.current?.abort(), []);
  const desired = Number(targetValue);
  const valid =
    !!targetCell.trim() &&
    !!variableCell.trim() &&
    !!targetValue.trim() &&
    Number.isFinite(desired);
  return (
    <fieldset>
      <legend>{zh ? "单变量求解" : "Goal Seek"}</legend>
      <label>
        {zh ? "公式单元格" : "Set cell"}
        <input
          disabled={unavailable}
          value={targetCell}
          onChange={(event) => setTargetCell(event.currentTarget.value)}
        />
      </label>
      <label>
        {zh ? "目标值" : "To value"}
        <input
          disabled={unavailable}
          type="number"
          step="any"
          value={targetValue}
          onChange={(event) => setTargetValue(event.currentTarget.value)}
        />
      </label>
      <label>
        {zh ? "可变单元格" : "By changing cell"}
        <input
          disabled={unavailable}
          value={variableCell}
          onChange={(event) => setVariableCell(event.currentTarget.value)}
        />
      </label>
      <button
        type="button"
        disabled={!valid || unavailable}
        onClick={() => {
          if (active.current) return;
          const request = new AbortController();
          active.current = request;
          setPending(true);
          setResult(undefined);
          setCancelled(false);
          controller.run(async () => {
            try {
              setResult(
                await editor.data.goalSeek(
                  {
                    targetCell: targetCell.trim(),
                    targetValue: desired,
                    variableCell: variableCell.trim(),
                  },
                  request.signal,
                ),
              );
            } catch (error) {
              if (!(
                error instanceof DOMException && error.name === "AbortError"
              ))
                throw error;
              setCancelled(true);
            } finally {
              active.current = null;
              setPending(false);
            }
          });
        }}
      >
        {zh ? "求解" : "Solve"}
      </button>
      {pending && (
        <button type="button" onClick={() => active.current?.abort()}>
          {zh ? "取消求解" : "Cancel Goal Seek"}
        </button>
      )}
      {cancelled && (
        <output role="status">
          {zh ? "求解已取消" : "Goal Seek cancelled"}
        </output>
      )}
      {result &&
        result.query.contentRevision ===
          editor.currentState.contentRevision && (
          <output role="status">
            {zh
              ? `解为 ${result.solution}，公式值为 ${result.reached}`
              : `Solution ${result.solution}, formula value ${result.reached}`}
          </output>
        )}
    </fieldset>
  );
}

export function XlsxIteration({
  editor,
  controller,
  state,
  disabled,
}: WhatIfProps) {
  const zh = state.locale === "zh-CN";
  const saved = editor.currentState.iteration;
  const [iterate, setIterate] = useState(saved.iterate);
  const [count, setCount] = useState(String(saved.maxIterations));
  const [delta, setDelta] = useState(String(saved.maxChange));
  const maxIterations = Number(count);
  const maxChange = Number(delta);
  const valid =
    Number.isInteger(maxIterations) &&
    maxIterations >= 1 &&
    maxIterations <= 1000 &&
    Number.isFinite(maxChange) &&
    maxChange > 0;
  const changed =
    iterate !== saved.iterate ||
    maxIterations !== saved.maxIterations ||
    maxChange !== saved.maxChange;
  return (
    <fieldset disabled={blocked(editor, disabled)}>
      <legend>{zh ? "迭代计算" : "Iterative calculation"}</legend>
      <label>
        <input
          type="checkbox"
          checked={iterate}
          onChange={(event) => setIterate(event.currentTarget.checked)}
        />
        {zh ? "启用迭代计算" : "Enable iterative calculation"}
      </label>
      <label>
        {zh ? "最大迭代次数" : "Maximum iterations"}
        <input
          type="number"
          min={1}
          max={1000}
          step={1}
          value={count}
          onChange={(event) => setCount(event.currentTarget.value)}
        />
      </label>
      <label>
        {zh ? "最大变化量" : "Maximum change"}
        <input
          type="number"
          step="any"
          value={delta}
          onChange={(event) => setDelta(event.currentTarget.value)}
        />
      </label>
      <button
        type="button"
        disabled={!valid || !changed}
        onClick={() => {
          controller.run(() =>
            editor.data.setIteration({ iterate, maxIterations, maxChange }),
          );
        }}
      >
        {zh ? "应用计算设置" : "Apply calculation settings"}
      </button>
    </fieldset>
  );
}
