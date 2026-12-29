export type { PanelProps } from "./context.js";
import type { PanelProps } from "./context.js";
import { Command, Group } from "@wasmoffice/ui/controls";
import {
  EditorColorPalette,
  EditorCommandButton,
  EditorFontControls,
  EditorPanel,
} from "@wasmoffice/ui";
import { Icon, type IconName } from "@wasmoffice/ui/icons";
import { RibbonActions, RibbonMenu } from "@wasmoffice/ui/ribbon";
import { messages, type MessageKey } from "@wasmoffice/ui/messages";
import { editorFontFamilies, type RibbonTab } from "@wasmoffice/ui/types";
import { XlsxNumberFormat } from "./xlsx-number-format.js";
import { XlsxBorders } from "./xlsx-borders.js";
import {
  XlsxSheetStrip,
  XlsxSheets,
  XlsxFrozen,
  freezeActions,
  XlsxView,
} from "./xlsx-sheets.js";
import { XlsxOutlinePanel } from "./xlsx-outline.js";
import { XlsxTablesPanel } from "./xlsx-tables.js";
import { XlsxPivotsPanel } from "./xlsx-pivot.js";
import { XlsxNames } from "./xlsx-names.js";
import { XlsxShapes } from "./xlsx-shapes.js";
import { XlsxDrawingAngle } from "./xlsx-drawing-angle.js";
import { XlsxPictures } from "./xlsx-pictures.js";
import { XlsxCharts } from "./xlsx-charts.js";
import { XlsxConditional } from "./xlsx-conditional.js";
import { XlsxFormat } from "./xlsx-format.js";
import { XlsxSearch } from "./xlsx-search.js";
import { XlsxSort } from "./xlsx-sort.js";
import { XlsxDataTools } from "./xlsx-data-tools.js";
import { XlsxFilter } from "./xlsx-filter.js";
import { XlsxPrintSetup, XlsxPrintCommands } from "./xlsx-print-setup.js";
import {
  drawingPanels,
  drawingTaskPrefix,
  xlsxContextActions as buildXlsxContextActions,
  xlsxDrawingAction,
  xlsxDrawingContextActions,
  xlsxDrawingEscape,
} from "./xlsx-context-menu.js";
import {
  XlsxDataQuickCommands,
  XlsxHomeQuickControls,
  XlsxInsertQuickCommands,
} from "./xlsx-ribbon-quick.js";
export { xlsxDrawingAction, xlsxDrawingContextActions, xlsxDrawingEscape };

export const xlsxTabs = [
  { id: "edit", label: "homeTab" },
  { id: "insert", label: "insertTabLabel" },
  { id: "data", label: "dataTab" },
  { id: "review", label: "reviewTab" },
  { id: "view", label: "view", readOnly: true },
] as const satisfies readonly RibbonTab[];

const labels = {
  format: "cellFormat",
  conditional: "conditionalFormatting",
  find: "findReplace",
  sheets: "manageSheets",
  dimensions: "dimensions",
  tables: "tableTab",
  sort: "sortCells",
  filter: "filterTask",
  outline: "outlineTask",
  pivots: "pivotTask",
  names: "definedNames",
  validation: "dataValidation",
  print: "sheetPrintSetup",
  view: "worksheetView",
  objects: "objects",
  review: "reviewTab",
} as const satisfies Record<string, MessageKey>;
type Task = keyof typeof labels;
const icons = {
  format: "format-painter",
  conditional: "magic-wand",
  find: "search",
  sheets: "file-spreadsheet",
  dimensions: "ruler",
  tables: "table-cells",
  sort: "list-sort",
  filter: "filter",
  outline: "list-nested",
  pivots: "pivot-table",
  names: "name-tag",
  validation: "list-checks",
  print: "printer",
  view: "file-preview",
  objects: "shapes",
  review: "comment-count",
} as const satisfies Record<Task, IconName>;

function action(props: PanelProps, task: Task) {
  const { workspace, state } = props;
  return {
    label: messages(state.locale)[labels[task]],
    icon: icons[task],
    disabled: state.loading,
    pressed: workspace?.task === task,
    run: () => workspace?.showTask(task),
  };
}

export function xlsxContextActions(props: PanelProps) {
  return buildXlsxContextActions(props, (task) => action(props, task));
}

export function FormatCommands(props: PanelProps & { tab: string }) {
  const { controller, state, file, disabled, tab, workspace } = props;
  const t = messages(state.locale);
  const { editor } = file;
  if (!workspace) return null;
  const show = (task: Task) => {
    const command = action(props, task);
    return (
      <Command
        key={task}
        label={command.label}
        icon={command.icon}
        disabled={command.disabled}
        pressed={command.pressed}
        action={command.run}
      />
    );
  };
  if (tab === "edit" && state.mode === "edit") {
    const format = editor.currentState.formatting;
    const unavailable = disabled || !!format.readOnlyReason;
    const layout = editor.currentLayout;
    const drawing =
      layout?.sheet === editor.currentState.sheet
        ? layout.objects.find(
            (object) =>
              object.selected &&
              object.kind !== "chart" &&
              object.kind !== "slicer" &&
              object.kind !== "timeline",
          )
        : undefined;
    return (
      <>
        {drawing && layout && (
          <Group
            label={
              drawing.kind === "picture" ? t.pictureProperties : t.xlsxShapes
            }
          >
            <Command
              label={
                drawing.kind === "picture"
                  ? t.editWorksheetPicture
                  : t.editWorksheetShape
              }
              icon={drawing.kind === "picture" ? "image" : "shapes"}
              disabled={disabled}
              action={() =>
                workspace.showTask(
                  drawingTaskPrefix(
                    drawing.kind === "picture" ? "picture" : "shape",
                    layout.sheet,
                  ) + drawing.id,
                )
              }
            />
          </Group>
        )}
        <Group label={t.font}>
          <EditorFontControls
            commands={controller.commands}
            locale={state.locale}
            families={editorFontFamilies(controller)}
            family={format.family}
            size={format.size}
            minSize={1}
            maxSize={409}
            sizeStep="any"
            disabled={unavailable && !editor.hasTextSelection}
            apply={(change, target) =>
              controller.run(() =>
                editor.formatCells(change, () =>
                  controller.commands.assertTarget(target),
                ),
              )
            }
          />
          <div
            className="wasmoffice-xlsx-font-toggles"
            onMouseDown={(event) => {
              if (
                event.button === 0 &&
                editor.hasTextSelection &&
                event.target instanceof Element &&
                event.target.closest("button")
              )
                event.preventDefault();
            }}
          >
            {(["bold", "italic", "underline", "strike"] as const).map((id) => (
              <EditorCommandButton key={id} id={id} iconOnly />
            ))}
            {(["color", "fill"] as const).map((field) => (
              <EditorColorPalette
                key={field}
                commands={controller.commands}
                label={field === "fill" ? t.cellFill : t.textColor}
                icon={field === "fill" ? "paint-bucket" : "text"}
                {...(field === "fill" && { noFillLabel: t.noCellFill })}
                custom={t.customColor}
                mixed={t.mixed}
                value={format[field]}
                disabled={unavailable}
                portal={workspace.portal}
                apply={(value, target) =>
                  controller.run(() =>
                    editor.formatCells({ [field]: value }, () =>
                      controller.commands.assertTarget(target),
                    ),
                  )
                }
              />
            ))}
          </div>
        </Group>
        <Group label={t.cellFormat}>
          <XlsxNumberFormat {...props} />
          <XlsxBorders {...props} />
          <div className="wasmoffice-xlsx-align-toggles">
            {(["left", "center", "right", "justify"] as const).map(
              (horizontal, index) => {
                const label = [
                  t.alignLeft,
                  t.alignCenter,
                  t.alignRight,
                  t.alignJustify,
                ][index]!;
                return (
                  <button
                    key={horizontal}
                    type="button"
                    className="wasmoffice-icon-command"
                    aria-label={label}
                    title={label}
                    aria-pressed={
                      format.horizontal === null
                        ? "mixed"
                        : format.horizontal === horizontal
                    }
                    disabled={unavailable}
                    onClick={() =>
                      controller.run(() => editor.formatCells({ horizontal }))
                    }
                  >
                    <Icon name={`align-${horizontal}`} />
                  </button>
                );
              },
            )}
          </div>
          <XlsxHomeQuickControls {...props} />
        </Group>
        <Group label={t.clearMenu}>
          <RibbonMenu
            label={t.clearMenu}
            portal={workspace.portal}
            className="wasmoffice-command"
            disabled={disabled}
            actions={[
              {
                label: t.clear,
                icon: "eraser",
                disabled,
                run: () => controller.run(() => editor.clear()),
              },
              {
                label: t.clearFormats,
                icon: "remove-format",
                disabled,
                run: () => controller.run(() => editor.clear("formats")),
              },
              {
                label: t.clearAll,
                icon: "trash",
                disabled,
                run: () => controller.run(() => editor.clear("all")),
              },
            ]}
          >
            <Icon name="eraser" />
            <span>{t.clearMenu}</span>
            <Icon name="chevron-down" />
          </RibbonMenu>
        </Group>
        <Group label={t.conditionalFormatting}>
          <Command
            label={t.conditionalFormatting}
            icon={icons.conditional}
            action={() => workspace.showTask("conditional")}
            pressed={workspace.task === "conditional"}
            disabled={disabled}
          />
        </Group>
        <RibbonActions
          portal={workspace.portal}
          label={t.documentTools}
          more={t.moreActions}
          actions={[
            action(props, "format"),
            action(props, "dimensions"),
            action(props, "find"),
          ]}
        />
      </>
    );
  }
  if (tab === "view")
    return (
      <>
        <XlsxPrintCommands
          controller={controller}
          state={state}
          editor={editor}
          disabled={disabled}
        />
        <Group label={t.documentTools}>
          {state.mode === "edit" && (
            <RibbonMenu
              actions={freezeActions({ controller, state, editor, disabled })}
              label={t.freezePanes}
              portal={workspace.portal}
              className="wasmoffice-command"
              disabled={
                disabled ||
                !!state.document?.recoveryNeeded ||
                (!!editor.currentState.frozen.readOnlyReason &&
                  !!editor.currentState.splitEditReason)
              }
            >
              <Icon name="grid" />
              <span>{t.freezePanes}</span>
              <Icon name="chevron-down" />
            </RibbonMenu>
          )}
          {show("view")}
          {show("print")}
          {show("find")}
        </Group>
      </>
    );
  if (tab === "insert")
    return (
      <XlsxInsertQuickCommands {...props}>
        {(["objects", "tables"] as const).map(show)}
      </XlsxInsertQuickCommands>
    );
  if (tab === "data")
    return (
      <XlsxDataQuickCommands {...props}>
        {(
          [
            "sort",
            "filter",
            "validation",
            "pivots",
            "names",
            "outline",
          ] as const
        ).map(show)}
      </XlsxDataQuickCommands>
    );
  const group: { label: string; tasks: readonly Task[] } =
    tab === "review"
      ? { label: t.reviewTab, tasks: ["review", "find"] }
      : { label: t.documentTools, tasks: ["find"] };
  return <Group label={group.label}>{group.tasks.map(show)}</Group>;
}

export function Properties(props: PanelProps) {
  const { controller, state, file, workspace } = props;
  const task = workspace?.task;
  if (!task) return null;
  const t = messages(state.locale);
  const { editor } = file;
  const { sheet, selection } = editor.currentState;
  const disabled = props.disabled || !!state.document?.recoveryNeeded;
  const panel = {
    controller,
    state,
    editor,
    disabled,
    portal: workspace?.portal,
  };
  const kind = (["chart", "picture", "shape"] as const).find((kind) =>
    task.startsWith(drawingTaskPrefix(kind, sheet)),
  );
  if (kind && state.mode === "edit") {
    const prefix = drawingTaskPrefix(kind, sheet);
    const targetId = task.slice(prefix.length);
    return (
      <EditorPanel
        key={task}
        label={t[drawingPanels[kind].label]}
        icon={drawingPanels[kind].icon}
        closeLabel={t.closePanel}
        close={() => {
          workspace?.showTask(undefined);
          const button = file.surface.querySelector<HTMLButtonElement>(
            `button[data-drawing-kind="${kind}"][data-drawing-id="${CSS.escape(targetId)}"]`,
          );
          if (button) button.focus({ preventScroll: true });
          else editor.focus();
        }}
      >
        {kind !== "chart" && (
          <XlsxDrawingAngle {...panel} targetId={targetId} />
        )}
        {kind === "shape" ? (
          <XlsxShapes
            {...panel}
            targetId={targetId}
            onTargetChange={(id) => workspace?.showTask(prefix + id)}
          />
        ) : kind === "picture" ? (
          <XlsxPictures
            {...panel}
            targetId={targetId}
            onTargetChange={(id) => workspace?.showTask(prefix + id)}
          />
        ) : (
          <XlsxCharts
            {...panel}
            targetId={targetId}
            seriesSelection={workspace?.taskSelection}
          />
        )}
      </EditorPanel>
    );
  }
  if (!Object.hasOwn(labels, task)) return null;
  const selected = task as Task;
  let content: React.ReactNode;
  switch (selected) {
    case "format":
      content = (
        <>
          <Command
            label={t.conditionalFormatting}
            icon={icons.conditional}
            action={() => workspace?.showTask("conditional")}
            disabled={disabled}
          />
          <XlsxFormat {...panel} />
        </>
      );
      break;
    case "conditional":
      content = (
        <XlsxConditional key={`${sheet}:${selection.anchor}`} {...panel} />
      );
      break;
    case "objects":
      content = <XlsxFormat {...panel} section="objects" />;
      break;
    case "review":
      content = <XlsxFormat {...panel} section="review" />;
      break;
    case "find":
      content = <XlsxSearch {...panel} />;
      break;
    case "sheets":
      content = <XlsxSheets {...panel} task="sheets" />;
      break;
    case "dimensions":
      content = <XlsxSheets {...panel} task="dimensions" />;
      break;
    case "tables":
      content = <XlsxTablesPanel key={sheet} {...props} disabled={disabled} />;
      break;
    case "sort":
      content = <XlsxSort key={`${sheet}:${selection.address}`} {...panel} />;
      break;
    case "filter":
      content = <XlsxFilter key={sheet} {...panel} />;
      break;
    case "outline":
      content = <XlsxOutlinePanel {...props} disabled={disabled} />;
      break;
    case "pivots":
      content = <XlsxPivotsPanel key={sheet} {...props} editor={editor} />;
      break;
    case "names":
      content = <XlsxNames {...panel} />;
      break;
    case "validation":
      content = (
        <>
          <XlsxFormat {...panel} section="validation" />
          <XlsxDataTools {...panel} />
        </>
      );
      break;
    case "print":
      content = <XlsxPrintSetup key={sheet} {...panel} />;
      break;
    case "view":
      content = (
        <>
          <XlsxView {...panel} />
          <XlsxFrozen {...panel} disabled={disabled || state.mode === "view"} />
        </>
      );
      break;
  }
  if (state.mode === "view" && selected !== "find" && selected !== "view")
    return null;
  return (
    <EditorPanel
      key={selected}
      label={t[labels[selected]]}
      icon={icons[selected]}
      closeLabel={t.closePanel}
      close={() => {
        workspace?.showTask(undefined);
        editor.focus();
      }}
    >
      {content}
    </EditorPanel>
  );
}

export function Sheets({
  controller,
  state,
  file,
  disabled,
  workspace,
}: PanelProps) {
  return (
    <XlsxSheetStrip
      key={state.document?.documentId}
      controller={controller}
      state={state}
      editor={file.editor}
      disabled={disabled}
      manage={
        state.mode === "edit" ? () => workspace?.showTask("sheets") : undefined
      }
      portal={workspace?.portal}
      onOpenPanel={workspace ? (task) => workspace.showTask(task) : undefined}
    />
  );
}
