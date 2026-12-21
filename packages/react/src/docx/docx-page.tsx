import type { DocumentPageSettings } from "@wasmoffice/docx/web";
import { DocxPageSetupForm } from "./docx-page-setup-form.js";
import { DocxRunning } from "./docx-running.js";
import { DocxBodyField } from "./docx-body-field.js";
import { DocxCaption } from "./docx-caption.js";
import { DocxNotes } from "./docx-notes.js";
import { DocxNoteNumbering } from "./docx-note-numbering.js";
import { DocxCover } from "./docx-cover.js";
import { DocxWatermark } from "./docx-watermark.js";
import { useEffect, useState } from "react";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type {
  DocxPageNumbering,
  DocxColumns,
  DocxSectionBreak,
} from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import {
  docxNumberingStartMax,
  docxPageColumnCount,
} from "@wasmoffice/wasm/engine-source";
import { DocxPageBordersForm } from "./docx-page-borders.js";
import { listFormats } from "@wasmoffice/docx/web";
import { Icon } from "@wasmoffice/ui/icons";

function sameSettings(left: unknown, right: unknown): boolean {
  return JSON.stringify(left) === JSON.stringify(right);
}

export function DocxPage({
  controller,
  state,
  editor,
  disabled,
  task = "layout",
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
  task?: "layout" | "running" | "notes";
}) {
  const t = messages(state.locale);
  const [loaded, setLoaded] = useState<{
    section: number;
    value: DocumentPageSettings;
  }>();
  const [section, setSection] = useState(0);
  const [sectionBreak, setSectionBreak] =
    useState<DocxSectionBreak>("nextPage");
  const [numbering, setNumbering] = useState<DocxPageNumbering>({
    start: null,
    format: "decimal",
  });
  const [background, setBackground] = useState<{
    value: string;
    source: DocumentPageSettings;
  }>();
  const [columns, setColumns] = useState<DocxColumns>({
    count: 1,
    gap: 36,
    separator: false,
    custom: [],
  });
  const { revision } = state.document ?? {};
  const requestedSection = task === "running" ? 0 : section;
  const settings =
    loaded?.value.revision === revision && loaded?.section === requestedSection
      ? loaded.value
      : undefined;
  const staleBackground =
    background !== undefined &&
    (background.source.revision !== revision ||
      background.source.documentId !== state.document?.documentId);
  const color =
    (!staleBackground && background?.value) ||
    `#${settings?.background.color ?? "ffffff"}`;

  useEffect(() => {
    if (settings || revision === undefined) return;
    let activeRead = true;
    const current = () =>
      activeRead && editor.getSnapshot().revision === revision;
    void (async () => {
      try {
        let index = requestedSection;
        // History can remove the selected section. Resolve the count first.
        let value = await editor.pages.pageSetup(
          loaded?.value.revision === revision ? index : 0,
        );
        if (!current() || value.revision !== revision) return;
        index = Math.min(index, Math.max(0, value.sectionCount - 1));
        if (index && loaded?.value.revision !== revision) {
          value = await editor.pages.pageSetup(index);
          if (!current() || value.revision !== revision) return;
        }
        if (task !== "running") {
          const previous = loaded?.section === index ? loaded.value : undefined;
          // Keep work in other forms when their committed values did not change.
          if (!previous || !sameSettings(previous.numbering, value.numbering))
            setNumbering(
              value.numbering.value ?? { start: null, format: "decimal" },
            );
          if (!previous || !sameSettings(previous.columns, value.columns))
            setColumns(
              value.columns.value ?? {
                count: 1,
                gap: 36,
                separator: false,
                custom: [],
              },
            );
          if (index !== requestedSection) setSection(index);
        } else {
          setSection((selected) =>
            Math.min(selected, Math.max(0, value.sectionCount - 1)),
          );
        }
        setLoaded({ section: index, value });
      } catch (error) {
        if (current()) controller.report(error);
      }
    })();
    return () => {
      activeRead = false;
    };
  }, [controller, editor, loaded, requestedSection, revision, settings, task]);

  const fullWidth = settings?.columns.availableWidth ?? 468;
  const lastColumnWidth =
    Math.round(
      (fullWidth -
        columns.custom
          .slice(0, -1)
          .reduce((sum, column) => sum + column.width + column.gap, 0)) *
        20,
    ) / 20;
  const customColumns = (count: number) =>
    Array.from(
      { length: count },
      (_, index) =>
        columns.custom[index] ?? {
          width: Math.max(
            12,
            Math.floor(((fullWidth - columns.gap * (count - 1)) * 20) / count) /
              20,
          ),
          gap: columns.gap,
        },
    );
  const sectionChooser = loaded && loaded.value.sectionCount > 1 && (
    <label>
      {t.pageSection}
      <select
        aria-label={t.pageSection}
        value={section}
        disabled={disabled}
        onChange={(event) => setSection(Number(event.currentTarget.value))}
      >
        {Array.from({ length: loaded.value.sectionCount }, (_, index) => (
          <option key={index} value={index}>
            {t.pageSectionLabel} {index + 1}
          </option>
        ))}
      </select>
    </label>
  );
  if (task !== "layout")
    return (
      <section
        aria-label={task === "running" ? t.headerFooterTab : t.noteNumbering}
      >
        {sectionChooser}
        {task === "running" ? (
          <DocxRunning
            section={settings ? section : undefined}
            controller={controller}
            state={state}
            editor={editor}
            disabled={disabled}
          />
        ) : (
          <>
            <DocxCaption
              controller={controller}
              state={state}
              editor={editor}
              disabled={disabled}
            />
            <DocxNotes
              controller={controller}
              state={state}
              editor={editor}
              disabled={disabled}
            />
            <DocxNoteNumbering
              key={`note-numbering:${section}`}
              section={section}
              controller={controller}
              state={state}
              editor={editor}
              disabled={disabled}
            />
          </>
        )}
      </section>
    );
  return (
    <section aria-label={t.pageSetup}>
      <h3>
        <Icon name="ruler" />
        {t.pageSetup}
      </h3>
      {sectionChooser}
      {settings?.reason && <p>{settings.reason}</p>}
      {loaded?.section === section && loaded.value.page && (
        <DocxPageSetupForm
          key={`page-setup:${section}`}
          settings={loaded.value}
          page={loaded.value.page}
          current={!!settings}
          disabled={disabled}
          t={t}
          editor={editor}
          controller={controller}
        />
      )}
      <label>
        {t.sectionBreakType}
        <select
          aria-label={t.sectionBreakType}
          disabled={disabled}
          value={sectionBreak}
          onChange={(event) => {
            const value = event.currentTarget.value;
            setSectionBreak(
              value === "oddPage" ||
                value === "evenPage" ||
                value === "continuous"
                ? value
                : "nextPage",
            );
          }}
        >
          <option value="nextPage">{t.sectionBreakNext}</option>
          <option value="continuous">{t.sectionBreakContinuous}</option>
          <option value="oddPage">{t.sectionBreakOdd}</option>
          <option value="evenPage">{t.sectionBreakEven}</option>
        </select>
      </label>
      <button
        type="button"
        disabled={disabled || !editor.getSnapshot().data.selection}
        onClick={() =>
          controller.run(() => editor.pages.insertSectionBreak(sectionBreak))
        }
      >
        <Icon name="plus" />
        {t.insertSectionBreak}
      </button>
      <button
        type="button"
        disabled={disabled || !editor.getSnapshot().data.selection}
        onClick={() =>
          controller.run(() =>
            editor.pages.insertBodyPageField({ field: "PAGE" }),
          )
        }
      >
        <Icon name="plus" />
        {t.insertBodyPageNumber}
      </button>
      <button
        type="button"
        disabled={disabled || !editor.getSnapshot().data.selection}
        onClick={() =>
          controller.run(() =>
            editor.pages.insertBodyPageField({ field: "NUMPAGES" }),
          )
        }
      >
        <Icon name="plus" />
        {t.insertBodyPageCount}
      </button>
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() => editor.pages.updateBodyPageFields())
        }
      >
        <Icon name="refresh" />
        {t.updateBodyPageFields}
      </button>
      <DocxBodyField
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
      />
      <DocxCover
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
      />
      <DocxWatermark
        key={`watermark:${section}`}
        section={section}
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
      />
      {settings && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(() =>
              editor.pages.setPageColumns(section, {
                ...columns,
                custom: columns.custom.map((column, index) =>
                  index === columns.custom.length - 1
                    ? { ...column, width: lastColumnWidth }
                    : column,
                ),
              }),
            );
          }}
        >
          <fieldset
            disabled={
              disabled ||
              !!settings.columns.reason ||
              settings.page?.section !== section
            }
          >
            <legend>
              <Icon name="columns-2" />
              {t.pageColumns}
            </legend>
            <label>
              {t.columnCount}
              <input
                type="number"
                min={1}
                max={docxPageColumnCount}
                step={1}
                required
                value={Number.isFinite(columns.count) ? columns.count : ""}
                onChange={(event) => {
                  const count = event.currentTarget.valueAsNumber;
                  setColumns({
                    ...columns,
                    count,
                    custom:
                      columns.custom.length &&
                      Number.isInteger(count) &&
                      count >= 1 &&
                      count <= docxPageColumnCount
                        ? customColumns(count)
                        : columns.custom,
                  });
                }}
              />
            </label>
            <label>
              <input
                type="checkbox"
                checked={columns.custom.length === 0}
                onChange={(event) =>
                  setColumns({
                    ...columns,
                    custom: event.currentTarget.checked
                      ? []
                      : customColumns(
                          Number.isInteger(columns.count) &&
                            columns.count >= 1 &&
                            columns.count <= docxPageColumnCount
                            ? columns.count
                            : 2,
                        ),
                  })
                }
              />
              {t.equalColumnWidths}
            </label>
            <label>
              {t.columnGap}
              <input
                type="number"
                min={0}
                max={14400}
                step={0.05}
                required
                disabled={columns.custom.length > 0}
                value={Number.isFinite(columns.gap) ? columns.gap : ""}
                onChange={(event) =>
                  setColumns({
                    ...columns,
                    gap: event.currentTarget.valueAsNumber,
                  })
                }
              />
            </label>
            {columns.custom.map((column, index) => {
              const last = index === columns.custom.length - 1;
              const width = last ? lastColumnWidth : column.width;
              return (
                <fieldset key={index}>
                  <legend>
                    {t.customColumn} {index + 1}
                  </legend>
                  <label>
                    {t.customColumnWidth}
                    <input
                      type="number"
                      min={12}
                      max={14400}
                      step={0.05}
                      required
                      readOnly={last}
                      value={Number.isFinite(width) ? width : ""}
                      onChange={(event) =>
                        setColumns({
                          ...columns,
                          custom: columns.custom.map((column, i) =>
                            i === index
                              ? {
                                  ...column,
                                  width: event.currentTarget.valueAsNumber,
                                }
                              : column,
                          ),
                        })
                      }
                    />
                  </label>
                  {!last && (
                    <label>
                      {t.columnGap}
                      <input
                        type="number"
                        min={0}
                        max={14400}
                        step={0.05}
                        required
                        value={Number.isFinite(column.gap) ? column.gap : ""}
                        onChange={(event) =>
                          setColumns({
                            ...columns,
                            custom: columns.custom.map((column, i) =>
                              i === index
                                ? {
                                    ...column,
                                    gap: event.currentTarget.valueAsNumber,
                                  }
                                : column,
                            ),
                          })
                        }
                      />
                    </label>
                  )}
                  {last && <p>{t.lastColumnWidth}</p>}
                </fieldset>
              );
            })}
            <label>
              <input
                type="checkbox"
                checked={columns.separator}
                onChange={(event) =>
                  setColumns({
                    ...columns,
                    separator: event.currentTarget.checked,
                  })
                }
              />
              {t.columnSeparator}
            </label>
            <button type="submit">
              <Icon name="check" />
              {t.applyPageColumns}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(() => editor.pages.setPageColumns(section, null))
              }
            >
              <Icon name="undo" />
              {t.resetPageColumns}
            </button>
          </fieldset>
          {settings.columns.reason && <p>{settings.columns.reason}</p>}
        </form>
      )}
      {settings && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            controller.run(() =>
              editor.pages.setPageNumbering(section, numbering),
            );
          }}
        >
          <fieldset
            disabled={
              disabled ||
              !!settings.numbering.reason ||
              settings.page?.section !== section
            }
          >
            <legend>
              <Icon name="number-format" />
              {t.pageNumbering}
            </legend>
            <label>
              <input
                type="checkbox"
                checked={numbering.start !== null}
                onChange={(event) =>
                  setNumbering({
                    ...numbering,
                    start: event.currentTarget.checked ? 1 : null,
                  })
                }
              />
              {t.restartPageNumbering}
            </label>
            <label>
              {t.pageNumberStart}
              <input
                type="number"
                min={0}
                max={docxNumberingStartMax}
                step={1}
                required
                disabled={numbering.start === null}
                value={
                  numbering.start === null
                    ? 1
                    : Number.isFinite(numbering.start)
                      ? numbering.start
                      : ""
                }
                onChange={(event) =>
                  setNumbering({
                    ...numbering,
                    start: event.currentTarget.valueAsNumber,
                  })
                }
              />
            </label>
            <label>
              {t.pageNumberFormat}
              <select
                value={numbering.format}
                onChange={(event) =>
                  setNumbering({
                    ...numbering,
                    format: event.currentTarget
                      .value as DocxPageNumbering["format"],
                  })
                }
              >
                {listFormats
                  .filter((format) => format !== "bullet")
                  .map((format) => (
                    <option key={format} value={format}>
                      {t[`listFormat_${format}`]}
                    </option>
                  ))}
              </select>
            </label>
            <button type="submit">
              <Icon name="check" />
              {t.applyPageNumbering}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(() =>
                  editor.pages.setPageNumbering(section, null),
                )
              }
            >
              <Icon name="undo" />
              {t.resetPageNumbering}
            </button>
          </fieldset>
          {settings.numbering.reason && <p>{settings.numbering.reason}</p>}
        </form>
      )}
      {loaded?.section === section && (
        <DocxPageBordersForm
          key={`page-borders:${section}`}
          value={loaded.value.borders.value}
          reason={loaded.value.borders.reason}
          disabled={disabled || !settings || settings.page?.section !== section}
          state={state}
          apply={(borders) =>
            controller.run(() => editor.pages.setPageBorders(section, borders))
          }
        />
      )}
      {settings && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            if (staleBackground) return;
            controller.run(async () => {
              await editor.pages.setPageBackground(color.slice(1), settings);
              setBackground((draft) =>
                draft === background ? undefined : draft,
              );
            });
          }}
        >
          <fieldset disabled={disabled || !!settings.background.reason}>
            <legend>
              <Icon name="paint-bucket" />
              {t.pageBackground}
            </legend>
            <label>
              {t.pageBackground}
              <input
                type="color"
                value={color}
                onChange={(event) =>
                  setBackground({
                    value: event.currentTarget.value,
                    source: settings,
                  })
                }
              />
            </label>
            <button type="submit" disabled={staleBackground}>
              <Icon name="check" />
              {t.applyPageBackground}
            </button>
            <button
              type="button"
              onClick={() =>
                controller.run(async () => {
                  await editor.pages.setPageBackground(null, settings);
                  setBackground((draft) =>
                    draft === background ? undefined : draft,
                  );
                })
              }
            >
              <Icon name="undo" />
              {t.resetPageBackground}
            </button>
          </fieldset>
          {settings.background.reason && <p>{settings.background.reason}</p>}
        </form>
      )}
    </section>
  );
}
