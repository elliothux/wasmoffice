import type {
  DrawRect,
  DrawingRegion,
  SceneNode,
} from "@wasmoffice/wasm/abi/drawing";
import { sameSceneHash } from "@wasmoffice/wasm/abi/flat-scene";

export function sameNode(before: SceneNode, after: SceneNode): boolean {
  const a = before.bounds;
  const b = after.bounds;
  return (
    before.nodeId === after.nodeId &&
    sameSceneHash(before, after) &&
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

/** Union paint bounds. Ordered inputs must have matching, unique node IDs. */
export function sceneDamage(
  before: readonly SceneNode[],
  after: readonly SceneNode[],
  scale: number,
  width: number,
  height: number,
  staticCount = 0,
  ordered = false,
): DrawRect {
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
  let reused = false;
  if (ordered) {
    for (let index = staticCount; index < after.length; index++) {
      const old = before[index]!;
      const node = after[index]!;
      if (sameNode(old, node)) reused = true;
      else {
        include(old.bounds);
        include(node.bounds);
      }
    }
  } else {
    const remaining = new Map<string, number>();
    for (let index = staticCount; index < before.length; index++)
      remaining.set(before[index]!.nodeId, index);
    let furthest = -1;
    for (let index = staticCount; index < after.length; index++) {
      const node = after[index]!;
      const old = remaining.get(node.nodeId);
      remaining.delete(node.nodeId);
      if (old === undefined) include(node.bounds);
      else {
        const previous = before[old]!;
        const same = sameNode(previous, node);
        reused ||= same;
        if (old < furthest || !same) {
          include(previous.bounds);
          include(node.bounds);
        }
        furthest = Math.max(furthest, old);
      }
    }
    for (const index of remaining.values()) include(before[index]!.bounds);
  }
  // When every active span changes, preserve full-pass raster behavior
  // without repainting the cached static layer.
  if (!reused && after.length - staticCount > 1)
    return { x: 0, y: 0, width, height };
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

/** Merge adjacent excluded spans so the raster Worker can skip them together. */
export function rasterPatchNodes(
  nodes: readonly SceneNode[],
  base: ReadonlySet<string>,
  damage: DrawRect,
  scale: number,
): readonly SceneNode[] {
  const grouped: SceneNode[] = [];
  let excluded: SceneNode | undefined;
  for (const node of nodes) {
    if (
      node.commandCount === 0 ||
      base.has(node.nodeId) ||
      intersectsDamage(node, damage, scale)
    ) {
      excluded = undefined;
      grouped.push(node);
    } else if (excluded && excluded.byteEnd === node.byteOffset) {
      excluded.byteEnd = node.byteEnd;
      excluded.commandCount += node.commandCount;
    } else {
      excluded = { ...node };
      grouped.push(excluded);
    }
  }
  return grouped.length < nodes.length ? grouped : nodes;
}

export function staticNodeCount(nodes: readonly SceneNode[]): number {
  const firstActive = nodes.findIndex(
    ({ nodeId }) =>
      !["paper", "background", "watermark", "page-content"].includes(nodeId) &&
      !nodeId.startsWith("master:"),
  );
  return firstActive < 0 ? nodes.length : firstActive;
}

export function sameNodeOrder(
  before: readonly SceneNode[],
  after: readonly SceneNode[],
): boolean {
  if (before.length !== after.length) return false;
  for (let index = 0; index < after.length; index++)
    if (before[index]!.nodeId !== after[index]!.nodeId) return false;
  return true;
}
