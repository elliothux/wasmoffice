/**
 * Native `@wasmoffice/pptx` command compiler for `ResolvedDeckPage`.
 */

import { PX_TO_PT } from "./style.js";
import type {
  DeckChartKind,
  ResolvedChartElement,
  ResolvedCustomShapeElement,
  ResolvedDeckElement,
  ResolvedDeckPage,
  ResolvedShapeElement,
  ResolvedTableElement,
  ResolvedTextElement,
} from "./spec.js";
import { decodeBase64 } from "./session.js";

export type PptxCommandDescriptor =
  | {
      op: "editPptxSlides";
      params: {
        revision: number;
        slide: string;
        change: Record<string, unknown>;
      };
      meta?: { elementId?: string; elementType: string };
    }
  | {
      op: "editPptxObjects";
      params: {
        revision: number;
        change: Record<string, unknown>;
      };
      attachmentBytes?: Uint8Array;
      svgAttachmentBytes?: Uint8Array;
      tableData?: ResolvedTableElement;
      fallback?: {
        kind: "table" | "chart";
        elements: ResolvedDeckElement[];
      };
      meta?: { elementId?: string; elementType: string };
    }
  | {
      op: "editPptxText";
      params: {
        revision: number;
        text: string;
      };
      meta?: { elementId?: string; elementType: string };
    };

export interface CompilePageOptions {
  slideId: string;
  revision: number;
  /** Optional extra scale multiplier applied on top of `PX_TO_PT` (`0.75`). */
  scale?: number;
}

export interface CompilePageResult {
  commands: PptxCommandDescriptor[];
  warnings: string[];
  nextRevision: number;
  sizePt: [number, number];
}

const CHART_KIND_MAP: Record<DeckChartKind, string> = {
  bar: "bar",
  barStacked: "stackedBar",
  percentStackedBar: "percentStackedBar",
  column: "column",
  stackedColumn: "stackedColumn",
  percentStackedColumn: "percentStackedColumn",
  line: "line",
  stackedLine: "stackedLine",
  percentStackedLine: "percentStackedLine",
  area: "area",
  stackedArea: "stackedArea",
  percentStackedArea: "percentStackedArea",
  pie: "pie",
  doughnut: "doughnut",
  scatter: "scatter",
  radar: "radar",
};

function decodeDataUrl(dataUrl: string): Uint8Array | null {
  const match = /^data:image\/(?:png|jpeg|jpg|gif|webp);base64,(.+)$/is.exec(
    dataUrl.trim(),
  );
  if (!match?.[1]) return null;
  try {
    return decodeBase64(match[1]);
  } catch {
    return null;
  }
}

function roundPt(value: number): number {
  return Math.round(value * 100) / 100;
}

function buildChartTsv(chart: ResolvedChartElement): string {
  const header = [
    "Category",
    ...chart.series.map((s) => s.name.replace(/[\t\r\n]/g, " ")),
  ];
  const lines = [header.join("\t")];
  for (let i = 0; i < chart.categories.length; i += 1) {
    const cat = (chart.categories[i] ?? "").replace(/[\t\r\n]/g, " ");
    const vals = chart.series.map((s) => {
      const n = s.values[i];
      return typeof n === "number" && Number.isFinite(n) ? String(n) : "0";
    });
    lines.push([cat, ...vals].join("\t"));
  }
  return lines.join("\n");
}

function buildTableFallbackElements(
  el: ResolvedTableElement,
): ResolvedDeckElement[] {
  const fallback: ResolvedDeckElement[] = [];
  const rowCount = el.rows.length;
  if (rowCount === 0) return fallback;
  const colCount = Math.max(1, ...el.rows.map((r) => r.length));
  const totalColW = el.colWidths?.reduce((a, b) => a + b, 0) ?? colCount;
  const totalRowH = el.rowHeights?.reduce((a, b) => a + b, 0) ?? rowCount;
  let y = el.y;
  for (let r = 0; r < rowCount; r += 1) {
    const row = el.rows[r] ?? [];
    const rh =
      el.rowHeights?.[r] !== undefined
        ? (el.h * (el.rowHeights[r] ?? 1)) / Math.max(1, totalRowH)
        : el.h / rowCount;
    let x = el.x;
    for (let c = 0; c < colCount; c += 1) {
      const cell = row[c];
      const cw =
        el.colWidths?.[c] !== undefined
          ? (el.w * (el.colWidths[c] ?? 1)) / Math.max(1, totalColW)
          : el.w / colCount;
      if (cell) {
        const shape: ResolvedShapeElement = {
          type: "shape",
          shape: "rect",
          x,
          y,
          w: cw,
          h: rh,
          valign: cell.valign,
          insets: { top: 4, right: 6, bottom: 4, left: 6 },
          paragraphs: [
            {
              align: cell.align,
              lineSpacingPct: 115,
              runs: [
                {
                  text: cell.text,
                  sizePt: cell.sizePt,
                  bold: cell.bold,
                  italic: false,
                  color: cell.color,
                  font: cell.font,
                },
              ],
            },
          ],
          role: "content",
        };
        if (cell.fill !== undefined) shape.fill = cell.fill;
        if (el.border !== undefined) shape.stroke = el.border;
        fallback.push(shape);
      }
      x += cw;
    }
    y += rh;
  }
  return fallback;
}

function buildChartFallbackElements(
  el: ResolvedChartElement,
): ResolvedDeckElement[] {
  const fallback: ResolvedDeckElement[] = [
    {
      type: "shape",
      shape: "roundRect",
      x: el.x,
      y: el.y,
      w: el.w,
      h: el.h,
      fill: { hex6: "F4F4F5", opacity: 1 },
      stroke: { color: { hex6: "E4E4E7", opacity: 1 }, widthPt: 0.75 },
      valign: "t",
      insets: { top: 10, right: 12, bottom: 10, left: 12 },
      paragraphs: [],
      role: "card",
    },
  ];
  const titleText = el.title ?? `${el.chart.toUpperCase()} Chart`;
  fallback.push({
    type: "text",
    x: el.x + 14,
    y: el.y + 10,
    w: Math.max(20, el.w - 28),
    h: 26,
    valign: "t",
    wrap: false,
    fit: "none",
    insets: { top: 0, right: 0, bottom: 0, left: 0 },
    paragraphs: [
      {
        align: "left",
        lineSpacingPct: 115,
        runs: [
          {
            text: titleText,
            sizePt: 12,
            bold: true,
            italic: false,
            color: { hex6: "0A0A0A", opacity: 1 },
            font: "Liberation Sans",
          },
        ],
      },
    ],
    role: "content",
  });
  const firstSeries = el.series[0];
  const maxVal = firstSeries
    ? Math.max(1, ...firstSeries.values.map((v) => Math.abs(v)))
    : 1;
  const count = Math.min(el.categories.length, 6);
  const startY = el.y + 44;
  const rowH = count > 0 ? Math.min(28, Math.max(16, (el.h - 56) / count)) : 20;
  const accent = el.colors[0] ?? { hex6: "2563EB", opacity: 1 };
  for (let i = 0; i < count; i += 1) {
    const val = Math.abs(firstSeries?.values[i] ?? 0);
    const barW = Math.max(6, ((el.w - 130) * val) / maxVal);
    fallback.push({
      type: "text",
      x: el.x + 14,
      y: startY + i * rowH,
      w: 88,
      h: rowH - 4,
      valign: "ctr",
      wrap: false,
      fit: "none",
      insets: { top: 0, right: 0, bottom: 0, left: 0 },
      paragraphs: [
        {
          align: "left",
          lineSpacingPct: 100,
          runs: [
            {
              text: el.categories[i] ?? "",
              sizePt: 9,
              bold: false,
              italic: false,
              color: { hex6: "475569", opacity: 1 },
              font: "Liberation Sans",
            },
          ],
        },
      ],
      role: "content",
    });
    fallback.push({
      type: "shape",
      shape: "roundRect",
      x: el.x + 108,
      y: startY + i * rowH + 2,
      w: barW,
      h: Math.max(6, rowH - 8),
      fill: accent,
      valign: "ctr",
      insets: { top: 0, right: 0, bottom: 0, left: 0 },
      paragraphs: [],
      role: "content",
    });
  }
  return fallback;
}

function shapeTextPlain(
  el: ResolvedShapeElement | ResolvedCustomShapeElement | ResolvedTextElement,
): string {
  return el.paragraphs
    .map((p) => p.runs.map((r) => r.text).join(""))
    .join("\n");
}

function buildTextFormatPayload(
  el: ResolvedShapeElement | ResolvedCustomShapeElement | ResolvedTextElement,
): Record<string, unknown> | null {
  const firstRun = el.paragraphs[0]?.runs[0];
  if (!firstRun) return null;
  const format: Record<string, unknown> = {
    font: firstRun.font,
    size: roundPt(firstRun.sizePt),
    bold: firstRun.bold,
    italic: firstRun.italic,
    color: firstRun.color.hex6,
  };
  if (firstRun.spacingPt !== undefined)
    format.spacing = roundPt(firstRun.spacingPt);
  if (firstRun.underline !== undefined) format.underline = firstRun.underline;
  if (firstRun.strike !== undefined) format.strike = firstRun.strike;
  return format;
}

function buildParagraphFormatPayload(
  el: ResolvedShapeElement | ResolvedCustomShapeElement | ResolvedTextElement,
): Record<string, unknown> | null {
  const firstPara = el.paragraphs[0];
  if (!firstPara) return null;
  const format: Record<string, unknown> = {
    line: { unit: "percent", value: roundPt(firstPara.lineSpacingPct) },
  };
  if (firstPara.spaceAfterPt !== undefined) {
    format.after = { unit: "point", value: roundPt(firstPara.spaceAfterPt) };
  }
  if (firstPara.spaceBeforePt !== undefined) {
    format.before = { unit: "point", value: roundPt(firstPara.spaceBeforePt) };
  }
  if (firstPara.bullet === true) {
    format.list = { kind: "bullet", value: "•" };
  } else if (typeof firstPara.bullet === "string") {
    format.list = { kind: "bullet", value: firstPara.bullet };
  }
  if (firstPara.level !== undefined) format.level = firstPara.level;
  return format;
}

/**
 * Compiles a `ResolvedDeckPage` into ordered `@wasmoffice/pptx` command
 * descriptors using native `editPptxSlides`, `editPptxObjects`, and
 * `editPptxText` shapes (all coordinates converted to points, 6-digit hex
 * colors without `#`).
 */
export function compilePageToPptxCommands(
  page: ResolvedDeckPage,
  options: CompilePageOptions,
): CompilePageResult {
  const scale = options.scale ?? 1;
  const factor = PX_TO_PT * scale;
  const warnings: string[] = [];
  const commands: PptxCommandDescriptor[] = [];
  let rev = options.revision;

  const pushSlide = (change: Record<string, unknown>): void => {
    commands.push({
      op: "editPptxSlides",
      params: { revision: rev, slide: options.slideId, change },
    });
    rev += 1;
  };

  const pushObj = (
    change: Record<string, unknown>,
    el: ResolvedDeckElement,
    extra?: {
      attachmentBytes?: Uint8Array;
      svgAttachmentBytes?: Uint8Array;
      tableData?: ResolvedTableElement;
      fallback?: { kind: "table" | "chart"; elements: ResolvedDeckElement[] };
    },
  ): void => {
    const meta: { elementId?: string; elementType: string } = {
      elementType: el.type,
    };
    if (el.id !== undefined) meta.elementId = el.id;
    const cmd: Extract<PptxCommandDescriptor, { op: "editPptxObjects" }> = {
      op: "editPptxObjects",
      params: { revision: rev, change },
      meta,
    };
    if (extra?.attachmentBytes !== undefined) {
      cmd.attachmentBytes = extra.attachmentBytes;
    }
    if (extra?.svgAttachmentBytes !== undefined) {
      cmd.svgAttachmentBytes = extra.svgAttachmentBytes;
    }
    if (extra?.tableData !== undefined) {
      cmd.tableData = extra.tableData;
    }
    if (extra?.fallback !== undefined) {
      cmd.fallback = extra.fallback;
    }
    commands.push(cmd);
    rev += 1;
  };

  // 1. Slide background.
  if (page.background.kind === "solid") {
    pushSlide({
      action: "background",
      value: { kind: "solid", color: page.background.color.hex6 },
    });
  } else {
    const g = page.background.gradient;
    pushSlide({
      action: "background",
      value:
        g.kind === "linear"
          ? {
              kind: "linear",
              stops: g.stops.map((s) => ({
                position: s.position,
                color: s.color,
                opacity: s.opacity,
              })),
              angle: g.angle,
              scaled: g.scaled,
            }
          : {
              kind: "radial",
              stops: g.stops.map((s) => ({
                position: s.position,
                color: s.color,
                opacity: s.opacity,
              })),
            },
    });
  }

  // 2. Speaker notes & transition.
  if (page.notes !== undefined && page.notes.length > 0) {
    pushSlide({ action: "notes", text: page.notes });
  }
  if (page.transition !== undefined) {
    pushSlide({
      action: "transition",
      value: {
        kind: page.transition.kind,
        duration: Math.max(0, Math.round(page.transition.durationMs ?? 500)),
        direction: page.transition.direction ?? "right",
      },
    });
  }

  const emitShapePaintAndText = (
    el: ResolvedShapeElement | ResolvedCustomShapeElement,
    plainText: string,
  ): void => {
    if (el.gradient !== undefined) {
      const g = el.gradient;
      pushObj(
        g.kind === "linear"
          ? {
              action: "gradientFill",
              stops: g.stops.map((s) => ({
                position: s.position,
                color: s.color,
                opacity: s.opacity,
              })),
              angle: g.angle,
              scaled: g.scaled,
            }
          : {
              action: "radialGradientFill",
              stops: g.stops.map((s) => ({
                position: s.position,
                color: s.color,
                opacity: s.opacity,
              })),
            },
        el,
      );
    } else if (el.fill !== undefined) {
      pushObj({ action: "fill", color: el.fill.hex6 }, el);
      const effOpacity = el.fill.opacity * (el.opacity ?? 1);
      if (effOpacity < 0.999) {
        pushObj({ action: "fillOpacity", opacity: roundPt(effOpacity) }, el);
      }
    } else {
      pushObj({ action: "fill", color: null }, el);
    }

    if (el.stroke !== undefined) {
      pushObj(
        {
          action: "stroke",
          color: el.stroke.color.hex6,
          width: roundPt(el.stroke.widthPt),
        },
        el,
      );
      if (el.stroke.color.opacity < 0.999) {
        pushObj(
          {
            action: "strokeOpacity",
            opacity: roundPt(el.stroke.color.opacity),
          },
          el,
        );
      }
      if (el.stroke.dash !== undefined) {
        pushObj({ action: "strokeDash", dash: el.stroke.dash }, el);
      }
    } else {
      pushObj({ action: "stroke", color: null, width: 0 }, el);
    }

    if (el.rot !== undefined && el.rot !== 0) {
      pushObj({ action: "rotate", angle: roundPt(el.rot) }, el);
    }
    if (el.flipH) pushObj({ action: "flip", axis: "horizontal" }, el);
    if (el.flipV) pushObj({ action: "flip", axis: "vertical" }, el);
    if (el.shadow !== undefined) {
      pushObj(
        {
          action: "graphicEffect",
          kind: "outerShdw",
          value: {
            radius: roundPt(el.shadow.radius),
            distance: roundPt(el.shadow.distance),
            direction: roundPt(el.shadow.direction),
            opacity: roundPt(el.shadow.opacity),
            color: el.shadow.color,
          },
        },
        el,
      );
    }
    if (el.type === "shape" && el.headEnd !== undefined) {
      pushObj(
        {
          action: "lineEnd",
          side: "head",
          end: { kind: el.headEnd, width: "med", length: "med" },
        },
        el,
      );
    }
    if (el.type === "shape" && el.tailEnd !== undefined) {
      pushObj(
        {
          action: "lineEnd",
          side: "tail",
          end: { kind: el.tailEnd, width: "med", length: "med" },
        },
        el,
      );
    }

    if (plainText.length > 0) {
      pushObj({ action: "textAnchor", anchor: el.valign }, el);
      pushObj({ action: "textWrap", wrap: true }, el);
      pushObj(
        {
          action: "textInsets",
          left: roundPt(el.insets.left * factor),
          top: roundPt(el.insets.top * factor),
          right: roundPt(el.insets.right * factor),
          bottom: roundPt(el.insets.bottom * factor),
        },
        el,
      );
      const fmt = buildTextFormatPayload(el);
      if (fmt) pushObj({ action: "textFormat", format: fmt }, el);
      const firstPara = el.paragraphs[0];
      if (firstPara) {
        pushObj({ action: "textAlign", alignment: firstPara.align }, el);
        const pFmt = buildParagraphFormatPayload(el);
        if (pFmt) pushObj({ action: "textParagraph", format: pFmt }, el);
      }
    }
    if (el.layer !== undefined) {
      pushObj({ action: "layer", order: el.layer }, el);
    }
  };

  // 3. Elements in bottom-to-top stacking order.
  for (const el of page.elements) {
    const xPt = roundPt(el.x * factor);
    const yPt = roundPt(el.y * factor);
    const wPt = roundPt(el.w * factor);
    const hPt = roundPt(el.h * factor);

    if (el.type === "shape") {
      const plainText = shapeTextPlain(el);
      pushObj(
        {
          action: "insert",
          kind: el.shape,
          x: xPt,
          y: yPt,
          width: wPt,
          height: hPt,
          text: plainText,
        },
        el,
      );
      if (el.shape === "roundRect") {
        const radiusPx = el.radiusPx ?? 12;
        const shortSide = Math.max(1, Math.min(el.w, el.h));
        const adj =
          Math.round(Math.max(0, Math.min(0.5, radiusPx / shortSide)) * 10000) /
          10000;
        pushObj({ action: "shapeAdjustment", name: "adj", value: adj }, el);
      }
      emitShapePaintAndText(el, plainText);
      continue;
    }

    if (el.type === "customShape") {
      const plainText = shapeTextPlain(el);
      pushObj(
        {
          action: "insertCustomShape",
          x: xPt,
          y: yPt,
          width: Math.max(0.1, wPt),
          height: Math.max(0.1, hPt),
          pathWidth: Math.max(1, Math.round(el.pathWidth)),
          pathHeight: Math.max(1, Math.round(el.pathHeight)),
          commands: el.commands,
          text: plainText,
        },
        el,
      );
      emitShapePaintAndText(el, plainText);
      continue;
    }

    if (el.type === "text") {
      const plainText = shapeTextPlain(el);
      pushObj(
        {
          action: "insert",
          kind: "text",
          x: xPt,
          y: yPt,
          width: wPt,
          height: hPt,
          text: plainText,
        },
        el,
      );
      pushObj({ action: "textAnchor", anchor: el.valign }, el);
      pushObj({ action: "textWrap", wrap: el.wrap }, el);
      pushObj({ action: "textFit", fit: el.fit }, el);
      pushObj(
        {
          action: "textInsets",
          left: roundPt(el.insets.left * factor),
          top: roundPt(el.insets.top * factor),
          right: roundPt(el.insets.right * factor),
          bottom: roundPt(el.insets.bottom * factor),
        },
        el,
      );
      const fmt = buildTextFormatPayload(el);
      if (fmt) pushObj({ action: "textFormat", format: fmt }, el);
      const firstPara = el.paragraphs[0];
      if (firstPara) {
        pushObj({ action: "textAlign", alignment: firstPara.align }, el);
        const pFmt = buildParagraphFormatPayload(el);
        if (pFmt) pushObj({ action: "textParagraph", format: pFmt }, el);
      }
      if (el.rot !== undefined && el.rot !== 0) {
        pushObj({ action: "rotate", angle: roundPt(el.rot) }, el);
      }
      continue;
    }

    if (el.type === "table") {
      const rows = el.rows.length;
      const columns = Math.max(1, ...el.rows.map((r) => r.length));
      pushObj(
        {
          action: "insertTable",
          rows,
          columns,
          x: xPt,
          y: yPt,
          width: wPt,
          height: hPt,
        },
        el,
        {
          tableData: el,
          fallback: {
            kind: "table",
            elements: buildTableFallbackElements(el),
          },
        },
      );
      continue;
    }

    if (el.type === "chart") {
      const clampedW = Math.max(180, wPt);
      const clampedH = Math.max(150, hPt);
      if (wPt < 180 || hPt < 150) {
        warnings.push(
          `Chart "${el.title ?? el.id ?? el.chart}" enlarged to minimum PPTX bounds 180x150 pt.`,
        );
      }
      const change: Record<string, unknown> = {
        action: "insertChart",
        kind: CHART_KIND_MAP[el.chart],
        title: (el.title ?? "").replace(/[\r\n]/g, " ").slice(0, 256),
        data: buildChartTsv(el),
        x: xPt,
        y: yPt,
        width: clampedW,
        height: clampedH,
        legend: el.legend,
      };
      if (el.chart === "doughnut") {
        const hole = Math.round(el.holeSizePct ?? 60);
        change.holeSize = Math.max(10, Math.min(90, hole));
      }
      pushObj(change, el, {
        fallback: {
          kind: "chart",
          elements: buildChartFallbackElements(el),
        },
      });
      continue;
    }

    // Image element.
    const bytes =
      el.bytes !== undefined
        ? el.bytes
        : el.dataUrl !== undefined
          ? decodeDataUrl(el.dataUrl)
          : null;
    if (!bytes || bytes.length === 0) {
      warnings.push(
        `Image element "${el.id ?? el.alt ?? "image"}" has no embeddable bytes/dataUrl; skipped.`,
      );
      continue;
    }
    const imgChange: Record<string, unknown> = {
      action: "insertImage",
      bytes,
      x: xPt,
      y: yPt,
      width: wPt,
      height: hPt,
    };
    const imgExtra: {
      attachmentBytes: Uint8Array;
      svgAttachmentBytes?: Uint8Array;
    } = { attachmentBytes: bytes };
    if (el.svgBytes !== undefined && el.svgBytes.length > 0) {
      imgChange.svgBytes = el.svgBytes;
      imgExtra.svgAttachmentBytes = el.svgBytes;
    }
    pushObj(imgChange, el, imgExtra);
    if (el.opacity !== undefined && el.opacity < 0.999) {
      pushObj({ action: "imageOpacity", opacity: roundPt(el.opacity) }, el);
    }
  }

  return {
    commands,
    warnings,
    nextRevision: rev,
    sizePt: [roundPt(page.size[0] * factor), roundPt(page.size[1] * factor)],
  };
}
