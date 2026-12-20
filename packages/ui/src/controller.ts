import { deliverPackage } from "@wasmoffice/web-core/download";
import { documentFailure } from "@wasmoffice/web-core/connection";
import type { DelimitedOptions, EditorHost, Product } from "./types.js";
import {
  focusedElement,
  type EditorOutput,
} from "@wasmoffice/web-core/editor-state";
import { ConfirmedFile, exportedFileName, readFile } from "./file.js";
import { messages } from "./messages.js";
import { PdfPrinter } from "./print.js";
import { mime } from "./types.js";
import type {
  OfficeDocument,
  EditorOptions,
  EditorMode,
  Locale,
  MountedSnapshot,
  OwnedFile,
  SavedDocument,
  Theme,
} from "./types.js";
import { EditorCommands } from "./commands.js";
import { documentErrorMessage } from "@wasmoffice/web-core/document-error-message";
import { EditorStore, shallowEqual } from "@wasmoffice/web-core/editor-store";
import {
  editorSlices,
  equalProjection,
  feedbackMessage,
  reuseSlice,
  type EditorSlices,
  type InspectorTask,
  type LeaveChoice,
  type LeaveDialog,
  type OutputProgress,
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
  private candidate: Promise<OwnedFile<E>> | undefined;
  private candidateAbort: AbortController | undefined;
  private prepared: OwnedFile<E> | undefined;
  private answer: ((choice: LeaveChoice) => void) | undefined;
  private cleanup: Promise<void> | undefined;
  private disposed = false;
  private errorVersion = 0;
  private newDocumentId: string | undefined;
  readonly confirmed = new ConfirmedFile();
  private requestedTask: InspectorTask | undefined;
  private findFocus = 0;
  private readonly printer: PdfPrinter;
  readonly commands = new EditorCommands(this);

  constructor(
    private config: EditorOptions,
    readonly product: Product<E>,
    readonly host: HTMLElement,
    readonly surfaces: HTMLElement,
    private readonly releaseUi: () => void,
    private readonly notifyError: (error: unknown) => void,
  ) {
    this.printer = new PdfPrinter(host.ownerDocument);
    const initial: UiSnapshot<E> = Object.freeze({
      file: undefined,
      document: undefined,
      name: config.document.name,
      saving: false,
      loading: true,
      theme: config.theme ?? "light",
      locale: config.locale ?? "en-US",
      mode: config.mode ?? "edit",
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
    this.host.dataset.theme = this.value.theme;
  }

  private get value(): UiSnapshot<E> {
    return this.store.get("document");
  }

  get options(): EditorOptions {
    return this.config;
  }

  updatePresentation(options: EditorOptions): void {
    const { onSave, onOpen, commentAuthor, slots, ...initial } = this.config;
    this.config = {
      ...initial,
      ...(options.onSave ? { onSave: options.onSave } : {}),
      ...(options.onOpen ? { onOpen: options.onOpen } : {}),
      ...(options.slots ? { slots: options.slots } : {}),
      ...(options.commentAuthor
        ? { commentAuthor: options.commentAuthor }
        : {}),
    };
    if (options.theme && options.theme !== this.value.theme)
      this.setTheme(options.theme);
    if (options.locale && options.locale !== this.value.locale)
      this.setLocale(options.locale);
    if (options.mode && options.mode !== this.value.mode)
      this.run(() => this.setMode(options.mode!));
    if (
      onSave !== options.onSave ||
      onOpen !== options.onOpen ||
      commentAuthor !== options.commentAuthor ||
      slots !== options.slots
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
      const snapshot = value.file.editor.getSnapshot();
      const recovery = value.file.recoveryStatus?.();
      const next = {
        ...snapshot,
        recoveryNeeded: snapshot.recoveryNeeded || !!recovery?.interrupted,
        unconfirmedEdit: !!recovery?.unconfirmed,
        recoveryBlocked: !!recovery?.blocked,
        newDocument: snapshot.documentId === this.newDocumentId,
        modified:
          snapshot.modified || snapshot.documentId === this.newDocumentId,
        error: value.error || snapshot.error,
        name: value.name,
        mode: value.mode,
        saving: value.saving,
        loading: value.loading,
        message: value.message,
      };
      const previous = this.value.document;
      value.document =
        previous && shallowEqual(next, previous)
          ? previous
          : Object.freeze(next);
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
      const file = await this.prepare(this.options.document);
      this.options.signal?.throwIfAborted();
      this.assertOpen();
      this.install(file, this.options.document);
    } finally {
      this.options.signal?.removeEventListener("abort", abort);
    }
  }

  private async prepare(
    document: OfficeDocument | File,
  ): Promise<OwnedFile<E>> {
    if (this.candidate) throw new Error("A file is already opening");
    this.candidateAbort ??= new AbortController();
    const signal = this.candidateAbort.signal;
    this.candidate =
      document instanceof File
        ? (this.product.prepareFile?.(
            document,
            this.surfaces,
            signal,
            this.value.locale,
          ) ??
          readFile(document, signal).then((bytes) =>
            this.product.prepare(
              { name: document.name, bytes },
              this.surfaces,
              signal,
              this.value.locale,
            ),
          ))
        : this.product.prepare(
            document,
            this.surfaces,
            signal,
            this.value.locale,
          );
    try {
      const file = await this.candidate;
      if (this.disposed || this.candidateAbort.signal.aborted) {
        await file.dispose();
        throw new DOMException("Opening cancelled", "AbortError");
      }
      this.prepared = file;
      return file;
    } finally {
      this.candidate = undefined;
      this.candidateAbort = undefined;
    }
  }
  cancelOpening(): void {
    this.assertOpen();
    this.candidateAbort?.abort(
      new DOMException("Opening cancelled", "AbortError"),
    );
  }

  private install(file: OwnedFile<E>, document: OfficeDocument | File): void {
    this.printer.cancel();
    this.confirmed.open(file, document);
    const isNew = file.imported || ("blank" in document && document.blank);
    this.newDocumentId = isNew
      ? file.editor.getSnapshot().documentId
      : undefined;
    this.prepared = undefined;
    this.unsubscribe?.();
    file.editor.setLocale?.(this.value.locale);
    const recovery = file.recoveryStatus?.();
    if (recovery)
      file.editor.restoreSavedRevision?.(
        recovery.savedRevision,
        recovery.savedContentRevision,
      );
    file.editor.setReadOnly(this.value.mode === "view" || !!recovery?.blocked);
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
      loading: false,
      feedback: undefined,
      error: "",
    });
  }

  readonly save = (): Promise<SavedDocument> => this.output("original");
  readonly saveConfirmed = (): Promise<void> =>
    this.run(() => this.output("confirmed"));
  saveAs(name: string): Promise<SavedDocument> {
    return this.output("original", false, this.fileName(name));
  }
  private fileName(name: string): string {
    name = name.trim();
    if (
      !name ||
      name.length > 255 ||
      [...name].some(
        (character) =>
          character.charCodeAt(0) < 32 ||
          character === "/" ||
          character === "\\",
      )
    )
      throw new Error("A valid file name is required");
    return name.toLowerCase().endsWith(`.${this.product.format}`)
      ? name
      : `${name}.${this.product.format}`;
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
    if (kind === "original") file.armHostSave?.(name);
    const operation = async (): Promise<SavedDocument> => {
      if (kind === "confirmed") {
        const confirmed = await this.confirmed.read();
        return this.deliverOutput(
          confirmed,
          confirmed.name,
          kind,
          file,
          onSave,
        );
      }
      if (kind === "images" || kind === "jpegs") {
        if (!file.pageImages) throw new Error("Page images are unavailable");
        const pages = await file.pageImages(kind === "jpegs" ? "jpeg" : "png");
        const prefix = targetName.replace(/\.[^.]*$/, "");
        const digits = Math.max(2, String(pages.length).length);
        let result: SavedDocument | undefined;
        for (const [index, page] of pages.entries()) {
          result = await this.deliverOutput(
            page,
            `${prefix}-${String(index + 1).padStart(digits, "0")}.${page.format === "jpeg" ? "jpg" : "png"}`,
            kind,
            file,
            onSave,
            {
              done: index + 1,
              total: pages.length,
              format: page.format === "jpeg" ? "JPEG" : "PNG",
            },
          );
        }
        if (!result) throw new Error("The document has no page images");
        return result;
      }
      const output = await file.output(kind).catch((error: unknown) => {
        throw kind === "original" ? documentFailure("save", error) : error;
      });
      if (kind === "print") {
        this.assertOpen();
        await this.printer.print(output.bytes, name);
        return Object.freeze({ ...output, name });
      }
      return this.deliverOutput(output, name, kind, file, onSave);
    };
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

  private async deliverOutput(
    output: EditorOutput,
    name: string,
    kind: string,
    file: OwnedFile<E>,
    onSave: EditorOptions["onSave"],
    pages?: OutputProgress,
  ): Promise<SavedDocument> {
    this.assertOpen();
    const result = Object.freeze({ ...output, name });
    const delivered = await deliverPackage(result, mime[output.format], onSave);
    if (this.disposed || this.value.file !== file) return result;
    const source =
      kind === "original"
        ? (delivered.file ??
          output.blob ??
          (output.stream
            ? undefined
            : new Blob([new Uint8Array(output.bytes)])))
        : undefined;
    if (kind === "original" && (onSave || output.stream)) {
      await file.confirmSave?.(
        output.revision,
        output.contentRevision ?? output.revision,
        source ? { source, name } : undefined,
      );
      if (this.disposed || this.value.file !== file) return result;
      file.editor.markSaved(output);
      this.newDocumentId = undefined;
    } else if (!onSave && kind !== "confirmed")
      file.editor.markDownloaded(output);
    if (source) this.confirmed.remember({ ...output, blob: source }, name);
    this.publish({
      name: kind === "original" ? name : this.value.name,
      feedback: { kind: "output", destination: delivered.destination, pages },
    });
    return result;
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

  private async canLeave(file: OwnedFile<E>): Promise<boolean> {
    let snapshot = file.editor.getSnapshot();
    if (snapshot.composition || snapshot.dragging) {
      this.publish({ feedback: { kind: "compositionText" } });
      if (!snapshot.composition) file.editor.focus();
      return false;
    }
    await file.editor.setPaused(true);
    this.assertOpen();
    snapshot = file.editor.getSnapshot();
    if (snapshot.composition || snapshot.dragging) return false;
    let leavingOutput: SavedDocument | undefined;
    if (snapshot.draft) {
      const choice = await this.ask({
        kind: "draft",
        canSave: file.draftCanSave,
      });
      this.assertOpen();
      if (choice === "cancel") return false;
      if (choice === "save") {
        leavingOutput = await this.output("original", true);
      } else if (file.cancelDraft) file.cancelDraft();
      else return false;
    }
    if (
      !leavingOutput &&
      (file.editor.getSnapshot().modified ||
        file.editor.getSnapshot().documentId === this.newDocumentId)
    ) {
      const choice = await this.ask({ kind: "unsaved", canSave: true });
      this.assertOpen();
      if (choice === "cancel") return false;
      if (choice === "save")
        leavingOutput = await this.output("original", true);
    }
    const after = file.editor.getSnapshot();
    if (
      leavingOutput &&
      (after.revision !== leavingOutput.revision ||
        after.draft ||
        after.composition ||
        after.dragging)
    ) {
      this.publish({ feedback: { kind: "modified" } });
      return false;
    }
    return true;
  }

  readonly open = (document: OfficeDocument | File): Promise<boolean> =>
    this.change(() => this.replace(document));
  create(document: { readonly name: string }): Promise<boolean> {
    if (!this.product.canCreate || this.value.mode === "view")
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
  ): Promise<boolean> {
    const previous = this.current();
    const inputLimit =
      this.product.delimited && /\.(csv|tsv)$/i.test(source.name)
        ? (previous.delimitedInputLimit ?? previous.inputLimit)
        : source instanceof File
          ? (previous.fileInputLimit ?? previous.inputLimit)
          : previous.inputLimit;
    if (
      (source instanceof File ? source.size : (source.bytes?.length ?? 0)) >
      inputLimit
    )
      throw documentFailure(
        "input",
        new Error("Document input exceeds budget"),
      );
    if (!(await this.canLeave(previous))) return false;
    this.publish({ loading: true, error: "", feedback: undefined });
    const abort = new AbortController();
    this.candidateAbort = abort;
    try {
      const document =
        source instanceof File && delimited !== undefined
          ? {
              name: source.name,
              bytes: await readFile(source, abort.signal),
              delimited,
            }
          : source;
      abort.signal.throwIfAborted();
      this.assertOpen();
      const candidate = await this.prepare(document);
      this.assertOpen();
      this.install(candidate, document);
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
      if (
        !this.disposed &&
        error instanceof DOMException &&
        error.name === "AbortError"
      ) {
        this.publish({ feedback: { kind: "cancel" } });
        return false;
      }
      throw error;
    } finally {
      if (this.candidateAbort === abort) this.candidateAbort = undefined;
    }
  }
  readonly close = (): Promise<boolean> =>
    this.change(async () => {
      if (!(await this.canLeave(this.current()))) return false;
      await this.dispose();
      return true;
    });
  private change(operation: () => Promise<boolean>): Promise<boolean> {
    try {
      this.assertOpen();
    } catch (error) {
      return Promise.reject(error);
    }
    if (this.changing) {
      const error = new Error("A file change is already in progress");
      this.report(error);
      return Promise.reject(error);
    }
    const previous = this.value.file;
    const focused = previous && focusedElement(previous.surface);
    const promise = Promise.resolve()
      .then(async () => {
        if (this.saving) await this.saving.promise;
        this.assertOpen();
        return operation();
      })
      .catch((error: unknown) => {
        this.report(error);
        throw error;
      })
      .finally(async () => {
        this.changing = undefined;
        if (!this.disposed) {
          await this.value.file?.editor.setPaused(false);
          this.publish({ loading: false });
          if (
            previous &&
            this.value.file === previous &&
            focused instanceof HTMLElement &&
            previous.surface.contains(focused) &&
            !focusedElement(previous.surface)
          )
            focused.focus({ preventScroll: true });
        }
      });
    this.changing = promise;
    return promise;
  }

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
  setMode(mode: EditorMode): void {
    this.assertOpen();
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
      if (failures.length)
        throw new AggregateError(failures, "Editor cleanup failed");
    })();
    return this.cleanup;
  };
}
