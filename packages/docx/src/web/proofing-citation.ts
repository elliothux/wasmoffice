import type { EditState } from "../core/foundation.js";
import type {
  ProtocolApplyDocxProofingSuggestionRequest,
  ProtocolDocxProofingConflictGroup,
  ProtocolDocxProofingDuplicate,
  ProtocolDocxProofingFragment,
  ProtocolDocxProofingScopeResult,
  ProtocolDocxProofingValidatedSuggestion,
  ProtocolInsertDocxProviderCitationRequest,
  ProtocolInsertDocxProviderCitationResult,
  ProtocolPrepareDocxProofingScopeRequest,
  ProtocolValidateDocxProofingSuggestionsRequest,
  ProtocolValidateDocxProofingSuggestionsResult,
} from "../core/protocol.generated.js";
import {
  ProviderError,
  ProviderManager,
  type AuthorizeRemoteCallback,
  type CitationEntry,
  type CitationProvider,
  type ProofingProvider,
  type ProviderBudgets,
} from "@wasmoffice/web-core/providers";

export interface DocxHostProviders {
  readonly proofing?: ProofingProvider | undefined;
  readonly citations?: CitationProvider | undefined;
  readonly authorizeRemote?: AuthorizeRemoteCallback | undefined;
  readonly budgets?: Partial<ProviderBudgets> | undefined;
}

export interface DocxProviderCitationResult extends Omit<
  ProtocolInsertDocxProviderCitationResult,
  "state"
> {
  readonly state: EditState;
}

export interface DocxP40CommandClient {
  execute(
    command: {
      readonly operation: "prepareDocxProofingScope";
    } & ProtocolPrepareDocxProofingScopeRequest,
  ): Promise<ProtocolDocxProofingScopeResult>;
  execute(
    command: {
      readonly operation: "validateDocxProofingSuggestions";
    } & ProtocolValidateDocxProofingSuggestionsRequest,
  ): Promise<ProtocolValidateDocxProofingSuggestionsResult>;
  execute(
    command: {
      readonly operation: "applyDocxProofingSuggestion";
    } & ProtocolApplyDocxProofingSuggestionRequest,
  ): Promise<EditState>;
  execute(
    command: {
      readonly operation: "insertDocxProviderCitation";
    } & ProtocolInsertDocxProviderCitationRequest,
  ): Promise<DocxProviderCitationResult>;
}

export interface DocxProofingHost {
  snapshot(): {
    readonly documentId: string;
    readonly revision: number;
    readonly contentRevision?: number | undefined;
  };
  read<T>(operation: () => Promise<T>): Promise<T>;
  write<T>(operation: () => Promise<T>): Promise<T>;
  edit(
    operation: () => Promise<EditState | undefined>,
    focus?: boolean,
  ): Promise<void>;
  changed(state: EditState): Promise<void>;
  undo?: (() => Promise<unknown>) | undefined;
}

export interface DocxProofingRunOptions {
  readonly selection?: boolean | undefined;
  readonly paragraphIds?: readonly number[] | undefined;
  readonly language?: string | undefined;
  readonly maxParagraphs?: number | undefined;
  readonly maxChars?: number | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface DocxProofingState {
  readonly status: "idle" | "loading" | "ready" | "error";
  readonly revision: number | null;
  readonly requestId: string | null;
  readonly language: string;
  readonly suggestions: readonly ProtocolDocxProofingValidatedSuggestion[];
  readonly conflictGroups: readonly ProtocolDocxProofingConflictGroup[];
  readonly droppedDuplicates: readonly ProtocolDocxProofingDuplicate[];
  readonly protectedFragments: readonly ProtocolDocxProofingFragment[];
  readonly ignoredIds: readonly string[];
  readonly activeSuggestionId: string | null;
  readonly appliedCount: number;
  readonly error: string | null;
}

export interface DocxPendingStaticCitation {
  readonly entry: CitationEntry;
  readonly warning: string;
  readonly kind?: string | undefined;
}

export interface DocxProviderCitationsState {
  readonly status: "idle" | "loading" | "ready" | "error";
  readonly query: string;
  readonly results: readonly CitationEntry[];
  readonly selectedSourceId: string | null;
  readonly lastResult: {
    readonly inserted: boolean;
    readonly updatable: boolean;
    readonly deduplicated: boolean;
    readonly sourceId: string;
    readonly tag: string;
    readonly warning: string;
  } | null;
  readonly pendingStaticFallback: DocxPendingStaticCitation | null;
  readonly error: string | null;
}

const EMPTY_PROOFING_STATE: DocxProofingState = Object.freeze({
  status: "idle",
  revision: null,
  requestId: null,
  language: "und",
  suggestions: [],
  conflictGroups: [],
  droppedDuplicates: [],
  protectedFragments: [],
  ignoredIds: [],
  activeSuggestionId: null,
  appliedCount: 0,
  error: null,
});

const EMPTY_CITATIONS_STATE: DocxProviderCitationsState = Object.freeze({
  status: "idle",
  query: "",
  results: [],
  selectedSourceId: null,
  lastResult: null,
  pendingStaticFallback: null,
  error: null,
});

function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

/**
 * Coordinates P40.3 scoped DOCX proofing and P40.4 citation provider insertion
 * with revision checks, protected-control enforcement, and explicit cancellation.
 */
export function createDocxProofingCitation(
  client: DocxP40CommandClient,
  profile: Record<string, string>,
  host: DocxProofingHost,
) {
  let providers: DocxHostProviders | undefined;
  let contentVersion = "";
  let lastDocumentId = host.snapshot().documentId;
  let manager = new ProviderManager({
    getDocumentContext: () => {
      const snap = host.snapshot();
      return {
        documentId: snap.documentId,
        contentVersion: contentVersion || String(snap.contentRevision ?? 0),
        revision: snap.revision,
      };
    },
  });

  let proofingState: DocxProofingState = EMPTY_PROOFING_STATE;
  let citationsState: DocxProviderCitationsState = EMPTY_CITATIONS_STATE;
  const proofingListeners = new Set<() => void>();
  const citationListeners = new Set<() => void>();

  const setProofing = (next: DocxProofingState): void => {
    proofingState = Object.freeze(next);
    for (const listener of proofingListeners) listener();
  };

  const setCitations = (next: DocxProviderCitationsState): void => {
    citationsState = Object.freeze(next);
    for (const listener of citationListeners) listener();
  };

  const syncDocument = (): void => {
    const docId = host.snapshot().documentId;
    if (docId !== lastDocumentId) {
      lastDocumentId = docId;
      manager.onDocumentSwitch();
      setProofing(EMPTY_PROOFING_STATE);
      setCitations(EMPTY_CITATIONS_STATE);
    }
  };

  const configure = (next: DocxHostProviders | undefined): void => {
    providers = next;
    manager.dispose();
    manager = new ProviderManager({
      ...(next?.budgets !== undefined ? { budgets: next.budgets } : {}),
      ...(next?.authorizeRemote !== undefined
        ? { authorizeRemote: next.authorizeRemote }
        : {}),
      getDocumentContext: () => {
        const snap = host.snapshot();
        return {
          documentId: snap.documentId,
          contentVersion: contentVersion || String(snap.contentRevision ?? 0),
          revision: snap.revision,
        };
      },
    });
    setProofing({ ...proofingState });
    setCitations({ ...citationsState });
  };

  const proofing = {
    hasProvider: (): boolean => providers?.proofing !== undefined,
    getState: (): DocxProofingState => proofingState,
    subscribe(listener: () => void): () => void {
      proofingListeners.add(listener);
      return () => proofingListeners.delete(listener);
    },
    cancel(): void {
      manager.cancelKind("proofing");
      if (proofingState.status === "loading") {
        setProofing({ ...proofingState, status: "idle", error: "Cancelled" });
      }
    },
    select(suggestionId: string | null): void {
      setProofing({ ...proofingState, activeSuggestionId: suggestionId });
    },
    ignore(suggestionId: string): void {
      if (proofingState.ignoredIds.includes(suggestionId)) return;
      const ignoredIds = [...proofingState.ignoredIds, suggestionId];
      const remaining = proofingState.suggestions.filter(
        (item) => !ignoredIds.includes(item.id),
      );
      setProofing({
        ...proofingState,
        ignoredIds: Object.freeze(ignoredIds),
        activeSuggestionId:
          proofingState.activeSuggestionId === suggestionId
            ? (remaining[0]?.id ?? null)
            : proofingState.activeSuggestionId,
      });
    },
    async run(options?: DocxProofingRunOptions): Promise<DocxProofingState> {
      syncDocument();
      const provider = providers?.proofing;
      if (!provider) {
        const next: DocxProofingState = {
          ...proofingState,
          status: "error",
          error: "No proofing provider is configured",
        };
        setProofing(next);
        throw new ProviderError("provider-missing", next.error ?? "");
      }
      manager.cancelKind("proofing", "Superseded by newer proofing request");
      const startSnap = host.snapshot();
      const useSelection =
        options?.paragraphIds && options.paragraphIds.length > 0
          ? false
          : (options?.selection ?? true);
      setProofing({
        ...proofingState,
        status: "loading",
        revision: startSnap.revision,
        language: options?.language ?? proofingState.language,
        error: null,
      });

      try {
        const scope = await host.read(() =>
          client.execute({
            operation: "prepareDocxProofingScope",
            revision: startSnap.revision,
            selection: useSelection,
            ...(options?.paragraphIds !== undefined
              ? { paragraphIds: options.paragraphIds }
              : {}),
            ...(options?.language !== undefined
              ? { language: options.language }
              : {}),
            ...(options?.maxParagraphs !== undefined
              ? { maxParagraphs: options.maxParagraphs }
              : {}),
            ...(options?.maxChars !== undefined
              ? { maxChars: options.maxChars }
              : {}),
          }),
        );
        const protectedFragments = scope.fragments.filter(
          (fragment) => !fragment.editable,
        );
        const editableFragments = scope.fragments.filter(
          (fragment) => fragment.editable,
        );
        if (editableFragments.length === 0) {
          const next: DocxProofingState = {
            status: "ready",
            revision: scope.revision,
            requestId: scope.requestId,
            language: scope.language,
            suggestions: [],
            conflictGroups: [],
            droppedDuplicates: [],
            protectedFragments: Object.freeze(protectedFragments),
            ignoredIds: [],
            activeSuggestionId: null,
            appliedCount: proofingState.appliedCount,
            error:
              protectedFragments.length > 0
                ? "Selected content is inside protected controls and cannot be proofread"
                : null,
          };
          setProofing(next);
          return next;
        }
        const runResult = await manager.runProofing(
          provider,
          editableFragments.map((fragment) => ({
            fragmentId: fragment.fragmentId,
            paragraphId: fragment.paragraphId,
            text: fragment.text,
            language: fragment.language,
          })),
          {
            requestId: scope.requestId,
            language: scope.language,
            signal: options?.signal,
            selectionScoped: useSelection,
          },
        );
        const latest = host.snapshot();
        if (
          latest.documentId !== startSnap.documentId ||
          latest.revision !== scope.revision
        ) {
          throw new ProviderError(
            "provider-stale",
            "Document changed while proofing suggestions were fetched",
          );
        }
        const validated = await host.read(() =>
          client.execute({
            operation: "validateDocxProofingSuggestions",
            revision: scope.revision,
            requestId: runResult.requestId,
            fragments: editableFragments.map((fragment) => ({
              fragmentId: fragment.fragmentId,
              paragraphId: fragment.paragraphId,
              segments: fragment.segments,
            })),
            suggestions: runResult.response.suggestions,
          }),
        );
        const postValidate = host.snapshot();
        if (
          postValidate.documentId !== startSnap.documentId ||
          postValidate.revision !== validated.revision
        ) {
          throw new ProviderError(
            "provider-stale",
            "Document changed while validating proofing suggestions",
          );
        }
        const next: DocxProofingState = {
          status: "ready",
          revision: validated.revision,
          requestId: validated.requestId,
          language: scope.language,
          suggestions: Object.freeze([...validated.suggestions]),
          conflictGroups: Object.freeze([...validated.conflictGroups]),
          droppedDuplicates: Object.freeze([...validated.droppedDuplicates]),
          protectedFragments: Object.freeze(protectedFragments),
          ignoredIds: [],
          activeSuggestionId: validated.suggestions[0]?.id ?? null,
          appliedCount: proofingState.appliedCount,
          error: null,
        };
        setProofing(next);
        return next;
      } catch (error) {
        const message = errorText(error);
        setProofing({
          ...proofingState,
          status: "error",
          error: message,
        });
        throw error;
      }
    },
    async apply(
      suggestionId: string,
      options?: {
        readonly trackAuthor?: string | undefined;
        readonly trackDate?: string | undefined;
      },
    ): Promise<void> {
      syncDocument();
      const target = proofingState.suggestions.find(
        (item) => item.id === suggestionId,
      );
      if (!target) {
        const message = "Suggestion is no longer available";
        setProofing({ ...proofingState, status: "error", error: message });
        throw new Error(message);
      }
      if (!target.valid) {
        const message =
          target.reason || "Suggestion cannot be applied to protected content";
        setProofing({ ...proofingState, status: "error", error: message });
        throw new Error(message);
      }
      const snap = host.snapshot();
      if (proofingState.revision !== snap.revision) {
        const message = "Document changed since proofing; re-run proofing";
        setProofing({ ...proofingState, status: "error", error: message });
        throw new ProviderError("provider-stale", message);
      }
      try {
        await host.edit(
          () =>
            client.execute({
              operation: "applyDocxProofingSuggestion",
              revision: proofingState.revision!,
              paragraphId: target.paragraphId,
              startUtf16: target.docStartUtf16,
              endUtf16: target.docEndUtf16,
              originalText: target.originalText,
              replacement: target.replacement,
              ...(options?.trackAuthor !== undefined
                ? { trackAuthor: options.trackAuthor }
                : {}),
              ...(options?.trackDate !== undefined
                ? { trackDate: options.trackDate }
                : {}),
            }),
          true,
        );
        const updatedSnap = host.snapshot();
        setProofing({
          ...EMPTY_PROOFING_STATE,
          status: "ready",
          revision: updatedSnap.revision,
          language: proofingState.language,
          appliedCount: proofingState.appliedCount + 1,
        });
      } catch (error) {
        setProofing({
          ...proofingState,
          status: "error",
          error: errorText(error),
        });
        throw error;
      }
    },
    async undo(): Promise<void> {
      if (!host.undo) throw new Error("Undo is unavailable");
      await host.undo();
      setProofing({
        ...EMPTY_PROOFING_STATE,
        revision: host.snapshot().revision,
        language: proofingState.language,
      });
    },
  };

  const citations = {
    hasProvider: (): boolean => providers?.citations !== undefined,
    getState: (): DocxProviderCitationsState => citationsState,
    subscribe(listener: () => void): () => void {
      citationListeners.add(listener);
      return () => citationListeners.delete(listener);
    },
    cancel(): void {
      manager.cancelKind("citation");
      if (citationsState.status === "loading") {
        setCitations({ ...citationsState, status: "idle", error: "Cancelled" });
      }
    },
    select(sourceId: string | null): void {
      setCitations({
        ...citationsState,
        selectedSourceId: sourceId,
        pendingStaticFallback: null,
        error: null,
      });
    },
    dismissStaticFallback(): void {
      setCitations({ ...citationsState, pendingStaticFallback: null });
    },
    async search(
      query: string,
      options?: {
        readonly limit?: number | undefined;
        readonly language?: string | undefined;
        readonly signal?: AbortSignal | undefined;
      },
    ): Promise<readonly CitationEntry[]> {
      syncDocument();
      const provider = providers?.citations;
      if (!provider) {
        const message = "No citation provider is configured";
        setCitations({ ...citationsState, status: "error", error: message });
        throw new ProviderError("provider-missing", message);
      }
      manager.cancelKind("citation", "Superseded by newer citation search");
      setCitations({
        ...citationsState,
        status: "loading",
        query,
        pendingStaticFallback: null,
        error: null,
      });
      try {
        const result = await manager.runCitationSearch(provider, query, {
          ...(options?.limit !== undefined ? { limit: options.limit } : {}),
          ...(options?.language !== undefined
            ? { language: options.language }
            : {}),
          ...(options?.signal !== undefined ? { signal: options.signal } : {}),
        });
        const items = result.response.items;
        setCitations({
          status: "ready",
          query,
          results: items,
          selectedSourceId: items[0]?.sourceId ?? null,
          lastResult: citationsState.lastResult,
          pendingStaticFallback: null,
          error: null,
        });
        return items;
      } catch (error) {
        setCitations({
          ...citationsState,
          status: "error",
          error: errorText(error),
        });
        throw error;
      }
    },
    async insert(
      entry: CitationEntry,
      options?: {
        readonly allowStaticFallback?: boolean | undefined;
        readonly kind?: string | undefined;
      },
    ): Promise<DocxProviderCitationResult> {
      syncDocument();
      const snap = host.snapshot();
      try {
        const result = await host.write(() =>
          client.execute({
            operation: "insertDocxProviderCitation",
            revision: snap.revision,
            sourceId: entry.sourceId,
            ...(entry.tag !== undefined ? { tag: entry.tag } : {}),
            ...(options?.kind !== undefined
              ? { kind: options.kind }
              : entry.kind !== undefined
                ? { kind: entry.kind }
                : {}),
            author: entry.author,
            title: entry.title,
            year: entry.year,
            publisher: entry.publisher,
            url: entry.url,
            displayText: entry.displayText,
            allowStaticFallback: options?.allowStaticFallback ?? false,
            profile,
          }),
        );
        if (result.inserted) {
          await host.changed(result.state);
        }
        const pendingStaticFallback =
          !result.updatable && !result.inserted
            ? {
                entry,
                warning:
                  result.warning ||
                  "An updatable Word CITATION field cannot be inserted here; confirm to insert static text instead.",
                ...(options?.kind !== undefined ? { kind: options.kind } : {}),
              }
            : null;
        setCitations({
          ...citationsState,
          status: "ready",
          lastResult: {
            inserted: result.inserted,
            updatable: result.updatable,
            deduplicated: result.deduplicated,
            sourceId: result.sourceId,
            tag: result.tag,
            warning: result.warning,
          },
          pendingStaticFallback,
          error: null,
        });
        return result;
      } catch (error) {
        setCitations({
          ...citationsState,
          status: "error",
          error: errorText(error),
        });
        throw error;
      }
    },
  };

  return {
    configure,
    setContentVersion(version: string | undefined): void {
      contentVersion = version ?? "";
    },
    onDocumentSwitch(): void {
      lastDocumentId = host.snapshot().documentId;
      manager.onDocumentSwitch();
      setProofing(EMPTY_PROOFING_STATE);
      setCitations(EMPTY_CITATIONS_STATE);
    },
    onSelectionChanged(): void {
      manager.onSelectionChanged();
    },
    dispose(): void {
      manager.dispose();
      proofingListeners.clear();
      citationListeners.clear();
    },
    proofing,
    citations,
  };
}
