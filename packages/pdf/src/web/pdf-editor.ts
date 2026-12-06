import { viewOnlyReason } from "@open-document/web-core/view-mode";
import { PdfInlineFields } from "./pdf-inline-fields.js";
import {
  pdfDraftValue,
  pdfDraftDirty,
  pdfDraftExtras,
  propertyDraft,
  renderPdfPropertyDraft,
} from "./pdf-property-draft.js";
import {
  annotationStyleDraft,
  textDraft,
  drawingDraft,
  inkDraft,
  fieldDraft,
  fieldDesignDraft,
  fieldNameDraft,
  imagePlacement,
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
import type { PdfViewer } from "./pdf-viewer.js";
import type { PdfClient } from "./pdf.js";
import type { EditorOutput } from "@open-document/web-core/editor-state";
import { ThumbnailRevisions } from "@open-document/web-core/thumbnail-revisions";
import { pdfThumbnail } from "./pdf-thumbnail.js";
import { PdfPropertyInputs } from "./pdf-property-input.js";
import { PdfObjectDrag } from "./pdf-object-drag.js";
import {
  draftCommand,
  pdfFieldValueCommand,
  type Draft,
  type EditCommand,
} from "./pdf-draft.js";
/** Page operations and a native draft panel; PDF body text remains positioned. */
export class PdfEditor {
  private readonly view: PdfView;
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
  readonly markDownloaded = (output: EditorOutput) =>
    this.view.markDownloaded(output);
  readonly focus = () => this.view.focus();
  readonly setPaused = (...args: Parameters<PdfViewer["setPaused"]>) =>
    this.view.setPaused(...args);
  setReadOnly(readOnly: boolean): void {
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
  async undo(): Promise<PdfQuery> {
    this.checkDraft();
    this.cancelSearch();
    return this.commit((revision) => ({ operation: "undoPdf", revision }));
  }
  async redo(): Promise<PdfQuery> {
    this.checkDraft();
    this.cancelSearch();
    return this.commit((revision) => ({ operation: "redoPdf", revision }));
  }
  private thumbnails: Promise<unknown> = Promise.resolve();
  private readonly thumbnailRevisions = new ThumbnailRevisions();
  readonly thumbnailVersion = (page: string): number =>
    this.thumbnailRevisions.version(page, this.view.state.revision);
  async thumbnail(
    page: string,
    revision?: number,
    signal?: AbortSignal,
  ): Promise<Blob> {
    const task = this.thumbnails.then(() => {
      return this.view.enqueue(
        () => {
          signal?.throwIfAborted();
          const current = this.view.state.revision;
          if (revision !== undefined && current !== revision)
            throw new Error("PDF thumbnail is stale");
          return pdfThumbnail(this.client, current, page, this.profile, signal);
        },
        false,
        true,
      );
    });
    this.thumbnails = task.catch(() => {});
    return task;
  }
  private readonly controls: PdfPropertyInputs;
  private readonly objectDrag: PdfObjectDrag;
  private readonly marquee: PdfMarquee;
  readonly propertyInput: HTMLDivElement;
  private readonly inline: PdfInlineFields;
  private propertyReason = "";
  private draft: Draft | undefined;
  private applying = false;
  private applicationDone: Promise<void> = Promise.resolve();
  readonly inputLimits: ReturnType<PdfClient["inputLimits"]>;
  private constructor(
    private readonly client: PdfClient,
    state: PdfQuery,
    root: HTMLElement,
    private readonly profile: Record<string, string>,
  ) {
    this.inputLimits = client.inputLimits();
    this.controls = new PdfPropertyInputs(
      () => this.view.publish(),
      () => this.view.publish(),
      this.inputLimits,
    );
    this.objectDrag = new PdfObjectDrag({
      view: () =>
        this.view.layout
          ? {
              canvas: this.view.surface.canvas,
              page: this.view.layout.page,
              scale: this.view.scale,
            }
          : undefined,
      placement: () => this.controls.objectInputs.read("").placement,
      inputs: {
        root: this.controls.objectInputs.element,
        x: this.controls.objectInputs.inputs.x,
        y: this.controls.objectInputs.inputs.y,
      },
      beforeStart: () => {
        const draft = this.draft;
        if (
          this.view.paused ||
          this.applying ||
          this.controls.composing ||
          this.getSnapshot().busy ||
          this.propertyReason ||
          !draft ||
          !["textObject", "objectGeometry"].includes(draft.kind)
        )
          return false;
        if (draft.kind === "textObject") {
          if (pdfDraftDirty(this.controls, this.draft, this.view.state))
            return false;
          draft.kind = "objectGeometry";
          this.showDraft();
        }
        return true;
      },
      change: () => this.view.publish(),
    });
    this.propertyInput = this.controls.element;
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
    this.inline = new PdfInlineFields(this.view.viewport, {
      state: () => this.view.state,
      page: (id) => this.view.fieldPage(id),
      activatePage: (id) => this.view.activateFieldPage(id),
      enabled: () =>
        !this.client.readOnly &&
        !this.view.state.readOnlyReason &&
        !this.view.paused &&
        !this.view.stopped &&
        !this.view.closing &&
        !this.view.closed &&
        !this.applying &&
        (!this.draft ||
          (this.draft.kind === "field" &&
            !pdfDraftDirty(this.controls, this.draft, this.view.state))),
      setValue: (field, value) =>
        this.commit((revision) =>
          pdfFieldValueCommand(revision, field, value, profile),
        ),
      changed: () => this.view.publish(),
      report: this.view.report,
    });
    this.view.subscribe(() => this.inline.update());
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
      await editor.refresh();
      signal?.throwIfAborted();
      return editor;
    } catch (error) {
      await editor.dispose();
      throw error;
    }
  }
  private inputState() {
    return {
      draft:
        this.inline?.dirty ||
        pdfDraftDirty(this.controls, this.draft, this.view.state),
      composition: this.controls.composing || this.inline?.composing,
      dragging:
        this.controls.inkInputs.dragging ||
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
      applying: this.applying,
    };
  }
  private pauseChanged(): void {
    if (this.view.paused) this.marquee?.cancel();
    this.propertyInput.inert = this.view.paused || this.client.readOnly;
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
    setup: () => Draft | Promise<Draft>,
    focus: HTMLElement = this.controls.text,
  ): Promise<void> {
    this.checkDraft();
    return this.view.enqueue(async () => {
      this.checkDraft();
      this.draft = await setup();
      this.showDraft();
      if (!this.view.closed && !this.view.closing) focus.focus();
    });
  }
  setLocale(locale: "zh-CN" | "en-US"): void {
    this.view.setLocale(locale);
    this.controls.widgetInputs.setLocale(locale);
    this.controls.cropInputs.setLocale(locale);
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
      return imageCropDraft(this.controls, draft.page, draft.id);
    }, this.controls.cropInputs.inputs.x);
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
      return fieldDesignDraft(this.controls, this.view.state, {
        ...details,
        spec: details.spec,
      });
    }, this.controls.fieldInputs.controls.name);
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
      return annotationStyleDraft(this.controls, kind, d);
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
    return this.beginDraft(() =>
      noteDraft(this.controls, this.view.state, x, y),
    );
  }
  beginText(role: PdfTextSpec["role"] = "text"): Promise<void> {
    return this.beginDraft(() =>
      textDraft(this.controls, this.view.state, this.profile, role),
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
    const placement = this.controls.objectInputs.read("").placement;
    const completion = Promise.withResolvers<void>();
    this.applicationDone = completion.promise;
    this.applying = true;
    this.showDraft();
    try {
      return await this.commit(async (revision) => {
        const image = await this.client.decodeRaster(bytes);
        return {
          operation: "addPdfImage",
          profile: this.profile,
          revision,
          page,
          placement: imagePlacement(
            replace,
            placement,
            image.width,
            image.height,
          ),
          pixelWidth: image.width,
          pixelHeight: image.height,
          bytes: image.bytes,
          ...(replace ? { replace: draft!.id } : {}),
        };
      });
    } finally {
      this.applying = false;
      completion.resolve();
      if (!this.view.closed && !this.view.closing) this.showDraft();
    }
  }
  beginDrawing(
    kind: PdfDrawingAnnotation["kind"],
    arrow = false,
    rect?: { x: number; y: number; width: number; height: number },
  ): Promise<void> {
    return this.beginDraft(() =>
      drawingDraft(this.controls, this.view.state, kind, arrow, rect),
    );
  }
  beginInk(signature = false): Promise<void> {
    return this.beginDraft(
      () => inkDraft(this.controls, this.view.state, signature),
      this.controls.inkInputs.pad,
    );
  }
  beginField(kind: PdfFieldDesign["kind"]): Promise<void> {
    return this.beginDraft(
      () => fieldDraft(this.controls, this.view.state, this.profile, kind),
      this.controls.fieldInputs.controls.name,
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
      fieldNameDraft(this.controls, this.view.state, this.draft, kind),
    );
  }
  deleteField(): Promise<PdfQuery> {
    this.checkDraft();
    if (this.draft?.kind !== "field")
      throw new Error("Choose a field to delete");
    return this.operations.removeField(this.draft.id);
  }
  private checkDraft(): void {
    if (this.controls.inkInputs.dragging || this.objectDrag.dragging)
      throw new Error(
        "Finish or cancel the current pointer gesture before this operation",
      );
    if (this.controls.composing || this.inline.composing)
      throw new Error(
        "Finish or cancel text composition before this operation",
      );
    if (this.applying)
      throw new Error("Wait for the accepted PDF property edit");
    if (
      this.inline.dirty ||
      pdfDraftDirty(this.controls, this.draft, this.view.state)
    )
      throw new Error(
        "Apply or cancel the PDF property draft before this operation",
      );
  }
  private checkClose(): void {
    if (this.controls.inkInputs.dragging || this.objectDrag.dragging)
      throw new Error("Finish or cancel the pointer gesture before closing");
    if (!this.applying) this.checkDraft();
    else if (this.controls.composing)
      throw new Error("Finish or cancel composition before closing");
  }
  private stateChanged(): void {
    this.draft = undefined;
    this.controls.text.value = "";
    this.showDraft();
    this.view.publish();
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
    renderPdfPropertyDraft(
      this.controls,
      draft,
      field,
      this.view.paused,
      this.applying,
      this.propertyReason,
      this.objectDrag,
    );
    this.view.publish();
  }
  private async chooseNow(value: string): Promise<void> {
    this.draft = await propertyDraft(
      value,
      this.controls,
      this.view.state,
      this.client,
      this.profile,
      (page) => this.view.paint(page),
    );
    this.showDraft();
  }
  cancelDraft(): void {
    if (this.controls.composing || this.applying)
      throw new Error(
        "Finish composition or the accepted edit before cancelling",
      );
    this.inline.cancel();
    this.objectDrag.cancel();
    this.draft = undefined;
    this.controls.text.value = "";
    this.controls.checked.checked = false;
    this.controls.x.value = this.controls.y.value = "20";
    this.showDraft();
  }
  private async commit(
    command: (revision: number) => EditCommand | Promise<EditCommand>,
  ): Promise<PdfQuery> {
    return this.view.enqueue(async () => {
      const request = await command(this.view.state.revision);
      if (
        this.view.stopped &&
        !["undoPdf", "redoPdf"].includes(request.operation)
      )
        throw new Error("Refresh or undo before further PDF edits");
      const before = this.view.state;
      const state = await this.client.execute(request);
      const changedPages =
        request.operation === "setPdfFieldValue"
          ? state.fields
              .find(({ id }) => id === request.field)
              ?.widgets.map(({ page }) => page)
          : request.operation === "replacePdfText"
            ? [request.page]
            : undefined;
      if (changedPages)
        this.thumbnailRevisions.update(
          before.revision,
          state.revision,
          changedPages,
        );
      this.view.state = state;
      this.view.retainSearch();
      this.draft = undefined;
      this.controls.text.value = "";
      if (!this.view.closing && !this.view.closed) {
        if (request.operation === "setPdfFieldValue")
          await this.view.paint(before.page, false);
        else await this.view.paint();
      }
      return state;
    });
  }
  async applyDraft(): Promise<void> {
    if (
      this.controls.composing ||
      this.applying ||
      this.objectDrag.dragging ||
      this.controls.inkInputs.dragging
    )
      throw new Error("Finish composition or the accepted edit first");
    const draft = this.draft;
    if (!draft) throw new Error("Choose a PDF property first");
    const value = pdfDraftValue(this.controls, this.draft, this.view.state);
    const x = Number(this.controls.x.value),
      y = Number(this.controls.y.value);
    const spec = this.controls.objectInputs.read(String(value), draft.role);
    const completion = Promise.withResolvers<void>();
    this.applicationDone = completion.promise;
    this.applying = true;
    this.cancelSearch();
    this.showDraft();
    try {
      await this.commit((revision) =>
        draftCommand(
          draft,
          value,
          spec,
          x,
          y,
          revision,
          this.profile,
          pdfDraftExtras(this.controls, draft, value, spec),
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
      () => pageGeometryDraft(this.controls, this.view.state, action),
      this.controls.objectInputs.inputs.width,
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
    if (this.inline.dirty || this.inline.pending) await this.inline.flush();
    if (!this.applying) this.checkDraft();
    if (this.controls.composing)
      throw new Error("Finish or cancel composition before saving");
    const applicationDone = this.applicationDone;
    return this.view.enqueue(async () => {
      await applicationDone;
      this.checkDraft();
      return savePdfOutput(this.client, this.view.state, this.view.observable);
    }, true);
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
    this.marquee.dispose();
    await this.view.dispose();
    this.inline.dispose();
    this.objectDrag.dispose();
    this.controls.dispose();
    this.propertyInput.remove();
  }
}
