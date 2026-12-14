import type { DocxFlow } from "./preview.js";
import { record } from "@wasmoffice/wasm/abi/validation";

type SectionStart = "nextPage" | "oddPage" | "evenPage" | "continuous";

export function checkSectionBreak(
  value: unknown,
): asserts value is SectionStart {
  if (
    value !== "nextPage" &&
    value !== "oddPage" &&
    value !== "evenPage" &&
    value !== "continuous"
  )
    throw new Error("Invalid section break type");
}

export interface DocxPageSetup {
  section: number;
  /** Omission retains the native section start type; queries always include it. */
  startType?: SectionStart;
  /** Omission retains the section's native placement and document inheritance. */
  footnotesAt?: "pageBottom" | "beneathText";
  /** Omit to keep the setting, or pass null to remove line numbering. */
  lineNumbering?: {
    start: number;
    countBy: number;
    distance: number | null;
    restart: "newPage" | "newSection" | "continuous";
  } | null;
  /** Omit to keep the setting, or pass null to remove the grid. */
  documentGrid?: {
    kind: "default" | "lines" | "linesAndChars" | "snapToChars";
    linePitch: number | null;
    /** Native signed OOXML character-spacing value. */
    charSpace: number | null;
  } | null;
  width: number;
  height: number;
  top: number;
  right: number;
  bottom: number;
  left: number;
  /** Rotates dimensions and margins in core when the requested orientation differs. */
  orientation?: "portrait" | "landscape";
}

export function checkPageSection(value: unknown): asserts value is number {
  if (
    typeof value !== "number" ||
    !Number.isSafeInteger(value) ||
    value < 0 ||
    value >= 1024
  )
    throw new Error("Invalid DOCX page section");
}

export function checkPageSetup(value: unknown): void {
  const page = record(value);
  checkPageSection(page.section);
  if ("startType" in page) checkSectionBreak(page.startType);
  if (
    "footnotesAt" in page &&
    page.footnotesAt !== "pageBottom" &&
    page.footnotesAt !== "beneathText"
  )
    throw new Error("Invalid footnote placement");
  if ("lineNumbering" in page && page.lineNumbering !== null) {
    const numbering = record(page.lineNumbering);
    const distance = numbering.distance;
    if (
      Object.keys(numbering).length !== 4 ||
      !integerInRange(numbering.start, 0, 2147483647) ||
      !integerInRange(numbering.countBy, 1, 2147483647) ||
      (distance !== null &&
        (typeof distance !== "number" ||
          !integerInRange(distance * 20, 0, 31680))) ||
      !["newPage", "newSection", "continuous"].includes(
        String(numbering.restart),
      )
    )
      throw new Error("Invalid section line numbering");
  }
  if ("documentGrid" in page && page.documentGrid !== null) {
    const grid = record(page.documentGrid);
    if (
      Object.keys(grid).length !== 3 ||
      !["default", "lines", "linesAndChars", "snapToChars"].includes(
        String(grid.kind),
      ) ||
      (grid.linePitch !== null && !integerInRange(grid.linePitch, 0, 31680)) ||
      (grid.kind !== "default" && !integerInRange(grid.linePitch, 1, 31680)) ||
      (grid.charSpace !== null &&
        !integerInRange(grid.charSpace, -2147483648, 2147483647))
    )
      throw new Error("Invalid document grid");
  }
  const fields = ["width", "height", "top", "right", "bottom", "left"];
  if (
    !Object.keys(page).every(
      (key) =>
        fields.includes(key) ||
        key === "orientation" ||
        key === "section" ||
        key === "startType" ||
        key === "footnotesAt" ||
        key === "lineNumbering" ||
        key === "documentGrid",
    ) ||
    (page.orientation !== undefined &&
      page.orientation !== "portrait" &&
      page.orientation !== "landscape") ||
    !fields.every(
      (key) =>
        typeof page[key] === "number" &&
        Number.isFinite(page[key]) &&
        Number(page[key]) >= 0 &&
        Number(page[key]) <= 14400 &&
        Number.isInteger(Number(page[key]) * 20),
    ) ||
    Number(page.width) < 36 ||
    Number(page.height) < 36 ||
    Number(page.width) - Number(page.left) - Number(page.right) < 12 ||
    Number(page.height) - Number(page.top) - Number(page.bottom) < 12
  )
    throw new Error("Invalid DOCX page dimensions or margins");
}

function integerInRange(
  value: unknown,
  min: number,
  max: number,
): value is number {
  return (
    typeof value === "number" &&
    Number.isInteger(value) &&
    value >= min &&
    value <= max
  );
}

export type DocxSectionBreak = {
  beforeParagraph: number;
  beforeTable: number;
  kind: "nextPage" | "oddPage" | "evenPage" | "continuous";
  restartNumbering: boolean;
} & Pick<
  DocxFlow,
  | "page"
  | "pageBorders"
  | "pageNumbering"
  | "footnotesAt"
  | "columns"
  | "headers"
  | "headerDistance"
  | "footers"
  | "footerDistance"
  | "differentFirst"
  | "differentEven"
>;
