import { SurfaceA11yBridge } from "./a11y.js";
import { VelloCanvasHost } from "./host.js";
import { SurfaceImeController } from "./ime.js";
import type {
  SurfaceCommand,
  SurfaceCommandResult,
  SurfaceDocumentAdapter,
  SurfaceOptions,
  SurfaceSelection,
  SurfaceState,
  SurfaceTelemetry,
  SurfaceViewport,
} from "./surface-types.js";
import type {
  OverlayBox,
  VelloApplyOutcome,
  VelloCanvasHostOptions,
} from "./types.js";

const DEFAULT_SURFACE_WIDTH = 800;
const DEFAULT_SURFACE_HEIGHT = 600;
const MAX_DIMENSION_U16 = 65_535;

let nextSurfaceInstanceId = 1;

function computeBackingSize(viewport: SurfaceViewport): {
  width: number;
  height: number;
} {
  return {
    width: Math.max(1, Math.round(viewport.width * viewport.dpr)),
    height: Math.max(1, Math.round(viewport.height * viewport.dpr)),
  };
}

function resolveInitialViewport(
  canvas: HTMLCanvasElement,
  partial?: Partial<SurfaceViewport>,
): SurfaceViewport {
  const defaultDpr =
    typeof globalThis.devicePixelRatio === "number" &&
    Number.isFinite(globalThis.devicePixelRatio) &&
    globalThis.devicePixelRatio > 0
      ? globalThis.devicePixelRatio
      : 1;
  const dpr = partial?.dpr ?? defaultDpr;
  if (!Number.isFinite(dpr) || dpr <= 0) {
    throw new RangeError("Viewport dpr must be a positive finite number");
  }
  const defaultWidth =
    canvas.width > 0 ? canvas.width / dpr : DEFAULT_SURFACE_WIDTH;
  const defaultHeight =
    canvas.height > 0 ? canvas.height / dpr : DEFAULT_SURFACE_HEIGHT;

  const viewport: SurfaceViewport = {
    scrollX: partial?.scrollX ?? 0,
    scrollY: partial?.scrollY ?? 0,
    zoom: partial?.zoom ?? 1,
    width: partial?.width ?? defaultWidth,
    height: partial?.height ?? defaultHeight,
    dpr,
  };
  assertValidViewport(viewport);
  return viewport;
}

function assertValidViewport(viewport: SurfaceViewport): void {
  if (
    !Number.isFinite(viewport.scrollX) ||
    !Number.isFinite(viewport.scrollY)
  ) {
    throw new RangeError("Viewport scroll coordinates must be finite numbers");
  }
  if (!Number.isFinite(viewport.zoom) || viewport.zoom <= 0) {
    throw new RangeError("Viewport zoom must be a positive finite number");
  }
  if (!Number.isFinite(viewport.dpr) || viewport.dpr <= 0) {
    throw new RangeError("Viewport dpr must be a positive finite number");
  }
  if (!Number.isFinite(viewport.width) || viewport.width <= 0) {
    throw new RangeError("Viewport width must be a positive finite number");
  }
  if (!Number.isFinite(viewport.height) || viewport.height <= 0) {
    throw new RangeError("Viewport height must be a positive finite number");
  }
  const backing = computeBackingSize(viewport);
  if (
    !Number.isFinite(backing.width) ||
    backing.width <= 0 ||
    backing.width > MAX_DIMENSION_U16
  ) {
    throw new RangeError(
      `Viewport backing width must be in 1..${MAX_DIMENSION_U16}, got ${backing.width}`,
    );
  }
  if (
    !Number.isFinite(backing.height) ||
    backing.height <= 0 ||
    backing.height > MAX_DIMENSION_U16
  ) {
    throw new RangeError(
      `Viewport backing height must be in 1..${MAX_DIMENSION_U16}, got ${backing.height}`,
    );
  }
}

function collectOverlayBoxes(
  selection: SurfaceSelection | null,
  dpr: number,
): readonly OverlayBox[] {
  if (selection === null) {
    return [];
  }
  const boxes = [selection.caretRect, ...selection.highlightRects];
  if (dpr === 1) {
    return boxes;
  }
  return boxes.map((box) => ({
    ...box,
    x: box.x * dpr,
    y: box.y * dpr,
    w: box.w * dpr,
    h: box.h * dpr,
  }));
}

function resolveCommandWithSelection(
  cmd: SurfaceCommand,
  selection: SurfaceSelection | null,
): SurfaceCommand {
  if (selection === null) {
    return cmd;
  }
  if (cmd.type === "insert_text") {
    return {
      type: "insert_text",
      targetId: cmd.targetId ?? selection.anchorId,
      offset: cmd.offset ?? selection.endOffset,
      text: cmd.text,
    };
  }
  if (cmd.type === "delete_backward") {
    const base = {
      type: "delete_backward" as const,
      targetId: cmd.targetId ?? selection.anchorId,
      offset: cmd.offset ?? selection.endOffset,
    };
    return cmd.count !== undefined ? { ...base, count: cmd.count } : base;
  }
  return cmd;
}

function isSelectionOnlyCommand(
  cmd: SurfaceCommand,
): cmd is Extract<
  SurfaceCommand,
  { readonly type: "move_caret" | "select_range" }
> {
  return cmd.type === "move_caret" || cmd.type === "select_range";
}

/**
 * Thin, framework-agnostic Web canvas surface combining {@link VelloCanvasHost},
 * {@link SurfaceImeController}, and {@link SurfaceA11yBridge}.
 *
 * Keeps zero default UI, zero framework dependencies, zero `unsafe-eval`, and
 * zero browser storage probing.
 */
export class WasmOfficeSurface {
  private readonly instanceId: string;
  private readonly container: HTMLElement;
  private readonly adapter: SurfaceDocumentAdapter;
  private readonly host: VelloCanvasHost;
  private readonly a11y: SurfaceA11yBridge;
  private readonly ime: SurfaceImeController;
  private readonly enableRecovery: boolean;
  private readonly onStateChange: ((state: SurfaceState) => void) | undefined;
  private readonly pointerDownListener: (event: PointerEvent) => void;

  private viewport: SurfaceViewport;
  private selection: SurfaceSelection | null = null;
  private isComposing = false;
  private compositionText = "";
  private lastContentRevision: bigint;
  private lastDocVersion: bigint;
  private lastApplyOutcome: VelloApplyOutcome | null = null;
  private lastOverlayOnly = false;
  private lastBodyRedrawnPixels = 0;
  private commitCount = 0;
  private canceledCompositionCount = 0;
  private selectionUpdateCount = 0;
  private disposed = false;

  private constructor(
    instanceId: string,
    options: SurfaceOptions,
    host: VelloCanvasHost,
    viewport: SurfaceViewport,
  ) {
    this.instanceId = instanceId;
    this.container = options.container;
    this.adapter = options.adapter;
    this.host = host;
    this.viewport = viewport;
    this.enableRecovery = options.enableRecovery ?? false;
    this.onStateChange = options.onStateChange;
    this.lastContentRevision = options.adapter.getContentRevision();
    this.lastDocVersion = options.adapter.getDocVersion();

    this.a11y = new SurfaceA11yBridge({
      container: options.container,
      instanceId,
      format: options.adapter.format,
      label: options.adapter.accessibleLabel,
      readOnly: options.adapter.readOnly === true,
    });

    this.ime = new SurfaceImeController({
      container: options.container,
      instanceId,
      callbacks: {
        isReadOnly: () => this.adapter.readOnly === true,
        onCompositionChange: (composing, text) =>
          this.handleCompositionChange(composing, text),
        onCompositionCancel: () => this.handleCompositionCancel(),
        onCommitText: (text) => {
          this.executeCommand({ type: "insert_text", text });
        },
        onDeleteBackward: () => {
          this.executeCommand({ type: "delete_backward" });
        },
        onUndo: () => {
          this.undo();
        },
        onRedo: () => {
          this.redo();
        },
        onNavigate: (delta, extendSelection) =>
          this.handleNavigate(delta, extendSelection),
        onFocusChange: (focused) => {
          this.a11y.setFocused(focused);
          this.emitStateChange();
        },
      },
    });
    this.a11y.attachSink(this.ime.sinkElement);

    this.pointerDownListener = (event: PointerEvent) => {
      this.handlePointerDown(event);
    };
    this.container.addEventListener("pointerdown", this.pointerDownListener);
  }

  static async create(options: SurfaceOptions): Promise<WasmOfficeSurface> {
    const viewport = resolveInitialViewport(options.canvas, options.viewport);
    const backing = computeBackingSize(viewport);
    const forceBackend =
      options.preferredBackend === undefined ||
      options.preferredBackend === "auto"
        ? undefined
        : options.preferredBackend;

    const hostOptions: VelloCanvasHostOptions = {
      canvas: options.canvas,
      overlayCanvas: options.overlayCanvas,
      width: backing.width,
      height: backing.height,
      wasmModule: options.rasterModule,
      forceBackend,
      onDeviceLost: options.onDeviceLost,
    };

    const host = await VelloCanvasHost.create(hostOptions);
    const instanceId = `wo-surface-${nextSurfaceInstanceId++}`;
    return new WasmOfficeSurface(instanceId, options, host, viewport);
  }

  get id(): string {
    return this.instanceId;
  }

  get recoveryEnabled(): boolean {
    return this.enableRecovery;
  }

  getViewport(): SurfaceViewport {
    return this.viewport;
  }

  getCanvas(): HTMLCanvasElement {
    return this.host.canvasElement;
  }

  private assertAlive(): void {
    if (this.disposed) {
      throw new Error("WasmOfficeSurface is disposed");
    }
  }

  private syncDocumentVersions(): void {
    if (this.disposed) {
      return;
    }
    this.lastContentRevision = this.adapter.getContentRevision();
    this.lastDocVersion = this.adapter.getDocVersion();
  }

  private buildTelemetry(): SurfaceTelemetry {
    const base = this.host.telemetry();
    return {
      ...base,
      overlayOnly: this.lastOverlayOnly,
      lastBodyRedrawnPixels: this.lastBodyRedrawnPixels,
      commitCount: this.commitCount,
      canceledCompositionCount: this.canceledCompositionCount,
      selectionUpdateCount: this.selectionUpdateCount,
      lastApplyOutcome: this.lastApplyOutcome,
    };
  }

  private emitStateChange(): void {
    this.onStateChange?.(this.getState());
  }

  private applyFrame(frameBytes: Uint8Array): VelloApplyOutcome {
    const outcome = this.host.applyWoscFrame(frameBytes);
    this.lastApplyOutcome = outcome;
    if (outcome.status === "Applied") {
      this.lastOverlayOnly = outcome.overlayOnly;
      this.lastBodyRedrawnPixels = outcome.overlayOnly
        ? 0
        : outcome.redrawnPixels;
    }
    return outcome;
  }

  private applySelectionOverlay(): void {
    this.host.updateOverlaysOnly(
      collectOverlayBoxes(this.selection, this.viewport.dpr),
    );
    const projectOverlay = this.adapter.projectSelectionOverlay;
    if (projectOverlay === undefined) {
      this.lastOverlayOnly = true;
      this.lastBodyRedrawnPixels = 0;
      return;
    }
    const overlayFrame = projectOverlay.call(
      this.adapter,
      this.selection,
      this.isComposing ? this.compositionText : null,
    );
    if (overlayFrame === null) {
      this.lastOverlayOnly = true;
      this.lastBodyRedrawnPixels = 0;
      return;
    }
    this.applyFrame(overlayFrame);
  }

  private handleCompositionChange(composing: boolean, text: string): void {
    if (this.disposed) {
      return;
    }
    this.isComposing = composing;
    this.compositionText = text;
    this.applySelectionOverlay();
    this.emitStateChange();
  }

  private handleCompositionCancel(): void {
    if (this.disposed) {
      return;
    }
    this.canceledCompositionCount += 1;
    this.emitStateChange();
  }

  private handlePointerDown(event: PointerEvent): void {
    if (this.disposed) {
      return;
    }
    const rect = this.host.canvasElement.getBoundingClientRect();
    const cssX = event.clientX - rect.left;
    const cssY = event.clientY - rect.top;
    const backingX =
      rect.width > 0
        ? cssX * (this.host.canvasElement.width / rect.width)
        : cssX * this.viewport.dpr;
    const backingY =
      rect.height > 0
        ? cssY * (this.host.canvasElement.height / rect.height)
        : cssY * this.viewport.dpr;
    const scale = this.viewport.dpr * this.viewport.zoom;
    const docX = backingX / scale + this.viewport.scrollX;
    const docY = backingY / scale + this.viewport.scrollY;

    const hit = this.adapter.hitTest(docX, docY);
    const nextSelection =
      hit.kind === "none"
        ? null
        : this.adapter.computeSelection(hit.targetId, hit.offset, hit.offset);
    this.setSelection(nextSelection);
    if (event.cancelable) {
      event.preventDefault();
    }
    this.ime.focus();
  }

  private handleNavigate(delta: -1 | 1, extendSelection: boolean): void {
    if (this.disposed || this.selection === null) {
      return;
    }
    const sel = this.selection;
    if (extendSelection) {
      const nextEnd = Math.max(0, sel.endOffset + delta);
      this.executeCommand({
        type: "select_range",
        targetId: sel.anchorId,
        startOffset: sel.startOffset,
        endOffset: nextEnd,
      });
      return;
    }
    const hasRange = sel.startOffset !== sel.endOffset;
    const nextOffset = hasRange
      ? delta < 0
        ? Math.min(sel.startOffset, sel.endOffset)
        : Math.max(sel.startOffset, sel.endOffset)
      : Math.max(0, sel.endOffset + delta);
    this.executeCommand({
      type: "move_caret",
      targetId: sel.anchorId,
      offset: nextOffset,
      delta,
    });
  }

  /**
   * Updates caret and selection overlays without modifying `contentRevision`
   * or redrawing document body pixels.
   */
  setSelection(selection: SurfaceSelection | null): void {
    this.assertAlive();
    this.selection = selection;
    this.selectionUpdateCount += 1;
    this.a11y.setActiveTarget(selection?.anchorId ?? null);
    this.ime.updateCaretRect(selection?.caretRect ?? null);
    this.applySelectionOverlay();
    this.emitStateChange();
  }

  executeCommand(cmd: SurfaceCommand): SurfaceCommandResult {
    this.assertAlive();
    const isSelectionCmd = isSelectionOnlyCommand(cmd);
    if (!isSelectionCmd && this.adapter.readOnly === true) {
      this.syncDocumentVersions();
      return {
        ok: false,
        contentRevision: this.lastContentRevision,
        docVersion: this.lastDocVersion,
        errorCode: "READ_ONLY",
      };
    }

    const resolved = resolveCommandWithSelection(cmd, this.selection);
    const result = this.adapter.executeCommand(resolved);
    this.lastContentRevision = result.contentRevision;
    this.lastDocVersion = result.docVersion;

    if (result.ok) {
      if (isSelectionCmd) {
        const nextSelection =
          result.selection !== undefined
            ? result.selection
            : resolved.type === "move_caret"
              ? this.adapter.computeSelection(
                  resolved.targetId,
                  resolved.offset,
                  resolved.offset,
                )
              : resolved.type === "select_range"
                ? this.adapter.computeSelection(
                    resolved.targetId,
                    resolved.startOffset,
                    resolved.endOffset,
                  )
                : this.selection;
        this.selection = nextSelection;
        this.selectionUpdateCount += 1;
        this.a11y.setActiveTarget(nextSelection?.anchorId ?? null);
        this.ime.updateCaretRect(nextSelection?.caretRect ?? null);
        if (result.woscFrame !== undefined) {
          this.host.updateOverlaysOnly(
            collectOverlayBoxes(nextSelection, this.viewport.dpr),
          );
          this.applyFrame(result.woscFrame);
        } else {
          this.applySelectionOverlay();
        }
      } else {
        this.commitCount += 1;
        if (result.woscFrame !== undefined) {
          this.applyFrame(result.woscFrame);
        }
        if (result.selection !== undefined) {
          this.selection = result.selection;
          this.a11y.setActiveTarget(result.selection?.anchorId ?? null);
          this.ime.updateCaretRect(result.selection?.caretRect ?? null);
          this.host.updateOverlaysOnly(
            collectOverlayBoxes(result.selection, this.viewport.dpr),
          );
        }
      }
    }

    if (result.announcement !== undefined) {
      this.a11y.announce(result.announcement);
    }
    this.emitStateChange();
    return result;
  }

  undo(): SurfaceCommandResult {
    return this.executeCommand({ type: "undo" });
  }

  redo(): SurfaceCommandResult {
    return this.executeCommand({ type: "redo" });
  }

  setViewport(partial: Partial<SurfaceViewport>): VelloApplyOutcome {
    this.assertAlive();
    const next: SurfaceViewport = {
      scrollX: partial.scrollX ?? this.viewport.scrollX,
      scrollY: partial.scrollY ?? this.viewport.scrollY,
      zoom: partial.zoom ?? this.viewport.zoom,
      width: partial.width ?? this.viewport.width,
      height: partial.height ?? this.viewport.height,
      dpr: partial.dpr ?? this.viewport.dpr,
    };
    assertValidViewport(next);
    const prevBacking = computeBackingSize(this.viewport);
    const nextBacking = computeBackingSize(next);
    const resized =
      nextBacking.width !== prevBacking.width ||
      nextBacking.height !== prevBacking.height;
    const dprChanged = next.dpr !== this.viewport.dpr;
    if (resized) {
      this.host.resize(nextBacking.width, nextBacking.height);
      this.adapter.resetProjector?.();
      this.lastApplyOutcome = null;
      this.lastOverlayOnly = false;
      this.lastBodyRedrawnPixels = 0;
    }
    this.viewport = next;
    if ((resized || dprChanged) && this.selection !== null) {
      this.host.updateOverlaysOnly(
        collectOverlayBoxes(this.selection, this.viewport.dpr),
      );
    }
    return this.renderFrame();
  }

  renderFrame(frameBytes?: Uint8Array): VelloApplyOutcome {
    this.assertAlive();
    let bytes = frameBytes ?? this.adapter.projectViewport(this.viewport);
    let outcome = this.applyFrame(bytes);
    if (
      frameBytes === undefined &&
      outcome.status === "NeedResync" &&
      this.adapter.resetProjector !== undefined
    ) {
      this.adapter.resetProjector();
      bytes = this.adapter.projectViewport(this.viewport);
      outcome = this.applyFrame(bytes);
    }
    this.syncDocumentVersions();
    this.emitStateChange();
    return outcome;
  }

  registerFontTtf(
    faceId: bigint,
    faceVersion: bigint,
    ttfBytes: Uint8Array,
  ): void {
    this.assertAlive();
    this.host.registerFontTtf(faceId, faceVersion, ttfBytes);
  }

  registerImageRgba(
    imageId: bigint,
    imageVersion: bigint,
    width: number,
    height: number,
    rgba: Uint8Array,
  ): void {
    this.assertAlive();
    this.host.registerImageRgba(imageId, imageVersion, width, height, rgba);
  }

  focus(): void {
    this.assertAlive();
    this.ime.focus();
  }

  blur(): void {
    this.assertAlive();
    this.ime.blur();
  }

  getState(): SurfaceState {
    if (!this.disposed) {
      this.syncDocumentVersions();
    }
    return {
      format: this.adapter.format,
      contentRevision: this.lastContentRevision,
      docVersion: this.lastDocVersion,
      selection: this.selection,
      isComposing: this.isComposing,
      compositionText: this.compositionText,
      disposed: this.disposed,
      telemetry: this.buildTelemetry(),
      a11y: this.a11y.getA11ySnapshot(),
    };
  }

  dispose(): void {
    if (this.disposed) {
      return;
    }
    this.syncDocumentVersions();
    this.disposed = true;
    this.isComposing = false;
    this.compositionText = "";
    this.container.removeEventListener("pointerdown", this.pointerDownListener);
    this.ime.dispose();
    this.a11y.dispose();
    this.host.dispose();
    this.adapter.dispose?.();
    this.emitStateChange();
  }
}
