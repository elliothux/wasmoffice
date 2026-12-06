import { DocumentError } from "@open-document/wasm/abi/session";

export const tileAlignments = [
  "tl",
  "t",
  "tr",
  "l",
  "ctr",
  "r",
  "bl",
  "b",
  "br",
] as const;
export type TileAlignment = (typeof tileAlignments)[number];

export const tileNumberBounds = {
  offsetX: { min: -14400, max: 14400 },
  offsetY: { min: -14400, max: 14400 },
  scaleX: { min: 0.001, max: 100000 },
  scaleY: { min: 0.001, max: 100000 },
} as const;

export type TileNumberField = keyof typeof tileNumberBounds;

/** Offsets are in points and scale factors in percent. */
export type PptxImageTile = Record<TileNumberField, number> & {
  alignment: TileAlignment;
};

export type PptxImageTileEdit =
  | { action: "imageTile"; field: TileNumberField; value: number }
  | { action: "imageTile"; field: "alignment"; value: TileAlignment };

export function isTileAlignment(value: unknown): value is TileAlignment {
  return tileAlignments.some((align) => align === value);
}

export function checkImageTileEdit(change: Record<string, unknown>): void {
  const { field, value } = change;
  if (
    change.action === "imageRotateWithShape" &&
    typeof value === "boolean" &&
    Object.keys(change).length === 2
  )
    return;
  if (change.action === "imageTile" && Object.keys(change).length === 3) {
    if (field === "alignment" && isTileAlignment(value)) return;
    if (
      field === "offsetX" ||
      field === "offsetY" ||
      field === "scaleX" ||
      field === "scaleY"
    ) {
      const { min, max } = tileNumberBounds[field];
      if (
        typeof value === "number" &&
        Number.isFinite(value) &&
        value >= min &&
        value <= max
      )
        return;
    }
  }
  throw new DocumentError(
    "invalid-image-tile",
    "Invalid image tile setting",
    "",
    -1,
    "input",
  );
}
