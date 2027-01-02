import {
  buildConfirmSaveCommand,
  buildSaveCommand,
  createArtifactSession,
  expectBoolean,
  expectNullableNumber,
  expectNumber,
  expectRecord,
  expectString,
  parseCancelSaveResult,
  parseConfirmSaveResult,
  parseSaveStatusResult,
  parseSaveWireMeta,
  toWireUint64,
  unwrapEnvelope,
  type AbortSignalLike,
  type BudgetInput,
  type CancelSaveResult,
  type ConfirmSaveResult,
  type PermissionFlag,
  type SaveReceiptInput,
  type SaveStatusResult,
  type SessionBinding,
  type WasmSource,
} from "@wasmoffice/wasm";
import {
  parseAnnotations,
  parseConfirmRedactionResult,
  parseFormFields,
  parseMutationResult,
  parsePdfRect,
  parseRedactionStatus,
  parseSecurity,
  type PdfAddAnnotationResult,
  type PdfAnnotSubtype,
  type PdfAnnotationInfo,
  type PdfAnnotationRect,
  type PdfConfirmRedactionResult,
  type PdfEditOptions,
  type PdfFormFieldInfo,
  type PdfHistoryResult,
  type PdfLimitsInput,
  type PdfMutationResult,
  type PdfPageMeta,
  type PdfRect,
  type PdfRedactionReceipt,
  type PdfRedactionStatus,
  type PdfRedactionTarget,
  type PdfSaveOptions,
  type PdfSaveResult,
  type PdfSecurityInfo,
} from "./ops.js";

export type {
  PdfAddAnnotationResult,
  PdfAnnotSubtype,
  PdfAnnotationInfo,
  PdfAnnotationRect,
  PdfConfirmRedactionResult,
  PdfEditOptions,
  PdfFormFieldInfo,
  PdfHistoryResult,
  PdfLimitsInput,
  PdfMutationResult,
  PdfPageMeta,
  PdfRect,
  PdfRedactionReceipt,
  PdfRedactionStatus,
  PdfRedactionTarget,
  PdfSaveOptions,
  PdfSaveResult,
  PdfSecurityInfo,
};

export interface OpenPdfOptions {
  readonly wasm: WasmSource;
  readonly sourceId?: string;
  readonly sourceVersion?: bigint | string | number;
  readonly docId?: bigint | string | number;
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly limits?: PdfLimitsInput;
  readonly signal?: AbortSignalLike;
}

export class PdfSession {
  readonly docId: string;
  readonly sourceId: string;
  private currentSourceVersion: string;
  private version: string;
  private dirty = false;
  private confirmedVersion: string | null = null;
  private readonly binding: SessionBinding;
  private closed = false;

  private constructor(
    binding: SessionBinding,
    meta: {
      docId: string;
      sourceId: string;
      sourceVersion: string;
      versionId: string;
    },
  ) {
    this.binding = binding;
    this.docId = meta.docId;
    this.sourceId = meta.sourceId;
    this.currentSourceVersion = meta.sourceVersion;
    this.version = meta.versionId;
  }

  static async open(
    bytes: Uint8Array,
    options: OpenPdfOptions,
  ): Promise<PdfSession> {
    const binding = await createArtifactSession(
      "pdf",
      options.wasm,
      options.signal,
    );
    const scope = binding.createCancelScope(options.signal);
    try {
      const inputs = binding.packInputs([bytes], options.signal);
      const req: Record<string, unknown> = {
        command: "open",
        bytesSlot: 0,
        cancelId: scope.cancelId,
      };
      if (options.sourceId !== undefined) req["sourceId"] = options.sourceId;
      if (options.sourceVersion !== undefined) {
        req["sourceVersion"] = toWireUint64(options.sourceVersion);
      }
      if (options.docId !== undefined)
        req["docId"] = toWireUint64(options.docId);
      if (options.permissions !== undefined) {
        req["permissions"] = options.permissions;
      }
      if (options.budget !== undefined) req["budget"] = options.budget;
      if (options.limits !== undefined) req["limits"] = options.limits;
      const value = expectRecord(
        unwrapEnvelope(binding.call(JSON.stringify(req), inputs)),
        "pdf.open",
      );
      return new PdfSession(binding, {
        docId: expectString(value, "docId"),
        sourceId: expectString(value, "sourceId"),
        sourceVersion: expectString(value, "sourceVersion"),
        versionId: expectString(value, "versionId"),
      });
    } catch (err) {
      binding.close();
      throw err;
    } finally {
      scope.dispose();
    }
  }

  get sourceVersion(): string {
    return this.currentSourceVersion;
  }

  get versionId(): string {
    return this.version;
  }

  get isDirty(): boolean {
    return this.dirty;
  }

  get savedVersion(): string | null {
    return this.confirmedVersion;
  }

  get isClosed(): boolean {
    return this.closed;
  }

  private emptyInputs() {
    return this.binding.exports.abi_new_inputs();
  }

  private mutate(
    req: Record<string, unknown>,
    options: PdfEditOptions | undefined,
  ): PdfMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        ...req,
        cancelId: scope.cancelId,
      };
      if (options?.expectedSourceVersion !== undefined) {
        payload["expectedSourceVersion"] = toWireUint64(
          options.expectedSourceVersion,
        );
      }
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const result = parseMutationResult(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
      );
      this.version = result.versionId;
      this.dirty = result.isDirty;
      return result;
    } finally {
      scope.dispose();
    }
  }

  pageCount(): number {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "page_count" }),
          this.emptyInputs(),
        ),
      ),
      "pdf.page_count",
    );
    return expectNumber(value, "count");
  }

  pageMeta(pageIndex: number): PdfPageMeta {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "page_meta", pageIndex }),
          this.emptyInputs(),
        ),
      ),
      "pdf.page_meta",
    );
    const rawCrop = value["cropBox"];
    return {
      pageId: expectString(value, "pageId"),
      pageIndex: expectNumber(value, "pageIndex"),
      objNum: expectNumber(value, "objNum"),
      genNum: expectNumber(value, "genNum"),
      mediaBox: parsePdfRect(value["mediaBox"]),
      cropBox:
        rawCrop === null || rawCrop === undefined
          ? null
          : parsePdfRect(rawCrop),
      inheritedRotate: expectNumber(value, "inheritedRotate"),
      explicitRotate: expectNullableNumber(value, "explicitRotate"),
      effectiveRotate: expectNumber(value, "effectiveRotate"),
    };
  }

  securityInfo(): PdfSecurityInfo {
    return parseSecurity(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "security_info" }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  rotatePage(
    pageId: bigint | string | number,
    degrees: number,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      {
        command: "rotate_page",
        pageId: toWireUint64(pageId),
        degrees,
      },
      options,
    );
  }

  rotatePageBy(
    pageId: bigint | string | number,
    deltaDegrees: number,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      {
        command: "rotate_page_by",
        pageId: toWireUint64(pageId),
        deltaDegrees,
      },
      options,
    );
  }

  reorderPages(
    pageIds: readonly (bigint | string | number)[],
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      {
        command: "reorder_pages",
        pageIds: pageIds.map(toWireUint64),
      },
      options,
    );
  }

  movePage(
    pageId: bigint | string | number,
    toIndex: number,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      { command: "move_page", pageId: toWireUint64(pageId), toIndex },
      options,
    );
  }

  deletePage(
    pageId: bigint | string | number,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      { command: "delete_page", pageId: toWireUint64(pageId) },
      options,
    );
  }

  annotations(pageId: bigint | string | number): PdfAnnotationInfo[] {
    return parseAnnotations(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({
            command: "annotations",
            pageId: toWireUint64(pageId),
          }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  addAnnotation(
    pageId: bigint | string | number,
    subtype: PdfAnnotSubtype,
    rect: PdfRect,
    contents: string,
    colorRgb?: readonly [number, number, number] | null,
    options?: PdfEditOptions,
  ): PdfAddAnnotationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        command: "add_annotation",
        pageId: toWireUint64(pageId),
        subtype,
        rect,
        contents,
        cancelId: scope.cancelId,
      };
      if (colorRgb !== undefined) payload["colorRgb"] = colorRgb;
      if (options?.expectedSourceVersion !== undefined) {
        payload["expectedSourceVersion"] = toWireUint64(
          options.expectedSourceVersion,
        );
      }
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const value = expectRecord(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
        "pdf.add_annotation",
      );
      const versionId = expectString(value, "versionId");
      const isDirty = expectBoolean(value, "isDirty");
      this.version = versionId;
      this.dirty = isDirty;
      return {
        annotId: expectNumber(value, "annotId"),
        versionId,
        isDirty,
        canUndo: expectBoolean(value, "canUndo"),
        canRedo: expectBoolean(value, "canRedo"),
      };
    } finally {
      scope.dispose();
    }
  }

  moveAnnotation(
    pageId: bigint | string | number,
    annotId: number,
    rect: PdfRect,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      {
        command: "move_annotation",
        pageId: toWireUint64(pageId),
        annotId,
        rect,
      },
      options,
    );
  }

  deleteAnnotation(
    pageId: bigint | string | number,
    annotId: number,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate(
      {
        command: "delete_annotation",
        pageId: toWireUint64(pageId),
        annotId,
      },
      options,
    );
  }

  formFields(): PdfFormFieldInfo[] {
    return parseFormFields(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "form_fields" }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  setFormField(
    name: string,
    value: string,
    options?: PdfEditOptions,
  ): PdfMutationResult {
    return this.mutate({ command: "set_form_field", name, value }, options);
  }

  applyRedactions(
    targets: readonly PdfRedactionTarget[],
    options?: PdfEditOptions,
  ): PdfRedactionReceipt {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        command: "apply_redactions",
        targets,
        cancelId: scope.cancelId,
      };
      if (options?.expectedSourceVersion !== undefined) {
        payload["expectedSourceVersion"] = toWireUint64(
          options.expectedSourceVersion,
        );
      }
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) {
        payload["budget"] = options.budget;
      }
      const value = expectRecord(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
        "pdf.apply_redactions",
      );
      const outputSlot = expectNumber(value, "outputSlot");
      const bytes = this.binding.takeOutput(outputSlot, options?.signal);
      return {
        redactionId: expectString(value, "redactionId"),
        bytes,
        verifiedZeroResidue: expectBoolean(value, "verifiedZeroResidue"),
        targetCount: expectNumber(value, "targetCount"),
      };
    } finally {
      scope.dispose();
    }
  }

  cancelPendingRedaction(redactionId: bigint | string | number): void {
    unwrapEnvelope(
      this.binding.call(
        JSON.stringify({
          command: "cancel_pending_redaction",
          redactionId: toWireUint64(redactionId),
        }),
        this.emptyInputs(),
      ),
    );
  }

  confirmRedactionReplacement(
    redactionId: bigint | string | number,
    hostReplacementOk: boolean,
    hostCleanupOk: boolean,
  ): PdfConfirmRedactionResult {
    const prevSourceVersion = this.currentSourceVersion;
    try {
      const result = parseConfirmRedactionResult(
        unwrapEnvelope(
          this.binding.call(
            JSON.stringify({
              command: "confirm_redaction_replacement",
              redactionId: toWireUint64(redactionId),
              hostReplacementOk,
              hostCleanupOk,
            }),
            this.emptyInputs(),
          ),
        ),
      );
      this.currentSourceVersion = result.sourceVersion;
      this.confirmedVersion = result.savedVersion;
      this.version = result.versionId;
      this.dirty = result.isDirty;
      return result;
    } catch (err) {
      if (hostReplacementOk) {
        try {
          const status = this.redactionStatus();
          if (status.sourceVersion !== prevSourceVersion) {
            this.currentSourceVersion = status.sourceVersion;
            this.dirty = false;
            this.confirmedVersion = null;
            this.saveStatus();
          }
        } catch {
          // Preserve the original confirm_redaction_replacement error.
        }
      }
      throw err;
    }
  }

  redactionStatus(): PdfRedactionStatus {
    const status = parseRedactionStatus(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "redaction_status" }),
          this.emptyInputs(),
        ),
      ),
      "pdf.redaction_status",
    );
    this.currentSourceVersion = status.sourceVersion;
    return status;
  }

  undo(): PdfHistoryResult {
    const obj = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "undo" }),
          this.emptyInputs(),
        ),
      ),
      "pdf.undo",
    );
    const result: PdfHistoryResult = {
      changed: expectBoolean(obj, "changed"),
      versionId: expectString(obj, "versionId"),
      isDirty: expectBoolean(obj, "isDirty"),
      canUndo: expectBoolean(obj, "canUndo"),
      canRedo: expectBoolean(obj, "canRedo"),
    };
    this.version = result.versionId;
    this.dirty = result.isDirty;
    return result;
  }

  redo(): PdfHistoryResult {
    const obj = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "redo" }),
          this.emptyInputs(),
        ),
      ),
      "pdf.redo",
    );
    const result: PdfHistoryResult = {
      changed: expectBoolean(obj, "changed"),
      versionId: expectString(obj, "versionId"),
      isDirty: expectBoolean(obj, "isDirty"),
      canUndo: expectBoolean(obj, "canUndo"),
      canRedo: expectBoolean(obj, "canRedo"),
    };
    this.version = result.versionId;
    this.dirty = result.isDirty;
    return result;
  }

  save(options?: PdfSaveOptions): PdfSaveResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const req = buildSaveCommand({
        cancelId: scope.cancelId,
        expectedSourceVersion: options?.expectedSourceVersion,
        target: options?.target,
        targetId: options?.targetId,
        trackReceipt: options?.trackReceipt,
        suffixOnly: options?.suffixOnly ?? false,
      });
      const raw = unwrapEnvelope(
        this.binding.call(JSON.stringify(req), this.emptyInputs()),
      );
      const value = expectRecord(raw, "pdf.save");
      const meta = parseSaveWireMeta(raw, "pdf.save");
      const bytes = this.binding.takeOutput(meta.outputSlot, options?.signal);
      this.dirty = meta.isDirty;
      this.confirmedVersion = meta.savedVersion;
      return {
        bytes,
        sourceVersion: meta.sourceVersion,
        versionId: meta.versionId,
        requestVersion: meta.requestVersion,
        requestSeq: meta.requestSeq,
        receiptId: meta.receiptId,
        target: meta.target,
        targetId: meta.targetId,
        contentHash: meta.contentHash,
        isDirty: meta.isDirty,
        savedVersion: meta.savedVersion,
        incrementalSuffix: expectBoolean(value, "incrementalSuffix"),
      };
    } finally {
      scope.dispose();
    }
  }

  beginSave(options?: PdfSaveOptions): PdfSaveResult {
    return this.save({
      ...options,
      target: options?.target ?? "primary",
      trackReceipt: options?.trackReceipt ?? true,
    });
  }

  confirmSave(receipt: SaveReceiptInput): ConfirmSaveResult {
    const result = parseConfirmSaveResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify(buildConfirmSaveCommand(receipt)),
          this.emptyInputs(),
        ),
      ),
      "pdf.confirm_save",
    );
    this.dirty = result.isDirty;
    this.confirmedVersion = result.savedVersion;
    return result;
  }

  cancelSave(receiptId: bigint | string | number): CancelSaveResult {
    const result = parseCancelSaveResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({
            command: "cancel_save",
            receiptId: toWireUint64(receiptId),
          }),
          this.emptyInputs(),
        ),
      ),
      "pdf.cancel_save",
    );
    this.dirty = result.isDirty;
    this.confirmedVersion = result.savedVersion;
    return result;
  }

  saveStatus(): SaveStatusResult {
    const result = parseSaveStatusResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "save_status" }),
          this.emptyInputs(),
        ),
      ),
      "pdf.save_status",
    );
    this.dirty = result.isDirty;
    this.confirmedVersion = result.savedVersion;
    this.version = result.versionId;
    return result;
  }

  close(): void {
    if (this.closed) {
      return;
    }
    this.closed = true;
    this.binding.close();
  }
}

export async function openPdf(
  bytes: Uint8Array,
  options: OpenPdfOptions,
): Promise<PdfSession> {
  return PdfSession.open(bytes, options);
}
