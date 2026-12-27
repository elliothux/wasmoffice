/**
 * Pure-TS SVG-subset to `DeckPageSpec` compiler (zero DOM dependency).
 */

import {
  DEFAULT_DECK_SIZE_PX,
  containsCjk,
  parseHexColor,
  resolveFontFamily,
  type DeckBoxStroke,
} from "./style.js";
import type { DeckPageType } from "./outline.js";
import type {
  DeckCustomShapeElement,
  DeckElement,
  DeckPageSpec,
  DeckParagraph,
  DeckShapeElement,
  DeckTextElement,
} from "./spec-types.js";
import {
  parseSvgPathToCustomCommands,
  parseSvgPointsToCustomCommands,
} from "./svg-path-parser.js";

interface SvgContext {
  tx: number;
  ty: number;
  sx: number;
  sy: number;
  fill: string;
  stroke: string;
  strokeWidth: number;
  strokeDash: DeckBoxStroke["dash"] | undefined;
  opacity: number;
  fillOpacity: number;
  strokeOpacity: number;
  fontSizePx: number;
  fontWeight: string;
  fontFamily: string;
  textAnchor: "start" | "middle" | "end";
  dominantBaseline: string;
}

const DEFAULT_SVG_CTX: SvgContext = {
  tx: 0,
  ty: 0,
  sx: 1,
  sy: 1,
  fill: "#0A0A0A",
  stroke: "none",
  strokeWidth: 1,
  strokeDash: undefined,
  opacity: 1,
  fillOpacity: 1,
  strokeOpacity: 1,
  fontSizePx: 16,
  fontWeight: "normal",
  fontFamily: "Liberation Sans",
  textAnchor: "start",
  dominantBaseline: "alphabetic",
};

function decodeXmlEntities(text: string): string {
  return text.replace(
    /&(#x[0-9a-f]+|#[0-9]+|amp|lt|gt|quot|apos);/gi,
    (_m, entity: string) => {
      const lower = entity.toLowerCase();
      if (lower === "amp") return "&";
      if (lower === "lt") return "<";
      if (lower === "gt") return ">";
      if (lower === "quot") return '"';
      if (lower === "apos") return "'";
      if (lower.startsWith("#x")) {
        const code = Number.parseInt(lower.slice(2), 16);
        return Number.isFinite(code) ? String.fromCodePoint(code) : "";
      }
      if (lower.startsWith("#")) {
        const code = Number.parseInt(lower.slice(1), 10);
        return Number.isFinite(code) ? String.fromCodePoint(code) : "";
      }
      return "";
    },
  );
}

function parseSvgAttrs(raw: string): Record<string, string> {
  const attrs: Record<string, string> = {};
  const attrRe = /([a-zA-Z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/g;
  let m = attrRe.exec(raw);
  while (m !== null) {
    const key = m[1];
    const val = m[2] ?? m[3] ?? "";
    if (key !== undefined) {
      attrs[key] = decodeXmlEntities(val);
    }
    m = attrRe.exec(raw);
  }
  const styleRaw = attrs.style;
  if (styleRaw !== undefined) {
    for (const pair of styleRaw.split(";")) {
      const colon = pair.indexOf(":");
      if (colon <= 0) continue;
      const k = pair.slice(0, colon).trim();
      const v = pair.slice(colon + 1).trim();
      if (k && v) attrs[k] = v;
    }
  }
  return attrs;
}

function svgNum(value: string | undefined, fallback: number): number {
  if (value === undefined) return fallback;
  const cleaned = value.trim().replace(/(?:px|pt)$/i, "");
  const n = Number.parseFloat(cleaned);
  return Number.isFinite(n) ? n : fallback;
}

function svgDash(value: string | undefined): DeckBoxStroke["dash"] | undefined {
  if (!value || value === "none") return undefined;
  const parts = value
    .split(/[\s,]+/)
    .map((p) => Number.parseFloat(p))
    .filter((n) => Number.isFinite(n));
  if (parts.length === 0) return undefined;
  const first = parts[0] ?? 4;
  if (parts.length >= 4) return "dashDot";
  if (first <= 2) return "dot";
  return "dash";
}

function applySvgTransform(
  ctx: SvgContext,
  transform: string | undefined,
): SvgContext {
  if (!transform) return ctx;
  let { tx, ty, sx, sy } = ctx;
  const fnRe = /(translate|scale)\s*\(([^)]*)\)/gi;
  let m = fnRe.exec(transform);
  while (m !== null) {
    const fn = m[1]?.toLowerCase();
    const nums = (m[2] ?? "")
      .split(/[\s,]+/)
      .map((s) => Number.parseFloat(s))
      .filter((n) => Number.isFinite(n));
    if (fn === "translate") {
      tx += (nums[0] ?? 0) * sx;
      ty += (nums[1] ?? 0) * sy;
    } else if (fn === "scale") {
      const nextSx = nums[0] ?? 1;
      const nextSy = nums[1] ?? nextSx;
      sx *= nextSx;
      sy *= nextSy;
    }
    m = fnRe.exec(transform);
  }
  return { ...ctx, tx, ty, sx, sy };
}

function inheritSvgCtx(
  parent: SvgContext,
  attrs: Record<string, string>,
): SvgContext {
  const transformed = applySvgTransform(parent, attrs.transform);
  const anchor = attrs["text-anchor"];
  const dash =
    attrs["stroke-dasharray"] !== undefined
      ? svgDash(attrs["stroke-dasharray"])
      : transformed.strokeDash;
  return {
    ...transformed,
    fill: attrs.fill ?? transformed.fill,
    stroke: attrs.stroke ?? transformed.stroke,
    strokeWidth:
      attrs["stroke-width"] !== undefined
        ? svgNum(attrs["stroke-width"], transformed.strokeWidth)
        : transformed.strokeWidth,
    strokeDash: dash,
    opacity:
      attrs.opacity !== undefined
        ? Math.max(0, Math.min(1, svgNum(attrs.opacity, 1))) *
          transformed.opacity
        : transformed.opacity,
    fillOpacity:
      attrs["fill-opacity"] !== undefined
        ? Math.max(0, Math.min(1, svgNum(attrs["fill-opacity"], 1)))
        : transformed.fillOpacity,
    strokeOpacity:
      attrs["stroke-opacity"] !== undefined
        ? Math.max(0, Math.min(1, svgNum(attrs["stroke-opacity"], 1)))
        : transformed.strokeOpacity,
    fontSizePx:
      attrs["font-size"] !== undefined
        ? svgNum(attrs["font-size"], transformed.fontSizePx)
        : transformed.fontSizePx,
    fontWeight: attrs["font-weight"] ?? transformed.fontWeight,
    fontFamily: attrs["font-family"] ?? transformed.fontFamily,
    textAnchor:
      anchor === "middle" || anchor === "end" || anchor === "start"
        ? anchor
        : transformed.textAnchor,
    dominantBaseline:
      attrs["dominant-baseline"] ?? transformed.dominantBaseline,
  };
}

function hexWithOpacity(color: string, alpha: number): string | undefined {
  const trimmed = color.trim();
  if (!trimmed || trimmed === "none" || trimmed === "transparent")
    return undefined;
  const parsed = parseHexColor(trimmed);
  if (!parsed) return undefined;
  const effective = Math.max(0, Math.min(1, parsed.opacity * alpha));
  if (effective >= 0.999) return `#${parsed.hex6}`;
  const aa = Math.round(effective * 255)
    .toString(16)
    .padStart(2, "0")
    .toUpperCase();
  return `#${parsed.hex6}${aa}`;
}

function isBoldWeight(weight: string): boolean {
  const lower = weight.toLowerCase();
  if (lower === "bold" || lower === "bolder") return true;
  const n = Number.parseInt(lower, 10);
  return Number.isFinite(n) && n >= 600;
}

function estimateSvgTextWidthPx(
  text: string,
  fontSizePx: number,
  bold: boolean,
): number {
  let width = 0;
  for (const ch of text) {
    if (containsCjk(ch)) width += fontSizePx;
    else if (/[ilI1.,:;|! ]/.test(ch)) width += fontSizePx * 0.34;
    else if (/[mwMW@%]/.test(ch)) width += fontSizePx * 0.86;
    else width += fontSizePx * 0.56;
  }
  return width * (bold ? 1.06 : 1);
}

/**
 * Compiles a pure-TS SVG subset (`<svg>`, `<g>`, `<rect>`, `<circle>`,
 * `<ellipse>`, `<line>`, `<polygon>`, `<text>`, `<tspan>`) into a
 * `DeckPageSpec` with `fontSizePt = fontSizePx * 0.75`.
 */
export function compileSvgToPageSpec(
  svg: string,
  meta: {
    title: string;
    type?: DeckPageType;
    layout?: string;
    notes?: string;
  },
): { spec: DeckPageSpec; warnings: string[] } {
  const warnings: string[] = [];
  const cleaned = svg
    .replace(/<!--[\s\S]*?-->/g, "")
    .replace(/<\?[\s\S]*?\?>/g, "");
  const rootMatch = /<svg\b([^>]*)>/i.exec(cleaned);
  let canvasW = DEFAULT_DECK_SIZE_PX[0];
  let canvasH = DEFAULT_DECK_SIZE_PX[1];
  let viewMinX = 0;
  let viewMinY = 0;
  if (rootMatch?.[1] !== undefined) {
    const rootAttrs = parseSvgAttrs(rootMatch[1]);
    if (rootAttrs.viewBox) {
      const vb = rootAttrs.viewBox
        .split(/[\s,]+/)
        .map((n) => Number.parseFloat(n))
        .filter((n) => Number.isFinite(n));
      if (vb.length === 4 && (vb[2] ?? 0) > 0 && (vb[3] ?? 0) > 0) {
        viewMinX = vb[0] ?? 0;
        viewMinY = vb[1] ?? 0;
        canvasW = vb[2] ?? canvasW;
        canvasH = vb[3] ?? canvasH;
      }
    } else {
      if (rootAttrs.width) canvasW = svgNum(rootAttrs.width, canvasW);
      if (rootAttrs.height) canvasH = svgNum(rootAttrs.height, canvasH);
    }
  } else {
    warnings.push("Missing <svg> root element; using default 1280x720 canvas.");
  }

  const elements: DeckElement[] = [];
  let background: string | undefined;
  const stack: SvgContext[] = [
    { ...DEFAULT_SVG_CTX, tx: -viewMinX, ty: -viewMinY },
  ];
  const tagRe = /<(\/?)([a-zA-Z][\w:-]*)([^>]*?)(\/?)>/g;
  let match = tagRe.exec(cleaned);

  while (match !== null) {
    const isClose = match[1] === "/";
    const tag = (match[2] ?? "").toLowerCase();
    const attrRaw = match[3] ?? "";
    const selfClose = match[4] === "/";
    const parent = stack[stack.length - 1] ?? DEFAULT_SVG_CTX;

    if (isClose) {
      if (tag === "g" && stack.length > 1) stack.pop();
      match = tagRe.exec(cleaned);
      continue;
    }

    const attrs = parseSvgAttrs(attrRaw);
    const ctx = inheritSvgCtx(parent, attrs);

    if (tag === "g") {
      if (!selfClose) stack.push(ctx);
      match = tagRe.exec(cleaned);
      continue;
    }

    const buildStroke = (): DeckBoxStroke | undefined => {
      if (ctx.strokeWidth <= 0) return undefined;
      const strokeHex = hexWithOpacity(
        ctx.stroke,
        ctx.opacity * ctx.strokeOpacity,
      );
      if (!strokeHex) return undefined;
      const s: DeckBoxStroke = {
        color: strokeHex,
        widthPt: ctx.strokeWidth * 0.75,
      };
      if (ctx.strokeDash !== undefined) s.dash = ctx.strokeDash;
      return s;
    };

    if (tag === "rect") {
      const x = ctx.tx + svgNum(attrs.x, 0) * ctx.sx;
      const y = ctx.ty + svgNum(attrs.y, 0) * ctx.sy;
      const w = Math.abs(svgNum(attrs.width, 0) * ctx.sx);
      const h = Math.abs(svgNum(attrs.height, 0) * ctx.sy);
      const rx = svgNum(attrs.rx ?? attrs.ry, 0);
      const fill = hexWithOpacity(ctx.fill, ctx.opacity * ctx.fillOpacity);
      const stroke = buildStroke();
      if (w <= 0 || h <= 0) {
        match = tagRe.exec(cleaned);
        continue;
      }
      if (
        elements.length === 0 &&
        background === undefined &&
        Math.abs(x) < 1 &&
        Math.abs(y) < 1 &&
        Math.abs(w - canvasW) < 2 &&
        Math.abs(h - canvasH) < 2 &&
        fill !== undefined &&
        stroke === undefined
      ) {
        background = fill;
      } else {
        const el: DeckShapeElement = {
          type: "shape",
          shape: rx > 0 ? "roundRect" : "rect",
          x,
          y,
          w,
          h,
          role: "card",
        };
        if (attrs.id) el.id = attrs.id;
        if (fill !== undefined) el.fill = fill;
        if (stroke !== undefined) el.stroke = stroke;
        if (rx > 0) el.radiusPx = rx;
        elements.push(el);
      }
    } else if (tag === "circle" || tag === "ellipse") {
      const cx = ctx.tx + svgNum(attrs.cx, 0) * ctx.sx;
      const cy = ctx.ty + svgNum(attrs.cy, 0) * ctx.sy;
      const rx = Math.abs(
        (tag === "circle" ? svgNum(attrs.r, 0) : svgNum(attrs.rx, 0)) * ctx.sx,
      );
      const ry = Math.abs(
        (tag === "circle" ? svgNum(attrs.r, 0) : svgNum(attrs.ry, 0)) * ctx.sy,
      );
      if (rx > 0 && ry > 0) {
        const fill = hexWithOpacity(ctx.fill, ctx.opacity * ctx.fillOpacity);
        const stroke = buildStroke();
        const el: DeckShapeElement = {
          type: "shape",
          shape: "ellipse",
          x: cx - rx,
          y: cy - ry,
          w: rx * 2,
          h: ry * 2,
          role: "decor",
        };
        if (attrs.id) el.id = attrs.id;
        if (fill !== undefined) el.fill = fill;
        if (stroke !== undefined) el.stroke = stroke;
        elements.push(el);
      }
    } else if (tag === "line") {
      const x1 = ctx.tx + svgNum(attrs.x1, 0) * ctx.sx;
      const y1 = ctx.ty + svgNum(attrs.y1, 0) * ctx.sy;
      const x2 = ctx.tx + svgNum(attrs.x2, 0) * ctx.sx;
      const y2 = ctx.ty + svgNum(attrs.y2, 0) * ctx.sy;
      const stroke = buildStroke();
      if (stroke && (x1 !== x2 || y1 !== y2)) {
        const dx = Math.abs(x2 - x1);
        const dy = Math.abs(y2 - y1);
        const el: DeckShapeElement = {
          type: "shape",
          shape: "line",
          x: Math.min(x1, x2),
          y: Math.min(y1, y2),
          w: Math.max(1, dx),
          h: Math.max(1, dy),
          stroke,
          role: "decor",
        };
        if (dx > 0 && dy > 0 && y2 < y1 !== x2 < x1) {
          el.flipV = true;
        }
        if (attrs.id) el.id = attrs.id;
        elements.push(el);
      }
    } else if (tag === "path") {
      const parsed = parseSvgPathToCustomCommands(attrs.d ?? "", ctx);
      if (parsed) {
        const fill = hexWithOpacity(ctx.fill, ctx.opacity * ctx.fillOpacity);
        const stroke = buildStroke();
        if (fill !== undefined || stroke !== undefined) {
          const el: DeckCustomShapeElement = {
            type: "customShape",
            x: parsed.x,
            y: parsed.y,
            w: parsed.w,
            h: parsed.h,
            pathWidth: parsed.pathWidth,
            pathHeight: parsed.pathHeight,
            commands: parsed.commands,
            role: "decor",
          };
          if (attrs.id) el.id = attrs.id;
          if (fill !== undefined) el.fill = fill;
          if (stroke !== undefined) el.stroke = stroke;
          elements.push(el);
        }
      } else if (attrs.d) {
        warnings.push("Skipped unsupported or empty SVG <path> element.");
      }
    } else if (tag === "polyline") {
      const parsed = parseSvgPointsToCustomCommands(
        attrs.points ?? "",
        false,
        ctx,
      );
      if (parsed) {
        const explicitFill =
          attrs.fill !== undefined
            ? hexWithOpacity(attrs.fill, ctx.opacity * ctx.fillOpacity)
            : undefined;
        const stroke = buildStroke();
        if (explicitFill !== undefined || stroke !== undefined) {
          const el: DeckCustomShapeElement = {
            type: "customShape",
            x: parsed.x,
            y: parsed.y,
            w: parsed.w,
            h: parsed.h,
            pathWidth: parsed.pathWidth,
            pathHeight: parsed.pathHeight,
            commands: parsed.commands,
            role: "decor",
          };
          if (attrs.id) el.id = attrs.id;
          if (explicitFill !== undefined) el.fill = explicitFill;
          if (stroke !== undefined) el.stroke = stroke;
          elements.push(el);
        }
      }
    } else if (tag === "polygon") {
      const parsed = parseSvgPointsToCustomCommands(
        attrs.points ?? "",
        true,
        ctx,
      );
      if (parsed) {
        const fill = hexWithOpacity(ctx.fill, ctx.opacity * ctx.fillOpacity);
        const stroke = buildStroke();
        const el: DeckCustomShapeElement = {
          type: "customShape",
          x: parsed.x,
          y: parsed.y,
          w: parsed.w,
          h: parsed.h,
          pathWidth: parsed.pathWidth,
          pathHeight: parsed.pathHeight,
          commands: parsed.commands,
          role: "decor",
        };
        if (attrs.id) el.id = attrs.id;
        if (fill !== undefined) el.fill = fill;
        if (stroke !== undefined) el.stroke = stroke;
        elements.push(el);
      }
    } else if (tag === "text" && !selfClose) {
      const closeIdx = cleaned.indexOf("</text>", tagRe.lastIndex);
      const inner =
        closeIdx >= 0 ? cleaned.slice(tagRe.lastIndex, closeIdx) : "";
      if (closeIdx >= 0) tagRe.lastIndex = closeIdx + "</text>".length;

      const baseX = ctx.tx + svgNum(attrs.x, 0) * ctx.sx;
      const baseY = ctx.ty + svgNum(attrs.y, 0) * ctx.sy;
      const paragraphs: DeckParagraph[] = [];
      let maxLineW = 0;
      let maxFontPx = ctx.fontSizePx;

      const tspanRe = /<tspan\b([^>]*)>([\s\S]*?)<\/tspan>/gi;
      const tspans: Array<{ attrs: Record<string, string>; text: string }> = [];
      let tm = tspanRe.exec(inner);
      while (tm !== null) {
        tspans.push({
          attrs: parseSvgAttrs(tm[1] ?? ""),
          text: decodeXmlEntities(tm[2] ?? "")
            .replace(/\s+/g, " ")
            .trim(),
        });
        tm = tspanRe.exec(inner);
      }

      const emitLine = (lineText: string, lineCtx: SvgContext): void => {
        if (!lineText) return;
        const bold = isBoldWeight(lineCtx.fontWeight);
        const fill =
          hexWithOpacity(lineCtx.fill, lineCtx.opacity * lineCtx.fillOpacity) ??
          "#0A0A0A";
        maxLineW = Math.max(
          maxLineW,
          estimateSvgTextWidthPx(lineText, lineCtx.fontSizePx, bold),
        );
        maxFontPx = Math.max(maxFontPx, lineCtx.fontSizePx);
        paragraphs.push({
          align:
            lineCtx.textAnchor === "middle"
              ? "center"
              : lineCtx.textAnchor === "end"
                ? "right"
                : "left",
          lineSpacingPct: 120,
          runs: [
            {
              text: lineText,
              sizePt: lineCtx.fontSizePx * 0.75,
              bold,
              color: fill,
              font: resolveFontFamily(
                lineCtx.fontFamily,
                containsCjk(lineText),
              ),
            },
          ],
        });
      };

      if (tspans.length > 0) {
        for (const ts of tspans) {
          emitLine(ts.text, inheritSvgCtx(ctx, ts.attrs));
        }
      } else {
        const plain = decodeXmlEntities(inner.replace(/<[^>]+>/g, ""))
          .replace(/\s+/g, " ")
          .trim();
        emitLine(plain, ctx);
      }

      if (paragraphs.length > 0) {
        const boxW = Math.max(24, Math.ceil(maxLineW * 1.12) + 8);
        const lineHeightPx = maxFontPx * 1.3;
        const boxH = Math.max(
          Math.ceil(maxFontPx * 1.35),
          Math.ceil(paragraphs.length * lineHeightPx),
        );
        const boxX =
          ctx.textAnchor === "middle"
            ? baseX - boxW / 2
            : ctx.textAnchor === "end"
              ? baseX - boxW
              : baseX;
        const boxY =
          ctx.dominantBaseline === "middle" ||
          ctx.dominantBaseline === "central"
            ? baseY - boxH / 2
            : baseY - maxFontPx * 0.92;
        const textEl: DeckTextElement = {
          type: "text",
          x: boxX,
          y: boxY,
          w: boxW,
          h: boxH,
          wrap: false,
          valign: "ctr",
          paragraphs,
        };
        if (attrs.id) textEl.id = attrs.id;
        elements.push(textEl);
      }
    }

    match = tagRe.exec(cleaned);
  }

  const spec: DeckPageSpec = {
    title: meta.title,
    type: meta.type ?? "content",
    layout: meta.layout ?? "svg_compiled",
    size: [canvasW, canvasH],
    elements,
  };
  if (background !== undefined) spec.background = background;
  if (meta.notes !== undefined) spec.notes = meta.notes;
  return { spec, warnings };
}
