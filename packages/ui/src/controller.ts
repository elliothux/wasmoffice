import "./singleton.js";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import type {
  RevealHostPolicy,
  RevealOptions,
} from "@wasmoffice/web-core/reveal";
import { viewOnlyError } from "@wasmoffice/web-core/view-mode";
import {
  buildHostConfig,
  checkReplaceInputBudget,
  clearDeclarativeCommands,
  createViewerCommands,
  formatDocumentFileName,
  linkAbortSignal,
  mergePresentationConfig,
  projectDocumentSnapshot,
  readOnlyViewError,
  replaceDeclarativeCommands,
  runCanLeave,
  runChangeBatch,
  startPrepareDocument,
  toMountedViewer,
  validateDeclarativeCommands,
  type DeclarativeCommandState,
} from "./controller-options.js";
import type {
  CommonOptions,
  DelimitedOptions,
  EditorHost,
  OpenDocumentOptions,
  Product,
  ResolvedDocumentInput,
} from "./types.js";
import type { EditorFormat } from "@wasmoffice/web-core/editor-state";
import type { EditorCommandApi } from "./commands.js";
import { focusedElement } from "@wasmoffice/web-core/editor-state";
import { ConfirmedFile, exportedFileName, readFile } from "./file.js";
import { runEditorOutput } from "./controller-output.js";
import { messages } from "./messages.js";
import { PdfPrinter } from "./print.js";
import type {
  OfficeDocument,
  EditorOptions,
  EditorMode,
  Locale,
  MountedProduct,
  MountedSnapshot,
  MountedViewer,
  OwnedFile,
  SavedDocument,
  Theme,
} from "./types.js";
import { EditorCommands } from "./commands.js";
import { documentErrorMessage } from "@wasmoffice/web-core/document-error-message";
import { EditorStore } from "@wasmoffice/web-core/editor-store";
import {
  editorSlices,
  equalProjection,
  feedbackMessage,
  reuseSlice,
  type EditorSlices,
  type InspectorTask,
  type LeaveChoice,
  type LeaveDialog,
  type UiSnapshot,
} from "./editor-slices.js";

export type { LeaveChoice, LeaveDialog, UiSnapshot } from "./editor-slices.js";

/** Coordinates file ownership; document commands stay in each editor's queue. */
export class EditorController<E extends EditorHost = EditorHost> {
  readonly store: EditorStore<EditorSlices<E>>;
  private unsubscribe: (() => void) | undefined;
  private saving:
    { kind: string; name: string; promise: Promise<SavedDocument> } | undefined;
  private changing: Promise<boolean> | undefined;
  private pendingOpen:
    | {
        operation: () => Promise<boolean>;
        signal?: AbortSignal | undefined;
        resolve: (value: boolean) => void;
        reject: (reason: unknown) => void;
      }
    | undefined;
  private candidate: Promise<OwnedFile<E>> | undefined;
  private candidateAbort: AbortController | undefined;
  private prepared: OwnedFile<E> | undefined;
  private answer: ((choice: LeaveChoice) => void) | undefined;
  private cleanup: Promise<void> | undefined;
  private disposed = false;
  private readonly readOnlyLocked: boolean;
  private errorVersion = 0;
  private newDocumentId: string | undefined;
  readonly confirmed = new ConfirmedFile();
  private requestedTask: InspectorTask | undefined;
  private findFocus = 0;
  private readonly printer: PdfPrinter;
  readonly commands: EditorCommands<E>;
  readonly viewerCommands: EditorCommandApi;
  private readonly declarativeCommands: DeclarativeCommandState = {
    disposers: [],
    registered: undefined,
    installed: false,
  };
  private mountedProduct: MountedProduct<E, EditorFormat> | undefined;
  private cachedViewerHandle: MountedViewer<EditorFormat> | undefined;

  get mountedHandle(): MountedProduct<E, EditorFormat> | undefined {
    return this.mountedProduct;
  }
  set mountedHandle(handle: MountedProduct<E, EditorFormat> | undefined) {
    this.mountedProduct = handle;
    this.cachedViewerHandle = handle ? toMountedViewer(handle) : undefined;
  }
  get viewerHandle(): MountedViewer<EditorFormat> | undefined {
    return this.cachedViewerHandle;
  }

  constructor(
    private config: EditorOptions<E>,
    readonly product: Product<E>,
    readonly host: HTMLElement,
    readonly surfaces: HTMLElement,
    private readonly releaseUi: () => void,
    private readonly notifyError: (error: unknown) => void,
  ) {
    this.printer = new PdfPrinter(host.ownerDocument);
    this.readOnlyLocked = config.readOnlyLocked === true;
    const initialMode: EditorMode = this.readOnlyLocked
      ? "view"
      : (config.mode ?? "edit");
    if (this.readOnlyLocked) {
      this.config = buildHostConfig(
        config,
        config,
        true,
        config.document,
        config.resolved,
      );
    }
    const initial: UiSnapshot<E> = Object.freeze({
      file: undefined,
      document: undefined,
      name: config.document.name,
      saving: false,
      loading: true,
      theme: config.theme ?? "light",
      locale: config.locale ?? "en-US",
      mode: initialMode,
      feedback: undefined,
      message: "",
      error: "",
      dialog: undefined,
    });
    this.store = new EditorStore<EditorSlices<E>>({
      ...editorSlices(initial, this.config, this.product),
      document: initial,
      inspector: undefined,
    });
    this.commands = new EditorCommands(this);
    this.viewerCommands = createViewerCommands(this.commands);
    this.host.dataset.theme = this.value.theme;
  }

  private get value(): UiSnapshot<E> {
    return this.store.get("document");
  }

  get options(): EditorOptions<E> {
    return this.config;
  }

  get isReadOnlyLocked(): boolean {
    return this.readOnlyLocked;
  }

  private isViewOnly(): boolean {
    return this.readOnlyLocked || this.value.mode === "view";
  }

  updatePresentation(options: EditorOptions<E>): void {
    const { onSave, onOpen, commentAuthor, slots } = this.config;
    this.config = mergePresentationConfig(
      this.config,
      options,
      this.readOnlyLocked,
    );
    if (options.theme && options.theme !== this.value.theme)
      this.setTheme(options.theme);
    if (options.locale && options.locale !== this.value.locale)
      this.setLocale(options.locale);
    if (
      !this.readOnlyLocked &&
      options.mode &&
      options.mode !== this.value.mode
    )
      this.run(() => this.setMode(options.mode!));
    this.value.file?.editor.setRevealPolicy?.(this.config.revealPolicy);
    if (this.declarativeCommands.installed) {
      replaceDeclarativeCommands(
        this.commands,
        this.declarativeCommands,
        this.config.commands,
        (error) => this.report(error),
      );
    }
    if (
      onSave !== this.config.onSave ||
      onOpen !== this.config.onOpen ||
      commentAuthor !== this.config.commentAuthor ||
      slots !== this.config.slots
    )
      this.publish();
  }

  readonly getUiSnapshot = (): UiSnapshot<E> => this.value;
  readonly recover = (): Promise<void> =>
    this.run(async () => {
      await this.value.file?.recover();
      this.publish();
    });
  readonly showTask = (
    id?: string,
    selection?: Promise<unknown>,
    findFocus = false,
  ): void => {
    const documentId = this.value.document?.documentId;
    this.requestedTask = id
      ? {
          id,
          selection,
          documentId,
          findFocus: findFocus ? ++this.findFocus : 0,
        }
      : undefined;
    this.store.publish({ inspector: this.activeInspector(this.value) });
  };

  private activeInspector({
    file,
    document,
  }: UiSnapshot<E>): InspectorTask | undefined {
    const requested = this.requestedTask;
    if (requested && requested.documentId !== document?.documentId)
      this.requestedTask = undefined;
    const inferred = file && this.product.activeTask?.(file.editor);
    const next = inferred
      ? {
          id: inferred,
          documentId: document?.documentId,
          selection: undefined,
          findFocus: 0,
        }
      : this.requestedTask;
    const current = this.store.get("inspector");
    return current && next ? reuseSlice(current, next) : next;
  }
  errorMessage(error: unknown): string {
    const { locale } = this.value;
    const message = error instanceof Error ? error.message : String(error);
    const localize = (detail: string) =>
      this.product.localizeError?.(locale, detail) ?? detail;
    return locale === "zh-CN"
      ? documentErrorMessage(locale, message, localize)
      : localize(message);
  }
  readonly getSnapshot = (): MountedSnapshot => {
    if (!this.value.document) throw new Error("Editor is not mounted");
    return this.value.document;
  };
  readonly subscribe = (listener: () => void): (() => void) => {
    if (this.disposed) return () => {};
    return this.store.subscribe("document", listener);
  };

  private publish(fields: Partial<Omit<UiSnapshot<E>, "message">> = {}): void {
    const value = { ...this.value, ...fields };
    if (
      value.locale !== this.value.locale ||
      value.feedback !== this.value.feedback
    )
      value.message = feedbackMessage(value.locale, value.feedback);
    if (value.file) {
      value.document = projectDocumentSnapshot(
        value,
        this.newDocumentId,
        this.value.document,
      );
    }
    const next = editorSlices(value, this.config, this.product);
    const store = this.store;
    const catalog = store.get("catalog");
    if (
      catalog.file === next.catalog.file &&
      equalProjection(catalog.data, next.catalog.data)
    )
      next.catalog.data = catalog.data;
    const toolbar = store.get("selectionToolbar");
    if (
      toolbar.file === next.selectionToolbar.file &&
      equalProjection(toolbar.data, next.selectionToolbar.data)
    )
      next.selectionToolbar.data = toolbar.data;
    const status = store.get("status");
    if (equalProjection(status.diagnostics, next.status.diagnostics))
      next.status.diagnostics = status.diagnostics;
    store.publish(
      {
        shell: reuseSlice(store.get("shell"), next.shell),
        status: reuseSlice(store.get("status"), next.status),
        history: reuseSlice(store.get("history"), next.history),
        interactionLock: reuseSlice(
          store.get("interactionLock"),
          next.interactionLock,
        ),
        selectionToolbar: reuseSlice(
          store.get("selectionToolbar"),
          next.selectionToolbar,
        ),
        catalog: reuseSlice(store.get("catalog"), next.catalog),
        inspector: this.activeInspector(value),
        document: Object.freeze(value),
      },
      () => this.commands.publish(),
    );
  }

  private assertOpen(): void {
    if (this.disposed) throw new Error("Editor is disposed");
  }
  private current(): OwnedFile<E> {
    this.assertOpen();
    if (!this.value.file) throw new Error("Editor is not mounted");
    return this.value.file;
  }

  async initialize(): Promise<void> {
    this.assertOpen();
    this.options.signal?.throwIfAborted();
    const abort = () => this.candidateAbort?.abort(this.options.signal?.reason);
    this.options.signal?.addEventListener("abort", abort, { once: true });
    try {
      const file = await this.prepare(
        this.options.document,
        this.options.signal,
        undefined,
        this.options.resolved,
      );
      this.options.signal?.throwIfAborted();
      this.assertOpen();
      this.install(
        file,
        this.options.document,
        undefined,
        this.options.resolved,
      );
    } finally {
      this.options.signal?.removeEventListener("abort", abort);
    }
  }

  private async prepare(
    document: OfficeDocument | File,
    externalSignal?: AbortSignal,
    optionsOverride?: CommonOptions,
    resolved?: ResolvedDocumentInput,
  ): Promise<OwnedFile<E>> {
    if (this.candidate) throw new Error("A file is already opening");
    const linked = linkAbortSignal(externalSignal);
    const abort = linked.controller;
    this.candidateAbort = abort;
    const signal = abort.signal;
    const locale = optionsOverride?.locale ?? this.value.locale;
    this.candidate = startPrepareDocument(
      this.product,
      document,
      this.surfaces,
      signal,
      locale,
      optionsOverride,
      resolved,
    );
    try {
      const file = await this.candidate;
      if (this.disposed || signal.aborted) {
        await file.dispose();
        throw new DOMException("Opening cancelled", "AbortError");
      }
      this.prepared = file;
      return file;
    } finally {
      linked.cleanup();
      this.candidate = undefined;
      if (this.candidateAbort === abort) this.candidateAbort = undefined;
    }
  }
  cancelOpening(): void {
    this.assertOpen();
    this.candidateAbort?.abort(
      new DOMException("Opening cancelled", "AbortError"),
    );
  }

  private assertCandidateCommands(committedOptions?: CommonOptions): void {
    const nextCommands =
      committedOptions !== undefined
        ? committedOptions.commands
        : this.config.commands;
    const existingIds = new Set(
      (this.declarativeCommands.registered ?? []).map((cmd) => cmd.id),
    );
    validateDeclarativeCommands(nextCommands, existingIds, this.commands);
  }

  private install(
    file: OwnedFile<E>,
    document: OfficeDocument | File,
    committedOptions?: CommonOptions,
    committedResolved?: ResolvedDocumentInput,
  ): void {
    this.assertCandidateCommands(committedOptions);
    this.printer.cancel();
    if (committedOptions !== undefined) {
      this.config = buildHostConfig(
        this.config,
        committedOptions,
        this.readOnlyLocked,
        document,
        committedResolved,
      );
      if (committedOptions.theme !== undefined)
        this.host.dataset.theme = committedOptions.theme;
    } else {
      this.config = {
        ...this.config,
        document,
        ...(committedResolved !== undefined
          ? { resolved: committedResolved }
          : {}),
      };
    }
    this.confirmed.open(file, document);
    const isNew = file.imported || ("blank" in document && document.blank);
    this.newDocumentId = isNew
      ? file.editor.getSnapshot().documentId
      : undefined;
    this.prepared = undefined;
    this.unsubscribe?.();
    const nextLocale = committedOptions?.locale ?? this.value.locale;
    const nextTheme = committedOptions?.theme ?? this.value.theme;
    const nextMode: EditorMode = this.readOnlyLocked
      ? "view"
      : (committedOptions?.mode ?? this.value.mode);
    file.editor.setLocale?.(nextLocale);
    file.editor.setRevealPolicy?.(this.config.revealPolicy);
    const recovery = file.recoveryStatus?.();
    if (recovery)
      file.editor.restoreSavedRevision?.(
        recovery.savedRevision,
        recovery.savedContentRevision,
      );
    if (this.readOnlyLocked) file.editor.lockReadOnly?.();
    file.editor.setReadOnly(
      this.readOnlyLocked || nextMode === "view" || !!recovery?.blocked,
    );
    replaceDeclarativeCommands(
      this.commands,
      this.declarativeCommands,
      this.config.commands,
      (error) => this.report(error),
    );
    this.declarativeCommands.installed = true;
    Object.assign(file.surface.style, {
      position: "relative",
      visibility: "visible",
      pointerEvents: "auto",
    });
    const stopEditor = file.editor.subscribe(() => this.publish());
    const stopRecovery = file.subscribeRecovery?.(() => this.publish());
    this.unsubscribe = () => {
      stopEditor();
      stopRecovery?.();
    };
    this.publish({
      file,
      name: file.originalName,
      theme: nextTheme,
      locale: nextLocale,
      mode: nextMode,
      loading: Boolean(this.changing),
      feedback: undefined,
      error: "",
    });
  }

  readonly save = (): Promise<SavedDocument> => {
    if (this.isViewOnly()) return Promise.reject(readOnlyViewError());
    return this.output("original");
  };
  readonly saveConfirmed = (): Promise<void> =>
    this.run(() => this.output("confirmed"));
  saveAs(name: string): Promise<SavedDocument> {
    if (this.isViewOnly()) return Promise.reject(readOnlyViewError());
    return this.output("original", false, this.fileName(name));
  }
  private fileName(name: string): string {
    return formatDocumentFileName(name, this.product.format);
  }
  exportPdf(all = true): Promise<SavedDocument> {
    return this.output(all ? "pdf" : "pdf-current");
  }
  readonly print = (): Promise<void> => this.output("print").then(() => {});
  exportCsv(selection = false): Promise<SavedDocument> {
    return this.output(selection ? "csv-selection" : "csv");
  }
  exportPng(): Promise<SavedDocument> {
    return this.output("png");
  }
  exportMarkup(format: "html" | "markdown"): Promise<SavedDocument> {
    return this.output(format);
  }
  exportJpeg(): Promise<SavedDocument> {
    return this.output("jpeg");
  }
  exportImages(format: "png" | "jpeg" = "png"): Promise<void> {
    return this.output(format === "jpeg" ? "jpegs" : "images").then(() => {});
  }
  exportOutput(kind: string): Promise<SavedDocument> {
    return this.output(kind);
  }
  private output(
    kind: string,
    leaving = false,
    targetName = this.value.name,
  ): Promise<SavedDocument> {
    try {
      this.assertOpen();
    } catch (error) {
      return Promise.reject(error);
    }
    if ((kind === "original" || kind === "confirmed") && this.isViewOnly()) {
      return Promise.reject(readOnlyViewError());
    }
    if (this.saving)
      return this.saving.kind === kind && this.saving.name === targetName
        ? this.saving.promise
        : Promise.reject(new Error("Another output is in progress"));
    if (this.changing && !leaving)
      return Promise.reject(new Error("A file change is in progress"));
    const file = this.current();
    const options = this.options;
    const onSave = options.onSave?.bind(options);
    const name =
      kind === "original"
        ? targetName
        : exportedFileName(this.value.name, kind);
    if (kind === "original") {
      try {
        file.armHostSave?.(name);
      } catch (error) {
        this.report(error);
        return Promise.reject(error);
      }
    }
    const operation = (): Promise<SavedDocument> =>
      runEditorOutput(
        {
          isActive: (target) => !this.disposed && this.value.file === target,
          assertOpen: () => this.assertOpen(),
          readConfirmed: () => this.confirmed.read(),
          print: (bytes, printName) => this.printer.print(bytes, printName),
          markConfirmed: (saved, source, fileName) =>
            this.confirmed.remember({ ...saved, blob: source }, fileName),
          onOriginalSaved: (savedRevision) => {
            if (
              this.value.file?.editor.getSnapshot().revision === savedRevision
            )
              this.newDocumentId = undefined;
          },
          publishOutput: (fileName, outputKind, destination, outputPages) =>
            this.publish({
              name: outputKind === "original" ? fileName : this.value.name,
              feedback: { kind: "output", destination, pages: outputPages },
            }),
        },
        kind,
        name,
        targetName,
        file,
        onSave,
      );
    // Start after publishing the in-flight promise so observers cannot start a second callback.
    const promise = Promise.resolve()
      .then(operation)
      .catch((error: unknown) => {
        this.report(error);
        throw error;
      })
      .finally(() => {
        this.saving = undefined;
        if (!this.disposed) this.publish({ saving: false });
      });
    this.saving = { kind, name: targetName, promise };
    this.publish({ saving: true, feedback: undefined, error: "" });
    return promise;
  }

  private ask(dialog: LeaveDialog): Promise<LeaveChoice> {
    this.assertOpen();
    return new Promise((resolve) => {
      this.answer = resolve;
      this.publish({ dialog });
    });
  }
  choose(choice: LeaveChoice): void {
    const answer = this.answer;
    this.answer = undefined;
    this.publish({ dialog: undefined });
    answer?.(choice);
  }

  private canLeave(
    file: OwnedFile<E>,
    options?: {
      readonly deferCancelDraft?: boolean;
      readonly signal?: AbortSignal | undefined;
    },
  ): Promise<{ readonly allowed: boolean; readonly discardDraft: boolean }> {
    return runCanLeave(
      {
        isPending: () => this.pendingOpen !== undefined,
        isViewOnly: () => this.isViewOnly(),
        newDocumentId: () => this.newDocumentId,
        hasDialog: () => this.answer !== undefined,
        cancelDialog: () => this.choose("cancel"),
        assertOpen: () => this.assertOpen(),
        publishComposition: () =>
          this.publish({ feedback: { kind: "compositionText" } }),
        publishModified: () => this.publish({ feedback: { kind: "modified" } }),
        ask: (dialog) => this.ask(dialog),
        saveOriginal: () => this.output("original", true),
      },
      file,
      options,
    );
  }

  readonly open = (
    document: OfficeDocument | File,
    openOptions?: OpenDocumentOptions,
  ): Promise<boolean> =>
    this.change(
      () => this.replace(document, undefined, openOptions),
      openOptions?.signal,
    );
  create(document: { readonly name: string }): Promise<boolean> {
    if (!this.product.canCreate || this.isViewOnly())
      return Promise.reject(
        new Error(messages(this.value.locale).commandUnavailable),
      );
    return this.open({ name: this.fileName(document.name), blank: true });
  }
  openFile(file: File, delimited?: DelimitedOptions): Promise<boolean> {
    return this.change(() => this.replace(file, delimited));
  }
  private async replace(
    source: OfficeDocument | File,
    delimited?: DelimitedOptions,
    openOptions?: OpenDocumentOptions,
  ): Promise<boolean> {
    const previous = this.current();
    checkReplaceInputBudget(
      this.product,
      previous,
      source,
      openOptions?.resolved,
    );
    if (this.pendingOpen || openOptions?.signal?.aborted) return false;
    if (this.value.loading) this.publish({ loading: false });
    const linked = linkAbortSignal(openOptions?.signal);
    const abort = linked.controller;
    this.candidateAbort = abort;
    let candidate: OwnedFile<E> | undefined;
    const discardCandidate = async () => {
      if (!candidate) return;
      const toDispose = candidate;
      candidate = undefined;
      if (this.prepared === toDispose) this.prepared = undefined;
      await toDispose.dispose().catch(() => {});
    };
    try {
      this.publish({ loading: true, error: "", feedback: undefined });
      const document =
        source instanceof File && delimited !== undefined
          ? {
              name: source.name,
              bytes:
                openOptions?.resolved?.bytes ??
                (await readFile(source, abort.signal)),
              delimited,
            }
          : source;
      abort.signal.throwIfAborted();
      this.assertOpen();
      if (this.pendingOpen) return false;
      candidate = await this.prepare(
        document,
        abort.signal,
        openOptions?.options,
        openOptions?.resolved,
      );
      this.assertOpen();
      if (abort.signal.aborted || this.pendingOpen) {
        await discardCandidate();
        return false;
      }
      this.publish({ loading: false });
      const leave = await this.canLeave(previous, {
        deferCancelDraft: true,
        signal: abort.signal,
      });
      this.assertOpen();
      if (
        !leave.allowed ||
        abort.signal.aborted ||
        this.pendingOpen ||
        this.value.file !== previous
      ) {
        await discardCandidate();
        return false;
      }
      this.assertCandidateCommands(openOptions?.options);
      if (leave.discardDraft && previous.cancelDraft) previous.cancelDraft();
      this.install(
        candidate,
        document,
        openOptions?.options,
        openOptions?.resolved,
      );
      candidate = undefined;
      try {
        await previous.dispose();
      } catch (error) {
        this.publish({
          feedback: {
            kind: "previousCleanup",
            detail: error instanceof Error ? error.message : String(error),
          },
        });
      }
      return true;
    } catch (error) {
      await discardCandidate();
      if (
        !this.disposed &&
        error instanceof DOMException &&
        error.name === "AbortError"
      ) {
        if (!this.pendingOpen) this.publish({ feedback: { kind: "cancel" } });
        return false;
      }
      throw error;
    } finally {
      linked.cleanup();
      if (this.candidateAbort === abort) this.candidateAbort = undefined;
    }
  }
  private requestLeave(disposeOnAllow: boolean, signal?: AbortSignal) {
    return this.change(async () => {
      if (signal?.aborted || this.pendingOpen) return false;
      const previous = this.current();
      const linked = linkAbortSignal(signal);
      this.candidateAbort = linked.controller;
      try {
        const leave = await this.canLeave(previous, {
          deferCancelDraft: true,
          signal: linked.controller.signal,
        });
        if (
          !leave.allowed ||
          linked.controller.signal.aborted ||
          this.pendingOpen ||
          this.disposed ||
          this.value.file !== previous
        )
          return false;
        if (disposeOnAllow) {
          if (leave.discardDraft && previous.cancelDraft)
            previous.cancelDraft();
          await this.dispose();
        }
        return true;
      } finally {
        linked.cleanup();
        if (this.candidateAbort === linked.controller)
          this.candidateAbort = undefined;
      }
    }, signal);
  }
  readonly confirmLeave = (signal?: AbortSignal): Promise<boolean> =>
    this.requestLeave(false, signal);
  readonly close = (signal?: AbortSignal): Promise<boolean> =>
    this.requestLeave(true, signal);
  private change(
    operation: () => Promise<boolean>,
    signal?: AbortSignal,
  ): Promise<boolean> {
    try {
      this.assertOpen();
    } catch (error) {
      return Promise.reject(error);
    }
    if (signal?.aborted) return Promise.resolve(false);
    if (this.changing) {
      if (this.pendingOpen) this.pendingOpen.resolve(false);
      const { promise, resolve, reject } = Promise.withResolvers<boolean>();
      this.pendingOpen = { operation, signal, resolve, reject };
      this.candidateAbort?.abort(
        new DOMException("Opening cancelled", "AbortError"),
      );
      if (this.answer) this.choose("cancel");
      return promise;
    }
    const previous = this.value.file;
    const focused = previous && focusedElement(previous.surface);
    const promise = Promise.resolve().then(() =>
      runChangeBatch(
        {
          assertOpen: () => this.assertOpen(),
          isDisposed: () => this.disposed,
          hasPending: () => this.pendingOpen !== undefined,
          takePending: () => {
            const next = this.pendingOpen;
            this.pendingOpen = undefined;
            return next;
          },
          savingPromise: () => this.saving?.promise,
          activeFile: () => this.value.file,
          publishLoaded: () => this.publish({ loading: false }),
          report: (error) => this.report(error),
          clearChanging: () => {
            this.changing = undefined;
          },
        },
        operation,
        signal,
        previous,
        focused,
      ),
    );
    this.changing = promise;
    return promise;
  }

  readonly reveal = (
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> => {
    const file = this.disposed ? undefined : this.value.file;
    if (!file?.editor.reveal)
      return Promise.resolve({
        status: "unsupported",
        reason: "Reveal is unavailable",
      });
    return options !== undefined
      ? file.editor.reveal(location, options)
      : file.editor.reveal(location);
  };

  setTheme(theme: Theme): void {
    this.assertOpen();
    this.host.dataset.theme = theme;
    this.publish({ theme });
  }
  setLocale(locale: Locale): void {
    this.assertOpen();
    this.value.file?.editor.setLocale?.(locale);
    this.publish({ locale });
  }
  setRevealPolicy(policy?: Partial<RevealHostPolicy>): void {
    this.assertOpen();
    const { revealPolicy: _prev, ...rest } = this.config;
    this.config =
      policy !== undefined ? { ...rest, revealPolicy: policy } : rest;
    this.value.file?.editor.setRevealPolicy?.(this.config.revealPolicy);
  }
  setMode(mode: EditorMode): void {
    this.assertOpen();
    if (this.readOnlyLocked && mode !== "view") throw viewOnlyError();
    if (mode === this.value.mode) return;
    const active = this.value.document;
    if (
      mode === "view" &&
      (active?.draft || active?.composition || active?.dragging || active?.busy)
    )
      throw new Error(messages(this.value.locale).finishEditBeforeMode);
    this.value.file?.editor.setReadOnly(
      mode === "view" || !!this.value.file.recoveryStatus?.().blocked,
    );
    this.publish({ mode });
  }
  report(error: unknown): void {
    if (!this.disposed) {
      this.errorVersion++;
      this.publish({
        error: error instanceof Error ? error.message : String(error),
      });
      try {
        this.notifyError(error);
      } catch {
        /* Error observers do not own document operations. */
      }
    }
  }
  run(operation: () => unknown | Promise<unknown>): Promise<void> {
    const errorVersion = this.errorVersion;
    try {
      return Promise.resolve(operation()).then(
        () => {
          if (
            !this.disposed &&
            this.value.error &&
            this.errorVersion === errorVersion
          )
            this.publish({ error: "" });
        },
        (error: unknown) => this.report(error),
      );
    } catch (error) {
      this.report(error);
      return Promise.resolve();
    }
  }

  readonly dispose = (): Promise<void> => {
    if (this.cleanup) return this.cleanup;
    this.disposed = true;
    if (this.pendingOpen) {
      const pending = this.pendingOpen;
      this.pendingOpen = undefined;
      pending.reject(new Error("Editor is disposed"));
    }
    this.confirmed.clear();
    this.printer.cancel();
    this.candidateAbort?.abort();
    this.choose("cancel");
    this.unsubscribe?.();
    this.cleanup = (async () => {
      const failures: unknown[] = [];
      let candidate: OwnedFile<E> | undefined;
      try {
        candidate = await this.candidate;
      } catch {
        /* Preparation owns failed candidates. */
      }
      try {
        await candidate?.dispose();
      } catch (error) {
        failures.push(error);
      }
      try {
        await this.prepared?.dispose();
      } catch (error) {
        failures.push(error);
      }
      try {
        await this.value.file?.dispose();
      } catch (error) {
        failures.push(error);
      }
      this.publish({ loading: false, saving: false });
      this.store.clear();
      try {
        this.releaseUi();
      } catch (error) {
        failures.push(error);
      }
      clearDeclarativeCommands(this.declarativeCommands);
      this.commands.dispose();
      if (failures.length)
        throw new AggregateError(failures, "Editor cleanup failed");
    })();
    return this.cleanup;
  };
}
