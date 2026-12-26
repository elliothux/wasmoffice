import { messages } from "@wasmoffice/ui/messages";
import { observeDocx } from "./editor-observers.js";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import { mountProduct, ProductEditor } from "@wasmoffice/ui";
import { Navigation } from "@wasmoffice/ui/panels";
import type {
  EditorEvents,
  Locale,
  OpenDocumentOptions,
  Product,
} from "@wasmoffice/ui/types";
import { prepareFile } from "./file.js";
import {
  FormatCommands,
  Properties,
  docxTabs,
  docxContextActions,
} from "./panels.js";
import type {
  DocumentEditorOptions,
  EditorOptions,
  MountedEditor,
} from "./types.js";
export type * from "./types.js";
import { DocxRuler } from "./docx-ruler.js";
import { DocxStatusWordCount } from "./docx-ribbon-quick.js";
import { docxMessage } from "./docx-message.js";
export { docxMessage as localizeError } from "./docx-message.js";
import {
  assertValidEditorInput,
  CollaborativeFormatEditor,
  mountCollaborativeFormat,
} from "../collaboration-mount.js";
function mergeOptions(
  base: DocumentEditorOptions,
  locale: Locale,
  overrides?: OpenDocumentOptions,
): DocumentEditorOptions {
  if (!overrides?.options) return { ...base, locale };
  const next = overrides.options;
  return {
    document: base.document,
    ...(base.budget !== undefined ? { budget: base.budget } : {}),
    ...(base.providers !== undefined ? { providers: base.providers } : {}),
    ...(next.resources !== undefined ? { resources: next.resources } : {}),
    ...(next.recovery !== undefined ? { recovery: next.recovery } : {}),
    ...(next.theme !== undefined ? { theme: next.theme } : {}),
    locale,
    ...(next.mode !== undefined ? { mode: next.mode } : {}),
    ...(next.allowDropOpen !== undefined
      ? { allowDropOpen: next.allowDropOpen }
      : {}),
    ...(next.slots !== undefined ? { slots: next.slots } : {}),
    ...(next.commands !== undefined ? { commands: next.commands } : {}),
    ...(next.plugins !== undefined ? { plugins: next.plugins } : {}),
    ...(next.onPluginError !== undefined
      ? { onPluginError: next.onPluginError }
      : {}),
    ...(next.revealPolicy !== undefined
      ? { revealPolicy: next.revealPolicy }
      : {}),
    ...(next.onSave !== undefined ? { onSave: next.onSave } : {}),
    ...(next.onOpen !== undefined ? { onOpen: next.onOpen } : {}),
    ...(next.signal !== undefined ? { signal: next.signal } : {}),
    ...(next.styleNonce !== undefined ? { styleNonce: next.styleNonce } : {}),
    ...(next.commentAuthor !== undefined
      ? { commentAuthor: next.commentAuthor }
      : {}),
  };
}

function product(
  options: DocumentEditorOptions,
): Product<DocumentEditor> & { format: "docx" } {
  return {
    format: "docx",
    observe: observeDocx,
    localizeError: docxMessage,
    canCreate: true,
    delimited: false,
    accept: ".docx,.md,.markdown,.html,.htm",
    readLabel: false,
    extraTabs: false,
    addressStatus: false,
    editReadOnly: true,
    outputs: [
      { kind: "pdf", label: "exportPdf" },
      { kind: "html", label: "exportHtml" },
      {
        kind: "markdown",
        label: "exportMarkdown",
        title: "markdownExportHint",
      },
      { kind: "png", label: "exportPagePng" },
      { kind: "images", label: "exportPageImages" },
    ],
    prepare: (document, parent, signal, locale, overrides) =>
      prepareFile(
        mergeOptions(options, locale, overrides),
        document,
        parent,
        signal,
        overrides?.resolved,
      ),
    prepareFile: (file, parent, signal, locale, overrides) =>
      prepareFile(
        mergeOptions(options, locale, overrides),
        file,
        parent,
        signal,
        overrides?.resolved,
      ),
    reservedCommandIds: ["bold", "italic", "underline", "strike"],
    reservedCommandShortcuts: ["B", "I", "U"],
    commands({ file, state, disabled }) {
      const t = messages(state.locale);
      const formatting = file.editor.getSnapshot().data.formatting;
      return (["bold", "italic", "underline", "strike"] as const).map((id) => {
        const current = formatting?.character[id];
        const disabledReason =
          state.mode === "view"
            ? t.viewOnly
            : formatting?.reason ||
              (disabled || !formatting ? t.commandUnavailable : "");
        return {
          id,
          label: t[id],
          ...(id === "strike"
            ? { icon: "strikethrough" }
            : { icon: id, shortcut: id[0]!.toUpperCase() }),
          pressed:
            current?.kind === "mixed"
              ? "mixed"
              : current?.kind === "value" && current.value,
          ...(disabledReason ? { disabledReason } : {}),
          run: (verify) =>
            file.editor.formatting.toggleCharacterFormat(id, verify),
        };
      });
    },
    selectionKey: (editor) =>
      JSON.stringify(editor.getSnapshot().data.selection),
    tabs: docxTabs,
    contextActions: docxContextActions,
    render(slot, props) {
      if (
        [
          "edit",
          "view",
          "insert",
          "layout",
          "references",
          "review",
          "table",
          "picture",
          "header-footer",
        ].includes(slot)
      )
        return <FormatCommands {...props} tab={slot} />;
      if (slot === "properties")
        return <Properties key={props.state.document?.documentId} {...props} />;
      if (slot === "navigation") return <Navigation {...props} />;
      if (slot === "before-surface")
        return (
          <DocxRuler
            key={props.state.document?.documentId}
            {...props}
            editor={props.file.editor}
          />
        );
      if (slot === "status") return <DocxStatusWordCount {...props} />;
      return null;
    },
  };
}

export type DocxEditorProps = EditorOptions & EditorEvents<MountedEditor>;

export function DocxEditor({
  ref,
  onReady,
  onChange,
  onError,
  ...options
}: DocxEditorProps) {
  assertValidEditorInput(options, false);
  if (options.collaboration !== undefined) {
    const {
      collaboration,
      document: _doc,
      allowDropOpen: _drop,
      onSave: _save,
      ...rest
    } = options;
    return (
      <CollaborativeFormatEditor
        format="docx"
        collaboration={collaboration}
        options={rest}
        editorRef={ref}
        onReady={onReady}
        onChange={onChange}
        onError={onError}
        mountDocument={(el, document, readOnly, signal) =>
          mountProduct(
            el,
            {
              ...rest,
              document,
              signal,
              allowDropOpen: false,
              ...(readOnly ? { mode: "view" } : {}),
            },
            product,
          )
        }
      />
    );
  }
  const { collaboration: _collab, ...docOptions } = options;
  return (
    <ProductEditor
      editorRef={ref}
      product={product}
      options={docOptions}
      onReady={onReady}
      onChange={onChange}
      onError={onError}
    />
  );
}

export function mountEditor(
  container: HTMLElement,
  options: EditorOptions,
): Promise<MountedEditor> {
  assertValidEditorInput(options, false);
  if (options.collaboration !== undefined) {
    const {
      collaboration,
      document: _doc,
      allowDropOpen: _drop,
      onSave: _save,
      ...rest
    } = options;
    return mountCollaborativeFormat(
      container,
      "docx",
      collaboration,
      options,
      (el, document, readOnly) =>
        mountProduct(
          el,
          {
            ...rest,
            document,
            allowDropOpen: false,
            ...(readOnly ? { mode: "view" } : {}),
          },
          product,
        ),
    );
  }
  const { collaboration: _collab, ...docOptions } = options;
  return mountProduct(container, docOptions, product);
}
