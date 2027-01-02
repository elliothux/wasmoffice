import {
  WasmOfficeError,
  expectBoolean,
  expectNullableNumber,
  expectNullableString,
  expectNumber,
  expectRecord,
  expectString,
  expectStringArray,
  type AbortSignalLike,
  type BudgetInput,
  type PermissionFlag,
  type SaveTargetKind,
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

export function parsePdfRect(raw: unknown): PdfRect {
  const obj = expectRecord(raw, "rect");
  return {
    llx: expectNumber(obj, "llx"),
    lly: expectNumber(obj, "lly"),
    urx: expectNumber(obj, "urx"),
    ury: expectNumber(obj, "ury"),
  };
}

export function parseSecurity(raw: unknown): PdfSecurityInfo {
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

export function parseMutationResult(raw: unknown): PdfMutationResult {
  const obj = expectRecord(raw, "mutation result");
  return {
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export type PdfAnnotSubtype = "Text" | "FreeText" | "Square" | "Highlight";

export interface PdfAnnotationRect {
  readonly llx: number;
  readonly lly: number;
  readonly urx: number;
  readonly ury: number;
}

export interface PdfAnnotationInfo {
  readonly id: number;
  readonly pageId: string;
  readonly subtype: PdfAnnotSubtype;
  readonly rect: PdfAnnotationRect;
  readonly visualRect: PdfAnnotationRect;
  readonly contents: string;
  readonly colorRgb: readonly [number, number, number];
}

export interface PdfFormFieldInfo {
  readonly name: string;
  readonly fieldType: string;
  readonly value: string;
  readonly defaultValue: string | null;
  readonly options: string[];
  readonly rect: PdfAnnotationRect | null;
  readonly pageIndex: number | null;
  readonly onStateName: string | null;
  readonly readOnly: boolean;
  readonly required: boolean;
  readonly isRadio: boolean;
  readonly isPushbutton: boolean;
}

export type PdfRedactionTarget =
  | {
      readonly kind: "textMarker";
      readonly pageIndex: number;
      readonly secretText: string;
      readonly rect?: PdfAnnotationRect | null;
    }
  | {
      readonly kind: "imageRegion";
      readonly pageIndex: number;
      readonly imageName: string;
      readonly rect?: PdfAnnotationRect | null;
    };

export interface PdfAddAnnotationResult {
  readonly annotId: number;
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface PdfRedactionReceipt {
  readonly redactionId: string;
  readonly bytes: Uint8Array;
  readonly verifiedZeroResidue: boolean;
  readonly targetCount: number;
}

export interface PdfRedactionStatus {
  readonly pendingRedactionId: string | null;
  readonly redactionCleanupFailed: boolean;
  readonly lastRedactionError: string | null;
  readonly sourceVersion: string;
}

export interface PdfConfirmRedactionResult extends PdfRedactionStatus {
  readonly confirmed: boolean;
  readonly sourceVersion: string;
  readonly savedVersion: string | null;
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

function parseRect(raw: unknown, label: string): PdfAnnotationRect {
  const obj = expectRecord(raw, label);
  return {
    llx: expectNumber(obj, "llx"),
    lly: expectNumber(obj, "lly"),
    urx: expectNumber(obj, "urx"),
    ury: expectNumber(obj, "ury"),
  };
}

function parseRgb(raw: unknown): readonly [number, number, number] {
  if (!Array.isArray(raw) || raw.length !== 3) {
    throw new WasmOfficeError("Corruption", "Expected 3-element colorRgb");
  }
  const r = raw[0];
  const g = raw[1];
  const b = raw[2];
  if (typeof r !== "number" || typeof g !== "number" || typeof b !== "number") {
    throw new WasmOfficeError("Corruption", "colorRgb entries must be numbers");
  }
  return [r, g, b];
}

export function parseAnnotations(raw: unknown): PdfAnnotationInfo[] {
  const obj = expectRecord(raw, "pdf.annotations");
  const list = obj["annotations"];
  if (!Array.isArray(list)) {
    throw new WasmOfficeError(
      "Corruption",
      "Expected array field 'annotations'",
    );
  }
  return list.map((item) => {
    const a = expectRecord(item, "annotation");
    const subtype = expectString(a, "subtype");
    if (
      subtype !== "Text" &&
      subtype !== "FreeText" &&
      subtype !== "Square" &&
      subtype !== "Highlight"
    ) {
      throw new WasmOfficeError(
        "Corruption",
        `Unknown PDF annotation subtype: '${subtype}'`,
      );
    }
    return {
      id: expectNumber(a, "id"),
      pageId: expectString(a, "pageId"),
      subtype,
      rect: parseRect(a["rect"], "annotation.rect"),
      visualRect: parseRect(a["visualRect"], "annotation.visualRect"),
      contents: expectString(a, "contents"),
      colorRgb: parseRgb(a["colorRgb"]),
    };
  });
}

export function parseFormFields(raw: unknown): PdfFormFieldInfo[] {
  const obj = expectRecord(raw, "pdf.form_fields");
  const list = obj["fields"];
  if (!Array.isArray(list)) {
    throw new WasmOfficeError("Corruption", "Expected array field 'fields'");
  }
  return list.map((item) => {
    const f = expectRecord(item, "formField");
    const rawRect = f["rect"];
    return {
      name: expectString(f, "name"),
      fieldType: expectString(f, "fieldType"),
      value: expectString(f, "value"),
      defaultValue: expectNullableString(f, "defaultValue"),
      options: expectStringArray(f, "options"),
      rect:
        rawRect === null || rawRect === undefined
          ? null
          : parseRect(rawRect, "formField.rect"),
      pageIndex: expectNullableNumber(f, "pageIndex"),
      onStateName: expectNullableString(f, "onStateName"),
      readOnly: expectBoolean(f, "readOnly"),
      required: expectBoolean(f, "required"),
      isRadio: expectBoolean(f, "isRadio"),
      isPushbutton: expectBoolean(f, "isPushbutton"),
    };
  });
}

export function parseRedactionStatus(
  raw: unknown,
  label: string,
): PdfRedactionStatus {
  const obj = expectRecord(raw, label);
  return {
    pendingRedactionId: expectNullableString(obj, "pendingRedactionId"),
    redactionCleanupFailed: expectBoolean(obj, "redactionCleanupFailed"),
    lastRedactionError: expectNullableString(obj, "lastRedactionError"),
    sourceVersion: expectString(obj, "sourceVersion"),
  };
}

export function parseConfirmRedactionResult(
  raw: unknown,
): PdfConfirmRedactionResult {
  const obj = expectRecord(raw, "pdf.confirm_redaction_replacement");
  return {
    confirmed: expectBoolean(obj, "confirmed"),
    sourceVersion: expectString(obj, "sourceVersion"),
    savedVersion: expectNullableString(obj, "savedVersion"),
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
    pendingRedactionId: expectNullableString(obj, "pendingRedactionId"),
    redactionCleanupFailed: expectBoolean(obj, "redactionCleanupFailed"),
    lastRedactionError: expectNullableString(obj, "lastRedactionError"),
  };
}
