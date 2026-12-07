import {
  columnLabel,
  hasMultipleAreas,
  singleRangeHelp,
} from "./xlsx-selection.js";
import { useLayoutEffect, useMemo, useRef, useState } from "react";
import { focusedElement } from "@wasmoffice/web-core/editor-state";
import { checkXlsxSort } from "../core/xlsx-sort.js";
import { xlsxMessage } from "./xlsx-message.js";
import {
  xlsxSortKeys,
  xlsxSortListUnits,
} from "@wasmoffice/wasm/engine-source";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import { conditionalIconSets, type XlsxSortKey } from "../web/xlsx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { selectedXlsxTable } from "./xlsx-tables.js";
import { conditionalIconLabels } from "./conditional-icons.js";
import { Icon } from "@wasmoffice/ui/icons";

export function XlsxSort({
  editor,
  controller,
  state,
  disabled,
}: {
  editor: SpreadsheetEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    query = editor.currentState;
  const multi = hasMultipleAreas(query.selection);
  const native = selectedXlsxTable(query);
  const range = native?.range ?? query.selection.range;
  const [rows, setRows] = useState(true),
    [header, setHeader] = useState(false),
    [caseSensitive, setCaseSensitive] = useState(false),
    [keys, setKeys] = useState<XlsxSortKey[]>([
      { index: range.left, descending: false },
    ]);
  const rowAxis = !!native || rows,
    low = rowAxis ? range.left : range.top,
    high = rowAxis ? range.right : range.bottom;
  const table = native?.table;
  const sortHeader = !native && header;
  const axisLabel = rowAxis ? t.sortColumn : t.sortRow;
  const fields = useMemo(() => {
    // Full-row and full-column selections can span the entire worksheet.
    if (high - low >= 256) return undefined;
    const headers = new Map<number, string>();
    if (table) {
      table.columns.forEach((column, i) => headers.set(low + i, column.name));
    } else if (sortHeader) {
      for (const cell of query.cells) {
        if (rowAxis ? cell.row === range.top : cell.column === range.left)
          headers.set(rowAxis ? cell.column : cell.row, cell.display);
      }
    }
    return Array.from({ length: high - low + 1 }, (_, i) => {
      const index = low + i,
        coordinate = rowAxis ? columnLabel(index) : String(index),
        header = headers.get(index);
      return (
        <option key={index} value={index}>
          {header ? `${coordinate} · ${header}` : coordinate}
        </option>
      );
    });
  }, [
    low,
    high,
    table,
    sortHeader,
    query.cells,
    rowAxis,
    range.top,
    range.left,
  ]);
  const address = query.selection.address;
  const sort = useMemo(() => {
    const change = {
      action: "sort" as const,
      range: address,
      rows: rowAxis,
      header: sortHeader,
      caseSensitive,
      keys,
    };
    try {
      checkXlsxSort(change);
      return { change };
    } catch (error) {
      return { reason: error instanceof Error ? error.message : String(error) };
    }
  }, [address, rowAxis, sortHeader, caseSensitive, keys]);
  const [failure, setFailure] = useState<{
    draft: typeof sort;
    reason: string;
    origin: Element | null;
  }>();
  const explanation = useRef<HTMLParagraphElement>(null);
  const dragging = useRef<number | null>(null);
  const [dropAt, setDropAt] = useState<number | null>(null);
  const addedLevel = useRef<number | undefined>(undefined);
  const showFailure =
    failure?.draft === sort &&
    failure.reason === (state.error || state.document?.error);
  useLayoutEffect(() => {
    const note = explanation.current;
    if (!note || !showFailure) return;
    const doc = note.ownerDocument;
    if (
      doc.activeElement === doc.body ||
      (failure.origin && focusedElement(note) === failure.origin)
    )
      note.focus();
  }, [failure, showFailure]);
  const update = (position: number, patch: Partial<XlsxSortKey>) =>
    setKeys((keys) =>
      keys.map((key, i) => (i === position ? { ...key, ...patch } : key)),
    );
  function moveLevel(from: number, to: number, form: HTMLFormElement | null) {
    if (
      from === to ||
      from < 0 ||
      to < 0 ||
      to >= keys.length ||
      from >= keys.length
    )
      return;
    const field = form?.elements.namedItem(`sortBy${to}`);
    if (field instanceof HTMLSelectElement) field.focus();
    setKeys((current) => {
      const ordered = current.slice();
      const [moved] = ordered.splice(from, 1);
      ordered.splice(to, 0, moved!);
      return ordered;
    });
  }
  function endDrag() {
    dragging.current = null;
    setDropAt(null);
  }
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        const { change } = sort;
        if (!change || hasMultipleAreas(editor.currentState.selection)) return;
        const origin = focusedElement(event.currentTarget);
        setFailure(undefined);
        controller.run(async () => {
          try {
            await editor.objects.editSheet(change, query.sheet);
          } catch (error) {
            setFailure({
              draft: sort,
              reason: error instanceof Error ? error.message : String(error),
              origin,
            });
            throw error;
          }
        });
      }}
    >
      <fieldset
        disabled={
          multi ||
          disabled ||
          !!query.readOnlyReason ||
          !!query.sheets.find((s) => s.id === query.sheet)?.protected
        }
      >
        <legend>
          <Icon name="list-sort" />
          {native ? t.tableSort : t.sortCells}
        </legend>
        {multi && <p>{singleRangeHelp(state.locale)}</p>}
        <p>{native ? native.table.range : query.selection.address}</p>
        {native && (
          <p>
            {native.table.name}: {t.tableSortHelp}
          </p>
        )}
        <label>
          {t.sortAxis}
          <select
            aria-label={t.sortAxis}
            value={rowAxis ? "rows" : "columns"}
            disabled={!!native}
            onChange={(event) => {
              const rows = event.currentTarget.value === "rows";
              setRows(rows);
              setKeys([
                { index: rows ? range.left : range.top, descending: false },
              ]);
            }}
          >
            <option value="rows">{t.sortRows}</option>
            <option value="columns">{t.sortColumns}</option>
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={native ? native.table.headerRow : header}
            disabled={!!native}
            onChange={(e) => setHeader(e.currentTarget.checked)}
          />
          {t.sortHeader}
        </label>
        <label>
          <input
            type="checkbox"
            checked={caseSensitive}
            onChange={(e) => setCaseSensitive(e.currentTarget.checked)}
          />
          {t.matchCase}
        </label>
        {keys.map((key, i) => (
          <div
            key={i}
            className="wasmoffice-sort-condition"
            data-drop-edge={
              dropAt === i && dragging.current !== null
                ? dragging.current < i
                  ? "bottom"
                  : "top"
                : undefined
            }
            onDragOver={(event) => {
              if (
                dragging.current === null ||
                event.currentTarget.closest("fieldset")?.disabled
              )
                return;
              event.preventDefault();
              event.dataTransfer.dropEffect = "move";
              setDropAt(dragging.current === i ? null : i);
            }}
            onDragLeave={(event) => {
              if (!(
                event.relatedTarget instanceof Node &&
                event.currentTarget.contains(event.relatedTarget)
              ))
                setDropAt((current) => (current === i ? null : current));
            }}
            onDrop={(event) => {
              const from = dragging.current;
              if (from === null) return;
              event.preventDefault();
              endDrag();
              if (!event.currentTarget.closest("fieldset")?.disabled)
                moveLevel(from, i, event.currentTarget.closest("form"));
            }}
          >
            {keys.length > 1 && (
              <span
                draggable
                aria-hidden="true"
                className="wasmoffice-sort-grip"
                title={`${t.dragSortKey} ${i + 1}`}
                onDragStart={(event) => {
                  if (event.currentTarget.closest("fieldset")?.disabled) {
                    event.preventDefault();
                    return;
                  }
                  dragging.current = i;
                  event.dataTransfer.effectAllowed = "move";
                  event.dataTransfer.setData(
                    "application/x-wasmoffice-sort-level",
                    String(i),
                  );
                }}
                onDragEnd={endDrag}
              >
                <Icon name="move" />
              </span>
            )}

            <label>
              {`${t.sortBy} ${i + 1}`}
              <select
                name={`sortBy${i}`}
                ref={(field) => {
                  if (field && addedLevel.current === i) {
                    addedLevel.current = undefined;
                    field.focus();
                  }
                }}
                aria-label={`${t.sortBy} ${i + 1}`}
                value={key.sortBy ?? "value"}
                onChange={(event) => {
                  const sortBy = event.currentTarget.value;
                  if (
                    sortBy === "value" ||
                    sortBy === "cellColor" ||
                    sortBy === "fontColor" ||
                    sortBy === "icon"
                  )
                    setKeys((keys) =>
                      keys.map((current, at) =>
                        at !== i
                          ? current
                          : sortBy === "value"
                            ? {
                                index: current.index,
                                descending: current.descending,
                                sortBy,
                                customList: [],
                              }
                            : sortBy === "icon"
                              ? {
                                  index: current.index,
                                  descending: current.descending,
                                  sortBy,
                                  iconSet: "3Arrows",
                                  iconId: 2,
                                }
                              : {
                                  index: current.index,
                                  descending: current.descending,
                                  sortBy,
                                  color: "ff0000",
                                },
                      ),
                    );
                }}
              >
                <option value="value">{t.sortValues}</option>
                <option value="cellColor">{t.sortFillColor}</option>
                <option value="fontColor">{t.sortFontColor}</option>
                <option value="icon">{t.sortIcons}</option>
              </select>
            </label>
            <label>
              {`${axisLabel} ${i + 1}`}
              {fields ? (
                <select
                  aria-label={`${axisLabel} ${i + 1}`}
                  value={key.index}
                  onChange={(event) =>
                    update(i, { index: Number(event.currentTarget.value) })
                  }
                >
                  {fields}
                </select>
              ) : (
                <input
                  aria-label={`${axisLabel} ${i + 1}`}
                  title={t.sortKey}
                  type="number"
                  min={low}
                  max={high}
                  required
                  value={key.index || ""}
                  onChange={(e) =>
                    update(i, { index: Number(e.currentTarget.value) })
                  }
                />
              )}
            </label>
            <label>
              {`${t.sortDirection} ${i + 1}`}
              <select
                aria-label={`${t.sortDirection} ${i + 1}`}
                value={key.descending ? "descending" : "ascending"}
                onChange={(e) =>
                  update(i, {
                    descending: e.currentTarget.value === "descending",
                  })
                }
              >
                <option value="ascending">
                  {(key.sortBy ?? "value") === "value"
                    ? t.sortAscending
                    : key.sortBy === "icon"
                      ? t.sortIconFirst
                      : t.sortColorFirst}
                </option>
                <option value="descending">
                  {(key.sortBy ?? "value") === "value"
                    ? t.sortDescending
                    : key.sortBy === "icon"
                      ? t.sortIconLast
                      : t.sortColorLast}
                </option>
              </select>
            </label>
            {(key.sortBy ?? "value") === "value" ? (
              <label>
                {`${t.sortCustomList} ${i + 1}`}
                <textarea
                  aria-label={`${t.sortCustomList} ${i + 1}`}
                  maxLength={xlsxSortListUnits}
                  rows={3}
                  value={key.customList?.join("\n") ?? ""}
                  onChange={(event) =>
                    update(i, {
                      customList:
                        event.currentTarget.value === ""
                          ? []
                          : event.currentTarget.value
                              .replace(/\r\n/g, "\n")
                              .split("\n"),
                    })
                  }
                />
                <span>{t.sortCustomListHelp}</span>
              </label>
            ) : key.sortBy === "icon" ? (
              <>
                <label>
                  {`${t.sortIconSet} ${i + 1}`}
                  <select
                    aria-label={`${t.sortIconSet} ${i + 1}`}
                    value={key.iconSet ?? ""}
                    onChange={(event) => {
                      const set = conditionalIconSets.find(
                        (set) => set === event.currentTarget.value,
                      );
                      setKeys((keys) =>
                        keys.map((current, at) =>
                          at !== i
                            ? current
                            : {
                                index: current.index,
                                descending: current.descending,
                                sortBy: "icon",
                                ...(set
                                  ? {
                                      iconSet: set,
                                      iconId: Math.min(
                                        current.iconId ?? 2,
                                        Number(set[0]) - 1,
                                      ),
                                    }
                                  : {}),
                              },
                        ),
                      );
                    }}
                  >
                    <option value="">{t.sortNoIcon}</option>
                    {conditionalIconSets.map((set, index) => (
                      <option key={set} value={set}>
                        {conditionalIconLabels(t)[index]}
                      </option>
                    ))}
                  </select>
                </label>
                {key.iconSet && (
                  <label>
                    {`${t.sortIconIndex} ${i + 1}`}
                    <select
                      aria-label={`${t.sortIconIndex} ${i + 1}`}
                      value={key.iconId ?? 0}
                      onChange={(event) =>
                        update(i, { iconId: Number(event.currentTarget.value) })
                      }
                    >
                      {Array.from(
                        { length: Number(key.iconSet[0]) },
                        (_, index) => (
                          <option key={index} value={index}>
                            {index + 1}
                          </option>
                        ),
                      )}
                    </select>
                  </label>
                )}
                <p>{t.sortIconHelp}</p>
              </>
            ) : (
              <>
                <label>
                  {`${t.sortColor} ${i + 1}`}
                  <input
                    aria-label={`${t.sortColor} ${i + 1}`}
                    value={key.color ?? "ff0000"}
                    maxLength={6}
                    pattern="[0-9a-fA-F]{6}"
                    required={key.sortBy === "fontColor"}
                    onChange={(event) =>
                      update(i, { color: event.currentTarget.value })
                    }
                  />
                </label>
                {key.sortBy === "cellColor" && (
                  <label>
                    <input
                      type="checkbox"
                      checked={key.color === ""}
                      onChange={(event) =>
                        update(i, {
                          color: event.currentTarget.checked ? "" : "ff0000",
                        })
                      }
                    />
                    {t.sortNoFill}
                  </label>
                )}
              </>
            )}
            {keys.length > 1 &&
              [-1, 1].map((step) => {
                const next = i + step,
                  label = step < 0 ? t.raiseSortKey : t.lowerSortKey;
                return (
                  <button
                    type="button"
                    key={step}
                    aria-label={`${label} ${i + 1}`}
                    disabled={next < 0 || next >= keys.length}
                    onClick={(event) =>
                      moveLevel(i, next, event.currentTarget.form)
                    }
                  >
                    <Icon name={step < 0 ? "chevron-up" : "chevron-down"} />
                    {label}
                  </button>
                );
              })}
            <button
              type="button"
              aria-label={`${t.removeSortKey} ${i + 1}`}
              disabled={keys.length === 1}
              onClick={(event) => {
                const next = Math.min(i, keys.length - 2);
                const field = event.currentTarget.form?.elements.namedItem(
                  `sortBy${next}`,
                );
                if (field instanceof HTMLSelectElement) field.focus();
                setKeys((keys) => keys.filter((_, position) => position !== i));
              }}
            >
              <Icon name="trash" />
              {t.removeSortKey}
            </button>
          </div>
        ))}
        <button
          type="button"
          disabled={keys.length >= xlsxSortKeys}
          onClick={() => {
            let index = low;
            while (index <= high && keys.some((key) => key.index === index))
              index++;
            addedLevel.current = keys.length;
            setKeys([
              ...keys,
              { index: index <= high ? index : low, descending: false },
            ]);
          }}
        >
          <Icon name="plus" />
          {t.addSortKey}
        </button>
        {sort.reason && (
          <p role="status">{xlsxMessage(state.locale, sort.reason)}</p>
        )}
        {showFailure && (
          <p ref={explanation} tabIndex={-1}>
            {controller.errorMessage(failure.reason)}
          </p>
        )}
        <button type="submit" disabled={!sort.change}>
          {native ? t.tableSort : t.sortCells}
        </button>
      </fieldset>
    </form>
  );
}
