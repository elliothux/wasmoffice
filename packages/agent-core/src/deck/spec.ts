/**
 * Style resolution and flex container flattening for declarative `DeckPageSpec`.
 */

import {
  DEFAULT_DECK_SIZE_PX,
  MAX_TEXT_PT,
  containsCjk,
  parseHexColor,
  resolveFontFamily,
  type DeckBoxStroke,
  type DeckBoxStyle,
  type DeckGradient,
  type DeckStyle,
  type DeckTextStyle,
} from "./style.js";
import type {
  DeckElement,
  DeckInsets,
  DeckInsetsInput,
  DeckPageSpec,
  DeckParagraph,
  ResolvePageSpecResult,
  ResolvedBackground,
  ResolvedChartElement,
  ResolvedColor,
  ResolvedCustomShapeElement,
  ResolvedDeckElement,
  ResolvedDeckPage,
  ResolvedGradient,
  ResolvedGradientStop,
  ResolvedImageElement,
  ResolvedParagraph,
  ResolvedShapeElement,
  ResolvedStroke,
  ResolvedTableCell,
  ResolvedTableElement,
  ResolvedTextElement,
  ResolvedTextRun,
} from "./spec-types.js";

export * from "./spec-types.js";
export { compileSvgToPageSpec } from "./svg-compiler.js";

function normalizeInsets(
  input: DeckInsetsInput | undefined,
  fallback = 0,
): DeckInsets {
  if (input === undefined) {
    return { top: fallback, right: fallback, bottom: fallback, left: fallback };
  }
  if (typeof input === "number") {
    const v = Number.isFinite(input) && input >= 0 ? input : fallback;
    return { top: v, right: v, bottom: v, left: v };
  }
  return {
    top: Math.max(0, Number.isFinite(input[0]) ? input[0] : fallback),
    right: Math.max(0, Number.isFinite(input[1]) ? input[1] : fallback),
    bottom: Math.max(0, Number.isFinite(input[2]) ? input[2] : fallback),
    left: Math.max(0, Number.isFinite(input[3]) ? input[3] : fallback),
  };
}

function resolveColorToken(
  token: string,
  style: DeckStyle,
  warnings: string[],
  where: string,
): ResolvedColor {
  const trimmed = token.trim();
  const named = style.colors[trimmed];
  const raw = named ?? trimmed;
  const parsed = parseHexColor(raw);
  if (parsed) return parsed;
  warnings.push(`${where}: unknown color "${token}", defaulting to text color`);
  return (
    parseHexColor(style.colors.text ?? "#0A0A0A") ?? {
      hex6: "0A0A0A",
      opacity: 1,
    }
  );
}

function resolveGradient(
  gradient: DeckGradient,
  style: DeckStyle,
  warnings: string[],
  where: string,
): ResolvedGradient {
  const stops: ResolvedGradientStop[] = gradient.stops.map((stop, idx) => {
    const color = resolveColorToken(
      stop.color,
      style,
      warnings,
      `${where}.stops[${idx}]`,
    );
    const position = Math.max(
      0,
      Math.min(1, Number.isFinite(stop.position) ? stop.position : 0),
    );
    const opacity =
      stop.opacity !== undefined
        ? Math.max(0, Math.min(1, stop.opacity))
        : color.opacity;
    return { position, color: color.hex6, opacity };
  });
  stops.sort((a, b) => a.position - b.position);
  if (stops.length < 2) {
    const first = stops[0] ?? { position: 0, color: "0A0A0A", opacity: 1 };
    stops.push({ ...first, position: 1 });
  }
  if (gradient.kind === "linear") {
    const angle =
      gradient.angle !== undefined && Number.isFinite(gradient.angle)
        ? ((gradient.angle % 360) + 360) % 360
        : 0;
    return {
      kind: "linear",
      stops,
      angle,
      scaled: gradient.scaled ?? true,
    };
  }
  return { kind: "radial", stops };
}

function resolveStroke(
  stroke: DeckBoxStroke,
  dashOverride: DeckBoxStroke["dash"] | undefined,
  style: DeckStyle,
  warnings: string[],
  where: string,
): ResolvedStroke {
  const out: ResolvedStroke = {
    color: resolveColorToken(stroke.color, style, warnings, `${where}.stroke`),
    widthPt: Math.max(0, Number.isFinite(stroke.widthPt) ? stroke.widthPt : 1),
  };
  const dash = dashOverride ?? stroke.dash;
  if (dash !== undefined) out.dash = dash;
  return out;
}

function resolveFontToken(
  token: string | undefined,
  sampleText: string,
  style: DeckStyle,
): string {
  const slotOrFamily =
    token !== undefined
      ? (style.fonts[token] ?? token)
      : (style.fonts.body ?? "Liberation Sans");
  return resolveFontFamily(slotOrFamily, containsCjk(sampleText));
}

function resolveTextStyleRef(
  name: string | undefined,
  style: DeckStyle,
  warnings: string[],
  where: string,
): DeckTextStyle {
  if (name === undefined) return {};
  const found = style.text[name];
  if (!found) {
    warnings.push(`${where}: unknown text style "${name}"`);
    return {};
  }
  return found;
}

function resolveBoxStyleRef(
  name: string | undefined,
  style: DeckStyle,
  warnings: string[],
  where: string,
): DeckBoxStyle {
  if (name === undefined) return {};
  const found = style.boxes[name];
  if (!found) {
    warnings.push(`${where}: unknown box style "${name}"`);
    return {};
  }
  return found;
}

function assertFiniteRect(
  x: number,
  y: number,
  w: number,
  h: number,
  allowLineZero: boolean,
  where: string,
): void {
  if (
    !Number.isFinite(x) ||
    !Number.isFinite(y) ||
    !Number.isFinite(w) ||
    !Number.isFinite(h)
  ) {
    throw new Error(
      `${where}: coordinates and dimensions must be finite numbers`,
    );
  }
  if (allowLineZero) {
    if (w < 0 || h < 0 || w + h <= 0) {
      throw new Error(
        `${where}: line dimensions must be non-negative with w + h > 0`,
      );
    }
  } else if (w <= 0 || h <= 0) {
    throw new Error(`${where}: width and height must be positive`);
  }
}

function resolveParagraphList(
  rawParagraphs: DeckParagraph[] | undefined,
  rawText: string | undefined,
  base: DeckTextStyle,
  bulletDefault: boolean | string | undefined,
  spaceAfterDefault: number | undefined,
  style: DeckStyle,
  warnings: string[],
  where: string,
): ResolvedParagraph[] {
  const source: DeckParagraph[] = rawParagraphs
    ? rawParagraphs
    : rawText !== undefined
      ? rawText.split("\n").map((line) => ({ runs: [{ text: line }] }))
      : [];

  return source.map((para, pIdx) => {
    const runs: ResolvedTextRun[] = para.runs.map((run, rIdx) => {
      const ref = resolveTextStyleRef(
        run.style,
        style,
        warnings,
        `${where}.p${pIdx}.r${rIdx}`,
      );
      const sizeRaw = run.sizePt ?? ref.sizePt ?? base.sizePt ?? 12.5;
      const sizePt = Math.min(
        Math.max(Number.isFinite(sizeRaw) ? sizeRaw : 12.5, 6),
        MAX_TEXT_PT,
      );
      const colorToken =
        run.color ?? ref.color ?? base.color ?? style.colors.text ?? "#0A0A0A";
      const out: ResolvedTextRun = {
        text: run.text,
        sizePt,
        bold: run.bold ?? ref.bold ?? base.bold ?? false,
        italic: run.italic ?? ref.italic ?? base.italic ?? false,
        color: resolveColorToken(
          colorToken,
          style,
          warnings,
          `${where}.p${pIdx}.r${rIdx}`,
        ),
        font: resolveFontToken(
          run.font ?? ref.font ?? base.font,
          run.text,
          style,
        ),
      };
      const spacing = run.spacingPt ?? ref.spacingPt ?? base.spacingPt;
      if (spacing !== undefined && Number.isFinite(spacing))
        out.spacingPt = spacing;
      if (run.underline !== undefined) out.underline = run.underline;
      if (run.strike !== undefined) out.strike = run.strike;
      return out;
    });
    const out: ResolvedParagraph = {
      runs,
      align: para.align ?? base.align ?? "left",
      lineSpacingPct: para.lineSpacingPct ?? base.lineSpacingPct ?? 125,
    };
    const after = para.spaceAfterPt ?? spaceAfterDefault;
    if (after !== undefined && Number.isFinite(after)) out.spaceAfterPt = after;
    if (
      para.spaceBeforePt !== undefined &&
      Number.isFinite(para.spaceBeforePt)
    ) {
      out.spaceBeforePt = para.spaceBeforePt;
    }
    const bullet = para.bullet ?? bulletDefault;
    if (bullet !== undefined) out.bullet = bullet;
    if (para.level !== undefined) out.level = para.level;
    return out;
  });
}

function isLineLikeShape(preset: string): boolean {
  return (
    preset === "line" ||
    preset === "lineInv" ||
    (preset.includes("Connector") && !preset.startsWith("flowChart"))
  );
}

/**
 * Resolves named styles, colors, fonts, shorthand text, and flattens `row`/`column`
 * flex containers into positioned `ResolvedDeckElement[]`.
 */
export function resolvePageSpec(
  spec: DeckPageSpec,
  style: DeckStyle,
  outlineSize?: readonly [number, number],
): ResolvePageSpecResult {
  const warnings: string[] = [];
  const size: readonly [number, number] =
    spec.size ?? outlineSize ?? DEFAULT_DECK_SIZE_PX;
  assertFiniteRect(0, 0, size[0], size[1], false, "page.size");

  let background: ResolvedBackground;
  if (spec.background === undefined) {
    const typeBg =
      style.backgrounds[spec.type] ?? style.colors.background ?? "#FFFFFF";
    background = {
      kind: "solid",
      color: resolveColorToken(typeBg, style, warnings, "page.background"),
    };
  } else if (typeof spec.background === "string") {
    const mapped = style.backgrounds[spec.background] ?? spec.background;
    background = {
      kind: "solid",
      color: resolveColorToken(mapped, style, warnings, "page.background"),
    };
  } else {
    background = {
      kind: "gradient",
      gradient: resolveGradient(
        spec.background.gradient,
        style,
        warnings,
        "page.background",
      ),
    };
  }

  const out: ResolvedDeckElement[] = [];

  const emitElement = (
    el: DeckElement,
    where: string,
    inheritedRedacted: boolean,
    inheritedTainted: boolean,
  ): void => {
    const redacted = el.redacted === true || inheritedRedacted;
    const hiddenTainted = el.hiddenTainted === true || inheritedTainted;

    if (el.type === "row" || el.type === "column") {
      const box = resolveBoxStyleRef(el.boxStyle, style, warnings, where);
      const pad = normalizeInsets(el.padding ?? box.paddingPx, 0);
      const gap = Math.max(
        0,
        Number.isFinite(el.gap) ? el.gap : (box.gapPx ?? 12),
      );
      const containerH =
        el.h ?? Math.max(40, size[1] - el.y - style.margins.bottom);
      assertFiniteRect(el.x, el.y, el.w, containerH, false, where);

      const fillToken = el.fill ?? box.fill;
      const strokeSpec = el.stroke ?? box.stroke;
      const radiusPx = el.radiusPx ?? el.radius ?? box.radiusPx;
      if (
        fillToken !== undefined ||
        strokeSpec !== undefined ||
        box.gradient !== undefined
      ) {
        const bgShape: ResolvedShapeElement = {
          type: "shape",
          shape: radiusPx !== undefined && radiusPx > 0 ? "roundRect" : "rect",
          x: el.x,
          y: el.y,
          w: el.w,
          h: containerH,
          valign: "ctr",
          insets: { top: 0, right: 0, bottom: 0, left: 0 },
          paragraphs: [],
          role: el.role ?? "card",
        };
        if (el.id !== undefined) bgShape.id = `${el.id}__bg`;
        if (
          radiusPx !== undefined &&
          Number.isFinite(radiusPx) &&
          radiusPx > 0
        ) {
          bgShape.radiusPx = radiusPx;
        }
        if (fillToken !== undefined) {
          bgShape.fill = resolveColorToken(
            fillToken,
            style,
            warnings,
            `${where}.fill`,
          );
        }
        if (box.gradient !== undefined) {
          bgShape.gradient = resolveGradient(
            box.gradient,
            style,
            warnings,
            `${where}.gradient`,
          );
        }
        if (strokeSpec !== undefined) {
          bgShape.stroke = resolveStroke(
            strokeSpec,
            undefined,
            style,
            warnings,
            where,
          );
        }
        if (redacted) bgShape.redacted = true;
        if (hiddenTainted) bgShape.hiddenTainted = true;
        out.push(bgShape);
      }

      const count = el.children.length;
      if (count === 0) return;
      const innerX = el.x + pad.left;
      const innerY = el.y + pad.top;
      const innerW = Math.max(1, el.w - pad.left - pad.right);
      const innerH = Math.max(1, containerH - pad.top - pad.bottom);
      const isRow = el.type === "row";
      const totalGap = gap * Math.max(0, count - 1);
      const available = Math.max(1, (isRow ? innerW : innerH) - totalGap);
      const weights =
        el.weights && el.weights.length === count
          ? el.weights.map((wt) => (Number.isFinite(wt) && wt > 0 ? wt : 1))
          : el.children.map(() => 1);
      const sumWeights = weights.reduce((acc, v) => acc + v, 0);

      let cursor = isRow ? innerX : innerY;
      for (let i = 0; i < count; i += 1) {
        const child = el.children[i];
        if (!child) continue;
        const wt = weights[i] ?? 1;
        const span = (available * wt) / sumWeights;
        const positioned: DeckElement = isRow
          ? { ...child, x: cursor, y: innerY, w: span, h: innerH }
          : { ...child, x: innerX, y: cursor, w: innerW, h: span };
        emitElement(positioned, `${where}.${i}`, redacted, hiddenTainted);
        cursor += span + gap;
      }
      return;
    }

    if (el.type === "shape") {
      const preset = el.shape || "rect";
      assertFiniteRect(el.x, el.y, el.w, el.h, isLineLikeShape(preset), where);
      const box = resolveBoxStyleRef(el.boxStyle, style, warnings, where);
      const shapeName =
        preset === "rect" && (el.radiusPx ?? el.radius ?? box.radiusPx ?? 0) > 0
          ? "roundRect"
          : preset;
      const textBase = resolveTextStyleRef(el.style, style, warnings, where);
      const radiusPx = el.radiusPx ?? el.radius ?? box.radiusPx;
      const defaultInsets =
        el.insets !== undefined || box.paddingPx !== undefined
          ? normalizeInsets(el.insets ?? box.paddingPx, 6)
          : el.h <= 38
            ? { top: 2, right: 6, bottom: 2, left: 6 }
            : { top: 6, right: 6, bottom: 6, left: 6 };
      const resolved: ResolvedShapeElement = {
        type: "shape",
        shape: shapeName,
        x: el.x,
        y: el.y,
        w: el.w,
        h: el.h,
        valign: el.valign ?? "ctr",
        insets: defaultInsets,
        paragraphs: resolveParagraphList(
          el.paragraphs,
          el.text,
          textBase,
          undefined,
          undefined,
          style,
          warnings,
          where,
        ),
        role: el.role ?? "content",
      };
      if (el.id !== undefined) resolved.id = el.id;
      if (radiusPx !== undefined && Number.isFinite(radiusPx) && radiusPx > 0) {
        resolved.radiusPx = radiusPx;
      }
      const fillToken = el.fill ?? box.fill;
      if (fillToken !== undefined && fillToken !== "none") {
        resolved.fill = resolveColorToken(
          fillToken,
          style,
          warnings,
          `${where}.fill`,
        );
      }
      const grad = el.gradient ?? box.gradient;
      if (grad !== undefined) {
        resolved.gradient = resolveGradient(
          grad,
          style,
          warnings,
          `${where}.gradient`,
        );
      }
      const strokeSpec = el.stroke ?? box.stroke;
      if (strokeSpec !== undefined) {
        resolved.stroke = resolveStroke(
          strokeSpec,
          el.dash,
          style,
          warnings,
          where,
        );
      }
      const opacity = el.opacity ?? box.opacity;
      if (opacity !== undefined && Number.isFinite(opacity)) {
        resolved.opacity = Math.max(0, Math.min(1, opacity));
      }
      if (el.rot !== undefined && Number.isFinite(el.rot))
        resolved.rot = el.rot;
      if (el.flipH !== undefined) resolved.flipH = el.flipH;
      if (el.flipV !== undefined) resolved.flipV = el.flipV;
      if (el.shadow === true) {
        resolved.shadow = {
          radius: 10,
          distance: 3,
          direction: 90,
          opacity: 0.12,
          color: "0F172A",
        };
      } else if (el.shadow && typeof el.shadow === "object") {
        const sc = resolveColorToken(
          el.shadow.color ?? "#0F172A",
          style,
          warnings,
          `${where}.shadow.color`,
        );
        resolved.shadow = {
          radius: Math.max(0, Math.min(200, el.shadow.radius ?? 10)),
          distance: Math.max(0, Math.min(200, el.shadow.distance ?? 3)),
          direction: (((el.shadow.direction ?? 90) % 360) + 360) % 360,
          opacity: Math.max(0, Math.min(1, el.shadow.opacity ?? 0.14)),
          color: sc.hex6,
        };
      }
      if (el.headEnd !== undefined) resolved.headEnd = el.headEnd;
      if (el.tailEnd !== undefined) resolved.tailEnd = el.tailEnd;
      if (el.layer !== undefined) resolved.layer = el.layer;
      if (redacted) resolved.redacted = true;
      if (hiddenTainted) resolved.hiddenTainted = true;
      out.push(resolved);
      return;
    }

    if (el.type === "customShape") {
      assertFiniteRect(el.x, el.y, el.w, el.h, false, where);
      if (
        !Number.isFinite(el.pathWidth) ||
        !Number.isFinite(el.pathHeight) ||
        el.pathWidth < 1 ||
        el.pathHeight < 1 ||
        !Array.isArray(el.commands) ||
        el.commands.length === 0
      ) {
        warnings.push(`${where}: invalid customShape geometry skipped`);
        return;
      }
      const box = resolveBoxStyleRef(el.boxStyle, style, warnings, where);
      const textBase = resolveTextStyleRef(el.style, style, warnings, where);
      const defaultInsets =
        el.insets !== undefined || box.paddingPx !== undefined
          ? normalizeInsets(el.insets ?? box.paddingPx, 6)
          : { top: 4, right: 4, bottom: 4, left: 4 };
      const resolved: ResolvedCustomShapeElement = {
        type: "customShape",
        x: el.x,
        y: el.y,
        w: el.w,
        h: el.h,
        pathWidth: Math.max(1, Math.round(el.pathWidth)),
        pathHeight: Math.max(1, Math.round(el.pathHeight)),
        commands: el.commands.map((cmd) => ({ ...cmd })),
        valign: el.valign ?? "ctr",
        insets: defaultInsets,
        paragraphs: resolveParagraphList(
          el.paragraphs,
          el.text,
          textBase,
          undefined,
          undefined,
          style,
          warnings,
          where,
        ),
        role: el.role ?? "decor",
      };
      if (el.id !== undefined) resolved.id = el.id;
      const fillToken = el.fill ?? box.fill;
      if (fillToken !== undefined && fillToken !== "none") {
        resolved.fill = resolveColorToken(
          fillToken,
          style,
          warnings,
          `${where}.fill`,
        );
      }
      const grad = el.gradient ?? box.gradient;
      if (grad !== undefined) {
        resolved.gradient = resolveGradient(
          grad,
          style,
          warnings,
          `${where}.gradient`,
        );
      }
      const strokeSpec = el.stroke ?? box.stroke;
      if (strokeSpec !== undefined) {
        resolved.stroke = resolveStroke(
          strokeSpec,
          el.dash,
          style,
          warnings,
          where,
        );
      }
      const opacity = el.opacity ?? box.opacity;
      if (opacity !== undefined && Number.isFinite(opacity)) {
        resolved.opacity = Math.max(0, Math.min(1, opacity));
      }
      if (el.rot !== undefined && Number.isFinite(el.rot))
        resolved.rot = el.rot;
      if (el.flipH !== undefined) resolved.flipH = el.flipH;
      if (el.flipV !== undefined) resolved.flipV = el.flipV;
      if (el.shadow === true) {
        resolved.shadow = {
          radius: 10,
          distance: 3,
          direction: 90,
          opacity: 0.12,
          color: "0F172A",
        };
      } else if (el.shadow && typeof el.shadow === "object") {
        const sc = resolveColorToken(
          el.shadow.color ?? "#0F172A",
          style,
          warnings,
          `${where}.shadow.color`,
        );
        resolved.shadow = {
          radius: Math.max(0, Math.min(200, el.shadow.radius ?? 10)),
          distance: Math.max(0, Math.min(200, el.shadow.distance ?? 3)),
          direction: (((el.shadow.direction ?? 90) % 360) + 360) % 360,
          opacity: Math.max(0, Math.min(1, el.shadow.opacity ?? 0.14)),
          color: sc.hex6,
        };
      }
      if (el.layer !== undefined) resolved.layer = el.layer;
      if (redacted) resolved.redacted = true;
      if (hiddenTainted) resolved.hiddenTainted = true;
      out.push(resolved);
      return;
    }

    if (el.type === "text") {
      assertFiniteRect(el.x, el.y, el.w, el.h, false, where);
      const ref = resolveTextStyleRef(el.style, style, warnings, where);
      const mergedBase: DeckTextStyle = {
        ...ref,
        ...(el.sizePt !== undefined ? { sizePt: el.sizePt } : {}),
        ...(el.color !== undefined ? { color: el.color } : {}),
        ...(el.bold !== undefined ? { bold: el.bold } : {}),
        ...(el.italic !== undefined ? { italic: el.italic } : {}),
        ...(el.font !== undefined ? { font: el.font } : {}),
        ...(el.align !== undefined ? { align: el.align } : {}),
        ...(el.lineSpacingPct !== undefined
          ? { lineSpacingPct: el.lineSpacingPct }
          : {}),
        ...(el.spacingPt !== undefined ? { spacingPt: el.spacingPt } : {}),
      };
      const resolved: ResolvedTextElement = {
        type: "text",
        x: el.x,
        y: el.y,
        w: el.w,
        h: el.h,
        valign: el.valign ?? "t",
        wrap: el.wrap ?? true,
        fit: el.fit ?? "none",
        insets: normalizeInsets(el.insets, 0),
        paragraphs: resolveParagraphList(
          el.paragraphs,
          el.text,
          mergedBase,
          el.bullet,
          el.spaceAfterPt,
          style,
          warnings,
          where,
        ),
        role: el.role ?? "content",
      };
      if (el.id !== undefined) resolved.id = el.id;
      if (el.rot !== undefined && Number.isFinite(el.rot))
        resolved.rot = el.rot;
      if (el.field !== undefined) resolved.field = el.field;
      if (redacted) resolved.redacted = true;
      if (hiddenTainted) resolved.hiddenTainted = true;
      out.push(resolved);
      return;
    }

    if (el.type === "table") {
      assertFiniteRect(el.x, el.y, el.w, el.h, false, where);
      const baseRef = resolveTextStyleRef(el.style, style, warnings, where);
      const headerFill =
        el.headerFill !== undefined
          ? resolveColorToken(
              el.headerFill,
              style,
              warnings,
              `${where}.headerFill`,
            )
          : undefined;
      const headerColor =
        el.headerColor !== undefined
          ? resolveColorToken(
              el.headerColor,
              style,
              warnings,
              `${where}.headerColor`,
            )
          : undefined;
      const stripeFill =
        el.stripeFill !== undefined
          ? resolveColorToken(
              el.stripeFill,
              style,
              warnings,
              `${where}.stripeFill`,
            )
          : undefined;
      const defaultColor = resolveColorToken(
        baseRef.color ?? style.colors.text ?? "#0A0A0A",
        style,
        warnings,
        where,
      );
      const defaultSize = el.sizePt ?? baseRef.sizePt ?? 10.5;
      const rows: ResolvedTableCell[][] = el.rows.map((row, rIdx) =>
        row.map((cell, cIdx) => {
          const isObj = typeof cell === "object";
          const text = isObj ? cell.text : cell;
          const isHeader = rIdx === 0 && headerFill !== undefined;
          const isStripe =
            rIdx > 0 && rIdx % 2 === 0 && stripeFill !== undefined;
          const resolvedCell: ResolvedTableCell = {
            text,
            color:
              isObj && cell.color !== undefined
                ? resolveColorToken(
                    cell.color,
                    style,
                    warnings,
                    `${where}.r${rIdx}c${cIdx}`,
                  )
                : isHeader && headerColor !== undefined
                  ? headerColor
                  : defaultColor,
            bold: isObj && cell.bold !== undefined ? cell.bold : isHeader,
            align: isObj && cell.align !== undefined ? cell.align : "left",
            valign: isObj && cell.valign !== undefined ? cell.valign : "ctr",
            sizePt:
              isObj && cell.sizePt !== undefined ? cell.sizePt : defaultSize,
            font: resolveFontToken(
              (isObj ? cell.font : undefined) ?? el.font ?? baseRef.font,
              text,
              style,
            ),
          };
          if (isObj && cell.fill !== undefined) {
            resolvedCell.fill = resolveColorToken(
              cell.fill,
              style,
              warnings,
              `${where}.r${rIdx}c${cIdx}.fill`,
            );
          } else if (isHeader && headerFill !== undefined) {
            resolvedCell.fill = headerFill;
          } else if (isStripe && stripeFill !== undefined) {
            resolvedCell.fill = stripeFill;
          }
          return resolvedCell;
        }),
      );
      const resolved: ResolvedTableElement = {
        type: "table",
        x: el.x,
        y: el.y,
        w: el.w,
        h: el.h,
        rows,
      };
      if (el.id !== undefined) resolved.id = el.id;
      if (el.colWidths !== undefined) resolved.colWidths = [...el.colWidths];
      if (el.rowHeights !== undefined) resolved.rowHeights = [...el.rowHeights];
      if (el.border !== undefined) {
        resolved.border = resolveStroke(
          el.border,
          undefined,
          style,
          warnings,
          where,
        );
      }
      if (redacted) resolved.redacted = true;
      if (hiddenTainted) resolved.hiddenTainted = true;
      out.push(resolved);
      return;
    }

    if (el.type === "chart") {
      assertFiniteRect(el.x, el.y, el.w, el.h, false, where);
      const paletteTokens = el.colors ?? [
        style.colors.accent ?? "#2563EB",
        style.colors.primary ?? "#0F172A",
        style.colors.accent2 ?? "#059669",
        style.colors.muted ?? "#6B7280",
      ];
      const colors = paletteTokens.map((token, idx) =>
        resolveColorToken(token, style, warnings, `${where}.colors[${idx}]`),
      );
      const defaultLegend =
        el.chart === "pie" || el.chart === "doughnut" ? "right" : "bottom";
      const resolved: ResolvedChartElement = {
        type: "chart",
        chart: el.chart,
        x: el.x,
        y: el.y,
        w: el.w,
        h: el.h,
        categories: [...el.categories],
        series: el.series.map((s) => ({ name: s.name, values: [...s.values] })),
        colors,
        legend: el.legend ?? defaultLegend,
      };
      if (el.id !== undefined) resolved.id = el.id;
      if (el.title !== undefined) resolved.title = el.title;
      if (el.holeSizePct !== undefined) resolved.holeSizePct = el.holeSizePct;
      if (redacted) resolved.redacted = true;
      if (hiddenTainted) resolved.hiddenTainted = true;
      out.push(resolved);
      return;
    }

    if (el.type === "image") {
      assertFiniteRect(el.x, el.y, el.w, el.h, false, where);
      const resolved: ResolvedImageElement = {
        type: "image",
        x: el.x,
        y: el.y,
        w: el.w,
        h: el.h,
      };
      if (el.id !== undefined) resolved.id = el.id;
      if (el.bytes !== undefined) resolved.bytes = el.bytes.slice();
      if (el.svgBytes !== undefined) resolved.svgBytes = el.svgBytes.slice();
      if (el.dataUrl !== undefined) resolved.dataUrl = el.dataUrl;
      if (el.alt !== undefined) resolved.alt = el.alt;
      if (el.opacity !== undefined && Number.isFinite(el.opacity)) {
        resolved.opacity = Math.max(0, Math.min(1, el.opacity));
      }
      if (redacted) resolved.redacted = true;
      if (hiddenTainted) resolved.hiddenTainted = true;
      out.push(resolved);
      return;
    }

    if (el.type === "icon") {
      assertFiniteRect(el.x, el.y, el.w, el.h, false, where);
      warnings.push(
        `${where}: unexpanded icon element "${el.icon}" skipped during pure spec resolution`,
      );
      if (el.badgeFill !== undefined && el.badgeFill !== "none") {
        const badge: ResolvedShapeElement = {
          type: "shape",
          shape: "roundRect",
          x: el.x,
          y: el.y,
          w: el.w,
          h: el.h,
          valign: "ctr",
          insets: { top: 0, right: 0, bottom: 0, left: 0 },
          radiusPx: el.badgeRadiusPx ?? Math.round(Math.min(el.w, el.h) * 0.25),
          fill: resolveColorToken(
            el.badgeFill,
            style,
            warnings,
            `${where}.badgeFill`,
          ),
          paragraphs: [],
          role: el.role ?? "decor",
        };
        if (el.id !== undefined) badge.id = `${el.id}__badge`;
        if (el.badgeStroke !== undefined) {
          badge.stroke = resolveStroke(
            el.badgeStroke,
            undefined,
            style,
            warnings,
            `${where}.badgeStroke`,
          );
        }
        if (redacted) badge.redacted = true;
        if (hiddenTainted) badge.hiddenTainted = true;
        out.push(badge);
      }
    }
  };

  for (let i = 0; i < spec.elements.length; i += 1) {
    const el = spec.elements[i];
    if (el) {
      emitElement(
        el,
        `element ${i}`,
        spec.redacted === true,
        spec.hiddenTainted === true,
      );
    }
  }

  const page: ResolvedDeckPage = {
    title: spec.title,
    type: spec.type,
    layout: spec.layout,
    size,
    background,
    elements: out,
  };
  if (spec.notes !== undefined) page.notes = spec.notes;
  if (spec.transition !== undefined) page.transition = spec.transition;
  if (spec.redacted === true) page.redacted = true;
  if (spec.hiddenTainted === true) page.hiddenTainted = true;
  return { page, warnings };
}
