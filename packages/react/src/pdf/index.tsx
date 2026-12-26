import type { PdfEditor as PdfHost } from "@wasmoffice/pdf/web";
import { observePdf, pdfCatalog } from "./editor-observers.js";
import { propertyTask } from "./panels.js";
import { mountProduct, ProductEditor } from "@wasmoffice/ui";
import { PdfMarqueeBanner, PdfNavigationBar } from "./pdf-view-controls.js";
import type {
  EditorEvents,
  Locale,
  OpenDocumentOptions,
  Product,
} from "@wasmoffice/ui/types";
import { pdfReason } from "./pdf-messages.js";
export { pdfReason as localizeError } from "./pdf-messages.js";
import { prepareFile } from "./file.js";
import {
  FormatCommands,
  Properties,
  pdfTabs,
  pdfContextActions,
  pdfFileActions,
} from "./panels.js";
import { PageList } from "./pdf-pages.js";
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
    ...(base.fileBudget !== undefined ? { fileBudget: base.fileBudget } : {}),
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
): Product<PdfHost> & { format: "pdf" } {
  return {
    format: "pdf",
    observe: observePdf,
    catalog: pdfCatalog,
    activeTask: (editor) => propertyTask(editor.getSnapshot().data.property),
    canCreate: true,
    localizeError: pdfReason,
    delimited: false,
    accept: ".pdf",
    readLabel: true,
    extraTabs: true,
    addressStatus: false,
    editReadOnly: false,
    outputs: [
      { kind: "png", label: "exportPagePng" },
      { kind: "jpeg", label: "exportPageJpeg" },
      { kind: "images", label: "exportPageImages" },
      { kind: "jpegs", label: "exportPageJpegs" },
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
    tabs: () => pdfTabs,
    fileActions: pdfFileActions,
    contextActions: pdfContextActions,
    render(slot, props) {
      if (pdfTabs.some((tab) => tab.id === slot))
        return <FormatCommands {...props} tab={slot} />;
      if (slot === "properties")
        return <Properties key={props.state.document?.documentId} {...props} />;
      if (slot === "navigation") return <PdfNavigationBar {...props} />;
      if (slot === "before-surface") return <PdfMarqueeBanner {...props} />;
      if (slot === "pages-list") return <PageList {...props} />;
      return null;
    },
  };
}

export type PdfEditorProps = EditorOptions & EditorEvents<MountedEditor>;

export function PdfEditor({
  ref,
  onReady,
  onChange,
  onError,
  ...options
}: PdfEditorProps) {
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
        format="pdf"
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
      "pdf",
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
