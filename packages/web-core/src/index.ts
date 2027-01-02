export { SurfaceA11yBridge } from "./a11y.js";
export type { SurfaceA11yOptions } from "./a11y.js";
export {
  DEFAULT_PROBE_MEDIAN_LIMIT_MS,
  VelloCanvasHost,
  probeWebGl2Capability,
  resetWebGl2ProbeCache,
} from "./host.js";
export { SurfaceImeController } from "./ime.js";
export type { SurfaceImeCallbacks, SurfaceImeOptions } from "./ime.js";
export { WasmOfficeSurface } from "./surface.js";
export { SURFACE_CSS_CLASSES } from "./surface-types.js";
export type {
  SurfaceA11ySnapshot,
  SurfaceCommand,
  SurfaceCommandResult,
  SurfaceDocumentAdapter,
  SurfaceFormat,
  SurfaceHitTarget,
  SurfaceHitTargetKind,
  SurfaceOptions,
  SurfaceSelection,
  SurfaceState,
  SurfaceTelemetry,
  SurfaceViewport,
} from "./surface-types.js";
export type {
  FaultHookKind,
  OverlayBox,
  PresentationTelemetry,
  VelloApplyOutcome,
  VelloBackendKind,
  VelloCanvasHostOptions,
  WasmRasterModule,
  WasmVelloWebHostConstructor,
  WasmVelloWebHostInstance,
  WoscResourceKind,
  WoscResourceRef,
} from "./types.js";
