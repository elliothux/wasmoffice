import { useEffect, useState } from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import type { IconName } from "@wasmoffice/ui/icons";
import { messages, type MessageKey } from "@wasmoffice/ui/messages";
import { EditorPanel } from "@wasmoffice/ui";
import type { RibbonAction } from "@wasmoffice/ui/ribbon";
import type { RibbonTab } from "@wasmoffice/ui/types";
import type { PdfMetadata } from "@wasmoffice/pdf/core";
import type { PanelProps } from "./context.js";
import { ObjectCommands } from "./objects.js";
import { PageTools } from "./pdf-pages.js";
import { PdfProperties, type PdfPropertyTask } from "./pdf-properties.js";
import { PdfSearch } from "./pdf-search.js";
import { AnnotationActions, FormActions, ReadingTools } from "./pdf-tools.js";
import { pdfReason } from "./pdf-messages.js";
import { PdfViewCommands } from "./pdf-view-controls.js";
import { RedactionPanel } from "./redaction.js";
import { EncryptedSaveDialog } from "./encrypted-save.js";
import { PdfOcrPanel } from "./pdf-ocr.js";
import { PdfSignaturesPanel } from "./pdf-signatures.js";

export const pdfTabs = [
  { id: "edit", label: "read", readOnly: true },
  { id: "insert", label: "edit" },
  { id: "annotations", label: "annotations" },
  { id: "view", label: "view", readOnly: true },
] as const satisfies readonly RibbonTab[];

const labels = {
  search: "search",
  content: "pdfContent",
  annotations: "annotations",
  pages: "pdfManagePages",
  forms: "pdfForms",
  metadata: "pdfFileProperties",
  redaction: "pdfRedaction",
  reading: "pdfReadingTools",
  ocr: "pdfContent",
  signatures: "pdfFileProperties",
} as const satisfies Record<string, MessageKey>;

type Task = keyof typeof labels;
const icons = {
  search: "search",
  content: "inspector-panel",
  annotations: "comment-count",
  pages: "file-stack",
  forms: "text-input",
  metadata: "inspector-panel",
  redaction: "confidential-document",
  reading: "book",
  ocr: "sparkles",
  signatures: "confidential-document",
} as const satisfies Record<Task, IconName>;

export function propertyTask(property: string): PdfPropertyTask | undefined {
  switch (property.split(":", 1)[0]) {
    case "object":
    case "newText":
    case "imageCrop":
      return "content";
    case "annotation":
    case "annotationStyle":
    case "annotationReply":
    case "note":
    case "newDrawing":
    case "newInk":
      return "annotations";
    case "field":
    case "newField":
    case "fieldDesign":
    case "fieldName":
    case "fieldCopy":
      return "forms";
    case "metadata":
      return "metadata";
    case "pageGeometry":
      return "pages";
    default:
      return undefined;
  }
}

function taskAction(props: PanelProps, task: Task): RibbonAction {
  const { file, state, workspace } = props;
  const editor = file.editor;
  const snapshot = editor.getSnapshot();
  const selected = propertyTask(snapshot.data.property);
  return {
    label: messages(state.locale)[labels[task]],
    icon: icons[task],
    disabled:
      state.loading ||
      snapshot.paused ||
      snapshot.closed ||
      snapshot.composition ||
      !!snapshot.dragging ||
      !!snapshot.busy ||
      snapshot.data.applying ||
      (snapshot.draft && selected !== task),
    pressed: workspace?.task === task,
    run: () => {
      if (selected && selected !== task) editor.cancelDraft();
      workspace?.showTask(task);
    },
  };
}

export function pdfFileActions(props: PanelProps): readonly RibbonAction[] {
  const { state, file, workspace } = props;
  const snapshot = file.editor.getSnapshot();
  return [
    taskAction(props, "metadata"),
    {
      label: state.locale === "zh-CN" ? "加密另存为" : "Save encrypted PDF",
      icon: "confidential-document",
      disabled:
        state.mode !== "edit" ||
        state.loading ||
        !!snapshot.busy ||
        snapshot.draft ||
        !!snapshot.recoveryNeeded ||
        !!snapshot.data.query.readOnlyReason,
      run: () => workspace?.showTask("encrypted-save"),
    },
  ];
}

export function pdfContextActions(props: PanelProps): readonly RibbonAction[] {
  const { controller, file, state, workspace } = props;
  const editor = file.editor;
  const snapshot = editor.getSnapshot();
  const data = snapshot.data;
  const zh = state.locale === "zh-CN";
  const t = messages(state.locale);
  const busy =
    state.loading ||
    snapshot.paused ||
    snapshot.closed ||
    snapshot.composition ||
    !!snapshot.dragging ||
    !!snapshot.busy ||
    data.applying ||
    snapshot.draft;
  const canEdit =
    !busy &&
    state.mode === "edit" &&
    !data.query.readOnlyReason &&
    !snapshot.recoveryNeeded;
  const actions: RibbonAction[] = [
    taskAction(props, "search"),
    {
      label: t.fitPageWidth,
      icon: "file-preview",
      disabled: busy,
      run: () => controller.run(() => editor.fitToView()),
    },
    {
      label: zh ? "实际大小 (100%)" : "Actual size (100%)",
      icon: "adjust",
      disabled: busy,
      run: () => controller.run(() => editor.setZoom(1)),
    },
  ];
  const modeItems: readonly [
    "single" | "continuous" | "double",
    string,
    IconName,
  ][] = [
    ["single", zh ? "单页" : "Single page", "file-preview"],
    ["continuous", zh ? "连续" : "Continuous", "file-stack"],
    ["double", zh ? "双页" : "Two pages", "columns-2"],
  ];
  for (const [mode, label, icon] of modeItems) {
    if (data.readingMode === mode) continue;
    actions.push({
      label,
      icon,
      disabled: busy,
      run: () => controller.run(() => editor.setReadingMode(mode)),
    });
  }
  if (state.mode === "edit") {
    actions.push(
      {
        label: zh ? "逆时针旋转" : "Rotate counter-clockwise",
        icon: "undo",
        disabled: !canEdit,
        run: () => controller.run(() => editor.operations.rotate(-90)),
      },
      {
        label: zh ? "顺时针旋转" : "Rotate clockwise",
        icon: "redo",
        disabled: !canEdit,
        run: () => controller.run(() => editor.operations.rotate(90)),
      },
      {
        label: zh ? "框选便笺" : "Marquee note",
        icon: "note",
        disabled: !canEdit,
        run: () => {
          workspace?.showTask("annotations");
          controller.run(() => editor.beginMarquee("note"));
        },
      },
      {
        label: zh ? "框选脱敏" : "Marquee redaction",
        icon: "confidential-document",
        disabled: !canEdit,
        run: () => {
          workspace?.showTask("redaction");
          controller.run(() => editor.beginMarquee("redaction"));
        },
      },
    );
  }
  return actions;
}

export function FormatCommands(props: PanelProps & { tab: string }) {
  const { controller, file, state, disabled, workspace } = props;
  const editor = file.editor;
  const data = editor.getSnapshot().data;
  const zh = state.locale === "zh-CN";
  const t = messages(state.locale);
  const show = (task: Task) => {
    const action = taskAction(props, task);
    return (
      <Command
        label={action.label}
        icon={action.icon}
        disabled={!!action.disabled}
        pressed={action.pressed}
        action={action.run}
      />
    );
  };
  const showCustom = (task: "ocr" | "signatures", label: string) => {
    const action = taskAction(props, task);
    return (
      <Command
        label={label}
        icon={icons[task]}
        disabled={!!action.disabled}
        pressed={action.pressed}
        action={action.run}
      />
    );
  };
  const marqueeDisabled =
    disabled || !!state.document?.draft || !!state.document?.recoveryNeeded;

  switch (props.tab) {
    case "edit":
      return (
        <Group label={t.read}>
          {show("search")}
          {show("reading")}
          {showCustom("signatures", zh ? "数字签名" : "Signatures")}
        </Group>
      );
    case "insert":
      return (
        <>
          <Group label={t.pdfContent}>
            {show("content")}
            {showCustom("ocr", zh ? "OCR 文本层" : "OCR")}
          </Group>
          <Group label={t.pages}>{show("pages")}</Group>
          <Group label={t.pdfForms}>
            {show("forms")}
            {showCustom("signatures", zh ? "数字签名" : "Signatures")}
          </Group>
        </>
      );
    case "annotations":
      return (
        <>
          <Group label={t.annotations}>
            {show("annotations")}
            {show("redaction")}
          </Group>
          <Group label={zh ? "快捷框选" : "Quick marquee"}>
            <Command
              label={zh ? "框选便笺" : "Marquee note"}
              icon="note"
              disabled={marqueeDisabled}
              pressed={data.marqueeMode === "note"}
              action={() => {
                workspace?.showTask("annotations");
                controller.run(() => editor.beginMarquee("note"));
              }}
            />
            <Command
              label={zh ? "框选矩形" : "Region box"}
              icon="square"
              disabled={marqueeDisabled}
              pressed={data.marqueeMode === "Square"}
              action={() => {
                workspace?.showTask("annotations");
                controller.run(() => editor.beginMarquee("Square"));
              }}
            />
            <Command
              label={zh ? "框选脱敏" : "Marquee redaction"}
              icon="confidential-document"
              disabled={marqueeDisabled}
              pressed={data.marqueeMode === "redaction"}
              action={() => {
                workspace?.showTask("redaction");
                controller.run(() => editor.beginMarquee("redaction"));
              }}
            />
          </Group>
        </>
      );
    case "view":
      return <PdfViewCommands {...props} />;
    default:
      return null;
  }
}

export function Properties(props: PanelProps) {
  const { controller, state, file, disabled, workspace } = props;
  const editor = file.editor;
  const { property, applying, query } = editor.getSnapshot().data;
  const task = workspace?.task;
  if (task === "encrypted-save" && state.mode === "edit")
    return <EncryptedSaveDialog {...props} />;
  if (!task || !Object.hasOwn(labels, task)) return null;
  const id = task as Task;
  if (
    state.mode === "view" &&
    id !== "metadata" &&
    id !== "search" &&
    id !== "reading" &&
    id !== "signatures"
  )
    return null;
  const t = messages(state.locale);
  const zh = state.locale === "zh-CN";
  const panelLabel =
    id === "ocr"
      ? zh
        ? "OCR 文本层"
        : "OCR"
      : id === "signatures"
        ? zh
          ? "数字签名"
          : "Signatures"
        : t[labels[id]];
  const editable = {
    ...props,
    disabled:
      disabled || !!query.readOnlyReason || !!state.document?.recoveryNeeded,
  };
  const closeDisabled =
    applying ||
    !!state.document?.draft ||
    !!state.document?.dragging ||
    !!state.document?.composition;
  const close = () => {
    if (closeDisabled) return;
    controller.run(() => {
      if (property) editor.cancelDraft();
      workspace?.showTask();
      editor.focus();
    });
  };
  const native = (task: PdfPropertyTask) => (
    <PdfProperties
      {...props}
      task={task}
      disabled={disabled || !!state.document?.recoveryNeeded}
    />
  );

  return (
    <EditorPanel
      label={panelLabel}
      icon={icons[id]}
      closeLabel={t.closePanel}
      close={close}
      closeDisabled={closeDisabled}
    >
      <div className="wasmoffice-pdf-task-content">
        {id === "search" && <PdfSearch {...props} />}
        {id === "reading" && <ReadingTools {...props} />}
        {id === "ocr" && <PdfOcrPanel {...editable} />}
        {id === "signatures" && <PdfSignaturesPanel {...props} />}
        {id === "redaction" && <RedactionPanel {...editable} />}
        {id === "metadata" && (
          <>
            <FileDetails {...props} />
            {state.mode === "edit" && native("metadata")}
          </>
        )}
        {id === "content" && (
          <>
            {native("content")}
            {!property && <ObjectCommands {...editable} />}
          </>
        )}
        {id === "annotations" && (
          <>
            {native("annotations")}
            <AnnotationActions {...editable} />
          </>
        )}
        {id === "forms" && (
          <>
            {native("forms")}
            {!property && <FormActions {...editable} />}
          </>
        )}
        {id === "pages" && (
          <>
            <PageTools {...editable} />
            {native("pages")}
          </>
        )}
      </div>
    </EditorPanel>
  );
}

function FileDetails({ file, state }: PanelProps) {
  const [metadata, setMetadata] = useState<PdfMetadata>();
  const [error, setError] = useState("");
  const revision = state.document?.revision;
  useEffect(() => {
    let active = true;
    void file.editor.metadata().then(
      (result) => {
        if (active) {
          setMetadata(result);
          setError("");
        }
      },
      (failure: unknown) => {
        if (active)
          setError(
            failure instanceof Error ? failure.message : String(failure),
          );
      },
    );
    return () => {
      active = false;
    };
  }, [file, revision]);

  const zh = state.locale === "zh-CN";
  const labels = zh
    ? ["标题", "作者", "主题", "关键词"]
    : ["Title", "Author", "Subject", "Keywords"];
  return (
    <>
      {error && <p role="status">{pdfReason(state.locale, error)}</p>}
      {metadata?.readOnlyReason && (
        <p role="status">{pdfReason(state.locale, metadata.readOnlyReason)}</p>
      )}
      <dl className="wasmoffice-pdf-file-details">
        {(["Title", "Author", "Subject", "Keywords"] as const).map(
          (key, index) => (
            <div key={key}>
              <dt>{labels[index]}</dt>
              <dd>{metadata?.fields[key] || "—"}</dd>
            </div>
          ),
        )}
      </dl>
    </>
  );
}
