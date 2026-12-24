import { DocumentError } from "@wasmoffice/wasm";
import {
  CORE_PLUGIN_CAPABILITIES,
  type CorePlugin,
  type CorePluginCapability,
  type CorePluginContext,
  type PluginCommandDecision,
  type PluginCommitEvent,
  type PluginErrorEvent,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginTeardown,
} from "@wasmoffice/wasm/plugins";

export {
  CORE_PLUGIN_CAPABILITIES,
  type CorePlugin,
  type CorePluginCapability,
  type CorePluginContext,
  type PluginCommandDecision,
  type PluginCommitEvent,
  type PluginErrorEvent,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginTeardown,
};

export type PluginCommandRecord = Record<string, unknown> & {
  readonly operation: string;
};

export interface NodePluginOptions {
  readonly plugins?: readonly CorePlugin[] | undefined;
  readonly onPluginError?: PluginErrorHandler | undefined;
}

const supportedCapabilities: ReadonlySet<string> = new Set(
  CORE_PLUGIN_CAPABILITIES,
);

function isValidCommandRecord(value: unknown): value is PluginCommandRecord {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false;
  }
  const op = (value as { readonly operation?: unknown }).operation;
  return typeof op === "string" && op.length > 0;
}

function isDetachedBuffer(bytes: Uint8Array): boolean {
  const buffer = bytes.buffer as ArrayBufferLike & { detached?: boolean };
  return buffer.detached === true;
}

function wrapPluginError(
  pluginId: string,
  hook: string,
  error: unknown,
): DocumentError {
  if (error instanceof DocumentError) return error;
  const message =
    error instanceof Error
      ? error.message
      : `Plugin "${pluginId}" ${hook} failed`;
  return new DocumentError("plugin-error", message, pluginId, -1, "input");
}

/**
 * Validate plugin metadata, version, format compatibility, declared
 * capabilities, and duplicate IDs before installing any plugin.
 */
export function validateCorePlugins(
  plugins: readonly CorePlugin[],
  format: PluginFormat,
): readonly CorePlugin[] {
  if (!Array.isArray(plugins)) {
    throw new DocumentError(
      "invalid-plugin",
      "Plugins must be provided as an array",
      "",
      -1,
      "input",
    );
  }
  const seenIds = new Set<string>();
  const validated: CorePlugin[] = [];
  for (const plugin of plugins) {
    if (
      typeof plugin !== "object" ||
      plugin === null ||
      typeof plugin.id !== "string" ||
      plugin.id.trim().length === 0
    ) {
      throw new DocumentError(
        "invalid-plugin",
        "Each plugin must have a non-empty string id",
        "",
        -1,
        "input",
      );
    }
    if (seenIds.has(plugin.id)) {
      throw new DocumentError(
        "duplicate-plugin",
        `Duplicate plugin id "${plugin.id}"`,
        plugin.id,
        -1,
        "input",
      );
    }
    seenIds.add(plugin.id);

    if (plugin.apiVersion !== 1) {
      throw new DocumentError(
        "unsupported-plugin-version",
        `Plugin "${plugin.id}" apiVersion must be 1`,
        plugin.id,
        -1,
        "input",
      );
    }
    if (
      !Array.isArray(plugin.formats) ||
      plugin.formats.length === 0 ||
      !plugin.formats.includes(format)
    ) {
      throw new DocumentError(
        "unsupported-plugin-format",
        `Plugin "${plugin.id}" does not support format "${format}"`,
        plugin.id,
        -1,
        "input",
      );
    }
    if (!Array.isArray(plugin.capabilities)) {
      throw new DocumentError(
        "invalid-plugin",
        `Plugin "${plugin.id}" capabilities must be an array`,
        plugin.id,
        -1,
        "input",
      );
    }
    for (const cap of plugin.capabilities) {
      if (typeof cap !== "string" || !supportedCapabilities.has(cap)) {
        throw new DocumentError(
          "unsupported-capability",
          `Plugin "${plugin.id}" requires unsupported capability "${String(cap)}"`,
          plugin.id,
          -1,
          "input",
        );
      }
    }
    if (plugin.install !== undefined && typeof plugin.install !== "function") {
      throw new DocumentError(
        "invalid-plugin",
        `Plugin "${plugin.id}" install hook must be a function`,
        plugin.id,
        -1,
        "input",
      );
    }
    validated.push(plugin);
  }
  return validated;
}

async function runCleanupsReverse(
  cleanups: readonly {
    readonly pluginId: string;
    readonly teardown: PluginTeardown;
  }[],
  onError?: PluginErrorHandler,
): Promise<void> {
  for (let i = cleanups.length - 1; i >= 0; i -= 1) {
    const entry = cleanups[i];
    if (!entry) continue;
    try {
      await entry.teardown();
    } catch (error) {
      if (onError) {
        try {
          onError({ pluginId: entry.pluginId, hook: "dispose", error });
        } catch {
          // Isolate error reporter failures.
        }
      }
    }
  }
}

interface InstalledNodePlugin {
  readonly plugin: CorePlugin;
  readonly ctx: CorePluginContext;
  teardown: PluginTeardown | undefined;
}

/**
 * Isolated per-session host managing zero-DOM `CorePlugin` lifecycle and hooks.
 */
export class NodePluginHost {
  readonly format: PluginFormat;
  readonly plugins: readonly CorePlugin[];
  private readonly records: InstalledNodePlugin[];
  private readonly onError: PluginErrorHandler | undefined;
  private currentRevision = 0;
  private readonly _hasBeforeCommand: boolean;
  private readonly _hasBeforeSave: boolean;
  private readonly _hasOnCommit: boolean;
  private closePromise: Promise<void> | undefined;

  private constructor(
    format: PluginFormat,
    records: InstalledNodePlugin[],
    onError?: PluginErrorHandler,
  ) {
    this.format = format;
    this.records = records;
    this.plugins = records.map((r) => r.plugin);
    this.onError = onError;
    this._hasBeforeCommand = this.plugins.some(
      (p) => p.beforeCommand !== undefined,
    );
    this._hasBeforeSave = this.plugins.some((p) => p.beforeSave !== undefined);
    this._hasOnCommit = this.plugins.some((p) => p.onCommit !== undefined);
  }

  get hasBeforeCommand(): boolean {
    return this._hasBeforeCommand;
  }

  get hasBeforeSave(): boolean {
    return this._hasBeforeSave;
  }

  get hasOnCommit(): boolean {
    return this._hasOnCommit;
  }

  get isClosed(): boolean {
    return this.closePromise !== undefined;
  }

  static async create(
    format: PluginFormat,
    plugins: readonly CorePlugin[],
    sessionId?: number,
    onError?: PluginErrorHandler,
  ): Promise<NodePluginHost> {
    const validated = validateCorePlugins(plugins, format);
    const records: InstalledNodePlugin[] = [];
    const cleanups: { pluginId: string; teardown: PluginTeardown }[] = [];
    let hostRef: NodePluginHost | undefined;
    for (const plugin of validated) {
      const ctx: CorePluginContext = Object.freeze({
        pluginId: plugin.id,
        format,
        tier: "core",
        capabilities: new Set(plugin.capabilities),
        isReplaying: () => false,
        getRevision: () => hostRef?.currentRevision ?? 0,
        ...(sessionId !== undefined ? { sessionId } : {}),
      });
      const record: InstalledNodePlugin = { plugin, ctx, teardown: undefined };
      if (plugin.install) {
        try {
          const teardown = await plugin.install(ctx);
          if (typeof teardown === "function") {
            record.teardown = teardown;
            cleanups.push({ pluginId: plugin.id, teardown });
          }
        } catch (error) {
          await runCleanupsReverse(cleanups, onError);
          throw wrapPluginError(plugin.id, "install", error);
        }
      }
      records.push(record);
    }
    hostRef = new NodePluginHost(format, records, onError);
    return hostRef;
  }

  async runBeforeCommand(
    command: PluginCommandRecord,
    revision: number,
  ): Promise<PluginCommandRecord> {
    if (this.isClosed) {
      throw new DocumentError(
        "closed-session",
        "Plugin host is closed",
        "",
        -1,
        "input",
      );
    }
    this.currentRevision = revision;
    let current: PluginCommandRecord = { ...command };
    for (const record of this.records) {
      const hook = record.plugin.beforeCommand;
      if (!hook) continue;
      let decision: PluginCommandDecision;
      try {
        decision = await hook(record.ctx, { ...current });
      } catch (error) {
        throw wrapPluginError(record.plugin.id, "beforeCommand", error);
      }
      if (typeof decision !== "object" || decision === null) {
        throw new DocumentError(
          "invalid-plugin",
          `Plugin "${record.plugin.id}" beforeCommand returned an invalid result`,
          record.plugin.id,
          -1,
          "input",
        );
      }
      if (decision.action === "allow") {
        continue;
      }
      if (decision.action === "reject") {
        const code =
          typeof decision.code === "string" && decision.code.length > 0
            ? decision.code
            : "plugin-rejected";
        const reason =
          typeof decision.reason === "string" && decision.reason.length > 0
            ? decision.reason
            : `Command rejected by plugin "${record.plugin.id}"`;
        throw new DocumentError(code, reason, record.plugin.id, -1, "input");
      }
      if (decision.action === "rewrite") {
        if (!isValidCommandRecord(decision.command)) {
          throw new DocumentError(
            "invalid-plugin",
            `Plugin "${record.plugin.id}" beforeCommand rewrite must return a command object with a non-empty operation`,
            record.plugin.id,
            -1,
            "input",
          );
        }
        current = { ...decision.command } as PluginCommandRecord;
        continue;
      }
      throw new DocumentError(
        "invalid-plugin",
        `Plugin "${record.plugin.id}" beforeCommand returned an unknown action`,
        record.plugin.id,
        -1,
        "input",
      );
    }
    return current;
  }

  /**
   * Transform candidate save bytes in registration order without mutating the
   * caller's input buffer. Any failure throws and leaves original bytes intact.
   */
  async runBeforeSave(
    bytes: Uint8Array,
    revision: number,
  ): Promise<Uint8Array> {
    if (this.isClosed) {
      throw new DocumentError(
        "closed-session",
        "Plugin host is closed",
        "",
        -1,
        "save",
      );
    }
    this.currentRevision = revision;
    let working = Uint8Array.from(bytes);
    for (const record of this.records) {
      const hook = record.plugin.beforeSave;
      if (!hook) continue;
      let next: Uint8Array | void;
      try {
        next = await hook(record.ctx, Uint8Array.from(working));
      } catch (error) {
        throw wrapPluginError(record.plugin.id, "beforeSave", error);
      }
      if (next === undefined) continue;
      if (!(next instanceof Uint8Array) || isDetachedBuffer(next)) {
        throw new DocumentError(
          "invalid-plugin",
          `Plugin "${record.plugin.id}" beforeSave must return a non-detached Uint8Array or void`,
          record.plugin.id,
          -1,
          "save",
        );
      }
      working = Uint8Array.from(next);
    }
    return working;
  }

  /**
   * Notify plugins after the core confirms a commit. Listener failures are
   * isolated and never revert the committed operation.
   */
  async runOnCommit(event: PluginCommitEvent): Promise<void> {
    this.currentRevision = event.revision;
    if (!this._hasOnCommit) return;
    for (const record of this.records) {
      const hook = record.plugin.onCommit;
      if (!hook) continue;
      try {
        await hook(record.ctx, event);
      } catch (error) {
        if (this.onError) {
          try {
            this.onError({
              pluginId: record.plugin.id,
              hook: "onCommit",
              error,
            });
          } catch {
            // Isolate observer and reporter errors so confirmed commits never revert.
          }
        }
      }
    }
  }

  close(): Promise<void> {
    if (this.closePromise) return this.closePromise;
    const cleanups: { pluginId: string; teardown: PluginTeardown }[] = [];
    for (const record of this.records) {
      const teardown = record.teardown;
      record.teardown = undefined;
      if (teardown) cleanups.push({ pluginId: record.plugin.id, teardown });
    }
    this.closePromise = runCleanupsReverse(cleanups, this.onError);
    return this.closePromise;
  }
}

export interface TransactionOptions {
  readonly signal?: AbortSignal | undefined;
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly attachments?: readonly Uint8Array[] | undefined;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface TransactionBuilder<
  TCommand extends PluginCommandRecord = PluginCommandRecord,
> {
  readonly format: PluginFormat;
  readonly baseRevision: number;
  readonly size: number;
  add(command: TCommand): this;
  attach(bytes: Uint8Array): number;
}

export interface BatchStepErrorInfo {
  readonly stepIndex: number;
  readonly operation: string;
  readonly code: string;
  readonly message: string;
  readonly part: string;
  readonly offset: number;
}

export interface TransactionResult {
  readonly committed: boolean;
  readonly dryRun: boolean;
  readonly changed: boolean;
  readonly revision: number;
  readonly contentRevision?: number | undefined;
  readonly appliedSteps: number;
  readonly candidateId?: string | undefined;
  readonly summary: unknown;
  readonly state: unknown;
  readonly error?: BatchStepErrorInfo | undefined;
}

export interface TransactionPreview extends TransactionResult {
  readonly format: PluginFormat;
  readonly label: string;
  readonly baseRevision: number;
  readonly commands: readonly PluginCommandRecord[];
  readonly attachments: readonly Uint8Array[];
  readonly profile?: Readonly<Record<string, string>> | undefined;
  readonly trackingAuthor?: string | undefined;
  readonly trackingDate?: string | undefined;
}

export interface CollectedBatch {
  readonly baseRevision: number;
  readonly commands: PluginCommandRecord[];
  readonly attachments: Uint8Array[];
  readonly profile: Readonly<Record<string, string>> | undefined;
  readonly trackingAuthor: string | undefined;
  readonly trackingDate: string | undefined;
}

const forbiddenBatchPrefixes = [
  "executeBatch",
  "save",
  "export",
  "undo",
  "redo",
  "open",
  "import",
  "close",
  "compile",
  "generate",
  "compare",
  "begin",
  "pull",
  "cancel",
  "start",
  "supply",
] as const;

const forbiddenBatchOps: ReadonlySet<string> = new Set([
  "getDocxDiffPage",
  "getXlsxDiffPage",
  "getPptxDiffPage",
  "insertExternalMedia",
  "fillExternalMedia",
]);

const allowedBatchCreateOps: Readonly<
  Record<PluginFormat, ReadonlySet<string>>
> = {
  docx: new Set(["createStyle"]),
  xlsx: new Set(),
  pptx: new Set(),
  pdf: new Set(["createPdfField"]),
};

export const batchOperationByFormat: Readonly<Record<PluginFormat, string>> = {
  docx: "executeBatchDocx",
  xlsx: "executeBatchXlsx",
  pptx: "executeBatchPptx",
  pdf: "executeBatchPdf",
};

export function isForbiddenBatchOperation(
  format: PluginFormat,
  operation: string,
): boolean {
  if (forbiddenBatchOps.has(operation)) return true;
  if (operation.startsWith("create")) {
    return !allowedBatchCreateOps[format].has(operation);
  }
  return forbiddenBatchPrefixes.some((prefix) => operation.startsWith(prefix));
}

export function batchFailedError(
  error: BatchStepErrorInfo | undefined,
  label: string,
): DocumentError {
  if (error) {
    return new DocumentError(
      error.code || "invalid-operation",
      `Batch "${label}" failed at step ${error.stepIndex} (${error.operation}): ${error.message}`,
      error.part,
      error.offset,
      "engine",
    );
  }
  return new DocumentError(
    "invalid-operation",
    `Batch "${label}" did not commit`,
    "",
    -1,
    "engine",
  );
}

export function normalizeBatchResult(raw: unknown): TransactionResult {
  const obj =
    typeof raw === "object" && raw !== null
      ? (raw as Record<string, unknown>)
      : {};
  const errObj =
    typeof obj.error === "object" && obj.error !== null
      ? (obj.error as BatchStepErrorInfo)
      : undefined;
  return {
    committed: obj.committed === true,
    dryRun: obj.dryRun === true,
    changed: obj.changed === true,
    revision: typeof obj.revision === "number" ? obj.revision : 0,
    ...(typeof obj.contentRevision === "number"
      ? { contentRevision: obj.contentRevision }
      : {}),
    appliedSteps: typeof obj.appliedSteps === "number" ? obj.appliedSteps : 0,
    ...(typeof obj.candidateId === "string" && obj.candidateId.length > 0
      ? { candidateId: obj.candidateId }
      : {}),
    summary: obj.summary,
    state: obj.state,
    ...(errObj !== undefined ? { error: errObj } : {}),
  };
}

export async function collectBatchCommands(
  format: PluginFormat,
  baseRevision: number,
  _sessionId: number,
  pluginHost: NodePluginHost | undefined,
  label: string,
  fn: (tx: TransactionBuilder<PluginCommandRecord>) => void | Promise<void>,
  options?: TransactionOptions,
): Promise<CollectedBatch> {
  if (typeof label !== "string" || label.trim().length === 0) {
    throw new DocumentError(
      "invalid-operation",
      "Transaction label must be a non-empty string",
      "",
      -1,
      "input",
    );
  }
  const commands: PluginCommandRecord[] = [];
  const attachments: Uint8Array[] = (options?.attachments ?? []).map(
    (bytes) => {
      if (!(bytes instanceof Uint8Array)) {
        throw new DocumentError(
          "invalid-operation",
          "Batch attachment must be a Uint8Array",
          "",
          -1,
          "input",
        );
      }
      return Uint8Array.from(bytes);
    },
  );
  let active = true;
  const assertActive = () => {
    if (!active) {
      throw new DocumentError(
        "invalid-operation",
        "Transaction builder is no longer active",
        "",
        -1,
        "input",
      );
    }
  };
  const builder: TransactionBuilder<PluginCommandRecord> = {
    format,
    baseRevision,
    get size() {
      return commands.length;
    },
    add(command) {
      assertActive();
      if (!isValidCommandRecord(command)) {
        throw new DocumentError(
          "invalid-operation",
          "Transaction command must be an object with a non-empty operation",
          "",
          -1,
          "input",
        );
      }
      if (isForbiddenBatchOperation(format, command.operation)) {
        throw new DocumentError(
          "invalid-operation",
          `Operation "${command.operation}" is forbidden inside a transaction`,
          "",
          -1,
          "input",
        );
      }
      commands.push({ ...command });
      return builder;
    },
    attach(bytes) {
      assertActive();
      if (!(bytes instanceof Uint8Array) || isDetachedBuffer(bytes)) {
        throw new DocumentError(
          "invalid-operation",
          "Transaction attachment must be a non-detached Uint8Array",
          "",
          -1,
          "input",
        );
      }
      const index = attachments.length;
      attachments.push(Uint8Array.from(bytes));
      return index;
    },
  };
  try {
    await fn(builder);
  } finally {
    active = false;
  }
  if (commands.length === 0) {
    throw new DocumentError(
      "invalid-operation",
      "Transaction batch must contain at least one command",
      "",
      -1,
      "input",
    );
  }
  const finalCommands: PluginCommandRecord[] = [];
  for (const cmd of commands) {
    const checked = pluginHost?.hasBeforeCommand
      ? await pluginHost.runBeforeCommand(cmd, baseRevision)
      : cmd;
    if (isForbiddenBatchOperation(format, checked.operation)) {
      throw new DocumentError(
        "invalid-operation",
        `Operation "${checked.operation}" is forbidden inside a transaction`,
        "",
        -1,
        "input",
      );
    }
    finalCommands.push(checked);
  }
  return {
    baseRevision,
    commands: finalCommands,
    attachments,
    profile: options?.profile,
    trackingAuthor: options?.trackingAuthor,
    trackingDate: options?.trackingDate,
  };
}

export function buildBatchWireCommand(
  format: PluginFormat,
  label: string,
  baseRevision: number,
  commands: readonly PluginCommandRecord[],
  packedAttachments: Uint8Array | undefined,
  dryRun: boolean,
  candidateId: string | undefined,
  profile: Readonly<Record<string, string>> | undefined,
  trackingAuthor?: string | undefined,
  trackingDate?: string | undefined,
): Record<string, unknown> {
  return {
    operation: batchOperationByFormat[format],
    revision: baseRevision,
    label,
    commands,
    ...(packedAttachments !== undefined
      ? { attachments: packedAttachments }
      : {}),
    dryRun,
    ...(candidateId !== undefined ? { candidateId } : {}),
    ...(profile !== undefined && (format === "docx" || format === "pptx")
      ? { profile }
      : {}),
    ...(format === "docx" && trackingAuthor !== undefined
      ? { trackingAuthor }
      : {}),
    ...(format === "docx" && trackingDate !== undefined
      ? { trackingDate }
      : {}),
  };
}

export function validatePreviewForCommit(
  format: PluginFormat,
  preview: TransactionPreview,
): void {
  if (preview.format !== format) {
    throw new DocumentError(
      "invalid-operation",
      `Preview format "${preview.format}" does not match session format "${format}"`,
      "",
      -1,
      "input",
    );
  }
  if (!preview.dryRun) {
    throw new DocumentError(
      "invalid-operation",
      "commitPreview requires a dry-run TransactionPreview",
      "",
      -1,
      "input",
    );
  }
  if (preview.error) {
    throw batchFailedError(preview.error, preview.label);
  }
}

export function singleChunkPuller(bytes: Uint8Array): () => Promise<{
  readonly offset: string;
  readonly bytes: Uint8Array;
  readonly more: boolean;
  readonly validated: boolean;
}> {
  let sent = false;
  return () => {
    if (sent) {
      return Promise.reject(
        new DocumentError(
          "invalid-operation",
          "Buffered save stream already drained",
          "",
          -1,
          "save",
        ),
      );
    }
    sent = true;
    return Promise.resolve({
      offset: "0",
      bytes,
      more: false,
      validated: true,
    });
  };
}
