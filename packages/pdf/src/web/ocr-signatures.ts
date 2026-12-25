import type { EditorOutput } from "@wasmoffice/web-core/editor-state";
import type { PdfQuery } from "../core/pdf.js";
import type {
  ProtocolApplyPdfOcrLayerRequest,
  ProtocolApplyPdfOcrLayerResult,
  ProtocolCancelPdfIncrementalSignRequest,
  ProtocolCancelPdfIncrementalSignResult,
  ProtocolClearPdfOcrLayerRequest,
  ProtocolClearPdfOcrLayerResult,
  ProtocolCommitPdfIncrementalSignRequest,
  ProtocolCommitPdfIncrementalSignResult,
  ProtocolExportSearchablePdfRequest,
  ProtocolExportSearchablePdfResult,
  ProtocolExtractPdfSignatureMaterialRequest,
  ProtocolExtractPdfSignatureMaterialResult,
  ProtocolInspectPdfSignaturesRequest,
  ProtocolPdfSignatureReportResult,
  ProtocolPreparePdfIncrementalSignRequest,
  ProtocolPreparePdfIncrementalSignResult,
} from "../core/protocol.generated.js";
import {
  ProviderError,
  ProviderManager,
  type AuthorizeRemoteCallback,
  type OcrPageInput,
  type OcrProvider,
  type ProviderBudgets,
} from "@wasmoffice/web-core/providers";
import {
  inspectAndVerifyPdfSignatures,
  signPdfIncrementally,
  type IncrementalSignOptions,
  type InspectSignaturesOptions,
  type PdfCommittedSignData,
  type PdfInspectedSignaturesReport,
  type PdfSignatureCorePort,
  type PdfSignatureVerifier,
  type PdfSigner,
  type PdfVerifiedSignatureEntry,
} from "@wasmoffice/web-core/pdf-signatures";

export interface PdfHostProviders {
  readonly ocr?: OcrProvider | undefined;
  readonly signatureVerifier?: PdfSignatureVerifier | undefined;
  readonly signer?: PdfSigner | undefined;
  readonly authorizeRemote?: AuthorizeRemoteCallback | undefined;
  readonly budgets?: Partial<ProviderBudgets> | undefined;
}

export interface PdfP40P41CommandClient {
  execute(
    command: {
      readonly operation: "applyPdfOcrLayer";
    } & ProtocolApplyPdfOcrLayerRequest,
  ): Promise<ProtocolApplyPdfOcrLayerResult>;
  execute(
    command: {
      readonly operation: "clearPdfOcrLayer";
    } & ProtocolClearPdfOcrLayerRequest,
  ): Promise<ProtocolClearPdfOcrLayerResult>;
  execute(
    command: {
      readonly operation: "exportSearchablePdf";
    } & ProtocolExportSearchablePdfRequest,
  ): Promise<ProtocolExportSearchablePdfResult>;
  execute(
    command: {
      readonly operation: "inspectPdfSignatures";
    } & ProtocolInspectPdfSignaturesRequest,
  ): Promise<ProtocolPdfSignatureReportResult>;
  execute(
    command: {
      readonly operation: "extractPdfSignatureMaterial";
    } & ProtocolExtractPdfSignatureMaterialRequest,
  ): Promise<ProtocolExtractPdfSignatureMaterialResult>;
  execute(
    command: {
      readonly operation: "preparePdfIncrementalSign";
    } & ProtocolPreparePdfIncrementalSignRequest,
  ): Promise<ProtocolPreparePdfIncrementalSignResult>;
  execute(
    command: {
      readonly operation: "commitPdfIncrementalSign";
    } & ProtocolCommitPdfIncrementalSignRequest,
  ): Promise<ProtocolCommitPdfIncrementalSignResult>;
  execute(
    command: {
      readonly operation: "cancelPdfIncrementalSign";
    } & ProtocolCancelPdfIncrementalSignRequest,
  ): Promise<ProtocolCancelPdfIncrementalSignResult>;
}

export interface PdfOcrSignaturesHost {
  documentId(): string;
  state(): PdfQuery;
  hasUnsavedEdits(): boolean;
  enqueue<T>(action: () => Promise<T>, output?: boolean): Promise<T>;
  refreshRevision(revision: number): Promise<void>;
  goToPage(pageId: string): Promise<void>;
  output(
    revision: number,
    format: EditorOutput["format"],
    bytes: Uint8Array,
    canConfirmSave?: boolean,
  ): EditorOutput;
}

export interface PdfOcrRunOptions {
  readonly language?: string | undefined;
  readonly imageProvider?:
    | ((
        pageId: string,
        signal: AbortSignal,
      ) => Promise<{
        readonly imageWidth?: number | undefined;
        readonly imageHeight?: number | undefined;
        readonly imageBytes?: Uint8Array | undefined;
      }>)
    | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface PdfOcrState {
  readonly status: "idle" | "loading" | "ready" | "error";
  readonly selectedPageIds: readonly string[];
  readonly appliedPageIds: readonly string[];
  readonly acceptedCount: number;
  readonly droppedDuplicates: number;
  readonly totalItems: number;
  readonly lastWarnings: readonly string[];
  readonly error: string | null;
}

export interface PdfSignaturesState {
  readonly status: "idle" | "loading" | "ready" | "error";
  readonly report: PdfInspectedSignaturesReport | null;
  readonly activeIndex: number;
  readonly signing: boolean;
  readonly lastSignedBytes: number | null;
  readonly error: string | null;
}

const EMPTY_OCR_STATE: PdfOcrState = Object.freeze({
  status: "idle",
  selectedPageIds: [],
  appliedPageIds: [],
  acceptedCount: 0,
  droppedDuplicates: 0,
  totalItems: 0,
  lastWarnings: [],
  error: null,
});

const EMPTY_SIGNATURES_STATE: PdfSignaturesState = Object.freeze({
  status: "idle",
  report: null,
  activeIndex: 0,
  signing: false,
  lastSignedBytes: null,
  error: null,
});

function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

/**
 * Coordinates P40.2 OCR layer lifecycle/export and P41.1–P41.4 PDF signature
 * inspection, host verification, and incremental sign-as-copy flows.
 */
export function createPdfOcrSignatures(
  client: PdfP40P41CommandClient,
  profile: Record<string, string>,
  host: PdfOcrSignaturesHost,
) {
  let providers: PdfHostProviders | undefined;
  let contentVersion = "";
  let lastDocumentId = host.documentId();
  let manager = new ProviderManager({
    getDocumentContext: () => {
      const state = host.state();
      return {
        documentId: host.documentId(),
        contentVersion: contentVersion || String(state.contentRevision),
        revision: state.revision,
      };
    },
  });

  let ocrState: PdfOcrState = EMPTY_OCR_STATE;
  let signaturesState: PdfSignaturesState = EMPTY_SIGNATURES_STATE;
  const ocrListeners = new Set<() => void>();
  const sigListeners = new Set<() => void>();
  let sigAbort: AbortController | undefined;
  let ocrAbort: AbortController | undefined;

  const setOcr = (next: PdfOcrState): void => {
    ocrState = Object.freeze(next);
    for (const listener of ocrListeners) listener();
  };

  const setSignatures = (next: PdfSignaturesState): void => {
    signaturesState = Object.freeze(next);
    for (const listener of sigListeners) listener();
  };

  const syncDocument = (): void => {
    const docId = host.documentId();
    if (docId !== lastDocumentId) {
      lastDocumentId = docId;
      manager.onDocumentSwitch();
      sigAbort?.abort();
      sigAbort = undefined;
      setOcr(EMPTY_OCR_STATE);
      setSignatures(EMPTY_SIGNATURES_STATE);
    }
  };

  const configure = (next: PdfHostProviders | undefined): void => {
    providers = next;
    manager.dispose();
    manager = new ProviderManager({
      ...(next?.budgets !== undefined ? { budgets: next.budgets } : {}),
      ...(next?.authorizeRemote !== undefined
        ? { authorizeRemote: next.authorizeRemote }
        : {}),
      getDocumentContext: () => {
        const state = host.state();
        return {
          documentId: host.documentId(),
          contentVersion: contentVersion || String(state.contentRevision),
          revision: state.revision,
        };
      },
    });
    setOcr({ ...ocrState });
    setSignatures({ ...signaturesState });
  };

  const signaturePort: PdfSignatureCorePort = {
    getRevision: () => host.state().revision,
    hasUnsavedEdits: () => host.hasUnsavedEdits(),
    inspectPdfSignatures: (revision) =>
      host.enqueue(
        () => client.execute({ operation: "inspectPdfSignatures", revision }),
        true,
      ),
    extractPdfSignatureMaterial: (request) =>
      host.enqueue(
        () =>
          client.execute({
            operation: "extractPdfSignatureMaterial",
            ...request,
          }),
        true,
      ),
    preparePdfIncrementalSign: (request) =>
      host.enqueue(
        () =>
          client.execute({
            operation: "preparePdfIncrementalSign",
            ...request,
          }),
        true,
      ),
    commitPdfIncrementalSign: (request) =>
      host.enqueue(
        () =>
          client.execute({
            operation: "commitPdfIncrementalSign",
            ...request,
          }),
        true,
      ),
    cancelPdfIncrementalSign: (request) =>
      host.enqueue(
        () =>
          client.execute({
            operation: "cancelPdfIncrementalSign",
            ...request,
          }),
        true,
      ),
  };

  const ocr = {
    hasProvider: (): boolean => providers?.ocr !== undefined,
    getState: (): PdfOcrState => ocrState,
    subscribe(listener: () => void): () => void {
      ocrListeners.add(listener);
      return () => ocrListeners.delete(listener);
    },
    cancel(): void {
      ocrAbort?.abort();
      ocrAbort = undefined;
      manager.cancelKind("ocr");
      if (ocrState.status === "loading") {
        setOcr({ ...ocrState, status: "idle", error: "Cancelled" });
      }
    },
    async runOnPages(
      pageIds: readonly string[],
      options?: PdfOcrRunOptions,
    ): Promise<PdfOcrState> {
      syncDocument();
      const provider = providers?.ocr;
      if (!provider) {
        const message = "No OCR provider is configured";
        setOcr({ ...ocrState, status: "error", error: message });
        throw new ProviderError("provider-missing", message);
      }
      const uniqueIds = [...new Set(pageIds)];
      const initialState = host.state();
      ocrAbort?.abort();
      manager.cancelKind("ocr", "Superseded by newer OCR request");
      const controller = new AbortController();
      ocrAbort = controller;
      const onExternalAbort = () => controller.abort(options?.signal?.reason);
      options?.signal?.addEventListener("abort", onExternalAbort, {
        once: true,
      });
      setOcr({
        ...ocrState,
        status: "loading",
        selectedPageIds: Object.freeze(uniqueIds),
        error: null,
      });

      try {
        const pageInputs: OcrPageInput[] = [];
        for (const pageId of uniqueIds) {
          controller.signal.throwIfAborted();
          const pageIndex = initialState.pages.findIndex(
            (page) => page.id === pageId,
          );
          if (pageIndex < 0) {
            throw new ProviderError(
              "provider-budget",
              `Selected page "${pageId}" is not in this PDF`,
            );
          }
          const page = initialState.pages[pageIndex]!;
          const image = options?.imageProvider
            ? await options.imageProvider(pageId, controller.signal)
            : undefined;
          pageInputs.push({
            pageId: page.id,
            pageIndex,
            width: page.width,
            height: page.height,
            rotation: page.rotate,
            ...(image?.imageWidth !== undefined
              ? { imageWidth: image.imageWidth }
              : {}),
            ...(image?.imageHeight !== undefined
              ? { imageHeight: image.imageHeight }
              : {}),
            ...(image?.imageBytes !== undefined
              ? { imageBytes: image.imageBytes }
              : {}),
            ...(options?.language !== undefined
              ? { language: options.language }
              : {}),
          });
        }
        const runResult = await manager.runOcr(provider, pageInputs, {
          ...(options?.language !== undefined
            ? { language: options.language }
            : {}),
          signal: controller.signal,
        });
        let revision = initialState.revision;
        let acceptedCount = 0;
        let droppedDuplicates = 0;
        let totalItems = 0;
        const appliedPageIds: string[] = [];

        for (const pageId of uniqueIds) {
          const pageItems = runResult.response.items.filter(
            (item) => item.pageId === pageId,
          );
          if (pageItems.length === 0) continue;
          const result = await host.enqueue(() =>
            client.execute({
              operation: "applyPdfOcrLayer",
              revision,
              pageId,
              items: pageItems,
              profile,
              ...(runResult.response.language !== undefined
                ? { language: runResult.response.language }
                : options?.language !== undefined
                  ? { language: options.language }
                  : {}),
            }),
          );
          revision = result.revision;
          acceptedCount += result.acceptedCount;
          droppedDuplicates += result.droppedDuplicates;
          totalItems += result.totalItems;
          appliedPageIds.push(pageId);
        }
        if (appliedPageIds.length > 0) {
          await host.refreshRevision(revision);
        }
        const next: PdfOcrState = {
          status: "ready",
          selectedPageIds: Object.freeze(uniqueIds),
          appliedPageIds: Object.freeze(appliedPageIds),
          acceptedCount,
          droppedDuplicates,
          totalItems,
          lastWarnings: [],
          error: null,
        };
        setOcr(next);
        return next;
      } catch (error) {
        setOcr({ ...ocrState, status: "error", error: errorText(error) });
        throw error;
      } finally {
        options?.signal?.removeEventListener("abort", onExternalAbort);
        if (ocrAbort === controller) ocrAbort = undefined;
      }
    },
    async clear(pageId?: string): Promise<number> {
      syncDocument();
      try {
        const result = await host.enqueue(() =>
          client.execute({
            operation: "clearPdfOcrLayer",
            revision: host.state().revision,
            ...(pageId !== undefined ? { pageId } : {}),
          }),
        );
        await host.refreshRevision(result.revision);
        setOcr({
          ...EMPTY_OCR_STATE,
          status: "ready",
        });
        return result.clearedPages;
      } catch (error) {
        setOcr({ ...ocrState, status: "error", error: errorText(error) });
        throw error;
      }
    },
    async exportSearchablePdf(): Promise<{
      readonly output: EditorOutput;
      readonly addedItems: number;
      readonly warnings: readonly string[];
    }> {
      syncDocument();
      try {
        const result = await host.enqueue(
          () =>
            client.execute({
              operation: "exportSearchablePdf",
              revision: host.state().revision,
            }),
          true,
        );
        setOcr({
          ...ocrState,
          status: "ready",
          lastWarnings: Object.freeze([...result.warnings]),
          error: null,
        });
        // Searchable copy never replaces the source document or savepoint.
        return {
          output: host.output(result.revision, "pdf", result.bytes, false),
          addedItems: result.addedItems,
          warnings: result.warnings,
        };
      } catch (error) {
        setOcr({ ...ocrState, status: "error", error: errorText(error) });
        throw error;
      }
    },
  };

  const signatures = {
    hasVerifier: (): boolean => providers?.signatureVerifier !== undefined,
    hasSigner: (): boolean => providers?.signer !== undefined,
    getState: (): PdfSignaturesState => signaturesState,
    subscribe(listener: () => void): () => void {
      sigListeners.add(listener);
      return () => sigListeners.delete(listener);
    },
    cancel(): void {
      sigAbort?.abort();
      sigAbort = undefined;
      if (signaturesState.status === "loading" || signaturesState.signing) {
        setSignatures({
          ...signaturesState,
          status: "idle",
          signing: false,
          error: "Cancelled",
        });
      }
    },
    setActiveIndex(index: number): void {
      setSignatures({ ...signaturesState, activeIndex: index });
    },
    async inspect(
      options?: Omit<InspectSignaturesOptions, "verifier">,
    ): Promise<PdfInspectedSignaturesReport> {
      syncDocument();
      sigAbort?.abort();
      const controller = new AbortController();
      sigAbort = controller;
      options?.signal?.addEventListener("abort", () => controller.abort(), {
        once: true,
      });
      setSignatures({ ...signaturesState, status: "loading", error: null });
      try {
        const report = await inspectAndVerifyPdfSignatures(signaturePort, {
          ...options,
          verifier: providers?.signatureVerifier,
          signal: controller.signal,
        });
        setSignatures({
          status: "ready",
          report,
          activeIndex: 0,
          signing: false,
          lastSignedBytes: signaturesState.lastSignedBytes,
          error: null,
        });
        return report;
      } catch (error) {
        setSignatures({
          ...signaturesState,
          status: "error",
          error: errorText(error),
        });
        throw error;
      } finally {
        if (sigAbort === controller) sigAbort = undefined;
      }
    },
    async navigateTo(entry: PdfVerifiedSignatureEntry): Promise<void> {
      if (!entry.pageId) return;
      await host.goToPage(entry.pageId);
    },
    async signAsCopy(options?: IncrementalSignOptions): Promise<{
      readonly output: EditorOutput;
      readonly result: PdfCommittedSignData;
    }> {
      syncDocument();
      sigAbort?.abort();
      const controller = new AbortController();
      sigAbort = controller;
      options?.signal?.addEventListener("abort", () => controller.abort(), {
        once: true,
      });
      setSignatures({ ...signaturesState, signing: true, error: null });
      try {
        const result = await signPdfIncrementally(
          signaturePort,
          providers?.signer,
          {
            ...options,
            signal: controller.signal,
          },
        );
        setSignatures({
          ...signaturesState,
          status: "ready",
          signing: false,
          lastSignedBytes: result.bytes.byteLength,
          error: null,
        });
        // Incremental signing always exports a separate copy; source stays unchanged.
        return {
          output: host.output(result.revision, "pdf", result.bytes, false),
          result,
        };
      } catch (error) {
        setSignatures({
          ...signaturesState,
          status: "error",
          signing: false,
          error: errorText(error),
        });
        throw error;
      } finally {
        if (sigAbort === controller) sigAbort = undefined;
      }
    },
  };

  return {
    configure,
    setContentVersion(version: string | undefined): void {
      contentVersion = version ?? "";
    },
    onDocumentSwitch(): void {
      lastDocumentId = host.documentId();
      manager.onDocumentSwitch();
      ocrAbort?.abort();
      ocrAbort = undefined;
      sigAbort?.abort();
      sigAbort = undefined;
      setOcr(EMPTY_OCR_STATE);
      setSignatures(EMPTY_SIGNATURES_STATE);
    },
    dispose(): void {
      manager.dispose();
      ocrAbort?.abort();
      ocrAbort = undefined;
      sigAbort?.abort();
      sigAbort = undefined;
      ocrListeners.clear();
      sigListeners.clear();
    },
    ocr,
    signatures,
  };
}
