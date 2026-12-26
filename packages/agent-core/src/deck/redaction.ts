/**
 * Redaction, withheld-marker scanning, and screenshot crop clamping guards.
 * Per P39.3, when restricted content cannot be safely filtered, the entire
 * page screenshot is disabled.
 */

import type {
  DeckElement,
  DeckPageSpec,
  ResolvedDeckElement,
  ResolvedDeckPage,
} from "./spec.js";

export const DEFAULT_WITHHELD_PATTERNS: readonly RegExp[] = [
  /\[REDACTED\]/i,
  /\[CONFIDENTIAL\]/i,
  /\[WITHHELD\]/i,
  /\bDATA-REDACTED\b/i,
];

export interface ScreenshotGuardResult {
  allowed: boolean;
  reason?: string;
  blockedIds: string[];
}

export interface CropRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

function matchesWithheld(
  text: string | undefined,
  patterns: readonly RegExp[],
): string | null {
  if (!text) return null;
  for (const re of patterns) {
    if (re.test(text)) return re.source;
  }
  return null;
}

function scanElement(
  el: DeckElement | ResolvedDeckElement,
  indexPath: string,
  patterns: readonly RegExp[],
  blockedIds: string[],
  reasons: Set<string>,
): void {
  const id = el.id ?? indexPath;
  if (el.redacted === true) {
    blockedIds.push(id);
    reasons.add("redacted-element");
  }
  if (el.hiddenTainted === true) {
    blockedIds.push(id);
    reasons.add("hidden-tainted-element");
  }

  if (el.type === "text" || el.type === "shape" || el.type === "customShape") {
    if ("text" in el && typeof el.text === "string") {
      if (matchesWithheld(el.text, patterns)) {
        blockedIds.push(id);
        reasons.add("withheld-marker");
      }
    }
    if (Array.isArray(el.paragraphs)) {
      for (const p of el.paragraphs) {
        for (const r of p.runs) {
          if (matchesWithheld(r.text, patterns)) {
            blockedIds.push(id);
            reasons.add("withheld-marker");
          }
        }
      }
    }
  } else if (el.type === "table") {
    for (const row of el.rows) {
      for (const cell of row) {
        const text = typeof cell === "string" ? cell : cell.text;
        if (matchesWithheld(text, patterns)) {
          blockedIds.push(id);
          reasons.add("withheld-marker");
        }
      }
    }
  } else if (el.type === "chart") {
    if (matchesWithheld(el.title, patterns)) {
      blockedIds.push(id);
      reasons.add("withheld-marker");
    }
    for (const cat of el.categories) {
      if (matchesWithheld(cat, patterns)) {
        blockedIds.push(id);
        reasons.add("withheld-marker");
      }
    }
    for (const s of el.series) {
      if (matchesWithheld(s.name, patterns)) {
        blockedIds.push(id);
        reasons.add("withheld-marker");
      }
    }
  } else if (el.type === "image") {
    if (matchesWithheld(el.alt, patterns)) {
      blockedIds.push(id);
      reasons.add("withheld-marker");
    }
  } else if (el.type === "row" || el.type === "column") {
    for (let i = 0; i < el.children.length; i += 1) {
      const child = el.children[i];
      if (child) {
        scanElement(child, `${indexPath}.${i}`, patterns, blockedIds, reasons);
      }
    }
  }
}

/**
 * Checks whether a deck page may be exported as a screenshot thumbnail or
 * element crop. Disables the entire image whenever any element or page carries
 * `redacted: true`, `hiddenTainted: true`, or a withheld marker pattern.
 */
export function screenshotAllowed(
  page: ResolvedDeckPage | DeckPageSpec,
  extraPatterns: readonly RegExp[] = [],
): ScreenshotGuardResult {
  const patterns = [...DEFAULT_WITHHELD_PATTERNS, ...extraPatterns];
  const blockedIds: string[] = [];
  const reasons = new Set<string>();

  if (page.redacted === true) {
    blockedIds.push("page");
    reasons.add("redacted-page");
  }
  if (page.hiddenTainted === true) {
    blockedIds.push("page");
    reasons.add("hidden-tainted-page");
  }
  if (matchesWithheld(page.title, patterns)) {
    blockedIds.push("page.title");
    reasons.add("withheld-marker");
  }
  if (matchesWithheld(page.notes, patterns)) {
    blockedIds.push("page.notes");
    reasons.add("withheld-marker");
  }

  for (let i = 0; i < page.elements.length; i += 1) {
    const el = page.elements[i];
    if (el) {
      scanElement(el, `element.${i}`, patterns, blockedIds, reasons);
    }
  }

  if (blockedIds.length > 0) {
    const uniqueIds = [...new Set(blockedIds)];
    return {
      allowed: false,
      reason: `Screenshot disabled due to restricted content (${[...reasons].join(", ")})`,
      blockedIds: uniqueIds,
    };
  }
  return { allowed: true, blockedIds: [] };
}

/**
 * Validates and clamps a crop rectangle (in design px) to integer pixel bounds
 * within `[0, floor(canvasW * scale)] × [0, floor(canvasH * scale)]`.
 */
export function filterCropRect(
  rect: CropRect,
  canvasW: number,
  canvasH: number,
  scale = 1,
): CropRect {
  if (
    !Number.isFinite(canvasW) ||
    !Number.isFinite(canvasH) ||
    canvasW <= 0 ||
    canvasH <= 0
  ) {
    throw new Error("Invalid canvas dimensions for crop rectangle");
  }
  if (!Number.isFinite(scale) || scale <= 0 || scale > 8) {
    throw new Error(`Invalid crop scale "${String(scale)}"`);
  }
  if (
    !Number.isFinite(rect.x) ||
    !Number.isFinite(rect.y) ||
    !Number.isFinite(rect.width) ||
    !Number.isFinite(rect.height) ||
    rect.width <= 0 ||
    rect.height <= 0
  ) {
    throw new Error("Crop rectangle requires finite positive width and height");
  }

  const maxW = Math.floor(canvasW * scale);
  const maxH = Math.floor(canvasH * scale);
  const left = Math.max(0, Math.min(maxW, Math.floor(rect.x * scale)));
  const top = Math.max(0, Math.min(maxH, Math.floor(rect.y * scale)));
  const right = Math.max(
    0,
    Math.min(maxW, Math.ceil((rect.x + rect.width) * scale)),
  );
  const bottom = Math.max(
    0,
    Math.min(maxH, Math.ceil((rect.y + rect.height) * scale)),
  );
  const width = right - left;
  const height = bottom - top;
  if (width <= 0 || height <= 0) {
    throw new Error("Crop rectangle lies completely outside canvas bounds");
  }
  return { x: left, y: top, width, height };
}
