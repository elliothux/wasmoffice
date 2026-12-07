import type { CommonOptions, EditorDocument } from "@wasmoffice/ui/types";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import { documentErrorMessage } from "@wasmoffice/web-core/document-error-message";
import type { MountedEditor as DocxEditor } from "@wasmoffice/docx/react";
import type { MountedEditor as XlsxEditor } from "@wasmoffice/xlsx/react";
import type { MountedEditor as PptxEditor } from "@wasmoffice/pptx/react";
import type { MountedEditor as PdfEditor } from "@wasmoffice/pdf/react";
export type MountedEditor = DocxEditor | XlsxEditor | PptxEditor | PdfEditor;

export async function previewErrorMessage(
  format: string | undefined,
  error: unknown,
) {
  const message = error instanceof Error ? error.message : String(error);
  const locale = "zh-CN";
  // Opening can fail while loading a format module. Keep the original failure visible.
  let localize: ((locale: "zh-CN", detail: string) => string) | undefined;
  try {
    if (format === "docx")
      localize = (await import("@wasmoffice/docx/react/docx-message"))
        .docxMessage;
    if (format === "pptx")
      localize = (await import("@wasmoffice/pptx/web/presentation-messages"))
        .pptxReason;
    if (format === "xlsx")
      localize = (await import("@wasmoffice/xlsx/react/xlsx-message"))
        .xlsxMessage;
    if (format === "pdf")
      localize = (await import("@wasmoffice/pdf/react/pdf-messages")).pdfReason;
  } catch {
    return documentErrorMessage(locale, message);
  }
  return documentErrorMessage(
    locale,
    message,
    (detail) => localize?.(locale, detail) ?? detail,
  );
}
export type EditorOptions = CommonOptions &
  (
    | { format: "pptx" | "pdf"; document: EditorDocument | File }
    | {
        format: Exclude<EditorFormat, "pptx" | "pdf">;
        document: EditorDocument;
      }
  );
export async function mountEditor(
  container: HTMLElement,
  options: EditorOptions,
): Promise<MountedEditor> {
  switch (options.format) {
    case "docx":
      return (await import("@wasmoffice/docx/react")).mountEditor(
        container,
        options,
      );
    case "xlsx":
      return (await import("@wasmoffice/xlsx/react")).mountEditor(
        container,
        options,
      );
    case "pptx":
      return (await import("@wasmoffice/pptx/react")).mountEditor(
        container,
        options,
      );
    case "pdf":
      return (await import("@wasmoffice/pdf/react")).mountEditor(
        container,
        options,
      );
  }
}
