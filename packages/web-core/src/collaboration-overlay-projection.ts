/** 2D affine matrix `[a, b, c, d, e, f]` matching Canvas `DOMMatrix2DInit`. */
export type CollaborationMatrix2D = readonly [
  number,
  number,
  number,
  number,
  number,
  number,
];

/** Local-to-parent transform step for rotated objects and nested groups. */
export interface CollaborationTransform {
  readonly matrix?: CollaborationMatrix2D | undefined;
  readonly rotationDeg?: number | undefined;
  readonly pivotX?: number | undefined;
  readonly pivotY?: number | undefined;
  readonly translateX?: number | undefined;
  readonly translateY?: number | undefined;
  readonly scaleX?: number | undefined;
  readonly scaleY?: number | undefined;
}

/** Axis-aligned rectangle in page or sheet logical coordinates. */
export interface CollaborationRect {
  readonly x: number;
  readonly y: number;
  readonly width: number;
  readonly height: number;
}

/** Freeze-pane partition for spreadsheet viewports. */
export type CollaborationPane =
  "body" | "frozen-row" | "frozen-column" | "frozen-corner";

/** Viewport freeze-pane boundary dimensions in unscaled logical CSS pixels. */
export interface CollaborationFreezePane {
  readonly frozenWidth: number;
  readonly frozenHeight: number;
}

/** Current visible page/sheet/slide viewport used to cull and project peers. */
export interface CollaborationViewport {
  readonly pageKey: string;
  readonly scrollX: number;
  readonly scrollY: number;
  readonly width: number;
  readonly height: number;
  readonly zoom: number;
  readonly dpr?: number | undefined;
  readonly freezePane?: CollaborationFreezePane | undefined;
  readonly rotationDeg?: number | undefined;
}

/** Projected 2D point in overlay logical CSS coordinates. */
export interface CollaborationPoint {
  readonly x: number;
  readonly y: number;
}

/** Resolved geometry for a remote peer caret/selection on the active page. */
export interface CollaborationPeerGeometry {
  readonly pageKey: string;
  readonly pane?: CollaborationPane | undefined;
  readonly caret?: CollaborationRect | undefined;
  readonly selections?: readonly CollaborationRect[] | undefined;
  readonly transform?: CollaborationTransform | undefined;
  readonly parentTransforms?: readonly CollaborationTransform[] | undefined;
  readonly tabLabel?: string | undefined;
  readonly anchorId?: string | undefined;
}

/** Narrow structural peer descriptor consumed by the overlay layer. */
export interface CollaborationOverlayPeer {
  readonly replicaId: string;
  readonly displayName: string;
  readonly color: string;
  readonly isAgent?: boolean | undefined;
  readonly toolCategory?: string | undefined;
  readonly activity?: string | undefined;
  readonly online?: boolean | undefined;
  readonly status?: "resolved" | "hidden" | "unresolvable" | undefined;
  readonly pageKey?: string | undefined;
  readonly tabLabel?: string | undefined;
  readonly geometry?: CollaborationPeerGeometry | undefined;
}

/** Projected remote peer ready for painting or custom label rendering. */
export interface CollaborationRenderedPeer {
  readonly replicaId: string;
  readonly displayName: string;
  readonly color: string;
  readonly isAgent: boolean;
  readonly toolCategory?: string | undefined;
  readonly labelText: string;
  readonly pane: CollaborationPane;
  readonly anchorX: number;
  readonly anchorY: number;
  readonly caretPolygon?: readonly CollaborationPoint[] | undefined;
  readonly selectionPolygons: readonly (readonly CollaborationPoint[])[];
  readonly anchorId?: string | undefined;
}

/** Collision-stacked group of remote peer labels with expandable peer list state. */
export interface CollaborationLabelCluster {
  readonly id: string;
  readonly x: number;
  readonly y: number;
  readonly count: number;
  readonly expanded: boolean;
  readonly primaryPeer: CollaborationRenderedPeer;
  readonly peers: readonly CollaborationRenderedPeer[];
  readonly label: string;
}

/** Cardinal or diagonal indicator direction for same-page off-screen peers. */
export type CollaborationOffscreenDirection =
  | "up"
  | "down"
  | "left"
  | "right"
  | "up-left"
  | "up-right"
  | "down-left"
  | "down-right";

/** Descriptor for an off-screen same-page peer or a peer on another page/tab. */
export interface CollaborationOffscreenIndicator {
  readonly replicaId: string;
  readonly displayName: string;
  readonly color: string;
  readonly isAgent: boolean;
  readonly toolCategory?: string | undefined;
  readonly kind: "direction" | "tab";
  readonly direction?: CollaborationOffscreenDirection | undefined;
  readonly pageKey?: string | undefined;
  readonly tabLabel?: string | undefined;
  readonly x: number;
  readonly y: number;
  readonly anchorId?: string | undefined;
}

/** Reason follow mode exited automatically or explicitly. */
export type CollaborationFollowStopReason =
  | "manual-scroll"
  | "input"
  | "escape"
  | "target-offline"
  | "user-cancelled"
  | "unmounted"
  | "disposed";

/** Saved host viewport location allowing "Return to my location". */
export interface CollaborationReturnLocation {
  readonly pageKey: string;
  readonly scrollX: number;
  readonly scrollY: number;
  readonly zoom: number;
}

/** Complete immutable output of a single overlay projection and paint pass. */
export interface CollaborationOverlayFrame {
  readonly pageKey: string;
  readonly renderedPeers: readonly CollaborationRenderedPeer[];
  readonly clusters: readonly CollaborationLabelCluster[];
  readonly indicators: readonly CollaborationOffscreenIndicator[];
  readonly unresolvableReplicaIds: readonly string[];
  readonly followingReplicaId: string | null;
  readonly composing: boolean;
  readonly hasDeferredJump: boolean;
}

/** Configuration options for `CollaborationOverlay`. */
export interface CollaborationOverlayOptions {
  readonly labelMode?: "canvas" | "dom" | "none" | undefined;
  readonly collisionX?: number | undefined;
  readonly collisionY?: number | undefined;
  readonly programmaticScrollGraceMs?: number | undefined;
  readonly onStopFollow?:
    | ((
        reason: CollaborationFollowStopReason,
        replicaId: string | null,
      ) => void)
    | undefined;
  readonly onFollowJump?:
    ((peer: CollaborationOverlayPeer) => void) | undefined;
  readonly onFrame?: ((frame: CollaborationOverlayFrame) => void) | undefined;
}

/** Follow listener target abstraction for scroll/input/Escape auto-stop. */
export interface FollowEventTarget {
  addEventListener(
    type: string,
    listener: EventListenerOrEventListenerObject,
    options?: boolean | AddEventListenerOptions,
  ): void;
  removeEventListener(
    type: string,
    listener: EventListenerOrEventListenerObject,
    options?: boolean | AddEventListenerOptions,
  ): void;
}

const IDENTITY_MATRIX: CollaborationMatrix2D = [1, 0, 0, 1, 0, 0];
export const DEFAULT_COLLISION_X = 20;
export const DEFAULT_COLLISION_Y = 18;
export const DEFAULT_SCROLL_GRACE_MS = 180;
const INDICATOR_MARGIN = 12;

export function multiplyMatrix(
  outer: CollaborationMatrix2D,
  inner: CollaborationMatrix2D,
): CollaborationMatrix2D {
  return [
    outer[0] * inner[0] + outer[2] * inner[1],
    outer[1] * inner[0] + outer[3] * inner[1],
    outer[0] * inner[2] + outer[2] * inner[3],
    outer[1] * inner[2] + outer[3] * inner[3],
    outer[0] * inner[4] + outer[2] * inner[5] + outer[4],
    outer[1] * inner[4] + outer[3] * inner[5] + outer[5],
  ];
}

export function matrixFromTransform(
  t: CollaborationTransform,
): CollaborationMatrix2D {
  let m = t.matrix ?? IDENTITY_MATRIX;
  const tx = t.translateX ?? 0;
  const ty = t.translateY ?? 0;
  if (tx !== 0 || ty !== 0) m = multiplyMatrix([1, 0, 0, 1, tx, ty], m);
  const sx = t.scaleX ?? 1;
  const sy = t.scaleY ?? 1;
  if (sx !== 1 || sy !== 1) m = multiplyMatrix([sx, 0, 0, sy, 0, 0], m);
  const deg = t.rotationDeg ?? 0;
  if (deg !== 0) {
    const rad = (deg * Math.PI) / 180;
    const cos = Math.cos(rad);
    const sin = Math.sin(rad);
    const px = t.pivotX ?? 0;
    const py = t.pivotY ?? 0;
    m = multiplyMatrix(
      [cos, sin, -sin, cos, px - cos * px + sin * py, py - sin * px - cos * py],
      m,
    );
  }
  return m;
}

export function applyMatrix(
  m: CollaborationMatrix2D,
  x: number,
  y: number,
): CollaborationPoint {
  return { x: m[0] * x + m[2] * y + m[4], y: m[1] * x + m[3] * y + m[5] };
}

export function composeGeometryMatrix(
  geometry: CollaborationPeerGeometry,
): CollaborationMatrix2D {
  let m = geometry.transform
    ? multiplyMatrix(matrixFromTransform(geometry.transform), IDENTITY_MATRIX)
    : IDENTITY_MATRIX;
  for (const parent of geometry.parentTransforms ?? []) {
    m = multiplyMatrix(matrixFromTransform(parent), m);
  }
  return m;
}

export function projectRectToScreen(
  rect: CollaborationRect,
  matrix: CollaborationMatrix2D,
  pane: CollaborationPane,
  viewport: CollaborationViewport,
): readonly CollaborationPoint[] {
  const zoom = viewport.zoom > 0 ? viewport.zoom : 1;
  const scrollX =
    pane === "frozen-column" || pane === "frozen-corner" ? 0 : viewport.scrollX;
  const scrollY =
    pane === "frozen-row" || pane === "frozen-corner" ? 0 : viewport.scrollY;
  const viewportRot =
    viewport.rotationDeg && viewport.rotationDeg !== 0
      ? matrixFromTransform({
          rotationDeg: viewport.rotationDeg,
          pivotX: viewport.width / 2,
          pivotY: viewport.height / 2,
        })
      : undefined;
  const corners: readonly CollaborationPoint[] = [
    applyMatrix(matrix, rect.x, rect.y),
    applyMatrix(matrix, rect.x + rect.width, rect.y),
    applyMatrix(matrix, rect.x + rect.width, rect.y + rect.height),
    applyMatrix(matrix, rect.x, rect.y + rect.height),
  ];
  return corners.map((pt) => {
    const sx = pt.x * zoom - scrollX;
    const sy = pt.y * zoom - scrollY;
    return viewportRot ? applyMatrix(viewportRot, sx, sy) : { x: sx, y: sy };
  });
}

export function polygonBounds(
  points: readonly CollaborationPoint[],
): CollaborationRect {
  const first = points[0];
  if (!first) return { x: 0, y: 0, width: 0, height: 0 };
  let minX = first.x;
  let maxX = first.x;
  let minY = first.y;
  let maxY = first.y;
  for (let i = 1; i < points.length; i += 1) {
    const pt = points[i];
    if (!pt) continue;
    if (pt.x < minX) minX = pt.x;
    if (pt.x > maxX) maxX = pt.x;
    if (pt.y < minY) minY = pt.y;
    if (pt.y > maxY) maxY = pt.y;
  }
  return { x: minX, y: minY, width: maxX - minX, height: maxY - minY };
}

export function clipRegionForPane(
  pane: CollaborationPane,
  viewport: CollaborationViewport,
): CollaborationRect {
  const fw = Math.max(
    0,
    Math.min(viewport.width, viewport.freezePane?.frozenWidth ?? 0),
  );
  const fh = Math.max(
    0,
    Math.min(viewport.height, viewport.freezePane?.frozenHeight ?? 0),
  );
  switch (pane) {
    case "frozen-corner":
      return {
        x: 0,
        y: 0,
        width: fw || viewport.width,
        height: fh || viewport.height,
      };
    case "frozen-column":
      return {
        x: 0,
        y: fh,
        width: fw || viewport.width,
        height: Math.max(0, viewport.height - fh),
      };
    case "frozen-row":
      return {
        x: fw,
        y: 0,
        width: Math.max(0, viewport.width - fw),
        height: fh || viewport.height,
      };
    case "body":
      return {
        x: fw,
        y: fh,
        width: Math.max(0, viewport.width - fw),
        height: Math.max(0, viewport.height - fh),
      };
  }
}

export function rectsIntersect(
  a: CollaborationRect,
  b: CollaborationRect,
): boolean {
  return (
    a.x <= b.x + b.width &&
    a.x + a.width >= b.x &&
    a.y <= b.y + b.height &&
    a.y + a.height >= b.y
  );
}

export function formatPeerLabel(peer: CollaborationOverlayPeer): string {
  if (!peer.isAgent) return peer.displayName;
  return peer.toolCategory
    ? `${peer.displayName} (Agent: ${peer.toolCategory})`
    : `${peer.displayName} (Agent)`;
}

export function computeDirection(
  bounds: CollaborationRect,
  clip: CollaborationRect,
): CollaborationOffscreenDirection {
  const cx = bounds.x + bounds.width / 2;
  const cy = bounds.y + bounds.height / 2;
  const left = cx < clip.x;
  const right = cx > clip.x + clip.width;
  const up = cy < clip.y;
  const down = cy > clip.y + clip.height;
  if (up && left) return "up-left";
  if (up && right) return "up-right";
  if (down && left) return "down-left";
  if (down && right) return "down-right";
  if (up) return "up";
  if (down) return "down";
  if (left) return "left";
  return "right";
}

export function clamp(value: number, min: number, max: number): number {
  return max < min ? min : Math.min(max, Math.max(min, value));
}

export function isTypingOrNavigationKey(event: KeyboardEvent): boolean {
  if (event.ctrlKey || event.metaKey || event.altKey) {
    return "zyvxZYVX".includes(event.key);
  }
  return (
    event.key.length === 1 ||
    event.key === "Backspace" ||
    event.key === "Delete" ||
    event.key === "Enter" ||
    event.key === "Tab" ||
    event.key.startsWith("Arrow") ||
    event.key === "PageUp" ||
    event.key === "PageDown" ||
    event.key === "Home" ||
    event.key === "End"
  );
}

export function buildHexWithAlpha(color: string, alpha: number): string {
  const hex = /^#([0-9a-f]{6})$/i.exec(color.trim())?.[1];
  if (!hex) return color;
  const r = Number.parseInt(hex.slice(0, 2), 16);
  const g = Number.parseInt(hex.slice(2, 4), 16);
  const b = Number.parseInt(hex.slice(4, 6), 16);
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

/**
 * Standalone auto-stop follow controller triggered by manual scroll, local
 * input, Escape key, or target going offline. Never steals focus.
 */

/**
 * Pure projection helper transforming remote peer anchors into visible
 * geometry, collision-stacked label clusters, and off-screen indicators.
 */
export function projectCollaborationOverlay(
  peers: readonly CollaborationOverlayPeer[],
  viewport: CollaborationViewport,
  options?: {
    readonly expandedClusterIds?: ReadonlySet<string> | undefined;
    readonly collisionX?: number | undefined;
    readonly collisionY?: number | undefined;
    readonly followingReplicaId?: string | null | undefined;
    readonly composing?: boolean | undefined;
    readonly hasDeferredJump?: boolean | undefined;
  },
): CollaborationOverlayFrame {
  const renderedPeers: CollaborationRenderedPeer[] = [];
  const indicators: CollaborationOffscreenIndicator[] = [];
  const unresolvableReplicaIds: string[] = [];

  for (const peer of peers) {
    if (peer.online === false || peer.status === "hidden") continue;
    if (peer.status === "unresolvable") {
      unresolvableReplicaIds.push(peer.replicaId);
      continue;
    }

    const geometry = peer.geometry;
    const peerPageKey = geometry?.pageKey ?? peer.pageKey;
    if (!peerPageKey) {
      unresolvableReplicaIds.push(peer.replicaId);
      continue;
    }

    const baseMeta = {
      replicaId: peer.replicaId,
      displayName: peer.displayName,
      color: peer.color,
      isAgent: peer.isAgent === true,
      ...(peer.toolCategory !== undefined
        ? { toolCategory: peer.toolCategory }
        : {}),
      ...(geometry?.anchorId !== undefined
        ? { anchorId: geometry.anchorId }
        : {}),
    };

    if (peerPageKey !== viewport.pageKey) {
      const tabLabel = geometry?.tabLabel ?? peer.tabLabel;
      indicators.push({
        ...baseMeta,
        kind: "tab",
        pageKey: peerPageKey,
        ...(tabLabel ? { tabLabel } : {}),
        x: INDICATOR_MARGIN,
        y: INDICATOR_MARGIN,
      });
      continue;
    }

    if (
      !geometry ||
      (!geometry.caret &&
        (!geometry.selections || geometry.selections.length === 0))
    )
      continue;

    const pane: CollaborationPane = geometry.pane ?? "body";
    const clip = clipRegionForPane(pane, viewport);
    const matrix = composeGeometryMatrix(geometry);
    const selectionPolygons: (readonly CollaborationPoint[])[] = [];
    let visibleAny = false;
    let referenceBounds: CollaborationRect | undefined;

    for (const sel of geometry.selections ?? []) {
      const poly = projectRectToScreen(sel, matrix, pane, viewport);
      const bounds = polygonBounds(poly);
      if (!referenceBounds) referenceBounds = bounds;
      if (rectsIntersect(bounds, clip)) {
        visibleAny = true;
        selectionPolygons.push(poly);
      }
    }

    let caretPolygon: readonly CollaborationPoint[] | undefined;
    if (geometry.caret) {
      const poly = projectRectToScreen(geometry.caret, matrix, pane, viewport);
      const bounds = polygonBounds(poly);
      referenceBounds = bounds;
      if (rectsIntersect(bounds, clip)) {
        visibleAny = true;
        caretPolygon = poly;
      }
    }

    if (!visibleAny) {
      if (referenceBounds) {
        indicators.push({
          ...baseMeta,
          kind: "direction",
          direction: computeDirection(referenceBounds, clip),
          pageKey: peerPageKey,
          x: clamp(
            referenceBounds.x + referenceBounds.width / 2,
            clip.x + INDICATOR_MARGIN,
            clip.x + clip.width - INDICATOR_MARGIN,
          ),
          y: clamp(
            referenceBounds.y + referenceBounds.height / 2,
            clip.y + INDICATOR_MARGIN,
            clip.y + clip.height - INDICATOR_MARGIN,
          ),
        });
      }
      continue;
    }

    const anchorRect = caretPolygon
      ? polygonBounds(caretPolygon)
      : selectionPolygons[0]
        ? polygonBounds(selectionPolygons[0])
        : { x: 0, y: 0, width: 0, height: 0 };

    renderedPeers.push({
      ...baseMeta,
      labelText: formatPeerLabel(peer),
      pane,
      anchorX: clamp(anchorRect.x, clip.x, clip.x + clip.width),
      anchorY: clamp(anchorRect.y, clip.y, clip.y + clip.height),
      ...(caretPolygon ? { caretPolygon } : {}),
      selectionPolygons,
    });
  }

  const collisionX = options?.collisionX ?? DEFAULT_COLLISION_X;
  const collisionY = options?.collisionY ?? DEFAULT_COLLISION_Y;
  const expandedSet = options?.expandedClusterIds;
  const groups: CollaborationRenderedPeer[][] = [];

  for (const peer of renderedPeers) {
    const match = groups.find((group) => {
      const head = group[0];
      return (
        head !== undefined &&
        Math.abs(head.anchorX - peer.anchorX) <= collisionX &&
        Math.abs(head.anchorY - peer.anchorY) <= collisionY
      );
    });
    if (match) match.push(peer);
    else groups.push([peer]);
  }

  const clusters: CollaborationLabelCluster[] = [];
  for (const group of groups) {
    const primaryPeer = group[0];
    if (!primaryPeer) continue;
    const id = `cluster:${viewport.pageKey}:${group
      .map((p) => p.replicaId)
      .sort()
      .join(",")}`;
    clusters.push({
      id,
      x: primaryPeer.anchorX,
      y: primaryPeer.anchorY,
      count: group.length,
      expanded: expandedSet?.has(id) === true,
      primaryPeer,
      peers: group,
      label:
        group.length === 1
          ? primaryPeer.labelText
          : `${primaryPeer.displayName} +${group.length - 1}`,
    });
  }

  return {
    pageKey: viewport.pageKey,
    renderedPeers,
    clusters,
    indicators,
    unresolvableReplicaIds,
    followingReplicaId: options?.followingReplicaId ?? null,
    composing: options?.composing === true,
    hasDeferredJump: options?.hasDeferredJump === true,
  };
}
