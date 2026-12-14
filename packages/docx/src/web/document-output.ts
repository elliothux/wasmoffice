import type { FoundationClient } from "./foundation.js";
import { DocumentError, type EditState } from "../core/foundation.js";
import type {
  EditorOutput,
  EditorState,
} from "@wasmoffice/web-core/editor-state";
import { downloadBytes, docxContentType } from "@wasmoffice/web-core/download";
import type { PageCanvas } from "./page-canvas.js";
import type { PageLayout } from "../core/preview.js";

type DocxOutputFormat = "docx" | "pdf" | "png" | "images" | "html" | "markdown";

export function createDocxOutputs(
  client: () => FoundationClient,
  surface: () => PageCanvas,
  observable: () => EditorState<EditState>,
  assertOpen: () => void,
  finishTyping: () => void,
  current: () => { revision: number; layout: PageLayout; page: number },
  run: (
    operation: () => Promise<readonly EditorOutput[]>,
    format: DocxOutputFormat,
  ) => Promise<readonly EditorOutput[]>,
  canReport: () => boolean,
) {
  const output = (
    format: DocxOutputFormat,
    outputBytes = client().inputLimits().exportBytes,
    scale = 1,
  ) => {
    finishTyping();
    return run(() => {
      const { revision, layout, page } = current();
      return docxOutputs(
        client(),
        revision,
        layout,
        surface(),
        page,
        format,
        outputBytes,
        scale,
        observable(),
        assertOpen,
      );
    }, format);
  };
  const saveDocx = async () => (await output("docx"))[0]!;
  const exportPdf = async (bytes?: number) => (await output("pdf", bytes))[0]!;
  const download = (result: EditorOutput, filename: string) => {
    assertOpen();
    downloadDocxOutput(result, filename, observable(), canReport());
  };
  return {
    saveDocx,
    exportPdf,
    exportHtml: async (bytes?: number) => (await output("html", bytes))[0]!,
    exportMarkdown: async (bytes?: number) =>
      (await output("markdown", bytes))[0]!,
    exportPng: async (scale = 1, bytes?: number) =>
      (await output("png", bytes, scale))[0]!,
    exportPageImages: (scale = 1, bytes?: number) =>
      output("images", bytes, scale),
    downloadPdf: async (filename = "document.pdf", bytes?: number) =>
      download(await exportPdf(bytes), filename),
    downloadDocx: async (filename = "document.docx") =>
      download(await saveDocx(), filename),
  };
}

async function checkedDocxOutputState(
  client: FoundationClient,
  revision: number,
  assertOpen: () => void,
): Promise<EditState> {
  const current = await client.execute({ operation: "editState" });
  assertOpen();
  if (current.revision !== revision)
    throw new DocumentError(
      "revision-conflict",
      "Document changed outside this editor",
      "",
      -1,
    );
  if (current.compositionId !== null || current.drawingGestureId !== null)
    throw new DocumentError(
      "busy",
      "Complete or cancel pending edits before output",
      "",
      -1,
    );
  return current;
}

async function docxOutputs(
  client: FoundationClient,
  expectedRevision: number,
  layout: PageLayout,
  surface: PageCanvas,
  page: number,
  format: DocxOutputFormat,
  outputBytes: number,
  scale: number,
  observable: EditorState<EditState>,
  assertOpen: () => void,
): Promise<readonly EditorOutput[]> {
  const { revision, contentRevision } = await checkedDocxOutputState(
    client,
    expectedRevision,
    assertOpen,
  );
  const buffers: Uint8Array[] = [];
  if (format === "png" || format === "images") {
    if (layout.revision !== revision)
      throw new Error("Page layout is stale; refresh before exporting");
    if (layout.diagnostics.length)
      throw new Error(
        `PNG requires supported layout: ${layout.diagnostics.join("; ")}`,
      );
    if (format === "images" && layout.paintedPages)
      layout = await surface.show(layout);
    const maxOutputBytes = client.inputLimits().exportBytes;
    let remaining = outputBytes;
    const pages = format === "images" ? layout.regions.keys() : [page];
    for (const index of pages) {
      assertOpen();
      if (remaining === 0) throw new Error("PNG pages exceed byte budget");
      const bytes = await surface.exportImage(
        layout,
        index,
        scale,
        remaining,
        maxOutputBytes,
      );
      assertOpen();
      remaining -= bytes.byteLength;
      buffers.push(bytes);
    }
  } else {
    buffers.push(
      format === "docx"
        ? await client.execute({ operation: "saveDocx" })
        : format === "html" || format === "markdown"
          ? await client.execute({
              operation: "exportMarkup",
              revision: revision,
              format: format,
              outputBytes: outputBytes,
            })
          : await client.execute({
              operation: "exportPdf",
              outputBytes: outputBytes,
              layoutId: layout.id,
            }),
    );
  }
  assertOpen();
  return Object.freeze(
    buffers.map((bytes) =>
      observable.output(
        revision,
        format === "images" ? "png" : format,
        bytes,
        format === "docx",
        contentRevision,
      ),
    ),
  );
}

function downloadDocxOutput(
  output: EditorOutput,
  filename: string,
  observable: EditorState<EditState>,
  reportFailure: boolean,
): void {
  try {
    downloadBytes(
      output.bytes,
      output.format === "docx"
        ? docxContentType
        : output.format === "html"
          ? "text/html;charset=utf-8"
          : output.format === "markdown"
            ? "text/markdown;charset=utf-8"
            : "application/pdf",
      filename,
    );
  } catch (error) {
    if (reportFailure)
      observable.update({
        error: "Download failed. The document can be saved again.",
      });
    throw error;
  }
  observable.markDownloaded(output);
}
