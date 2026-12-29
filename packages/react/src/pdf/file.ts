import { resolveBrowserResources } from "@wasmoffice/wasm/assets";
import { output, clipboard } from "./actions.js";
import { PdfClient, PdfEditor } from "@wasmoffice/pdf/web";
import type { EditorOptions } from "./types.js";
import type { OwnedFile } from "./context.js";
import {
  collectEditorFontFamilies,
  type OfficeDocument,
  type ResolvedDocumentInput,
} from "@wasmoffice/ui/types";
import {
  checkDocumentInput,
  openWithPassword,
  resolveDocumentInput,
} from "@wasmoffice/ui/file";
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
import type { PdfCommand, PdfResult } from "@wasmoffice/pdf/headless";

export async function prepareFile(
  options: EditorOptions,
  document: OfficeDocument | File,
  parent: HTMLElement,
  signal: AbortSignal,
  pinned?: ResolvedDocumentInput,
): Promise<OwnedFile> {
  signal.throwIfAborted();
  const fromFile = document instanceof File;
  const initialBytes =
    !pinned && !fromFile && document.bytes ? document.bytes.slice() : undefined;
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
  try {
    stage = "engine";
    const resources = await resolveBrowserResources(
      "pdf",
      options.resources,
      signal,
    );
    stage = "worker";
    const connection = (client = await PdfClient.open(
      resources.engine,
      resources.workerUrl,
      signal,
    ));
    const budget = options.budget ?? (await connection.defaultBudget());
    const fileBudget =
      options.fileBudget ??
      options.budget ??
      (await connection.defaultFileBudget());
    stage = "input";
    inputLimit = budget.fileBytes;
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
    if (ranged) await connection.openFile(ranged, fileBudget, signal);
    else if (!fromFile && document.blank)
      await connection.execute({
        operation: "createPdf",
        width: 595,
        height: 842,
        budget,
      });
    else {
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
      format: "pdf",
      name: document.name,
      source,
      scope: options.recovery,
      signal,
    });
    stage = "layout";
    file = {
      format: "pdf",
      editor: await PdfEditor.create(surface, connection, signal),
    };
    if (contentVersion !== undefined) {
      file.editor.setContentVersion(contentVersion);
    }
    if (recoveryStatus.replayed) {
      file.editor.setRecoveredFromJournal(true);
    }
    file.editor.setRevealPolicy(options.revealPolicy);
    if (options.providers !== undefined) {
      file.editor.configureProviders(options.providers);
    }

    signal.throwIfAborted();
    let cleanup: Promise<void> | undefined;
    const opened = file;
    return {
      ...opened,
      ...(originalBytes ? { originalBytes } : {}),
      fontFamilies,
      originalName: document.name,
      imported:
        (!fromFile && document.blank === true) || pinned?.imported === true,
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
      isReplaying: () => connection.isReplaying,
      queryReadOnly: async <R = unknown>(
        command: Readonly<Record<string, unknown>>,
      ): Promise<R> => {
        const raw = await connection.execute(
          command as Parameters<typeof connection.execute>[0],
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
        const wrappedExecute = async <C extends PdfCommand>(
          command: C,
          requestOptions?: RequestOptions,
        ): Promise<PdfResult<C>> => {
          let effective: C = command;
          if (!connection.isReplaying && host.hasBeforeCommand) {
            const decision = await host.runBeforeCommand(
              toCommandRecord(command),
              (rewritten) =>
                validateRewrittenSessionCommand(
                  "pdf",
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
                "pdf",
                command.operation,
                decision.command,
              );
            effective = validated as C;
          }
          const result = await boundExecute(effective, requestOptions);
          if (!connection.isReplaying && host.hasOnCommit) {
            const event = buildCommitEventFromResult(
              "pdf",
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
