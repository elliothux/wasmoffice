import type { PdfEditor } from "@wasmoffice/pdf/web";
import type { EditorOutput } from "@wasmoffice/web-core/editor-state";
import type { ClipboardActions } from "@wasmoffice/ui/types";
export async function output(
  editor: PdfEditor,
  kind: string,
): Promise<EditorOutput> {
  if (kind === "png" || kind === "jpeg")
    return (
      await editor.operations.exportPageImages(kind, [editor.snapshot.page])
    )[0]!;
  if (kind === "html" || kind === "markdown")
    return (await editor.operations.exportText(kind)).output;
  if (kind !== "original" && kind !== "print")
    throw new Error("Unsupported PDF output");
  return editor.save();
}
export function clipboard(_editor: PdfEditor): ClipboardActions {
  return { canCopy: true, textMode: true, readOnly: false };
}
