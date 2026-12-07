import type {
  DrawRect,
  DrawingRegion,
  SceneNode,
} from "@open-document/wasm/abi/drawing";

export function sameNode(before: SceneNode, after: SceneNode): boolean {
  const a = before.bounds;
  const b = after.bounds;
  return (
    before.nodeId === after.nodeId &&
    before.contentHash === after.contentHash &&
    a.x === b.x &&
    a.y === b.y &&
    a.width === b.width &&
    a.height === b.height
  );
}

export function sameRaster(
  before: DrawingRegion,
  after: DrawingRegion,
): boolean {
  return (
    before.width === after.width &&
    before.height === after.height &&
    before.backingClip === after.backingClip &&
    before.deviceClips === after.deviceClips &&
    before.imageSampling === after.imageSampling &&
    before.strokeRaster === after.strokeRaster &&
    before.glyphRaster === after.glyphRaster
  );
}

const pixelFringe = 2;

/** Union old and new paint bounds, including nodes whose relative order changed. */
export function sceneDamage(
  before: readonly SceneNode[],
  after: readonly SceneNode[],
  scale: number,
  width: number,
  height: number,
  staticCount = 0,
): DrawRect {
  const remaining = new Map(
    before
      .slice(staticCount)
      .map((node, index) => [node.nodeId, { node, index }]),
  );
  let left = Infinity,
    top = Infinity,
    right = -Infinity,
    bottom = -Infinity;
  const include = ({ x, y, width, height }: DrawRect) => {
    left = Math.min(left, x);
    top = Math.min(top, y);
    right = Math.max(right, x + width);
    bottom = Math.max(bottom, y + height);
  };
  let furthest = -1;
  let reused = false;
  for (let index = staticCount; index < after.length; index++) {
    const node = after[index]!;
    const old = remaining.get(node.nodeId);
    remaining.delete(node.nodeId);
    if (!old) include(node.bounds);
    else {
      const same = sameNode(old.node, node);
      reused ||= same;
      if (old.index < furthest || !same) {
        include(old.node.bounds);
        include(node.bounds);
      }
      furthest = Math.max(furthest, old.index);
    }
  }
  // When every active span changes, preserve full-pass raster behavior
  // without repainting the cached static layer.
  if (!reused && after.length - staticCount > 1)
    return { x: 0, y: 0, width, height };
  for (const { node } of remaining.values()) include(node.bounds);
  if (left > right || top > bottom) return { x: 0, y: 0, width: 0, height: 0 };
  const x = Math.max(0, Math.floor(left * scale) - pixelFringe);
  const y = Math.max(0, Math.floor(top * scale) - pixelFringe);
  return {
    x,
    y,
    width: Math.max(
      0,
      Math.min(width, Math.ceil(right * scale) + pixelFringe) - x,
    ),
    height: Math.max(
      0,
      Math.min(height, Math.ceil(bottom * scale) + pixelFringe) - y,
    ),
  };
}

export function intersectsDamage(
  node: SceneNode,
  damage: DrawRect,
  scale: number,
): boolean {
  const { x, y, width, height } = node.bounds;
  return (
    x * scale - pixelFringe < damage.x + damage.width &&
    y * scale - pixelFringe < damage.y + damage.height &&
    (x + width) * scale + pixelFringe > damage.x &&
    (y + height) * scale + pixelFringe > damage.y
  );
}

export function staticNodes(nodes: readonly SceneNode[]): readonly SceneNode[] {
  const firstActive = nodes.findIndex(
    ({ nodeId }) =>
      !["paper", "background", "watermark", "page-content"].includes(nodeId) &&
      !nodeId.startsWith("master:"),
  );
  return firstActive < 0 ? nodes : nodes.slice(0, firstActive);
}
