import type { SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import { observeXlsx, xlsxCatalog } from "./editor-observers.js";
import { mountProduct, ProductEditor } from "@wasmoffice/ui";
import type {
  EditorEvents,
  Locale,
  OpenDocumentOptions,
  Product,
} from "@wasmoffice/ui/types";
import { xlsxMessage } from "./xlsx-message.js";
export { xlsxMessage as localizeError } from "./xlsx-message.js";
import { prepareFile } from "./file.js";
import {
  FormatCommands,
  Properties,
  Sheets,
  xlsxContextActions,
  xlsxDrawingAction,
  xlsxDrawingContextActions,
  xlsxDrawingEscape,
  xlsxTabs,
} from "./panels.js";
import { messages } from "@wasmoffice/ui/messages";
import type {
  DocumentEditorOptions,
  EditorOptions,
  MountedEditor,
} from "./types.js";
export type * from "./types.js";
import { XlsxFormula, XlsxStatistics } from "./xlsx-formula.js";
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
): Product<SpreadsheetEditor> & { format: "xlsx" } {
  return {
    format: "xlsx",
    observe: observeXlsx,
    catalog: xlsxCatalog,
    canCreate: true,
    localizeError: xlsxMessage,
    delimited: true,
    accept: ".xlsx,.csv,.tsv",
    readLabel: false,
    extraTabs: false,
    addressStatus: true,
    editReadOnly: true,
    outputs: [
      { kind: "pdf", label: "exportWorkbook" },
      { kind: "pdf-current", label: "exportCurrentSheet" },
      { kind: "csv", label: "exportCsv" },
      { kind: "csv-selection", label: "exportCsvSelection" },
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
    selectionKey: (editor) => JSON.stringify(editor.currentState.selection),
    tabs: () => xlsxTabs,
    contextActions: xlsxContextActions,
    objectAction: xlsxDrawingAction,
    objectContextActions: xlsxDrawingContextActions,
    objectClickAction: xlsxDrawingAction,
    objectEscape: xlsxDrawingEscape,
    reservedCommandIds: ["bold", "italic", "underline", "strike"],
    commands({ file, state, disabled }) {
      const t = messages(state.locale);
      const current = file.editor.currentState.formatting;
      const reason =
        state.mode === "view"
          ? t.viewOnly
          : (!file.editor.hasTextSelection &&
              xlsxMessage(state.locale, current.readOnlyReason)) ||
            (disabled ? t.commandUnavailable : "");
      return (["bold", "italic", "underline", "strike"] as const).map((id) => ({
        id,
        label: t[id],
        icon: id === "strike" ? "strikethrough" : id,
        pressed: current[id] ?? "mixed",
        ...(reason ? { disabledReason: reason } : {}),
        run: (verify) =>
          file.editor.formatCells(
            { [id]: file.editor.currentState.formatting[id] !== true },
            verify,
          ),
      }));
    },
    render(slot, props) {
      if (xlsxTabs.some((tab) => tab.id === slot))
        return <FormatCommands {...props} tab={slot} />;
      if (slot === "properties")
        return <Properties key={props.state.document?.documentId} {...props} />;
      if (slot === "before-surface")
        return (
          <XlsxFormula
            key={props.state.document?.documentId}
            {...props}
            editor={props.file.editor}
          />
        );
      if (slot === "after-surface") return <Sheets {...props} />;
      if (slot === "status")
        return (
          <XlsxStatistics state={props.state} editor={props.file.editor} />
        );
      return null;
    },
  };
}

export type XlsxEditorProps = EditorOptions & EditorEvents<MountedEditor>;

export function XlsxEditor({
  ref,
  onReady,
  onChange,
  onError,
  ...options
}: XlsxEditorProps) {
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
        format="xlsx"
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
      "xlsx",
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
export { XlsxUdfStatus, useUdfRuntimeSnapshot } from "./xlsx-udf-status.js";
