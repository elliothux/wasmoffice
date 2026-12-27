/**
 * Multi-page `DeckSessionManager` implementing P39.3 (`deck_start`, `deck_page`,
 * `deck_build`, `deck_replace`), plus JSON-safe snapshot/restore and base64 helpers.
 */

import { resolveDeckStyle, type DeckStyle } from "./style.js";
import {
  validateDeckOutline,
  type DeckOutline,
  type DeckOutlineIssue,
  type DeckPageType,
} from "./outline.js";
import {
  compileSvgToPageSpec,
  resolvePageSpec,
  type DeckPageSpec,
  type ResolvedDeckElement,
  type ResolvedDeckPage,
} from "./spec.js";
import { auditDeckPage, type DeckAuditResult } from "./audit.js";
import { screenshotAllowed, type ScreenshotGuardResult } from "./redaction.js";

const BASE64_CHARS =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

export function decodeBase64(encoded: string): Uint8Array {
  const clean = encoded.replace(/\s+/g, "");
  const out: number[] = [];
  let buffer = 0;
  let bits = 0;
  for (let i = 0; i < clean.length; i += 1) {
    const ch = clean.charAt(i);
    if (ch === "=") break;
    const idx = BASE64_CHARS.indexOf(ch);
    if (idx < 0) throw new Error("Invalid base64 image payload");
    buffer = (buffer << 6) | idx;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out.push((buffer >> bits) & 0xff);
    }
  }
  return Uint8Array.from(out);
}

export function encodeBase64(bytes: Uint8Array): string {
  let out = "";
  for (let i = 0; i < bytes.length; i += 3) {
    const b0 = bytes[i] ?? 0;
    const b1 = bytes[i + 1] ?? 0;
    const b2 = bytes[i + 2] ?? 0;
    const triplet = (b0 << 16) | (b1 << 8) | b2;
    out += BASE64_CHARS.charAt((triplet >> 18) & 63);
    out += BASE64_CHARS.charAt((triplet >> 12) & 63);
    out +=
      i + 1 < bytes.length ? BASE64_CHARS.charAt((triplet >> 6) & 63) : "=";
    out += i + 2 < bytes.length ? BASE64_CHARS.charAt(triplet & 63) : "=";
  }
  return out;
}

export type DeckPageInput =
  | DeckPageSpec
  | {
      svg: string;
      title?: string;
      type?: DeckPageType;
      layout?: string;
      notes?: string;
    };

export interface StoredDeckPage {
  pageIndex: number;
  page: ResolvedDeckPage;
  audit: DeckAuditResult;
  redaction: ScreenshotGuardResult;
  warnings: string[];
}

export type DeckStartResult =
  | {
      ok: true;
      style: DeckStyle;
      outline: DeckOutline;
      warnings: DeckOutlineIssue[];
    }
  | {
      ok: false;
      code: "INVALID_STYLE" | "INVALID_OUTLINE";
      message: string;
      errors: DeckOutlineIssue[];
      warnings: DeckOutlineIssue[];
    };

export type DeckPutPageResult =
  | {
      ok: true;
      pageIndex: number;
      page: ResolvedDeckPage;
      audit: DeckAuditResult;
      redaction: ScreenshotGuardResult;
      warnings: string[];
    }
  | {
      ok: false;
      code: "NOT_STARTED" | "INVALID_PAGE_INDEX" | "INVALID_PAGE_SPEC";
      message: string;
    };

export type DeckBuildResult =
  | {
      ok: true;
      style: DeckStyle;
      outline: DeckOutline;
      pages: ResolvedDeckPage[];
      audits: DeckAuditResult[];
      redaction: ScreenshotGuardResult[];
      auditOk: boolean;
    }
  | {
      ok: false;
      code: "NOT_STARTED" | "MISSING_PAGE";
      message: string;
      missingPages: number[];
    };

export type DeckReplaceResult =
  | {
      ok: true;
      replacedPage: number;
      unchangedPages: number[];
      page: ResolvedDeckPage;
      audit: DeckAuditResult;
      redaction: ScreenshotGuardResult;
      warnings: string[];
    }
  | {
      ok: false;
      code: "NOT_STARTED" | "INVALID_PAGE_INDEX" | "INVALID_PAGE_SPEC";
      message: string;
    };

export interface DeckVisualSummary {
  contentSlides: number;
  slidesWithFocalVisual: number;
  focalVisualRatio: number;
  chartCount: number;
  svgIllustrationCount: number;
  tableCount: number;
  visualDeficitPages: number[];
  highTextDensityPages: number[];
  deckWarnings: string[];
}

export interface DeckSessionStatus {
  started: boolean;
  styleName: string | null;
  pageCount: number;
  completedPages: number[];
  missingPages: number[];
  auditOk: boolean;
  blockedScreenshots: number[];
  visualSummary?: DeckVisualSummary;
}

export interface DeckSessionSnapshot {
  v: 1;
  style: DeckStyle | null;
  outline: DeckOutline | null;
  pages: Array<{
    pageIndex: number;
    page: JsonSafeResolvedPage;
    audit: DeckAuditResult;
    redaction: ScreenshotGuardResult;
    warnings: string[];
  }>;
}

type JsonSafeResolvedElement =
  | Exclude<ResolvedDeckElement, { type: "image" }>
  | (Omit<
      Extract<ResolvedDeckElement, { type: "image" }>,
      "bytes" | "svgBytes"
    > & {
      bytesBase64?: string;
      svgBytesBase64?: string;
    });

type JsonSafeResolvedPage = Omit<ResolvedDeckPage, "elements"> & {
  elements: JsonSafeResolvedElement[];
};

function toJsonSafePage(page: ResolvedDeckPage): JsonSafeResolvedPage {
  return {
    ...page,
    elements: page.elements.map((el): JsonSafeResolvedElement => {
      if (
        el.type !== "image" ||
        (el.bytes === undefined && el.svgBytes === undefined)
      ) {
        return el;
      }
      const { bytes, svgBytes, ...rest } = el;
      const out: JsonSafeResolvedElement = { ...rest };
      if (bytes !== undefined) out.bytesBase64 = encodeBase64(bytes);
      if (svgBytes !== undefined) out.svgBytesBase64 = encodeBase64(svgBytes);
      return out;
    }),
  };
}

function fromJsonSafePage(page: JsonSafeResolvedPage): ResolvedDeckPage {
  return {
    ...page,
    elements: page.elements.map((el): ResolvedDeckElement => {
      if (el.type !== "image") return el;
      const hasBytes = "bytesBase64" in el && el.bytesBase64 !== undefined;
      const hasSvg = "svgBytesBase64" in el && el.svgBytesBase64 !== undefined;
      if (!hasBytes && !hasSvg) return el;
      const { bytesBase64, svgBytesBase64, ...rest } = el;
      const out: Extract<ResolvedDeckElement, { type: "image" }> = { ...rest };
      if (bytesBase64 !== undefined) out.bytes = decodeBase64(bytesBase64);
      if (svgBytesBase64 !== undefined) {
        out.svgBytes = decodeBase64(svgBytesBase64);
      }
      return out;
    }),
  };
}

export class DeckSessionManager {
  private style: DeckStyle | null = null;
  private outline: DeckOutline | null = null;
  private pages = new Map<number, StoredDeckPage>();

  /** Locks theme style and outline, resetting any previously staged pages. */
  start(input: {
    style?: string | Partial<DeckStyle> | DeckStyle;
    outline: DeckOutline;
  }): DeckStartResult {
    let resolvedStyle: DeckStyle;
    try {
      resolvedStyle = resolveDeckStyle(input.style);
    } catch (error) {
      return {
        ok: false,
        code: "INVALID_STYLE",
        message: error instanceof Error ? error.message : String(error),
        errors: [],
        warnings: [],
      };
    }

    const validation = validateDeckOutline(input.outline);
    if (!validation.ok) {
      return {
        ok: false,
        code: "INVALID_OUTLINE",
        message: validation.errors.map((e) => e.message).join("; "),
        errors: validation.errors,
        warnings: validation.warnings,
      };
    }

    this.style = resolvedStyle;
    this.outline = {
      ...input.outline,
      pages: input.outline.pages.map((p) => ({
        ...p,
        image_queries: [...p.image_queries],
      })),
    };
    this.pages.clear();
    return {
      ok: true,
      style: this.style,
      outline: this.outline,
      warnings: validation.warnings,
    };
  }

  private compileAndAudit(
    pageIndex: number,
    input: DeckPageInput,
  ):
    | { ok: true; stored: StoredDeckPage }
    | {
        ok: false;
        code: "NOT_STARTED" | "INVALID_PAGE_INDEX" | "INVALID_PAGE_SPEC";
        message: string;
      } {
    if (!this.style || !this.outline) {
      return {
        ok: false,
        code: "NOT_STARTED",
        message: "Call deck_start before authoring pages.",
      };
    }
    const outlineEntry = this.outline.pages[pageIndex];
    if (
      !Number.isInteger(pageIndex) ||
      pageIndex < 0 ||
      pageIndex >= this.outline.pages.length ||
      !outlineEntry
    ) {
      return {
        ok: false,
        code: "INVALID_PAGE_INDEX",
        message: `Page index ${pageIndex} is out of range 0..${this.outline.pages.length - 1}.`,
      };
    }

    try {
      let spec: DeckPageSpec;
      const warnings: string[] = [];
      if ("svg" in input) {
        const meta: {
          title: string;
          type?: DeckPageType;
          layout?: string;
          notes?: string;
        } = {
          title: input.title ?? outlineEntry.title,
          type: input.type ?? outlineEntry.type,
          layout: input.layout ?? outlineEntry.layout,
        };
        if (input.notes !== undefined) meta.notes = input.notes;
        const compiled = compileSvgToPageSpec(input.svg, meta);
        spec = compiled.spec;
        warnings.push(...compiled.warnings);
      } else {
        spec = input;
      }

      const resolved = resolvePageSpec(spec, this.style, this.outline.size);
      warnings.push(...resolved.warnings);
      const audit = auditDeckPage(resolved.page, this.style, outlineEntry);
      const redaction = screenshotAllowed(resolved.page);
      return {
        ok: true,
        stored: {
          pageIndex,
          page: resolved.page,
          audit,
          redaction,
          warnings,
        },
      };
    } catch (error) {
      return {
        ok: false,
        code: "INVALID_PAGE_SPEC",
        message: error instanceof Error ? error.message : String(error),
      };
    }
  }

  /** Validates, resolves, audits, and stores one page at `pageIndex`. */
  putPage(pageIndex: number, input: DeckPageInput): DeckPutPageResult {
    const result = this.compileAndAudit(pageIndex, input);
    if (!result.ok) return result;
    this.pages.set(pageIndex, result.stored);
    return {
      ok: true,
      pageIndex,
      page: result.stored.page,
      audit: result.stored.audit,
      redaction: result.stored.redaction,
      warnings: result.stored.warnings,
    };
  }

  /**
   * Builds the ordered deck output. Refuses with `MISSING_PAGE` if any page in
   * `0..outline.pages.length - 1` has not been authored.
   */
  build(): DeckBuildResult {
    if (!this.style || !this.outline) {
      return {
        ok: false,
        code: "NOT_STARTED",
        message: "Call deck_start before building the deck.",
        missingPages: [],
      };
    }
    const missingPages: number[] = [];
    for (let i = 0; i < this.outline.pages.length; i += 1) {
      if (!this.pages.has(i)) missingPages.push(i);
    }
    if (missingPages.length > 0) {
      return {
        ok: false,
        code: "MISSING_PAGE",
        message: `Cannot build deck; missing page(s): ${missingPages.join(", ")}.`,
        missingPages,
      };
    }
    const pages: ResolvedDeckPage[] = [];
    const audits: DeckAuditResult[] = [];
    const redaction: ScreenshotGuardResult[] = [];
    for (let i = 0; i < this.outline.pages.length; i += 1) {
      const stored = this.pages.get(i)!;
      pages.push(stored.page);
      audits.push(stored.audit);
      redaction.push(stored.redaction);
    }
    return {
      ok: true,
      style: this.style,
      outline: this.outline,
      pages,
      audits,
      redaction,
      auditOk: audits.every((a) => a.ok),
    };
  }

  /**
   * Re-resolves and re-audits ONLY `pageIndex`, leaving every other stored
   * page reference completely untouched.
   */
  replacePage(pageIndex: number, input: DeckPageInput): DeckReplaceResult {
    const result = this.compileAndAudit(pageIndex, input);
    if (!result.ok) return result;
    const unchangedPages: number[] = [];
    if (this.outline) {
      for (let i = 0; i < this.outline.pages.length; i += 1) {
        if (i !== pageIndex && this.pages.has(i)) {
          unchangedPages.push(i);
        }
      }
    }
    this.pages.set(pageIndex, result.stored);
    return {
      ok: true,
      replacedPage: pageIndex,
      unchangedPages,
      page: result.stored.page,
      audit: result.stored.audit,
      redaction: result.stored.redaction,
      warnings: result.stored.warnings,
    };
  }

  /** Returns a concise status summary for preview and orchestrator checks. */
  status(): DeckSessionStatus {
    if (!this.style || !this.outline) {
      return {
        started: false,
        styleName: null,
        pageCount: 0,
        completedPages: [],
        missingPages: [],
        auditOk: true,
        blockedScreenshots: [],
      };
    }
    const completedPages: number[] = [];
    const missingPages: number[] = [];
    const blockedScreenshots: number[] = [];
    const visualDeficitPages: number[] = [];
    const highTextDensityPages: number[] = [];
    let contentSlides = 0;
    let slidesWithFocalVisual = 0;
    let chartCount = 0;
    let svgIllustrationCount = 0;
    let tableCount = 0;
    let auditOk = true;
    for (let i = 0; i < this.outline.pages.length; i += 1) {
      const stored = this.pages.get(i);
      if (stored) {
        completedPages.push(i);
        if (!stored.audit.ok) auditOk = false;
        if (!stored.redaction.allowed) blockedScreenshots.push(i);
        const vm = stored.audit.visualMetrics;
        if (vm) {
          chartCount += vm.chartCount;
          tableCount += vm.tableCount;
          svgIllustrationCount += Math.max(
            0,
            vm.focalVisualCount - vm.chartCount - vm.tableCount,
          );
          if (stored.page.type === "content") {
            contentSlides += 1;
            if (vm.focalVisualCount > 0) slidesWithFocalVisual += 1;
            else if (vm.textBoxCount >= 8) visualDeficitPages.push(i);
          }
          if (
            stored.page.type === "content" &&
            (vm.textCharCount > 280 || vm.textBoxCount > 18)
          ) {
            highTextDensityPages.push(i);
          }
        }
      } else {
        missingPages.push(i);
      }
    }
    const focalVisualRatio =
      contentSlides > 0
        ? Math.round((slidesWithFocalVisual / contentSlides) * 1000) / 1000
        : 1;
    const deckWarnings: string[] = [];
    if (contentSlides >= 3 && focalVisualRatio < 0.6) {
      const lacking = completedPages.filter((idx) => {
        const stored = this.pages.get(idx);
        return (
          stored?.page.type === "content" &&
          (stored.audit.visualMetrics?.focalVisualCount ?? 0) === 0
        );
      });
      deckWarnings.push(
        `Only ${slidesWithFocalVisual}/${contentSlides} content slides (${Math.round(focalVisualRatio * 100)}%) have a focal visual (target >= 60%). Replace text-card walls on slide index(es) [${lacking.join(", ")}] with bespoke inline SVG diagrams or native PPTX charts before building.`,
      );
    }
    return {
      started: true,
      styleName: this.style.name,
      pageCount: this.outline.pages.length,
      completedPages,
      missingPages,
      auditOk,
      blockedScreenshots,
      visualSummary: {
        contentSlides,
        slidesWithFocalVisual,
        focalVisualRatio,
        chartCount,
        svgIllustrationCount,
        tableCount,
        visualDeficitPages,
        highTextDensityPages,
        deckWarnings,
      },
    };
  }

  /** Serializes session state into a JSON-safe snapshot for persistence/replay. */
  snapshot(): DeckSessionSnapshot {
    return {
      v: 1,
      style: this.style,
      outline: this.outline,
      pages: [...this.pages.values()]
        .sort((a, b) => a.pageIndex - b.pageIndex)
        .map((stored) => ({
          pageIndex: stored.pageIndex,
          page: toJsonSafePage(stored.page),
          audit: stored.audit,
          redaction: stored.redaction,
          warnings: [...stored.warnings],
        })),
    };
  }

  /** Restores session state from a previously created snapshot. */
  restore(snapshot: DeckSessionSnapshot): void {
    this.style = snapshot.style;
    this.outline = snapshot.outline;
    this.pages.clear();
    for (const entry of snapshot.pages) {
      this.pages.set(entry.pageIndex, {
        pageIndex: entry.pageIndex,
        page: fromJsonSafePage(entry.page),
        audit: entry.audit,
        redaction: entry.redaction,
        warnings: [...entry.warnings],
      });
    }
  }
}
