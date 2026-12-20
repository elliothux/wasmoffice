import { output, clipboard } from "./actions.js";
import { XlsxClient, SpreadsheetEditor } from "../web/index.js";
import type { EditorOptions } from "./types.js";
import type { OwnedFile } from "./context.js";
import type { OfficeDocument } from "@wasmoffice/ui/types";
import { readFile } from "@wasmoffice/ui/file";
import {
  documentFailure,
  registerFonts,
} from "@wasmoffice/web-core/connection";
import type { DocumentStage } from "@wasmoffice/wasm/abi/session";
import { openHttpRange } from "@wasmoffice/wasm/range-source";
export async function prepareFile(
  options: EditorOptions,
  document: OfficeDocument | File,
  parent: HTMLElement,
  signal: AbortSignal,
): Promise<OwnedFile> {
  signal.throwIfAborted();
  const fromFile = document instanceof File;
  if (
    !fromFile &&
    document.url !== undefined &&
    !/\.xlsx$/i.test(document.name)
  )
    throw new Error("Remote spreadsheet input requires an XLSX document");
  if (
    !fromFile &&
    document.delimited !== undefined &&
    !/\.(csv|tsv)$/i.test(document.name)
  )
    throw new Error("Import options require CSV/TSV input in an XLSX editor");
  const surface = parent.ownerDocument.createElement("div");
  surface.className = "wasmoffice-surface";
  surface.dataset.format = "xlsx";
  Object.assign(surface.style, {
    position: "absolute",
    inset: "0",
    visibility: "hidden",
    pointerEvents: "none",
  });
  parent.append(surface);
  let client: XlsxClient | undefined;
  let file: { format: "xlsx"; editor: SpreadsheetEditor } | undefined;
  let inputLimit = 0;
  let stage: DocumentStage = "worker";
  const abort = () => client?.dispose();
  signal.addEventListener("abort", abort, { once: true });
  const profile = { ...options.resources.profile };
  try {
    const connection = (client = await XlsxClient.open(
      options.resources.engine,
      options.resources.workerUrl,
      signal,
    ));
    const budget = options.budget ?? (await connection.defaultBudget());
    const fileBudget = options.budget ?? (await connection.defaultFileBudget());
    stage = "input";
    inputLimit = Math.min(budget.fileBytes, budget.retainedBytes);
    if (
      (fromFile ? document.size : (document.bytes?.length ?? 0)) >
      (fromFile ? fileBudget.fileBytes : inputLimit)
    )
      throw new Error("Document input exceeds budget");
    stage = "open";
    const remote =
      !fromFile && document.url !== undefined
        ? await openHttpRange(
            document.url,
            fileBudget.fileBytes,
            inputLimit,
            signal,
          )
        : undefined;
    const ranged =
      remote && !(remote instanceof Uint8Array) ? remote : undefined;
    const bytesInput =
      remote instanceof Uint8Array
        ? remote
        : !fromFile
          ? document.bytes
          : undefined;
    if (ranged)
      await connection.openFile(
        ranged,
        fileBudget,
        undefined,
        undefined,
        signal,
      );
    else if (fromFile && document.size > inputLimit)
      await connection.openFile(document, fileBudget);
    else if (!fromFile && document.blank)
      await connection.execute({ operation: "createXlsx", budget });
    else if (!fromFile && /\.(csv|tsv)$/i.test(document.name))
      await connection.execute({
        operation: "importXlsxDelimited",
        bytes: bytesInput ?? new Uint8Array(),
        delimiter: /\.tsv$/i.test(document.name) ? "\t" : ",",
        budget,
        options: document.delimited,
      });
    else {
      const bytes = fromFile ? await readFile(document, signal) : bytesInput;
      if (!bytes) throw new Error("Document input bytes are required");
      await connection.execute({
        operation: "openXlsx",
        bytes,
        budget,
      });
    }
    stage = "font";
    await registerFonts(connection, options.resources.fonts, signal);
    await connection.enableRecovery({
      format: "xlsx",
      name: document.name,
      source: fromFile ? document : (remote ?? document.bytes),
      profile,
      scope: options.recovery,
      signal,
    });
    stage = "layout";
    file = {
      format: "xlsx",
      editor: await SpreadsheetEditor.mount(surface, connection, profile),
    };

    signal.throwIfAborted();
    let cleanup: Promise<void> | undefined;
    const opened = file;
    return {
      ...opened,
      ...(remote instanceof Uint8Array ? { originalBytes: remote } : {}),
      originalName: document.name.replace(/\.(csv|tsv)$/i, ".xlsx"),
      imported: /\.(csv|tsv)$/i.test(document.name),
      draftCanSave: true,
      cancelDraft: () => opened.editor.cancelDraft(),
      navigate: (index) => {
        return opened.editor.showPrintPage(index);
      },
      recover: async () => {
        await connection.recoverWorker();
        await opened.editor.refresh();
      },
      recoveryStatus: () => connection.recoveryStatus(),
      subscribeRecovery: (listener) => connection.subscribeRecovery(listener),
      confirmSave: (...args) => connection.confirmRecoverySave(...args),
      output: (kind) => output(opened.editor, kind),
      clipboard: () => clipboard(opened.editor),
      surface,
      inputLimit,
      fileInputLimit: fileBudget.fileBytes,
      delimitedInputLimit: Math.min(
        inputLimit,
        opened.editor.inputLimits.delimitedBytes,
      ),
      dispose() {
        cleanup ??= (async () => {
          try {
            await opened.editor.dispose();
          } finally {
            connection.dispose();
            surface.remove();
          }
        })();
        return cleanup;
      },
    };
  } catch (error) {
    try {
      await file?.editor.dispose();
    } finally {
      client?.dispose();
      surface.remove();
    }
    signal.throwIfAborted();
    throw documentFailure(stage, error);
  } finally {
    signal.removeEventListener("abort", abort);
  }
}
