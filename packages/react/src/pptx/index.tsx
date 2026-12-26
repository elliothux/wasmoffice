import { pptxReason } from "@wasmoffice/pptx/web";
export { pptxReason as localizeError } from "@wasmoffice/pptx/web";
import { observePptx, pptxCatalog } from "./editor-observers.js";
import type { PresentationEditor } from "@wasmoffice/pptx/web";
import { mountProduct, ProductEditor } from "@wasmoffice/ui";
import { Navigation } from "@wasmoffice/ui/panels";
import { messages } from "@wasmoffice/ui/messages";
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
  pptxTabs,
  pptxContextActions,
} from "./panels.js";
import { PptxSlideList } from "./pptx-slides.js";
import { PptxNotesBar } from "./pptx-page.js";
import { PptxPresent } from "./pptx-show.js";
import { pptxTextToggles } from "./pptx-format.js";
import type {
  DocumentEditorOptions,
  EditorOptions,
  MountedEditor,
} from "./types.js";
export type * from "./types.js";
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
): Product<PresentationEditor> & { format: "pptx" } {
  return {
    format: "pptx",
    observe: observePptx,
    catalog: pptxCatalog,
    localizeError: pptxReason,
    canCreate: true,
    delimited: false,
    accept: ".pptx",
    readLabel: false,
    extraTabs: false,
    addressStatus: false,
    editReadOnly: false,
    outputs: [
      { kind: "pdf", label: "exportAll" },
      { kind: "pdf-current", label: "exportCurrent" },
      { kind: "png", label: "exportPng" },
      { kind: "images", label: "exportSlideImages" },
      { kind: "jpeg", label: "exportJpeg" },
      { kind: "jpegs", label: "exportSlideJpegs" },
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
    reservedCommandIds: pptxTextToggles,
    reservedCommandShortcuts: ["B", "I", "U"],
    commands({ state, file, disabled }) {
      const t = messages(state.locale);
      const { editor } = file;
      const format = editor.getSnapshot().data.formatting;
      const reason =
        state.mode === "view"
          ? t.viewOnly
          : pptxReason(state.locale, format.reason) ||
            (disabled || state.saving || state.document?.blocking
              ? t.commandUnavailable
              : "");
      return pptxTextToggles.map((id) => ({
        id,
        label: t[id],
        ...(id === "strike"
          ? { icon: "strikethrough" }
          : { icon: id, shortcut: id[0]!.toUpperCase() }),
        pressed: format[id] ?? "mixed",
        ...(reason ? { disabledReason: reason } : {}),
        run: (verify) =>
          editor.editObjects(
            { action: "textFormat", format: { [id]: format[id] !== true } },
            verify,
          ),
      }));
    },
    selectionKey: (editor) =>
      JSON.stringify(editor.getSnapshot().data.selection),
    tabs: pptxTabs,
    contextActions: pptxContextActions,
    render(slot, props) {
      if (pptxTabs(props).some((tab) => tab.id === slot))
        return <FormatCommands {...props} tab={slot} />;
      if (slot === "properties")
        return <Properties key={props.state.document?.documentId} {...props} />;
      if (slot === "navigation") return <Navigation {...props} />;
      if (slot === "pages-list") return <PptxSlideList {...props} />;
      if (slot === "below-surface") return <PptxNotesBar {...props} />;
      if (slot === "actions") return <PptxPresent {...props} />;
      return null;
    },
  };
}

export type PptxEditorProps = EditorOptions & EditorEvents<MountedEditor>;

export function PptxEditor({
  ref,
  onReady,
  onChange,
  onError,
  ...options
}: PptxEditorProps) {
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
        format="pptx"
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
      "pptx",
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
