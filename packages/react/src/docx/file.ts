import { resolveBrowserResources } from "@wasmoffice/wasm/assets";
import { engineBuildIds } from "@wasmoffice/wasm/engine-source";
import { output, clipboard } from "./actions.js";
import {
  FoundationClient,
  DocumentEditor,
  type DocxCommand,
  type DocxResult,
} from "@wasmoffice/docx/web";
import type { EditorOptions } from "./types.js";
import type { OwnedFile } from "./context.js";
import {
  collectEditorFontFamilies,
  type MarkupImportOptions,
  type OfficeDocument,
  type ResolvedDocumentInput,
} from "@wasmoffice/ui/types";
import {
  checkDocumentInput,
  importedDocxName,
  isMarkupFileName,
  openWithPassword,
  resolveDocumentInput,
} from "@wasmoffice/ui/file";
import {
  documentFailure,
  initializeFontPull,
} from "@wasmoffice/web-core/connection";
import {
  buildCommitEventFromResult,
  toCommandRecord,
  validateRewrittenSessionCommand,
} from "@wasmoffice/web-core/plugins";
import type { RecoveryScope } from "@wasmoffice/web-core/recoverable-connection";
import {
  DocumentError,
  type DocumentStage,
} from "@wasmoffice/wasm/abi/session";

type MarkupLimitFields = Omit<MarkupImportOptions, "kind">;

function pickMarkupLimits(
  options: MarkupImportOptions | undefined,
): MarkupLimitFields {
  if (!options) return {};
  return {
    ...(options.maxBytes !== undefined ? { maxBytes: options.maxBytes } : {}),
    ...(options.maxChars !== undefined ? { maxChars: options.maxChars } : {}),
    ...(options.maxDepth !== undefined ? { maxDepth: options.maxDepth } : {}),
    ...(options.maxNodes !== undefined ? { maxNodes: options.maxNodes } : {}),
    ...(options.maxParagraphs !== undefined
      ? { maxParagraphs: options.maxParagraphs }
      : {}),
    ...(options.maxImages !== undefined
      ? { maxImages: options.maxImages }
      : {}),
    ...(options.maxImageBytes !== undefined
      ? { maxImageBytes: options.maxImageBytes }
      : {}),
  };
}

function deriveMarkupRecoveryScope(
  scope: RecoveryScope | undefined,
  name: string,
  sourceIdentity: string,
  kind: "markdown" | "html",
  limits: MarkupLimitFields,
): RecoveryScope | undefined {
  if (scope === false) return false;
  const baseKey =
    typeof scope === "string"
      ? scope
      : typeof scope === "object"
        ? scope.key
        : name;
  const key = `${baseKey}:${sourceIdentity}:markup:${kind}:${JSON.stringify(limits)}:${engineBuildIds.docx}`;
  if (typeof scope === "object") {
    return { ...scope, key };
  }
  return key;
}

export async function prepareFile(
  options: EditorOptions,
  document: OfficeDocument | File,
  parent: HTMLElement,
  signal: AbortSignal,
  pinned?: ResolvedDocumentInput,
): Promise<OwnedFile> {
  signal.throwIfAborted();
  const fromFile = document instanceof File;
  const detectedFormat = pinned?.detectedFormat;
  const declaredMarkupKind = !fromFile ? document.markup?.kind : undefined;
  const isMarkup =
    detectedFormat === "markdown" ||
    detectedFormat === "html" ||
    declaredMarkupKind !== undefined ||
    (detectedFormat !== "docx" && isMarkupFileName(document.name));
  const initialBytes =
    !pinned && !fromFile && document.bytes ? document.bytes.slice() : undefined;
  if (!fromFile && document.delimited !== undefined)
    throw new Error("Import options require CSV/TSV input in an XLSX editor");
  if (detectedFormat === "docx" && declaredMarkupKind !== undefined) {
    throw new DocumentError(
      "conflict",
      `Markup kind "${declaredMarkupKind}" conflicts with detected DOCX format`,
      "",
      -1,
      "container",
    );
  }
  if (
    (detectedFormat === "markdown" || detectedFormat === "html") &&
    declaredMarkupKind !== undefined &&
    declaredMarkupKind !== detectedFormat
  ) {
    throw new DocumentError(
      "conflict",
      `Markup kind "${declaredMarkupKind}" conflicts with detected format "${detectedFormat}"`,
      "",
      -1,
      "container",
    );
  }
  if (!fromFile && document.markup !== undefined && !isMarkup) {
    throw new Error(
      "Markup import options require Markdown or HTML input in a DOCX editor",
    );
  }
  if (!fromFile && document.url !== undefined && isMarkup) {
    throw new Error("Remote document input requires a DOCX document");
  }
  if (!fromFile && document.blank && isMarkup) {
    throw new Error("Blank document creation requires a DOCX filename");
  }
  const markupKind: "markdown" | "html" | undefined = isMarkup
    ? (declaredMarkupKind ??
      (detectedFormat === "markdown" || detectedFormat === "html"
        ? detectedFormat
        : /\.html?$/i.test(document.name)
          ? "html"
          : "markdown"))
    : undefined;
  const markupLimits =
    !fromFile && isMarkup ? pickMarkupLimits(document.markup) : {};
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
  try {
    stage = "engine";
    const resources = await resolveBrowserResources(
      "docx",
      options.resources,
      signal,
    );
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
    const openFileLimit = isMarkup ? inputLimit : fileBudget.fileBytes;
    checkDocumentInput(document, openFileLimit, inputLimit);
    stage = "open";
    const { source, ranged, bytes, originalBytes, contentVersion } =
      await resolveDocumentInput(
        document,
        openFileLimit,
        inputLimit,
        signal,
        pinned,
        initialBytes,
      );
    if (isMarkup && markupKind !== undefined) {
      if (ranged || !bytes) {
        throw new Error(
          "Markup import requires in-memory document bytes within budget",
        );
      }
      await connection.execute({
        operation: "importDocxMarkup",
        budget,
        bytes,
        kind: markupKind,
        filename: document.name,
        ...markupLimits,
      });
    } else if (ranged)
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
    const recoveryScope =
      isMarkup && markupKind !== undefined
        ? deriveMarkupRecoveryScope(
            options.recovery,
            document.name,
            contentVersion ?? String(bytes?.byteLength ?? 0),
            markupKind,
            markupLimits,
          )
        : options.recovery;
    const recoveryStatus = await connection.enableRecovery({
      format: "docx",
      name: document.name,
      source,
      scope: recoveryScope,
      signal,
    });
    stage = "layout";
    file = {
      format: "docx",
      editor: await DocumentEditor.create(surface, connection, signal),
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
    let needsSaveAs = isMarkup;
    const win = parent.ownerDocument.defaultView;
    const onBeforeUnload = (event: BeforeUnloadEvent) => {
      if (!needsSaveAs) return;
      event.preventDefault();
      event.returnValue = "";
    };
    const clearBeforeUnload = () => {
      if (!needsSaveAs) return;
      needsSaveAs = false;
      win?.removeEventListener("beforeunload", onBeforeUnload);
    };
    if (needsSaveAs && win) {
      win.addEventListener("beforeunload", onBeforeUnload);
    }
    let cleanup: Promise<void> | undefined;
    const opened = file;
    return {
      ...opened,
      ...(!isMarkup && originalBytes ? { originalBytes } : {}),
      fontFamilies,
      originalName: isMarkup ? importedDocxName(document.name) : document.name,
      imported: isMarkup || pinned?.imported === true,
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
      isReplaying: () => connection.isReplaying,
      queryReadOnly: async <R = unknown>(
        command: Readonly<Record<string, unknown>>,
      ): Promise<R> => {
        const raw = await connection.execute(
          command as Parameters<typeof connection.execute>[0],
        );
        return raw as R;
      },
      previewTransaction: (label, fn, txOptions) =>
        connection.previewTransaction(label, fn, {
          revision: opened.editor.getSnapshot().revision,
          ...(txOptions?.trackingAuthor !== undefined
            ? { trackingAuthor: txOptions.trackingAuthor }
            : {}),
          ...(txOptions?.trackingDate !== undefined
            ? { trackingDate: txOptions.trackingDate }
            : {}),
        }),
      commitPreview: async (preview) => {
        const result = await connection.commitPreview(preview, {
          revision: opened.editor.getSnapshot().revision,
        });
        if (result.committed && result.changed) await opened.editor.resume();
        return result;
      },
      attachPluginBridge: (host) => {
        const hadOwn = Object.hasOwn(connection, "execute");
        const previousExecute = connection.execute;
        const executeOriginal = previousExecute.bind(connection);
        let active = true;
        connection.execute = async function <C extends DocxCommand>(
          command: C,
        ): Promise<DocxResult<C>> {
          let effective: C = command;
          if (active && !connection.isReplaying && host.hasBeforeCommand) {
            const outcome = await host.runBeforeCommand(
              toCommandRecord(command),
              (rewritten) =>
                validateRewrittenSessionCommand(
                  "docx",
                  command.operation,
                  rewritten,
                ),
            );
            if (outcome.action === "reject") {
              throw new DocumentError(
                "forbidden-operation",
                outcome.reason,
                "",
                -1,
              );
            }
            const validated: { readonly operation: string } =
              validateRewrittenSessionCommand(
                "docx",
                command.operation,
                outcome.command,
              );
            effective = validated as C;
          }
          const result = await executeOriginal(effective);
          if (active && !connection.isReplaying && host.hasOnCommit) {
            const event = buildCommitEventFromResult(
              "docx",
              effective.operation,
              result,
            );
            if (event) host.emitCommit(event);
          }
          return result as DocxResult<C>;
        };
        return () => {
          if (!active) return;
          active = false;
          if (hadOwn) connection.execute = previousExecute;
          else Reflect.deleteProperty(connection, "execute");
        };
      },
      confirmSave: async (revision, contentRevision, copy) => {
        await connection.confirmRecoverySave(revision, contentRevision, copy);
        if (copy !== undefined) clearBeforeUnload();
      },
      output: (kind) => output(opened.editor, kind),
      clipboard: () => clipboard(opened.editor),
      pageImages: () => opened.editor.exportPageImages(),
      surface,
      inputLimit,
      fileInputLimit: fileBudget.fileBytes,
      dispose() {
        cleanup ??= (async () => {
          clearBeforeUnload();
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
