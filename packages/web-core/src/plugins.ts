import { DocumentError } from "@wasmoffice/wasm";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import {
  normalizeShortcut,
  type CommandDefinition,
  type CommandTarget,
} from "./editor-commands.js";
import type { RevealOptions } from "./reveal.js";
import {
  assertValidBatchWireCommand,
  type TransactionBuilder,
  type TransactionPreview,
  type TransactionResult,
} from "./transaction.js";
import {
  CORE_PLUGIN_CAPABILITIES,
  WEB_HOST_PLUGIN_CAPABILITIES,
  type CorePlugin,
  type CorePluginCapability,
  type CorePluginContext,
  type PluginCommandDecision,
  type PluginCommandOutcome,
  type PluginCommitEvent,
  type PluginErrorEvent,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginHookName,
  type PluginHostOptions,
  type PluginHostReserved,
  type PluginMenuItem,
  type PluginMenus,
  type PluginPasteData,
  type PluginPasteDecision,
  type PluginPasteOutcome,
  type PluginQueryOptions,
  type PluginSelectionEvent,
  type PluginShortcut,
  type PluginTarget,
  type PluginTeardown,
  type PluginTier,
  type PluginTransactionOptions,
  type SessionPluginOptions,
  type WebHostPlugin,
  type WebPluginContext,
  type WebPluginOverlayContext,
} from "./plugin-types.js";

export {
  CORE_PLUGIN_CAPABILITIES,
  WEB_HOST_PLUGIN_CAPABILITIES,
  type CorePlugin,
  type CorePluginCapability,
  type CorePluginContext,
  type PluginCommandDecision,
  type PluginCommandOutcome,
  type PluginCommitEvent,
  type PluginErrorEvent,
  type PluginErrorHandler,
  type PluginFormat,
  type PluginHookName,
  type PluginHostOptions,
  type PluginHostReserved,
  type PluginMenuItem,
  type PluginMenus,
  type PluginPasteData,
  type PluginPasteDecision,
  type PluginPasteOutcome,
  type PluginQueryOptions,
  type PluginSelectionEvent,
  type PluginShortcut,
  type PluginTarget,
  type PluginTeardown,
  type PluginTier,
  type PluginTransactionOptions,
  type SessionPluginOptions,
  type WebHostPlugin,
  type WebPluginContext,
  type WebPluginOverlayContext,
};

interface InstalledPluginRecord<Cmd> {
  readonly plugin: WebHostPlugin<Cmd>;
  readonly coreCtx: CorePluginContext;
  readonly webCtx: WebPluginContext;
  readonly commandIds: string[];
  readonly shortcutKeys: string[];
  readonly ribbonIds: string[];
  readonly contextMenuIds: string[];
  installTeardown: PluginTeardown | undefined;
  overlayTeardown: PluginTeardown | undefined;
}

const READ_ONLY_OP_PATTERN =
  /^(?:query|default|fileBudget|rangeStats|pdfFileBudget|pdfRangeStats|save|export|convert|copy|extract|inspect|render|viewport|present|layout|find|search|preview|prepare|thumbnail|compare|selected|rasterHeader|decode|clipboard$|editState$|validate)/;
const NON_COMMITTING_OP_PATTERN =
  /^(?:open|create(?:Docx|Xlsx|Pptx|Pdf)$|import(?:DocxMarkup|XlsxDelimited)$|close|cancel.*(?:Range|Stream)$|register|configure|get|list|read|hit|caret|flow$|compile.*Template$|generate.*Template$|diff|outline(?:Docx|Xlsx|Pptx|Pdf)$|audit(?:Docx|Xlsx|Pptx|Pdf)$|.*PageGeometryIndex$)/;
const SAVE_OP_PATTERN = /^save(?:Docx|Xlsx|Pptx|Pdf|EncryptedPdf)$/;
const FORBIDDEN_REWRITE_OP_PATTERN = /^(?:open|create|save|export)/;

const pluginError = (code: string, message: string) =>
  new DocumentError(code, message, "", -1);
const isPlainObject = (value: unknown): value is Record<string, unknown> =>
  value !== null && typeof value === "object" && !Array.isArray(value);

/** Creates an isolated shallow record copy of a command object for plugin inspection. */
export function toCommandRecord(command: object): Record<string, unknown> {
  return Object.fromEntries(Object.entries(command));
}

/** Returns true when `operation` is read-only or non-committing and should not emit `onCommit`. */
export function isReadOnlyCommandOperation(operation: string): boolean {
  return (
    READ_ONLY_OP_PATTERN.test(operation) ||
    NON_COMMITTING_OP_PATTERN.test(operation)
  );
}

/** Returns true when `operation` saves document bytes eligible for `beforeSave`. */
export function isSaveCommandOperation(operation: string): boolean {
  return SAVE_OP_PATTERN.test(operation);
}

/** Validates a command returned by `beforeCommand` before it reaches core/Worker dispatch. */
export function validateRewrittenSessionCommand(
  format: PluginFormat,
  originalOperation: string,
  rewritten: unknown,
): Record<string, unknown> & { readonly operation: string } {
  if (!isPlainObject(rewritten))
    throw pluginError(
      "invalid-operation",
      "Rewritten command must be a plain object",
    );
  const operation = rewritten["operation"];
  if (typeof operation !== "string" || operation.length === 0) {
    throw pluginError(
      "invalid-operation",
      "Rewritten command requires a non-empty string operation",
    );
  }
  if (originalOperation.startsWith("executeBatch")) {
    if (operation !== originalOperation) {
      throw pluginError(
        "forbidden-operation",
        `Plugin cannot rewrite "${originalOperation}" into "${operation}"`,
      );
    }
    return { ...assertValidBatchWireCommand(format, rewritten) };
  }
  if (operation.startsWith("executeBatch")) {
    throw pluginError(
      "forbidden-operation",
      "Plugin cannot rewrite a single command into a batch command",
    );
  }
  if (
    operation !== originalOperation &&
    FORBIDDEN_REWRITE_OP_PATTERN.test(operation)
  ) {
    throw pluginError(
      "forbidden-operation",
      `Plugin cannot rewrite "${originalOperation}" into "${operation}"`,
    );
  }
  return { ...rewritten, operation };
}

/** Builds a `PluginCommitEvent` from a confirmed command result, or `undefined` when non-committing. */
export function buildCommitEventFromResult(
  format: PluginFormat,
  operation: string,
  result: unknown,
  source: "command" | "transaction" = "command",
): PluginCommitEvent | undefined {
  if (isReadOnlyCommandOperation(operation) || !isPlainObject(result))
    return undefined;
  if (
    operation.startsWith("executeBatch") &&
    (result["committed"] !== true ||
      result["dryRun"] === true ||
      result["changed"] !== true)
  ) {
    return undefined;
  }
  const revision = result["revision"];
  if (typeof revision !== "number" || !Number.isSafeInteger(revision))
    return undefined;
  const contentRevision = result["contentRevision"];
  return {
    format,
    operation,
    revision,
    ...(typeof contentRevision === "number" &&
    Number.isSafeInteger(contentRevision)
      ? { contentRevision }
      : {}),
    changed: typeof result["changed"] === "boolean" ? result["changed"] : true,
    ...(result["summary"] !== undefined ? { summary: result["summary"] } : {}),
    source,
  };
}

/** Applies `transform` to either a raw `Uint8Array` or a `{ bytes: Uint8Array }` save result. */
export async function applySaveBytesTransform(
  result: unknown,
  transform: (bytes: Uint8Array) => Promise<Uint8Array>,
): Promise<unknown> {
  if (result instanceof Uint8Array) return transform(result);
  if (isPlainObject(result) && result["bytes"] instanceof Uint8Array) {
    const next = await transform(result["bytes"]);
    return next === result["bytes"] ? result : { ...result, bytes: next };
  }
  return result;
}

function validateShortcutKey(
  pluginId: string,
  label: string,
  raw: string,
  seen: Set<string>,
): void {
  const key = normalizeShortcut(raw);
  if (!key)
    throw pluginError(
      "invalid-operation",
      `${label} "${raw}" from plugin "${pluginId}" is invalid`,
    );
  if (seen.has(key))
    throw pluginError(
      "shortcut-conflict",
      `${label} "${raw}" from plugin "${pluginId}" conflicts with an existing shortcut`,
    );
  seen.add(key);
}

function validateMenuItems(
  pluginId: string,
  zone: "ribbon" | "contextMenu",
  items: readonly PluginMenuItem[],
  seen: Set<string>,
): void {
  for (const item of items) {
    if (
      typeof item.id !== "string" ||
      !item.id.trim() ||
      typeof item.commandId !== "string" ||
      !item.commandId.trim()
    ) {
      throw pluginError(
        "invalid-operation",
        `Plugin "${pluginId}" defines an invalid ${zone} menu item`,
      );
    }
    if (seen.has(item.id))
      throw pluginError(
        "duplicate-menu-item",
        `Menu item "${item.id}" from plugin "${pluginId}" conflicts in ${zone}`,
      );
    seen.add(item.id);
  }
}

/** Instance-isolated plugin registry supporting pre-mutation validation, LIFO rollback, and replay suppression. */
export class PluginHost<Cmd = Record<string, unknown>> {
  readonly format: PluginFormat;
  readonly tier: PluginTier;
  private readonly supportedCapabilities: ReadonlySet<string>;
  private readonly reservedCommandIds: ReadonlySet<string>;
  private readonly reservedShortcuts: ReadonlySet<string>;
  private readonly isReplayingFn: () => boolean;
  private readonly getDocumentIdFn: () => string;
  private readonly getRevisionFn: () => number;
  private readonly getSelectionFn: () => string;
  private readonly getTargetFn: () => CommandTarget | undefined;
  private readonly queryReadOnlyFn:
    | (<R = unknown>(
        command: Readonly<Record<string, unknown>>,
        options?: PluginQueryOptions,
      ) => Promise<R>)
    | undefined;
  private readonly previewTransactionFn:
    | ((
        label: string,
        fn: (tx: TransactionBuilder) => void,
        options?: PluginTransactionOptions,
      ) => Promise<TransactionPreview>)
    | undefined;
  private readonly commitPreviewFn:
    ((preview: TransactionPreview) => Promise<TransactionResult>) | undefined;
  private readonly revealFn:
    | ((
        location: DocumentLocation,
        options?: RevealOptions,
      ) => Promise<RevealResult>)
    | undefined;
  private readonly undoFn:
    ((verify?: () => void) => Promise<unknown>) | undefined;
  private readonly getSavedRevisionFn: (() => number) | undefined;
  private readonly isModifiedFn: (() => boolean) | undefined;
  private readonly subscribeStateFn:
    ((listener: () => void) => () => void) | undefined;
  private onErrorHandler: PluginErrorHandler | undefined;

  private readonly records: InstalledPluginRecord<Cmd>[] = [];
  private readonly byId = new Map<string, InstalledPluginRecord<Cmd>>();
  private readonly commandsById = new Map<string, CommandDefinition>();
  private readonly shortcutsByKey = new Map<string, PluginShortcut>();
  private readonly ribbonItems = new Map<string, PluginMenuItem>();
  private readonly contextMenuItems = new Map<string, PluginMenuItem>();
  private overlayContainer: HTMLElement | undefined;
  private selectionGeneration = 0;
  private lastSelectionKey = "";

  constructor(options: PluginHostOptions) {
    this.format = options.format;
    this.tier = options.tier ?? "core";
    const defaults =
      this.tier === "web" || this.tier === "react"
        ? WEB_HOST_PLUGIN_CAPABILITIES
        : CORE_PLUGIN_CAPABILITIES;
    this.supportedCapabilities = new Set(
      options.supportedCapabilities ?? defaults,
    );
    this.reservedCommandIds = new Set(options.reservedCommandIds ?? []);
    this.reservedShortcuts = new Set(
      (options.reservedShortcuts ?? [])
        .map((s) => normalizeShortcut(s))
        .filter(Boolean),
    );
    this.isReplayingFn = options.isReplaying ?? (() => false);
    this.getDocumentIdFn = options.getDocumentId ?? (() => "");
    this.getRevisionFn = options.getRevision ?? (() => 0);
    this.getSelectionFn = options.getSelection ?? (() => "");
    this.getTargetFn = options.getTarget ?? (() => undefined);
    this.queryReadOnlyFn = options.queryReadOnly
      ? async <R = unknown>(
          command: Readonly<Record<string, unknown>>,
          queryOptions?: PluginQueryOptions,
        ): Promise<R> => {
          const op = command["operation"];
          if (typeof op !== "string" || !isReadOnlyCommandOperation(op)) {
            throw pluginError(
              "forbidden-operation",
              `Plugin queryReadOnly rejects non-read-only operation "${String(op)}"`,
            );
          }
          if (!options.queryReadOnly) {
            throw pluginError(
              "unavailable",
              "Host does not provide read-only queries",
            );
          }
          return options.queryReadOnly<R>(command, queryOptions);
        }
      : undefined;
    this.previewTransactionFn = options.previewTransaction;
    this.commitPreviewFn = options.commitPreview;
    this.revealFn = options.reveal;
    this.undoFn = options.undo;
    this.getSavedRevisionFn = options.getSavedRevision;
    this.isModifiedFn = options.isModified;
    this.subscribeStateFn = options.subscribeState;
    this.onErrorHandler = options.onError;
  }

  get hasBeforeCommand(): boolean {
    return this.records.some((r) => r.plugin.beforeCommand !== undefined);
  }
  get hasBeforeSave(): boolean {
    return this.records.some((r) => r.plugin.beforeSave !== undefined);
  }
  get hasOnCommit(): boolean {
    return this.records.some((r) => r.plugin.onCommit !== undefined);
  }
  get hasBeforePaste(): boolean {
    return this.records.some((r) => r.plugin.beforePaste !== undefined);
  }
  get installedIds(): readonly string[] {
    return Object.freeze(this.records.map((r) => r.plugin.id));
  }

  setErrorHandler(handler: PluginErrorHandler | undefined): void {
    this.onErrorHandler = handler;
  }

  getWebContext(pluginId: string): WebPluginContext | undefined {
    return this.byId.get(pluginId)?.webCtx;
  }

  /** Validates all plugins without mutating registry state or invoking lifecycle hooks. */
  validate(
    plugins: readonly (CorePlugin<Cmd> | WebHostPlugin<Cmd>)[],
    extraReserved?: PluginHostReserved,
  ): void {
    const seenIds = new Set<string>(this.byId.keys());
    const seenCommandIds = new Set<string>([
      ...this.reservedCommandIds,
      ...(extraReserved?.commandIds ?? []),
      ...this.commandsById.keys(),
    ]);
    const seenShortcuts = new Set<string>([
      ...this.reservedShortcuts,
      ...(extraReserved?.shortcuts ?? [])
        .map((s) => normalizeShortcut(s))
        .filter(Boolean),
      ...this.shortcutsByKey.keys(),
    ]);
    for (const command of this.commandsById.values()) {
      const key = command.shortcut ? normalizeShortcut(command.shortcut) : "";
      if (key) seenShortcuts.add(key);
    }
    const seenRibbonIds = new Set<string>(this.ribbonItems.keys());
    const seenContextIds = new Set<string>(this.contextMenuItems.keys());

    for (const plugin of plugins) {
      if (typeof plugin.id !== "string" || !plugin.id.trim())
        throw pluginError("invalid-operation", "Plugin id must be non-empty");
      if (seenIds.has(plugin.id))
        throw pluginError(
          "duplicate-plugin",
          `Plugin "${plugin.id}" is already registered`,
        );
      seenIds.add(plugin.id);
      if (plugin.apiVersion !== 1)
        throw pluginError(
          "invalid-operation",
          `Plugin "${plugin.id}" uses unsupported apiVersion ${String(plugin.apiVersion)}`,
        );
      if (
        !Array.isArray(plugin.formats) ||
        plugin.formats.length === 0 ||
        !plugin.formats.includes(this.format)
      ) {
        throw pluginError(
          "invalid-operation",
          `Plugin "${plugin.id}" does not support format "${this.format}"`,
        );
      }
      if (!Array.isArray(plugin.capabilities))
        throw pluginError(
          "invalid-operation",
          `Plugin "${plugin.id}" must declare a capabilities array`,
        );
      for (const cap of plugin.capabilities) {
        if (!this.supportedCapabilities.has(cap)) {
          throw pluginError(
            "unsupported-capability",
            `Plugin "${plugin.id}" requires unsupported capability "${cap}"`,
          );
        }
      }
      const web: WebHostPlugin<Cmd> = plugin;
      for (const cmd of web.commands ?? []) {
        if (typeof cmd.id !== "string" || !cmd.id.trim())
          throw pluginError(
            "invalid-operation",
            `Plugin "${plugin.id}" defines a command with an empty id`,
          );
        if (seenCommandIds.has(cmd.id))
          throw pluginError(
            "duplicate-command",
            `Command "${cmd.id}" from plugin "${plugin.id}" conflicts with an existing command`,
          );
        seenCommandIds.add(cmd.id);
        if (cmd.shortcut)
          validateShortcutKey(
            plugin.id,
            `Shortcut for command "${cmd.id}"`,
            cmd.shortcut,
            seenShortcuts,
          );
      }
      for (const entry of web.shortcuts ?? []) {
        if (
          typeof entry.id !== "string" ||
          !entry.id.trim() ||
          typeof entry.commandId !== "string" ||
          !entry.commandId.trim()
        ) {
          throw pluginError(
            "invalid-operation",
            `Plugin "${plugin.id}" defines an invalid shortcut entry`,
          );
        }
        validateShortcutKey(
          plugin.id,
          "Shortcut",
          entry.shortcut,
          seenShortcuts,
        );
      }
      if (web.menus?.ribbon)
        validateMenuItems(plugin.id, "ribbon", web.menus.ribbon, seenRibbonIds);
      if (web.menus?.contextMenu)
        validateMenuItems(
          plugin.id,
          "contextMenu",
          web.menus.contextMenu,
          seenContextIds,
        );
    }
  }

  /** Validates up front, installs sequentially, and rolls back teardowns in LIFO order on failure. */
  async install(
    plugins: readonly (CorePlugin<Cmd> | WebHostPlugin<Cmd>)[],
    extraReserved?: PluginHostReserved,
  ): Promise<PluginTeardown> {
    if (plugins.length === 0) return () => {};
    this.validate(plugins, extraReserved);
    const batch: InstalledPluginRecord<Cmd>[] = [];
    try {
      for (const plugin of plugins) {
        const web: WebHostPlugin<Cmd> = plugin;
        const coreCtx: CorePluginContext = Object.freeze({
          pluginId: plugin.id,
          format: this.format,
          tier: this.tier,
          capabilities: new Set(plugin.capabilities),
          isReplaying: () => this.isReplayingFn(),
          getRevision: () => this.getRevisionFn(),
        });
        const webCtx: WebPluginContext = Object.freeze({
          ...coreCtx,
          getDocumentId: () => this.getDocumentIdFn(),
          getSelection: () => this.getSelectionFn(),
          getSelectionGeneration: () => this.selectionGeneration,
          getTarget: () => this.captureTarget(),
          verifyTarget: (target: PluginTarget | undefined) =>
            this.verifyTarget(target),
          ...(this.queryReadOnlyFn !== undefined
            ? { queryReadOnly: this.queryReadOnlyFn }
            : {}),
          ...(this.previewTransactionFn !== undefined
            ? { previewTransaction: this.previewTransactionFn }
            : {}),
          ...(this.commitPreviewFn !== undefined
            ? { commitPreview: this.commitPreviewFn }
            : {}),
          ...(this.revealFn !== undefined ? { reveal: this.revealFn } : {}),
          ...(this.undoFn !== undefined ? { undo: this.undoFn } : {}),
          ...(this.getSavedRevisionFn !== undefined
            ? { getSavedRevision: this.getSavedRevisionFn }
            : {}),
          ...(this.isModifiedFn !== undefined
            ? { isModified: this.isModifiedFn }
            : {}),
          ...(this.subscribeStateFn !== undefined
            ? { subscribeState: this.subscribeStateFn }
            : {}),
        });
        const record: InstalledPluginRecord<Cmd> = {
          plugin: web,
          coreCtx,
          webCtx,
          commandIds: [],
          shortcutKeys: [],
          ribbonIds: [],
          contextMenuIds: [],
          installTeardown: undefined,
          overlayTeardown: undefined,
        };
        if (web.install) {
          const teardown = await web.install(
            this.tier === "web" || this.tier === "react" ? webCtx : coreCtx,
          );
          if (typeof teardown === "function") record.installTeardown = teardown;
        }
        batch.push(record);
      }
      if (
        (this.tier === "web" || this.tier === "react") &&
        this.overlayContainer
      ) {
        const container = this.overlayContainer;
        for (const record of batch) {
          if (record.plugin.mountDomOverlay) {
            record.overlayTeardown = record.plugin.mountDomOverlay({
              ...record.webCtx,
              container,
            });
          }
        }
      }
    } catch (error) {
      for (let i = batch.length - 1; i >= 0; i--) {
        const record = batch[i];
        if (record) this.teardownRecord(record);
      }
      throw error;
    }

    for (const record of batch) {
      this.records.push(record);
      this.byId.set(record.plugin.id, record);
      for (const cmd of record.plugin.commands ?? []) {
        this.commandsById.set(cmd.id, cmd);
        record.commandIds.push(cmd.id);
      }
      for (const entry of record.plugin.shortcuts ?? []) {
        const key = normalizeShortcut(entry.shortcut);
        if (key) {
          this.shortcutsByKey.set(key, entry);
          record.shortcutKeys.push(key);
        }
      }
      for (const item of record.plugin.menus?.ribbon ?? []) {
        this.ribbonItems.set(item.id, item);
        record.ribbonIds.push(item.id);
      }
      for (const item of record.plugin.menus?.contextMenu ?? []) {
        this.contextMenuItems.set(item.id, item);
        record.contextMenuIds.push(item.id);
      }
    }

    let active = true;
    return () => {
      if (!active) return;
      active = false;
      this.uninstallRecords(batch);
    };
  }

  private uninstallRecords(batch: readonly InstalledPluginRecord<Cmd>[]): void {
    const targets = new Set(batch);
    const removed: InstalledPluginRecord<Cmd>[] = [];
    for (let i = this.records.length - 1; i >= 0; i--) {
      const record = this.records[i];
      if (!record || !targets.has(record)) continue;
      this.records.splice(i, 1);
      if (this.byId.get(record.plugin.id) === record)
        this.byId.delete(record.plugin.id);
      for (const id of record.commandIds) this.commandsById.delete(id);
      for (const key of record.shortcutKeys) this.shortcutsByKey.delete(key);
      for (const id of record.ribbonIds) this.ribbonItems.delete(id);
      for (const id of record.contextMenuIds) this.contextMenuItems.delete(id);
      removed.push(record);
    }
    for (const record of removed) this.teardownRecord(record);
  }

  private teardownRecord(record: InstalledPluginRecord<Cmd>): void {
    const overlay = record.overlayTeardown;
    record.overlayTeardown = undefined;
    if (overlay) {
      try {
        void Promise.resolve(overlay()).catch((error) =>
          this.reportError(record.plugin.id, "dispose", error),
        );
      } catch (error) {
        this.reportError(record.plugin.id, "dispose", error);
      }
    }
    const install = record.installTeardown;
    record.installTeardown = undefined;
    if (install) {
      try {
        void Promise.resolve(install()).catch((error) =>
          this.reportError(record.plugin.id, "dispose", error),
        );
      } catch (error) {
        this.reportError(record.plugin.id, "dispose", error);
      }
    }
  }

  private reportError(
    pluginId: string,
    hook: PluginHookName,
    error: unknown,
  ): void {
    if (!this.onErrorHandler) return;
    try {
      this.onErrorHandler({ pluginId, hook, error });
    } catch {
      /* Isolate reporter errors. */
    }
  }

  captureTarget(): PluginTarget | undefined {
    const target = this.getTargetFn();
    return target
      ? { ...target, generation: this.selectionGeneration }
      : undefined;
  }

  verifyTarget(target: PluginTarget | undefined): boolean {
    if (!target) return false;
    const current = this.getTargetFn();
    if (!current) return false;
    return (
      target.documentId === current.documentId &&
      target.revision === current.revision &&
      target.selection === current.selection &&
      (target.generation === undefined ||
        target.generation === this.selectionGeneration)
    );
  }

  /** Runs `beforeCommand` hooks in registration order; strictly bypassed during recovery replay. */
  async runBeforeCommand(
    command: Cmd,
    validateRewrite?: (rewritten: Cmd) => Cmd,
  ): Promise<PluginCommandOutcome<Cmd>> {
    if (this.isReplayingFn()) return { action: "allow", command };
    let current = command;
    for (const record of this.records) {
      const hook = record.plugin.beforeCommand;
      if (!hook) continue;
      const decision = await hook(record.coreCtx, current);
      if (decision.action === "reject")
        return {
          action: "reject",
          reason: decision.reason,
          pluginId: record.plugin.id,
        };
      if (decision.action === "rewrite")
        current = validateRewrite
          ? validateRewrite(decision.command)
          : decision.command;
    }
    return { action: "allow", command: current };
  }

  /** Runs `beforeSave` hooks on an isolated candidate copy; strictly bypassed during recovery replay. */
  async runBeforeSave(bytes: Uint8Array): Promise<Uint8Array> {
    if (this.isReplayingFn() || !this.hasBeforeSave) return bytes;
    let candidate = Uint8Array.from(bytes);
    for (const record of this.records) {
      const hook = record.plugin.beforeSave;
      if (!hook) continue;
      const next = await hook(record.coreCtx, Uint8Array.from(candidate));
      if (next === undefined) continue;
      if (!(next instanceof Uint8Array)) {
        throw pluginError(
          "invalid-operation",
          `Plugin "${record.plugin.id}" beforeSave must return a Uint8Array or void`,
        );
      }
      candidate = Uint8Array.from(next);
    }
    return candidate;
  }

  /** Notifies `onCommit` observers after Worker/journal confirmation; errors never revert commits. */
  emitCommit(event: PluginCommitEvent): void {
    if (this.isReplayingFn()) return;
    for (const record of this.records) {
      const hook = record.plugin.onCommit;
      if (!hook) continue;
      try {
        void Promise.resolve(hook(record.coreCtx, event)).catch((error) =>
          this.reportError(record.plugin.id, "onCommit", error),
        );
      } catch (error) {
        this.reportError(record.plugin.id, "onCommit", error);
      }
    }
  }

  /** Runs `beforePaste` hooks in registration order on browser hosts. */
  async runBeforePaste(data: PluginPasteData): Promise<PluginPasteOutcome> {
    if (this.isReplayingFn() || !this.hasBeforePaste)
      return { action: "allow", data };
    let current: PluginPasteData = { ...data };
    for (const record of this.records) {
      const hook = record.plugin.beforePaste;
      if (!hook) continue;
      const decision = await hook(record.webCtx, current);
      if (decision.action === "reject")
        return {
          action: "reject",
          reason: decision.reason,
          pluginId: record.plugin.id,
        };
      if (decision.action === "rewrite") {
        current = {
          text: decision.text ?? current.text,
          ...(decision.html !== undefined
            ? { html: decision.html }
            : current.html !== undefined
              ? { html: current.html }
              : {}),
          ...(current.types !== undefined ? { types: current.types } : {}),
        };
      }
    }
    return { action: "allow", data: current };
  }

  /** Mounts all plugin DOM overlays inside the provided instance-scoped container. */
  mountOverlays(container: HTMLElement): PluginTeardown {
    if (this.overlayContainer) this.unmountOverlays();
    this.overlayContainer = container;
    const mounted: InstalledPluginRecord<Cmd>[] = [];
    try {
      for (const record of this.records) {
        if (!record.plugin.mountDomOverlay) continue;
        record.overlayTeardown = record.plugin.mountDomOverlay({
          ...record.webCtx,
          container,
        });
        mounted.push(record);
      }
    } catch (error) {
      for (let i = mounted.length - 1; i >= 0; i--) {
        const record = mounted[i];
        const teardown = record?.overlayTeardown;
        if (record) record.overlayTeardown = undefined;
        if (teardown && record) {
          try {
            teardown();
          } catch (teardownError) {
            this.reportError(record.plugin.id, "dispose", teardownError);
          }
        }
      }
      if (this.overlayContainer === container)
        this.overlayContainer = undefined;
      throw error;
    }
    let active = true;
    return () => {
      if (!active) return;
      active = false;
      if (this.overlayContainer === container) this.unmountOverlays();
    };
  }

  private unmountOverlays(): void {
    this.overlayContainer = undefined;
    for (let i = this.records.length - 1; i >= 0; i--) {
      const record = this.records[i];
      const teardown = record?.overlayTeardown;
      if (!record || !teardown) continue;
      record.overlayTeardown = undefined;
      try {
        teardown();
      } catch (error) {
        this.reportError(record.plugin.id, "dispose", error);
      }
    }
  }

  /** Emits selection changes and increments generation when document, revision, or selection changes. */
  emitSelection(selection: {
    readonly documentId: string;
    readonly revision: number;
    readonly selection: string;
  }): void {
    const key = `${selection.documentId}\u0000${selection.revision}\u0000${selection.selection}`;
    if (key === this.lastSelectionKey) return;
    this.lastSelectionKey = key;
    this.selectionGeneration++;
    if (this.isReplayingFn()) return;
    const event: PluginSelectionEvent = Object.freeze({
      ...selection,
      generation: this.selectionGeneration,
    });
    for (const record of this.records) {
      const hook = record.plugin.onSelectionChange;
      if (!hook) continue;
      try {
        hook(record.webCtx, event);
      } catch (error) {
        this.reportError(record.plugin.id, "onSelectionChange", error);
      }
    }
  }

  /** Returns registered plugin menu items sorted by `order` (preserving registration order on ties). */
  menus(): {
    readonly ribbon: readonly PluginMenuItem[];
    readonly contextMenu: readonly PluginMenuItem[];
  } {
    const sort = (items: Iterable<PluginMenuItem>) =>
      Object.freeze([...items].sort((a, b) => (a.order ?? 0) - (b.order ?? 0)));
    return Object.freeze({
      ribbon: sort(this.ribbonItems.values()),
      contextMenu: sort(this.contextMenuItems.values()),
    });
  }

  /** Returns registered plugin command definitions in registration order. */
  commands(): readonly CommandDefinition[] {
    return Object.freeze([...this.commandsById.values()]);
  }

  /** Returns registered standalone plugin shortcuts mapped by normalized key chord. */
  shortcuts(): ReadonlyMap<string, PluginShortcut> {
    return this.shortcutsByKey;
  }

  /** Idempotently tears down all installed plugins and overlays in reverse (LIFO) order. */
  dispose(): void {
    this.overlayContainer = undefined;
    const snapshot = [...this.records].reverse();
    this.records.length = 0;
    this.byId.clear();
    this.commandsById.clear();
    this.shortcutsByKey.clear();
    this.ribbonItems.clear();
    this.contextMenuItems.clear();
    this.lastSelectionKey = "";
    for (const record of snapshot) this.teardownRecord(record);
  }
}
