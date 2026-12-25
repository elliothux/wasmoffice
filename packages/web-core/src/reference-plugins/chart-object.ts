import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  encodeRgbaToPng,
  validateCustomObjectGeometry,
  validateCustomObjectId,
  validateCustomObjectPayloadJson,
  validateVectorScene,
  type CustomObjectEditContext,
  type CustomObjectEditResult,
  type CustomObjectFormat,
  type CustomObjectGeometry,
  type CustomObjectInfo,
  type CustomObjectPlugin,
  type UpsertCustomObjectWireRequest,
  type VectorSceneOp,
} from "../custom-objects.js";

export type ChartObjectKind = "bar" | "line";

export interface ChartObjectPayload {
  readonly title: string;
  readonly kind: ChartObjectKind;
  readonly labels: readonly string[];
  readonly values: readonly number[];
  readonly color?: string | undefined;
  readonly subtitle?: string | undefined;
}

export interface ChartObjectPluginOptions {
  readonly pluginId?: string | undefined;
  readonly namespace?: string | undefined;
  readonly version?: string | undefined;
  readonly onEdit?: (
    payload: ChartObjectPayload,
    object: CustomObjectInfo,
    context: CustomObjectEditContext,
  ) => ChartObjectPayload | null | Promise<ChartObjectPayload | null>;
}

export interface ChartObjectPluginHandle {
  readonly plugin: CustomObjectPlugin;
  createObjectInput(params: {
    readonly objectId: string;
    readonly payload: ChartObjectPayload;
    readonly geometry: CustomObjectGeometry;
    readonly widthPx?: number | undefined;
    readonly heightPx?: number | undefined;
  }): Omit<UpsertCustomObjectWireRequest, "revision">;
}

const maxSeriesPoints = 64;
const maxTitleLength = 160;
const maxLabelLength = 64;
const defaultColor = "#2563EB";
const allFormats: readonly CustomObjectFormat[] = [
  "docx",
  "xlsx",
  "pptx",
  "pdf",
];

function isHexRgb(value: string): boolean {
  return /^#[0-9a-fA-F]{6}$/.test(value);
}

function parseHexRgb(hex: string): readonly [number, number, number] {
  const safe = isHexRgb(hex) ? hex : defaultColor;
  return [
    Number.parseInt(safe.slice(1, 3), 16),
    Number.parseInt(safe.slice(3, 5), 16),
    Number.parseInt(safe.slice(5, 7), 16),
  ];
}

function rejectChart(message: string): DocumentError {
  return new DocumentError("invalid-operation", message, "", -1);
}

export function parseChartObjectPayload(
  payloadJson: string,
): ChartObjectPayload {
  validateCustomObjectPayloadJson(payloadJson);
  const raw: unknown = JSON.parse(payloadJson);
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    throw rejectChart("Chart payload must be a JSON object");
  }
  const rec = raw as Record<string, unknown>;
  const title = rec["title"];
  const kind = rec["kind"];
  const labels = rec["labels"];
  const values = rec["values"];
  const color = rec["color"];
  const subtitle = rec["subtitle"];
  if (
    typeof title !== "string" ||
    !title.length ||
    title.length > maxTitleLength
  ) {
    throw rejectChart("Chart title must be 1..160 characters");
  }
  if (kind !== "bar" && kind !== "line") {
    throw rejectChart("Chart kind must be bar or line");
  }
  if (
    !Array.isArray(labels) ||
    !Array.isArray(values) ||
    labels.length === 0 ||
    labels.length > maxSeriesPoints ||
    labels.length !== values.length
  ) {
    throw rejectChart("Chart labels and values must match length in 1..64");
  }
  const parsedLabels: string[] = [];
  for (const label of labels) {
    if (typeof label !== "string" || label.length > maxLabelLength) {
      throw rejectChart("Chart label must be a string up to 64 characters");
    }
    parsedLabels.push(label);
  }
  const parsedValues: number[] = [];
  for (const value of values) {
    if (typeof value !== "number" || !Number.isFinite(value)) {
      throw rejectChart("Chart values must be finite numbers");
    }
    parsedValues.push(value);
  }
  if (color !== undefined && (typeof color !== "string" || !isHexRgb(color))) {
    throw rejectChart("Chart color must be a #RRGGBB hex string");
  }
  if (
    subtitle !== undefined &&
    (typeof subtitle !== "string" || subtitle.length > maxTitleLength)
  ) {
    throw rejectChart("Chart subtitle must be a string up to 160 characters");
  }
  return {
    title,
    kind,
    labels: parsedLabels,
    values: parsedValues,
    ...(color !== undefined ? { color } : {}),
    ...(subtitle !== undefined ? { subtitle } : {}),
  };
}

export function serializeChartObjectPayload(
  payload: ChartObjectPayload,
): string {
  const json = JSON.stringify({
    title: payload.title,
    kind: payload.kind,
    labels: [...payload.labels],
    values: [...payload.values],
    ...(payload.color !== undefined ? { color: payload.color } : {}),
    ...(payload.subtitle !== undefined ? { subtitle: payload.subtitle } : {}),
  });
  parseChartObjectPayload(json);
  return json;
}

function seriesBounds(values: readonly number[]): {
  readonly min: number;
  readonly max: number;
  readonly span: number;
} {
  let min = 0;
  let max = 0;
  for (const value of values) {
    if (value < min) min = value;
    if (value > max) max = value;
  }
  const span = Math.max(1e-6, max - min);
  return { min, max, span };
}

function buildChartVectorScene(
  payload: ChartObjectPayload,
  width: number,
  height: number,
): readonly VectorSceneOp[] {
  const w = Math.max(1, Math.min(10_000, width));
  const h = Math.max(1, Math.min(10_000, height));
  const padX = Math.max(6, Math.round(w * 0.1));
  const padTop = Math.max(12, Math.round(h * 0.22));
  const padBottom = Math.max(8, Math.round(h * 0.16));
  const plotW = Math.max(1, w - padX * 2);
  const plotH = Math.max(1, h - padTop - padBottom);
  const accent = payload.color ?? defaultColor;
  const { min, span } = seriesBounds(payload.values);
  const zeroY = padTop + plotH - ((0 - min) / span) * plotH;

  const ops: VectorSceneOp[] = [
    {
      op: "rect",
      x: 0,
      y: 0,
      width: w,
      height: h,
      fill: "#FFFFFF",
      stroke: "#CBD5E1",
      strokeWidth: 1,
      rx: 4,
      ry: 4,
    },
    {
      op: "text",
      text: payload.title,
      x: padX,
      y: Math.max(10, Math.round(padTop * 0.65)),
      fontSize: Math.max(8, Math.min(18, Math.round(h * 0.09))),
      fill: "#0F172A",
    },
    {
      op: "line",
      x1: padX,
      y1: padTop,
      x2: padX,
      y2: padTop + plotH,
      stroke: "#64748B",
      strokeWidth: 1,
    },
    {
      op: "line",
      x1: padX,
      y1: zeroY,
      x2: padX + plotW,
      y2: zeroY,
      stroke: "#64748B",
      strokeWidth: 1,
    },
  ];

  const count = payload.values.length;
  const slotW = plotW / count;
  if (payload.kind === "bar") {
    const barW = Math.max(1, slotW * 0.62);
    for (let i = 0; i < count; i++) {
      const value = payload.values[i]!;
      const valueY = padTop + plotH - ((value - min) / span) * plotH;
      const y = Math.min(valueY, zeroY);
      const barH = Math.max(0.5, Math.abs(zeroY - valueY));
      const x = padX + i * slotW + (slotW - barW) / 2;
      ops.push({
        op: "rect",
        x: Math.round(x * 100) / 100,
        y: Math.round(y * 100) / 100,
        width: Math.round(barW * 100) / 100,
        height: Math.round(barH * 100) / 100,
        fill: accent,
      });
    }
  } else {
    const segments: string[] = [];
    const markers: VectorSceneOp[] = [];
    for (let i = 0; i < count; i++) {
      const value = payload.values[i]!;
      const cx = padX + i * slotW + slotW / 2;
      const cy = padTop + plotH - ((value - min) / span) * plotH;
      const rx = Math.round(cx * 100) / 100;
      const ry = Math.round(cy * 100) / 100;
      segments.push(`${i === 0 ? "M" : "L"}${rx} ${ry}`);
      markers.push({
        op: "circle",
        cx: rx,
        cy: ry,
        r: Math.max(1.5, Math.min(4, Math.min(w, h) * 0.025)),
        fill: accent,
      });
    }
    ops.push({
      op: "path",
      d: segments.join(" "),
      fill: "none",
      stroke: accent,
      strokeWidth: 2,
    });
    for (const marker of markers) ops.push(marker);
  }

  validateVectorScene(ops);
  return ops;
}

function setPixel(
  rgba: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  r: number,
  g: number,
  b: number,
): void {
  const ix = Math.round(x);
  const iy = Math.round(y);
  if (ix < 0 || iy < 0 || ix >= width || iy >= height) return;
  const idx = (iy * width + ix) * 4;
  rgba[idx] = r;
  rgba[idx + 1] = g;
  rgba[idx + 2] = b;
  rgba[idx + 3] = 255;
}

function fillRect(
  rgba: Uint8Array,
  width: number,
  height: number,
  x: number,
  y: number,
  w: number,
  h: number,
  r: number,
  g: number,
  b: number,
): void {
  const x0 = Math.max(0, Math.floor(x));
  const y0 = Math.max(0, Math.floor(y));
  const x1 = Math.min(width, Math.ceil(x + w));
  const y1 = Math.min(height, Math.ceil(y + h));
  for (let py = y0; py < y1; py++) {
    for (let px = x0; px < x1; px++) {
      const idx = (py * width + px) * 4;
      rgba[idx] = r;
      rgba[idx + 1] = g;
      rgba[idx + 2] = b;
      rgba[idx + 3] = 255;
    }
  }
}

function drawLine(
  rgba: Uint8Array,
  width: number,
  height: number,
  x0: number,
  y0: number,
  x1: number,
  y1: number,
  r: number,
  g: number,
  b: number,
): void {
  let ix0 = Math.round(x0);
  let iy0 = Math.round(y0);
  const ix1 = Math.round(x1);
  const iy1 = Math.round(y1);
  const dx = Math.abs(ix1 - ix0);
  const dy = -Math.abs(iy1 - iy0);
  const sx = ix0 < ix1 ? 1 : -1;
  const sy = iy0 < iy1 ? 1 : -1;
  let err = dx + dy;
  for (;;) {
    setPixel(rgba, width, height, ix0, iy0, r, g, b);
    if (ix0 === ix1 && iy0 === iy1) break;
    const e2 = 2 * err;
    if (e2 >= dy) {
      err += dy;
      ix0 += sx;
    }
    if (e2 <= dx) {
      err += dx;
      iy0 += sy;
    }
  }
}

function renderChartFallbackPng(
  payload: ChartObjectPayload,
  widthPx: number,
  heightPx: number,
): Uint8Array {
  const width = Math.max(8, Math.min(1024, Math.round(widthPx)));
  const height = Math.max(8, Math.min(1024, Math.round(heightPx)));
  const rgba = new Uint8Array(width * height * 4);
  rgba.fill(255);
  // Subtle frame border.
  drawLine(rgba, width, height, 0, 0, width - 1, 0, 203, 213, 225);
  drawLine(
    rgba,
    width,
    height,
    0,
    height - 1,
    width - 1,
    height - 1,
    203,
    213,
    225,
  );
  drawLine(rgba, width, height, 0, 0, 0, height - 1, 203, 213, 225);
  drawLine(
    rgba,
    width,
    height,
    width - 1,
    0,
    width - 1,
    height - 1,
    203,
    213,
    225,
  );

  const padX = Math.max(2, Math.round(width * 0.1));
  const padTop = Math.max(2, Math.round(height * 0.2));
  const padBottom = Math.max(2, Math.round(height * 0.15));
  const plotW = Math.max(1, width - padX * 2);
  const plotH = Math.max(1, height - padTop - padBottom);
  const [ar, ag, ab] = parseHexRgb(payload.color ?? defaultColor);
  const { min, span } = seriesBounds(payload.values);
  const zeroY = padTop + plotH - ((0 - min) / span) * plotH;

  drawLine(
    rgba,
    width,
    height,
    padX,
    padTop,
    padX,
    padTop + plotH,
    100,
    116,
    139,
  );
  drawLine(
    rgba,
    width,
    height,
    padX,
    zeroY,
    padX + plotW,
    zeroY,
    100,
    116,
    139,
  );

  const count = payload.values.length;
  const slotW = plotW / count;
  if (payload.kind === "bar") {
    const barW = Math.max(1, slotW * 0.62);
    for (let i = 0; i < count; i++) {
      const value = payload.values[i]!;
      const valueY = padTop + plotH - ((value - min) / span) * plotH;
      const y = Math.min(valueY, zeroY);
      const barH = Math.max(1, Math.abs(zeroY - valueY));
      const x = padX + i * slotW + (slotW - barW) / 2;
      fillRect(rgba, width, height, x, y, barW, barH, ar, ag, ab);
    }
  } else {
    let prevX = 0;
    let prevY = 0;
    for (let i = 0; i < count; i++) {
      const value = payload.values[i]!;
      const cx = padX + i * slotW + slotW / 2;
      const cy = padTop + plotH - ((value - min) / span) * plotH;
      if (i > 0)
        drawLine(rgba, width, height, prevX, prevY, cx, cy, ar, ag, ab);
      fillRect(rgba, width, height, cx - 1, cy - 1, 3, 3, ar, ag, ab);
      prevX = cx;
      prevY = cy;
    }
  }

  return encodeRgbaToPng(width, height, rgba);
}

/** Deterministic custom chart object plugin reusable across DOCX, XLSX, PPTX, and PDF. */
export function createChartObjectPlugin(
  options?: ChartObjectPluginOptions,
): ChartObjectPluginHandle {
  const pluginId = options?.pluginId ?? "wasmoffice.ref.chart";
  const namespace = options?.namespace ?? "ref.chart";
  const version = options?.version ?? "1.0.0";
  validateCustomObjectId(pluginId, "pluginId");
  validateCustomObjectId(namespace, "namespace");
  validateCustomObjectId(version, "version");

  const plugin: CustomObjectPlugin = {
    pluginId,
    namespace,
    version,
    displayName: "Reference Chart",
    supportedFormats: allFormats,
    renderFallback(payloadJson, widthPx, heightPx) {
      return renderChartFallbackPng(
        parseChartObjectPayload(payloadJson),
        widthPx,
        heightPx,
      );
    },
    renderVectorScene(payloadJson, width, height) {
      return buildChartVectorScene(
        parseChartObjectPayload(payloadJson),
        width,
        height,
      );
    },
    async edit(object, context): Promise<CustomObjectEditResult | null> {
      const current = parseChartObjectPayload(object.payloadJson);
      const next = options?.onEdit
        ? await options.onEdit(current, object, context)
        : current;
      if (next === null) return null;
      const payloadJson = serializeChartObjectPayload(next);
      return {
        version,
        payloadJson,
        geometry: object.geometry,
        vectorScene: buildChartVectorScene(
          next,
          object.geometry.width,
          object.geometry.height,
        ),
        fallbackPng: renderChartFallbackPng(
          next,
          object.widthPx || object.geometry.width,
          object.heightPx || object.geometry.height,
        ),
      };
    },
  };

  return {
    plugin,
    createObjectInput({ objectId, payload, geometry, widthPx, heightPx }) {
      validateCustomObjectId(objectId, "objectId");
      validateCustomObjectGeometry(geometry);
      const payloadJson = serializeChartObjectPayload(payload);
      const vectorScene = buildChartVectorScene(
        payload,
        geometry.width,
        geometry.height,
      );
      const bytes = renderChartFallbackPng(
        payload,
        widthPx ?? geometry.width,
        heightPx ?? geometry.height,
      );
      return {
        pluginId,
        namespace,
        objectId,
        version,
        payloadJson,
        geometry,
        vectorScene,
        bytes,
      };
    },
  };
}
