import {
  buildConfirmSaveCommand,
  buildSaveCommand,
  createArtifactSession,
  expectBoolean,
  expectNullableNumber,
  expectNullableString,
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
  type SaveTargetKind,
  type SessionBinding,
  type WasmSource,
} from "@wasmoffice/wasm";

export interface PdfLimitsInput {
  readonly maxObjects?: number;
  readonly maxTreeDepth?: number;
  readonly maxStreamBytes?: number;
  readonly maxHeaderScan?: number;
  readonly maxXrefSections?: number;
  readonly maxObjstmObjects?: number;
}

export interface PdfRect {
  readonly llx: number;
  readonly lly: number;
  readonly urx: number;
  readonly ury: number;
}

export interface PdfSecurityInfo {
  readonly isEncrypted: boolean;
  readonly encryptionDetail: string | null;
  readonly hasSignatures: boolean;
  readonly signatureCount: number;
  readonly docMdpPerm: number | null;
  readonly canModifyPages: boolean;
}

export interface PdfPageMeta {
  readonly pageId: string;
  readonly pageIndex: number;
  readonly objNum: number;
  readonly genNum: number;
  readonly mediaBox: PdfRect;
  readonly cropBox: PdfRect | null;
  readonly inheritedRotate: number;
  readonly explicitRotate: number | null;
  readonly effectiveRotate: number;
}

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

export interface PdfEditOptions {
  readonly expectedSourceVersion?: bigint | string | number;
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface PdfSaveOptions {
  readonly expectedSourceVersion?: bigint | string | number;
  readonly suffixOnly?: boolean;
  readonly target?: SaveTargetKind;
  readonly targetId?: string;
  readonly trackReceipt?: boolean;
  readonly signal?: AbortSignalLike;
}

export interface PdfMutationResult {
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface PdfHistoryResult extends PdfMutationResult {
  readonly changed: boolean;
}

export interface PdfSaveResult {
  readonly bytes: Uint8Array;
  readonly sourceVersion: string;
  readonly versionId: string;
  readonly requestVersion: string;
  readonly requestSeq: string;
  readonly receiptId: string;
  readonly target: SaveTargetKind;
  readonly targetId: string;
  readonly contentHash: string;
  readonly isDirty: boolean;
  readonly savedVersion: string | null;
  readonly incrementalSuffix: boolean;
}

function parseRect(raw: unknown): PdfRect {
  const obj = expectRecord(raw, "rect");
  return {
    llx: expectNumber(obj, "llx"),
    lly: expectNumber(obj, "lly"),
    urx: expectNumber(obj, "urx"),
    ury: expectNumber(obj, "ury"),
  };
}

function parseSecurity(raw: unknown): PdfSecurityInfo {
  const obj = expectRecord(raw, "security");
  return {
    isEncrypted: expectBoolean(obj, "isEncrypted"),
    encryptionDetail: expectNullableString(obj, "encryptionDetail"),
    hasSignatures: expectBoolean(obj, "hasSignatures"),
    signatureCount: expectNumber(obj, "signatureCount"),
    docMdpPerm: expectNullableNumber(obj, "docMdpPerm"),
    canModifyPages: expectBoolean(obj, "canModifyPages"),
  };
}

function parseMutationResult(raw: unknown): PdfMutationResult {
  const obj = expectRecord(raw, "mutation result");
  return {
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export class PdfSession {
  readonly docId: string;
  readonly sourceId: string;
  readonly sourceVersion: string;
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
    this.sourceVersion = meta.sourceVersion;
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
      mediaBox: parseRect(value["mediaBox"]),
      cropBox:
        rawCrop === null || rawCrop === undefined ? null : parseRect(rawCrop),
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
