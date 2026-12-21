import type { PdfEditor as PdfHost } from "@wasmoffice/pdf/web";
import { observePdf, pdfCatalog } from "./editor-observers.js";
import { propertyTask } from "./panels.js";
import { mountProduct, ProductEditor } from "@wasmoffice/ui";
import { PdfMarqueeBanner, PdfNavigationBar } from "./pdf-view-controls.js";
import type { EditorEvents, Product } from "@wasmoffice/ui/types";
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
import type { EditorOptions, MountedEditor } from "./types.js";
export type * from "./types.js";
function product(options: EditorOptions): Product<PdfHost> & { format: "pdf" } {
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
    prepare: (document, parent, signal, locale) =>
      prepareFile({ ...options, locale }, document, parent, signal),
    prepareFile: (file, parent, signal, locale) =>
      prepareFile({ ...options, locale }, file, parent, signal),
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
  return (
    <ProductEditor
      editorRef={ref}
      product={product}
      options={options}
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
  return mountProduct(container, options, product);
}
