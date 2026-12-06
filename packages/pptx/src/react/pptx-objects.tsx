import { PptxHyperlinkForm } from "./pptx-hyperlink.js";
import { pptxReason } from "../web/presentation-messages.js";
import { PptxConnectors } from "./pptx-connectors.js";
import {
  pptxTableCellCount,
  pptxTableColumnCount,
  pptxTableRowCount,
  pptxTextFrameUnits,
} from "@open-document/wasm/engine-source";
import { PptxShapeOptions } from "./pptx-shape-options.js";
import { PptxDiagram } from "./pptx-diagram.js";
import { WordArt } from "@open-document/ui/word-art";
import { PptxMedia } from "./pptx-media.js";
import { useState } from "react";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxObjectEdit } from "../web/pptx.js";
import { pptxInsertKinds } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { PptxPaint } from "./pptx-paint.js";
import { PptxCharts } from "./pptx-chart.js";
import { PptxMath } from "./pptx-math.js";
import { PlaceholderType, PptxPlaceholder } from "./pptx-placeholder.js";
import type { PptxPlaceholderType } from "../web/pptx.js";
import { PptxShapeAdjustments } from "./pptx-shape-adjustments.js";
import { PptxTextFrame } from "./pptx-text-frame.js";
import { PptxPicture, ImageInsetsForm, InsertPicture } from "./pptx-picture.js";
import { PptxFormat, PptxParagraph } from "./pptx-format.js";
import {
  PptxCells,
  PptxSplitCell,
  PptxTableSize,
  PptxTableStyle,
} from "./pptx-cells.js";
import { Icon } from "@open-document/ui/icons";

type Insert = Extract<PptxObjectEdit, { action: "insert" }>;

export function PptxObjects({
  controller,
  state,
  editor,
  disabled,
  task,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
  task: "insert" | "object";
}) {
  const t = messages(state.locale);
  const [draft, setDraft] = useState<Insert>({
    action: "insert",
    kind: "text",
    x: 72,
    y: 72,
    width: 240,
    height: 96,
    text: "",
  });
  const validGeometry = [draft.x, draft.y, draft.width, draft.height].every(
    Number.isFinite,
  );
  const query = editor.getSnapshot().data;
  const [placeholderType, setPlaceholderType] =
    useState<PptxPlaceholderType>("body");
  const selectedRows = query.table
    ? query.table.lastRow - query.table.firstRow + 1
    : 0;
  const selectedColumns = query.table
    ? query.table.lastColumn - query.table.firstColumn + 1
    : 0;
  const [rows, setRows] = useState("2");
  const [columns, setColumns] = useState("2");
  const selected = query.objects.find(
    (object) => object.id === query.selection.object,
  );
  const objectMode = query.selection.mode === "object";
  const selectedObjects = query.objects.filter((object) =>
    query.selection.objects.includes(object.id),
  );
  const sameParent = selectedObjects.every(
    (object) => object.parent === selected?.parent,
  );
  const hyperlink = objectMode ? selected?.hyperlink : query.textHyperlink;
  const duplicationReason = query.objects.find(
    (object) =>
      query.selection.objects.includes(object.id) && object.duplicateReason,
  )?.duplicateReason;
  const deletionReason = query.objects.find(
    (object) =>
      query.selection.objects.includes(object.id) && object.deleteReason,
  )?.deleteReason;
  const shapeTypeReason = query.objects.find(
    (object) =>
      query.selection.objects.includes(object.id) && object.shapeTypeReason,
  )?.shapeTypeReason;
  return (
    <section aria-label={task === "insert" ? t.insertObject : t.objectTools}>
      {task === "insert" && (
        <>
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(() =>
                editor.editObjects({
                  ...draft,
                  text: draft.kind === "line" ? "" : draft.text,
                }),
              );
            }}
          >
            <fieldset disabled={disabled || !!query.readOnlyReason}>
              <legend>
                <Icon name="shapes" />
                {t.insertObject}
              </legend>
              <label>
                {t.objectKind}
                <select
                  value={draft.kind}
                  onChange={(event) => {
                    const kind = pptxInsertKinds.find(
                      (kind) => kind === event.currentTarget.value,
                    );
                    if (kind) setDraft({ ...draft, kind });
                  }}
                >
                  <PptxShapeOptions t={t} />
                </select>
              </label>
              {(
                [
                  ["x", t.objectX],
                  ["y", t.objectY],
                  ["width", t.objectWidth],
                  ["height", t.objectHeight],
                ] as const
              ).map(([key, label]) => (
                <label key={key}>
                  {label}
                  <input
                    type="number"
                    step="any"
                    required
                    value={Number.isFinite(draft[key]) ? draft[key] : ""}
                    min={
                      key === "x" || key === "y"
                        ? -14400
                        : draft.kind === "line"
                          ? 0
                          : 0.1
                    }
                    max={14400}
                    onChange={(event) =>
                      setDraft({
                        ...draft,
                        [key]: event.currentTarget.valueAsNumber,
                      })
                    }
                  />
                </label>
              ))}
              <label>
                {t.objectText}
                <textarea
                  value={draft.text}
                  maxLength={pptxTextFrameUnits}
                  disabled={draft.kind === "line"}
                  onChange={(event) =>
                    setDraft({ ...draft, text: event.currentTarget.value })
                  }
                />
              </label>
              <button type="submit">
                <Icon name="plus" />
                {t.insertObject}
              </button>
              <button
                type="button"
                disabled={
                  !objectMode ||
                  !query.selection.objects.length ||
                  !!shapeTypeReason ||
                  draft.kind === "text" ||
                  draft.kind === "line"
                }
                title={pptxReason(state.locale, shapeTypeReason)}
                onClick={() =>
                  controller.run(() =>
                    draft.kind === "text" || draft.kind === "line"
                      ? Promise.resolve()
                      : editor.editObjects({
                          action: "shapeType",
                          preset: draft.kind,
                        }),
                  )
                }
              >
                <Icon name="shapes" />
                {t.changeShape}
              </button>
              {query.editView.kind !== "slide" && (
                <>
                  <PlaceholderType
                    value={placeholderType}
                    onChange={setPlaceholderType}
                    state={state}
                  />
                  <button
                    type="button"
                    disabled={
                      !validGeometry || !!query.editView.operations.rename
                    }
                    onClick={() =>
                      controller.run(() =>
                        editor.editObjects({
                          action: "insertPlaceholder",
                          type: placeholderType,
                          x: draft.x,
                          y: draft.y,
                          width: draft.width,
                          height: draft.height,
                          text: draft.text,
                        }),
                      )
                    }
                  >
                    <Icon name="plus" />
                    {t.pptxInsertPlaceholder}
                  </button>
                </>
              )}
            </fieldset>
          </form>
          <WordArt
            controller={controller}
            state={state}
            disabled={disabled || !!query.readOnlyReason}
            apply={async (preset, text) => {
              await editor.editObjects({
                action: "insertWordArt",
                preset,
                text,
              });
              editor.focus();
            }}
          />
          <PptxDiagram
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled || !validGeometry}
            box={{
              x: draft.x,
              y: draft.y,
              width: draft.width,
              height: draft.height,
            }}
          />
          <form
            onSubmit={(event) => {
              event.preventDefault();
              controller.run(() =>
                editor.editObjects({
                  action: "insertTable",
                  rows: Number(rows),
                  columns: Number(columns),
                  x: draft.x,
                  y: draft.y,
                  width: draft.width,
                  height: draft.height,
                }),
              );
            }}
          >
            <fieldset disabled={disabled || !!query.readOnlyReason}>
              <legend>
                <Icon name="table-plus" />
                {t.insertTable}
              </legend>
              <label>
                {t.tableRows}
                <input
                  type="number"
                  min={1}
                  max={pptxTableRowCount}
                  step={1}
                  required
                  value={rows}
                  onChange={(event) => setRows(event.currentTarget.value)}
                />
              </label>
              <label>
                {t.tableColumns}
                <input
                  type="number"
                  min={1}
                  max={pptxTableColumnCount}
                  step={1}
                  required
                  value={columns}
                  onChange={(event) => setColumns(event.currentTarget.value)}
                />
              </label>
              <button
                type="submit"
                disabled={
                  !validGeometry ||
                  !Number.isInteger(Number(rows)) ||
                  !Number.isInteger(Number(columns)) ||
                  Number(rows) * Number(columns) > pptxTableCellCount
                }
              >
                <Icon name="plus" />
                {t.insertTable}
              </button>
              {objectMode &&
                query.selection.objects.length === 1 &&
                selected?.placeholder.value &&
                ["tbl", "obj"].includes(selected.placeholder.value.type) && (
                  <button
                    type="button"
                    disabled={
                      !!selected.tableFillReason ||
                      !Number.isInteger(Number(rows)) ||
                      !Number.isInteger(Number(columns)) ||
                      Number(rows) * Number(columns) > pptxTableCellCount
                    }
                    title={pptxReason(state.locale, selected.tableFillReason)}
                    onClick={() =>
                      controller.run(() =>
                        editor.editObjects({
                          action: "fillTable",
                          rows: Number(rows),
                          columns: Number(columns),
                        }),
                      )
                    }
                  >
                    <Icon name="plus" />
                    {t.fillTablePlaceholder}
                  </button>
                )}
            </fieldset>
          </form>
        </>
      )}
      {task === "object" && selected && (
        <PptxPlaceholder
          key={`placeholder:${selected.id}:${JSON.stringify(selected.placeholder.value)}`}
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled}
        />
      )}
      {task === "object" && (
        <>
          {query.table && (
            <fieldset disabled={disabled || !!query.readOnlyReason}>
              <legend>
                <Icon name="table-cells" />
                {t.tableProperties}
              </legend>
              <p>
                {t.address}: {query.table.row + 1}, {query.table.column + 1} (
                {query.table.rows} × {query.table.columns})
                {(selectedRows > 1 || selectedColumns > 1) &&
                  `: ${query.table.firstRow + 1}, ${query.table.firstColumn + 1} – ${query.table.lastRow + 1}, ${query.table.lastColumn + 1}`}
              </p>
              {(
                [
                  ["insertRowBefore", t.rowBefore],
                  ["insertRowAfter", t.rowAfter],
                  ["deleteRow", t.deleteRow],
                  [
                    "insertColumnBefore",
                    query.table.rtl ? t.columnAfter : t.columnBefore,
                  ],
                  [
                    "insertColumnAfter",
                    query.table.rtl ? t.columnBefore : t.columnAfter,
                  ],
                  ["deleteColumn", t.deleteColumn],
                  ["merge", t.mergeCells],
                  ["unmerge", t.unmerge],
                ] as const
              ).map(([operation, label]) => (
                <button
                  key={operation}
                  type="button"
                  disabled={!!query.table!.operations[operation]}
                  title={pptxReason(
                    state.locale,
                    query.table!.operations[operation],
                  )}
                  onMouseDown={(event) => event.preventDefault()}
                  onClick={() =>
                    controller.run(() =>
                      editor.editObjects({
                        action: "tableStructure",
                        operation,
                      }),
                    )
                  }
                >
                  {label}
                </button>
              ))}
              {query.table.reason && (
                <p>{pptxReason(state.locale, query.table.reason)}</p>
              )}
              <PptxTableSize
                key={JSON.stringify([
                  state.document?.documentId,
                  query.slide,
                  query.table.object,
                  query.table.firstRow,
                  query.table.lastRow,
                  query.table.firstColumn,
                  query.table.lastColumn,
                ])}
                table={query.table}
                revision={query.revision}
                controller={controller}
                state={state}
                editor={editor}
              />
              <PptxSplitCell
                key={`${query.table.object}:${query.table.row}:${query.table.column}`}
                controller={controller}
                state={state}
                editor={editor}
                disabled={disabled}
              />
            </fieldset>
          )}
          {query.table && (
            <PptxTableStyle
              key={JSON.stringify([
                state.document?.documentId,
                query.editView.kind,
                query.editView.slide,
                query.slide,
                query.table.object,
              ])}
              query={query.table.style}
              controller={controller}
              state={state}
              editor={editor}
              disabled={disabled || !!query.readOnlyReason}
            />
          )}
          {query.table && (
            <PptxCells
              key={JSON.stringify([
                query.selection.mode,
                query.table.firstRow,
                query.table.lastRow,
                query.table.firstColumn,
                query.table.lastColumn,
                { ...query.table.format, borderDash: undefined },
              ])}
              controller={controller}
              state={state}
              editor={editor}
              disabled={disabled}
            />
          )}
        </>
      )}
      {task === "insert" && (
        <InsertPicture
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled || !!query.readOnlyReason || !validGeometry}
          box={draft}
        />
      )}
      {(task === "insert" || selected?.media) && (
        <PptxMedia
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled}
          validGeometry={validGeometry}
          box={{
            x: draft.x,
            y: draft.y,
            width: draft.width,
            height: draft.height,
          }}
        />
      )}
      {task === "object" && selected && (
        <>
          {(selectedObjects.some((object) => object.kind === "image") ||
            !selected.picture.replaceReason) && (
            <PptxPicture
              key={JSON.stringify(query.selection)}
              controller={controller}
              state={state}
              editor={editor}
              disabled={disabled || !!query.readOnlyReason}
            />
          )}
          {(selected.kind === "image" || !!selected.appearance.imageFill) && (
            <ImageInsetsForm
              key={`image-insets:${state.document?.documentId}:${query.selection.objects.join(",")}`}
              controller={controller}
              state={state}
              values={selected.imageInsets}
              reason={
                query.objects.find(
                  (object) =>
                    query.selection.objects.includes(object.id) &&
                    object.imageInsetsReason,
                )?.imageInsetsReason ?? ""
              }
              disabled={disabled || !objectMode || !!query.readOnlyReason}
              onApply={(insets) =>
                editor.editObjects({ action: "imageInsets", insets })
              }
            />
          )}
          <button
            type="button"
            disabled={
              disabled ||
              !objectMode ||
              !selected ||
              !sameParent ||
              !!duplicationReason
            }
            title={pptxReason(state.locale, duplicationReason)}
            onClick={() =>
              controller.run(() =>
                editor.editObjects({ action: "duplicate", dx: 18, dy: 18 }),
              )
            }
          >
            <Icon name="copy" />
            {t.duplicateObject}
          </button>
          <button
            type="button"
            disabled={
              disabled ||
              query.selection.mode !== "object" ||
              !selected ||
              !sameParent ||
              !!deletionReason
            }
            title={pptxReason(state.locale, deletionReason)}
            onClick={() =>
              controller.run(() => editor.editObjects({ action: "delete" }))
            }
          >
            <Icon name="trash" />
            {t.deleteObject}
          </button>
          {selected?.deleteReason && (
            <p>{pptxReason(state.locale, selected.deleteReason)}</p>
          )}
          {selected?.duplicateReason &&
            selected.duplicateReason !== selected.deleteReason && (
              <p>{pptxReason(state.locale, selected.duplicateReason)}</p>
            )}
          <PptxConnectors
            key={`connector:${selected?.id}:${JSON.stringify(selected?.connector)}`}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
            insert={false}
          />
          <PptxShapeAdjustments
            key={JSON.stringify([state.document?.documentId, query.selection])}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
          />
          <PptxHyperlinkForm
            key={`link:${state.document?.documentId}:${query.selection.object}:${JSON.stringify([hyperlink?.value ?? null, !objectMode && query.textHyperlink.mixed])}`}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
          />
          <PptxPaint
            key={JSON.stringify([
              query.selection,
              selectedObjects.map(
                ({
                  appearance: {
                    fillOpacity: _fill,
                    strokeOpacity: _stroke,
                    imageFillMode: _mode,
                    dash: _dash,
                    dashPattern: _dashPattern,
                    dashReason: _dashReason,
                    ...paint
                  },
                }) => paint,
              ),
            ])}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
          />
        </>
      )}
      {task === "insert" && (
        <PptxConnectors
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled}
          insert
        />
      )}
      {(task === "insert" || selected?.chart) && (
        <PptxCharts
          key={`chart:${query.revision}:${query.selection.object}`}
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled}
        />
      )}
      {(task === "insert" || (selected && !selected.textReadOnlyReason)) && (
        <PptxMath
          key={`math:${query.revision}:${query.selection.object}`}
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled}
        />
      )}
      {task === "object" && selected && !selected.textReadOnlyReason && (
        <>
          <PptxFormat
            key={`${state.document?.documentId}:${query.selection.objects.join(",")}`}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
          />
          <PptxParagraph
            key={`paragraph:${state.document?.documentId}:${query.selection.objects.join(",")}`}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
          />
          <PptxTextFrame
            key={JSON.stringify([
              state.document?.documentId,
              query.editView.kind,
              query.editView.slide,
              [...query.selection.objects].sort(),
            ])}
            controller={controller}
            state={state}
            editor={editor}
            selectedObjects={selectedObjects}
            revision={query.revision}
            disabled={disabled}
          />
        </>
      )}
    </section>
  );
}
