import {
  AgentError,
  AgentSettingsStore,
  createOpenAiCompatibleTransport,
  sanitizeClaimedStatus,
  toAgentError,
  type AgentStreamEvent,
  type AgentTransport,
  type MemoryEntry,
  type ToolReceipt,
} from "@wasmoffice/agent-core";
import { DeckSessionManager } from "@wasmoffice/agent-core/deck";
import { DocumentError } from "@wasmoffice/wasm";
import type {
  PluginSelectionEvent,
  WebPluginContext,
} from "@wasmoffice/web-core/plugins";
import type { TransactionBuilder } from "@wasmoffice/web-core/transaction";
import {
  InlineSuggestionController,
  SELECTION_ACTIONS,
  parseSlashCommand,
  type KeyboardEventLike,
  type SelectionActionId,
} from "./commands.js";
import {
  asPluginFormat,
  attachReceiptToLastAssistant,
  buildAgentMessages,
  buildCommittedReceipt,
  createCandidatePreview,
  isAbortError,
  isOfflineError,
  restoreTranscriptEntries,
  verifyAndJumpToCitation,
} from "./controller-helpers.js";
import type {
  CopilotCandidate,
  CopilotCitation,
  CopilotCitationJumpResult,
  CopilotDeckProgress,
  CopilotMessage,
  CopilotState,
  CopilotStatus,
  CopilotToolActivity,
  CopilotTranscriptEntry,
} from "./controller-types.js";
import { runLocalDeckPlan } from "./deck-flow.js";
import {
  CopilotSettingsStore,
  redactSecret,
  type CopilotProviderSettings,
} from "./settings.js";

export type {
  CopilotCandidate,
  CopilotCitation,
  CopilotCitationJumpResult,
  CopilotDeckProgress,
  CopilotDeckStageId,
  CopilotDeckStageStatus,
  CopilotDeckStep,
  CopilotDeckThumbnail,
  CopilotMessage,
  CopilotState,
  CopilotStatus,
  CopilotToolActivity,
  CopilotToolState,
  CopilotTranscriptEntry,
} from "./controller-types.js";

export const DEFAULT_TRACKING_AUTHOR = "WasmOffice Copilot";

export interface CopilotControllerOptions {
  readonly transport?: AgentTransport | undefined;
  readonly settingsStore?: CopilotSettingsStore | undefined;
  readonly initialSettings?: Partial<CopilotProviderSettings> | undefined;
  readonly memoryStore?: AgentSettingsStore | undefined;
  readonly deckSession?: DeckSessionManager | undefined;
  readonly fetchImpl?: typeof fetch | undefined;
  readonly trackingAuthor?: string | undefined;
  readonly getContentRevision?: (() => string | undefined) | undefined;
  readonly onReceipt?: ((receipt: ToolReceipt) => void) | undefined;
}

export interface CopilotSendOptions {
  readonly scopeQuote?: string | undefined;
  readonly activeSkills?: readonly string[] | undefined;
  readonly signal?: AbortSignal | undefined;
}

export interface StageCandidateInput {
  readonly label: string;
  readonly diffSummary: string;
  readonly build: (tx: TransactionBuilder) => void;
  readonly trackingAuthor?: string | undefined;
}

/**
 * Observable controller for the decoupled Copilot React plugin. Enforces
 * receipt-verified status, replay-safe transcript restoration, IME-safe inline
 * suggestions, versioned citation validation, and review-gated document edits.
 */
export class CopilotController {
  private readonly ctx: WebPluginContext;
  private readonly injectedTransport: AgentTransport | undefined;
  private readonly fetchImpl: typeof fetch | undefined;
  private readonly trackingAuthor: string;
  private readonly getContentRevision: (() => string | undefined) | undefined;
  private readonly onReceipt: ((receipt: ToolReceipt) => void) | undefined;
  readonly settingsStore: CopilotSettingsStore;
  readonly memoryStore: AgentSettingsStore;
  readonly inlineSuggestions: InlineSuggestionController;
  readonly deckSession: DeckSessionManager;

  private readonly listeners = new Set<() => void>();
  private readonly seenReceiptIds = new Set<string>();
  private readonly responseCache = new Map<string, string>();
  private cachedTransport: AgentTransport | undefined;
  private cachedTransportKey = "";
  private cachedTransportApiKey = "";
  private cacheVersion = 0;

  private readonly unsubscribeSettings: () => void;
  private readonly unsubscribeSuggestions: () => void;
  private readonly unsubscribeHost: (() => void) | undefined;

  private state: CopilotState;
  private activeAbort: AbortController | undefined;
  private activeRunId = 0;
  private nextMessageId = 1;
  private nextCandidateId = 1;
  private approvedRevision: number | null = null;
  private committing = false;
  private disposed = false;

  constructor(ctx: WebPluginContext, options: CopilotControllerOptions = {}) {
    this.ctx = ctx;
    this.injectedTransport = options.transport;
    this.fetchImpl = options.fetchImpl;
    this.trackingAuthor = options.trackingAuthor ?? DEFAULT_TRACKING_AUTHOR;
    this.getContentRevision = options.getContentRevision;
    this.onReceipt = options.onReceipt;
    this.settingsStore =
      options.settingsStore ??
      new CopilotSettingsStore(
        options.initialSettings !== undefined
          ? { initial: options.initialSettings }
          : {},
      );
    const rawSettings = this.settingsStore.getInternalSettings();
    this.memoryStore =
      options.memoryStore ??
      new AgentSettingsStore({
        model: rawSettings.model,
        providerId: rawSettings.provider,
        toolMode: rawSettings.toolMode,
        maxTurns: rawSettings.maxTurns,
      });
    this.inlineSuggestions = new InlineSuggestionController();
    this.deckSession = options.deckSession ?? new DeckSessionManager();

    this.state = {
      documentId: ctx.getDocumentId(),
      format: asPluginFormat(ctx.format),
      revision: ctx.getRevision(),
      contentRevision: this.getContentRevision?.(),
      selection: ctx.getSelection(),
      messages: [],
      pendingCandidate: null,
      inlineSuggestion: this.inlineSuggestions.getState(),
      settings: this.settingsStore.snapshot(),
      memory: this.memoryStore.snapshot().memories,
      status: "idle",
      busy: false,
      error: null,
      warning: null,
      lastReceipt: null,
      receipts: [],
      canUndo: false,
      activeModel: rawSettings.model,
      modelSwitchNotice: null,
    };

    this.unsubscribeSettings = this.settingsStore.subscribe(() => {
      this.syncSettingsSnapshot();
    });
    this.unsubscribeSuggestions = this.inlineSuggestions.subscribe(() => {
      this.setState({ inlineSuggestion: this.inlineSuggestions.getState() });
    });
    this.unsubscribeHost = ctx.subscribeState?.(() => {
      this.syncHostState();
    });
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  getState(): CopilotState {
    return this.state;
  }

  private setState(patch: Partial<CopilotState>): void {
    if (this.disposed) return;
    this.state = Object.freeze({ ...this.state, ...patch });
    for (const listener of this.listeners) {
      listener();
    }
  }

  private makeMessageId(prefix: string): string {
    return `${prefix}_${this.nextMessageId++}`;
  }

  private safeError(error: unknown): string {
    const rawKey = this.settingsStore.getInternalSettings().apiKey;
    const raw =
      error instanceof Error ? error.message || error.name : String(error);
    return redactSecret(raw, rawKey);
  }

  private syncHostState(): void {
    const documentId = this.ctx.getDocumentId();
    const revision = this.ctx.getRevision();
    const contentRevision = this.getContentRevision?.();
    const selection = this.ctx.getSelection();
    const patch: { -readonly [K in keyof CopilotState]?: CopilotState[K] } = {};
    if (documentId !== this.state.documentId) patch.documentId = documentId;
    if (revision !== this.state.revision) patch.revision = revision;
    if (contentRevision !== this.state.contentRevision) {
      patch.contentRevision = contentRevision;
    }
    if (selection !== this.state.selection) patch.selection = selection;
    if (
      this.state.lastReceipt?.committed === true &&
      this.state.status === "applied"
    ) {
      const savedRev = this.ctx.getSavedRevision?.() ?? 0;
      const modified = this.ctx.isModified?.() ?? true;
      if (savedRev >= this.state.lastReceipt.revision && !modified) {
        patch.status = "saved";
      }
    }
    if (this.approvedRevision !== null && revision !== this.approvedRevision) {
      this.approvedRevision = null;
      patch.canUndo = false;
    }
    if (Object.keys(patch).length > 0) {
      this.setState(patch);
    }
  }

  private syncSettingsSnapshot(): void {
    const nextSnapshot = this.settingsStore.snapshot();
    const nextRaw = this.settingsStore.getInternalSettings();
    const prevModel = this.state.activeModel;
    const prevProvider = this.state.settings.provider;
    const modelChanged =
      nextSnapshot.model !== prevModel ||
      nextSnapshot.provider !== prevProvider;

    const patch: { -readonly [K in keyof CopilotState]?: CopilotState[K] } = {
      settings: nextSnapshot,
      activeModel: nextSnapshot.model,
    };

    if (modelChanged) {
      if (this.activeAbort) {
        this.abortActive("Model switched");
      }
      this.responseCache.clear();
      this.cachedTransport = undefined;
      this.cachedTransportKey = "";
      this.cachedTransportApiKey = "";
      this.cacheVersion += 1;
      this.memoryStore.setSetting("model", nextRaw.model);
      this.memoryStore.setSetting("providerId", nextRaw.provider);
      patch.modelSwitchNotice = `Switched to ${nextSnapshot.provider}/${nextSnapshot.model}; cache cleared.`;
      patch.memory = this.memoryStore.snapshot().memories;
    } else if (
      nextSnapshot.baseUrl !== this.state.settings.baseUrl ||
      nextSnapshot.apiKeyConfigured !== this.state.settings.apiKeyConfigured ||
      nextSnapshot.egressEnabled !== this.state.settings.egressEnabled ||
      this.cachedTransportApiKey !== nextRaw.apiKey
    ) {
      this.cachedTransport = undefined;
      this.cachedTransportKey = "";
      this.cachedTransportApiKey = "";
    }
    this.memoryStore.setSetting("toolMode", nextRaw.toolMode);
    this.memoryStore.setSetting("maxTurns", nextRaw.maxTurns);
    this.setState(patch);
  }

  onSelectionEvent(selection: PluginSelectionEvent): void {
    if (this.disposed) return;
    this.setState({
      documentId: selection.documentId,
      revision: selection.revision,
      selection: selection.selection,
      contentRevision: this.getContentRevision?.(),
    });
  }

  updateSettings(patch: Partial<CopilotProviderSettings>): void {
    this.settingsStore.update(patch);
  }

  resetSettings(): void {
    this.settingsStore.reset();
    this.responseCache.clear();
    this.cachedTransport = undefined;
    this.cachedTransportKey = "";
  }

  clearPersistedSettings(): void {
    this.settingsStore.clearPersisted();
  }

  addMemory(key: string, value: string, source = "user"): MemoryEntry {
    const entry = this.memoryStore.addMemory(key, value, source);
    this.setState({ memory: this.memoryStore.snapshot().memories });
    return entry;
  }

  revokeMemory(id: string): boolean {
    const removed = this.memoryStore.revoke(id);
    if (removed) {
      this.setState({ memory: this.memoryStore.snapshot().memories });
    }
    return removed;
  }

  clearMemory(): void {
    this.memoryStore.clear();
    this.setState({ memory: this.memoryStore.snapshot().memories });
  }

  showInlineSuggestion(text: string, targetRevision?: number): void {
    this.inlineSuggestions.show(text, targetRevision ?? this.ctx.getRevision());
  }

  acceptInlineSuggestion(): string | undefined {
    return this.inlineSuggestions.accept(this.ctx.getRevision());
  }

  dismissInlineSuggestion(): void {
    this.inlineSuggestions.dismiss();
  }

  handleInlineSuggestionKeyDown(event: KeyboardEventLike) {
    return this.inlineSuggestions.handleKeyDown(event, this.ctx.getRevision());
  }

  private resolveTransport():
    | {
        readonly ok: true;
        readonly transport: AgentTransport;
        readonly model: string;
      }
    | {
        readonly ok: false;
        readonly status: CopilotStatus;
        readonly message: string;
      } {
    const raw = this.settingsStore.getInternalSettings();
    if (this.injectedTransport) {
      return {
        ok: true,
        transport: this.injectedTransport,
        model: raw.model || "mock-model",
      };
    }
    if (!raw.egressEnabled) {
      return {
        ok: false,
        status: "offline",
        message:
          "Offline mode: enable external model requests in Settings or inject a transport.",
      };
    }
    if (!raw.apiKey.trim() || !raw.baseUrl.trim() || !raw.model.trim()) {
      return {
        ok: false,
        status: "offline",
        message:
          "Configure API key, base URL, and model in Settings before sending requests.",
      };
    }
    const key = `${raw.provider}\0${raw.baseUrl}\0${raw.model}`;
    if (
      !this.cachedTransport ||
      this.cachedTransportKey !== key ||
      this.cachedTransportApiKey !== raw.apiKey
    ) {
      this.cachedTransport = createOpenAiCompatibleTransport({
        baseUrl: raw.baseUrl,
        apiKey: raw.apiKey,
        model: raw.model,
        ...(this.fetchImpl !== undefined ? { fetchImpl: this.fetchImpl } : {}),
      });
      this.cachedTransportKey = key;
      this.cachedTransportApiKey = raw.apiKey;
    }
    return {
      ok: true,
      transport: this.cachedTransport,
      model: raw.model,
    };
  }

  private replaceMessage(
    id: string,
    updater: (message: CopilotMessage) => CopilotMessage,
  ): void {
    this.setState({
      messages: this.state.messages.map((msg) =>
        msg.id === id ? updater(msg) : msg,
      ),
    });
  }

  /**
   * Records a committed receipt idempotently. Uncommitted receipts are ignored
   * so status can never advance to `"applied"` or `"saved"` without proof.
   */
  recordReceipt(
    receipt: ToolReceipt,
    kind: "applied" | "saved" = "applied",
  ): boolean {
    if (!receipt.committed) return false;
    if (this.seenReceiptIds.has(receipt.receiptId)) return false;
    this.seenReceiptIds.add(receipt.receiptId);
    const receipts = [...this.state.receipts, receipt];
    this.setState({
      receipts,
      lastReceipt: receipt,
      status: kind,
    });
    this.onReceipt?.(receipt);
    return true;
  }

  /**
   * Restores previous turns into the UI transcript without invoking a
   * model transport or triggering paid LLM requests.
   */
  replayTranscript(entries: readonly CopilotTranscriptEntry[]): void {
    const restored = restoreTranscriptEntries(
      entries,
      this.seenReceiptIds,
      this.state.receipts,
      this.state.lastReceipt,
      (role) => this.makeMessageId(role),
    );
    const status: CopilotStatus = restored.lastReceipt?.committed
      ? "applied"
      : "idle";
    this.setState({
      messages: [...this.state.messages, ...restored.messages],
      receipts: restored.receipts,
      lastReceipt: restored.lastReceipt,
      status,
      busy: false,
      error: null,
    });
  }

  newChat(): void {
    this.abortActive("Started new chat");
    this.responseCache.clear();
    this.approvedRevision = null;
    this.setState({
      messages: [],
      pendingCandidate: null,
      error: null,
      warning: null,
      canUndo: false,
      status:
        this.state.lastReceipt?.committed === true ? this.state.status : "idle",
      modelSwitchNotice: null,
    });
  }

  abortActive(reason = "Cancelled"): void {
    this.activeRunId += 1;
    const active = this.activeAbort;
    this.activeAbort = undefined;
    if (active) {
      active.abort(new DOMException(reason, "AbortError"));
    }
    if (this.state.busy) {
      this.setState({
        busy: false,
        status: "cancelled",
        messages: this.state.messages.map((msg) =>
          msg.streaming ? { ...msg, streaming: false } : msg,
        ),
      });
    }
  }

  async runSelectionAction(actionId: SelectionActionId): Promise<void> {
    const action = SELECTION_ACTIONS.find((item) => item.id === actionId);
    if (!action) return;
    const selection = this.ctx.getSelection().trim();
    if (!selection) {
      this.setState({
        warning: "Select text or content in the document first.",
      });
      return;
    }
    await this.send(`${action.slashCommand} ${action.prompt}`, {
      scopeQuote: selection,
    });
  }

  async send(
    rawInput: string,
    options: CopilotSendOptions = {},
  ): Promise<void> {
    const prompt = rawInput.trim();
    if (!prompt || this.disposed) return;
    if (this.ctx.isReplaying()) {
      this.setState({
        warning: "Copilot actions are disabled during recovery replay.",
      });
      return;
    }

    const parsed = parseSlashCommand(prompt);
    if (parsed?.command.id === "/undo") {
      await this.undoLast();
      return;
    }

    this.abortActive("Superseded by new request");
    const runId = ++this.activeRunId;
    const abortController = new AbortController();
    this.activeAbort = abortController;
    const onExternalAbort = () => abortController.abort(options.signal?.reason);
    if (options.signal?.aborted) onExternalAbort();
    else
      options.signal?.addEventListener("abort", onExternalAbort, {
        once: true,
      });

    const scopeQuote =
      options.scopeQuote ?? (this.ctx.getSelection().trim() || undefined);
    const userMsg: CopilotMessage = {
      id: this.makeMessageId("user"),
      role: "user",
      text: prompt,
      scopeQuote,
      tools: [],
      citations: [],
      timestamp: Date.now(),
    };
    const assistantId = this.makeMessageId("assistant");
    const assistantMsg: CopilotMessage = {
      id: assistantId,
      role: "assistant",
      text: "",
      streaming: true,
      tools: [],
      citations: [],
      model: this.state.activeModel,
      timestamp: Date.now(),
    };

    this.setState({
      messages: [...this.state.messages, userMsg, assistantMsg],
      busy: true,
      status: "streaming",
      error: null,
      warning: null,
    });

    try {
      let deckProgress: CopilotDeckProgress | undefined;
      if (parsed?.command.id === "/deck") {
        const deckToolId = this.makeMessageId("tool");
        this.replaceMessage(assistantId, (msg) => ({
          ...msg,
          tools: [
            ...msg.tools,
            {
              id: deckToolId,
              name: "deck_build",
              summary: "Planning style, outline, and slides",
              state: "running",
            },
          ],
        }));
        const result = runLocalDeckPlan(
          parsed.args,
          this.deckSession,
          (progress) => {
            deckProgress = progress;
            this.replaceMessage(assistantId, (msg) => ({
              ...msg,
              deckProgress: progress,
            }));
          },
          abortController.signal,
        );
        this.replaceMessage(assistantId, (msg) => ({
          ...msg,
          deckProgress: result.progress,
          text: result.summary,
          tools: msg.tools.map((tool) =>
            tool.id === deckToolId
              ? {
                  ...tool,
                  state: result.ok ? "done" : "error",
                  summary: result.ok ? "3-slide plan ready" : "Plan failed",
                  ...(result.ok ? {} : { error: result.summary }),
                }
              : tool,
          ),
        }));
        if (!result.ok) {
          this.replaceMessage(assistantId, (msg) => ({
            ...msg,
            streaming: false,
            error: result.summary,
          }));
          this.setState({
            busy: false,
            status: "failed",
            error: result.summary,
          });
          return;
        }
        const transportAttempt = this.resolveTransport();
        if (!transportAttempt.ok) {
          this.replaceMessage(assistantId, (msg) => ({
            ...msg,
            streaming: false,
          }));
          this.setState({
            busy: false,
            status: this.state.lastReceipt?.committed
              ? this.state.status
              : "idle",
          });
          return;
        }
      }

      const resolved = this.resolveTransport();
      if (!resolved.ok) {
        this.replaceMessage(assistantId, (msg) => ({
          ...msg,
          streaming: false,
          error: resolved.message,
        }));
        this.setState({
          busy: false,
          status: resolved.status,
          error: resolved.message,
        });
        return;
      }

      const cacheKey = `${this.cacheVersion}\0${resolved.model}\0${this.state.revision}\0${prompt}\0${scopeQuote ?? ""}`;
      const cached = this.responseCache.get(cacheKey);
      if (cached !== undefined && !deckProgress) {
        const checked = sanitizeClaimedStatus(cached, this.state.receipts);
        this.replaceMessage(assistantId, (msg) => ({
          ...msg,
          streaming: false,
          text: checked.text,
          model: resolved.model,
        }));
        this.setState({
          busy: false,
          status:
            this.state.lastReceipt?.committed === true
              ? this.state.status
              : "idle",
        });
        return;
      }

      const activeSkills =
        parsed?.command.id === "/skill" && parsed.args
          ? [...(options.activeSkills ?? []), parsed.args]
          : options.activeSkills;
      const messages = buildAgentMessages({
        format: this.state.format,
        prompt,
        scopeQuote,
        activeSkills,
        memories: this.memoryStore.snapshot().memories,
        history: this.state.messages,
      });
      const deckSummaryPrefix = deckProgress
        ? `${this.state.messages.find((m) => m.id === assistantId)?.text ?? ""}\n\n`
        : "";
      let streamedText = deckSummaryPrefix;
      let receivedDelta = false;

      const onEvent = (event: AgentStreamEvent) => {
        if (runId !== this.activeRunId || abortController.signal.aborted) {
          return;
        }
        if (event.type === "text_delta") {
          receivedDelta = true;
          streamedText += event.delta;
          this.replaceMessage(assistantId, (msg) => ({
            ...msg,
            text: streamedText,
          }));
        } else if (event.type === "tool_call") {
          const toolEntry: CopilotToolActivity = {
            id: event.toolCall.id,
            name: event.toolCall.name,
            summary: event.toolCall.name,
            state: "done",
          };
          this.replaceMessage(assistantId, (msg) => ({
            ...msg,
            tools: msg.tools.some((t) => t.id === toolEntry.id)
              ? msg.tools
              : [...msg.tools, toolEntry],
          }));
        }
      };

      const response = await resolved.transport.send(
        {
          model: resolved.model,
          messages,
          stream: true,
        },
        { signal: abortController.signal, onEvent },
      );

      if (runId !== this.activeRunId || abortController.signal.aborted) {
        return;
      }

      const finalRaw = receivedDelta
        ? streamedText
        : deckSummaryPrefix
          ? response.text
            ? `${deckSummaryPrefix}${response.text}`
            : deckSummaryPrefix.trimEnd()
          : response.text;
      const checked = sanitizeClaimedStatus(finalRaw, this.state.receipts);
      if (!deckProgress && response.text.trim().length > 0) {
        this.responseCache.set(cacheKey, response.text);
      }

      this.replaceMessage(assistantId, (msg) => ({
        ...msg,
        streaming: false,
        text: checked.text,
        model: response.model || resolved.model,
      }));
      this.setState({
        busy: false,
        status:
          this.state.lastReceipt?.committed === true
            ? this.state.status
            : "idle",
        warning:
          checked.unbackedClaims.length > 0
            ? checked.unbackedClaims.join(" ")
            : null,
      });
    } catch (error) {
      if (runId !== this.activeRunId) return;
      if (isAbortError(error, abortController.signal)) {
        this.replaceMessage(assistantId, (msg) => ({
          ...msg,
          streaming: false,
        }));
        this.setState({ busy: false, status: "cancelled" });
        return;
      }
      const message = this.safeError(error);
      const offline = isOfflineError(error);
      const nextStatus: CopilotStatus = offline ? "offline" : "failed";
      this.replaceMessage(assistantId, (msg) => ({
        ...msg,
        streaming: false,
        error: message,
      }));
      this.setState({
        busy: false,
        status: nextStatus,
        error: message,
      });
    } finally {
      options.signal?.removeEventListener("abort", onExternalAbort);
      if (this.activeAbort === abortController) {
        this.activeAbort = undefined;
      }
    }
  }

  /**
   * Stages a reviewable edit candidate via `ctx.previewTransaction`.
   * DOCX uses tracked revisions; XLSX/PPTX/PDF use candidate diffs.
   */
  async stageCandidate(input: StageCandidateInput): Promise<CopilotCandidate> {
    const candidate = await createCandidatePreview({
      ctx: this.ctx,
      format: this.state.format,
      candidateId: `cand_${this.nextCandidateId++}`,
      label: input.label,
      diffSummary: input.diffSummary,
      build: input.build,
      defaultAuthor: this.trackingAuthor,
      trackingAuthor: input.trackingAuthor,
    });
    this.setState({
      pendingCandidate: candidate,
      status: "waiting_approval",
      error: null,
    });
    return candidate;
  }

  /** Commits the pending candidate after verifying revision freshness and receipt proof. */
  async approveCandidate(): Promise<ToolReceipt | null> {
    const candidate = this.state.pendingCandidate;
    if (!candidate || candidate.status !== "pending") return null;
    if (this.committing) return null;
    if (this.ctx.isReplaying()) {
      throw new DocumentError(
        "replay-blocked",
        "Cannot approve candidate during recovery replay",
        "",
        -1,
      );
    }
    if (!this.ctx.commitPreview) {
      throw new DocumentError(
        "unavailable",
        "Host does not provide commitPreview",
        "",
        -1,
      );
    }
    if (
      this.ctx.getDocumentId() !== this.state.documentId ||
      this.ctx.getRevision() !== candidate.revision
    ) {
      this.setState({
        pendingCandidate: null,
        status: "failed",
        error: "Document changed before approval; candidate discarded.",
      });
      throw new AgentError(
        "STALE_REVISION",
        "Document changed before candidate approval",
        { retryable: false },
      );
    }

    this.committing = true;
    this.setState({ busy: true, error: null });
    try {
      const result = await this.ctx.commitPreview(candidate.preview);
      if (!result.committed || !result.changed) {
        this.setState({
          busy: false,
          pendingCandidate: null,
          status:
            this.state.lastReceipt?.committed === true
              ? this.state.status
              : "idle",
          warning: "Commit produced no changes; no receipt issued.",
        });
        return null;
      }
      const receipt = buildCommittedReceipt(
        candidate,
        result,
        Boolean(this.ctx.undo),
      );
      this.approvedRevision = result.revision;
      const savedRev = this.ctx.getSavedRevision?.() ?? 0;
      const modified = this.ctx.isModified?.() ?? true;
      const kind =
        savedRev >= result.revision && !modified ? "saved" : "applied";
      const accepted = this.recordReceipt(receipt, kind);
      this.setState({
        busy: false,
        pendingCandidate: null,
        canUndo: Boolean(this.ctx.undo),
        revision: result.revision,
        messages: attachReceiptToLastAssistant(this.state.messages, receipt),
      });
      return accepted ? receipt : null;
    } catch (error) {
      const message = this.safeError(error);
      this.setState({
        busy: false,
        status: "failed",
        error: message,
      });
      throw toAgentError(error, "TOOL_FAILED");
    } finally {
      this.committing = false;
    }
  }

  /** Discards the pending candidate with zero document mutations. */
  rejectCandidate(): void {
    if (!this.state.pendingCandidate) return;
    this.setState({
      pendingCandidate: null,
      status:
        this.state.lastReceipt?.committed === true ? this.state.status : "idle",
      warning: "Candidate edit rejected; document unchanged.",
    });
  }

  /** Undoes the last approved Copilot edit in a single undo step. */
  async undoLast(): Promise<void> {
    if (!this.ctx.undo || this.approvedRevision === null) {
      this.setState({ warning: "No approved Copilot edit to undo." });
      return;
    }
    const targetRevision = this.approvedRevision;
    await this.ctx.undo(() => {
      if (this.ctx.getRevision() !== targetRevision) {
        throw new AgentError(
          "STALE_REVISION",
          "Document changed since the last approved Copilot edit",
          { retryable: false },
        );
      }
    });
    this.approvedRevision = null;
    this.setState({
      canUndo: false,
      status: "undone",
      revision: this.ctx.getRevision(),
    });
  }

  /** Verifies revision/contentVersion before jumping to a citation. */
  async jumpToCitation(
    citation: CopilotCitation,
  ): Promise<CopilotCitationJumpResult> {
    const result = await verifyAndJumpToCitation(
      this.ctx,
      citation,
      this.getContentRevision?.(),
    );
    this.setState({ warning: result.ok ? null : result.message });
    return result;
  }

  /** Marks the latest committed receipt as saved when host confirms save. */
  markSaved(savedRevision: number): void {
    if (
      this.state.lastReceipt?.committed === true &&
      savedRevision >= this.state.lastReceipt.revision
    ) {
      this.setState({ status: "saved" });
    }
  }

  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.activeAbort?.abort(
      new DOMException("Controller disposed", "AbortError"),
    );
    this.activeAbort = undefined;
    this.unsubscribeSettings();
    this.unsubscribeSuggestions();
    this.unsubscribeHost?.();
    this.responseCache.clear();
    this.listeners.clear();
  }
}
