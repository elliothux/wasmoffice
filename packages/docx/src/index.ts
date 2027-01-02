import {
  buildConfirmSaveCommand,
  buildSaveCommand,
  createArtifactSession,
  expectBoolean,
  expectNullableString,
  expectNumber,
  expectRecord,
  expectString,
  expectStringArray,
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

export interface DocxProtectionInfo {
  readonly signed: boolean;
  readonly documentProtected: boolean;
  readonly isProtected: boolean;
  readonly editRestriction: string | null;
  readonly reason: string | null;
}

export interface OpenDocxOptions {
  readonly wasm: WasmSource;
  readonly sourceId?: string;
  readonly sourceVersion?: bigint | string | number;
  readonly docId?: bigint | string | number;
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface DocxEditOptions {
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface DocxSaveOptions {
  readonly expectedSourceVersion?: bigint | string | number;
  readonly target?: SaveTargetKind;
  readonly targetId?: string;
  readonly trackReceipt?: boolean;
  readonly signal?: AbortSignalLike;
}

export interface DocxMutationResult {
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface DocxHistoryResult extends DocxMutationResult {
  readonly changed: boolean;
}

export interface DocxSaveResult {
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
}

function parseProtection(raw: unknown): DocxProtectionInfo {
  const obj = expectRecord(raw, "protection");
  return {
    signed: expectBoolean(obj, "signed"),
    documentProtected: expectBoolean(obj, "documentProtected"),
    isProtected: expectBoolean(obj, "isProtected"),
    editRestriction: expectNullableString(obj, "editRestriction"),
    reason: expectNullableString(obj, "reason"),
  };
}

function parseHistoryResult(raw: unknown): DocxHistoryResult {
  const obj = expectRecord(raw, "history result");
  return {
    changed: expectBoolean(obj, "changed"),
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export class DocxSession {
  readonly docId: string;
  readonly sourceId: string;
  readonly sourceVersion: string;
  readonly mainPart: string;
  readonly protection: DocxProtectionInfo;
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
      mainPart: string;
      protection: DocxProtectionInfo;
    },
  ) {
    this.binding = binding;
    this.docId = meta.docId;
    this.sourceId = meta.sourceId;
    this.sourceVersion = meta.sourceVersion;
    this.version = meta.versionId;
    this.mainPart = meta.mainPart;
    this.protection = meta.protection;
  }

  static async open(
    bytes: Uint8Array,
    options: OpenDocxOptions,
  ): Promise<DocxSession> {
    const binding = await createArtifactSession(
      "docx",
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
      const value = expectRecord(
        unwrapEnvelope(binding.call(JSON.stringify(req), inputs)),
        "docx.open",
      );
      return new DocxSession(binding, {
        docId: expectString(value, "docId"),
        sourceId: expectString(value, "sourceId"),
        sourceVersion: expectString(value, "sourceVersion"),
        versionId: expectString(value, "versionId"),
        mainPart: expectString(value, "mainPart"),
        protection: parseProtection(value["protection"]),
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

  paragraphCount(): number {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "paragraph_count" }),
          this.emptyInputs(),
        ),
      ),
      "docx.paragraph_count",
    );
    return expectNumber(value, "count");
  }

  paragraphIds(): string[] {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "paragraph_ids" }),
          this.emptyInputs(),
        ),
      ),
      "docx.paragraph_ids",
    );
    return expectStringArray(value, "ids");
  }

  paragraphText(paragraphId: bigint | string | number): string {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({
            command: "paragraph_text",
            paragraphId: toWireUint64(paragraphId),
          }),
          this.emptyInputs(),
        ),
      ),
      "docx.paragraph_text",
    );
    return expectString(value, "text");
  }

  replaceParagraphText(
    paragraphId: bigint | string | number,
    text: string,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const req: Record<string, unknown> = {
        command: "replace_paragraph_text",
        paragraphId: toWireUint64(paragraphId),
        text,
        cancelId: scope.cancelId,
      };
      if (options?.permissions !== undefined) {
        req["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) req["budget"] = options.budget;
      const value = expectRecord(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(req), this.emptyInputs()),
        ),
        "docx.replace_paragraph_text",
      );
      const versionId = expectString(value, "versionId");
      const isDirty = expectBoolean(value, "isDirty");
      this.version = versionId;
      this.dirty = isDirty;
      return {
        versionId,
        isDirty,
        canUndo: expectBoolean(value, "canUndo"),
        canRedo: expectBoolean(value, "canRedo"),
      };
    } finally {
      scope.dispose();
    }
  }

  undo(): DocxHistoryResult {
    const result = parseHistoryResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "undo" }),
          this.emptyInputs(),
        ),
      ),
    );
    this.version = result.versionId;
    this.dirty = result.isDirty;
    return result;
  }

  redo(): DocxHistoryResult {
    const result = parseHistoryResult(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "redo" }),
          this.emptyInputs(),
        ),
      ),
    );
    this.version = result.versionId;
    this.dirty = result.isDirty;
    return result;
  }

  save(options?: DocxSaveOptions): DocxSaveResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const req = buildSaveCommand({
        cancelId: scope.cancelId,
        expectedSourceVersion: options?.expectedSourceVersion,
        target: options?.target,
        targetId: options?.targetId,
        trackReceipt: options?.trackReceipt,
      });
      const meta = parseSaveWireMeta(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(req), this.emptyInputs()),
        ),
        "docx.save",
      );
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
      };
    } finally {
      scope.dispose();
    }
  }

  beginSave(options?: DocxSaveOptions): DocxSaveResult {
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
      "docx.confirm_save",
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
      "docx.cancel_save",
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
      "docx.save_status",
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

export async function openDocx(
  bytes: Uint8Array,
  options: OpenDocxOptions,
): Promise<DocxSession> {
  return DocxSession.open(bytes, options);
}
