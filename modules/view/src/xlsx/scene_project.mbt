///|
/// O(visible cells) windowed scene projector for XLSX worksheets.
/// Reads live cells exclusively through `@store.LiveSpanCursor::for_each_range`
/// (when backed by a `SheetGrid`) or visible-coordinate `SheetState::cell`
/// lookups — never scans all rows in the worksheet.

///|
let xlsx_cell_bg : @scene.Rgba8 = {
  r: b'\xFF',
  g: b'\xFF',
  b: b'\xFF',
  a: b'\xFF',
}

///|
let xlsx_merge_bg : @scene.Rgba8 = {
  r: b'\xF2',
  g: b'\xF4',
  b: b'\xF7',
  a: b'\xFF',
}

///|
let xlsx_grid_color : @scene.Rgba8 = {
  r: b'\xD0',
  g: b'\xD5',
  b: b'\xDD',
  a: b'\xFF',
}

///|
let xlsx_merge_border : @scene.Rgba8 = {
  r: b'\x66',
  g: b'\x70',
  b: b'\x85',
  a: b'\xFF',
}

///|
let xlsx_text_color : @scene.Rgba8 = {
  r: b'\x10',
  g: b'\x18',
  b: b'\x28',
  a: b'\xFF',
}

///|
let xlsx_selection_fill : @scene.Rgba8 = {
  r: b'\x25',
  g: b'\x63',
  b: b'\xEB',
  a: b'\x30',
}

///|
let xlsx_active_border : @scene.Rgba8 = {
  r: b'\x25',
  g: b'\x63',
  b: b'\xEB',
  a: b'\xFF',
}

///|
/// Geometry and tiling specification for projecting a worksheet window.
#derive(Eq, Debug)
pub(all) struct SheetViewSpec {
  default_row_height : Double
  default_col_width : Double
  max_rows : Int32
  max_cols : Int32
  region_rows : Int32
  region_cols : Int32
  text_style : @text.TextStyle
}

///|
pub fn SheetViewSpec::default() -> SheetViewSpec {
  {
    default_row_height: 20.0,
    default_col_width: 88.0,
    max_rows: @store.MAX_ROW,
    max_cols: @store.MAX_COL,
    region_rows: 32,
    region_cols: 16,
    text_style: @text.TextStyle::default(),
  }
}

///|
/// Volatile selection state rendered solely via `OverlayItem`s (0 content bytes).
#derive(Eq, Debug)
pub(all) struct SheetSelection {
  active : @store.CellCoord
  range_start : @store.CellCoord
  range_end : @store.CellCoord
}

///|
pub fn SheetSelection::single(coord : @store.CellCoord) -> SheetSelection {
  { active: coord, range_start: coord, range_end: coord, }
}

///|
pub fn SheetSelection::range(
  start : @store.CellCoord,
  end : @store.CellCoord,
  active~ : @store.CellCoord = start,
) -> SheetSelection {
  { active, range_start: start, range_end: end, }
}

///|
/// Converts a cell selection into volatile `OverlayItem`s in sheet coordinates.
pub fn SheetSelection::to_overlays(
  self : SheetSelection,
  spec : SheetViewSpec,
) -> ReadOnlyArray[@scene.OverlayItem] {
  let r1 = self.range_start.row.min(self.range_end.row).max(1)
  let r2 = self.range_start.row.max(self.range_end.row).min(spec.max_rows)
  let c1 = self.range_start.col.min(self.range_end.col).max(1)
  let c2 = self.range_start.col.max(self.range_end.col).min(spec.max_cols)
  let items : Array[@scene.OverlayItem] = []
  if r1 <= r2 && c1 <= c2 {
    items.push({
      kind: @scene.Selection,
      x: (c1 - 1).to_double() * spec.default_col_width,
      y: (r1 - 1).to_double() * spec.default_row_height,
      w: (c2 - c1 + 1).to_double() * spec.default_col_width,
      h: (r2 - r1 + 1).to_double() * spec.default_row_height,
      color: xlsx_selection_fill,
    })
  }
  items.push({
    kind: @scene.Caret,
    x: (self.active.col - 1).to_double() * spec.default_col_width,
    y: (self.active.row - 1).to_double() * spec.default_row_height,
    w: spec.default_col_width,
    h: spec.default_row_height,
    color: xlsx_active_border,
  })
  ReadOnlyArray::from_array(items)
}

///|
/// Converts a cell selection into volatile `OverlayItem`s in screen-space
/// viewport coordinates. Do not pass the result to
/// `XlsxWindowProjector::project_*`, which expects document-space overlays and
/// applies `viewport` itself.
pub fn SheetSelection::to_overlays_for_viewport(
  self : SheetSelection,
  spec : SheetViewSpec,
  viewport : @scene.ViewportSpec,
) -> ReadOnlyArray[@scene.OverlayItem] {
  let doc_items = self.to_overlays(spec)
  let out : Array[@scene.OverlayItem] = Array(capacity=doc_items.length())
  for item in doc_items {
    out.push(item.transform_by_viewport(viewport))
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Stateful windowed worksheet projector emitting WOSC v2 deltas.
pub struct XlsxWindowProjector {
  spec : SheetViewSpec
  mut prev_window : @scene.WindowedScene?
  mut generation : UInt64
  mut last_visited_cells : Int32
  mut last_visited_tiles : Int32
  mut last_visible_rows : (Int32, Int32)
  mut last_visible_cols : (Int32, Int32)
}

///|
pub fn XlsxWindowProjector::new(
  spec~ : SheetViewSpec = SheetViewSpec::default(),
) -> XlsxWindowProjector {
  {
    spec,
    prev_window: None,
    generation: 0UL,
    last_visited_cells: 0,
    last_visited_tiles: 0,
    last_visible_rows: (0, -1),
    last_visible_cols: (0, -1),
  }
}

///|
pub fn XlsxWindowProjector::current_generation(
  self : XlsxWindowProjector,
) -> UInt64 {
  self.generation
}

///|
pub fn XlsxWindowProjector::last_visited_cells(
  self : XlsxWindowProjector,
) -> Int32 {
  self.last_visited_cells
}

///|
pub fn XlsxWindowProjector::last_visited_tiles(
  self : XlsxWindowProjector,
) -> Int32 {
  self.last_visited_tiles
}

///|
pub fn XlsxWindowProjector::last_visible_rows(
  self : XlsxWindowProjector,
) -> (Int32, Int32) {
  self.last_visible_rows
}

///|
pub fn XlsxWindowProjector::last_visible_cols(
  self : XlsxWindowProjector,
) -> (Int32, Int32) {
  self.last_visible_cols
}

///|
pub fn XlsxWindowProjector::reset(self : XlsxWindowProjector) -> Unit {
  self.prev_window = None
  self.generation = 0UL
  self.last_visited_cells = 0
  self.last_visited_tiles = 0
  self.last_visible_rows = (0, -1)
  self.last_visible_cols = (0, -1)
}

///|
fn tile_region_id(tile_r : Int32, tile_c : Int32) -> UInt64 {
  ((tile_r.to_uint64() + 1UL) << 32) | (tile_c.to_uint64() + 1UL)
}

///|
fn make_tile_node_id(
  kind : UInt64,
  tile_r : Int32,
  tile_c : Int32,
  local_idx : Int32,
) -> UInt64 {
  (kind << 60) |
  ((tile_r.to_uint64() & 0xFFFFFUL) << 40) |
  ((tile_c.to_uint64() & 0x7FFFUL) << 25) |
  (local_idx.to_uint64() & 0x1FFFFFFUL)
}

///|
fn make_cell_node_id(
  kind : UInt64,
  row : Int32,
  col : Int32,
  sub : Int32,
) -> UInt64 {
  (kind << 60) |
  (((row - 1).to_uint64() & 0xFFFFFUL) << 40) |
  (((col - 1).to_uint64() & 0x7FFFUL) << 25) |
  (sub.to_uint64() & 0x1FFFFFFUL)
}

///|
fn saturating_add_i32(a : Int32, b : Int32) -> Int32 {
  let sum = a.to_int64() + b.to_int64()
  if sum > 2147483647L {
    2147483647
  } else if sum < -2147483648L {
    -2147483648
  } else {
    sum.to_int()
  }
}

///|
fn visible_span(
  lo_px : Double,
  hi_px : Double,
  cell_size : Double,
  max_count : Int32,
) -> (Int32, Int32) {
  if cell_size <= 0.0 || hi_px <= 0.0 || max_count <= 0 {
    return (0, -1)
  }
  let raw_lo = (lo_px / cell_size).floor()
  let lo_idx = if raw_lo < 0.0 {
    0
  } else if raw_lo >= max_count.to_double() {
    return (0, -1)
  } else {
    raw_lo.to_int()
  }
  let raw_hi = ((hi_px - 1.0e-9) / cell_size).floor()
  let hi_idx = if raw_hi < 0.0 {
    return (0, -1)
  } else if raw_hi >= (max_count - 1).to_double() {
    max_count - 1
  } else {
    raw_hi.to_int()
  }
  (lo_idx + 1, hi_idx + 1)
}

///|
fn format_cell_value(value : @store.CellValue) -> String {
  match value {
    Empty => ""
    Number(v) => v.to_string()
    Text(s) => s
    Bool(true) => "TRUE"
    Bool(false) => "FALSE"
    Error(code) => code
  }
}

///|
fn resolve_display_value(
  rec : @store.CellRecord,
  calc : @formula.CalcWorkbook?,
  sheet_name : String,
) -> @store.CellValue {
  match calc {
    Some(wb) =>
      if rec.formula is Some(_) {
        let v = wb.get_value(sheet_name, rec.coord)
        if !(v is Empty) {
          v
        } else {
          rec.value
        }
      } else {
        rec.value
      }
    None => rec.value
  }
}

///|
fn add_tile_node(
  bucket : Map[UInt64, Array[@scene.DrawNode]],
  node : @scene.DrawNode,
) -> Unit {
  match bucket.get(node.region_id) {
    Some(list) => list.push(node)
    None => bucket[node.region_id] = [node]
  }
}

///|
fn add_tile_resource(
  bucket : Map[UInt64, Map[@scene.ResourceRef, Bool]],
  region_id : UInt64,
  res : @scene.ResourceRef,
) -> Unit {
  match bucket.get(region_id) {
    Some(set) => set[res] = true
    None => {
      let set : Map[@scene.ResourceRef, Bool] = Map([])
      set[res] = true
      bucket[region_id] = set
    }
  }
}

///|
fn emit_cell_text_nodes(
  spec : SheetViewSpec,
  row : Int32,
  col : Int32,
  text : String,
  cell_w : Double,
  cell_h : Double,
  font_env : @fonts.LayoutFontEnv,
  tile_nodes : Map[UInt64, Array[@scene.DrawNode]],
  tile_resources : Map[UInt64, Map[@scene.ResourceRef, Bool]],
) -> Result[Unit, String] {
  if text.is_empty() {
    return Ok(())
  }
  let tile_r = (row - 1) / spec.region_rows.max(1)
  let tile_c = (col - 1) / spec.region_cols.max(1)
  let region_id = tile_region_id(tile_r, tile_c)
  let shaped = @text.shape_and_break_paragraph(
    text,
    spec.text_style,
    (cell_w - 4.0).max(12.0),
    font_env,
  ) catch {
    err => return Err("shape_failed: \{Repr(err)}")
  }
  let cell_x = (col - 1).to_double() * spec.default_col_width + 2.0
  let cell_y = (row - 1).to_double() * spec.default_row_height + 2.0
  let mut sub = 0
  let mut cur_y = cell_y
  for line in shaped.lines {
    if cur_y - cell_y >= cell_h && sub > 0 {
      break
    }
    let glyphs = line.glyphs
    let font_size = (line.ascent + line.descent).max(1.0)
    let baseline_y = cur_y + line.ascent
    let mut idx = 0
    while idx < glyphs.length() {
      let face_id = glyphs[idx].face_id
      let face_ver = glyphs[idx].face_version
      let run : Array[@scene.GlyphPos] = []
      let mut min_x = cell_x + glyphs[idx].x
      let mut max_x = min_x + glyphs[idx].advance.max(0.0)
      while idx < glyphs.length() &&
            glyphs[idx].face_id == face_id &&
            glyphs[idx].face_version == face_ver {
        let g = glyphs[idx]
        let gx = cell_x + g.x
        let gy = baseline_y + g.y
        if gx < min_x {
          min_x = gx
        }
        let right = gx + g.advance.max(0.0)
        if right > max_x {
          max_x = right
        }
        run.push({ glyph_id: g.glyph_id, x: gx, y: gy, })
        idx += 1
      }
      let res_ref = @scene.ResourceRef::new(face_id, face_ver, @scene.FontFace)
      add_tile_resource(tile_resources, region_id, res_ref)
      add_tile_node(tile_nodes, {
        id: make_cell_node_id(6UL, row, col, sub),
        region_id,
        spatial_id: 1U,
        clip_id: 0U,
        style_id: 0U,
        z_order: 10,
        bounds: {
          x: min_x,
          y: cur_y,
          w: (max_x - min_x).max(0.0),
          h: line.height.max(1.0),
        },
        resource_refs: [res_ref],
        op: @scene.Glyphs(
          face_id~,
          face_ver~,
          font_size~,
          color=xlsx_text_color,
          integer_snap=true,
          glyphs=ReadOnlyArray::from_array(run),
        ),
      })
      sub += 1
    }
    cur_y += line.height
  }
  Ok(())
}

///|
fn build_xlsx_window_core(
  spec : SheetViewSpec,
  viewport : @scene.ViewportSpec,
  font_env : @fonts.LayoutFontEnv,
  merges : ReadOnlyArray[@store.MergeRange],
  calc : @formula.CalcWorkbook?,
  sheet_name : String,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  budget : @scene.WindowBudget,
  visit_cells : (Int32, Int32, Int32, Int32, (@store.CellRecord) -> Unit) -> Unit,
) -> Result[
  (@scene.WindowedScene, Int32, Int32, (Int32, Int32), (Int32, Int32)),
  String,
] {
  if !viewport.is_valid() {
    return Err("invalid_viewport")
  }
  let rect = viewport.prefetch_rect()
  let (r1, r2) = visible_span(
    rect.y,
    rect.y + rect.h,
    spec.default_row_height,
    spec.max_rows,
  )
  let (c1, c2) = visible_span(
    rect.x,
    rect.x + rect.w,
    spec.default_col_width,
    spec.max_cols,
  )
  let spatials : Map[UInt32, @scene.Mat2D] = Map([])
  spatials[1U] = viewport.to_spatial_matrix()
  let tile_nodes : Map[UInt64, Array[@scene.DrawNode]] = Map([])
  let tile_resources : Map[UInt64, Map[@scene.ResourceRef, Bool]] = Map([])
  let mut visited_tiles = 0
  let mut visited_cells = 0
  if r1 <= r2 && c1 <= c2 {
    let reg_r = spec.region_rows.max(1)
    let reg_c = spec.region_cols.max(1)
    let tr_lo = (r1 - 1) / reg_r
    let tr_hi = (r2 - 1) / reg_r
    let tc_lo = (c1 - 1) / reg_c
    let tc_hi = (c2 - 1) / reg_c
    for tr in tr_lo..<=tr_hi {
      for tc in tc_lo..<=tc_hi {
        visited_tiles += 1
        let region_id = tile_region_id(tr, tc)
        let row_start = tr * reg_r + 1
        let row_end = ((tr + 1) * reg_r).min(spec.max_rows)
        let col_start = tc * reg_c + 1
        let col_end = ((tc + 1) * reg_c).min(spec.max_cols)
        let x0 = (col_start - 1).to_double() * spec.default_col_width
        let y0 = (row_start - 1).to_double() * spec.default_row_height
        let w = (col_end - col_start + 1).to_double() * spec.default_col_width
        let h = (row_end - row_start + 1).to_double() * spec.default_row_height
        let tile_rect : @scene.Rect = { x: x0, y: y0, w, h, }
        add_tile_node(tile_nodes, {
          id: make_tile_node_id(1UL, tr, tc, 0),
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 0,
          bounds: tile_rect,
          resource_refs: [],
          op: @scene.FillRect(rect=tile_rect, color=xlsx_cell_bg),
        })
        let mut h_idx = 0
        for row in row_start..<=row_end {
          let gy = row.to_double() * spec.default_row_height
          add_tile_node(tile_nodes, {
            id: make_tile_node_id(2UL, tr, tc, h_idx),
            region_id,
            spatial_id: 1U,
            clip_id: 0U,
            style_id: 0U,
            z_order: 1,
            bounds: { x: x0, y: gy, w, h: 1.0, },
            resource_refs: [],
            op: @scene.TextRule(
              x0~,
              y0=gy,
              x1=x0 + w,
              y1=gy,
              thickness=0.5,
              color=xlsx_grid_color,
              integer_snap=true,
            ),
          })
          h_idx += 1
        }
        let mut v_idx = 0
        for col in col_start..<=col_end {
          let gx = col.to_double() * spec.default_col_width
          add_tile_node(tile_nodes, {
            id: make_tile_node_id(3UL, tr, tc, v_idx),
            region_id,
            spatial_id: 1U,
            clip_id: 0U,
            style_id: 0U,
            z_order: 1,
            bounds: { x: gx, y: y0, w: 1.0, h, },
            resource_refs: [],
            op: @scene.TextRule(
              x0=gx,
              y0~,
              x1=gx,
              y1=y0 + h,
              thickness=0.5,
              color=xlsx_grid_color,
              integer_snap=true,
            ),
          })
          v_idx += 1
        }
      }
    }
    let merge_master_size : Map[@store.CellCoord, (Double, Double)] = Map([])
    let active_merges : Array[@store.MergeRange] = []
    for mr in merges {
      if mr.end.row >= r1 &&
        mr.start.row <= r2 &&
        mr.end.col >= c1 &&
        mr.start.col <= c2 {
        active_merges.push(mr)
        let mw = (mr.end.col - mr.start.col + 1).to_double() *
          spec.default_col_width
        let mh = (mr.end.row - mr.start.row + 1).to_double() *
          spec.default_row_height
        merge_master_size[mr.start] = (mw, mh)
        let mrect : @scene.Rect = {
          x: (mr.start.col - 1).to_double() * spec.default_col_width,
          y: (mr.start.row - 1).to_double() * spec.default_row_height,
          w: mw,
          h: mh,
        }
        let tile_r = (mr.start.row - 1) / reg_r
        let tile_c = (mr.start.col - 1) / reg_c
        let region_id = tile_region_id(tile_r, tile_c)
        add_tile_node(tile_nodes, {
          id: make_cell_node_id(4UL, mr.start.row, mr.start.col, 0),
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 2,
          bounds: mrect,
          resource_refs: [],
          op: @scene.FillRect(rect=mrect, color=xlsx_merge_bg),
        })
        add_tile_node(tile_nodes, {
          id: make_cell_node_id(5UL, mr.start.row, mr.start.col, 0),
          region_id,
          spatial_id: 1U,
          clip_id: 0U,
          style_id: 0U,
          z_order: 3,
          bounds: mrect,
          resource_refs: [],
          op: @scene.StrokeRect(
            rect=mrect,
            stroke_w=1.0,
            color=xlsx_merge_border,
            raster_mode=@scene.Integer,
          ),
        })
      }
    }
    let collected : Array[@store.CellRecord] = []
    visit_cells(r1, c1, r2, c2, rec => {
      visited_cells += 1
      collected.push(rec)
    })
    for rec in collected {
      let mut covered_non_master = false
      for mr in active_merges {
        if mr.contains_non_master(rec.coord) {
          covered_non_master = true
          break
        }
      }
      if covered_non_master {
        continue
      }
      let display_val = resolve_display_value(rec, calc, sheet_name)
      let text = format_cell_value(display_val)
      if text.is_empty() {
        continue
      }
      let (cell_w, cell_h) = match merge_master_size.get(rec.coord) {
        Some(sz) => sz
        None => (spec.default_col_width, spec.default_row_height)
      }
      match
        emit_cell_text_nodes(
          spec,
          rec.coord.row,
          rec.coord.col,
          text,
          cell_w,
          cell_h,
          font_env,
          tile_nodes,
          tile_resources,
        ) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
    }
  }
  let all_nodes : Map[UInt64, @scene.DrawNode] = Map([])
  let window_resources : Map[@scene.ResourceRef, Bool] = Map([])
  let mut tile_error : String? = None
  tile_nodes.each((region_id, list) => {
    if tile_error is Some(_) {
      return
    }
    let mut tile_bytes = 0
    for n in list {
      tile_bytes = saturating_add_i32(tile_bytes, @scene.estimate_node_bytes(n))
    }
    let res_count = match tile_resources.get(region_id) {
      Some(set) => set.length()
      None => 0
    }
    if (
        budget.max_resident_nodes > 0 &&
        list.length() > budget.max_resident_nodes
      ) ||
      (
        budget.max_resident_resources > 0 &&
        res_count > budget.max_resident_resources
      ) ||
      (budget.max_resident_bytes > 0 && tile_bytes > budget.max_resident_bytes) {
      tile_error = Some(
        "single_tile_over_budget: region=\{region_id} nodes=\{list.length()}/\{budget.max_resident_nodes} resources=\{res_count}/\{budget.max_resident_resources} bytes=\{tile_bytes}/\{budget.max_resident_bytes}",
      )
      return
    }
    for n in list {
      all_nodes[n.id] = n
      for r in n.resource_refs {
        window_resources[r] = true
      }
    }
  })
  match tile_error {
    Some(e) => return Err(e)
    None => ()
  }
  let screen_overlays : Array[@scene.OverlayItem] = Array(
    capacity=overlays.length(),
  )
  for ov in overlays {
    screen_overlays.push(ov.transform_by_viewport(viewport))
  }
  let window = @scene.WindowedScene::new(
    viewport,
    spatials,
    Map([]),
    Map([]),
    all_nodes,
    ReadOnlyArray::from_array(screen_overlays),
  )
  if budget.max_resident_nodes > 0 &&
    window.nodes.length() > budget.max_resident_nodes {
    return Err(
      "window_over_budget: nodes=\{window.nodes.length()}/\{budget.max_resident_nodes}",
    )
  }
  if budget.max_resident_resources > 0 &&
    window_resources.length() > budget.max_resident_resources {
    return Err(
      "window_over_budget: resources=\{window_resources.length()}/\{budget.max_resident_resources}",
    )
  }
  if budget.max_resident_bytes > 0 &&
    window.estimated_bytes > budget.max_resident_bytes {
    return Err(
      "window_over_budget: bytes=\{window.estimated_bytes}/\{budget.max_resident_bytes}",
    )
  }
  Ok((window, visited_cells, visited_tiles, (r1, r2), (c1, c2)))
}

///|
fn XlsxWindowProjector::commit_window(
  self : XlsxWindowProjector,
  next_window : @scene.WindowedScene,
  visited_cells : Int32,
  visited_tiles : Int32,
  vis_rows : (Int32, Int32),
  vis_cols : (Int32, Int32),
  doc_version : UInt64,
  budget : @scene.WindowBudget,
) -> Result[@scene.SceneFrame, String] {
  let next_gen = self.generation + 1UL
  let frame = match self.prev_window {
    None => next_window.to_reset_frame(generation=next_gen, doc_version~)
    Some(prev) =>
      @scene.diff_windowed_scene(
        prev,
        next_window,
        doc_version~,
        base_generation=self.generation,
        target_generation=next_gen,
      )
  }
  if budget.max_ops_per_frame > 0 &&
    frame.ops().length() > budget.max_ops_per_frame {
    return Err(
      "ops_per_frame_over_budget: ops=\{frame.ops().length()}/\{budget.max_ops_per_frame}",
    )
  }
  self.last_visited_cells = visited_cells
  self.last_visited_tiles = visited_tiles
  self.last_visible_rows = vis_rows
  self.last_visible_cols = vis_cols
  self.prev_window = Some(next_window)
  self.generation = next_gen
  Ok(frame)
}

///|
/// Incrementally projects visible cells of `grid` via `LiveSpanCursor::for_each_range`.
pub fn XlsxWindowProjector::project_grid_window(
  self : XlsxWindowProjector,
  grid : @store.SheetGrid,
  viewport : @scene.ViewportSpec,
  font_env : @fonts.LayoutFontEnv,
  doc_version~ : UInt64,
  calc~ : @formula.CalcWorkbook? = None,
  sheet_name~ : String = "Sheet1",
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let (next_window, cells, tiles, vis_r, vis_c) = match
    build_xlsx_window_core(
      self.spec,
      viewport,
      font_env,
      grid.merge_ranges,
      calc,
      sheet_name,
      overlays,
      budget,
      (r1, c1, r2, c2, emit) => {
        @store.LiveSpanCursor::for_each_range(grid, r1, c1, r2, c2, cell => {
          emit(cell.record)
        })
      },
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  self.commit_window(
    next_window, cells, tiles, vis_r, vis_c, doc_version, budget,
  )
}

///|
/// Stateless full projection of `grid`'s visible window for parity verification.
pub fn XlsxWindowProjector::project_grid_full_window(
  self : XlsxWindowProjector,
  grid : @store.SheetGrid,
  viewport : @scene.ViewportSpec,
  font_env : @fonts.LayoutFontEnv,
  doc_version~ : UInt64,
  calc~ : @formula.CalcWorkbook? = None,
  sheet_name~ : String = "Sheet1",
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let (window, _, _, _, _) = match
    build_xlsx_window_core(
      self.spec,
      viewport,
      font_env,
      grid.merge_ranges,
      calc,
      sheet_name,
      overlays,
      budget,
      (r1, c1, r2, c2, emit) => {
        @store.LiveSpanCursor::for_each_range(grid, r1, c1, r2, c2, cell => {
          emit(cell.record)
        })
      },
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok(window.to_reset_frame(generation=1UL, doc_version~))
}

///|
fn visit_sheet_window(
  sheet : @store.SheetState,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  emit : (@store.CellRecord) -> Unit,
) -> Unit {
  match sheet.structural_grid_opt() {
    Some(grid) =>
      @store.LiveSpanCursor::for_each_range(grid, r1, c1, r2, c2, cell => {
        emit(cell.record)
      })
    None =>
      for row in r1..<=r2 {
        for col in c1..<=c2 {
          let coord = @store.CellCoord::new(row~, col~) catch { _ => continue }
          match sheet.cell(coord) {
            Some(rec) => emit(rec)
            None => ()
          }
        }
      }
  }
}

///|
/// Incrementally projects visible cells of `sheet`, using `LiveSpanCursor` when
/// structurally materialized and O(visible cells) coordinate lookups otherwise.
pub fn XlsxWindowProjector::project_window(
  self : XlsxWindowProjector,
  sheet : @store.SheetState,
  viewport : @scene.ViewportSpec,
  font_env : @fonts.LayoutFontEnv,
  doc_version~ : UInt64,
  calc~ : @formula.CalcWorkbook? = None,
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let (next_window, cells, tiles, vis_r, vis_c) = match
    build_xlsx_window_core(
      self.spec,
      viewport,
      font_env,
      sheet.merge_ranges(),
      calc,
      sheet.name,
      overlays,
      budget,
      (r1, c1, r2, c2, emit) => visit_sheet_window(sheet, r1, c1, r2, c2, emit),
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  self.commit_window(
    next_window, cells, tiles, vis_r, vis_c, doc_version, budget,
  )
}

///|
/// Stateless full projection of `sheet`'s visible window for parity verification.
pub fn XlsxWindowProjector::project_full_window(
  self : XlsxWindowProjector,
  sheet : @store.SheetState,
  viewport : @scene.ViewportSpec,
  font_env : @fonts.LayoutFontEnv,
  doc_version~ : UInt64,
  calc~ : @formula.CalcWorkbook? = None,
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let (window, _, _, _, _) = match
    build_xlsx_window_core(
      self.spec,
      viewport,
      font_env,
      sheet.merge_ranges(),
      calc,
      sheet.name,
      overlays,
      budget,
      (r1, c1, r2, c2, emit) => visit_sheet_window(sheet, r1, c1, r2, c2, emit),
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok(window.to_reset_frame(generation=1UL, doc_version~))
}
