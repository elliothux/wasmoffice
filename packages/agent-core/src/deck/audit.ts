/**
 * Deterministic slide geometry, text overflow, card containment, overlap,
 * contrast, placeholder, off-palette, and outline-echo audit.
 */

import { containsCjk, contrastRatio, type DeckStyle } from "./style.js";
import { findPlaceholderMatches, type DeckOutlinePage } from "./outline.js";
import type {
  ResolvedDeckElement,
  ResolvedDeckPage,
  ResolvedParagraph,
} from "./spec.js";

export interface DeckAuditIssue {
  severity: "error" | "warning";
  code: string;
  message: string;
  elementIndex?: number;
  elementId?: string;
  relatedElementIndex?: number;
  overlapAreaPx?: number;
}

export interface DeckMeasuredElement {
  elementIndex: number;
  elementId?: string;
  neededHeightPx: number;
  neededWidthPx: number;
  boxHeightPx: number;
  boxWidthPx: number;
  lineCount: number;
}

export interface DeckPageVisualMetrics {
  textCharCount: number;
  textBoxCount: number;
  visualAreaPct: number;
  focalVisualCount: number;
  microIconCount: number;
  chartCount: number;
  tableCount: number;
}

export interface DeckAuditResult {
  ok: boolean;
  errors: DeckAuditIssue[];
  warnings: DeckAuditIssue[];
  offPalette: string[];
  measured: DeckMeasuredElement[];
  visualMetrics?: DeckPageVisualMetrics;
}

interface TextMetrics {
  neededHeightPx: number;
  neededWidthPx: number;
  lineCount: number;
  lines: string[];
}

const PT_TO_PX = 96 / 72;

function charWidthPx(
  ch: string,
  sizePx: number,
  bold: boolean,
  spacingPx: number,
): number {
  let factor = 0.51;
  if (containsCjk(ch)) factor = 1.0;
  else if (/[ilI1.,:;|!'` ]/.test(ch)) factor = 0.3;
  else if (/[mwMW@%&]/.test(ch)) factor = 0.82;
  else if (/[A-Z]/.test(ch)) factor = 0.63;
  return sizePx * factor * (bold ? 1.03 : 1) + spacingPx;
}

function measureParagraphs(
  paragraphs: readonly ResolvedParagraph[],
  innerWidthPx: number,
  wrap: boolean,
): TextMetrics {
  const safeWidth = Math.max(12, innerWidthPx);
  let totalHeight = 0;
  let maxNeededWidth = 0;
  let totalLines = 0;
  const flatLines: string[] = [];

  for (const para of paragraphs) {
    let lineMaxSizePx = 12.5 * PT_TO_PX;
    let curLineW = 0;
    let curLineText = "";
    const wrappedLines: string[] = [];

    const bulletPrefix =
      para.bullet === true
        ? "• "
        : typeof para.bullet === "string"
          ? `${para.bullet} `
          : "";
    const fullRuns =
      bulletPrefix && para.runs[0]
        ? [{ ...para.runs[0], text: bulletPrefix }, ...para.runs]
        : para.runs;

    const pushLine = (): void => {
      wrappedLines.push(curLineText);
      flatLines.push(curLineText);
      maxNeededWidth = Math.max(maxNeededWidth, curLineW);
      curLineW = 0;
      curLineText = "";
    };

    for (const run of fullRuns) {
      const sizePx = run.sizePt * PT_TO_PX;
      const spacingPx = (run.spacingPt ?? 0) * PT_TO_PX;
      lineMaxSizePx = Math.max(lineMaxSizePx, sizePx);
      const chunks = run.text.split("\n");
      for (let c = 0; c < chunks.length; c += 1) {
        const chunk = chunks[c] ?? "";
        if (c > 0) pushLine();
        if (!wrap) {
          for (const ch of chunk) {
            curLineW += charWidthPx(ch, sizePx, run.bold, spacingPx);
          }
          curLineText += chunk;
          continue;
        }
        // Wrap on whitespace boundaries for Latin and per-character for CJK / long tokens.
        const tokens = chunk.match(/\S+|\s+/g) ?? [];
        for (const token of tokens) {
          let tokenW = 0;
          for (const ch of token) {
            tokenW += charWidthPx(ch, sizePx, run.bold, spacingPx);
          }
          if (
            curLineW > 0 &&
            curLineW + tokenW > safeWidth &&
            !/^\s+$/.test(token)
          ) {
            if (tokenW <= safeWidth) {
              pushLine();
            } else {
              for (const ch of token) {
                const cw = charWidthPx(ch, sizePx, run.bold, spacingPx);
                if (curLineW > 0 && curLineW + cw > safeWidth) pushLine();
                curLineW += cw;
                curLineText += ch;
              }
              continue;
            }
          }
          if (curLineW === 0 && /^\s+$/.test(token)) continue;
          if (curLineW + tokenW > safeWidth && containsCjk(token)) {
            for (const ch of token) {
              const cw = charWidthPx(ch, sizePx, run.bold, spacingPx);
              if (curLineW > 0 && curLineW + cw > safeWidth) pushLine();
              curLineW += cw;
              curLineText += ch;
            }
            continue;
          }
          curLineW += tokenW;
          curLineText += token;
        }
      }
    }
    pushLine();

    const lineCount = Math.max(1, wrappedLines.length);
    const lineHeightPx = lineMaxSizePx * (para.lineSpacingPct / 100);
    const gapBefore = (para.spaceBeforePt ?? 0) * PT_TO_PX;
    const gapAfter = (para.spaceAfterPt ?? 0) * PT_TO_PX;
    totalLines += lineCount;
    totalHeight += gapBefore + lineCount * lineHeightPx + gapAfter;
  }

  return {
    neededHeightPx: Math.ceil(totalHeight),
    neededWidthPx: Math.ceil(maxNeededWidth),
    lineCount: totalLines,
    lines: flatLines,
  };
}

interface BoxRect {
  x: number;
  y: number;
  w: number;
  h: number;
}

function overlapArea(a: BoxRect, b: BoxRect): number {
  const ox = Math.max(0, Math.min(a.x + a.w, b.x + b.w) - Math.max(a.x, b.x));
  const oy = Math.max(0, Math.min(a.y + a.h, b.y + b.h) - Math.max(a.y, b.y));
  return ox * oy;
}

function rectContainsPoint(rect: BoxRect, px: number, py: number): boolean {
  return (
    px >= rect.x &&
    px <= rect.x + rect.w &&
    py >= rect.y &&
    py <= rect.y + rect.h
  );
}

function allowedPaletteHexes(style: DeckStyle): Set<string> {
  const set = new Set<string>(["FFFFFF", "000000"]);
  for (const hex of Object.values(style.colors)) {
    const clean = hex.trim().replace(/^#/, "").slice(0, 6).toUpperCase();
    if (/^[0-9A-F]{6}$/.test(clean)) set.add(clean);
  }
  for (const hex of Object.values(style.backgrounds)) {
    const clean = hex.trim().replace(/^#/, "").slice(0, 6).toUpperCase();
    if (/^[0-9A-F]{6}$/.test(clean)) set.add(clean);
  }
  return set;
}

function recordOffPalette(
  hex6: string,
  allowed: Set<string>,
  offPalette: Set<string>,
): void {
  const upper = hex6.toUpperCase();
  if (!allowed.has(upper)) {
    offPalette.add(`#${upper}`);
  }
}

function isOpaqueCardShape(
  el: ResolvedDeckElement,
): el is Extract<ResolvedDeckElement, { type: "shape" }> {
  if (el.type !== "shape") return false;
  if (el.role === "decor") return false;
  if (el.shape === "line" || el.shape.includes("Connector")) return false;
  const fillOk = el.fill !== undefined && el.fill.opacity >= 0.85;
  const gradOk =
    el.gradient !== undefined &&
    el.gradient.stops.every((s) => s.opacity >= 0.85);
  return fillOk || gradOk;
}

function underlyingBgHex(
  page: ResolvedDeckPage,
  elIndex: number,
  rect: BoxRect,
): string | null {
  const cx = rect.x + rect.w / 2;
  const cy = rect.y + rect.h / 2;
  for (let i = elIndex - 1; i >= 0; i -= 1) {
    const candidate = page.elements[i];
    if (!candidate || candidate.type !== "shape") continue;
    if (rectContainsPoint(candidate, cx, cy)) {
      if (candidate.fill !== undefined && candidate.fill.opacity >= 0.7) {
        return candidate.fill.hex6;
      }
      if (
        candidate.gradient?.stops[0] &&
        candidate.gradient.stops[0].opacity >= 0.7
      ) {
        return candidate.gradient.stops[0].color;
      }
    }
  }
  if (page.background.kind === "solid") {
    return page.background.color.hex6;
  }
  return page.background.gradient.stops[0]?.color ?? null;
}

function isContentCollisionParticipant(el: ResolvedDeckElement): boolean {
  if (el.type === "text" || el.type === "table" || el.type === "chart")
    return true;
  if (el.type === "image") return true;
  return false;
}

function elementText(el: ResolvedDeckElement): string {
  if (el.type === "text" || el.type === "shape" || el.type === "customShape") {
    return el.paragraphs
      .map((p) => p.runs.map((r) => r.text).join(""))
      .join("\n");
  }
  if (el.type === "table") {
    return el.rows
      .flat()
      .map((c) => c.text)
      .join(" ");
  }
  if (el.type === "chart") {
    return [
      el.title ?? "",
      ...el.categories,
      ...el.series.map((s) => s.name),
    ].join(" ");
  }
  return el.alt ?? "";
}

/**
 * Runs deterministic layout, typography, containment, overlap, contrast,
 * placeholder, palette, duplicate-line, and outline-echo audits on a resolved page.
 */
export function auditDeckPage(
  page: ResolvedDeckPage,
  style: DeckStyle,
  outlineEntry?: DeckOutlinePage,
): DeckAuditResult {
  const errors: DeckAuditIssue[] = [];
  const warnings: DeckAuditIssue[] = [];
  const measured: DeckMeasuredElement[] = [];
  const allowed = allowedPaletteHexes(style);
  const offPaletteSet = new Set<string>();
  const [canvasW, canvasH] = page.size;

  const pushIssue = (issue: DeckAuditIssue): void => {
    if (issue.severity === "error") errors.push(issue);
    else warnings.push(issue);
  };

  const withElMeta = (
    base: Omit<DeckAuditIssue, "elementIndex" | "elementId">,
    idx: number,
    el: ResolvedDeckElement,
  ): DeckAuditIssue => {
    const out: DeckAuditIssue = { ...base, elementIndex: idx };
    if (el.id !== undefined) out.elementId = el.id;
    return out;
  };

  if (page.background.kind === "solid") {
    recordOffPalette(page.background.color.hex6, allowed, offPaletteSet);
  } else {
    for (const stop of page.background.gradient.stops) {
      recordOffPalette(stop.color, allowed, offPaletteSet);
    }
  }

  if (outlineEntry) {
    if (page.title.trim() !== outlineEntry.title.trim()) {
      warnings.push({
        severity: "warning",
        code: "OUTLINE_TITLE_MISMATCH",
        message: `Page title "${page.title}" does not match outline title "${outlineEntry.title}".`,
      });
    }
    if (page.type !== outlineEntry.type) {
      errors.push({
        severity: "error",
        code: "OUTLINE_TYPE_MISMATCH",
        message: `Page type "${page.type}" does not match outline type "${outlineEntry.type}".`,
      });
    }
    if (page.layout.trim() !== outlineEntry.layout.trim()) {
      warnings.push({
        severity: "warning",
        code: "OUTLINE_LAYOUT_MISMATCH",
        message: `Page layout "${page.layout}" does not match outline layout "${outlineEntry.layout}".`,
      });
    }
  }

  for (let i = 0; i < page.elements.length; i += 1) {
    const el = page.elements[i];
    if (!el) continue;

    // 1. Canvas bounds check (decor shapes may bleed slightly off-canvas).
    const isDecor =
      (el.type === "shape" || el.type === "text") && el.role === "decor";
    if (!isDecor) {
      const eps = 1;
      const outside =
        el.x < -eps ||
        el.y < -eps ||
        el.x + el.w > canvasW + eps ||
        el.y + el.h > canvasH + eps;
      if (outside) {
        pushIssue(
          withElMeta(
            {
              severity: el.type === "shape" ? "warning" : "error",
              code: "OUT_OF_BOUNDS",
              message: `${el.type} box [${el.x.toFixed(1)}, ${el.y.toFixed(1)}, ${el.w.toFixed(1)}x${el.h.toFixed(1)}] extends outside canvas ${canvasW}x${canvasH}.`,
            },
            i,
            el,
          ),
        );
      }
    }

    // 2. Placeholder copy check.
    const txt = elementText(el);
    for (const hit of findPlaceholderMatches(txt)) {
      pushIssue(
        withElMeta(
          {
            severity: "error",
            code: "PLACEHOLDER_COPY",
            message: `Element contains placeholder text "${hit}".`,
          },
          i,
          el,
        ),
      );
    }

    // 3. Off-palette color tracking.
    if (el.type === "shape" || el.type === "customShape") {
      if (el.fill) recordOffPalette(el.fill.hex6, allowed, offPaletteSet);
      if (el.stroke)
        recordOffPalette(el.stroke.color.hex6, allowed, offPaletteSet);
      if (el.gradient) {
        for (const s of el.gradient.stops)
          recordOffPalette(s.color, allowed, offPaletteSet);
      }
    } else if (el.type === "table") {
      if (el.border)
        recordOffPalette(el.border.color.hex6, allowed, offPaletteSet);
      for (const row of el.rows) {
        for (const cell of row) {
          recordOffPalette(cell.color.hex6, allowed, offPaletteSet);
          if (cell.fill)
            recordOffPalette(cell.fill.hex6, allowed, offPaletteSet);
        }
      }
    } else if (el.type === "chart") {
      for (const c of el.colors)
        recordOffPalette(c.hex6, allowed, offPaletteSet);
    }

    // 4. Text measurement, overflow, duplicate consecutive lines, and contrast.
    if (
      el.type === "text" ||
      (el.type === "shape" && el.paragraphs.length > 0)
    ) {
      const innerW = Math.max(8, el.w - el.insets.left - el.insets.right);
      const innerH = Math.max(8, el.h - el.insets.top - el.insets.bottom);
      const wrap = el.type === "text" ? el.wrap : true;
      const metrics = measureParagraphs(el.paragraphs, innerW, wrap);
      const entry: DeckMeasuredElement = {
        elementIndex: i,
        neededHeightPx: metrics.neededHeightPx,
        neededWidthPx: metrics.neededWidthPx,
        boxHeightPx: el.h,
        boxWidthPx: el.w,
        lineCount: metrics.lineCount,
      };
      if (el.id !== undefined) entry.elementId = el.id;
      measured.push(entry);

      if (metrics.neededHeightPx > innerH + 4) {
        const severe = metrics.neededHeightPx > innerH * 1.12;
        pushIssue(
          withElMeta(
            {
              severity: severe ? "error" : "warning",
              code: "TEXT_OVERFLOW_VERTICAL",
              message: `Text requires ~${metrics.neededHeightPx}px height (${metrics.lineCount} line(s)) but inner box height is ${innerH.toFixed(0)}px.`,
            },
            i,
            el,
          ),
        );
      }
      if (!wrap && metrics.neededWidthPx > innerW + 6) {
        pushIssue(
          withElMeta(
            {
              severity: "warning",
              code: "TEXT_OVERFLOW_HORIZONTAL",
              message: `Unwrapped text requires ~${metrics.neededWidthPx}px width but inner box width is ${innerW.toFixed(0)}px.`,
            },
            i,
            el,
          ),
        );
      }

      // Duplicate consecutive non-empty lines.
      let prevLine = "";
      for (const rawLine of metrics.lines) {
        const trimmed = rawLine.trim();
        if (trimmed.length > 0 && trimmed === prevLine) {
          pushIssue(
            withElMeta(
              {
                severity: "warning",
                code: "DUPLICATE_LINE",
                message: `Consecutive duplicate text line detected: "${trimmed.slice(0, 48)}".`,
              },
              i,
              el,
            ),
          );
          break;
        }
        prevLine = trimmed;
      }

      // Palette + WCAG contrast checks.
      const bgHex =
        el.type === "shape" && el.fill && el.fill.opacity >= 0.7
          ? el.fill.hex6
          : underlyingBgHex(page, i, el);
      for (const para of el.paragraphs) {
        for (const run of para.runs) {
          recordOffPalette(run.color.hex6, allowed, offPaletteSet);
          if (bgHex && run.text.trim().length > 0) {
            const ratio = contrastRatio(run.color.hex6, bgHex);
            const isLarge = run.sizePt >= 18 || (run.bold && run.sizePt >= 14);
            const threshold = isLarge ? 3.0 : 4.5;
            if (ratio < threshold) {
              const severity =
                ratio < 2.0 || run.sizePt < 14 ? "error" : "warning";
              pushIssue(
                withElMeta(
                  {
                    severity,
                    code: "LOW_CONTRAST",
                    message: `Text #${run.color.hex6} on #${bgHex} has contrast ${ratio.toFixed(2)}:1 (below ${threshold.toFixed(1)}:1).`,
                  },
                  i,
                  el,
                ),
              );
            }
          }
        }
      }
    }

    // 5. Card containment check for text elements seated inside opaque shapes underneath.
    if (el.type === "text" && el.role !== "decor") {
      const cx = el.x + el.w / 2;
      const cy = el.y + el.h / 2;
      for (let j = i - 1; j >= 0; j -= 1) {
        const card = page.elements[j];
        if (!card || !isOpaqueCardShape(card)) continue;
        if (!rectContainsPoint(card, cx, cy)) continue;
        const tol = 2;
        const escapes =
          el.x < card.x - tol ||
          el.y < card.y - tol ||
          el.x + el.w > card.x + card.w + tol ||
          el.y + el.h > card.y + card.h + tol;
        if (escapes) {
          const issue = withElMeta(
            {
              severity: "error",
              code: "CARD_OVERFLOW",
              message: `Text box escapes underlying card shape #${j}.`,
              relatedElementIndex: j,
            },
            i,
            el,
          );
          pushIssue(issue);
        }
        break;
      }
    }
  }

  // 6. Pairwise content overlap check (ignoring decor and card backgrounds).
  for (let i = 0; i < page.elements.length; i += 1) {
    const a = page.elements[i];
    if (!a || !isContentCollisionParticipant(a)) continue;
    if (a.type === "text" && a.role === "decor") continue;
    for (let j = i + 1; j < page.elements.length; j += 1) {
      const b = page.elements[j];
      if (!b || !isContentCollisionParticipant(b)) continue;
      if (b.type === "text" && b.role === "decor") continue;
      const area = overlapArea(a, b);
      if (area > 16) {
        const issue: DeckAuditIssue = {
          severity: area > 200 ? "error" : "warning",
          code: "CONTENT_OVERLAP",
          message: `Elements ${i} (${a.type}) and ${j} (${b.type}) overlap by ${Math.round(area)} px².`,
          elementIndex: i,
          relatedElementIndex: j,
          overlapAreaPx: Math.round(area),
        };
        if (a.id !== undefined) issue.elementId = a.id;
        pushIssue(issue);
      }
    }
  }

  // 7. Visual-richness and copy-density diagnostics.
  let textCharCount = 0;
  let textBoxCount = 0;
  let focalVisualCount = 0;
  let microIconCount = 0;
  let chartCount = 0;
  let tableCount = 0;
  let focalArea = 0;

  for (const el of page.elements) {
    if (el.type === "chart") {
      chartCount += 1;
      focalVisualCount += 1;
      focalArea += Math.max(0, el.w) * Math.max(0, el.h);
      continue;
    }
    if (el.type === "table") {
      tableCount += 1;
      focalVisualCount += 1;
      focalArea += Math.max(0, el.w) * Math.max(0, el.h);
      continue;
    }
    if (el.type === "image" || el.type === "customShape") {
      const area = Math.max(0, el.w) * Math.max(0, el.h);
      if (el.w >= 64 && el.h >= 64 && area >= 4096) {
        focalVisualCount += 1;
        focalArea += area;
      } else if (el.type === "image") {
        microIconCount += 1;
      }
      continue;
    }
    if (
      (el.type === "text" ||
        (el.type === "shape" && el.paragraphs.length > 0)) &&
      el.role !== "decor"
    ) {
      // Skip recurring header/footer chrome outside body band.
      const isChrome = el.y < 70 || el.y > 655;
      if (isChrome) continue;
      const bodyText = el.paragraphs
        .map((p) => p.runs.map((r) => r.text).join(""))
        .join("")
        .trim();
      if (bodyText.length > 0) {
        textBoxCount += 1;
        textCharCount += bodyText.length;
      }
    }
  }

  const canvasArea = Math.max(1, canvasW * canvasH);
  const visualAreaPct = Math.round((focalArea / canvasArea) * 1000) / 10;
  const visualMetrics: DeckPageVisualMetrics = {
    textCharCount,
    textBoxCount,
    visualAreaPct,
    focalVisualCount,
    microIconCount,
    chartCount,
    tableCount,
  };

  if (page.type === "content" && (textCharCount > 280 || textBoxCount > 18)) {
    pushIssue({
      severity: "warning",
      code: "TEXT_DENSITY_HIGH",
      message: `Slide has ${textCharCount} body chars across ${textBoxCount} text boxes (recommended <= 180 chars and <= 12 boxes). Tighten on-slide copy and move details into speaker notes.`,
    });
  }
  if (page.type === "content" && textBoxCount >= 8 && focalVisualCount === 0) {
    pushIssue({
      severity: "warning",
      code: "VISUAL_DEFICIT",
      message: `Slide is a text-card wall with no focal visual (visualArea=${visualAreaPct}%, microIcons=${microIconCount}). Add a bespoke inline SVG diagram/mockup (w>=460, h>=320) or a native PPTX chart.`,
    });
  }

  return {
    ok: errors.length === 0,
    errors,
    warnings,
    offPalette: [...offPaletteSet].sort(),
    measured,
    visualMetrics,
  };
}
