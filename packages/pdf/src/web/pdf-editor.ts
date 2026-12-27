import { viewOnlyError, viewOnlyReason } from "@wasmoffice/web-core/view-mode";
import { PdfInlineFields } from "./pdf-inline-fields.js";
import {
  pdfDraftExtras,
  pdfDraftPlacement,
  pdfDraftSpec,
  propertyDraft,
} from "./pdf-property-draft.js";
import {
  annotationStyleDraft,
  textDraft,
  drawingDraft,
  inkDraft,
  fieldDraft,
  fieldDesignDraft,
  fieldNameDraft,
  noteDraft,
  pageGeometryDraft,
  imageCropDraft,
} from "./pdf-draft-setup.js";
import type {
  PdfQuery,
  PdfTextSpec,
  PdfDrawingAnnotation,
  PdfFieldDesign,
  PdfRedactionRegion,
} from "../core/pdf.js";
import {
  PdfMarquee,
  type PdfMarqueeMode,
  type PdfMarqueeRect,
} from "./pdf-marquee.js";
import { createPdfOperations, savePdfOutput } from "./pdf-operations.js";
import { PdfView } from "./pdf-view.js";
import { dispatchPdfEdit } from "./pdf-edit-frame.js";
import type { PdfViewer } from "./pdf-viewer.js";
import type { PdfClient } from "./pdf.js";
import type { EditorOutput } from "@wasmoffice/web-core/editor-state";
import type {
  PageGeometryBinding,
  ProtocolPageGeometryIndex,
} from "@wasmoffice/web-core/page-geometry-index";
import type { DocumentLocation, RevealResult } from "@wasmoffice/wasm/inspect";
import type {
  RevealHostPolicy,
  RevealOptions,
} from "@wasmoffice/web-core/reveal";
import { ThumbnailRevisions } from "@wasmoffice/web-core/thumbnail-revisions";
import { pdfThumbnail } from "./pdf-thumbnail.js";
import {
  objectDraft,
  PdfDraftSession,
  type PdfDraftState,
  type PdfDraftPatch,
} from "./pdf-draft-session.js";
import { PdfNativeDraftView } from "./pdf-native-draft-view.js";
export type { PdfDraftState, PdfDraftPatch } from "./pdf-draft-session.js";
import { PdfObjectDrag } from "./pdf-object-drag.js";
import {
  draftCommand,
  pdfFieldValueCommand,
  type EditCommand,
} from "./pdf-draft.js";
import {
  createPdfOcrSignatures,
  type PdfHostProviders,
} from "./ocr-signatures.js";
export type {
  PdfHostProviders,
  PdfOcrRunOptions,
  PdfOcrState,
  PdfSignaturesState,
} from "./ocr-signatures.js";
type PdfOcrSignatures = ReturnType<typeof createPdfOcrSignatures>;
/** Page operations and typed property drafts; PDF body text remains positioned. */
export class PdfEditor {
  private readonly view: PdfView;
  private readonly ocrSignatures: PdfOcrSignatures;
  readonly ocr: PdfOcrSignatures["ocr"];
  readonly signatures: PdfOcrSignatures["signatures"];
  readonly configureProviders = (
    providers: PdfHostProviders | undefined,
  ): void => this.ocrSignatures.configure(providers);
  get element() {
    return this.view.element;
  }
  get viewport() {
    return this.view.viewport;
  }
  readonly getSnapshot = () => this.view.getSnapshot();
  readonly subscribe = (...args: Parameters<PdfViewer["subscribe"]>) =>
    this.view.subscribe(...args);
  readonly markSaved = (output: EditorOutput) => this.view.markSaved(output);
  readonly restoreSavedRevision = (revision: number, contentRevision: number) =>
    this.view.restoreSavedRevision(revision, contentRevision);
  readonly markDownloaded = (output: EditorOutput) =>
    this.view.markDownloaded(output);
  readonly setContentVersion = (version: string | undefined): void => {
    this.view.setContentVersion(version);
    this.ocrSignatures.setContentVersion(version);
  };
  readonly setRecoveredFromJournal = (recovered: boolean): void =>
    this.view.setRecoveredFromJournal(recovered);
  readonly setRevealPolicy = (policy?: Partial<RevealHostPolicy>): void =>
    this.view.setRevealPolicy(policy);
  readonly reveal = (
    location: DocumentLocation,
    options?: RevealOptions,
  ): Promise<RevealResult> => this.view.reveal(location, options);
  readonly focus = () => this.view.focus();
  readonly setPaused = (...args: Parameters<PdfViewer["setPaused"]>) =>
    this.view.setPaused(...args);
  private readOnlyLocked = false;
  lockReadOnly(): void {
    this.readOnlyLocked = true;
    this.setReadOnly(true);
  }
  setReadOnly(readOnly: boolean): void {
    if (this.readOnlyLocked && !readOnly) throw viewOnlyError();
    if (readOnly === this.client.readOnly) return;
    this.client.readOnly = readOnly;
    this.showDraft();
  }
  get snapshot() {
    return this.view.snapshot;
  }
  get displayedPage() {
    return this.view.displayedPage;
  }
  readonly refresh = (...args: Parameters<PdfViewer["refresh"]>) =>
    this.view.refresh(...args);
  readonly goToPage = (...args: Parameters<PdfViewer["goToPage"]>) =>
    this.view.goToPage(...args);
  readonly navigatePage = (...args: Parameters<PdfViewer["navigatePage"]>) =>
    this.view.navigatePage(...args);
  readonly setZoom = (...args: Parameters<PdfViewer["setZoom"]>) =>
    this.view.setZoom(...args);
  readonly fitToView = () => this.view.fitToView();
  readonly selectText = (...args: Parameters<PdfViewer["selectText"]>) =>
    this.view.selectText(...args);
  readonly selectedText = (...args: Parameters<PdfViewer["selectedText"]>) =>
    this.view.selectedText(...args);
  readonly extractText = (...args: Parameters<PdfViewer["extractText"]>) =>
    this.view.extractText(...args);
  readonly navigation = (...args: Parameters<PdfViewer["navigation"]>) =>
    this.view.navigation(...args);
  readonly setReadingMode = (
    ...args: Parameters<PdfViewer["setReadingMode"]>
  ) => this.view.setReadingMode(...args);
  readonly selectRange = (...args: Parameters<PdfViewer["selectRange"]>) =>
    this.view.selectRange(...args);
  readonly cancelSearch = (...args: Parameters<PdfViewer["cancelSearch"]>) =>
    this.view.cancelSearch(...args);
  readonly search = (...args: Parameters<PdfViewer["search"]>) =>
    this.view.search(...args);
  readonly nextMatch = (...args: Parameters<PdfViewer["nextMatch"]>) =>
    this.view.nextMatch(...args);
  readonly showMatch = (index: number) => this.view.showMatch(index);
  metadata() {
    return this.view.enqueue(() =>
      this.client.execute({ operation: "pdfMetadata" }),
    );
  }
  readonly copy = (...args: Parameters<PdfViewer["copy"]>) =>
    this.view.copy(...args);
  readonly operations: ReturnType<typeof createPdfOperations>;
  undo = (verify?: () => void) => this.history(false, verify);
  redo = (verify?: () => void) => this.history(true, verify);
  private async history(redo: boolean, verify?: () => void): Promise<PdfQuery> {
    this.checkDraft();
    this.cancelSearch();
    const apply = () =>
      this.commit((revision) => {
        verify?.();
        return {
          operation: redo ? "redoPdf" : "undoPdf",
          revision,
        };
      }, verify);
    return this.view.recoveryNeeded
      ? this.view.observable.recover(apply)
      : apply();
  }
  private readonly thumbnailRevisions = new ThumbnailRevisions();
  readonly thumbnailVersion = (page: string): number =>
    this.thumbnailRevisions.version(page, this.view.state.revision);
  async thumbnail(
    page: string,
    revision?: number,
    signal?: AbortSignal,
  ): Promise<ImageBitmap> {
    signal?.throwIfAborted();
    const current = this.view.state.revision;
    if (revision !== undefined && current !== revision)
      throw new Error("PDF thumbnail is stale");
    return pdfThumbnail(this.client, current, page, this.profile, signal);
  }
  private readonly drafts = new PdfDraftSession();
  get propertyDraft(): PdfDraftState | undefined {
    return this.drafts.draft;
  }
  private get draft() {
    return this.propertyDraft?.target;
  }
  private locale = "en-US";
  private nativeDraftView: PdfNativeDraftView | undefined;
  get propertyInput(): HTMLDivElement {
    this.nativeDraftView ??= new PdfNativeDraftView(this, () => this.locale);
    return this.nativeDraftView.element;
  }
  readonly updateDraft = (patch: PdfDraftPatch): void => {
    if (
      this.view.paused ||
      this.applying ||
      this.propertyReason ||
      this.view.closed ||
      this.view.closing
    )
      throw new Error(
        this.propertyReason || "PDF property editing is unavailable",
      );
    this.drafts.update(patch);
    this.showDraft();
  };
  readonly setDraftComposition = (value: boolean): void => {
    if (!this.draft || this.drafts.composing === value) return;
    this.drafts.composing = value;
    this.view.publish();
  };
  readonly setDraftInking = (value: boolean): void => {
    if (this.draft?.kind !== "newInk" || this.drafts.inking === value) return;
    this.drafts.inking = value;
    this.view.publish();
  };
  private readonly objectDrag: PdfObjectDrag;
  private readonly marquee: PdfMarquee;
  private readonly inline: PdfInlineFields;
  private propertyReason = "";
  private applying = false;
  private applicationDone: Promise<void> = Promise.resolve();
  private geometryGeneration = 0;
  private geometryFetch:
    | { key: string; promise: Promise<ProtocolPageGeometryIndex | undefined> }
    | undefined;
  readonly inputLimits: ReturnType<PdfClient["inputLimits"]>;
  get geometryIndexCache() {
    return this.objectDrag.geometryIndexCache;
  }
  private activePageNumber(): number {
    const idx = this.view.state.pages.findIndex(
      (item) => item.id === this.view.state.page,
    );
    return idx >= 0 ? idx + 1 : 1;
  }
  private geometryDocumentId(): string {
    return this.view.getSnapshot().documentId || "pdf";
  }
  syncGeometryIndex(): void {
    const invalidated = this.objectDrag.syncPageGeometryIndex({
      documentId: this.geometryDocumentId(),
      revision: this.view.state.revision,
      layoutId: this.view.layout?.id ?? 0,
    });
    if (invalidated) {
      this.geometryGeneration++;
      this.geometryFetch = undefined;
    }
  }
  ensurePageGeometryIndex(
    page = this.activePageNumber(),
  ): Promise<ProtocolPageGeometryIndex | undefined> {
    const layout = this.view.layout;
    if (!layout || this.view.closed || this.view.closing) {
      return Promise.resolve(undefined);
    }
    this.syncGeometryIndex();
    const binding: PageGeometryBinding = {
      documentId: this.geometryDocumentId(),
      revision: this.view.state.revision,
      layoutId: layout.id,
      page,
    };
    const cached = this.objectDrag.geometryIndexCache.get(binding);
    if (cached) return Promise.resolve(cached);
    const key = `${binding.documentId}:${binding.revision}:${binding.layoutId}:${binding.page}`;
    if (this.geometryFetch?.key === key) return this.geometryFetch.promise;
    const generation = this.geometryGeneration;
    const promise = this.client
      .execute({
        operation: "pdfPageGeometryIndex",
        revision: binding.revision,
        layoutId: binding.layoutId,
        page: binding.page,
      })
      .then((index) => {
        if (generation !== this.geometryGeneration || this.view.closed) {
          return undefined;
        }
        if (
          this.view.state.revision !== binding.revision ||
          (this.view.layout?.id ?? 0) !== binding.layoutId ||
          index.revision !== binding.revision ||
          index.layoutId !== binding.layoutId ||
          index.page !== binding.page
        ) {
          return undefined;
        }
        this.objectDrag.setPageGeometryIndex(binding, index);
        return index;
      })
      .catch(() => undefined)
      .finally(() => {
        if (this.geometryFetch?.promise === promise) {
          this.geometryFetch = undefined;
        }
      });
    this.geometryFetch = { key, promise };
    return promise;
  }
  private constructor(
    private readonly client: PdfClient,
    state: PdfQuery,
    root: HTMLElement,
    private readonly profile: Record<string, string>,
  ) {
    this.inputLimits = client.inputLimits();
    this.objectDrag = new PdfObjectDrag({
      view: () =>
        this.view.layout
          ? {
              canvas: this.view.surface.canvas,
              page: this.view.layout.page,
              scale: this.view.scale,
            }
          : undefined,
      placement: () =>
        pdfDraftPlacement(this.propertyDraft?.values.object ?? objectDraft()),
      commit: ({ x, y }) => {
        this.updateDraft({ object: { x, y } });
        void this.applyDraft().catch(this.view.report);
      },
      beforeStart: () => {
        const draft = this.draft;
        if (
          this.view.paused ||
          this.applying ||
          this.drafts.composing ||
          this.drafts.dirty ||
          this.getSnapshot().busy ||
          this.propertyReason ||
          !draft ||
          !this.movableDraft
        )
          return false;
        void this.ensurePageGeometryIndex();
        if (draft.kind === "textObject") {
          this.drafts.moveObject();
          this.showDraft();
        }
        return true;
      },
      change: () => this.view.publish(),
      revision: () => this.view.state.revision,
      layoutId: () => this.view.layout?.id ?? 0,
    });
    this.view = new PdfView(client, state, root, profile, {
      inputState: () => this.inputState(),
      marqueeActive: () => this.marquee?.active ?? false,
      pauseChanged: () => this.pauseChanged(),
      checkDraft: () => this.checkDraft(),
      checkClose: () => this.checkClose(),
      stateChanged: () => this.stateChanged(),
      annotationClick: async (id) => {
        if (id !== null || this.draft?.kind === "annotation")
          await this.chooseNow(id === null ? "" : `annotation:${id}`);
      },
    });
    this.marquee = new PdfMarquee({
      viewport: () => this.view.viewport,
      state: () => this.view.state,
      reading: () => this.view.readingView,
      single: () => ({
        layout: this.view.layout,
        surface: this.view.surface,
        scale: this.view.scale,
      }),
      onComplete: (mode, rect) => this.applyMarquee(mode, rect),
      onChange: () => this.view.publish(),
    });
    this.operations = createPdfOperations(this.client, this.profile, {
      state: () => this.view.state,
      view: () => ({
        layout: this.view.layout,
        surface: this.view.surface,
        scale: this.view.scale,
        closed: this.view.closed,
        closing: this.view.closing,
      }),
      checkDraft: () => this.checkDraft(),
      cancelSearch: () => this.cancelSearch(),
      commit: (command) => this.commit(command),
      enqueue: (action, output) => this.view.enqueue(action, output),
      output: (...args) => this.view.observable.output(...args),
      warnings: (warnings) => {
        this.view.pageDiagnostics = [
          ...new Set([...this.view.pageDiagnostics, ...warnings]),
        ];
        this.view.publish();
      },
    });
    this.ocrSignatures = createPdfOcrSignatures(this.client, this.profile, {
      documentId: () => this.getSnapshot().documentId,
      state: () => this.view.state,
      hasUnsavedEdits: () => this.getSnapshot().modified,
      enqueue: (action, output) => this.view.enqueue(action, output),
      refreshRevision: () => this.view.refresh(),
      goToPage: (pageId) => this.goToPage(pageId),
      output: (...args) => this.view.observable.output(...args),
    });
    this.ocr = this.ocrSignatures.ocr;
    this.signatures = this.ocrSignatures.signatures;
    this.inline = new PdfInlineFields(this.view.viewport, this.drafts, {
      state: () => this.view.state,
      page: (id) => this.view.fieldPage(id),
      activatePage: (id) => this.view.activateFieldPage(id),
      enabled: () =>
        !this.client.readOnly &&
        !this.view.state.readOnlyReason &&
        !this.view.paused &&
        !this.view.recoveryNeeded &&
        !this.view.closing &&
        !this.view.closed &&
        !this.applying &&
        (!this.draft || (this.draft.kind === "field" && !this.drafts.dirty)),
      setValue: (field, value) =>
        this.commit((revision) =>
          pdfFieldValueCommand(revision, field, value, profile),
        ),
      changed: () => this.view.publish(),
      report: this.view.report,
    });
    this.view.subscribe(() => {
      this.syncGeometryIndex();
      this.inline.update();
    });
    this.showDraft();
  }

  static async create(
    root: HTMLElement,
    client: PdfClient,
    profile: Record<string, string> = {},
    signal?: AbortSignal,
  ): Promise<PdfEditor> {
    signal?.throwIfAborted();
    const editor = new PdfEditor(
      client,
      await client.execute({ operation: "queryPdf" }),
      root,
      profile,
    );
    try {
      await editor.view.refresh(true);
      signal?.throwIfAborted();
      return editor;
    } catch (error) {
      await editor.dispose();
      throw error;
    }
  }
  private inputState() {
    return {
      draft: this.inline?.dirty || this.drafts.dirty,
      composition: this.drafts.composing || this.inline?.composing,
      dragging:
        this.drafts.inking ||
        this.objectDrag.dragging ||
        this.marquee?.dragging === true,
      marqueeMode: this.marquee?.mode ?? null,
      property: this.draft
        ? this.draft.kind === "note"
          ? "note"
          : this.draft.kind === "textObject" ||
              this.draft.kind === "objectGeometry"
            ? `object:${this.draft.id}`
            : `${this.draft.kind}:${this.draft.id}`
        : "",
      propertyReason: this.propertyReason,
      propertyDraft: this.propertyDraft,
      applying: this.applying,
    };
  }
  private pauseChanged(): void {
    if (this.view.paused) this.marquee?.cancel();
    this.showDraft();
  }
  beginMarquee(mode: PdfMarqueeMode): void {
    this.checkDraft();
    this.marquee.begin(mode);
  }
  cancelMarquee(): void {
    this.marquee.cancel();
  }
  onRedactionRegion(
    listener: (region: PdfRedactionRegion) => void,
  ): () => void {
    return this.marquee.onRedactionRegion(listener);
  }
  consumeRedactionRegions(): PdfRedactionRegion[] {
    return this.marquee.consumeRedactionRegions();
  }
  private applyMarquee(mode: PdfMarqueeMode, rect: PdfMarqueeRect): void {
    if (mode === "redaction") {
      this.marquee.emitRedactionRegion({
        page: rect.page,
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
      });
      return;
    }
    this.view.perform(async () => {
      if (rect.page !== this.view.state.page) await this.goToPage(rect.page);
      if (mode === "note") await this.beginNote(rect.x, rect.y);
      else await this.beginDrawing(mode, false, rect);
    });
  }
  chooseProperty(value: string): Promise<void> {
    this.checkDraft();
    return this.view.enqueue(() => this.chooseNow(value));
  }
  private beginDraft(
    setup: () => PdfDraftState | Promise<PdfDraftState>,
    focus = "text",
  ): Promise<void> {
    this.checkDraft();
    return this.view.enqueue(async () => {
      this.checkDraft();
      this.drafts.choose({ ...(await setup()), focus });
      this.showDraft();
    });
  }
  setLocale(locale: "zh-CN" | "en-US"): void {
    this.view.setLocale(locale);
    this.locale = locale;
    this.nativeDraftView?.sync();
    this.objectDrag.setLocale(locale);
    this.marquee.setLocale(locale);
  }
  beginImageCrop(): Promise<void> {
    return this.beginDraft(async () => {
      const draft = this.draft;
      const query = await this.client.execute({
        operation: "pdfObjects",
        revision: this.view.state.revision,
        page: this.view.state.page,
        profile: this.profile,
      });
      const target = query.objects.find((item) => item.id === draft?.id);
      if (!draft || !target || target.kind !== "image" || target.readOnlyReason)
        throw new Error(
          target?.readOnlyReason || "Choose an editable PDF image",
        );
      return imageCropDraft(draft.page, draft.id);
    }, "crop-x");
  }
  beginFieldDesign(): Promise<void> {
    return this.beginDraft(async () => {
      if (this.draft?.kind !== "field")
        throw new Error("Choose a field to design");
      const details = await this.client.execute({
        operation: "pdfFieldDesign",
        revision: this.view.state.revision,
        field: this.draft.id,
      });
      if (!details.spec)
        throw new Error(details.readOnlyReason || "Field design is protected");
      return fieldDesignDraft(this.view.state, {
        ...details,
        spec: details.spec,
      });
    }, "field-name");
  }
  beginAnnotationEdit(): Promise<void> {
    return this.beginAnnotationDraft("annotationStyle");
  }
  beginAnnotationReply(): Promise<void> {
    return this.beginAnnotationDraft("annotationReply");
  }
  private beginAnnotationDraft(
    kind: "annotationStyle" | "annotationReply",
  ): Promise<void> {
    return this.beginDraft(async () => {
      if (this.draft?.kind !== "annotation")
        throw new Error("Choose an annotation");
      const d = await this.client.execute({
        operation: "pdfAnnotation",
        revision: this.view.state.revision,
        page: this.draft.page,
        annotation: this.draft.id,
      });
      return annotationStyleDraft(kind, d);
    });
  }
  deleteAnnotationThread(): Promise<PdfQuery> {
    this.checkDraft();
    if (this.draft?.kind !== "annotation")
      throw new Error("Choose an annotation thread");
    const { page, id } = this.draft;
    return this.commit((revision) => ({
      operation: "deletePdfAnnotationThread",
      revision,
      page,
      annotation: id,
    }));
  }
  beginNote(x = 20, y = 20): Promise<void> {
    return this.beginDraft(() => noteDraft(this.view.state, x, y));
  }
  beginText(role: PdfTextSpec["role"] = "text"): Promise<void> {
    return this.beginDraft(() =>
      textDraft(this.view.state, this.profile, role),
    );
  }
  async objects() {
    return this.view.enqueue(() =>
      this.client.execute({
        operation: "pdfObjects",
        profile: this.profile,
        revision: this.view.state.revision,
        page: this.view.state.page,
      }),
    );
  }
  async deleteObject(): Promise<PdfQuery> {
    this.checkDraft();
    const draft = this.draft;
    if (!draft || !["textObject", "objectGeometry"].includes(draft.kind))
      throw new Error("Choose a PDF object");
    return this.commit((revision) => ({
      operation: "deletePdfObject",
      profile: this.profile,
      revision,
      page: draft.page,
      object: draft.id,
    }));
  }
  async insertImage(bytes: Uint8Array, replace = false): Promise<PdfQuery> {
    this.checkDraft();
    const draft = this.draft;
    if (replace && draft?.kind !== "objectGeometry")
      throw new Error("Choose an image to replace");
    const page = draft && replace ? draft.page : this.view.state.page;
    const placement = pdfDraftPlacement(
      this.propertyDraft?.values.object ?? objectDraft(),
    );
    const completion = Promise.withResolvers<void>();
    this.applicationDone = completion.promise;
    this.applying = true;
    this.showDraft();
    try {
      return await this.commit((revision) => ({
        operation: "insertPdfRaster",
        profile: this.profile,
        revision,
        page,
        bytes,
        ...(replace ? { replace: { object: draft!.id, placement } } : {}),
      }));
    } finally {
      this.applying = false;
      completion.resolve();
      if (!this.view.closed && !this.view.closing) this.showDraft();
    }
  }
  beginDrawing(
    kind: PdfDrawingAnnotation["kind"] | "Measure",
    arrow = false,
    rect?: { x: number; y: number; width: number; height: number },
  ): Promise<void> {
    return this.beginDraft(() =>
      drawingDraft(this.view.state, kind, arrow, rect),
    );
  }
  beginInk(signature = false): Promise<void> {
    return this.beginDraft(
      () => inkDraft(this.view.state, signature),
      "ink-pad",
    );
  }
  beginField(kind: PdfFieldDesign["kind"]): Promise<void> {
    return this.beginDraft(
      () =>
        fieldDraft(
          this.view.state,
          this.profile,
          kind,
          this.inputLimits.textUnits,
        ),
      "field-name",
    );
  }
  beginFieldRename(): Promise<void> {
    return this.beginFieldName("fieldName");
  }
  beginFieldCopy(): Promise<void> {
    return this.beginFieldName("fieldCopy");
  }
  private beginFieldName(kind: "fieldName" | "fieldCopy"): Promise<void> {
    return this.beginDraft(() =>
      fieldNameDraft(this.view.state, this.draft, kind),
    );
  }
  deleteField(): Promise<PdfQuery> {
    this.checkDraft();
    if (this.draft?.kind !== "field")
      throw new Error("Choose a field to delete");
    return this.operations.removeField(this.draft.id);
  }
  private checkDraft(): void {
    if (this.drafts.inking || this.objectDrag.dragging)
      throw new Error(
        "Finish or cancel the current pointer gesture before this operation",
      );
    if (this.drafts.composing || this.inline.composing)
      throw new Error(
        "Finish or cancel text composition before this operation",
      );
    if (this.applying)
      throw new Error("Wait for the accepted PDF property edit");
    if (this.inline.dirty || this.drafts.dirty)
      throw new Error(
        "Apply or cancel the PDF property draft before this operation",
      );
  }
  private checkClose(): void {
    if (this.drafts.inking || this.objectDrag.dragging)
      throw new Error("Finish or cancel the pointer gesture before closing");
    if (!this.applying) this.checkDraft();
    else if (this.drafts.composing)
      throw new Error("Finish or cancel composition before closing");
  }
  private stateChanged(): void {
    this.syncGeometryIndex();
    this.drafts.choose(undefined);
    this.showDraft();
    this.view.publish();
  }
  private get movableDraft() {
    const draft = this.draft;
    if (
      draft?.kind === "textObject" ||
      draft?.kind === "objectGeometry" ||
      (draft?.kind === "annotationStyle" && draft.drawingKind !== undefined)
    )
      return draft;
    return undefined;
  }
  private showDraft(): void {
    const draft = this.draft;
    const field =
      draft?.kind === "field"
        ? this.view.state.fields.find((field) => field.id === draft.id)
        : undefined;
    const annotation =
      draft?.kind === "annotation"
        ? this.view.state.annotations.find((item) => item.id === draft.id)
        : undefined;
    this.propertyReason =
      (this.client.readOnly ? viewOnlyReason : "") ||
      this.view.state.readOnlyReason ||
      field?.readOnlyReason ||
      annotation?.readOnlyReason ||
      draft?.reason ||
      "";
    const movable =
      this.view.paused || this.applying || this.propertyReason
        ? undefined
        : this.movableDraft;
    this.objectDrag.show(movable?.page, movable?.id);
    if (movable) void this.ensurePageGeometryIndex();
    this.view.publish();
  }
  private async chooseNow(value: string): Promise<void> {
    this.drafts.choose(
      await propertyDraft(
        value,
        this.view.state,
        this.client,
        this.profile,
        (page) => this.view.paint(page),
      ),
    );
    this.showDraft();
  }
  cancelDraft(): void {
    if (this.drafts.composing || this.applying)
      throw new Error(
        "Finish composition or the accepted edit before cancelling",
      );
    this.inline.cancel();
    this.objectDrag.cancel();
    this.drafts.choose(undefined);
    this.showDraft();
  }
  private async commit(
    command: (revision: number) => EditCommand | Promise<EditCommand>,
    verify?: () => void,
  ): Promise<PdfQuery> {
    return this.view.enqueue(async () => {
      let request = await command(this.view.state.revision);
      const initialRevision = request.revision;
      if (this.view.recoveryNeeded) {
        if (request.operation !== "undoPdf" && request.operation !== "redoPdf")
          throw new Error("Refresh or undo before further PDF edits");
        this.view.state = await this.view.authoritative(() =>
          this.client.execute({ operation: "queryPdf" }),
        );
        if (verify && this.view.state.revision !== initialRevision) {
          throw new Error("Document target changed before command execution");
        }
        request = { ...request, revision: this.view.state.revision };
        verify?.();
      }
      const before = this.view.state;
      const { state, presentation } = await dispatchPdfEdit(
        this.client,
        this.view,
        request,
      );
      this.view.recoveryNeeded = false;
      const changedField =
        request.operation === "setPdfFieldValue"
          ? state.fields.find(({ id }) => id === request.field)
          : undefined;
      const changedPages = changedField
        ? changedField.widgets.map(({ page }) => page)
        : request.operation === "replacePdfText" ||
            request.operation === "movePdfObject"
          ? [request.page]
          : undefined;
      if (changedPages)
        this.thumbnailRevisions.update(
          before.revision,
          state.revision,
          changedPages,
        );
      this.view.state = state;
      this.syncGeometryIndex();
      this.view.retainSearch();
      if (changedField)
        this.drafts.acceptField(changedField.id, changedField.value ?? "");
      this.drafts.choose(undefined);
      if (presentation || (!this.view.closing && !this.view.closed)) {
        if (presentation)
          await this.view.paint(before.page, false, presentation);
        else await this.view.paint();
      }
      return state;
    });
  }
  async applyDraft(): Promise<void> {
    if (
      this.drafts.composing ||
      this.applying ||
      this.objectDrag.dragging ||
      this.drafts.inking
    )
      throw new Error("Finish composition or the accepted edit first");
    const draft = this.propertyDraft;
    if (!draft) throw new Error("Choose a PDF property first");
    const { values } = draft;
    const value =
      typeof values.value === "object" ? [...values.value] : values.value;
    const x = Number(values.x),
      y = Number(values.y);
    const spec = pdfDraftSpec(draft, String(value));
    const completion = Promise.withResolvers<void>();
    this.applicationDone = completion.promise;
    this.applying = true;
    this.cancelSearch();
    this.showDraft();
    try {
      await this.commit((revision) =>
        draftCommand(
          draft.target,
          value,
          spec,
          x,
          y,
          revision,
          this.profile,
          pdfDraftExtras(draft, value, spec, this.inputLimits),
        ),
      );
    } finally {
      this.applying = false;
      completion.resolve();
      if (!this.view.closed && !this.view.closing) this.showDraft();
    }
  }
  beginPageGeometry(action: "crop" | "resize" | "scale"): Promise<void> {
    return this.beginDraft(
      () => pageGeometryDraft(this.view.state, action),
      "object-width",
    );
  }
  async deleteAnnotation(): Promise<PdfQuery> {
    this.checkDraft();
    this.cancelSearch();
    const draft = this.draft;
    if (!draft || draft.kind !== "annotation")
      throw new Error("Choose an annotation to delete");
    return this.commit((revision) => ({
      operation: "deletePdfAnnotation",
      revision,
      page: draft.page,
      annotation: draft.id,
    }));
  }
  get inlineDraftCanSave(): boolean {
    return this.inline.dirty && !this.inline.composing;
  }
  async save(): Promise<EditorOutput> {
    try {
      if (this.inline.dirty || this.inline.pending) await this.inline.flush();
      if (!this.applying) this.checkDraft();
      if (this.drafts.composing)
        throw new Error("Finish or cancel composition before saving");
      const applicationDone = this.applicationDone;
      return await this.view.enqueue(async () => {
        await applicationDone;
        this.checkDraft();
        return savePdfOutput(
          this.client,
          this.view.state,
          this.view.observable,
        );
      }, true);
    } catch (error) {
      this.client.takeHostSave();
      throw error;
    }
  }
  async close(): Promise<void> {
    try {
      await this.view.close();
      await this.dispose();
    } finally {
      if (!this.view.closed) this.showDraft();
    }
  }
  async dispose(): Promise<void> {
    if (!this.view.closed) this.checkClose();
    this.ocrSignatures.dispose();
    this.marquee.dispose();
    await this.view.dispose();
    this.inline.dispose();
    this.objectDrag.dispose();
    this.nativeDraftView?.dispose();
  }
}
