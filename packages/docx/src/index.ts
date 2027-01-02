import {
  buildConfirmSaveCommand,
  buildSaveCommand,
  createArtifactSession,
  expectBoolean,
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
  type SessionBinding,
  type WasmSource,
} from "@wasmoffice/wasm";
import {
  parseComments,
  parseHistoryResult,
  parseProtection,
  parseRevisions,
  parseTables,
  toNodeIdWire,
  type DocxCommentInfo,
  type DocxCreatedBookmarkResult,
  type DocxCreatedCommentResult,
  type DocxEditOptions,
  type DocxHistoryResult,
  type DocxMutationResult,
  type DocxProtectionInfo,
  type DocxRevisionInfo,
  type DocxRunFormatPatch,
  type DocxSaveOptions,
  type DocxSaveResult,
  type DocxTableCellInfo,
  type DocxTableInfo,
  type DocxTableRowInfo,
} from "./operations.js";

export type {
  DocxCommentInfo,
  DocxCreatedBookmarkResult,
  DocxCreatedCommentResult,
  DocxEditOptions,
  DocxHistoryResult,
  DocxMutationResult,
  DocxProtectionInfo,
  DocxRevisionInfo,
  DocxRunFormatPatch,
  DocxSaveOptions,
  DocxSaveResult,
  DocxTableCellInfo,
  DocxTableInfo,
  DocxTableRowInfo,
};

export interface OpenDocxOptions {
  readonly wasm: WasmSource;
  readonly sourceId?: string;
  readonly sourceVersion?: bigint | string | number;
  readonly docId?: bigint | string | number;
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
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

  private mutateDocx(
    req: Record<string, unknown>,
    options: DocxEditOptions | undefined,
  ): DocxMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        ...req,
        cancelId: scope.cancelId,
      };
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) payload["budget"] = options.budget;
      const value = expectRecord(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(payload), this.emptyInputs()),
        ),
        `docx.${String(req["command"])}`,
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

  replaceParagraphText(
    paragraphId: bigint | string | number,
    text: string,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "replace_paragraph_text",
        paragraphId: toNodeIdWire(paragraphId),
        text,
      },
      options,
    );
  }

  replaceCrossParagraphText(
    startParagraphId: bigint | string | number,
    startOffset: number,
    endParagraphId: bigint | string | number,
    endOffset: number,
    replacement: string,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "replace_cross_paragraph_text",
        startParagraphId: toNodeIdWire(startParagraphId),
        startOffset,
        endParagraphId: toNodeIdWire(endParagraphId),
        endOffset,
        replacement,
      },
      options,
    );
  }

  setParagraphStyle(
    paragraphId: bigint | string | number,
    styleId: string | null,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "set_paragraph_style",
        paragraphId: toNodeIdWire(paragraphId),
        styleId,
      },
      options,
    );
  }

  setParagraphList(
    paragraphId: bigint | string | number,
    numId: number | null,
    ilvl: number | null,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "set_paragraph_list",
        paragraphId: toNodeIdWire(paragraphId),
        numId,
        ilvl,
      },
      options,
    );
  }

  setRunFormat(
    paragraphId: bigint | string | number,
    startOffset: number,
    endOffset: number,
    patch: DocxRunFormatPatch,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    const req: Record<string, unknown> = {
      command: "set_run_format",
      paragraphId: toNodeIdWire(paragraphId),
      startOffset,
      endOffset,
    };
    if (patch.bold !== undefined) req["bold"] = patch.bold;
    if (patch.italic !== undefined) req["italic"] = patch.italic;
    if (patch.colorHex !== undefined) req["colorHex"] = patch.colorHex;
    return this.mutateDocx(req, options);
  }

  tables(): DocxTableInfo[] {
    return parseTables(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "tables" }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  insertTableRow(
    tableId: bigint | string | number,
    rowIndex: number,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "insert_table_row",
        tableId: toNodeIdWire(tableId),
        rowIndex,
      },
      options,
    );
  }

  deleteTableRow(
    tableId: bigint | string | number,
    rowIndex: number,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "delete_table_row",
        tableId: toNodeIdWire(tableId),
        rowIndex,
      },
      options,
    );
  }

  insertTableCol(
    tableId: bigint | string | number,
    colIndex: number,
    widthTwips?: number,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    const req: Record<string, unknown> = {
      command: "insert_table_col",
      tableId: toNodeIdWire(tableId),
      colIndex,
    };
    if (widthTwips !== undefined) req["widthTwips"] = widthTwips;
    return this.mutateDocx(req, options);
  }

  deleteTableCol(
    tableId: bigint | string | number,
    colIndex: number,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx(
      {
        command: "delete_table_col",
        tableId: toNodeIdWire(tableId),
        colIndex,
      },
      options,
    );
  }

  comments(): DocxCommentInfo[] {
    return parseComments(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "comments" }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  addComment(
    paragraphId: bigint | string | number,
    startOffset: number,
    endOffset: number,
    author: string,
    text: string,
    date?: string,
    options?: DocxEditOptions,
  ): DocxCreatedCommentResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const req: Record<string, unknown> = {
        command: "add_comment",
        paragraphId: toNodeIdWire(paragraphId),
        startOffset,
        endOffset,
        author,
        text,
        cancelId: scope.cancelId,
      };
      if (date !== undefined) req["date"] = date;
      if (options?.permissions !== undefined) {
        req["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) req["budget"] = options.budget;
      const value = expectRecord(
        unwrapEnvelope(
          this.binding.call(JSON.stringify(req), this.emptyInputs()),
        ),
        "docx.add_comment",
      );
      const versionId = expectString(value, "versionId");
      const isDirty = expectBoolean(value, "isDirty");
      this.version = versionId;
      this.dirty = isDirty;
      return {
        commentId: expectString(value, "commentId"),
        versionId,
        isDirty,
        canUndo: expectBoolean(value, "canUndo"),
        canRedo: expectBoolean(value, "canRedo"),
      };
    } finally {
      scope.dispose();
    }
  }

  deleteComment(
    commentId: string,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx({ command: "delete_comment", commentId }, options);
  }

  addBookmark(
    paragraphId: bigint | string | number,
    startOffset: number,
    endOffset: number,
    name: string,
    options?: DocxEditOptions,
  ): DocxCreatedBookmarkResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const req: Record<string, unknown> = {
        command: "add_bookmark",
        paragraphId: toNodeIdWire(paragraphId),
        startOffset,
        endOffset,
        name,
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
        "docx.add_bookmark",
      );
      const versionId = expectString(value, "versionId");
      const isDirty = expectBoolean(value, "isDirty");
      this.version = versionId;
      this.dirty = isDirty;
      return {
        bookmarkId: expectString(value, "bookmarkId"),
        versionId,
        isDirty,
        canUndo: expectBoolean(value, "canUndo"),
        canRedo: expectBoolean(value, "canRedo"),
      };
    } finally {
      scope.dispose();
    }
  }

  revisions(): DocxRevisionInfo[] {
    return parseRevisions(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "revisions" }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  acceptRevision(
    revisionId: string,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx({ command: "accept_revision", revisionId }, options);
  }

  rejectRevision(
    revisionId: string,
    options?: DocxEditOptions,
  ): DocxMutationResult {
    return this.mutateDocx({ command: "reject_revision", revisionId }, options);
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
