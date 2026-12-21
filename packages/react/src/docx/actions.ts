import type { DocumentEditor } from "@wasmoffice/docx/web";
import { pasteDocxSelection } from "@wasmoffice/docx/web";
import type { EditorOutput } from "@wasmoffice/web-core/editor-state";
import type { ClipboardActions } from "@wasmoffice/ui/types";
export async function output(
  editor: DocumentEditor,
  kind: string,
): Promise<EditorOutput> {
  switch (kind) {
    case "original":
      return editor.saveDocx();
    case "print":
    case "pdf":
    case "pdf-current":
      return editor.exportPdf();
    case "png":
      return editor.exportPng();
    case "html":
      return editor.exportHtml();
    case "markdown":
      return editor.exportMarkdown();
    default:
      throw new Error("Unsupported document output");
  }
}
export function clipboard(editor: DocumentEditor): ClipboardActions {
  return {
    canCopy: true,
    textMode: true,
    readOnly: !!editor.getSnapshot().readOnlyReason,
    richText: true,
    cut: () => editor.copy(true),
    paste: (text, format, mode) =>
      format === "html"
        ? editor.clipboard.pasteHtml(text, mode)
        : format === "markdown"
          ? editor.clipboard.pasteMarkdown(text, mode)
          : editor.paste(text),
    pasteClipboard: () => pasteDocxSelection(editor),
  };
}
