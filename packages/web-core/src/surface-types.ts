import type {
  OverlayBox,
  PresentationTelemetry,
  VelloApplyOutcome,
  VelloBackendKind,
  WasmRasterModule,
} from "./types.js";

export const SURFACE_CSS_CLASSES = {
  imeSink: "wasmoffice-ime-sink",
  visuallyHidden: "wasmoffice-sr-only",
} as const;

export type SurfaceFormat = "docx" | "xlsx" | "pptx" | "pdf";

export interface SurfaceViewport {
  readonly scrollX: number;
  readonly scrollY: number;
  readonly zoom: number;
  readonly width: number;
  readonly height: number;
  readonly dpr: number;
}

export interface SurfaceSelection {
  readonly anchorId: string;
  readonly startOffset: number;
  readonly endOffset: number;
  readonly caretRect: OverlayBox;
  readonly highlightRects: readonly OverlayBox[];
}

export type SurfaceHitTargetKind = "text" | "cell" | "shape" | "page" | "none";

export interface SurfaceHitTarget {
  readonly kind: SurfaceHitTargetKind;
  readonly targetId: string;
  readonly offset: number;
  readonly rect: OverlayBox;
}

export type SurfaceCommand =
  | {
      readonly type: "insert_text";
      readonly targetId?: string | undefined;
      readonly offset?: number | undefined;
      readonly text: string;
    }
  | {
      readonly type: "delete_backward";
      readonly targetId?: string | undefined;
      readonly offset?: number | undefined;
      readonly count?: number | undefined;
    }
  | { readonly type: "undo" }
  | { readonly type: "redo" }
  | {
      readonly type: "move_caret";
      readonly targetId: string;
      readonly offset: number;
      readonly delta?: number | undefined;
    }
  | {
      readonly type: "select_range";
      readonly targetId: string;
      readonly startOffset: number;
      readonly endOffset: number;
    }
  | {
      readonly type: "rotate_page";
      readonly pageIndex: number;
      readonly degrees: number;
    }
  | {
      readonly type: "set_cell";
      readonly sheet?: string | undefined;
      readonly cellRef: string;
      readonly value: string;
    };

export interface SurfaceCommandResult {
  readonly ok: boolean;
  readonly contentRevision: bigint;
  readonly docVersion: bigint;
  readonly woscFrame?: Uint8Array | undefined;
  readonly selection?: SurfaceSelection | null | undefined;
  readonly announcement?: string | undefined;
  readonly errorCode?: string | undefined;
}

/**
 * Format-agnostic adapter injected by the host to connect a document session
 * to {@link WasmOfficeSurface} without coupling `@wasmoffice/web-core` to any
 * format SDK.
 */
export interface SurfaceDocumentAdapter {
  readonly format: SurfaceFormat;
  readonly readOnly?: boolean | undefined;
  readonly accessibleLabel: string;
  getContentRevision(): bigint;
  getDocVersion(): bigint;
  hitTest(docX: number, docY: number): SurfaceHitTarget;
  computeSelection(
    targetId: string,
    startOffset: number,
    endOffset: number,
  ): SurfaceSelection | null;
  executeCommand(cmd: SurfaceCommand): SurfaceCommandResult;
  projectViewport(viewport: SurfaceViewport): Uint8Array;
  projectSelectionOverlay?(
    selection: SurfaceSelection | null,
    compositionText: string | null,
  ): Uint8Array | null;
  resetProjector?(): void;
  dispose?(): void;
}

export interface SurfaceA11ySnapshot {
  readonly role: "application" | "region";
  readonly label: string;
  readonly readOnly: boolean;
  readonly focused: boolean;
  readonly activeTargetId: string | null;
  readonly liveAnnouncement: string;
}

export interface SurfaceTelemetry extends PresentationTelemetry {
  readonly overlayOnly: boolean;
  readonly lastBodyRedrawnPixels: number;
  readonly commitCount: number;
  readonly canceledCompositionCount: number;
  readonly selectionUpdateCount: number;
  readonly lastApplyOutcome: VelloApplyOutcome | null;
}

export interface SurfaceState {
  readonly format: SurfaceFormat;
  readonly contentRevision: bigint;
  readonly docVersion: bigint;
  readonly selection: SurfaceSelection | null;
  readonly isComposing: boolean;
  readonly compositionText: string;
  readonly disposed: boolean;
  readonly telemetry: SurfaceTelemetry;
  readonly a11y: SurfaceA11ySnapshot;
}

export interface SurfaceOptions {
  readonly container: HTMLElement;
  readonly canvas: HTMLCanvasElement;
  readonly overlayCanvas?: HTMLCanvasElement | undefined;
  readonly rasterModule: WasmRasterModule;
  readonly adapter: SurfaceDocumentAdapter;
  readonly preferredBackend?: VelloBackendKind | "auto" | undefined;
  readonly viewport?: Partial<SurfaceViewport> | undefined;
  /**
   * Recovery persistence flag (defaults to `false`). When disabled, the surface
   * performs zero browser storage access; hosts own persistence policies.
   */
  readonly enableRecovery?: boolean | undefined;
  readonly onDeviceLost?: ((epoch: number) => void) | undefined;
  readonly onStateChange?: ((state: SurfaceState) => void) | undefined;
}
