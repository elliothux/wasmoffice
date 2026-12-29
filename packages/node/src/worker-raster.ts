import {
  DocumentError,
  isFontPendingResult,
  type FontPendingResult,
} from "@wasmoffice/wasm";
import type { OfficeFormat } from "@wasmoffice/wasm/assets";
import {
  replayScene,
  sceneRegionAt,
  type FlatSceneBuffer,
  type SceneCommandSource,
} from "@wasmoffice/wasm/abi/flat-scene";
import type { FoundationSession } from "@wasmoffice/docx/core";
import type { XlsxQuery, XlsxSession } from "@wasmoffice/xlsx/core";
import type { PptxSession } from "@wasmoffice/pptx/core";
import type { PdfSession } from "@wasmoffice/pdf/core";
import {
  encodePngRgba,
  estimatePngEncodeReserve,
  estimateSceneLayerPeakBytes,
  executeFlatSceneRgba,
  RenderBudgetPool,
  resolveRenderBudgetLimits,
  validateAndEstimateRender,
  WorkingSetTracker,
  type RenderBudgetLimits,
  type WorkingSetLease,
} from "./raster/index.js";
import {
  decodeTargetImages,
  extractImageEntries,
} from "./worker-raster-images.js";

export interface WorkerRenderRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

export type WorkerRenderTarget =
  | {
      readonly kind: "page";
      readonly page: number;
      readonly rect?: WorkerRenderRect | undefined;
    }
  | {
      readonly kind: "slide";
      readonly slide?: number | undefined;
      readonly rect?: WorkerRenderRect | undefined;
    }
  | {
      readonly kind: "sheet";
      readonly sheetId?: string | undefined;
      readonly range?: string | undefined;
      readonly maxRows?: number | undefined;
      readonly maxCols?: number | undefined;
    }
  | {
      readonly kind: "sheetPage";
      readonly sheetId: string;
      readonly page: number;
      readonly range?: string | undefined;
    };

export interface RenderRasterRequest {
  readonly target: WorkerRenderTarget;
  readonly output: "png" | "rgba";
  readonly background: "white" | "transparent";
  readonly scale?: number | undefined;
  readonly maxEdge?: number | undefined;
  readonly strictFonts: boolean;
  readonly allowHidden: boolean;
  readonly limits?: Partial<RenderBudgetLimits> | undefined;
}

export interface WorkerRenderTransform {
  readonly a: number;
  readonly b: number;
  readonly c: number;
  readonly d: number;
  readonly e: number;
  readonly f: number;
}

export interface WorkerFontSubstitution {
  readonly requested: string;
  readonly resolved: string | null;
  readonly reason: string;
}

export interface WorkerRenderDegradation {
  readonly code: string;
  readonly part?: string | undefined;
  readonly object?: string | undefined;
  readonly message: string;
}

export interface RenderRasterReply {
  readonly target: Record<string, unknown>;
  readonly revision: number;
  readonly width: number;
  readonly height: number;
  readonly output: "png" | "rgba";
  readonly background: "white" | "transparent";
  readonly stride: number;
  readonly transform: WorkerRenderTransform;
  readonly fontSubstitutions: readonly WorkerFontSubstitution[];
  readonly degradations: readonly WorkerRenderDegradation[];
  readonly bytes: Uint8Array;
  readonly totalCount?: number | undefined;
  readonly trailingMetadataComplete?: boolean | undefined;
}

export interface WorkerRasterSessionEntry {
  readonly format: OfficeFormat;
  readonly session: FoundationSession | XlsxSession | PptxSession | PdfSession;
  readonly sourceSize: number | undefined;
  xlsxFontContextReady?: boolean;
  xlsxOutlineFetchSeq?: number;
  cachedOutlines?: Map<string, string>;
}

export interface WorkerBudgetLease {
  readonly bytes: number;
  readonly effectiveCap: number;
  readonly availableBytes: number;
  expandTo(targetBytes: number): Promise<void>;
  release(): void;
}

export interface WorkerRasterHost {
  runWithRanges<T>(
    entry: WorkerRasterSessionEntry,
    signal: AbortSignal,
    fn: () => T,
  ): Promise<T>;
  acquireBudget?(
    bytes: number,
    maxPoolBytes: number,
    signal: AbortSignal,
  ): Promise<WorkerBudgetLease>;
}

function checkRenderCancelled(
  signal: AbortSignal,
  cancelFlag: Int32Array | undefined,
): void {
  if (signal.aborted || (cancelFlag && Atomics.load(cancelFlag, 0) !== 0)) {
    throw new DocumentError("aborted", "Operation was aborted", "", -1, "draw");
  }
}

function asRecord(value: unknown, label: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new DocumentError(
      "invalid-scene",
      `Invalid ${label}`,
      "",
      -1,
      "draw",
    );
  }
  return value as Record<string, unknown>;
}

function asFiniteNumber(value: unknown, label: string): number {
  if (typeof value !== "number" || !Number.isFinite(value)) {
    throw new DocumentError(
      "invalid-scene",
      `Invalid ${label}`,
      "",
      -1,
      "draw",
    );
  }
  return value;
}

function normalizeTransform(raw: unknown): WorkerRenderTransform {
  const obj = asRecord(raw, "render transform");
  return {
    a: asFiniteNumber(obj.a, "transform.a"),
    b: asFiniteNumber(obj.b, "transform.b"),
    c: asFiniteNumber(obj.c, "transform.c"),
    d: asFiniteNumber(obj.d, "transform.d"),
    e: asFiniteNumber(obj.e, "transform.e"),
    f: asFiniteNumber(obj.f, "transform.f"),
  };
}

function normalizeFontSubstitutions(
  raw: unknown,
): readonly WorkerFontSubstitution[] {
  if (!Array.isArray(raw)) return [];
  return raw.map((entry) => {
    const obj = asRecord(entry, "fontSubstitution");
    if (typeof obj.requested === "string") {
      return {
        requested: obj.requested,
        resolved: typeof obj.resolved === "string" ? obj.resolved : null,
        reason: typeof obj.reason === "string" ? obj.reason : "",
      };
    }
    const font = typeof obj.font === "string" ? obj.font : "";
    const kind = typeof obj.kind === "string" ? obj.kind : "substituted";
    const message = typeof obj.message === "string" ? obj.message : "";
    return {
      requested: font,
      resolved: kind === "missing" ? null : font,
      reason: message || kind,
    };
  });
}

function normalizeDegradations(
  raw: unknown,
): readonly WorkerRenderDegradation[] {
  if (!Array.isArray(raw)) return [];
  return raw.map((entry) => {
    if (typeof entry === "string") {
      const idx = entry.indexOf(":");
      if (idx > 0) {
        return {
          code: entry.slice(0, idx),
          message: entry.slice(idx + 1).trim() || entry,
        };
      }
      return { code: "degradation", message: entry };
    }
    const obj = asRecord(entry, "degradation");
    const code =
      typeof obj.code === "string"
        ? obj.code
        : typeof obj.kind === "string"
          ? obj.kind
          : "degradation";
    const part =
      typeof obj.part === "string" && obj.part.length > 0
        ? obj.part
        : undefined;
    const object =
      typeof obj.object === "string" && obj.object.length > 0
        ? obj.object
        : undefined;
    const message = typeof obj.message === "string" ? obj.message : "";
    return {
      code,
      ...(part !== undefined ? { part } : {}),
      ...(object !== undefined ? { object } : {}),
      message,
    };
  });
}

function mergeOutlines(raw: unknown, dest: Map<string, string>): void {
  if (!raw) return;
  if (raw instanceof Map) {
    for (const [k, v] of raw) {
      if (typeof k === "string" && typeof v === "string") dest.set(k, v);
    }
    return;
  }
  if (Array.isArray(raw)) {
    for (const entry of raw) {
      if (
        typeof entry === "object" &&
        entry !== null &&
        "key" in entry &&
        "path" in entry &&
        typeof (entry as { key?: unknown }).key === "string" &&
        typeof (entry as { path?: unknown }).path === "string"
      ) {
        dest.set(
          (entry as { key: string }).key,
          (entry as { path: string }).path,
        );
      }
    }
    return;
  }
  if (typeof raw === "object") {
    for (const [k, v] of Object.entries(raw as Record<string, unknown>)) {
      if (typeof v === "string") dest.set(k, v);
    }
  }
}

function toSceneArrayBuffer(bytes: Uint8Array): FlatSceneBuffer {
  if (
    bytes.byteOffset === 0 &&
    bytes.byteLength === bytes.buffer.byteLength &&
    bytes.buffer instanceof ArrayBuffer
  ) {
    return bytes.buffer;
  }
  return bytes.slice().buffer;
}

function collectMissingOutlineKeys(
  sceneBytes: Uint8Array,
  known: ReadonlyMap<string, string>,
): string[] {
  if (sceneBytes.byteLength < 28) return [];
  const missing = new Set<string>();
  const scanSource = (source: SceneCommandSource): void => {
    const isReplay = "rewind" in source;
    if (isReplay) source.rewind();
    for (let i = 0; ; i++) {
      const cmd = isReplay ? source.next() : source[i];
      if (!cmd) break;
      if (cmd.op === "glyphs") {
        for (const [, , , , , glyphs] of cmd.runs) {
          for (const [resource] of glyphs) {
            if (
              typeof resource === "string" &&
              resource.length > 0 &&
              !known.has(resource)
            ) {
              missing.add(resource);
            }
          }
        }
      } else if (
        cmd.op === "layer" ||
        cmd.op === "tile" ||
        cmd.op === "chartTile"
      ) {
        scanSource(cmd.commands);
      } else if (cmd.op === "mask") {
        scanSource(cmd.commands);
        scanSource(cmd.mask);
      }
    }
  };
  try {
    const region = sceneRegionAt(toSceneArrayBuffer(sceneBytes), 0);
    const replay = replayScene(region);
    if (replay) scanSource(replay);
  } catch {
    return [];
  }
  return [...missing];
}

async function ensureXlsxFontContext(
  entry: WorkerRasterSessionEntry,
  request: RenderRasterRequest,
  signal: AbortSignal,
  host: WorkerRasterHost,
): Promise<string | FontPendingResult | undefined> {
  const s = entry.session as XlsxSession;
  let sheetId =
    request.target.kind === "sheet" || request.target.kind === "sheetPage"
      ? request.target.sheetId
      : undefined;
  if (!sheetId) {
    const query = await host.runWithRanges(
      entry,
      signal,
      () => s.execute({ operation: "queryXlsx" }) as XlsxQuery,
    );
    const visible = query.sheets.find((sh) => sh.state === "visible");
    sheetId = visible?.id ?? query.sheets[0]?.id;
  }
  if (!entry.xlsxFontContextReady && sheetId) {
    const vp = await host.runWithRanges(entry, signal, () =>
      s.execute({
        operation: "viewportXlsx",
        sheet: sheetId,
        scrollX: 0,
        scrollY: 0,
        width: 90,
        height: 45,
      }),
    );
    if (isFontPendingResult(vp)) return vp;
    entry.xlsxFontContextReady = true;
    const cache = (entry.cachedOutlines ??= new Map<string, string>());
    mergeOutlines((vp as { outlines?: unknown }).outlines, cache);
  }
  return sheetId;
}

async function resolveMissingOutlines(
  entry: WorkerRasterSessionEntry,
  request: RenderRasterRequest,
  metaTarget: Record<string, unknown>,
  revision: number,
  scene: Uint8Array,
  outlinesMap: Map<string, string>,
  signal: AbortSignal,
  host: WorkerRasterHost,
): Promise<FontPendingResult | undefined> {
  const missing = collectMissingOutlineKeys(scene, outlinesMap);
  if (missing.length === 0) return undefined;
  const cache = (entry.cachedOutlines ??= new Map<string, string>());
  if (entry.format === "docx") {
    const s = entry.session as FoundationSession;
    const page =
      request.target.kind === "page" ? Math.max(0, request.target.page - 1) : 0;
    const layoutRes = await host.runWithRanges(entry, signal, () =>
      s.execute({ operation: "layout", viewPage: page }),
    );
    if (isFontPendingResult(layoutRes)) return layoutRes;
    mergeOutlines((layoutRes as { outlines?: unknown }).outlines, cache);
  } else if (entry.format === "xlsx") {
    const s = entry.session as XlsxSession;
    const sheetId =
      typeof metaTarget.sheetId === "string" ? metaTarget.sheetId : undefined;
    if (sheetId) {
      const refetchWidth = 91 + ((entry.xlsxOutlineFetchSeq ?? 0) & 1);
      entry.xlsxOutlineFetchSeq = (entry.xlsxOutlineFetchSeq ?? 0) + 1;
      const vp = await host.runWithRanges(entry, signal, () =>
        s.execute({
          operation: "viewportXlsx",
          sheet: sheetId,
          scrollX: 0,
          scrollY: 0,
          width: refetchWidth,
          height: 45,
          reveal: false,
        }),
      );
      if (isFontPendingResult(vp)) return vp;
      mergeOutlines((vp as { outlines?: unknown }).outlines, cache);
    }
  } else if (entry.format === "pptx") {
    const s = entry.session as PptxSession;
    const part =
      typeof metaTarget.part === "string" ? metaTarget.part : undefined;
    const res = await host.runWithRanges(entry, signal, () =>
      part
        ? s.execute({
            operation: "previewPptx",
            revision,
            slide: part,
          })
        : s.execute({ operation: "layoutPptx" }),
    );
    if (isFontPendingResult(res)) return res;
    mergeOutlines((res as { outlines?: unknown }).outlines, cache);
  }
  for (const [k, v] of cache) {
    if (!outlinesMap.has(k)) outlinesMap.set(k, v);
  }
  return undefined;
}

function buildTargetLabel(
  format: OfficeFormat,
  target: Record<string, unknown>,
): string {
  const kind = typeof target.kind === "string" ? target.kind : format;
  if (kind === "page") return `${format}:page:${String(target.page ?? 1)}`;
  if (kind === "slide") return `pptx:slide:${String(target.slide ?? 1)}`;
  if (kind === "sheetPage") {
    return `xlsx:sheetPage:${String(target.sheetId ?? "")}:${String(target.page ?? 1)}`;
  }
  return `xlsx:sheet:${String(target.sheetId ?? "")}`;
}

export async function renderTargetInWorker(
  entry: WorkerRasterSessionEntry,
  request: RenderRasterRequest,
  signal: AbortSignal,
  host: WorkerRasterHost,
  cancelFlag?: Int32Array,
): Promise<RenderRasterReply | FontPendingResult> {
  checkRenderCancelled(signal, cancelFlag);
  if (request.output !== "png" && request.output !== "rgba") {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported render output format: ${String(request.output)}`,
      "",
      -1,
      "draw",
    );
  }
  if (request.background !== "white" && request.background !== "transparent") {
    throw new DocumentError(
      "invalid-operation",
      `Unsupported render background: ${String(request.background)}`,
      "",
      -1,
      "draw",
    );
  }

  const requestedLimits = resolveRenderBudgetLimits(request.limits);
  const pdfLimitCap = Math.min(
    requestedLimits.maxWorkingSetBytes,
    requestedLimits.poolMaxWorkingSetBytes,
    0x7fffffff,
  );

  const transparent = request.background === "transparent";
  let xlsxInitSheetId: string | undefined;
  if (entry.format === "xlsx") {
    const initRes = await ensureXlsxFontContext(entry, request, signal, host);
    if (isFontPendingResult(initRes)) return initRes;
    xlsxInitSheetId = initRes;
    checkRenderCancelled(signal, cancelFlag);
  }

  const callRenderTarget = (
    session: {
      callWithPending(request: Record<string, unknown>): unknown;
      takeOutputBytes(slot: number): Uint8Array<ArrayBuffer>;
    },
    command: Record<string, unknown>,
  ):
    | { readonly scene: Uint8Array; readonly meta: unknown }
    | FontPendingResult => {
    const raw = session.callWithPending(command);
    if (isFontPendingResult(raw)) return raw;
    const obj = asRecord(raw, "render target result");
    const scene =
      obj.flatScene instanceof ArrayBuffer
        ? new Uint8Array(obj.flatScene)
        : typeof obj.sceneSlot === "number" && obj.sceneSlot >= 0
          ? session.takeOutputBytes(obj.sceneSlot)
          : new Uint8Array();
    return { scene, meta: obj.meta };
  };

  const rawResult = await host.runWithRanges(entry, signal, () => {
    switch (entry.format) {
      case "docx": {
        if (request.target.kind !== "page") {
          throw new DocumentError(
            "invalid-operation",
            `DOCX render requires a "page" target`,
            "",
            -1,
            "draw",
          );
        }
        const s = entry.session as FoundationSession;
        return callRenderTarget(s, {
          operation: "renderDocxTarget",
          page: request.target.page,
          ...(request.target.rect !== undefined
            ? { rect: request.target.rect }
            : {}),
          transparent,
          strictFonts: request.strictFonts,
        });
      }
      case "xlsx": {
        const s = entry.session as XlsxSession;
        if (request.target.kind === "sheet") {
          const sheetId = request.target.sheetId ?? xlsxInitSheetId;
          return callRenderTarget(s, {
            operation: "renderXlsxTarget",
            ...(sheetId !== undefined ? { sheetId } : {}),
            ...(request.target.range !== undefined
              ? { range: request.target.range }
              : {}),
            allowHidden: request.allowHidden,
            transparent,
            strictFonts: request.strictFonts,
            ...(request.target.maxRows !== undefined
              ? { maxRows: request.target.maxRows }
              : {}),
            ...(request.target.maxCols !== undefined
              ? { maxCols: request.target.maxCols }
              : {}),
          });
        }
        if (request.target.kind === "sheetPage") {
          return callRenderTarget(s, {
            operation: "renderXlsxTarget",
            sheetId: request.target.sheetId,
            page: request.target.page,
            ...(request.target.range !== undefined
              ? { range: request.target.range }
              : {}),
            allowHidden: request.allowHidden,
            transparent,
            strictFonts: request.strictFonts,
          });
        }
        throw new DocumentError(
          "invalid-operation",
          `XLSX render requires a "sheet" or "sheetPage" target`,
          "",
          -1,
          "draw",
        );
      }
      case "pptx": {
        if (request.target.kind !== "slide") {
          throw new DocumentError(
            "invalid-operation",
            `PPTX render requires a "slide" target`,
            "",
            -1,
            "draw",
          );
        }
        const s = entry.session as PptxSession;
        return callRenderTarget(s, {
          operation: "renderPptxTarget",
          ...(request.target.slide !== undefined
            ? { slide: request.target.slide }
            : {}),
          ...(request.target.rect !== undefined
            ? { rect: request.target.rect }
            : {}),
          allowHidden: request.allowHidden,
          transparent,
          strictFonts: request.strictFonts,
        });
      }
      case "pdf": {
        if (request.target.kind !== "page") {
          throw new DocumentError(
            "invalid-operation",
            `PDF render requires a "page" target`,
            "",
            -1,
            "draw",
          );
        }
        const s = entry.session as PdfSession;
        return callRenderTarget(s, {
          operation: "renderPdfTarget",
          page: request.target.page,
          ...(request.target.rect !== undefined
            ? { rect: request.target.rect }
            : {}),
          transparent,
          strictFonts: request.strictFonts,
          maxImageBytes: pdfLimitCap,
          maxSceneBytes: pdfLimitCap,
          deferFlateDecode: true,
        });
      }
    }
  });
  if (isFontPendingResult(rawResult)) return rawResult;
  const rawMeta =
    entry.format === "pdf" &&
    typeof rawResult.meta === "object" &&
    rawResult.meta !== null &&
    !Array.isArray(rawResult.meta)
      ? (rawResult.meta as Record<string, unknown>)
      : undefined;
  const pdfLayoutId =
    typeof rawMeta?.layoutId === "number" &&
    Number.isSafeInteger(rawMeta.layoutId) &&
    rawMeta.layoutId >= 0
      ? rawMeta.layoutId
      : undefined;
  let pdfLayoutReleased = false;
  const releasePdfLayout = (): void => {
    if (pdfLayoutId === undefined || pdfLayoutReleased) return;
    const s = entry.session as PdfSession;
    try {
      s.execute({ operation: "releasePdfView", layoutId: pdfLayoutId });
      pdfLayoutReleased = true;
    } catch {
      // Ignore secondary cleanup error.
    }
  };
  try {
    checkRenderCancelled(signal, cancelFlag);

    const scene = rawResult.scene;
    const meta = asRecord(rawResult.meta, "render target metadata");
    const metaTarget = asRecord(meta.target, "render target descriptor");
    const logicalWidth = asFiniteNumber(meta.width, "render width");
    const logicalHeight = asFiniteNumber(meta.height, "render height");
    if (logicalWidth <= 0 || logicalHeight <= 0) {
      throw new DocumentError(
        "empty-target",
        "Render target has empty bounds or does not intersect page",
        "",
        -1,
        "draw",
      );
    }
    const revision = asFiniteNumber(meta.revision, "render revision");
    const metaTransform = normalizeTransform(meta.transform);
    const fontSubstitutions = normalizeFontSubstitutions(
      meta.fontSubstitutions,
    );
    const degradations = normalizeDegradations(meta.degradations);
    const imageEntries = extractImageEntries(meta.images, meta.imageDimensions);
    const targetLabel = buildTargetLabel(entry.format, metaTarget);

    let pixelWidth: number;
    let pixelHeight: number;
    let useExplicitSize = false;
    let scaleFactor = request.scale ?? 1;
    if (request.maxEdge !== undefined) {
      if (!Number.isFinite(request.maxEdge) || request.maxEdge <= 0) {
        throw new DocumentError(
          "invalid-operation",
          `Render maxEdge must be a positive finite number (got ${request.maxEdge})`,
          "",
          -1,
          "draw",
        );
      }
      if (
        request.scale !== undefined &&
        (!Number.isFinite(request.scale) || request.scale <= 0)
      ) {
        throw new DocumentError(
          "invalid-operation",
          `Render scale must be a positive finite number (got ${request.scale})`,
          "",
          -1,
          "draw",
        );
      }
      const maxLogical = Math.max(logicalWidth, logicalHeight);
      scaleFactor = Math.min(request.scale ?? 1, request.maxEdge / maxLogical);
      const maxEdgeInt = Math.max(1, Math.floor(request.maxEdge));
      pixelWidth = Math.max(
        1,
        Math.min(maxEdgeInt, Math.round(logicalWidth * scaleFactor)),
      );
      pixelHeight = Math.max(
        1,
        Math.min(maxEdgeInt, Math.round(logicalHeight * scaleFactor)),
      );
      useExplicitSize = true;
    } else {
      if (!Number.isFinite(scaleFactor) || scaleFactor <= 0) {
        throw new DocumentError(
          "invalid-operation",
          `Render scale must be a positive finite number (got ${scaleFactor})`,
          "",
          -1,
          "draw",
        );
      }
      pixelWidth = Math.max(1, Math.ceil(logicalWidth * scaleFactor));
      pixelHeight = Math.max(1, Math.ceil(logicalHeight * scaleFactor));
    }

    const estimate = validateAndEstimateRender(pixelWidth, pixelHeight, {
      limits: requestedLimits,
      output: request.output,
      extraBytes: scene.byteLength,
    });
    const lease: WorkerBudgetLease = host.acquireBudget
      ? await host.acquireBudget(
          estimate.workingSetBytes,
          estimate.limits.poolMaxWorkingSetBytes,
          signal,
        )
      : await (async (): Promise<WorkerBudgetLease> => {
          const poolLease = await new RenderBudgetPool(
            estimate.limits.poolMaxWorkingSetBytes,
          ).acquire(estimate.workingSetBytes, signal);
          return {
            get bytes(): number {
              return poolLease.bytes;
            },
            get effectiveCap(): number {
              return poolLease.effectiveCap;
            },
            get availableBytes(): number {
              return Math.max(0, poolLease.effectiveCap - poolLease.bytes);
            },
            async expandTo(targetBytes: number): Promise<void> {
              if (targetBytes <= poolLease.bytes) return;
              poolLease.expand(targetBytes - poolLease.bytes);
            },
            release(): void {
              poolLease.release();
            },
          };
        })();
    const effectiveWorkingSetLimit = Math.min(
      estimate.limits.maxWorkingSetBytes,
      estimate.limits.poolMaxWorkingSetBytes,
      lease.effectiveCap,
    );
    const tracker = new WorkingSetTracker(
      effectiveWorkingSetLimit,
      targetLabel,
    );
    let sceneLease: WorkingSetLease | undefined;
    const imageLeases: WorkingSetLease[] = [];
    try {
      sceneLease = tracker.reserve(scene.byteLength, "scene");
      checkRenderCancelled(signal, cancelFlag);
      const outlinesMap = new Map<string, string>(entry.cachedOutlines);
      mergeOutlines(meta.outlines, outlinesMap);
      const pendingOutlines = await resolveMissingOutlines(
        entry,
        request,
        metaTarget,
        revision,
        scene,
        outlinesMap,
        signal,
        host,
      );
      if (pendingOutlines !== undefined) {
        releasePdfLayout();
        return pendingOutlines;
      }
      checkRenderCancelled(signal, cancelFlag);

      const images = await decodeTargetImages(
        entry,
        imageEntries,
        metaTarget,
        revision,
        signal,
        host,
        tracker,
        lease,
        estimate.surfaceBytes,
        imageLeases,
        cancelFlag,
        pdfLayoutId,
      );
      releasePdfLayout();
      checkRenderCancelled(signal, cancelFlag);

      const layerPeakBytes = estimateSceneLayerPeakBytes(
        scene,
        estimate.width,
        estimate.height,
        useExplicitSize
          ? undefined
          : { scaleX: scaleFactor, scaleY: scaleFactor },
      );
      const preExecBase =
        tracker.liveBytes > Number.MAX_SAFE_INTEGER - estimate.surfaceBytes
          ? Number.MAX_SAFE_INTEGER
          : tracker.liveBytes + estimate.surfaceBytes;
      const preExecNeeded =
        preExecBase > Number.MAX_SAFE_INTEGER - layerPeakBytes
          ? Number.MAX_SAFE_INTEGER
          : preExecBase + layerPeakBytes;
      await lease.expandTo(preExecNeeded);
      checkRenderCancelled(signal, cancelFlag);

      const rendered = executeFlatSceneRgba(scene, {
        ...(useExplicitSize
          ? { width: estimate.width, height: estimate.height }
          : { scale: scaleFactor }),
        background: request.background,
        images,
        outlines: outlinesMap,
        target: targetLabel,
        limits: estimate.limits,
        output: request.output,
        tracker,
        sceneAlreadyTracked: true,
        signal,
        cancelFlag,
      });
      let bytes: Uint8Array;
      try {
        checkRenderCancelled(signal, cancelFlag);
        if (request.output === "png") {
          let pngReserve: number;
          try {
            pngReserve = estimatePngEncodeReserve(
              rendered.width,
              rendered.height,
            );
          } catch (error) {
            throw new DocumentError(
              "limit-exceeded",
              error instanceof Error
                ? error.message
                : "PNG working-set reserve overflows budget",
              targetLabel,
              -1,
              "draw",
            );
          }
          const pngNeeded =
            tracker.liveBytes > Number.MAX_SAFE_INTEGER - pngReserve
              ? Number.MAX_SAFE_INTEGER
              : tracker.liveBytes + pngReserve;
          await lease.expandTo(pngNeeded);
          const pngBytes = encodePngRgba(
            rendered.width,
            rendered.height,
            rendered.rgba,
            {
              checkCancelled: () => checkRenderCancelled(signal, cancelFlag),
              tracker,
            },
          );
          if (pngBytes.byteLength > estimate.maxOutputBytes) {
            throw new DocumentError(
              "limit-exceeded",
              `Encoded PNG bytes ${pngBytes.byteLength} exceeds maxOutputBytes ${estimate.maxOutputBytes}`,
              targetLabel,
              -1,
              "draw",
            );
          }
          bytes = new Uint8Array(pngBytes);
        } else {
          if (rendered.rgba.byteLength > estimate.maxOutputBytes) {
            throw new DocumentError(
              "limit-exceeded",
              `RGBA output bytes ${rendered.rgba.byteLength} exceeds maxOutputBytes ${estimate.maxOutputBytes}`,
              targetLabel,
              -1,
              "draw",
            );
          }
          bytes = rendered.rgba;
        }
      } finally {
        rendered.release();
      }
      checkRenderCancelled(signal, cancelFlag);

      const sx = useExplicitSize ? estimate.width / logicalWidth : scaleFactor;
      const sy = useExplicitSize
        ? estimate.height / logicalHeight
        : scaleFactor;
      const transform: WorkerRenderTransform = {
        a: sx * metaTransform.a,
        b: sy * metaTransform.b,
        c: sx * metaTransform.c,
        d: sy * metaTransform.d,
        e: sx * metaTransform.e,
        f: sy * metaTransform.f,
      };

      const totalCount =
        typeof meta.pageCount === "number"
          ? meta.pageCount
          : typeof metaTarget.pageCount === "number"
            ? metaTarget.pageCount
            : typeof meta.slideCount === "number"
              ? meta.slideCount
              : undefined;

      return {
        target: metaTarget,
        revision,
        width: estimate.width,
        height: estimate.height,
        output: request.output,
        background: request.background,
        stride: estimate.stride,
        transform,
        fontSubstitutions,
        degradations,
        bytes,
        ...(totalCount !== undefined ? { totalCount } : {}),
        ...(typeof meta.trailingMetadataComplete === "boolean"
          ? { trailingMetadataComplete: meta.trailingMetadataComplete }
          : {}),
      };
    } finally {
      for (const imgLease of imageLeases) imgLease.release();
      sceneLease?.release();
      lease.release();
    }
  } finally {
    releasePdfLayout();
  }
}
