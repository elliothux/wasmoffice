export type VelloBackendKind = "webgl2" | "cpu";

export type FaultHookKind = "none" | "alloc" | "draw" | "commit";

export type WoscResourceKind = "FontFace" | "GlyphOutline" | "Image";

export interface WoscResourceRef {
  readonly id: bigint;
  readonly version: bigint;
  readonly kind: WoscResourceKind;
}

/**
 * Instance contract matching `VelloWebHost` in `wasmoffice_raster.d.ts`.
 */
export interface WasmVelloWebHostInstance {
  apply_wosc_frame(frame_bytes: Uint8Array, expected_epoch: number): string;
  backend_name(): string;
  commit_staged_presentation(expected_epoch: number): string;
  device_epoch(): number;
  discard_staged_presentation(): void;
  dispose(): void;
  free(): void;
  is_paused(): boolean;
  present_staged_to_2d_context(ctx: CanvasRenderingContext2D): number;
  present_to_2d_context(ctx: CanvasRenderingContext2D): number;
  presented_doc_version(): bigint;
  presented_generation(): bigint;
  publish_staged_webgl2(): string;
  read_presented_rgba(): Uint8Array;
  rebuild_cpu(ctx: CanvasRenderingContext2D): number;
  rebuild_webgl2(canvas: HTMLCanvasElement): void;
  register_font_ttf(
    face_id: bigint,
    face_version: bigint,
    ttf_bytes: Uint8Array,
  ): void;
  register_image_rgba(
    image_id: bigint,
    image_version: bigint,
    width: number,
    height: number,
    rgba: Uint8Array,
  ): void;
  resident_nodes(): number;
  set_asset_budget(max_image_bytes: number, max_glyph_entries: number): void;
  set_fault_hook?(kind: string, region_id: bigint): void;
  simulate_device_lost(): void;
  stage_wosc_frame(frame_bytes: Uint8Array, expected_epoch: number): string;
}

/**
 * Static factory contract matching `typeof VelloWebHost` in `wasmoffice_raster.d.ts`.
 */
export interface WasmVelloWebHostConstructor {
  build_test_scene_wosc?(
    kind: string,
    generation: bigint,
    doc_version: bigint,
  ): Uint8Array;
  new_cpu(width: number, height: number): WasmVelloWebHostInstance;
  new_webgl2(
    canvas: HTMLCanvasElement,
    width: number,
    height: number,
  ): WasmVelloWebHostInstance;
  probe_webgl2_canvas?(
    canvas: HTMLCanvasElement,
    width: number,
    height: number,
  ): boolean;
}

/**
 * Module namespace contract matching the `wasm-pack` output of `wasmoffice-raster`.
 */
export interface WasmRasterModule {
  readonly VelloWebHost: WasmVelloWebHostConstructor;
  readonly wasmoffice_raster_wosc_version?: (() => number) | undefined;
}

export type VelloApplyOutcome =
  | {
      readonly status: "Applied";
      readonly generation: bigint;
      readonly docVersion: bigint;
      readonly residentNodes: number;
      readonly dirtyTiles: number;
      readonly totalTiles: number;
      readonly redrawnPixels: number;
      readonly gpuRedrawnPixels: number;
      readonly copiedBytes: number;
      readonly prepareVisitedNodes: number;
      /** Draw-order membership mutations (insert, remove, or z-order change) or full-shadow sort inputs. */
      readonly dirtySortedNodes: number;
      readonly rasterVisitedNodes: number;
      readonly visitedNodes: number;
      /** Nodes actually passed to a sort algorithm (`0` on linear merges, removals-only, `NoOp`, or `OverlayOnly`). */
      readonly sortedNodes: number;
      readonly overlayOnly: boolean;
      readonly peakMaskBytes: number;
      readonly peakAllocBytes: number;
      readonly backend: VelloBackendKind;
    }
  | {
      readonly status: "NeedResync";
      readonly expectedBase: bigint;
      readonly gotBase: bigint;
    }
  | {
      readonly status: "WaitingForResource";
      readonly missing: readonly WoscResourceRef[];
    }
  | {
      readonly status: "Rejected";
      readonly reason: string;
    }
  | {
      readonly status: "Fault";
      readonly reason: string;
    }
  | {
      readonly status: "StaleEpoch";
      readonly expectedEpoch: number;
      readonly gotEpoch: number;
    }
  | {
      readonly status: "Paused";
      readonly deviceEpoch: number;
    };

export interface OverlayBox {
  readonly kind: "caret" | "selection" | "drag_guide";
  readonly x: number;
  readonly y: number;
  readonly w: number;
  readonly h: number;
  readonly color: string;
}

export interface PresentationTelemetry {
  readonly activeBackend: VelloBackendKind;
  readonly firstFrameMs: number | null;
  readonly lastCommitMs: number;
  readonly bitmapCopyBytes: number;
  readonly copiedBytes: number;
  readonly prepareVisitedNodes: number;
  /** Draw-order membership mutations (insert, remove, or z-order change) or full-shadow sort inputs. */
  readonly dirtySortedNodes: number;
  readonly rasterVisitedNodes: number;
  readonly visitedNodes: number;
  /** Nodes actually passed to a sort algorithm (`0` on linear merges, removals-only, `NoOp`, or `OverlayOnly`). */
  readonly sortedNodes: number;
  readonly gpuRedrawnPixels: number;
  readonly peakMaskBytes: number;
  readonly peakAllocBytes: number;
  readonly presentedGeneration: bigint;
  readonly presentedDocVersion: bigint;
  readonly residentNodes: number;
  readonly deviceEpoch: number;
  readonly paused: boolean;
  readonly disposed: boolean;
  readonly overlayRedraws: number;
  readonly contentRedraws: number;
}

export interface VelloCanvasHostOptions {
  readonly canvas: HTMLCanvasElement;
  readonly overlayCanvas?: HTMLCanvasElement | undefined;
  readonly width: number;
  readonly height: number;
  readonly wasmModule: WasmRasterModule;
  readonly forceBackend?: VelloBackendKind | undefined;
  readonly probeMedianLimitMs?: number | undefined;
  readonly onDeviceLost?: ((epoch: number) => void) | undefined;
}
