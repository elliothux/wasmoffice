///|
/// Maximum objects, carets, tables, or merged cells allowed in one page index.
const PageGeometryBudget : Int32 = 65536

///|
/// Coordinate tolerance in points for clustering table grid boundaries.
/// Chosen below the 0.05 pt minimum row height in `table-borders.mbt` yet
/// wide enough to absorb floating-point accumulation across cell widths.
const GeometryCoordEpsilon : Double = 0.01

///|
#derive(ToJson)
pub(all) struct GeometryRect {
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
pub extend GeometryRect with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GeometryObject {
  id : String
  kind : String
  x : Double
  y : Double
  width : Double
  height : Double
  transform : Array[Double]
  zIndex : Int32
  readOnly : Bool
}

///|
pub extend GeometryObject with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GeometryCaret {
  offset : Int32
  x : Double
  y : Double
  height : Double
  affinity : String
  bidiLevel : Int32?
  frameStart : Int32?
}

///|
pub extend GeometryCaret with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GeometryLine {
  paragraph : Int32
  lineIndex : Int32
  x : Double
  y : Double
  width : Double
  height : Double
  vertical : Array[Double]?
  baseLevel : Int32
  cellClip : GeometryRect?
  readOnlyReason : String
  carets : Array[GeometryCaret]
}

///|
pub extend GeometryLine with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GeometryMergedCell {
  row : Int32
  col : Int32
  rowSpan : Int32
  colSpan : Int32
  bounds : GeometryRect
}

///|
pub extend GeometryMergedCell with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct GeometryTable {
  id : String
  x : Double
  y : Double
  width : Double
  height : Double
  rowBounds : Array[Double]
  colBounds : Array[Double]
  mergedCells : Array[GeometryMergedCell]
}

///|
pub extend GeometryTable with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct PageGeometryIndex {
  revision : Int32
  layoutId : Int32
  page : Int32
  width : Double
  height : Double
  objects : Array[GeometryObject]
  lines : Array[GeometryLine]
  tables : Array[GeometryTable]
}

///|
pub extend PageGeometryIndex with ToJson::{to_json}

///|
fn matrix_array(matrix : Matrix) -> Array[Double] {
  [matrix.a, matrix.b, matrix.c, matrix.d, matrix.e, matrix.f]
}

///|
fn drawing_kind(content : DrawingContent) -> String {
  match content {
    Picture(_, _) => "picture"
    Shape(_) => "shape"
    TextBox(_, _) => "textBox"
    Math(_) => "math"
    Chart(_) => "chart"
    Metafile(_) => "metafile"
  }
}

///|
fn object_transform(line : Line, image : PlacedDrawingFrame) -> Array[Double] {
  if image.anchor is Some(anchor) &&
    anchor.polygon is Some(polygon) &&
    polygon.angle != 0 {
    return matrix_array(
      centered_rotation(
        polygon.angle,
        image.x + image.width / 2,
        image.y + image.height / 2,
      ),
    )
  }
  if image.anchor is None && line.vertical is Some(matrix) {
    return matrix_array(matrix)
  }
  matrix_array(Matrix::identity())
}

///|
fn object_bounds(line : Line, image : PlacedDrawingFrame) -> GeometryRect {
  let (raw_x, raw_y, raw_width, raw_height) = image.interaction_bounds()
  guard image.anchor is None else {
    return { x: raw_x, y: raw_y, width: raw_width, height: raw_height, }
  }
  let mut x = raw_x
  let mut y = raw_y
  let mut right = raw_x + raw_width
  let mut bottom = raw_y + raw_height
  if line.clip {
    y = y.max(line.y)
    bottom = bottom.min(line.y + line.height)
  }
  // `cellClip` is in physical page coordinates, whereas inline bounds on a
  // vertical line remain in untransformed line-local coordinates.
  if line.vertical is None && line.cellClip is Some(clip) {
    x = x.max(clip.x)
    right = right.min(clip.x + clip.width)
    y = y.max(clip.y)
    bottom = bottom.min(clip.y + clip.height)
  }
  { x, y, width: (right - x).max(0), height: (bottom - y).max(0), }
}

///|
fn push_geometry_object(
  objects : Array[GeometryObject],
  id : String,
  line : Line,
  image : PlacedDrawingFrame,
) -> Unit raise @failure.Failure {
  guard objects.length() < PageGeometryBudget else {
    @failure.reject(
      "limit-exceeded", "Page geometry objects exceed 65536 budget",
    )
  }
  let bounds = object_bounds(line, image)
  objects.push({
    id,
    kind: drawing_kind(image.content),
    x: bounds.x,
    y: bounds.y,
    width: bounds.width,
    height: bounds.height,
    transform: object_transform(line, image),
    zIndex: objects.length(),
    readOnly: !line.readOnlyReason.is_empty(),
  })
}

///|
/// Builds page objects in ascending paint/hit priority order (highest `zIndex`
/// wins, matching `Layout::hit_test` and `Layout::floating_image_hit`):
/// 1. Running (`container != -3`) behind-text floating drawings
/// 2. Running (`container != -3`) inline drawings (reversed forward scan)
/// 3. Running (`container != -3`) front floating drawings
/// 4. Body (plus `container == -3` running overlay) behind-text floating drawings
/// 5. Body inline drawings (reversed forward scan so earlier lines win)
/// 6. Body (plus `container == -3` running overlay) front floating drawings
fn collect_page_objects(
  frame : PageFrame,
  running : PageFrame?,
) -> Array[GeometryObject] raise @failure.Failure {
  let objects : Array[GeometryObject] = []
  let running_lines = running.map(r => r.lines).unwrap_or([])
  let running_only_lines : Array[Line] = []
  let running_only_indices : Array[Int32] = []
  let watermark_lines : Array[Line] = []
  let watermark_indices : Array[Int32] = []
  for index, line in running_lines {
    if line.container == -3 {
      watermark_lines.push(line)
      watermark_indices.push(index)
    } else {
      running_only_lines.push(line)
      running_only_indices.push(index)
    }
  }
  if running is Some(running_frame) {
    let running_only_frame : PageFrame = {
      ..running_frame,
      lines: running_only_lines,
    }
    let running_floating = running_only_frame.floating_images()
    for (line_idx, image) in running_floating {
      if image.anchor.unwrap().behind {
        let line = running_only_lines[line_idx]
        let orig = running_only_indices[line_idx]
        push_geometry_object(
          objects,
          "running:\{line.paragraph}:\{orig}:\{image.start}",
          line,
          image,
        )
      }
    }
    for i = running_only_lines.length() - 1; i >= 0; i = i - 1 {
      let line = running_only_lines[i]
      let orig = running_only_indices[i]
      for j = line.drawings.length() - 1; j >= 0; j = j - 1 {
        let image = line.drawings[j]
        if image.anchor is None {
          push_geometry_object(
            objects,
            "running:\{line.paragraph}:\{orig}:\{image.start}",
            line,
            image,
          )
        }
      }
    }
    for (line_idx, image) in running_floating {
      if !image.anchor.unwrap().behind {
        let line = running_only_lines[line_idx]
        let orig = running_only_indices[line_idx]
        push_geometry_object(
          objects,
          "running:\{line.paragraph}:\{orig}:\{image.start}",
          line,
          image,
        )
      }
    }
  }
  let body_count = frame.lines.length()
  let combined_lines = frame.lines + watermark_lines
  let combined_frame : PageFrame = { ..frame, lines: combined_lines, }
  let body_floating = combined_frame.floating_images()
  fn combined_id(line_idx : Int32, line : Line, start : Int32) -> String {
    if line_idx < body_count {
      "body:\{line.paragraph}:\{line_idx}:\{start}"
    } else {
      let orig = watermark_indices[line_idx - body_count]
      "running:\{line.paragraph}:\{orig}:\{start}"
    }
  }
  for (line_idx, image) in body_floating {
    if image.anchor.unwrap().behind {
      let line = combined_lines[line_idx]
      push_geometry_object(
        objects,
        combined_id(line_idx, line, image.start),
        line,
        image,
      )
    }
  }
  for i = combined_lines.length() - 1; i >= 0; i = i - 1 {
    let line = combined_lines[i]
    for j = line.drawings.length() - 1; j >= 0; j = j - 1 {
      let image = line.drawings[j]
      if image.anchor is None {
        push_geometry_object(
          objects,
          combined_id(i, line, image.start),
          line,
          image,
        )
      }
    }
  }
  for (line_idx, image) in body_floating {
    if !image.anchor.unwrap().behind {
      let line = combined_lines[line_idx]
      push_geometry_object(
        objects,
        combined_id(line_idx, line, image.start),
        line,
        image,
      )
    }
  }
  objects
}

///|
fn Layout::running_caret_geometry(
  self : Layout,
  line : Line,
  page : Int32,
  line_index : Int32,
  caret : Caret,
  affinity : String,
) -> GeometryCaret {
  let level = line.bidi_level(caret.offset, affinity)
  let base = line_hit(line, page, line_index, caret, affinity)
  let positioned = {
    ..base,
    x: line.bidi_caret_x(caret.offset, level, base.x),
  }
  let transformed = if line.vertical is Some(matrix) {
    let (x, y) = matrix.point(positioned.x, positioned.y + positioned.height)
    { ..positioned, x, y, horizontal: true, }
  } else {
    positioned
  }
  let clipped = self.clip_cell_hit(transformed, line)
  {
    offset: clipped.offset,
    x: clipped.x,
    y: clipped.y,
    height: clipped.height,
    affinity: clipped.affinity,
    bidiLevel: Some(level),
    frameStart: None,
  }
}

///|
fn Layout::body_line_carets(
  self : Layout,
  line : Line,
  page : Int32,
  line_index : Int32,
  previous : (Int32, Line)?,
  caret_total : Int32,
) -> (Array[GeometryCaret], Int32) raise @failure.Failure {
  let carets : Array[GeometryCaret] = []
  let mut total = caret_total
  if !line.repeated &&
    previous is Some((before_page, before)) &&
    before_page != page &&
    before.end == line.start &&
    before.carets.length() >= 2 &&
    before.carets.get(before.carets.length() - 2) is Some(boundary) &&
    line.carets.get(0) is Some(first) &&
    first.offset == line.start {
    total += 1
    guard total <= PageGeometryBudget else {
      @failure.reject(
        "limit-exceeded", "Page geometry carets exceed 65536 budget",
      )
    }
    let level = line.bidi_level(first.offset, "after")
    let hit = self.caret_geometry({
      ..line_hit(line, page, line_index, first, "after"),
      offset: boundary.offset,
      bidiLevel: Some(level),
      frameStart: Some(line.start),
    })
    carets.push({
      offset: hit.offset,
      x: hit.x,
      y: hit.y,
      height: hit.height,
      affinity: hit.affinity,
      bidiLevel: Some(level),
      frameStart: hit.frameStart,
    })
  }
  let count = line.carets.length()
  if count == 0 {
    return (carets, total)
  }
  guard count <= PageGeometryBudget else {
    @failure.reject(
      "limit-exceeded", "Page geometry carets exceed 65536 budget",
    )
  }
  let expected = if count == 1 { 1 } else { count * 2 - 2 }
  guard expected <= PageGeometryBudget - total else {
    @failure.reject(
      "limit-exceeded", "Page geometry carets exceed 65536 budget",
    )
  }
  total += expected
  let first_offset = line.carets[0].offset
  let last_offset = line.carets[count - 1].offset
  for caret in line.carets {
    for affinity in ["before", "after"] {
      if (caret.offset == first_offset && affinity == "before") ||
        (
          first_offset != last_offset &&
          caret.offset == last_offset &&
          affinity == "after"
        ) {
        continue
      }
      let level = line.bidi_level(caret.offset, affinity)
      let hit = self.caret_geometry({
        ..line_hit(line, page, line_index, caret, affinity),
        bidiLevel: Some(level),
      })
      carets.push({
        offset: hit.offset,
        x: hit.x,
        y: hit.y,
        height: hit.height,
        affinity: hit.affinity,
        bidiLevel: Some(level),
        frameStart: hit.frameStart,
      })
    }
  }
  (carets, total)
}

///|
fn Layout::running_line_carets(
  self : Layout,
  line : Line,
  page : Int32,
  line_index : Int32,
  caret_total : Int32,
) -> (Array[GeometryCaret], Int32) raise @failure.Failure {
  let count = line.carets.length()
  if count == 0 {
    return ([], caret_total)
  }
  guard count <= PageGeometryBudget else {
    @failure.reject(
      "limit-exceeded", "Page geometry carets exceed 65536 budget",
    )
  }
  let expected = if count == 1 { 1 } else { count * 2 - 2 }
  guard expected <= PageGeometryBudget - caret_total else {
    @failure.reject(
      "limit-exceeded", "Page geometry carets exceed 65536 budget",
    )
  }
  let total = caret_total + expected
  let carets : Array[GeometryCaret] = []
  let first_offset = line.carets[0].offset
  let last_offset = line.carets[count - 1].offset
  for caret in line.carets {
    for affinity in ["before", "after"] {
      if (caret.offset == first_offset && affinity == "before") ||
        (
          first_offset != last_offset &&
          caret.offset == last_offset &&
          affinity == "after"
        ) {
        continue
      }
      carets.push(
        self.running_caret_geometry(line, page, line_index, caret, affinity),
      )
    }
  }
  (carets, total)
}

///|
fn line_geometry(
  line : Line,
  line_index : Int32,
  carets : Array[GeometryCaret],
) -> GeometryLine {
  let cell_clip : GeometryRect? = match line.cellClip {
    Some(rect) =>
      Some({ x: rect.x, y: rect.y, width: rect.width, height: rect.height, })
    None => None
  }
  {
    paragraph: line.paragraph,
    lineIndex: line_index,
    x: line.x,
    y: line.y,
    width: line.width,
    height: line.height,
    vertical: line.vertical.map(matrix_array),
    baseLevel: line.baseLevel,
    cellClip: cell_clip,
    readOnlyReason: line.readOnlyReason,
    carets,
  }
}

///|
fn area_encloses(outer : CellArea, inner : CellArea) -> Bool {
  outer.x - GeometryCoordEpsilon <= inner.x &&
  outer.y - GeometryCoordEpsilon <= inner.y &&
  inner.x + inner.width <= outer.x + outer.width + GeometryCoordEpsilon &&
  inner.y + inner.height <= outer.y + outer.height + GeometryCoordEpsilon &&
  outer.width * outer.height > inner.width * inner.height + GeometryCoordEpsilon
}

///|
fn areas_share_edge_or_overlap(a : CellArea, b : CellArea) -> Bool {
  let x_overlap = (a.x + a.width).min(b.x + b.width) - a.x.max(b.x)
  let y_overlap = (a.y + a.height).min(b.y + b.height) - a.y.max(b.y)
  (x_overlap > GeometryCoordEpsilon && y_overlap >= -GeometryCoordEpsilon) ||
  (y_overlap > GeometryCoordEpsilon && x_overlap >= -GeometryCoordEpsilon)
}

///|
fn dedup_coords(values : Array[Double]) -> Array[Double] {
  values.sort()
  let result : Array[Double] = []
  for value in values {
    if result.last() is Some(previous) &&
      (value - previous).abs() <= GeometryCoordEpsilon {
      continue
    }
    result.push(value)
  }
  if values.last() is Some(last_raw) && result.length() >= 2 {
    let last_idx = result.length() - 1
    if last_raw > result[last_idx] {
      result[last_idx] = last_raw
    }
  }
  result
}

///|
fn nearest_bound(bounds : Array[Double], value : Double) -> Int32 {
  let mut low = 0
  let mut high = bounds.length() - 1
  while low < high {
    let mid = (low + high) / 2
    if bounds[mid] < value {
      low = mid + 1
    } else {
      high = mid
    }
  }
  if low > 0 && (value - bounds[low - 1]).abs() <= (bounds[low] - value).abs() {
    low - 1
  } else {
    low
  }
}

///|
fn union_find_root(parents : Array[Int32], index : Int32) -> Int32 {
  let mut root = index
  while parents[root] != root {
    root = parents[root]
  }
  let mut curr = index
  while parents[curr] != root {
    let next = parents[curr]
    parents[curr] = root
    curr = next
  }
  root
}

///|
/// Infers table bounding boxes, snapped `rowBounds`/`colBounds`, and merged
/// cells from `frame.cellAreas`. Because `CellArea` carries no explicit span
/// metadata:
/// - Each valid cell (`width, height > GeometryCoordEpsilon`) is assigned a
///   nesting depth equal to the count of strictly enclosing cell areas, keeping
///   nested tables separate from their enclosing outer cell.
/// - Same-depth cells sharing an edge segment (or overlapping) are clustered
///   into one table component via union-find.
/// - Distinct cell edges within `GeometryCoordEpsilon` form sorted
///   `colBounds` and `rowBounds`, and each cell's `rowSpan`/`colSpan` is the
///   number of spanned grid intervals (`>= 1`). Cells with `rowSpan > 1` or
///   `colSpan > 1` are emitted in `mergedCells`; rows or columns that are
///   uniformly spanned across the entire table without any split edge yield a
///   single interval rather than phantom lines.
fn extract_page_tables(
  page : Int32,
  cell_areas : Array[CellArea],
) -> Array[GeometryTable] raise @failure.Failure {
  let cells : Array[CellArea] = cell_areas.filter(area => {
    area.width > GeometryCoordEpsilon && area.height > GeometryCoordEpsilon
  })
  let count = cells.length()
  if count == 0 {
    return []
  }
  guard count <= PageGeometryBudget else {
    @failure.reject(
      "limit-exceeded", "Page geometry table cells exceed 65536 budget",
    )
  }
  cells.sort_by((a, b) => {
    if a.y != b.y {
      a.y.compare(b.y)
    } else if a.width * a.height != b.width * b.height {
      (b.width * b.height).compare(a.width * a.height)
    } else {
      a.x.compare(b.x)
    }
  })
  let depths = Array::make(count, 0)
  let mut active : Array[Int32] = []
  for i in 0..<count {
    let current = cells[i]
    let next_active : Array[Int32] = []
    for j in active {
      let other = cells[j]
      if other.y + other.height + GeometryCoordEpsilon < current.y {
        continue
      }
      if area_encloses(other, current) {
        depths[i] += 1
      } else if area_encloses(current, other) {
        depths[j] += 1
      }
      next_active.push(j)
    }
    next_active.push(i)
    active = next_active
  }
  let parents : Array[Int32] = []
  for i in 0..<count {
    parents.push(i)
  }
  active = []
  for i in 0..<count {
    let current = cells[i]
    let next_active : Array[Int32] = []
    for j in active {
      let other = cells[j]
      if other.y + other.height + GeometryCoordEpsilon < current.y {
        continue
      }
      if depths[i] == depths[j] && areas_share_edge_or_overlap(current, other) {
        let ra = union_find_root(parents, i)
        let rb = union_find_root(parents, j)
        if ra != rb {
          parents[rb] = ra
        }
      }
      next_active.push(j)
    }
    next_active.push(i)
    active = next_active
  }
  let groups : Map[Int32, Array[Int32]] = Map([])
  for i in 0..<count {
    let root = union_find_root(parents, i)
    groups.get_or_init(root, () => []).push(i)
  }
  let entries : Array[(Int32, GeometryTable)] = []
  let mut total_merged = 0
  for members in groups.values() {
    guard entries.length() < PageGeometryBudget else {
      @failure.reject(
        "limit-exceeded", "Page geometry tables exceed 65536 budget",
      )
    }
    let xs : Array[Double] = []
    let ys : Array[Double] = []
    for idx in members {
      let area = cells[idx]
      xs.push(area.x)
      xs.push(area.x + area.width)
      ys.push(area.y)
      ys.push(area.y + area.height)
    }
    let col_bounds = dedup_coords(xs)
    let row_bounds = dedup_coords(ys)
    if col_bounds.length() < 2 || row_bounds.length() < 2 {
      continue
    }
    let x = col_bounds[0]
    let y = row_bounds[0]
    let width = col_bounds[col_bounds.length() - 1] - x
    let height = row_bounds[row_bounds.length() - 1] - y
    let merged : Array[GeometryMergedCell] = []
    let seen : Map[String, Unit] = Map([])
    for idx in members {
      let area = cells[idx]
      let col = nearest_bound(col_bounds, area.x)
      let col_end = nearest_bound(col_bounds, area.x + area.width)
      let row = nearest_bound(row_bounds, area.y)
      let row_end = nearest_bound(row_bounds, area.y + area.height)
      let col_span = (col_end - col).max(1)
      let row_span = (row_end - row).max(1)
      if row_span > 1 || col_span > 1 {
        let key = "\{row}:\{col}:\{row_span}:\{col_span}"
        if !seen.contains(key) {
          seen[key] = ()
          total_merged += 1
          guard total_merged <= PageGeometryBudget else {
            @failure.reject(
              "limit-exceeded", "Page geometry merged cells exceed 65536 budget",
            )
          }
          merged.push({
            row,
            col,
            rowSpan: row_span,
            colSpan: col_span,
            bounds: {
              x: area.x,
              y: area.y,
              width: area.width,
              height: area.height,
            },
          })
        }
      }
    }
    merged.sort_by((a, b) => {
      if a.row != b.row {
        a.row.compare(b.row)
      } else {
        a.col.compare(b.col)
      }
    })
    entries.push(
      (
        depths[members[0]],
        {
          id: "",
          x,
          y,
          width,
          height,
          rowBounds: row_bounds,
          colBounds: col_bounds,
          mergedCells: merged,
        },
      ),
    )
  }
  entries.sort_by((a, b) => {
    if a.1.y != b.1.y {
      a.1.y.compare(b.1.y)
    } else if a.1.x != b.1.x {
      a.1.x.compare(b.1.x)
    } else {
      a.0.compare(b.0)
    }
  })
  let tables : Array[GeometryTable] = []
  for index, entry in entries {
    let table = entry.1
    tables.push({ ..table, id: "table:\{page}:\{index}", })
  }
  tables
}

///|
/// Extracts hit-test-equivalent geometry for one completed page without mutation.
///
/// Objects are sorted in ascending `zIndex` order (highest wins, matching
/// `Layout::hit_test` and `Layout::floating_image_hit`). Lines include body
/// lines followed by running header/footer lines with exact caret stops (both
/// `before` and `after` affinities where applicable, `bidiLevel`, `frameStart`,
/// vertical transforms, and cell clipping). Tables are inferred from
/// `frame.cellAreas` by nesting depth and edge connectivity.
pub fn Layout::page_geometry_index(
  self : Layout,
  layout_id : Int32,
  page : Int32,
) -> PageGeometryIndex raise @failure.Failure {
  guard page >= 0 && page < self.pages.length() else {
    @failure.reject("invalid-page", "Unknown geometry index page")
  }
  let frame = self.pages[page]
  let running = self.running.get(page)
  let objects = collect_page_objects(frame, running)
  let last_by_paragraph : Map[Int32, (Int32, Line)] = Map([])
  for prev_page in 0..<page {
    for line in self.pages[prev_page].lines {
      if !line.repeated {
        last_by_paragraph[line.paragraph] = (prev_page, line)
      }
    }
  }
  let lines : Array[GeometryLine] = []
  let mut caret_total = 0
  for index, line in frame.lines {
    let (carets, next_total) = self.body_line_carets(
      line,
      page,
      index,
      last_by_paragraph.get(line.paragraph),
      caret_total,
    )
    caret_total = next_total
    if !line.repeated {
      last_by_paragraph[line.paragraph] = (page, line)
    }
    lines.push(line_geometry(line, index, carets))
  }
  if running is Some(running_frame) {
    for index, line in running_frame.lines {
      let (carets, next_total) = self.running_line_carets(
        line, page, index, caret_total,
      )
      caret_total = next_total
      lines.push(line_geometry(line, index, carets))
    }
  }
  let tables = extract_page_tables(page, frame.cellAreas)
  {
    revision: self.revision,
    layoutId: layout_id,
    page,
    width: frame.width,
    height: frame.height,
    objects,
    lines,
    tables,
  }
}
