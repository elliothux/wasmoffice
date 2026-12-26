import { GestureOverlay } from "./gesture-overlay.js";
import {
  DEFAULT_COLLISION_X,
  DEFAULT_COLLISION_Y,
  DEFAULT_SCROLL_GRACE_MS,
  buildHexWithAlpha,
  clipRegionForPane,
  isTypingOrNavigationKey,
  projectCollaborationOverlay,
  type CollaborationFollowStopReason,
  type CollaborationLabelCluster,
  type CollaborationOffscreenIndicator,
  type CollaborationOverlayFrame,
  type CollaborationOverlayOptions,
  type CollaborationOverlayPeer,
  type CollaborationPoint,
  type CollaborationReturnLocation,
  type CollaborationViewport,
  type FollowEventTarget,
} from "./collaboration-overlay-projection.js";
export {
  projectCollaborationOverlay,
  type CollaborationFollowStopReason,
  type CollaborationFreezePane,
  type CollaborationLabelCluster,
  type CollaborationMatrix2D,
  type CollaborationOffscreenDirection,
  type CollaborationOffscreenIndicator,
  type CollaborationOverlayFrame,
  type CollaborationOverlayOptions,
  type CollaborationOverlayPeer,
  type CollaborationPane,
  type CollaborationPeerGeometry,
  type CollaborationPoint,
  type CollaborationRect,
  type CollaborationRenderedPeer,
  type CollaborationReturnLocation,
  type CollaborationTransform,
  type CollaborationViewport,
  type FollowEventTarget,
} from "./collaboration-overlay-projection.js";

export class CollaborationFollowController {
  private followingReplicaId: string | null = null;
  private returnLocation: CollaborationReturnLocation | null = null;
  private programmaticScrollUntil = 0;
  private cleanupListeners: (() => void) | null = null;
  private readonly graceMs: number;
  private readonly onStop:
    | ((
        reason: CollaborationFollowStopReason,
        replicaId: string | null,
      ) => void)
    | undefined;

  constructor(options?: {
    readonly programmaticScrollGraceMs?: number | undefined;
    readonly onStop?:
      | ((
          reason: CollaborationFollowStopReason,
          replicaId: string | null,
        ) => void)
      | undefined;
  }) {
    this.graceMs =
      options?.programmaticScrollGraceMs ?? DEFAULT_SCROLL_GRACE_MS;
    this.onStop = options?.onStop;
  }

  getFollowingReplicaId(): string | null {
    return this.followingReplicaId;
  }

  getReturnLocation(): CollaborationReturnLocation | null {
    return this.returnLocation;
  }

  start(
    replicaId: string,
    returnLocation?: CollaborationReturnLocation | null,
  ): void {
    this.followingReplicaId = replicaId;
    if (returnLocation !== undefined) this.returnLocation = returnLocation;
  }

  markProgrammaticScroll(durationMs = this.graceMs): void {
    this.programmaticScrollUntil = Date.now() + Math.max(0, durationMs);
  }

  stop(reason: CollaborationFollowStopReason): boolean {
    if (this.followingReplicaId === null) return false;
    const previous = this.followingReplicaId;
    this.followingReplicaId = null;
    this.onStop?.(reason, previous);
    return true;
  }

  checkTargetPresence(peers: readonly CollaborationOverlayPeer[]): boolean {
    if (this.followingReplicaId === null) return false;
    const target = peers.find(
      (peer) => peer.replicaId === this.followingReplicaId,
    );
    if (!target || target.online === false) {
      this.stop("target-offline");
      return false;
    }
    return true;
  }

  attachListeners(target: FollowEventTarget): () => void {
    this.detachListeners();
    const handleScroll: EventListener = () => {
      if (
        this.followingReplicaId !== null &&
        Date.now() >= this.programmaticScrollUntil
      ) {
        this.stop("manual-scroll");
      }
    };
    const handleWheel: EventListener = () => {
      if (this.followingReplicaId !== null) this.stop("manual-scroll");
    };
    const handleInput: EventListener = () => {
      if (this.followingReplicaId !== null) this.stop("input");
    };
    const handleKeyDown: EventListener = (event) => {
      if (
        this.followingReplicaId === null ||
        typeof KeyboardEvent === "undefined" ||
        !(event instanceof KeyboardEvent)
      ) {
        return;
      }
      if (event.key === "Escape") this.stop("escape");
      else if (isTypingOrNavigationKey(event)) this.stop("input");
    };

    target.addEventListener("scroll", handleScroll, { passive: true });
    target.addEventListener("wheel", handleWheel, { passive: true });
    target.addEventListener("beforeinput", handleInput, { passive: true });
    target.addEventListener("input", handleInput, { passive: true });
    target.addEventListener("keydown", handleKeyDown);

    const detach = () => {
      target.removeEventListener("scroll", handleScroll);
      target.removeEventListener("wheel", handleWheel);
      target.removeEventListener("beforeinput", handleInput);
      target.removeEventListener("input", handleInput);
      target.removeEventListener("keydown", handleKeyDown);
      if (this.cleanupListeners === detach) this.cleanupListeners = null;
    };
    this.cleanupListeners = detach;
    return detach;
  }

  detachListeners(): void {
    const cleanup = this.cleanupListeners;
    this.cleanupListeners = null;
    cleanup?.();
  }

  dispose(): void {
    this.detachListeners();
    if (this.followingReplicaId !== null) this.stop("disposed");
    this.returnLocation = null;
  }
}

/**
 * Passive collaboration overlay layered on top of `GestureOverlay`'s coordinate
 * space. Renders visible-page remote carets/selections only, handles zoom, DPR,
 * freeze panes, rotation, nested group transforms, collision stacking,
 * off-screen indicators, IME composition guard, and auto-stop follow.
 * Never steals focus or modifies local selection or undo history.
 */
export class CollaborationOverlay {
  private readonly gestureOverlay: GestureOverlay;
  private readonly labelLayer: HTMLDivElement | null;
  private readonly labelMode: "canvas" | "dom" | "none";
  private readonly collisionX: number;
  private readonly collisionY: number;
  private readonly expandedClusterIds = new Set<string>();
  private readonly followController: CollaborationFollowController;
  private readonly onFollowJump:
    ((peer: CollaborationOverlayPeer) => void) | undefined;
  private readonly onFrame:
    ((frame: CollaborationOverlayFrame) => void) | undefined;

  private composing = false;
  private deferredFollowPeer: CollaborationOverlayPeer | null = null;
  private lastPeers: readonly CollaborationOverlayPeer[] = [];
  private lastViewport: CollaborationViewport | null = null;
  private lastFrame: CollaborationOverlayFrame | null = null;
  private disposed = false;

  constructor(
    private readonly source: HTMLCanvasElement,
    options?: CollaborationOverlayOptions,
  ) {
    this.gestureOverlay = new GestureOverlay(source, true);
    this.labelMode = options?.labelMode ?? "dom";
    this.collisionX = options?.collisionX ?? DEFAULT_COLLISION_X;
    this.collisionY = options?.collisionY ?? DEFAULT_COLLISION_Y;
    this.onFollowJump = options?.onFollowJump;
    this.onFrame = options?.onFrame;
    this.followController = new CollaborationFollowController({
      programmaticScrollGraceMs: options?.programmaticScrollGraceMs,
      onStop: (reason, replicaId) => {
        this.deferredFollowPeer = null;
        options?.onStopFollow?.(reason, replicaId);
      },
    });

    if (this.labelMode === "dom") {
      const layer = source.ownerDocument.createElement("div");
      layer.dataset.wasmofficeCollaborationOverlay = "";
      layer.setAttribute("aria-hidden", "true");
      Object.assign(layer.style, {
        position: "absolute",
        pointerEvents: "none",
        overflow: "hidden",
        zIndex: "3",
      });
      this.labelLayer = layer;
    } else {
      this.labelLayer = null;
    }
  }

  /** Toggle IME composition guard. While composing, follow jumps are deferred. */
  setComposing(composing: boolean): void {
    if (this.disposed) return;
    const wasComposing = this.composing;
    this.composing = composing;
    if (wasComposing && !composing && this.deferredFollowPeer) {
      const target = this.deferredFollowPeer;
      this.deferredFollowPeer = null;
      const followId = this.followController.getFollowingReplicaId();
      if (
        followId &&
        target.replicaId === followId &&
        target.online !== false
      ) {
        this.followController.markProgrammaticScroll();
        this.onFollowJump?.(target);
      }
      if (this.lastViewport) this.render(this.lastPeers, this.lastViewport);
    }
  }

  isComposing(): boolean {
    return this.composing;
  }

  followTarget(
    replicaId: string,
    returnLocation?: CollaborationReturnLocation | null,
  ): void {
    if (this.disposed) return;
    this.followController.start(replicaId, returnLocation);
    const target = this.lastPeers.find((p) => p.replicaId === replicaId);
    if (target) this.requestFollowJump(target);
  }

  stopFollowing(
    reason: CollaborationFollowStopReason = "user-cancelled",
  ): boolean {
    return this.followController.stop(reason);
  }

  getFollowingReplicaId(): string | null {
    return this.followController.getFollowingReplicaId();
  }

  getReturnLocation(): CollaborationReturnLocation | null {
    return this.followController.getReturnLocation();
  }

  markProgrammaticScroll(durationMs?: number): void {
    this.followController.markProgrammaticScroll(durationMs);
  }

  attachFollowListeners(target: FollowEventTarget): () => void {
    return this.disposed
      ? () => {}
      : this.followController.attachListeners(target);
  }

  detachFollowListeners(): void {
    this.followController.detachListeners();
  }

  toggleCluster(clusterId: string): boolean {
    const next = !this.expandedClusterIds.has(clusterId);
    if (next) this.expandedClusterIds.add(clusterId);
    else this.expandedClusterIds.delete(clusterId);
    if (!this.disposed && this.lastViewport)
      this.render(this.lastPeers, this.lastViewport);
    return next;
  }

  expandCluster(clusterId: string): void {
    if (this.expandedClusterIds.has(clusterId)) return;
    this.expandedClusterIds.add(clusterId);
    if (!this.disposed && this.lastViewport)
      this.render(this.lastPeers, this.lastViewport);
  }

  collapseClusters(): void {
    if (this.expandedClusterIds.size === 0) return;
    this.expandedClusterIds.clear();
    if (!this.disposed && this.lastViewport)
      this.render(this.lastPeers, this.lastViewport);
  }

  getClusters(): readonly CollaborationLabelCluster[] {
    return this.lastFrame?.clusters ?? [];
  }

  getIndicators(): readonly CollaborationOffscreenIndicator[] {
    return this.lastFrame?.indicators ?? [];
  }

  getLastFrame(): CollaborationOverlayFrame | null {
    return this.lastFrame;
  }

  notifyFollowTargetUpdated(peer: CollaborationOverlayPeer): void {
    if (
      this.disposed ||
      this.followController.getFollowingReplicaId() !== peer.replicaId
    )
      return;
    if (peer.online === false) {
      this.followController.stop("target-offline");
      return;
    }
    this.requestFollowJump(peer);
  }

  private requestFollowJump(peer: CollaborationOverlayPeer): void {
    if (this.composing) {
      this.deferredFollowPeer = peer;
      return;
    }
    this.followController.markProgrammaticScroll();
    this.onFollowJump?.(peer);
  }

  /** Project and paint visible remote peer geometry for the current viewport. */
  render(
    peers: readonly CollaborationOverlayPeer[],
    viewport: CollaborationViewport,
  ): CollaborationOverlayFrame {
    this.lastPeers = peers;
    this.lastViewport = viewport;

    if (this.disposed) {
      return {
        pageKey: viewport.pageKey,
        renderedPeers: [],
        clusters: [],
        indicators: [],
        unresolvableReplicaIds: [],
        followingReplicaId: null,
        composing: this.composing,
        hasDeferredJump: false,
      };
    }

    this.followController.checkTargetPresence(peers);
    const frame = projectCollaborationOverlay(peers, viewport, {
      expandedClusterIds: this.expandedClusterIds,
      collisionX: this.collisionX,
      collisionY: this.collisionY,
      followingReplicaId: this.followController.getFollowingReplicaId(),
      composing: this.composing,
      hasDeferredJump: this.deferredFollowPeer !== null,
    });
    this.lastFrame = frame;

    const zoom = viewport.zoom > 0 ? viewport.zoom : 1;
    const dpr = viewport.dpr && viewport.dpr > 0 ? viewport.dpr : 1;
    const context = this.gestureOverlay.prepare(zoom, true);

    if (frame.renderedPeers.length === 0) {
      this.gestureOverlay.paint(undefined, zoom);
      this.clearLabelLayer();
      this.onFrame?.(frame);
      return frame;
    }

    if (context) this.paintCanvas(context, frame, viewport, zoom, dpr);
    if (this.labelMode === "dom") this.paintDomLabels(frame);
    else if (this.labelMode === "canvas" && context)
      this.paintCanvasLabels(context, frame, zoom);

    this.onFrame?.(frame);
    return frame;
  }

  private paintCanvas(
    context: CanvasRenderingContext2D,
    frame: CollaborationOverlayFrame,
    viewport: CollaborationViewport,
    zoom: number,
    dpr: number,
  ): void {
    const strokeWidth = Math.max(1 / (zoom * dpr), 1.5 / zoom);
    const hasFreeze = Boolean(
      viewport.freezePane &&
      (viewport.freezePane.frozenWidth > 0 ||
        viewport.freezePane.frozenHeight > 0),
    );

    for (const peer of frame.renderedPeers) {
      context.save();
      if (hasFreeze) {
        const clip = clipRegionForPane(peer.pane, viewport);
        context.beginPath();
        context.rect(
          clip.x / zoom,
          clip.y / zoom,
          clip.width / zoom,
          clip.height / zoom,
        );
        context.clip();
      }
      context.fillStyle = buildHexWithAlpha(peer.color, 0.18);
      context.strokeStyle = peer.color;
      context.lineWidth = strokeWidth;
      for (const poly of peer.selectionPolygons) {
        this.tracePolygon(context, poly, zoom);
        context.fill();
        context.stroke();
      }
      if (peer.caretPolygon) {
        context.fillStyle = peer.color;
        this.tracePolygon(context, peer.caretPolygon, zoom);
        context.fill();
      }
      context.restore();
    }
  }

  private tracePolygon(
    context: CanvasRenderingContext2D,
    points: readonly CollaborationPoint[],
    zoom: number,
  ): void {
    const first = points[0];
    if (!first) return;
    context.beginPath();
    context.moveTo(first.x / zoom, first.y / zoom);
    for (let i = 1; i < points.length; i += 1) {
      const pt = points[i];
      if (pt) context.lineTo(pt.x / zoom, pt.y / zoom);
    }
    context.closePath();
  }

  private paintCanvasLabels(
    context: CanvasRenderingContext2D,
    frame: CollaborationOverlayFrame,
    zoom: number,
  ): void {
    const fontSize = Math.max(9, 11 / zoom);
    const padX = 4 / zoom;
    const height = fontSize + 4 / zoom;
    context.save();
    context.font = `600 ${fontSize}px system-ui, sans-serif`;
    context.textBaseline = "middle";
    for (const cluster of frame.clusters) {
      const x = cluster.x / zoom;
      const y = Math.max(0, cluster.y / zoom - height);
      const width = context.measureText(cluster.label).width + padX * 2;
      context.fillStyle = cluster.primaryPeer.color;
      context.fillRect(x, y, width, height);
      context.fillStyle = "#ffffff";
      context.fillText(cluster.label, x + padX, y + height / 2);
    }
    context.restore();
  }

  private paintDomLabels(frame: CollaborationOverlayFrame): void {
    const layer = this.labelLayer;
    const parent = this.source.parentElement;
    if (!layer || !parent) return;

    const width = this.source.style.width.endsWith("px")
      ? parseFloat(this.source.style.width)
      : this.source.clientWidth;
    const height = this.source.style.height.endsWith("px")
      ? parseFloat(this.source.style.height)
      : this.source.clientHeight;
    if (width <= 0 || height <= 0) {
      layer.remove();
      return;
    }

    Object.assign(layer.style, {
      left: `${this.source.offsetLeft}px`,
      top: `${this.source.offsetTop}px`,
      width: `${width}px`,
      height: `${height}px`,
    });
    if (layer.parentElement !== parent) parent.append(layer);

    const doc = this.source.ownerDocument;
    layer.replaceChildren();
    for (const cluster of frame.clusters) {
      const chip = doc.createElement("div");
      chip.dataset.clusterId = cluster.id;
      chip.dataset.peerCount = String(cluster.count);
      chip.textContent = cluster.label;
      const top = Math.max(0, cluster.y - 18);
      Object.assign(chip.style, {
        position: "absolute",
        left: `${Math.max(0, cluster.x)}px`,
        top: `${top}px`,
        backgroundColor: cluster.primaryPeer.color,
        color: "#ffffff",
        fontSize: "11px",
        fontWeight: "600",
        lineHeight: "16px",
        padding: "0 5px",
        borderRadius: "3px",
        whiteSpace: "nowrap",
        pointerEvents: "none",
      });
      layer.append(chip);

      if (cluster.expanded && cluster.count > 1) {
        const list = doc.createElement("div");
        list.dataset.clusterExpanded = cluster.id;
        Object.assign(list.style, {
          position: "absolute",
          left: `${Math.max(0, cluster.x)}px`,
          top: `${top + 18}px`,
          backgroundColor: "#111827",
          color: "#f9fafb",
          fontSize: "11px",
          padding: "3px 6px",
          borderRadius: "4px",
          whiteSpace: "nowrap",
          pointerEvents: "none",
        });
        for (const peer of cluster.peers) {
          const item = doc.createElement("div");
          item.textContent = peer.labelText;
          item.style.borderLeft = `3px solid ${peer.color}`;
          item.style.paddingLeft = "4px";
          list.append(item);
        }
        layer.append(list);
      }
    }
  }

  private clearLabelLayer(): void {
    if (!this.labelLayer) return;
    this.labelLayer.replaceChildren();
    this.labelLayer.remove();
  }

  clear(): void {
    this.gestureOverlay.paint(undefined, 1);
    this.clearLabelLayer();
    this.lastFrame = null;
  }

  /** Remove overlay DOM/canvas, detach listeners, and clear all state. */
  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.followController.dispose();
    this.deferredFollowPeer = null;
    this.expandedClusterIds.clear();
    this.lastPeers = [];
    this.lastViewport = null;
    this.clear();
  }
}
