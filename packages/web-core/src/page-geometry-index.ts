import type {
  ProtocolGeometryCaret,
  ProtocolGeometryLine,
  ProtocolGeometryMergedCell,
  ProtocolGeometryObject,
  ProtocolGeometryRect,
  ProtocolGeometryTable,
  ProtocolPageGeometryIndex,
} from "@wasmoffice/wasm/protocol-manifest";

export type {
  ProtocolGeometryCaret,
  ProtocolGeometryLine,
  ProtocolGeometryMergedCell,
  ProtocolGeometryObject,
  ProtocolGeometryRect,
  ProtocolGeometryTable,
  ProtocolPageGeometryIndex,
};

export type AffineMatrix = readonly [
  number,
  number,
  number,
  number,
  number,
  number,
];

export interface GeometryPoint {
  readonly x: number;
  readonly y: number;
}

export interface ViewportTransform {
  readonly zoom: number;
  readonly dpr?: number | undefined;
  readonly scrollX?: number | undefined;
  readonly scrollY?: number | undefined;
  readonly originX?: number | undefined;
  readonly originY?: number | undefined;
  readonly pageX?: number | undefined;
  readonly pageY?: number | undefined;
}

export interface PageGeometryBinding {
  readonly documentId: string;
  readonly revision: number;
  readonly layoutId: number;
  readonly page: number;
}

export type ObjectTransformSpace = "page" | "object-local";
export type TableBoundsSpace = "page" | "table-local";

export interface PageGeometryIndexCacheOptions {
  readonly objectTransformSpace?: ObjectTransformSpace | undefined;
  readonly tableBoundsSpace?: TableBoundsSpace | undefined;
}

export interface GeometryCaretHit {
  readonly paragraph: number;
  readonly lineIndex: number;
  readonly offset: number;
  readonly affinity: string;
  readonly bidiLevel: number;
  readonly frameStart: number | undefined;
  readonly x: number;
  readonly y: number;
  readonly height: number;
  readonly readOnlyReason: string;
}

export interface GeometryTableCellHit {
  readonly tableId: string;
  readonly row: number;
  readonly col: number;
  readonly rowSpan: number;
  readonly colSpan: number;
  readonly merged: boolean;
  readonly bounds: ProtocolGeometryRect;
}

export interface DragPreviewState {
  readonly objectId: string;
  readonly startX: number;
  readonly startY: number;
  readonly dx: number;
  readonly dy: number;
  readonly transform: AffineMatrix;
}

const identityMatrix: AffineMatrix = [1, 0, 0, 1, 0, 0];
const clipEpsilon = 0.01;
const detEpsilon = 1e-12;

function viewportScale(transform: ViewportTransform): number {
  const scale = transform.zoom * (transform.dpr ?? 1);
  if (!Number.isFinite(scale) || scale <= 0) {
    throw new RangeError(`Invalid viewport scale: ${scale}`);
  }
  return scale;
}

/** Convert screen/viewport coordinates to page coordinates. */
export function screenToPage(
  x: number,
  y: number,
  transform: ViewportTransform,
): GeometryPoint {
  const scale = viewportScale(transform);
  return {
    x:
      (x - (transform.originX ?? 0) + (transform.scrollX ?? 0)) / scale -
      (transform.pageX ?? 0),
    y:
      (y - (transform.originY ?? 0) + (transform.scrollY ?? 0)) / scale -
      (transform.pageY ?? 0),
  };
}

/** Convert page coordinates to screen/viewport coordinates. */
export function pageToScreen(
  x: number,
  y: number,
  transform: ViewportTransform,
): GeometryPoint {
  const scale = viewportScale(transform);
  return {
    x:
      (transform.originX ?? 0) -
      (transform.scrollX ?? 0) +
      ((transform.pageX ?? 0) + x) * scale,
    y:
      (transform.originY ?? 0) -
      (transform.scrollY ?? 0) +
      ((transform.pageY ?? 0) + y) * scale,
  };
}

function asAffineMatrix(
  values: readonly number[] | undefined,
): AffineMatrix | undefined {
  if (!values || values.length !== 6) return undefined;
  const a = values[0]!;
  const b = values[1]!;
  const c = values[2]!;
  const d = values[3]!;
  const e = values[4]!;
  const f = values[5]!;
  if (
    !Number.isFinite(a) ||
    !Number.isFinite(b) ||
    !Number.isFinite(c) ||
    !Number.isFinite(d) ||
    !Number.isFinite(e) ||
    !Number.isFinite(f)
  ) {
    return undefined;
  }
  return [a, b, c, d, e, f];
}

function applyInverseMatrix(
  matrix: AffineMatrix,
  x: number,
  y: number,
): GeometryPoint | undefined {
  const [a, b, c, d, e, f] = matrix;
  const det = a * d - b * c;
  if (Math.abs(det) <= detEpsilon) return undefined;
  const tx = x - e;
  const ty = y - f;
  return {
    x: (d * tx - c * ty) / det,
    y: (-b * tx + a * ty) / det,
  };
}

function pointInRect(
  x: number,
  y: number,
  rect: ProtocolGeometryRect,
  tolerance = 0,
): boolean {
  return (
    x >= rect.x - tolerance &&
    x <= rect.x + rect.width + tolerance &&
    y >= rect.y - tolerance &&
    y <= rect.y + rect.height + tolerance
  );
}

function distanceToInterval(value: number, start: number, end: number): number {
  const lo = Math.min(start, end);
  const hi = Math.max(start, end);
  if (value < lo) return lo - value;
  if (value > hi) return value - hi;
  return 0;
}

function distanceToSegment(
  px: number,
  py: number,
  ax: number,
  ay: number,
  bx: number,
  by: number,
): number {
  const dx = bx - ax;
  const dy = by - ay;
  const lenSq = dx * dx + dy * dy;
  if (lenSq <= detEpsilon) return Math.hypot(px - ax, py - ay);
  const t = Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / lenSq));
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
}

function findBoundIndex(
  bounds: readonly number[],
  value: number,
  offset: number,
): number {
  if (bounds.length < 2) return -1;
  const last = bounds.length - 1;
  for (let i = 0; i < last; i++) {
    const start = bounds[i]! + offset;
    const end = bounds[i + 1]! + offset;
    const lo = Math.min(start, end);
    const hi = Math.max(start, end);
    const edgeEpsilon = i === last - 1 ? clipEpsilon : 0;
    if (value >= lo - clipEpsilon && value <= hi + edgeEpsilon) {
      return i;
    }
  }
  return -1;
}

function isObjectRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null;
}

/** Narrow an unknown payload (e.g. from a layout response) to `ProtocolPageGeometryIndex`. */
export function isPageGeometryIndex(
  value: unknown,
): value is ProtocolPageGeometryIndex {
  if (!isObjectRecord(value)) return false;
  return (
    typeof value.revision === "number" &&
    typeof value.layoutId === "number" &&
    typeof value.page === "number" &&
    typeof value.width === "number" &&
    typeof value.height === "number" &&
    Array.isArray(value.objects) &&
    Array.isArray(value.lines) &&
    Array.isArray(value.tables)
  );
}

interface CachedPageEntry {
  readonly index: ProtocolPageGeometryIndex;
  readonly objectsDesc: readonly ProtocolGeometryObject[];
}

/**
 * Client-side cache of MoonBit `PageGeometryIndex` snapshots bound to
 * `{ documentId, revision, layoutId, page }`. Performs zero-Worker coordinate
 * mapping, inverse-transformed object hit testing, bidi-aware caret snapping,
 * and merged-cell table lookup.
 */
export class PageGeometryIndexCache {
  private readonly objectTransformSpace: ObjectTransformSpace;
  private readonly tableBoundsSpace: TableBoundsSpace;
  private readonly pages = new Map<number, CachedPageEntry>();
  private documentId: string | undefined;
  private revision: number | undefined;
  private layoutId: number | undefined;
  private activePage: number | undefined;

  constructor(options: PageGeometryIndexCacheOptions = {}) {
    this.objectTransformSpace = options.objectTransformSpace ?? "page";
    this.tableBoundsSpace = options.tableBoundsSpace ?? "page";
  }

  get currentBinding(): PageGeometryBinding | undefined {
    if (
      this.documentId === undefined ||
      this.revision === undefined ||
      this.layoutId === undefined ||
      this.activePage === undefined
    ) {
      return undefined;
    }
    return {
      documentId: this.documentId,
      revision: this.revision,
      layoutId: this.layoutId,
      page: this.activePage,
    };
  }

  /** Store a page index under its `{ documentId, revision, layoutId, page }` binding. */
  set(binding: PageGeometryBinding, index: ProtocolPageGeometryIndex): void {
    if (
      index.revision !== binding.revision ||
      index.layoutId !== binding.layoutId ||
      index.page !== binding.page
    ) {
      throw new Error(
        `PageGeometryIndex binding mismatch: expected r${binding.revision}/l${binding.layoutId}/p${binding.page}, got r${index.revision}/l${index.layoutId}/p${index.page}`,
      );
    }
    if (
      this.documentId !== binding.documentId ||
      this.revision !== binding.revision ||
      this.layoutId !== binding.layoutId
    ) {
      this.pages.clear();
      this.documentId = binding.documentId;
      this.revision = binding.revision;
      this.layoutId = binding.layoutId;
    }
    const objectsDesc = index.objects
      .map((object, order) => ({ object, order }))
      .sort((a, b) =>
        b.object.zIndex !== a.object.zIndex
          ? b.object.zIndex - a.object.zIndex
          : b.order - a.order,
      )
      .map((item) => item.object);
    this.pages.set(binding.page, { index, objectsDesc });
    this.activePage = binding.page;
  }

  setActivePage(page: number): void {
    this.activePage = page;
  }

  isFresh(binding: PageGeometryBinding): boolean {
    return (
      this.documentId === binding.documentId &&
      this.revision === binding.revision &&
      this.layoutId === binding.layoutId &&
      this.pages.has(binding.page)
    );
  }

  get(binding?: PageGeometryBinding): ProtocolPageGeometryIndex | undefined {
    if (binding) {
      if (!this.isFresh(binding)) return undefined;
      return this.pages.get(binding.page)?.index;
    }
    if (this.activePage === undefined) return undefined;
    return this.pages.get(this.activePage)?.index;
  }

  invalidate(page?: number | undefined): void {
    if (page === undefined) {
      this.clear();
      return;
    }
    this.pages.delete(page);
    if (this.activePage === page) this.activePage = undefined;
  }

  clear(): void {
    this.pages.clear();
    this.documentId = undefined;
    this.revision = undefined;
    this.layoutId = undefined;
    this.activePage = undefined;
  }

  screenToPage(
    x: number,
    y: number,
    transform: ViewportTransform,
  ): GeometryPoint {
    return screenToPage(x, y, transform);
  }

  pageToScreen(
    x: number,
    y: number,
    transform: ViewportTransform,
  ): GeometryPoint {
    return pageToScreen(x, y, transform);
  }

  /** Return the topmost object hit at `(pageX, pageY)` using inverse affine transforms. */
  hitTestObject(
    pageX: number,
    pageY: number,
    page = this.activePage,
    tolerance = 0,
  ): ProtocolGeometryObject | undefined {
    if (page === undefined) return undefined;
    const entry = this.pages.get(page);
    if (!entry) return undefined;
    for (const object of entry.objectsDesc) {
      if (this.objectContains(object, pageX, pageY, tolerance)) return object;
    }
    return undefined;
  }

  /** Return all objects hit at `(pageX, pageY)` in descending z-order. */
  hitTestObjects(
    pageX: number,
    pageY: number,
    page = this.activePage,
    tolerance = 0,
  ): readonly ProtocolGeometryObject[] {
    if (page === undefined) return [];
    const entry = this.pages.get(page);
    if (!entry) return [];
    const hits: ProtocolGeometryObject[] = [];
    for (const object of entry.objectsDesc) {
      if (this.objectContains(object, pageX, pageY, tolerance))
        hits.push(object);
    }
    return hits;
  }

  /**
   * Find the nearest line respecting `cellClip`, then snap to the nearest
   * MoonBit-computed caret stop (preserving RTL/bidi order, ligature stops,
   * affinity, bidiLevel, and frameStart).
   */
  hitTestTextCaret(
    pageX: number,
    pageY: number,
    page = this.activePage,
  ): GeometryCaretHit | undefined {
    if (page === undefined) return undefined;
    const entry = this.pages.get(page);
    if (!entry) return undefined;
    let bestLine: ProtocolGeometryLine | undefined;
    let bestInside = false;
    let bestDy = Infinity;
    let bestDx = Infinity;
    let bestDist = Infinity;
    for (const line of entry.index.lines) {
      if (line.carets.length === 0) continue;
      if (
        line.cellClip &&
        !pointInRect(pageX, pageY, line.cellClip, clipEpsilon)
      ) {
        continue;
      }
      const metrics = this.lineDistance(line, pageX, pageY);
      const better =
        !bestLine ||
        (metrics.inside && !bestInside) ||
        (metrics.inside === bestInside &&
          (metrics.inside
            ? metrics.dist < bestDist - 1e-6
            : metrics.dy < bestDy - 1e-6 ||
              (Math.abs(metrics.dy - bestDy) <= 1e-6 &&
                metrics.dx < bestDx - 1e-6) ||
              (Math.abs(metrics.dy - bestDy) <= 1e-6 &&
                Math.abs(metrics.dx - bestDx) <= 1e-6 &&
                metrics.dist < bestDist - 1e-6)));
      if (better) {
        bestLine = line;
        bestInside = metrics.inside;
        bestDy = metrics.dy;
        bestDx = metrics.dx;
        bestDist = metrics.dist;
      }
    }
    if (!bestLine) return undefined;
    const caret = nearestCaretStop(bestLine, pageX, pageY);
    if (!caret) return undefined;
    return {
      paragraph: bestLine.paragraph,
      lineIndex: bestLine.lineIndex,
      offset: caret.offset,
      affinity: caret.affinity,
      bidiLevel: caret.bidiLevel ?? bestLine.baseLevel,
      frameStart: caret.frameStart,
      x: caret.x,
      y: caret.y,
      height: caret.height,
      readOnlyReason: bestLine.readOnlyReason,
    };
  }

  /** Find the table cell at `(pageX, pageY)`, expanding to merged cell span when applicable. */
  hitTestTableCell(
    pageX: number,
    pageY: number,
    page = this.activePage,
  ): GeometryTableCellHit | undefined {
    if (page === undefined) return undefined;
    const entry = this.pages.get(page);
    if (!entry) return undefined;
    const offsetTable = this.tableBoundsSpace === "table-local";
    let best: { hit: GeometryTableCellHit; area: number } | undefined;
    for (let i = entry.index.tables.length - 1; i >= 0; i--) {
      const table = entry.index.tables[i]!;
      const area = Math.max(0, table.width) * Math.max(0, table.height);
      if (best && area >= best.area) continue;
      if (!pointInRect(pageX, pageY, table, clipEpsilon)) continue;
      const hit = this.resolveTableCell(table, pageX, pageY, offsetTable);
      if (hit) best = { hit, area };
    }
    return best?.hit;
  }

  private objectContains(
    object: ProtocolGeometryObject,
    pageX: number,
    pageY: number,
    tolerance: number,
  ): boolean {
    let localX = pageX;
    let localY = pageY;
    const matrix = asAffineMatrix(object.transform);
    if (matrix) {
      const inverted = applyInverseMatrix(matrix, pageX, pageY);
      if (!inverted) return false;
      localX = inverted.x;
      localY = inverted.y;
    } else if (object.transform.length === 6) {
      return false;
    }
    if (this.objectTransformSpace === "object-local") {
      return (
        localX >= -tolerance &&
        localX <= object.width + tolerance &&
        localY >= -tolerance &&
        localY <= object.height + tolerance
      );
    }
    return pointInRect(localX, localY, object, tolerance);
  }

  private lineDistance(
    line: ProtocolGeometryLine,
    pageX: number,
    pageY: number,
  ): { inside: boolean; dy: number; dx: number; dist: number } {
    const vertical = asAffineMatrix(line.vertical);
    if (vertical) {
      let minSegDist = Infinity;
      for (const caret of line.carets) {
        const endX = caret.x + caret.height * vertical[2];
        const endY = caret.y + caret.height * vertical[3];
        const seg = distanceToSegment(
          pageX,
          pageY,
          caret.x,
          caret.y,
          endX,
          endY,
        );
        if (seg < minSegDist) minSegDist = seg;
      }
      const inside = minSegDist <= Math.max(2, line.height * 0.5);
      return { inside, dy: minSegDist, dx: 0, dist: minSegDist };
    }
    const left = line.cellClip ? Math.max(line.x, line.cellClip.x) : line.x;
    const right = line.cellClip
      ? Math.min(line.x + line.width, line.cellClip.x + line.cellClip.width)
      : line.x + line.width;
    const top = line.cellClip ? Math.max(line.y, line.cellClip.y) : line.y;
    const bottom = line.cellClip
      ? Math.min(line.y + line.height, line.cellClip.y + line.cellClip.height)
      : line.y + line.height;
    const dx = distanceToInterval(pageX, left, right);
    const dy = distanceToInterval(pageY, top, bottom);
    const inside = dx <= clipEpsilon && dy <= clipEpsilon;
    const centerDist = Math.hypot(
      pageX - (left + right) / 2,
      pageY - (top + bottom) / 2,
    );
    return { inside, dy, dx, dist: inside ? centerDist : Math.hypot(dx, dy) };
  }

  private resolveTableCell(
    table: ProtocolGeometryTable,
    pageX: number,
    pageY: number,
    offsetLocal: boolean,
  ): GeometryTableCellHit | undefined {
    const offsetX = offsetLocal ? table.x : 0;
    const offsetY = offsetLocal ? table.y : 0;
    if (table.rowBounds.length < 2 || table.colBounds.length < 2) {
      for (const merge of table.mergedCells) {
        const bounds: ProtocolGeometryRect = {
          x: merge.bounds.x + offsetX,
          y: merge.bounds.y + offsetY,
          width: merge.bounds.width,
          height: merge.bounds.height,
        };
        if (pointInRect(pageX, pageY, bounds, clipEpsilon)) {
          return {
            tableId: table.id,
            row: merge.row,
            col: merge.col,
            rowSpan: merge.rowSpan,
            colSpan: merge.colSpan,
            merged: true,
            bounds,
          };
        }
      }
      return undefined;
    }
    const row = findBoundIndex(table.rowBounds, pageY, offsetY);
    const col = findBoundIndex(table.colBounds, pageX, offsetX);
    if (row < 0 || col < 0) return undefined;
    for (const merge of table.mergedCells) {
      if (
        row >= merge.row &&
        row < merge.row + merge.rowSpan &&
        col >= merge.col &&
        col < merge.col + merge.colSpan
      ) {
        return {
          tableId: table.id,
          row: merge.row,
          col: merge.col,
          rowSpan: merge.rowSpan,
          colSpan: merge.colSpan,
          merged: true,
          bounds: {
            x: merge.bounds.x + offsetX,
            y: merge.bounds.y + offsetY,
            width: merge.bounds.width,
            height: merge.bounds.height,
          },
        };
      }
    }
    const x0 = table.colBounds[col]! + offsetX;
    const x1 = table.colBounds[col + 1]! + offsetX;
    const y0 = table.rowBounds[row]! + offsetY;
    const y1 = table.rowBounds[row + 1]! + offsetY;
    return {
      tableId: table.id,
      row,
      col,
      rowSpan: 1,
      colSpan: 1,
      merged: false,
      bounds: {
        x: Math.min(x0, x1),
        y: Math.min(y0, y1),
        width: Math.abs(x1 - x0),
        height: Math.abs(y1 - y0),
      },
    };
  }
}

function nearestCaretStop(
  line: ProtocolGeometryLine,
  pageX: number,
  pageY: number,
): ProtocolGeometryCaret | undefined {
  const vertical = asAffineMatrix(line.vertical);
  const regular = line.carets.filter((c) => c.frameStart === undefined);
  const candidates = regular.length > 0 ? regular : line.carets;
  let best: ProtocolGeometryCaret | undefined;
  let bestDist = Infinity;
  let bestSecondary = Infinity;
  for (const caret of candidates) {
    const dist = vertical
      ? distanceToSegment(
          pageX,
          pageY,
          caret.x,
          caret.y,
          caret.x + caret.height * vertical[2],
          caret.y + caret.height * vertical[3],
        )
      : Math.abs(pageX - caret.x);
    const secondary = vertical
      ? Math.hypot(pageX - caret.x, pageY - caret.y)
      : distanceToInterval(pageY, caret.y, caret.y + caret.height);
    const better =
      !best ||
      dist < bestDist - 1e-6 ||
      (Math.abs(dist - bestDist) <= 1e-6 &&
        (secondary < bestSecondary - 1e-6 ||
          (Math.abs(secondary - bestSecondary) <= 1e-6 &&
            caret.affinity === "after" &&
            best.affinity === "before")));
    if (better) {
      best = caret;
      bestDist = dist;
      bestSecondary = secondary;
    }
  }
  if (!vertical) {
    const graphemes: {
      left: ProtocolGeometryCaret;
      right: ProtocolGeometryCaret;
    }[] = [];
    for (let i = 0; i + 1 < candidates.length; i++) {
      const a = candidates[i]!;
      const b = candidates[i + 1]!;
      if (a.affinity !== "after" || b.affinity !== "before") continue;
      if (b.offset <= a.offset) continue;
      const left = a.x <= b.x ? a : b;
      const right = a.x <= b.x ? b : a;
      graphemes.push({ left, right });
    }
    for (const grapheme of graphemes) {
      const { left, right } = grapheme;
      if (pageX <= left.x || pageX > right.x) continue;
      if (left.offset > right.offset && Math.abs(pageX - right.x) <= 1e-6) {
        const next = graphemes.find(
          (g) =>
            Math.abs(g.left.x - pageX) <= 1e-6 &&
            g.left.offset < g.right.offset,
        );
        if (next) return next.left;
      }
      const candidate = pageX > (left.x + right.x) / 2 ? right : left;
      return best &&
        candidate.offset === best.offset &&
        Math.abs(candidate.x - best.x) <= 1e-6
        ? best
        : candidate;
    }
  }
  return best;
}

/**
 * Local pointer-move drag preview tracker (zero Worker round-trips during move).
 * Yields the final delta/transform on `commit()` for a single core commit on pointerup.
 */
export class LocalDragPreview {
  private state: DragPreviewState | undefined;
  private baseTransform: AffineMatrix = identityMatrix;

  get active(): boolean {
    return this.state !== undefined;
  }

  get current(): DragPreviewState | undefined {
    return this.state;
  }

  begin(
    objectId: string,
    startX: number,
    startY: number,
    baseTransform?: readonly number[] | undefined,
  ): DragPreviewState {
    const transform = asAffineMatrix(baseTransform) ?? identityMatrix;
    this.baseTransform = transform;
    this.state = {
      objectId,
      startX,
      startY,
      dx: 0,
      dy: 0,
      transform,
    };
    return this.state;
  }

  update(x: number, y: number): DragPreviewState | undefined {
    const current = this.state;
    if (!current) return undefined;
    const dx = x - current.startX;
    const dy = y - current.startY;
    return this.updateDelta(dx, dy);
  }

  updateDelta(
    dx: number,
    dy: number,
    overrideTransform?: readonly number[] | undefined,
  ): DragPreviewState | undefined {
    const current = this.state;
    if (!current) return undefined;
    const [a, b, c, d, e, f] = this.baseTransform;
    const transform = asAffineMatrix(overrideTransform) ?? [
      a,
      b,
      c,
      d,
      e + dx,
      f + dy,
    ];
    this.state = {
      objectId: current.objectId,
      startX: current.startX,
      startY: current.startY,
      dx,
      dy,
      transform,
    };
    return this.state;
  }

  commit(): DragPreviewState | undefined {
    const result = this.state;
    this.state = undefined;
    this.baseTransform = identityMatrix;
    return result;
  }

  cancel(): void {
    this.state = undefined;
    this.baseTransform = identityMatrix;
  }
}
