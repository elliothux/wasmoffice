import { useEffect, useRef, useState } from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import type { CopiedCellFormat } from "../web/xlsx.js";
import type { PanelProps } from "./context.js";
import { hasMultipleAreas } from "./xlsx-selection.js";

function selectionSignature(editor: SpreadsheetEditor): string {
  const {
    sheet,
    selection: { range },
  } = editor.currentState;
  return `${sheet}:${range.top}:${range.left}:${range.bottom}:${range.right}`;
}

export function XlsxQuickFormatPainter({
  controller,
  state,
  file,
  disabled,
  workspace,
}: PanelProps) {
  const t = messages(state.locale);
  const { editor } = file;
  const multi = hasMultipleAreas(editor.currentState.selection);
  const active = useRef<
    { format: CopiedCellFormat; selection: string; locked: boolean } | undefined
  >(undefined);
  const pending = useRef<{ cancelled: boolean; locked: boolean } | undefined>(
    undefined,
  );
  const applying = useRef(false);
  const [mode, setMode] = useState<"off" | "once" | "locked">("off");

  function cancel() {
    if (pending.current) pending.current.cancelled = true;
    active.current = undefined;
    setMode("off");
  }

  useEffect(() => {
    const root = controller.host.shadowRoot;
    const onEscape = (event: Event) => {
      if (
        event instanceof KeyboardEvent &&
        event.key === "Escape" &&
        !event.isComposing &&
        (active.current || pending.current)
      ) {
        event.preventDefault();
        event.stopPropagation();
        cancel();
      }
    };
    root?.addEventListener("keydown", onEscape, true);
    return () => {
      root?.removeEventListener("keydown", onEscape, true);
      if (pending.current) pending.current.cancelled = true;
      active.current = undefined;
    };
  }, [controller, editor]);

  useEffect(() => {
    const paint = active.current;
    const snapshot = state.document;
    if (
      !paint ||
      applying.current ||
      state.loading ||
      !snapshot ||
      snapshot.busy ||
      snapshot.paused ||
      snapshot.composition ||
      snapshot.recoveryNeeded ||
      snapshot.closed
    )
      return;
    if (multi) {
      cancel();
      return;
    }
    const target = selectionSignature(editor);
    if (target === paint.selection) return;
    paint.selection = target;
    applying.current = true;
    if (!paint.locked) cancel();
    controller.run(async () => {
      try {
        await editor.applyFormat(paint.format);
      } finally {
        if (active.current === paint)
          paint.selection = selectionSignature(editor);
        applying.current = false;
      }
    });
  }, [controller, editor, multi, state]);

  const label =
    workspace?.task === "format" ? t.quickFormatPainter : t.formatPainter;

  return (
    <button
      type="button"
      className="wasmoffice-icon-command"
      aria-label={label}
      title={label}
      aria-keyshortcuts="Shift+Enter"
      onMouseDown={(event) => {
        if (event.button === 0) event.preventDefault();
      }}
      onKeyDown={(event) => {
        if (event.key !== "Enter" || !event.shiftKey) return;
        event.preventDefault();
        if (!active.current && !pending.current) event.currentTarget.click();
        if (pending.current) pending.current.locked = true;
        if (active.current) {
          active.current.locked = true;
          setMode("locked");
        }
      }}
      aria-pressed={mode !== "off"}
      disabled={
        !active.current &&
        !pending.current &&
        (multi || disabled || !!editor.currentState.formatting.readOnlyReason)
      }
      onClick={(event) => {
        if (event.detail >= 2) {
          if (pending.current) pending.current.locked = true;
          if (active.current) {
            active.current.locked = true;
            setMode("locked");
          }
          return;
        }
        if (active.current || pending.current) {
          cancel();
          return;
        }
        const request = { cancelled: false, locked: false };
        pending.current = request;
        controller.run(async () => {
          try {
            const format = await editor.captureFormat();
            if (request.cancelled) return;
            active.current = {
              format,
              selection: selectionSignature(editor),
              locked: request.locked,
            };
            setMode(request.locked ? "locked" : "once");
            editor.focus();
          } finally {
            if (pending.current === request) pending.current = undefined;
          }
        });
      }}
    >
      <Icon name="format-painter" />
    </button>
  );
}

export function XlsxHomeQuickControls(props: PanelProps) {
  const { controller, state, file, disabled, workspace } = props;
  const t = messages(state.locale);
  const { editor } = file;
  const query = editor.currentState;
  const format = query.formatting;
  const unavailable = disabled || !!format.readOnlyReason;
  const merging = query.merging;
  const mergeTarget =
    merging.ranges.length > 1
      ? { ranges: merging.ranges }
      : { range: merging.range };
  const discardCount = merging.discarded + merging.discardedNotes;
  const mergeDisabled =
    disabled ||
    (merging.merged ? !!merging.unmergeReason : !!merging.mergeReason);

  return (
    <div className="wasmoffice-xlsx-quick-controls">
      <XlsxQuickFormatPainter {...props} />
      {(
        [
          ["top", t.alignTop, "align-vertical-top"],
          ["center", t.alignMiddle, "align-vertical-center"],
          ["bottom", t.alignBottom, "align-vertical-bottom"],
        ] as const
      ).map(([vertical, label, icon]) => (
        <button
          key={vertical}
          type="button"
          className="wasmoffice-icon-command"
          aria-label={label}
          title={label}
          aria-pressed={
            format.vertical === null ? "mixed" : format.vertical === vertical
          }
          disabled={unavailable}
          onClick={() => controller.run(() => editor.formatCells({ vertical }))}
        >
          <Icon name={icon} />
        </button>
      ))}
      <button
        type="button"
        className="wasmoffice-icon-command"
        aria-label={t.wrap}
        title={t.wrap}
        aria-pressed={format.wrap === null ? "mixed" : format.wrap === true}
        disabled={unavailable}
        onClick={() =>
          controller.run(() =>
            editor.formatCells({ wrap: format.wrap !== true }),
          )
        }
      >
        <Icon name="wrap-text" />
      </button>
      <button
        type="button"
        className="wasmoffice-icon-command"
        aria-label={t.toggleMergeCells}
        title={t.toggleMergeCells}
        aria-pressed={merging.merged}
        disabled={mergeDisabled}
        onClick={() => {
          if (merging.merged) {
            controller.run(() =>
              editor.objects.editSheet({ action: "unmerge", ...mergeTarget }),
            );
            return;
          }
          if (discardCount > 0) {
            workspace?.showTask("format");
            return;
          }
          controller.run(() =>
            editor.objects.editSheet({
              action: "merge",
              ...mergeTarget,
              discard: false,
            }),
          );
        }}
      >
        <Icon name="table-cells" />
      </button>
      <button
        type="button"
        className="wasmoffice-icon-command wasmoffice-xlsx-format-badge"
        aria-label={t.percentFormat}
        title={t.percentFormat}
        aria-pressed={format.numberFormat === "0%"}
        disabled={unavailable}
        onClick={() =>
          controller.run(() =>
            editor.formatCells({
              numberFormat: format.numberFormat === "0%" ? "General" : "0%",
            }),
          )
        }
      >
        %
      </button>
      <button
        type="button"
        className="wasmoffice-icon-command wasmoffice-xlsx-format-badge"
        aria-label={t.currencyFormat}
        title={t.currencyFormat}
        aria-pressed={format.numberFormat === "$#,##0.00"}
        disabled={unavailable}
        onClick={() =>
          controller.run(() =>
            editor.formatCells({
              numberFormat:
                format.numberFormat === "$#,##0.00" ? "General" : "$#,##0.00",
            }),
          )
        }
      >
        $
      </button>
    </div>
  );
}

export function XlsxInsertQuickCommands({
  controller,
  state,
  file,
  disabled,
  workspace,
  children,
}: PanelProps & { children: React.ReactNode }) {
  const t = messages(state.locale);
  const { editor } = file;
  const query = editor.currentState;
  const range = query.selection.range;
  const multi = hasMultipleAreas(query.selection);
  const hasChartRange =
    !multi && range.bottom > range.top && range.right > range.left;
  const canEdit = !disabled && !query.dimensions.readOnlyReason;

  return (
    <>
      <Group label={t.insertTabLabel}>
        {children}
        <Command
          label={t.quickInsertPicture}
          icon="image"
          disabled={disabled}
          action={() => workspace?.showTask("objects")}
        />
        <Command
          label={t.quickInsertShape}
          icon="shapes"
          disabled={!canEdit}
          action={() =>
            controller.run(() =>
              editor.objects.insertShape("rect", 120, 64, ""),
            )
          }
        />
        <Command
          label={t.quickInsertChart}
          icon="chart"
          disabled={disabled}
          action={() => {
            if (hasChartRange && canEdit) {
              controller.run(() =>
                editor.objects.insertChartRange(
                  query.selection.address,
                  "column",
                  "",
                  320,
                  200,
                ),
              );
            } else workspace?.showTask("objects");
          }}
        />
        <Command
          label={t.quickInsertLink}
          icon="link-plus"
          disabled={disabled}
          action={() => workspace?.showTask("objects")}
        />
        <Command
          label={t.quickInsertComment}
          icon="comment-count"
          disabled={disabled}
          action={() => workspace?.showTask("review")}
        />
      </Group>
    </>
  );
}

export function XlsxDataQuickCommands({
  controller,
  state,
  file,
  disabled,
  workspace,
  children,
}: PanelProps & { children: React.ReactNode }) {
  const t = messages(state.locale);
  const { editor } = file;
  const query = editor.currentState;
  const range = query.selection.range;
  const multi = hasMultipleAreas(query.selection);
  const multiRow = !multi && range.bottom > range.top;
  const filterActive = !!query.filter.range;
  const filterBlocked = disabled || !!query.filter.reason;

  const quickSort = (descending: boolean) => {
    if (!multiRow) {
      workspace?.showTask("sort");
      return;
    }
    controller.run(() =>
      editor.objects.editSheet({
        action: "sort",
        range: query.selection.address,
        rows: true,
        header: false,
        caseSensitive: false,
        keys: [{ index: range.left, descending }],
      }),
    );
  };

  return (
    <>
      <Group label={t.sortCells}>
        <Command
          label={t.sortAZ}
          icon="list-sort"
          disabled={disabled || multi}
          action={() => quickSort(false)}
        />
        <Command
          label={t.sortZA}
          icon="list-sort"
          disabled={disabled || multi}
          action={() => quickSort(true)}
        />
        <Command
          label={t.toggleAutoFilter}
          icon="filter"
          pressed={filterActive}
          disabled={filterBlocked || (!filterActive && multi)}
          action={() => {
            if (filterActive) {
              controller.run(() =>
                editor.objects.editSheet({ action: "filterRemove" }),
              );
              return;
            }
            if (multiRow) {
              controller.run(() =>
                editor.objects.editSheet({
                  action: "filter",
                  range: query.selection.address,
                  columns: [],
                }),
              );
              return;
            }
            workspace?.showTask("filter");
          }}
        />
      </Group>
      <Group label={t.dataTab}>{children}</Group>
    </>
  );
}
