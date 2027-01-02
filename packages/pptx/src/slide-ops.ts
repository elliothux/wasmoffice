import {
  WasmOfficeError,
  expectBoolean,
  expectNumber,
  expectRecord,
  expectString,
} from "@wasmoffice/wasm";

export interface PptxPictureStyle {
  readonly cropL: number;
  readonly cropT: number;
  readonly cropR: number;
  readonly cropB: number;
  readonly opacityPct: number;
}

export interface PptxPictureStylePatch {
  readonly cropL?: number | null;
  readonly cropT?: number | null;
  readonly cropR?: number | null;
  readonly cropB?: number | null;
  readonly opacityPct?: number | null;
}

export interface PptxTableInfo {
  readonly rowCount: number;
  readonly colCount: number;
  readonly rows: string[][][];
}

export interface PptxSlideMutationResult {
  readonly slideId: string;
  readonly slideCount: number;
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export interface PptxDeleteSlideResult {
  readonly slideCount: number;
  readonly versionId: string;
  readonly isDirty: boolean;
  readonly canUndo: boolean;
  readonly canRedo: boolean;
}

export function parsePictureStyle(raw: unknown): PptxPictureStyle | null {
  if (raw === null || raw === undefined) {
    return null;
  }
  const obj = expectRecord(raw, "shape.pictureStyle");
  return {
    cropL: expectNumber(obj, "cropL"),
    cropT: expectNumber(obj, "cropT"),
    cropR: expectNumber(obj, "cropR"),
    cropB: expectNumber(obj, "cropB"),
    opacityPct: expectNumber(obj, "opacityPct"),
  };
}

export function parsePptxTable(raw: unknown): PptxTableInfo | null {
  if (raw === null || raw === undefined) {
    return null;
  }
  const obj = expectRecord(raw, "shape.table");
  const rawRows = obj["rows"];
  if (!Array.isArray(rawRows)) {
    throw new WasmOfficeError("Corruption", "Expected array field 'rows'");
  }
  const rows: string[][][] = rawRows.map((rawRow) => {
    if (!Array.isArray(rawRow)) {
      throw new WasmOfficeError("Corruption", "Expected table row array");
    }
    return rawRow.map((rawCell) => {
      if (!Array.isArray(rawCell)) {
        throw new WasmOfficeError(
          "Corruption",
          "Expected table cell paragraphs array",
        );
      }
      return rawCell.map((p) => {
        if (typeof p !== "string") {
          throw new WasmOfficeError(
            "Corruption",
            "Expected string paragraph in table cell",
          );
        }
        return p;
      });
    });
  });
  return {
    rowCount: expectNumber(obj, "rowCount"),
    colCount: expectNumber(obj, "colCount"),
    rows,
  };
}

export function parseSlideMutationResult(
  raw: unknown,
  label: string,
): PptxSlideMutationResult {
  const obj = expectRecord(raw, label);
  return {
    slideId: expectString(obj, "slideId"),
    slideCount: expectNumber(obj, "slideCount"),
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export function parseDeleteSlideResult(
  raw: unknown,
  label: string,
): PptxDeleteSlideResult {
  const obj = expectRecord(raw, label);
  return {
    slideCount: expectNumber(obj, "slideCount"),
    versionId: expectString(obj, "versionId"),
    isDirty: expectBoolean(obj, "isDirty"),
    canUndo: expectBoolean(obj, "canUndo"),
    canRedo: expectBoolean(obj, "canRedo"),
  };
}

export function toSignedInt64Wire(value: bigint | string | number): string {
  if (typeof value === "bigint") {
    return value.toString();
  }
  if (typeof value === "number") {
    if (!Number.isSafeInteger(value)) {
      throw new WasmOfficeError(
        "InvalidTarget",
        "numeric int64 value must be a safe integer",
      );
    }
    return String(value);
  }
  if (!/^-?[0-9]+$/.test(value)) {
    throw new WasmOfficeError(
      "InvalidTarget",
      `invalid decimal int64 string: '${value}'`,
    );
  }
  return value;
}
