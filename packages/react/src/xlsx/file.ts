import { resolveBrowserResources } from "@wasmoffice/wasm/assets";
import { output, clipboard } from "./actions.js";
import { XlsxClient, SpreadsheetEditor } from "@wasmoffice/xlsx/web";
import type { EditorOptions } from "./types.js";
import type { OwnedFile } from "./context.js";
import {
  collectEditorFontFamilies,
  type OfficeDocument,
  type ResolvedDocumentInput,
} from "@wasmoffice/ui/types";
import { checkDocumentInput, resolveDocumentInput } from "@wasmoffice/ui/file";
import {
  documentFailure,
  initializeFontPull,
} from "@wasmoffice/web-core/connection";
import {
  DocumentError,
  type DocumentStage,
} from "@wasmoffice/wasm/abi/session";
import {
  buildCommitEventFromResult,
  toCommandRecord,
  validateRewrittenSessionCommand,
  type PluginHost,
} from "@wasmoffice/web-core/plugins";
import type { RequestOptions } from "@wasmoffice/web-core/protocol";
import type { XlsxCommand, XlsxResult } from "@wasmoffice/xlsx/headless";

export async function prepareFile(
  options: EditorOptions,
  document: OfficeDocument | File,
  parent: HTMLElement,
  signal: AbortSignal,
  pinned?: ResolvedDocumentInput,
): Promise<OwnedFile> {
  signal.throwIfAborted();
  const fromFile = document instanceof File;
  const detectedXlsx = pinned?.detectedFormat === "xlsx";
  const isDelimitedName = /\.(csv|tsv)$/i.test(document.name);
  const isDelimited = !detectedXlsx && isDelimitedName;
  const initialBytes =
    !pinned && !fromFile && document.bytes ? document.bytes.slice() : undefined;
  if (
    !detectedXlsx &&
    !fromFile &&
    document.url !== undefined &&
    !/\.xlsx$/i.test(document.name)
  )
    throw new Error("Remote spreadsheet input requires an XLSX document");
  if (!fromFile && document.delimited !== undefined && !isDelimited)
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
  try {
    stage = "engine";
    const resources = await resolveBrowserResources(
      "xlsx",
      options.resources,
      signal,
    );
    stage = "worker";
    const connection = (client = await XlsxClient.open(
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
    const { source, ranged, bytes, originalBytes, contentVersion } =
      await resolveDocumentInput(
        document,
        fileBudget.fileBytes,
        inputLimit,
        signal,
        pinned,
        initialBytes,
      );
    if (ranged)
      await connection.openFile(
        ranged,
        fileBudget,
        undefined,
        undefined,
        ranged instanceof File ? undefined : signal,
      );
    else if (!fromFile && document.blank)
      await connection.execute({ operation: "createXlsx", budget });
    else if (!fromFile && isDelimited)
      await connection.execute({
        operation: "importXlsxDelimited",
        bytes: bytes ?? new Uint8Array(),
        delimiter: /\.tsv$/i.test(document.name) ? "\t" : ",",
        budget,
        options: document.delimited,
      });
    else {
      if (!bytes) throw new Error("Document input bytes are required");
      await connection.execute({
        operation: "openXlsx",
        bytes,
        budget,
      });
    }
    stage = "font";
    const catalogFamilies = await initializeFontPull(
      connection,
      {
        ...(resources.fontSources !== undefined
          ? { fontSources: resources.fontSources }
          : {}),
        ...(resources.fontPolicy !== undefined
          ? { fontPolicy: resources.fontPolicy }
          : {}),
        ...(resources.fontsManifestUrl !== undefined
          ? { fontsManifestUrl: resources.fontsManifestUrl }
          : {}),
        ...(resources.bundledFontsManifestSha256 !== undefined
          ? {
              bundledFontsManifestSha256: resources.bundledFontsManifestSha256,
            }
          : {}),
      },
      resources.fonts,
      signal,
    );
    const fontFamilies = collectEditorFontFamilies({
      catalogFamilies,
      policyAliases: resources.fontPolicy?.aliases,
    });
    const recoveryStatus = await connection.enableRecovery({
      format: "xlsx",
      name: document.name,
      source,
      scope: options.recovery,
      signal,
    });
    stage = "layout";
    file = {
      format: "xlsx",
      editor: await SpreadsheetEditor.mount(surface, connection),
    };
    if (contentVersion !== undefined) {
      file.editor.setContentVersion(contentVersion);
    }
    if (recoveryStatus.replayed) {
      file.editor.setRecoveredFromJournal(true);
    }
    file.editor.setRevealPolicy(options.revealPolicy);

    signal.throwIfAborted();
    let cleanup: Promise<void> | undefined;
    const opened = file;
    return {
      ...opened,
      ...(originalBytes ? { originalBytes } : {}),
      fontFamilies,
      originalName: isDelimited
        ? document.name.replace(/\.(csv|tsv)$/i, ".xlsx")
        : document.name,
      imported: isDelimited || pinned?.imported === true,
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
      isReplaying: () => connection.isReplaying,
      queryReadOnly: async <R = unknown>(
        command: Readonly<Record<string, unknown>>,
        queryOptions?: { readonly signal?: AbortSignal | undefined },
      ): Promise<R> => {
        const raw = await connection.execute(
          command as Parameters<typeof connection.execute>[0],
          queryOptions?.signal ? { signal: queryOptions.signal } : undefined,
        );
        return raw as R;
      },
      previewTransaction: (label, fn) =>
        connection.previewTransaction(label, fn, {
          revision: opened.editor.getSnapshot().revision,
        }),
      commitPreview: async (preview) => {
        const result = await connection.commitPreview(preview, {
          revision: opened.editor.getSnapshot().revision,
        });
        if (result.committed && result.changed) await opened.editor.refresh();
        return result;
      },
      attachPluginBridge: (host: PluginHost) => {
        let active = true;
        const previousExecute = connection.execute;
        const boundExecute = previousExecute.bind(connection);
        const wrappedExecute = async <C extends XlsxCommand>(
          command: C,
          requestOptions?: RequestOptions,
        ): Promise<XlsxResult<C>> => {
          let effective: C = command;
          if (!connection.isReplaying && host.hasBeforeCommand) {
            const decision = await host.runBeforeCommand(
              toCommandRecord(command),
              (rewritten) =>
                validateRewrittenSessionCommand(
                  "xlsx",
                  command.operation,
                  rewritten,
                ),
            );
            if (decision.action === "reject") {
              throw new DocumentError(
                "forbidden-operation",
                decision.reason,
                "",
                -1,
              );
            }
            const validated: { readonly operation: string } =
              validateRewrittenSessionCommand(
                "xlsx",
                command.operation,
                decision.command,
              );
            effective = validated as C;
          }
          const result = await boundExecute(effective, requestOptions);
          if (!connection.isReplaying && host.hasOnCommit) {
            const event = buildCommitEventFromResult(
              "xlsx",
              effective.operation,
              result,
            );
            if (event) host.emitCommit(event);
          }
          return result;
        };
        connection.execute = wrappedExecute;
        return () => {
          if (!active) return;
          active = false;
          if (connection.execute === wrappedExecute) {
            connection.execute = previousExecute;
          }
        };
      },
      confirmSave: (...args) => connection.confirmRecoverySave(...args),
      output: (kind) => output(opened.editor, kind),
      armHostSave: (name: string) =>
        connection.armHostSave(name, options.onSave !== undefined),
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
