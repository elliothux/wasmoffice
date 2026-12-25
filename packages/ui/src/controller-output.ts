import { deliverPackage } from "@wasmoffice/web-core/download";
import { documentFailure } from "@wasmoffice/web-core/connection";
import type { EditorOutput } from "@wasmoffice/web-core/editor-state";
import type { OutputProgress } from "./editor-slices.js";
import { runUiBeforeSave } from "./plugin-host.js";
import type { PdfPrinter } from "./print.js";
import { mime } from "./types.js";
import type {
  EditorHost,
  EditorOptions,
  OwnedFile,
  SavedDocument,
} from "./types.js";

export interface DeliverOutputHost<E extends EditorHost> {
  readonly isActive: (file: OwnedFile<E>) => boolean;
  assertOpen(): void;
  readConfirmed(): Promise<EditorOutput & { readonly name: string }>;
  print(bytes: Uint8Array, name: string): ReturnType<PdfPrinter["print"]>;
  markConfirmed(output: EditorOutput, source: Blob, name: string): void;
  onOriginalSaved(savedRevision: number): void;
  publishOutput(
    name: string,
    kind: string,
    destination: "download" | "host",
    pages?: OutputProgress,
  ): void;
}

export async function runEditorOutput<E extends EditorHost>(
  host: DeliverOutputHost<E>,
  kind: string,
  name: string,
  targetName: string,
  file: OwnedFile<E>,
  onSave: EditorOptions["onSave"],
): Promise<SavedDocument> {
  if (kind === "confirmed") {
    const confirmed = await host.readConfirmed();
    return deliverEditorOutput(
      host,
      confirmed,
      confirmed.name,
      kind,
      file,
      onSave,
    );
  }
  if (kind === "images" || kind === "jpegs") {
    if (!file.pageImages) throw new Error("Page images are unavailable");
    const pages = await file.pageImages(kind === "jpegs" ? "jpeg" : "png");
    const prefix = targetName.replace(/\.[^.]*$/, "");
    const digits = Math.max(2, String(pages.length).length);
    let result: SavedDocument | undefined;
    for (const [index, page] of pages.entries()) {
      result = await deliverEditorOutput(
        host,
        page,
        `${prefix}-${String(index + 1).padStart(digits, "0")}.${page.format === "jpeg" ? "jpg" : "png"}`,
        kind,
        file,
        onSave,
        {
          done: index + 1,
          total: pages.length,
          format: page.format === "jpeg" ? "JPEG" : "PNG",
        },
      );
    }
    if (!result) throw new Error("The document has no page images");
    return result;
  }
  const rawOutput = await file.output(kind).catch((error: unknown) => {
    throw kind === "original" ? documentFailure("save", error) : error;
  });
  const output =
    kind === "original" && !rawOutput.stream && !rawOutput.blob
      ? await runUiBeforeSave(file, rawOutput)
      : rawOutput;
  if (kind === "print") {
    host.assertOpen();
    await host.print(output.bytes, name);
    return Object.freeze({ ...output, name });
  }
  return deliverEditorOutput(
    host,
    output,
    name,
    kind,
    file,
    onSave,
    undefined,
    rawOutput,
  );
}

export async function deliverEditorOutput<E extends EditorHost>(
  host: DeliverOutputHost<E>,
  output: EditorOutput,
  name: string,
  kind: string,
  file: OwnedFile<E>,
  onSave: EditorOptions["onSave"],
  pages?: OutputProgress,
  receipt: EditorOutput = output,
): Promise<SavedDocument> {
  host.assertOpen();
  const result = Object.freeze({ ...output, name });
  const delivered = await deliverPackage(result, mime[output.format], onSave);
  if (!host.isActive(file)) return result;
  const source =
    kind === "original"
      ? (delivered.file ??
        output.blob ??
        (output.stream ? undefined : new Blob([new Uint8Array(output.bytes)])))
      : undefined;
  if (kind === "original" && (onSave || output.stream)) {
    await file.confirmSave?.(
      output.revision,
      output.contentRevision ?? output.revision,
      source ? { source, name } : undefined,
    );
    if (!host.isActive(file)) return result;
    file.editor.markSaved(receipt);
    host.onOriginalSaved(output.revision);
  } else if (!onSave && kind !== "confirmed") {
    file.editor.markDownloaded(receipt);
  }
  if (source) host.markConfirmed(output, source, name);
  host.publishOutput(name, kind, delivered.destination, pages);
  return result;
}
