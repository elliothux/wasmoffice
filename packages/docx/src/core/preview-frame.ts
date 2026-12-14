import type { DocxBorderStyle } from "./docx-table.js";

export interface ParagraphFrame {
  width: number;
  height: number;
  heightRule: string;
  horizontalAnchor: string;
  verticalAnchor: string;
  x?: number;
  y?: number;
  horizontalAlign: string;
  verticalAlign: string;
  horizontalSpace: number;
  verticalSpace: number;
  borders: Record<string, [number, DocxBorderStyle]>;
  dropCap?: {
    mode: "drop" | "margin";
    lines: number;
    position: number;
    bodyHeight?: number;
    bodySize?: number;
    bodyBefore: number;
  };
}
