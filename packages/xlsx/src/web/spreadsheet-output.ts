import type {
  EditorOutput,
  EditorState,
} from "@wasmoffice/web-core/editor-state";
import type { PrintOptions, XlsxQuery } from "../core/xlsx.js";
import type { SpreadsheetEditorQueue } from "./spreadsheet-editor-queue.js";
import type { SpreadsheetEditorData } from "./spreadsheet-semantics.js";
import type { SpreadsheetPrint } from "./spreadsheet-print.js";
import type { XlsxClient } from "./xlsx.js";

const maxBlobSaveBytes = 64 * 1024 * 1024;
const xlsxMime =
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";

class BlobSaveLimitError extends Error {
  constructor() {
    super(
      "Workbook save exceeds browser download memory budget; retry save to choose a destination file",
    );
    this.name = "BlobSaveLimitError";
  }
}

async function collectSaveBlob(
  stream: ReadableStream<Uint8Array>,
): Promise<Blob> {
  const reader = stream.getReader();
  const chunks: BlobPart[] = [];
  let total = 0;
  try {
    for (;;) {
      const next = await reader.read();
      if (next.done) break;
      if (next.value.byteLength > 0) {
        total += next.value.byteLength;
        if (total > maxBlobSaveBytes) {
          throw new BlobSaveLimitError();
        }
        chunks.push(next.value.slice());
      }
    }
    return new Blob(chunks, { type: xlsxMime });
  } catch (error) {
    await reader.cancel(error).catch(() => undefined);
    throw error;
  } finally {
    reader.releaseLock();
  }
}

export function createSpreadsheetOutput(host: {
  client(): XlsxClient;
  state(): XlsxQuery;
  observable(): EditorState<SpreadsheetEditorData>;
  queue: SpreadsheetEditorQueue;
  print(): SpreadsheetPrint;
  cancelPointer(): void;
  commitDraft(): Promise<void>;
  read<T>(action: () => Promise<T>): Promise<T>;
  setGridVisible(visible: boolean): void;
  focusGrid(): void;
}) {
  function read(
    format: EditorOutput["format"],
    bytes: () => Promise<Uint8Array>,
  ) {
    host.cancelPointer();
    return host.queue.run(
      async () => {
        await host.commitDraft();
        const { revision, contentRevision } = host.state();
        return host
          .observable()
          .output(
            revision,
            format,
            await bytes(),
            format === "xlsx",
            contentRevision,
          );
      },
      false,
      true,
    );
  }
  return {
    save: () => {
      host.cancelPointer();
      return host.queue.run(
        async () => {
          const client = host.client();
          let revision: number;
          let contentRevision: number;
          try {
            await host.commitDraft();
            const current = host.state();
            revision = current.revision;
            contentRevision = current.contentRevision;
            const before = await client.execute({ operation: "queryXlsx" });
            if (before.revision !== revision)
              throw new Error("Workbook changed outside this editor");
          } catch (error) {
            client.takeHostSave();
            throw error;
          }
          if (client.wantsHostSave()) {
            const fileHandle = client.takeHostSave();
            const stream = client.streamSave(revision);
            return host
              .observable()
              .output(
                revision,
                "xlsx",
                new Uint8Array(),
                true,
                contentRevision,
                undefined,
                {
                  stream,
                  ...(fileHandle ? { fileHandle } : {}),
                },
              );
          }
          if (client.isRangeBacked()) {
            const blob = await collectSaveBlob(
              client.streamSave(revision),
            ).catch((error: unknown) => {
              if (error instanceof BlobSaveLimitError) {
                client.markRequiresHostSave();
              }
              throw error;
            });
            return host
              .observable()
              .output(
                revision,
                "xlsx",
                new Uint8Array(),
                true,
                contentRevision,
                blob,
              );
          }
          const bytes = await client.execute({ operation: "saveXlsx" });
          const after = await client.execute({ operation: "queryXlsx" });
          if (after.revision !== revision)
            throw new Error("Workbook changed during native save");
          return host
            .observable()
            .output(revision, "xlsx", bytes, true, contentRevision);
        },
        false,
        true,
      );
    },
    exportCsv: (selection = false) =>
      read("csv", () =>
        host.client().execute({
          operation: "exportXlsxCsv",
          revision: host.state().revision,
          selection,
        }),
      ),
    exportPdf: (
      options: PrintOptions | null = null,
      outputBytes = host.client().inputLimits().exportBytes,
    ) =>
      read("pdf", () =>
        host.print().exportPdf(host.state(), options, outputBytes),
      ),
    printLayout: (options: PrintOptions | null = null) =>
      host.read(async () => {
        const print = host.print();
        const layout = await print.prepare(host.state(), options);
        print.show(layout);
        host.setGridVisible(false);
        host.cancelPointer();
        return layout;
      }),
    showPrintPage: (index: number) =>
      host.queue.run(async () => host.print().showPage(index)),
    closePrintPreview: () =>
      host.queue.run(async () => {
        host.print().hide();
        host.setGridVisible(true);
        host.cancelPointer();
        host.focusGrid();
      }),
  };
}
