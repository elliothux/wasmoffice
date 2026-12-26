export type { PanelProps } from "./context.js";
import type { PanelProps } from "./context.js";
import { Command, Group } from "@wasmoffice/ui/controls";
import type { IconName } from "@wasmoffice/ui/icons";
import { messages, type MessageKey } from "@wasmoffice/ui/messages";
import { EditorPanel, EditorTablePicker } from "@wasmoffice/ui";
import { RibbonActions, type RibbonAction } from "@wasmoffice/ui/ribbon";
import type { RibbonTab } from "@wasmoffice/ui/types";
import { DocxDiffPanel } from "./docx-diff-panel.js";
import { DocxFormatCommands } from "./docx-format.js";
import { DocxProofingPanel } from "./docx-proofing.js";
import { DocxProperties } from "./docx-properties.js";
import { DocxProviderCitationsPanel } from "./docx-provider-citations.js";
import {
  DocxLayoutQuick,
  DocxPageJump,
  DocxReviewQuick,
} from "./docx-ribbon-quick.js";

const tabs: readonly RibbonTab[] = [
  { id: "edit", label: "homeTab" },
  { id: "insert", label: "insertTabLabel" },
  { id: "layout", label: "layoutTab" },
  { id: "review", label: "reviewTab", readOnly: true },
  { id: "view", label: "view", readOnly: true },
];

export function docxTabs(props?: PanelProps): readonly RibbonTab[] {
  if (!props) return tabs;
  const { editor } = props.file;
  const snapshot = editor.getSnapshot();
  const { selection, formatting } = snapshot.data;
  const line = editor.layout.semantics[snapshot.page]?.lines.find(
    (item) => item.paragraph === selection?.focus.paragraph,
  );
  const contextual: RibbonTab[] = [];
  if (formatting?.table || formatting?.cellSelection.value)
    contextual.push({ id: "table", label: "tableTab", contextual: true });
  if (editor.pictureSelected)
    contextual.push({ id: "picture", label: "pictureTab", contextual: true });
  if (line?.container === -1 || line?.container === -2)
    contextual.push({
      id: "header-footer",
      label: "headerFooterTab",
      contextual: true,
    });
  return [...tabs, ...contextual];
}

function taskAction(
  props: PanelProps,
  id: string,
  label: MessageKey,
  icon: IconName,
): RibbonAction {
  return {
    label: messages(props.state.locale)[label],
    icon,
    disabled: props.state.loading,
    pressed: props.workspace?.task === id,
    run: () => props.workspace?.showTask(id),
  };
}

export function docxContextActions(props: PanelProps): readonly RibbonAction[] {
  const t = messages(props.state.locale);
  const find = taskAction(props, "find", "findReplace", "search");
  if (props.state.mode === "view") return [find];
  const { editor } = props.file;
  const snapshot = editor.getSnapshot();
  const formatting = snapshot.data.formatting;
  const editDisabled = props.disabled || !formatting || !!formatting.reason;
  const clipboardActions: RibbonAction[] = [
    {
      label: t.cut,
      icon: "cut",
      disabled: editDisabled,
      run: () => props.controller.run(() => editor.copy(true)),
    },
    {
      label: t.paste,
      icon: "paste",
      disabled: editDisabled,
      run: () =>
        props.controller.run(async () => {
          if (
            typeof navigator !== "undefined" &&
            navigator.clipboard?.readText
          ) {
            const text = await navigator.clipboard.readText();
            if (text) await editor.paste(text);
          }
        }),
    },
  ];
  if (editor.pictureSelected)
    return [
      ...clipboardActions,
      taskAction(props, "insert-picture", "pictureTab", "image"),
      find,
    ];
  if (formatting?.table) {
    const selected = formatting.cellSelection.value;
    const tableActions: RibbonAction[] = [
      {
        label: t.rowBefore,
        icon: "plus",
        disabled: editDisabled,
        run: () =>
          props.controller.run(() =>
            editor.tables.editTable({ action: "rowBefore" }),
          ),
      },
      {
        label: t.rowAfter,
        icon: "plus",
        disabled: editDisabled,
        run: () =>
          props.controller.run(() =>
            editor.tables.editTable({ action: "rowAfter" }),
          ),
      },
      {
        label: t.columnBefore,
        icon: "plus",
        disabled: editDisabled,
        run: () =>
          props.controller.run(() =>
            editor.tables.editTable({ action: "columnBefore" }),
          ),
      },
      {
        label: t.columnAfter,
        icon: "plus",
        disabled: editDisabled,
        run: () =>
          props.controller.run(() =>
            editor.tables.editTable({ action: "columnAfter" }),
          ),
      },
      {
        label: t.deleteRow,
        icon: "trash",
        disabled: editDisabled,
        run: () =>
          props.controller.run(() =>
            editor.tables.editTable({ action: "deleteRow" }),
          ),
      },
      {
        label: t.deleteColumn,
        icon: "trash",
        disabled: editDisabled,
        run: () =>
          props.controller.run(() =>
            editor.tables.editTable({ action: "deleteColumn" }),
          ),
      },
    ];
    if (selected) {
      const rows = selected.bottom - selected.top;
      const columns = selected.right - selected.left;
      if (rows * columns > 1)
        tableActions.push({
          label: t.mergeCells,
          icon: "grid",
          disabled: editDisabled,
          run: () =>
            props.controller.run(() =>
              editor.tables.editTable({ action: "merge", rows, columns }),
            ),
        });
    }
    return [
      ...clipboardActions,
      ...tableActions,
      taskAction(props, "table", "tableTab", "table-cells"),
      find,
    ];
  }
  return [
    ...clipboardActions,
    taskAction(props, "font", "fontOptions", "font-size"),
    taskAction(props, "paragraph", "paragraphOptions", "paragraph-spacing"),
    taskAction(props, "link", "textHyperlink", "link-plus"),
    taskAction(props, "review", "commentAdd", "comment-count"),
    find,
  ];
}

function TaskCommands({
  label,
  actions,
}: {
  label: string;
  actions: readonly RibbonAction[];
}) {
  return (
    <Group label={label}>
      {actions.map((action) => (
        <Command
          key={action.label}
          label={action.label}
          icon={action.icon}
          action={action.run}
          disabled={!!action.disabled}
          pressed={action.pressed}
        />
      ))}
    </Group>
  );
}

export function FormatCommands(props: PanelProps & { tab: string }) {
  const { controller, state, file, disabled, tab, workspace } = props;
  const t = messages(state.locale);
  if (!workspace) return null;
  const action = (id: string, label: MessageKey, icon: IconName) =>
    taskAction(props, id, label, icon);
  const inputs = { controller, state, editor: file.editor, disabled };
  const find = action("find", "findReplace", "search");
  switch (tab) {
    case "edit":
      if (state.mode === "view")
        return <TaskCommands label={t.documentTools} actions={[find]} />;
      return (
        <>
          <DocxFormatCommands {...inputs} portal={workspace.portal} />
          <RibbonActions
            portal={workspace.portal}
            label={t.documentTools}
            more={t.moreActions}
            actions={[
              action("font", "fontOptions", "font-size"),
              action("paragraph", "paragraphOptions", "paragraph-spacing"),
              action("styles", "stylesPanel", "format-painter"),
              find,
            ]}
          />
        </>
      );
    case "insert": {
      const snapshot = file.editor.getSnapshot();
      const data = snapshot.data;
      const paragraph = data.selection?.focus.paragraph;
      const linkAction = action("link", "textHyperlink", "link-plus");
      const body = file.editor.layout.semantics[snapshot.page]?.lines.some(
        (line) => line.paragraph === paragraph && line.container === 0,
      );
      return (
        <>
          <Group label={t.insertTabLabel}>
            <EditorTablePicker
              commands={controller.commands}
              portal={workspace.portal}
              label={t.insertTable}
              gridLabel={t.tableGrid}
              describe={(rows, columns) =>
                t.sizeInRowsColumns
                  .replace("{rows}", String(rows))
                  .replace("{columns}", String(columns))
              }
              disabled={
                disabled ||
                !body ||
                !data.formatting ||
                !!data.formatting.reason
              }
              insert={(rows, columns, target) =>
                controller.run(() =>
                  file.editor.tables.insertTable(rows, columns, () =>
                    controller.commands.assertTarget(target),
                  ),
                )
              }
            />
            {[
              action("table", "tableTab", "table-cells"),
              action("insert-picture", "pictureTab", "image"),
              action("illustrations", "insertObjects", "shapes"),
              action("math", "mathExpressions", "function-fx"),
            ].map((entry) => (
              <Command
                key={entry.label}
                label={entry.label}
                icon={entry.icon}
                action={entry.run}
                disabled={!!entry.disabled}
                pressed={entry.pressed}
              />
            ))}
          </Group>
          <Group label={t.insertText}>
            <Command
              label={linkAction.label}
              icon={linkAction.icon}
              action={linkAction.run}
              disabled={!!linkAction.disabled}
              pressed={linkAction.pressed}
            />
            <DocxFormatCommands
              {...inputs}
              section="insert"
              portal={workspace.portal}
            />
            <Command
              label={t.docxContentControls}
              icon="list-ordered"
              disabled={disabled}
              action={() => workspace.showTask("content-controls")}
            />
          </Group>
          <TaskCommands
            label={t.referencesTab}
            actions={[
              action("references", "documentOverview", "table-of-contents"),
              action("notes", "noteNumbering", "list-ordered"),
              {
                label:
                  state.locale === "zh-CN" ? "外部引文" : "Provider citations",
                icon: "book",
                disabled: state.loading,
                pressed: workspace.task === "provider-citations",
                run: () => workspace.showTask("provider-citations"),
              },
            ]}
          />
        </>
      );
    }
    case "layout":
      return (
        <>
          <DocxLayoutQuick {...props} portal={workspace.portal} />
          <TaskCommands
            label={t.layoutTab}
            actions={[
              action("layout", "pageSetup", "page-margins"),
              action("running", "headerFooterTab", "layout-header"),
              action("design", "theme", "palette"),
            ]}
          />
        </>
      );
    case "references":
      return (
        <TaskCommands
          label={t.referencesTab}
          actions={[
            action("references", "documentOverview", "table-of-contents"),
            action("notes", "noteNumbering", "list-ordered"),
            {
              label:
                state.locale === "zh-CN" ? "外部引文" : "Provider citations",
              icon: "book",
              disabled: state.loading,
              pressed: workspace.task === "provider-citations",
              run: () => workspace.showTask("provider-citations"),
            },
          ]}
        />
      );
    case "review": {
      const compareAction: RibbonAction = {
        label: state.locale === "zh-CN" ? "比较文档" : "Compare",
        icon: "file-stack",
        disabled: state.loading,
        pressed: workspace.task === "compare",
        run: () => workspace.showTask("compare"),
      };
      const proofingAction: RibbonAction = {
        label: state.locale === "zh-CN" ? "校对" : "Proofing",
        icon: "list-checks",
        disabled: state.loading,
        pressed: workspace.task === "proofing",
        run: () => workspace.showTask("proofing"),
      };
      if (state.mode === "view") {
        return (
          <TaskCommands label={t.reviewTab} actions={[compareAction, find]} />
        );
      }
      return (
        <>
          <DocxReviewQuick {...props} />
          <TaskCommands
            label={t.reviewTab}
            actions={[
              action("review", "reviewTab", "comment-count"),
              proofingAction,
              compareAction,
              find,
            ]}
          />
        </>
      );
    }
    case "table":
      return (
        <TaskCommands
          label={t.tableTab}
          actions={[action("table", "tableTab", "table-cells")]}
        />
      );
    case "picture":
      return (
        <TaskCommands
          label={t.pictureTab}
          actions={[action("insert-picture", "pictureTab", "image")]}
        />
      );
    case "header-footer":
      return (
        <TaskCommands
          label={t.headerFooterTab}
          actions={[action("running", "headerFooterTab", "layout-header")]}
        />
      );
    case "view":
      return (
        <>
          <DocxPageJump {...props} />
          <TaskCommands label={t.documentTools} actions={[find]} />
        </>
      );
    default:
      return null;
  }
}

export function Properties({
  controller,
  state,
  file,
  disabled,
  workspace,
}: PanelProps) {
  const task = workspace?.task;
  if (!task || (state.mode === "view" && task !== "find" && task !== "compare"))
    return null;
  const close = () => {
    workspace.showTask(undefined);
    file.editor.focus();
  };
  if (task === "compare") {
    return (
      <DocxDiffPanel
        key={file.editor.getSnapshot().documentId + ":compare"}
        controller={controller}
        state={state}
        file={file}
        editor={file.editor}
        disabled={disabled && state.mode !== "view"}
        close={close}
      />
    );
  }
  if (task === "proofing" || task === "provider-citations") {
    const t = messages(state.locale);
    const zh = state.locale === "zh-CN";
    const panelLabel =
      task === "proofing"
        ? zh
          ? "校对"
          : "Proofing"
        : zh
          ? "外部引文"
          : "Provider citations";
    return (
      <EditorPanel
        key={file.editor.getSnapshot().documentId + ":" + task}
        label={panelLabel}
        icon={task === "proofing" ? "list-checks" : "book"}
        closeLabel={t.closePanel}
        close={close}
      >
        {task === "proofing" ? (
          <DocxProofingPanel
            controller={controller}
            state={state}
            editor={file.editor}
            disabled={disabled}
          />
        ) : (
          <DocxProviderCitationsPanel
            controller={controller}
            state={state}
            editor={file.editor}
            disabled={disabled}
          />
        )}
      </EditorPanel>
    );
  }
  return (
    <DocxProperties
      key={file.editor.getSnapshot().documentId + ":" + task}
      controller={controller}
      state={state}
      editor={file.editor}
      disabled={disabled && state.mode !== "view"}
      task={task}
      close={close}
    />
  );
}
