import type { PptxPrintPaper } from "../core/pptx-output.js";
import type { PptxQuery, PptxLayout } from "../core/pptx.js";
import type {
  EditorOutput,
  EditorState,
} from "@wasmoffice/web-core/editor-state";
import type { PptxClient } from "./pptx.js";
import type { PresentationCanvas } from "./presentation-canvas.js";

type OutputFormat = "pptx" | "pdf" | "png" | "jpeg" | "images" | "jpegs";

export function createPresentationOutputs(
  run: (
    format: OutputFormat,
    outputBytes?: number,
    scale?: number,
    all?: boolean,
    hidden?: boolean,
    paper?: PptxPrintPaper,
  ) => Promise<readonly EditorOutput[]>,
) {
  return {
    save: async () => (await run("pptx"))[0]!,
    exportPdf: async (
      all = true,
      hidden = false,
      outputBytes?: number,
      paper?: PptxPrintPaper,
    ) => (await run("pdf", outputBytes, 1, all, hidden, paper))[0]!,
    exportPng: async (scale = 1, outputBytes?: number) =>
      (await run("png", outputBytes, scale))[0]!,
    exportJpeg: async (scale = 1, outputBytes?: number) =>
      (await run("jpeg", outputBytes, scale))[0]!,
    exportPageImages(
      scale = 1,
      outputBytes?: number,
      hidden = false,
      format: "png" | "jpeg" = "png",
    ) {
      if (format !== "png" && format !== "jpeg")
        return Promise.reject(new Error("Unsupported image output format"));
      return run(
        format === "jpeg" ? "jpegs" : "images",
        outputBytes,
        scale,
        true,
        hidden,
      );
    },
  };
}

export async function presentationOutputs(
  client: PptxClient,
  surface: PresentationCanvas,
  state: PptxQuery,
  layout: PptxLayout | undefined,
  profile: Record<string, string>,
  format: OutputFormat,
  all: boolean,
  hidden: boolean,
  outputBytes: number,
  scale: number,
  observable: EditorState<PptxQuery>,
  closed: () => boolean,
  paper?: PptxPrintPaper,
): Promise<readonly EditorOutput[]> {
  const assertOpen = () => {
    if (closed()) throw new Error("Editor is disposed");
  };
  const revision = state.revision;
  let buffers: Uint8Array[];
  const collection = format === "images" || format === "jpegs";
  const imageFormat = format === "jpeg" || format === "jpegs" ? "jpeg" : "png";
  if (collection)
    buffers = await surface.exportPageImages(
      client,
      state,
      profile,
      scale,
      outputBytes,
      hidden,
      assertOpen,
      imageFormat,
    );
  else if (format === "png" || format === "jpeg") {
    if (!layout) throw new Error("Slide layout is unavailable");
    buffers = [
      await surface.exportSlideImage(
        layout,
        state,
        scale,
        outputBytes,
        client.inputLimits().exportBytes,
        format,
      ),
    ];
  } else if (format === "pdf")
    buffers = [
      await surface.exportPdf(
        client,
        revision,
        profile,
        all,
        hidden,
        outputBytes,
        paper,
      ),
    ];
  else if (client.wantsHostSave()) {
    const fileHandle = client.takeHostSave();
    const stream = client.streamSave(revision);
    assertOpen();
    return Object.freeze([
      observable.output(
        revision,
        format,
        new Uint8Array(),
        true,
        state.contentRevision,
        undefined,
        {
          stream,
          ...(fileHandle ? { fileHandle } : {}),
        },
      ),
    ]);
  } else {
    const saved: unknown = await client.execute({
      operation: "savePptx",
      revision,
    });
    if (saved instanceof Blob) {
      assertOpen();
      return Object.freeze([
        observable.output(
          revision,
          format,
          new Uint8Array(),
          true,
          state.contentRevision,
          saved,
        ),
      ]);
    }
    if (!(saved instanceof Uint8Array))
      throw new Error("Presentation save is not bytes");
    buffers = [saved];
  }
  if (collection) assertOpen();
  return Object.freeze(
    buffers.map((bytes) =>
      observable.output(
        revision,
        collection ? imageFormat : format,
        bytes,
        true,
        state.contentRevision,
      ),
    ),
  );
}
