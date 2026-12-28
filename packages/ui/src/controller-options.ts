import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  CommandUnavailable,
  normalizeShortcut,
} from "@wasmoffice/web-core/editor-commands";
import { documentFailure } from "@wasmoffice/web-core/connection";
import { focusedElement } from "@wasmoffice/web-core/editor-state";
import { shallowEqual } from "@wasmoffice/web-core/editor-store";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import type { CommandDefinition, EditorCommandApi } from "./commands.js";
import { readFile } from "./file.js";
import { syncPluginConfigLink } from "./plugin-host.js";
import type {
  CommonOptions,
  EditorHost,
  EditorOptions,
  Locale,
  MountedProduct,
  MountedSnapshot,
  MountedViewer,
  OfficeDocument,
  OpenDocumentOptions,
  OwnedFile,
  Product,
  ResolvedDocumentInput,
  SavedDocument,
} from "./types.js";
import type { LeaveChoice, LeaveDialog, UiSnapshot } from "./editor-slices.js";

export interface DeclarativeCommandState {
  disposers: (() => void)[];
  registered: readonly CommandDefinition[] | undefined;
  installed: boolean;
}

export function clearDeclarativeCommands(state: DeclarativeCommandState): void {
  const disposers = state.disposers;
  state.disposers = [];
  state.registered = undefined;
  for (const dispose of disposers.reverse()) dispose();
}

export function validateDeclarativeCommands(
  commands: readonly CommandDefinition[] | undefined,
  existingDeclarativeIds: ReadonlySet<string>,
  registry: {
    assertCanRegister(
      definition: CommandDefinition,
      ignoreIds?: ReadonlySet<string>,
    ): void;
  },
): void {
  if (!commands?.length) return;
  const seenIds = new Set<string>();
  const seenShortcuts = new Set<string>();
  for (const definition of commands) {
    if (!definition.id.trim()) {
      throw new CommandUnavailable(
        "unavailable",
        "Command id must be non-empty",
      );
    }
    if (seenIds.has(definition.id)) {
      throw new CommandUnavailable(
        "duplicate-command",
        `Command "${definition.id}" is already registered`,
      );
    }
    seenIds.add(definition.id);
    const shortcutKey = definition.shortcut
      ? normalizeShortcut(definition.shortcut)
      : "";
    if (shortcutKey) {
      if (seenShortcuts.has(shortcutKey)) {
        throw new CommandUnavailable(
          "shortcut-conflict",
          `Shortcut "${definition.shortcut}" conflicts with an existing command`,
        );
      }
      seenShortcuts.add(shortcutKey);
    }
    registry.assertCanRegister(definition, existingDeclarativeIds);
  }
}

export function replaceDeclarativeCommands(
  commands: EditorCommandApi,
  state: DeclarativeCommandState,
  next: readonly CommandDefinition[] | undefined,
  reportError: (error: unknown) => void,
): void {
  if (state.installed && state.registered === next) return;
  const previous = state.registered;
  const oldDisposers = state.disposers;
  state.disposers = [];
  for (const dispose of oldDisposers.reverse()) dispose();
  const nextDisposers: (() => void)[] = [];
  try {
    for (const definition of next ?? []) {
      nextDisposers.push(commands.register(definition));
    }
    state.disposers = nextDisposers;
    state.registered = next;
  } catch (error) {
    for (const dispose of nextDisposers.reverse()) dispose();
    const restored: (() => void)[] = [];
    for (const definition of previous ?? []) {
      try {
        restored.push(commands.register(definition));
      } catch {
        /* Keep remaining prior commands if rollback hits a conflict. */
      }
    }
    state.disposers = restored;
    state.registered = previous;
    reportError(error);
  }
}

export function formatDocumentFileName(
  name: string,
  format: EditorFormat,
): string {
  const trimmed = name.trim();
  if (
    !trimmed ||
    trimmed.length > 255 ||
    [...trimmed].some(
      (character) =>
        character.charCodeAt(0) < 32 || character === "/" || character === "\\",
    )
  )
    throw new Error("A valid file name is required");
  return trimmed.toLowerCase().endsWith(`.${format}`)
    ? trimmed
    : `${trimmed}.${format}`;
}

export function toMountedViewer<E extends EditorHost, F extends EditorFormat>(
  handle: MountedProduct<E, F>,
): MountedViewer<F> {
  const viewer: MountedViewer<F> = {
    format: handle.format,
    getSnapshot: () => handle.getSnapshot(),
    subscribe: (listener) => handle.subscribe(listener),
    print: () => handle.print(),
    close: (signal) => handle.close(signal),
    dispose: () => handle.dispose(),
    setTheme: (theme) => handle.setTheme(theme),
    setLocale: (locale) => handle.setLocale(locale),
    setRevealPolicy: (policy) => handle.setRevealPolicy(policy),
    reveal: (location, options) => handle.reveal(location, options),
  };
  return Object.freeze(viewer);
}

export function createViewerCommands(
  commands: EditorCommandApi,
): EditorCommandApi {
  const api: EditorCommandApi = {
    subscribe: (listener) => commands.subscribe(listener),
    ...(commands.subscribeCommand
      ? {
          subscribeCommand: (id: string, listener: () => void) =>
            commands.subscribeCommand!(id, listener),
        }
      : {}),
    getSnapshot: (id) => commands.getSnapshot(id),
    captureTarget: () => commands.captureTarget(),
    assertTarget: (target) => commands.assertTarget(target),
    execute: (id, target) =>
      id === "copy"
        ? commands.execute(id, target)
        : Promise.reject(readOnlyViewError()),
    register: () => {
      throw readOnlyViewError();
    },
  };
  return Object.freeze(api);
}

export function checkReplaceInputBudget<E extends EditorHost>(
  product: Product<E>,
  previous: OwnedFile<E>,
  source: OfficeDocument | File,
  resolved?: ResolvedDocumentInput,
): void {
  const isDelimitedByName =
    resolved?.detectedFormat !== "xlsx" &&
    product.delimited &&
    /\.(csv|tsv)$/i.test(source.name);
  const inputLimit = isDelimitedByName
    ? (previous.delimitedInputLimit ?? previous.inputLimit)
    : source instanceof File
      ? (previous.fileInputLimit ?? previous.inputLimit)
      : previous.inputLimit;
  const sourceSize =
    resolved?.bytes?.byteLength ??
    (source instanceof File ? source.size : (source.bytes?.length ?? 0));
  if (sourceSize > inputLimit) {
    throw documentFailure("input", new Error("Document input exceeds budget"));
  }
}

export function projectDocumentSnapshot<E extends EditorHost>(
  value: UiSnapshot<E>,
  newDocumentId: string | undefined,
  previous: MountedSnapshot | undefined,
): MountedSnapshot | undefined {
  if (!value.file) return value.document;
  const snapshot = value.file.editor.getSnapshot();
  const recovery = value.file.recoveryStatus?.();
  const next: MountedSnapshot = {
    ...snapshot,
    recoveryNeeded: snapshot.recoveryNeeded || !!recovery?.interrupted,
    unconfirmedEdit: !!recovery?.unconfirmed,
    recoveryBlocked: !!recovery?.blocked,
    newDocument: snapshot.documentId === newDocumentId,
    modified: snapshot.modified || snapshot.documentId === newDocumentId,
    error: value.error || snapshot.error,
    name: value.name,
    mode: value.mode,
    saving: value.saving,
    loading: value.loading,
    message: value.message,
  };
  return previous && shallowEqual(next, previous)
    ? previous
    : Object.freeze(next);
}

export function startPrepareDocument<E extends EditorHost>(
  product: Product<E>,
  document: OfficeDocument | File,
  surfaces: HTMLElement,
  signal: AbortSignal,
  locale: Locale,
  optionsOverride?: CommonOptions,
  resolved?: ResolvedDocumentInput,
): Promise<OwnedFile<E>> {
  const overrides: OpenDocumentOptions | undefined =
    optionsOverride !== undefined || resolved !== undefined
      ? {
          ...(optionsOverride !== undefined
            ? { options: optionsOverride }
            : {}),
          ...(resolved !== undefined ? { resolved } : {}),
        }
      : undefined;
  if (document instanceof File) {
    return (
      product.prepareFile?.(document, surfaces, signal, locale, overrides) ??
      (resolved?.bytes
        ? product.prepare(
            { name: document.name, bytes: resolved.bytes },
            surfaces,
            signal,
            locale,
            overrides,
          )
        : readFile(document, signal).then((bytes) =>
            product.prepare(
              { name: document.name, bytes },
              surfaces,
              signal,
              locale,
              overrides,
            ),
          ))
    );
  }
  return product.prepare(document, surfaces, signal, locale, overrides);
}

export interface ChangeBatchHost<E extends EditorHost> {
  assertOpen(): void;
  isDisposed(): boolean;
  hasPending(): boolean;
  takePending():
    | {
        operation: () => Promise<boolean>;
        signal?: AbortSignal | undefined;
        resolve: (value: boolean) => void;
        reject: (reason: unknown) => void;
      }
    | undefined;
  savingPromise(): Promise<SavedDocument> | undefined;
  activeFile(): OwnedFile<E> | undefined;
  publishLoaded(): void;
  report(error: unknown): void;
  clearChanging(): void;
}

export function runChangeBatch<E extends EditorHost>(
  host: ChangeBatchHost<E>,
  operation: () => Promise<boolean>,
  signal: AbortSignal | undefined,
  previous: OwnedFile<E> | undefined,
  focused: Element | null | undefined,
): Promise<boolean> {
  const runStep = async (
    step: () => Promise<boolean>,
    stepSignal?: AbortSignal,
  ): Promise<boolean> => {
    try {
      const saving = host.savingPromise();
      if (saving) await saving;
      host.assertOpen();
      if (host.hasPending() || stepSignal?.aborted) return false;
      return await step();
    } catch (error) {
      if (
        !host.hasPending() &&
        !(
          stepSignal?.aborted &&
          error instanceof DOMException &&
          error.name === "AbortError"
        )
      )
        host.report(error);
      throw error;
    }
  };
  return (async (): Promise<boolean> => {
    let firstSettled = false;
    let firstResult = false;
    let firstError: { value: unknown } | undefined;
    const settled: Array<() => void> = [];
    try {
      for (;;) {
        if (!firstSettled) {
          firstSettled = true;
          try {
            firstResult = await runStep(operation, signal);
          } catch (error) {
            firstError = { value: error };
          }
        }
        let next = host.takePending();
        while (next) {
          if (next.signal?.aborted) {
            const resolve = next.resolve;
            settled.push(() => resolve(false));
          } else {
            try {
              host.assertOpen();
              const result = await runStep(next.operation, next.signal);
              const resolve = next.resolve;
              settled.push(() => resolve(result));
            } catch (error) {
              const reject = next.reject;
              settled.push(() => reject(error));
            }
          }
          next = host.takePending();
        }
        if (!host.isDisposed()) {
          await host.activeFile()?.editor.setPaused(false);
          if (host.hasPending()) continue;
          host.clearChanging();
          host.publishLoaded();
          if (
            previous &&
            host.activeFile() === previous &&
            focused instanceof HTMLElement &&
            previous.surface.contains(focused) &&
            !focusedElement(previous.surface)
          )
            focused.focus({ preventScroll: true });
        }
        break;
      }
      if (firstError) throw firstError.value;
      return firstResult;
    } finally {
      host.clearChanging();
      for (const finish of settled) finish();
    }
  })();
}

export function readOnlyViewError(): DocumentError {
  return new DocumentError(
    "read-only-view",
    "Editing and saving are disabled in view mode",
    "",
    -1,
    "save",
  );
}

export function buildHostConfig<E extends EditorHost>(
  previous: EditorOptions<E>,
  next: CommonOptions,
  readOnlyLocked: boolean,
  document?: OfficeDocument | File,
  resolved?: ResolvedDocumentInput,
): EditorOptions<E> {
  const result: EditorOptions<E> = {
    document: document ?? previous.document,
    ...(resolved !== undefined ? { resolved } : {}),
    ...(readOnlyLocked ? { readOnlyLocked: true } : {}),
    ...(next.resources !== undefined ? { resources: next.resources } : {}),
    ...(next.recovery !== undefined ? { recovery: next.recovery } : {}),
    ...(next.theme !== undefined ? { theme: next.theme } : {}),
    ...(next.locale !== undefined ? { locale: next.locale } : {}),
    ...(readOnlyLocked
      ? { mode: "view" as const, allowDropOpen: false }
      : {
          ...(next.mode !== undefined ? { mode: next.mode } : {}),
          ...(next.allowDropOpen !== undefined
            ? { allowDropOpen: next.allowDropOpen }
            : {}),
        }),
    ...(next.slots !== undefined ? { slots: next.slots } : {}),
    ...(next.commands !== undefined ? { commands: next.commands } : {}),
    ...(next.plugins !== undefined ? { plugins: next.plugins } : {}),
    ...(next.onPluginError !== undefined
      ? { onPluginError: next.onPluginError }
      : {}),
    ...(next.revealPolicy !== undefined
      ? { revealPolicy: next.revealPolicy }
      : {}),
    ...(!readOnlyLocked && next.onSave !== undefined
      ? { onSave: next.onSave }
      : {}),
    ...(next.onOpen !== undefined ? { onOpen: next.onOpen } : {}),
    ...(next.signal !== undefined ? { signal: next.signal } : {}),
    ...(next.styleNonce !== undefined
      ? { styleNonce: next.styleNonce }
      : previous.styleNonce !== undefined
        ? { styleNonce: previous.styleNonce }
        : {}),
    ...(next.commentAuthor !== undefined
      ? { commentAuthor: next.commentAuthor }
      : {}),
    ...(next.importNotice !== undefined
      ? { importNotice: next.importNotice }
      : {}),
    ...(next.onCreateEditableCopy !== undefined
      ? { onCreateEditableCopy: next.onCreateEditableCopy }
      : {}),
    ...(next.showImportNotice !== undefined
      ? { showImportNotice: next.showImportNotice }
      : {}),
  };
  syncPluginConfigLink(previous, result);
  return result;
}

export function mergePresentationConfig<E extends EditorHost>(
  current: EditorOptions<E>,
  options: EditorOptions<E>,
  readOnlyLocked: boolean,
): EditorOptions<E> {
  const {
    onSave: _onSave,
    onOpen: _onOpen,
    commentAuthor: _commentAuthor,
    slots: _slots,
    allowDropOpen: _allowDropOpen,
    revealPolicy: _revealPolicy,
    commands: _commands,
    plugins: _plugins,
    onPluginError: _onPluginError,
    importNotice: _importNotice,
    onCreateEditableCopy: _onCreateEditableCopy,
    showImportNotice: _showImportNotice,
    ...initial
  } = current;
  const allowDropOpen = readOnlyLocked ? false : options.allowDropOpen;
  const next: EditorOptions<E> = {
    ...initial,
    ...(allowDropOpen !== undefined ? { allowDropOpen } : {}),
    ...(!readOnlyLocked && options.onSave ? { onSave: options.onSave } : {}),
    ...(options.onOpen ? { onOpen: options.onOpen } : {}),
    ...(options.slots ? { slots: options.slots } : {}),
    ...(options.commands !== undefined ? { commands: options.commands } : {}),
    ...(options.plugins !== undefined ? { plugins: options.plugins } : {}),
    ...(options.onPluginError !== undefined
      ? { onPluginError: options.onPluginError }
      : {}),
    ...(options.revealPolicy !== undefined
      ? { revealPolicy: options.revealPolicy }
      : {}),
    ...(options.commentAuthor ? { commentAuthor: options.commentAuthor } : {}),
    ...(options.importNotice !== undefined
      ? { importNotice: options.importNotice }
      : {}),
    ...(options.onCreateEditableCopy !== undefined
      ? { onCreateEditableCopy: options.onCreateEditableCopy }
      : {}),
    ...(options.showImportNotice !== undefined
      ? { showImportNotice: options.showImportNotice }
      : {}),
  };
  syncPluginConfigLink(current, next);
  return next;
}

export function presentationShellChanged<E extends EditorHost>(
  before: EditorOptions<E>,
  after: EditorOptions<E>,
): boolean {
  return (
    before.onSave !== after.onSave ||
    before.onOpen !== after.onOpen ||
    before.commentAuthor !== after.commentAuthor ||
    before.slots !== after.slots ||
    before.importNotice !== after.importNotice ||
    before.onCreateEditableCopy !== after.onCreateEditableCopy ||
    before.showImportNotice !== after.showImportNotice
  );
}

export function linkAbortSignal(externalSignal?: AbortSignal): {
  readonly controller: AbortController;
  readonly cleanup: () => void;
} {
  const controller = new AbortController();
  const onAbort = () => controller.abort(externalSignal?.reason);
  if (externalSignal?.aborted) controller.abort(externalSignal.reason);
  else {
    externalSignal?.addEventListener("abort", onAbort, { once: true });
  }
  return {
    controller,
    cleanup: () => externalSignal?.removeEventListener("abort", onAbort),
  };
}

export interface LeaveHost {
  isPending(): boolean;
  isViewOnly(): boolean;
  newDocumentId(): string | undefined;
  hasDialog(): boolean;
  cancelDialog(): void;
  assertOpen(): void;
  publishComposition(): void;
  publishModified(): void;
  ask(dialog: LeaveDialog): Promise<LeaveChoice>;
  saveOriginal(): Promise<SavedDocument>;
}

export async function runCanLeave<E extends EditorHost>(
  host: LeaveHost,
  file: OwnedFile<E>,
  options?: {
    readonly deferCancelDraft?: boolean;
    readonly signal?: AbortSignal | undefined;
  },
): Promise<{ readonly allowed: boolean; readonly discardDraft: boolean }> {
  const signal = options?.signal;
  if (signal?.aborted || host.isPending()) {
    return { allowed: false, discardDraft: false };
  }
  const onAbort = () => {
    if (host.hasDialog()) host.cancelDialog();
  };
  signal?.addEventListener("abort", onAbort, { once: true });
  try {
    let snapshot = file.editor.getSnapshot();
    if (snapshot.composition || snapshot.dragging) {
      host.publishComposition();
      if (!snapshot.composition) file.editor.focus();
      return { allowed: false, discardDraft: false };
    }
    await file.editor.setPaused(true);
    host.assertOpen();
    if (signal?.aborted || host.isPending()) {
      return { allowed: false, discardDraft: false };
    }
    snapshot = file.editor.getSnapshot();
    if (snapshot.composition || snapshot.dragging) {
      return { allowed: false, discardDraft: false };
    }
    let leavingOutput: SavedDocument | undefined;
    let discardDraft = false;
    const canSaveInMode = !host.isViewOnly();
    if (snapshot.draft) {
      const choice = await host.ask({
        kind: "draft",
        canSave: canSaveInMode && file.draftCanSave,
      });
      host.assertOpen();
      if (signal?.aborted || host.isPending() || choice === "cancel") {
        return { allowed: false, discardDraft: false };
      }
      if (choice === "save") leavingOutput = await host.saveOriginal();
      else if (file.cancelDraft) {
        if (options?.deferCancelDraft) discardDraft = true;
        else file.cancelDraft();
      } else {
        return { allowed: false, discardDraft: false };
      }
    }
    if (
      !leavingOutput &&
      (file.editor.getSnapshot().modified ||
        file.editor.getSnapshot().documentId === host.newDocumentId())
    ) {
      const choice = await host.ask({
        kind: "unsaved",
        canSave: canSaveInMode,
      });
      host.assertOpen();
      if (signal?.aborted || host.isPending() || choice === "cancel") {
        return { allowed: false, discardDraft: false };
      }
      if (choice === "save") {
        if (discardDraft && file.cancelDraft) {
          file.cancelDraft();
          discardDraft = false;
        }
        leavingOutput = await host.saveOriginal();
      }
    }
    const after = file.editor.getSnapshot();
    if (
      leavingOutput &&
      (after.revision !== leavingOutput.revision ||
        after.draft ||
        after.composition ||
        after.dragging)
    ) {
      host.publishModified();
      return { allowed: false, discardDraft: false };
    }
    return { allowed: true, discardDraft };
  } finally {
    signal?.removeEventListener("abort", onAbort);
  }
}
