import { output, clipboard } from "./actions.js";
import { PdfClient, PdfEditor } from "../web/index.js";
import type { EditorOptions } from "./types.js";
import type { OwnedFile } from "./context.js";
import type { OfficeDocument } from "@wasmoffice/ui/types";
import { openWithPassword, readFile } from "@wasmoffice/ui/file";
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
  if (!fromFile && document.delimited !== undefined)
    throw new Error("Import options require CSV/TSV input in an XLSX editor");
  const surface = parent.ownerDocument.createElement("div");
  surface.className = "wasmoffice-surface";
  surface.dataset.format = "pdf";
  Object.assign(surface.style, {
    position: "absolute",
    inset: "0",
    visibility: "hidden",
    pointerEvents: "none",
  });
  parent.append(surface);
  let client: PdfClient | undefined;
  let file: { format: "pdf"; editor: PdfEditor } | undefined;
  let inputLimit = 0;
  let stage: DocumentStage = "worker";
  const abort = () => client?.dispose();
  signal.addEventListener("abort", abort, { once: true });
  const profile = { ...options.resources.profile };
  try {
    const connection = (client = await PdfClient.open(
      options.resources.engine,
      options.resources.workerUrl,
      signal,
    ));
    const budget = options.budget ?? (await connection.defaultBudget());
    const fileBudget =
      options.fileBudget ??
      options.budget ??
      (await connection.defaultFileBudget());
    stage = "input";
    inputLimit = budget.fileBytes;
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
    if (ranged) await connection.openFile(ranged, fileBudget, signal);
    else if (fromFile && document.size > inputLimit)
      await connection.openFile(document, fileBudget, signal);
    else if (!fromFile && document.blank)
      await connection.execute({
        operation: "createPdf",
        width: 595,
        height: 842,
        budget,
      });
    else {
      const bytes = fromFile ? await readFile(document, signal) : bytesInput;
      if (!bytes) throw new Error("PDF input bytes are required");
      await openWithPassword(
        parent,
        "PDF",
        options.locale === "zh-CN",
        signal,
        (password) =>
          connection.execute({
            operation: "openPdf",
            bytes,
            budget,
            ...(password === undefined ? {} : { password }),
          }),
      );
    }
    stage = "font";
    await registerFonts(connection, options.resources.fonts, signal);
    await connection.enableRecovery({
      format: "pdf",
      name: document.name,
      source: fromFile ? document : (remote ?? document.bytes),
      profile,
      scope: options.recovery,
      signal,
    });
    stage = "layout";
    file = {
      format: "pdf",
      editor: await PdfEditor.create(surface, connection, profile, signal),
    };

    signal.throwIfAborted();
    let cleanup: Promise<void> | undefined;
    const opened = file;
    return {
      ...opened,
      ...(remote instanceof Uint8Array ? { originalBytes: remote } : {}),
      originalName: document.name,
      imported: !fromFile && document.blank === true,
      get draftCanSave() {
        return opened.editor.inlineDraftCanSave;
      },
      cancelDraft: () => opened.editor.cancelDraft(),
      navigate: (index) => {
        const target = opened.editor.snapshot.pages[index];
        if (target) return opened.editor.goToPage(target.id);
      },
      recover: async () => {
        await connection.recoverWorker();
        await opened.editor.refresh();
      },
      recoveryStatus: () => connection.recoveryStatus(),
      subscribeRecovery: (listener) => connection.subscribeRecovery(listener),
      confirmSave: (...args) => connection.confirmRecoverySave(...args),
      output: (kind) => output(opened.editor, kind),
      armHostSave: (name: string) =>
        connection.armHostSave(name, options.onSave !== undefined),
      clipboard: () => clipboard(opened.editor),
      pageImages: (format) => opened.editor.operations.exportPageImages(format),
      surface,
      inputLimit,
      fileInputLimit: fileBudget.fileBytes,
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
