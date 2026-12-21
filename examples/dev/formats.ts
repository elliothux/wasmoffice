import type { CommonOptions, EditorDocument } from "@wasmoffice/ui/types";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import { documentErrorMessage } from "@wasmoffice/web-core/document-error-message";
import type { MountedEditor as DocxEditor } from "@wasmoffice/react/docx";
import type { MountedEditor as XlsxEditor } from "@wasmoffice/react/xlsx";
import type { MountedEditor as PptxEditor } from "@wasmoffice/react/pptx";
import type { MountedEditor as PdfEditor } from "@wasmoffice/react/pdf";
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
      localize = (await import("@wasmoffice/react/docx")).localizeError;
    if (format === "pptx")
      localize = (await import("@wasmoffice/react/pptx")).localizeError;
    if (format === "xlsx")
      localize = (await import("@wasmoffice/react/xlsx")).localizeError;
    if (format === "pdf")
      localize = (await import("@wasmoffice/react/pdf")).localizeError;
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
      return (await import("@wasmoffice/react/docx")).mountEditor(
        container,
        options,
      );
    case "xlsx":
      return (await import("@wasmoffice/react/xlsx")).mountEditor(
        container,
        options,
      );
    case "pptx":
      return (await import("@wasmoffice/react/pptx")).mountEditor(
        container,
        options,
      );
    case "pdf":
      return (await import("@wasmoffice/react/pdf")).mountEditor(
        container,
        options,
      );
  }
}
