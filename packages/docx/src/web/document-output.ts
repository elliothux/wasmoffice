import type { FoundationClient } from "./foundation.js";
import { DocumentError, type EditState } from "../core/foundation.js";
import type {
  EditorOutput,
  EditorState,
} from "@open-document/web-core/editor-state";
import {
  downloadBytes,
  docxContentType,
} from "@open-document/web-core/download";
import type { CanvasSurface } from "@open-document/web-core/canvas-surface";
import type { PageLayout } from "../core/preview.js";

async function checkedDocxOutputState(
  client: FoundationClient,
  revision: number,
  assertOpen: () => void,
): Promise<EditState> {
  const current = await client.execute({ operation: "editState" });
  assertOpen();
  if (current.revision !== revision)
    throw new Error("Document changed outside this editor");
  if (current.compositionId !== null || current.drawingGestureId !== null)
    throw new DocumentError(
      "busy",
      "Complete or cancel pending edits before output",
      "",
      -1,
    );
  return current;
}

export async function docxOutputs(
  client: FoundationClient,
  expectedRevision: number,
  layout: PageLayout,
  surface: CanvasSurface,
  page: number,
  format: "docx" | "pdf" | "png" | "images" | "html" | "markdown",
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

export function downloadDocxOutput(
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
