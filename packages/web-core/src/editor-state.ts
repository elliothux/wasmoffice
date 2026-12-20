import { EditorStore, shallowEqual } from "./editor-store.js";

export type EditorFormat = "docx" | "xlsx" | "pptx" | "pdf";

export interface EditorOutput {
  readonly documentId: string;
  readonly revision: number;
  readonly contentRevision?: number;
  readonly format: EditorFormat | "csv" | "png" | "jpeg" | "html" | "markdown";
  readonly bytes: Uint8Array;
  /** Disk-backed package. Present when `bytes` would be too large to hold. */
  readonly blob?: Blob;
  /** Chunked package. Present when the save is too large to return as bytes. */
  readonly stream?: ReadableStream<Uint8Array>;
  /** Destination chosen during the Save click. Absent when a host callback writes the stream. */
  readonly fileHandle?: Promise<FileSystemFileHandle>;
}

export interface EditorFields<T> {
  revision: number;
  /** Identity of the committed content when the core tracks it across undo and redo. */
  contentRevision?: number;
  canUndo: boolean;
  canRedo: boolean;
  page: number;
  pageCount: number;
  zoom: number;
  /** True while the editor tracks the available viewport size. */
  autoZoom?: boolean;
  selection: string;
  composition: boolean;
  dragging: boolean;
  draft: boolean;
  busy: number;
  /** Pending operations that suspend editor controls. */
  blocking: number;
  paused: boolean;
  recoveryNeeded: boolean;
  recoveryAttempt: number;
  recoveryResult: "idle" | "running" | "restored" | "degraded" | "failed";
  viewDegraded: boolean;
  viewError: string;
  closed: boolean;
  error: string;
  readOnlyReason: string;
  diagnostics: readonly string[];
  data: T;
}

export type EditorSnapshot<T = unknown> = Readonly<EditorFields<T>> & {
  readonly documentId: string;
  readonly format: EditorFormat;
  readonly modified: boolean;
  readonly savedRevision: number;
  readonly lastOutput: Readonly<{
    revision: number;
    format: EditorOutput["format"];
    downloaded: boolean;
  }> | null;
};

/** UI metadata only; the editor's existing queue and core remain the state owners. */
export class EditorState<T> {
  private readonly documentId = crypto.randomUUID();
  private readonly outputs = new WeakSet<EditorOutput>();
  private readonly saveOutputs = new WeakMap<EditorOutput, number>();
  private savedContentRevision = 0;
  private readonly store: EditorStore<{ snapshot: EditorSnapshot<T> }>;

  constructor(
    private readonly format: EditorFormat,
    fields: Pick<EditorFields<T>, "revision" | "data"> &
      Partial<EditorFields<T>>,
  ) {
    const snapshot = Object.freeze({
      canUndo: false,
      canRedo: false,
      page: 0,
      pageCount: 1,
      zoom: 1,
      selection: "",
      composition: false,
      dragging: false,
      draft: false,
      busy: 0,
      blocking: fields.busy ?? 0,
      paused: false,
      recoveryNeeded: false,
      recoveryAttempt: 0,
      recoveryResult: "idle" as const,
      viewDegraded: false,
      viewError: "",
      closed: false,
      error: "",
      readOnlyReason: "",
      diagnostics: [],
      ...fields,
      documentId: this.documentId,
      format,
      modified: (fields.contentRevision ?? fields.revision) !== 0,
      savedRevision: 0,
      lastOutput: null,
    });
    this.store = new EditorStore<{ snapshot: EditorSnapshot<T> }>({ snapshot });
  }

  private get value(): EditorSnapshot<T> {
    return this.store.get("snapshot");
  }

  readonly getSnapshot = (): EditorSnapshot<T> => this.value;
  readonly subscribe = (listener: () => void): (() => void) => {
    if (this.value.closed) return () => {};
    return this.store.subscribe("snapshot", listener);
  };

  update(fields: Partial<EditorFields<T>>): void {
    if (this.value.closed) return;
    const next = { ...this.value, ...fields };
    if (fields.busy !== undefined && fields.blocking === undefined)
      next.blocking = fields.busy;
    next.modified =
      (next.contentRevision ?? next.revision) !== this.savedContentRevision;
    if (shallowEqual(next, this.value)) return;
    this.publish(next);
  }

  viewResult(error?: unknown): void {
    const viewError =
      error === undefined
        ? ""
        : error instanceof Error
          ? error.message
          : String(error);
    this.update({ viewDegraded: error !== undefined, viewError });
  }

  async recover<R>(operation: () => Promise<R>): Promise<R> {
    if (this.value.closed) throw new Error("Editor is disposed");
    if (this.value.recoveryResult === "running")
      throw new Error("Recovery is already in progress");
    this.update({
      recoveryAttempt: this.value.recoveryAttempt + 1,
      recoveryResult: "running",
    });
    try {
      const value = await operation();
      this.update({
        recoveryResult: this.value.recoveryNeeded
          ? "failed"
          : this.value.viewDegraded
            ? "degraded"
            : "restored",
      });
      return value;
    } catch (error) {
      this.update({ recoveryResult: "failed" });
      throw error;
    }
  }

  output(
    revision: number,
    format: EditorOutput["format"],
    bytes: Uint8Array,
    canConfirmSave = true,
    contentRevision = revision,
    blob?: Blob,
    delivery?: {
      stream?: ReadableStream<Uint8Array>;
      fileHandle?: Promise<FileSystemFileHandle>;
    },
  ): EditorOutput {
    const output = Object.freeze({
      documentId: this.documentId,
      revision,
      format,
      bytes,
      ...(canConfirmSave ? { contentRevision } : {}),
      ...(blob ? { blob } : {}),
      ...(delivery?.stream ? { stream: delivery.stream } : {}),
      ...(delivery?.fileHandle ? { fileHandle: delivery.fileHandle } : {}),
    });
    this.outputs.add(output);
    if (canConfirmSave) this.saveOutputs.set(output, contentRevision);
    this.publish({
      ...this.value,
      lastOutput: { revision, format, downloaded: false },
    });
    return output;
  }

  markSaved(output: EditorOutput): void {
    this.validateOutput(output);
    const contentRevision = this.saveOutputs.get(output);
    if (output.format !== this.format || contentRevision === undefined)
      throw new Error("Only original-format output can confirm a save");
    this.restoreSavedRevision(output.revision, contentRevision);
  }

  restoreSavedRevision(revision: number, contentRevision: number): void {
    if (revision < this.value.savedRevision || revision > this.value.revision)
      return;
    this.savedContentRevision = contentRevision;
    this.publish({
      ...this.value,
      savedRevision: revision,
      modified:
        (this.value.contentRevision ?? this.value.revision) !== contentRevision,
    });
  }

  markDownloaded(output: EditorOutput): void {
    this.validateOutput(output);
    this.publish({
      ...this.value,
      lastOutput: {
        revision: output.revision,
        format: output.format,
        downloaded: true,
      },
    });
  }

  close(): void {
    this.update({ closed: true, paused: true });
    this.store.clear();
  }

  private validateOutput(output: EditorOutput): void {
    if (
      this.value.closed ||
      !this.outputs.has(output) ||
      output.documentId !== this.documentId ||
      output.revision > this.value.revision
    )
      throw new Error("Output does not belong to this open document");
  }

  private publish(value: EditorSnapshot<T>): void {
    this.store.publish({ snapshot: Object.freeze(value) });
  }
}

/** Use the actual root for focus checks, including open Shadow DOM. */
export function focusedElement(node: Node): Element | null {
  const root = node.getRootNode();
  return root instanceof ShadowRoot
    ? root.activeElement
    : (node.ownerDocument?.activeElement ?? null);
}
