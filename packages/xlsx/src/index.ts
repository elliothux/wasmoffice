import {
  WasmOfficeError,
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
import {
  parseCompactionStats,
  type CompactionStats,
  type XlsxBatchOpInput,
} from "./sheet-ops.js";

export type { CompactionStats, XlsxBatchOpInput };

export type CellValue =
  | { readonly kind: "empty" }
  | { readonly kind: "number"; readonly value: number }
  | { readonly kind: "string"; readonly value: string }
  | { readonly kind: "boolean"; readonly value: boolean }
  | { readonly kind: "error"; readonly value: string };

export interface CellSnapshot {
  readonly sheetName: string;
  readonly coord: string;
  readonly value: CellValue;
  readonly formula: string | null;
  readonly locked: boolean;
}

export interface CalcStats {
  readonly evaluatedCells: number;
  readonly earlyCutoffs: number;
  readonly touchedSubscriptions: number;
  readonly aggregateAllocations: number;
  readonly spillUpdates: number;
  readonly dirtyCharts: number;
}

export interface OpenXlsxOptions {
  readonly wasm: WasmSource;
  readonly sourceId?: string;
  readonly sourceVersion?: bigint | string | number;
  readonly docId?: bigint | string | number;
  readonly calcMode?: "automatic" | "manual";
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface XlsxEditOptions {
  readonly permissions?: readonly PermissionFlag[];
  readonly budget?: BudgetInput;
  readonly signal?: AbortSignalLike;
}

export interface XlsxSaveOptions {
  readonly expectedSourceVersion?: bigint | string | number;
  readonly target?: SaveTargetKind;
  readonly targetId?: string;
  readonly trackReceipt?: boolean;
  readonly signal?: AbortSignalLike;
}

export interface XlsxMutationResult {
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface XlsxHistoryResult extends XlsxMutationResult {
  readonly changed: boolean;
}

export interface XlsxSaveResult {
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

function parseCellValue(raw: unknown): CellValue {
  const obj = expectRecord(raw, "cell.value");
  const kind = expectString(obj, "kind");
  if (kind === "empty") return { kind: "empty" };
  if (kind === "number")
    return { kind: "number", value: expectNumber(obj, "value") };
  if (kind === "string")
    return { kind: "string", value: expectString(obj, "value") };
  if (kind === "boolean") {
    return { kind: "boolean", value: expectBoolean(obj, "value") };
  }
  if (kind === "error")
    return { kind: "error", value: expectString(obj, "value") };
  throw new WasmOfficeError("Corruption", `Unknown cell value kind: '${kind}'`);
}

function parseMutationResult(raw: unknown): XlsxMutationResult {
  const obj = expectRecord(raw, "mutation result");
  return {
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export class XlsxSession {
  readonly sourceId: string;
  readonly sourceVersion: string;
  private version: string;
  private dirty = false;
  private confirmedVersion: string | null = null;
  private readonly binding: SessionBinding;
  private closed = false;

  private constructor(
    binding: SessionBinding,
    meta: { sourceId: string; sourceVersion: string; versionId: string },
  ) {
    this.binding = binding;
    this.sourceId = meta.sourceId;
    this.sourceVersion = meta.sourceVersion;
    this.version = meta.versionId;
  }

  static async open(
    bytes: Uint8Array,
    options: OpenXlsxOptions,
  ): Promise<XlsxSession> {
    const binding = await createArtifactSession(
      "xlsx",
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
      if (options.calcMode !== undefined) req["calcMode"] = options.calcMode;
      if (options.permissions !== undefined) {
        req["permissions"] = options.permissions;
      }
      if (options.budget !== undefined) req["budget"] = options.budget;
      const value = expectRecord(
        unwrapEnvelope(binding.call(JSON.stringify(req), inputs)),
        "xlsx.open",
      );
      return new XlsxSession(binding, {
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

  private mutateCell(
    req: Record<string, unknown>,
    options: XlsxEditOptions | undefined,
  ): XlsxMutationResult {
    const scope = this.binding.createCancelScope(options?.signal);
    try {
      const payload: Record<string, unknown> = {
        ...req,
        cancelId: scope.cancelId,
      };
      if (options?.permissions !== undefined) {
        payload["permissions"] = options.permissions;
      }
      if (options?.budget !== undefined) {
        payload["budget"] = options.budget;
      }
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

  sheetCount(): number {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "sheet_count" }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.sheet_count",
    );
    return expectNumber(value, "count");
  }

  sheetNames(): string[] {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "sheet_names" }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.sheet_names",
    );
    return expectStringArray(value, "names");
  }

  getCell(sheetName: string, coord: string): CellSnapshot {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "get_cell", sheetName, coord }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.get_cell",
    );
    return {
      sheetName: expectString(value, "sheetName"),
      coord: expectString(value, "coord"),
      value: parseCellValue(value["value"]),
      formula: expectNullableString(value, "formula"),
      locked: expectBoolean(value, "locked"),
    };
  }

  setCellNumber(
    sheetName: string,
    coord: string,
    value: number,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "set_cell_number", sheetName, coord, value },
      options,
    );
  }

  setCellString(
    sheetName: string,
    coord: string,
    value: string,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "set_cell_string", sheetName, coord, value },
      options,
    );
  }

  setCellFormula(
    sheetName: string,
    coord: string,
    formula: string,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "set_cell_formula", sheetName, coord, formula },
      options,
    );
  }

  addSheet(name: string, options?: XlsxEditOptions): XlsxMutationResult {
    return this.mutateCell({ command: "add_sheet", name }, options);
  }

  renameSheet(
    oldName: string,
    newName: string,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "rename_sheet", oldName, newName },
      options,
    );
  }

  copySheet(
    sourceName: string,
    newName: string,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "copy_sheet", sourceName, newName },
      options,
    );
  }

  deleteSheet(name: string, options?: XlsxEditOptions): XlsxMutationResult {
    return this.mutateCell({ command: "delete_sheet", name }, options);
  }

  moveSheet(
    fromIndex: number,
    toIndex: number,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "move_sheet", fromIndex, toIndex },
      options,
    );
  }

  copyRange(
    srcSheet: string,
    srcRange: string,
    dstSheet: string,
    dstTopLeft: string,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "copy_range", srcSheet, srcRange, dstSheet, dstTopLeft },
      options,
    );
  }

  applyBatch(
    sheetName: string,
    ops: readonly XlsxBatchOpInput[],
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell({ command: "apply_batch", sheetName, ops }, options);
  }

  insertRows(
    sheetName: string,
    at: number,
    count: number,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "insert_rows", sheetName, at, count },
      options,
    );
  }

  deleteRows(
    sheetName: string,
    at: number,
    count: number,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "delete_rows", sheetName, at, count },
      options,
    );
  }

  insertCols(
    sheetName: string,
    at: number,
    count: number,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "insert_cols", sheetName, at, count },
      options,
    );
  }

  deleteCols(
    sheetName: string,
    at: number,
    count: number,
    options?: XlsxEditOptions,
  ): XlsxMutationResult {
    return this.mutateCell(
      { command: "delete_cols", sheetName, at, count },
      options,
    );
  }

  setCalcMode(calcMode: "automatic" | "manual"): "automatic" | "manual" {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "set_calc_mode", calcMode }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.set_calc_mode",
    );
    const out = expectString(value, "calcMode");
    if (out !== "automatic" && out !== "manual") {
      throw new WasmOfficeError("Corruption", `Invalid calcMode: '${out}'`);
    }
    return out;
  }

  compactStorage(): CompactionStats {
    return parseCompactionStats(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "compact_storage" }),
          this.emptyInputs(),
        ),
      ),
    );
  }

  recalculate(): CalcStats {
    const value = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "recalculate" }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.recalculate",
    );
    return {
      evaluatedCells: expectNumber(value, "evaluatedCells"),
      earlyCutoffs: expectNumber(value, "earlyCutoffs"),
      touchedSubscriptions: expectNumber(value, "touchedSubscriptions"),
      aggregateAllocations: expectNumber(value, "aggregateAllocations"),
      spillUpdates: expectNumber(value, "spillUpdates"),
      dirtyCharts: expectNumber(value, "dirtyCharts"),
    };
  }

  undo(): XlsxHistoryResult {
    const obj = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "undo" }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.undo",
    );
    const result: XlsxHistoryResult = {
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

  redo(): XlsxHistoryResult {
    const obj = expectRecord(
      unwrapEnvelope(
        this.binding.call(
          JSON.stringify({ command: "redo" }),
          this.emptyInputs(),
        ),
      ),
      "xlsx.redo",
    );
    const result: XlsxHistoryResult = {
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

  save(options?: XlsxSaveOptions): XlsxSaveResult {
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
        "xlsx.save",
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

  beginSave(options?: XlsxSaveOptions): XlsxSaveResult {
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
      "xlsx.confirm_save",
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
      "xlsx.cancel_save",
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
      "xlsx.save_status",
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

export async function openXlsx(
  bytes: Uint8Array,
  options: OpenXlsxOptions,
): Promise<XlsxSession> {
  return XlsxSession.open(bytes, options);
}
