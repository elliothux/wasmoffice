import {
  WasmOfficeError,
  expectBoolean,
  expectNullableString,
  expectNumber,
  expectRecord,
  expectString,
  expectStringArray,
  toWireUint64,
  type AbortSignalLike,
  type BudgetInput,
  type PermissionFlag,
  type SaveTargetKind,
} from "@wasmoffice/wasm";

export interface DocxProtectionInfo {
  readonly signed: boolean;
  readonly documentProtected: boolean;
  readonly isProtected: boolean;
  readonly editRestriction: string | null;
  readonly reason: string | null;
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

export function parseProtection(raw: unknown): DocxProtectionInfo {
  const obj = expectRecord(raw, "protection");
  return {
    signed: expectBoolean(obj, "signed"),
    documentProtected: expectBoolean(obj, "documentProtected"),
    isProtected: expectBoolean(obj, "isProtected"),
    editRestriction: expectNullableString(obj, "editRestriction"),
    reason: expectNullableString(obj, "reason"),
  };
}

export function parseHistoryResult(raw: unknown): DocxHistoryResult {
  const obj = expectRecord(raw, "history result");
  return {
    changed: expectBoolean(obj, "changed"),
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export interface DocxTableCellInfo {
  readonly gridSpan: number;
  readonly vMerge: "none" | "restart" | "continue";
  readonly paragraphIds: string[];
  readonly text: string;
}

export interface DocxTableRowInfo {
  readonly isHeader: boolean;
  readonly cells: DocxTableCellInfo[];
}

export interface DocxTableInfo {
  readonly tableId: string;
  readonly rowCount: number;
  readonly colCount: number;
  readonly hasHeader: boolean;
  readonly gridColsTwips: number[];
  readonly rows: DocxTableRowInfo[];
}

export interface DocxCommentInfo {
  readonly id: string;
  readonly author: string;
  readonly text: string;
  readonly date: string;
}

export interface DocxRevisionInfo {
  readonly id: string;
  readonly kind: "insertion" | "deletion";
  readonly paragraphId: string;
  readonly author: string;
  readonly date: string;
  readonly text: string;
}

export interface DocxRunFormatPatch {
  readonly bold?: boolean | null;
  readonly italic?: boolean | null;
  readonly colorHex?: string | null;
}

export interface DocxCreatedCommentResult {
  readonly commentId: string;
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface DocxCreatedBookmarkResult {
  readonly bookmarkId: string;
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export function parseTables(raw: unknown): DocxTableInfo[] {
  const obj = expectRecord(raw, "docx.tables");
  const list = obj["tables"];
  if (!Array.isArray(list)) {
    throw new WasmOfficeError("Corruption", "Expected array field 'tables'");
  }
  return list.map((t) => {
    const tbl = expectRecord(t, "table");
    const rawWidths = tbl["gridColsTwips"];
    if (!Array.isArray(rawWidths)) {
      throw new WasmOfficeError(
        "Corruption",
        "Expected array field 'gridColsTwips'",
      );
    }
    const gridColsTwips = rawWidths.map((w) => {
      if (typeof w !== "number" || !Number.isFinite(w)) {
        throw new WasmOfficeError(
          "Corruption",
          "Expected finite number in 'gridColsTwips'",
        );
      }
      return w;
    });
    const rawRows = tbl["rows"];
    if (!Array.isArray(rawRows)) {
      throw new WasmOfficeError("Corruption", "Expected array field 'rows'");
    }
    const rows: DocxTableRowInfo[] = rawRows.map((r) => {
      const row = expectRecord(r, "table row");
      const rawCells = row["cells"];
      if (!Array.isArray(rawCells)) {
        throw new WasmOfficeError("Corruption", "Expected array field 'cells'");
      }
      const cells: DocxTableCellInfo[] = rawCells.map((c) => {
        const cell = expectRecord(c, "table cell");
        const vm = expectString(cell, "vMerge");
        if (vm !== "none" && vm !== "restart" && vm !== "continue") {
          throw new WasmOfficeError(
            "Corruption",
            `Unknown table vMerge value: '${vm}'`,
          );
        }
        return {
          gridSpan: expectNumber(cell, "gridSpan"),
          vMerge: vm,
          paragraphIds: expectStringArray(cell, "paragraphIds"),
          text: expectString(cell, "text"),
        };
      });
      return {
        isHeader: expectBoolean(row, "isHeader"),
        cells,
      };
    });
    return {
      tableId: expectString(tbl, "tableId"),
      rowCount: expectNumber(tbl, "rowCount"),
      colCount: expectNumber(tbl, "colCount"),
      hasHeader: expectBoolean(tbl, "hasHeader"),
      gridColsTwips,
      rows,
    };
  });
}

export function parseComments(raw: unknown): DocxCommentInfo[] {
  const obj = expectRecord(raw, "docx.comments");
  const list = obj["comments"];
  if (!Array.isArray(list)) {
    throw new WasmOfficeError("Corruption", "Expected array field 'comments'");
  }
  return list.map((c) => {
    const item = expectRecord(c, "comment");
    return {
      id: expectString(item, "id"),
      author: expectString(item, "author"),
      text: expectString(item, "text"),
      date: expectString(item, "date"),
    };
  });
}

export function parseRevisions(raw: unknown): DocxRevisionInfo[] {
  const obj = expectRecord(raw, "docx.revisions");
  const list = obj["revisions"];
  if (!Array.isArray(list)) {
    throw new WasmOfficeError("Corruption", "Expected array field 'revisions'");
  }
  return list.map((r) => {
    const item = expectRecord(r, "revision");
    const kind = expectString(item, "kind");
    if (kind !== "insertion" && kind !== "deletion") {
      throw new WasmOfficeError(
        "Corruption",
        `Unknown revision kind: '${kind}'`,
      );
    }
    return {
      id: expectString(item, "id"),
      kind,
      paragraphId: expectString(item, "paragraphId"),
      author: expectString(item, "author"),
      date: expectString(item, "date"),
      text: expectString(item, "text"),
    };
  });
}

export function toNodeIdWire(id: bigint | string | number): string {
  return toWireUint64(id);
}
