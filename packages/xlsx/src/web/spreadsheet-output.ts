import type {
  EditorOutput,
  EditorState,
} from "@open-document/web-core/editor-state";
import type { PrintOptions, XlsxQuery } from "../core/xlsx.js";
import type { SpreadsheetEditorQueue } from "./spreadsheet-editor-queue.js";
import type { SpreadsheetEditorData } from "./spreadsheet-semantics.js";
import type { SpreadsheetPrint } from "./spreadsheet-print.js";
import type { XlsxClient } from "./xlsx.js";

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
    save: () =>
      read("xlsx", async () => {
        const client = host.client();
        const { revision } = host.state();
        const before = await client.execute({ operation: "queryXlsx" });
        if (before.revision !== revision)
          throw new Error("Workbook changed outside this editor");
        const bytes = await client.execute({ operation: "saveXlsx" });
        const after = await client.execute({ operation: "queryXlsx" });
        if (after.revision !== revision)
          throw new Error("Workbook changed during native save");
        return bytes;
      }),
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
