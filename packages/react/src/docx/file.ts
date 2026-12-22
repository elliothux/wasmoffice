import { resolveBrowserResources } from "@wasmoffice/wasm/assets";
import { output, clipboard } from "./actions.js";
import { FoundationClient, DocumentEditor } from "@wasmoffice/docx/web";
import type { EditorOptions } from "./types.js";
import type { OwnedFile } from "./context.js";
import type { OfficeDocument } from "@wasmoffice/ui/types";
import {
  checkDocumentInput,
  openWithPassword,
  readFile,
  resolveDocumentInput,
} from "@wasmoffice/ui/file";
import {
  documentFailure,
  registerFonts,
} from "@wasmoffice/web-core/connection";
import { computeBytesDigest } from "@wasmoffice/web-core/reveal";
import type { DocumentStage } from "@wasmoffice/wasm/abi/session";

const maxDigestFileBytes = 16 * 1024 * 1024;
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
  surface.dataset.format = "docx";
  Object.assign(surface.style, {
    position: "absolute",
    inset: "0",
    visibility: "hidden",
    pointerEvents: "none",
  });
  parent.append(surface);
  let client: FoundationClient | undefined;
  let file: { format: "docx"; editor: DocumentEditor } | undefined;
  let inputLimit = 0;
  let stage: DocumentStage = "worker";
  const abort = () => client?.dispose();
  signal.addEventListener("abort", abort, { once: true });
  let profile: Record<string, string> = {};
  try {
    stage = "engine";
    const resources = await resolveBrowserResources(
      "docx",
      options.resources,
      signal,
    );
    profile = { ...resources.profile };
    stage = "worker";
    const connection = (client = await FoundationClient.open(
      resources.engine,
      resources.workerUrl,
      signal,
    ));
    const budget = options.budget ?? (await connection.defaultBudget());
    const fileBudget = options.budget ?? (await connection.defaultFileBudget());
    stage = "input";
    inputLimit = Math.min(budget.fileBytes, budget.retainedBytes);
    checkDocumentInput(document, fileBudget.fileBytes, inputLimit);
    stage = "open";
    const { source, ranged, bytes, originalBytes } = await resolveDocumentInput(
      document,
      fileBudget.fileBytes,
      inputLimit,
      signal,
    );
    if (ranged)
      await connection.openFile(
        ranged,
        fileBudget,
        ranged instanceof File ? undefined : signal,
      );
    else if (!fromFile && document.blank)
      await connection.execute({ operation: "createDocx", budget: budget });
    else {
      if (!bytes) throw new Error("Document input bytes are required");
      await openWithPassword(
        parent,
        "DOCX",
        options.locale === "zh-CN",
        signal,
        async (password) =>
          connection.execute({
            operation: "openDocx",
            bytes,
            budget: budget,
            password: password,
          }),
      );
    }
    stage = "font";
    await registerFonts(connection, resources.fonts, signal);
    await connection.enableRecovery({
      format: "docx",
      name: document.name,
      source,
      profile,
      scope: options.recovery,
      signal,
    });
    stage = "layout";
    file = {
      format: "docx",
      editor: await DocumentEditor.create(surface, connection, profile, signal),
    };
    const digestSource = fromFile
      ? document.size <= maxDigestFileBytes
        ? (bytes ?? (await readFile(document, signal)))
        : undefined
      : document.bytes;
    if (digestSource !== undefined) {
      const digest = await computeBytesDigest(digestSource);
      signal.throwIfAborted();
      const editor = file.editor;
      if (
        "setContentVersion" in editor &&
        typeof editor.setContentVersion === "function"
      ) {
        editor.setContentVersion(digest);
      }
    }

    signal.throwIfAborted();
    let cleanup: Promise<void> | undefined;
    const opened = file;
    return {
      ...opened,
      ...(originalBytes ? { originalBytes } : {}),
      profile: Object.freeze({ ...profile }),
      originalName: document.name,
      imported: false,
      draftCanSave: false,
      navigate: (index) => {
        return opened.editor.goToPage(index);
      },
      recover: async () => {
        await connection.recoverWorker();
        await opened.editor.resume();
      },
      recoveryStatus: () => connection.recoveryStatus(),
      subscribeRecovery: (listener) => connection.subscribeRecovery(listener),
      confirmSave: (...args) => connection.confirmRecoverySave(...args),
      output: (kind) => output(opened.editor, kind),
      clipboard: () => clipboard(opened.editor),
      pageImages: () => opened.editor.exportPageImages(),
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
