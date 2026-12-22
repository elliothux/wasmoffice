///|
pub fn Session::first_visible_sheet_id(self : Session) -> String? {
  if self.closed {
    return None
  }
  for sheet in self.sheets {
    if sheet.state == "visible" {
      return Some(sheet.id)
    }
  }
  None
}

///|
fn Session::find_sheet_index_no_load(
  self : Session,
  sheet_id : String,
) -> Int32 raise @failure.Failure {
  self.check()
  for idx, sheet in self.sheets {
    if sheet.id == sheet_id {
      return idx
    }
  }
  @failure.reject("invalid-sheet", "Unknown worksheet identity", part=sheet_id)
}

///|
fn Session::pump_sparse_to(
  self : Session,
  target : Int32?,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) else { return }
  let mut matched = false
  for sheet in self.sheets {
    if sheet.id == blocks.part {
      if blocks.complete && !sheet.deferred {
        return
      }
      matched = true
      break
    }
  }
  guard matched else { return }
  for _ in 0..<200000 {
    let mut need_more = false
    self.pump_rows(target) catch {
      @failure.Failure(code="row-index-required", ..) => need_more = true
      err => raise err
    }
    if !need_more {
      return
    }
  }
  @failure.reject(
    "limit-exceeded",
    "Sparse row pump exceeded step budget",
    part=blocks.part,
  )
}

///|
fn make_font_sub(
  requested : String,
  resolved : String,
  reason : String,
) -> Json {
  {
    "requested": Json(requested),
    "resolved": Json(resolved),
    "reason": Json(reason),
  }
}

///|
fn make_no_probe_subs(
  normal_font : String,
  requested_fonts : Array[String],
  reason : String,
) -> Array[Json] {
  let subs : Array[Json] = []
  let seen : Set[String] = Set([])
  for fk in [normal_font, ..requested_fonts] {
    if !seen.contains(fk) {
      seen.insert(fk)
      subs.push(make_font_sub(fk, "metric-fallback", reason))
    }
  }
  subs
}

///|
fn finish_render_scene(
  target : Json,
  revision : Int32,
  width : Double,
  height : Double,
  e : Double,
  f : Double,
  transparent : Bool,
  font_subs : Array[Json],
  degradations : Array[String],
  primitives : Array[@layout.PositionedPrimitive],
  fonts : Array[@layout.FontInfo],
) -> (Json, Bytes) raise @failure.Failure {
  let images = @layout.Images::new()
  let document : @layout.PositionedDocument = {
    links: [],
    pages: [{ width, height, primitives, }],
    fonts,
  }
  let regions = document.drawing(
    images,
    stroke_raster=CoverageStroke,
    glyph_raster=CoverageGlyphs,
  )
  let scene = @layout.flat_scene(regions, wide=true)
  let meta : Json = {
    "target": target,
    "revision": Json(revision),
    "width": Json(width),
    "height": Json(height),
    "transform": {
      "a": Json(1.0),
      "b": Json(0.0),
      "c": Json(0.0),
      "d": Json(1.0),
      "e": Json(e),
      "f": Json(f),
    },
    "transparent": Json(transparent),
    "fontSubstitutions": Json::array(font_subs),
    "degradations": Json(degradations),
    "images": Json(document.drawing_images(images)),
  }
  (meta, scene)
}

///|
fn probe_has_font(probe : @layout.TextProbe, id : String) -> Bool {
  try {
    ignore(probe.font_index(id))
    true
  } catch {
    _ => false
  }
}

///|
fn Session::resolve_render_fonts(
  self : Session,
  requested_fonts : Array[String],
  strict_fonts : Bool,
) -> ((@layout.TextProbe, Map[String, String])?, Array[Json], Array[String]) raise @failure.Failure {
  guard self.font_context is Some((probe, profile)) else {
    if strict_fonts {
      @failure.reject(
        "missing-font", "Font context is required in strict_fonts mode",
      )
    }
    return (
      None,
      make_no_probe_subs(self.normal_font, requested_fonts, "no-font-context"),
      ["missing-font-context"],
    )
  }
  let infos = probe.font_info()
  if infos.is_empty() {
    if strict_fonts {
      @failure.reject(
        "missing-font", "No font faces loaded in strict_fonts mode",
      )
    }
    return (
      None,
      make_no_probe_subs(self.normal_font, requested_fonts, "empty-font-probe"),
      ["missing-font-context"],
    )
  }
  let fallback_id = infos[0].identity
  let eff_profile = profile.copy()
  let subs : Array[Json] = []
  let seen : Set[String] = Set([])
  let check_one = fn(fk : String) -> Unit raise @failure.Failure {
    if seen.contains(fk) {
      return
    }
    seen.insert(fk)
    match profile.get(fk) {
      Some(id) =>
        if !probe_has_font(probe, id) {
          if strict_fonts {
            @failure.reject(
              "missing-font",
              "Mapped font face is not loaded: " + id,
            )
          }
          eff_profile[fk] = fallback_id
          subs.push(make_font_sub(fk, fallback_id, "missing-mapped-face"))
        }
      None =>
        match @layout.font_profile_identity(profile, fk) {
          Some(id) => {
            if strict_fonts {
              @failure.reject(
                "missing-font",
                "Missing exact font mapping in strict_fonts mode: " + fk,
              )
            }
            if probe_has_font(probe, id) {
              subs.push(make_font_sub(fk, id, "profile-fallback"))
            } else {
              eff_profile[fk] = fallback_id
              eff_profile["*"] = fallback_id
              subs.push(make_font_sub(fk, fallback_id, "probe-fallback"))
            }
          }
          None => {
            if strict_fonts {
              @failure.reject(
                "missing-font",
                "Missing font profile mapping: " + fk,
              )
            }
            eff_profile[fk] = fallback_id
            if !eff_profile.contains("*") {
              eff_profile["*"] = fallback_id
            }
            subs.push(make_font_sub(fk, fallback_id, "probe-fallback"))
          }
        }
    }
  }
  check_one(self.normal_font)
  check_one(self.styles[0].font)
  for fk in requested_fonts {
    check_one(fk)
  }
  (Some((probe, eff_profile)), subs, [])
}

///|
fn sheet_has_explicit_print_setup(
  session : Session,
  index : Int32,
  document : @xml.Document,
  is_chart : Bool,
) -> Bool raise @failure.Failure {
  let tree = Tree::new(document)
  let root = tree.sheet_root()
  if tree.one(root.id, "pageSetup") is Some(_) {
    return true
  }
  if tree.one(root.id, "sheetPr").bind(p => tree.one(p.id, "pageSetUpPr"))
    is Some(_) {
    return true
  }
  if is_chart {
    return false
  }
  if tree.one(root.id, "rowBreaks") is Some(_) ||
    tree.one(root.id, "colBreaks") is Some(_) {
    return true
  }
  !session.read_print_range(index).area.is_empty()
}

///|
fn Session::render_sheet_page_target(
  self : Session,
  index : Int32,
  sheet_id : String,
  range : String?,
  page_1based : Int32,
  transparent : Bool,
  strict_fonts : Bool,
) -> (Json, Bytes) raise @failure.Failure {
  guard page_1based >= 1 else {
    @failure.reject("invalid-page", "Page number must be >= 1", part=sheet_id)
  }
  let is_sparse = self.is_sparse_sheet(sheet_id)
  if !is_sparse &&
    self.sheets[index].deferred &&
    self.sheets[index].cells.is_empty() {
    self.load_deferred_sheet(index)
  }
  let current = self.sheets[index]
  let meta_doc = if is_sparse {
    self.pump_sparse_to(None)
    self.row_blocks
    .unwrap()
    .ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
    .unwrap_or(current.document)
  } else {
    current.document
  }
  guard sheet_has_explicit_print_setup(
    self,
    index,
    meta_doc,
    current.is_chart(),
  ) else {
    @failure.reject(
      "missing-print-setup",
      "Worksheet has no explicit print pagination setup",
      part=sheet_id,
    )
  }
  let (font_res, font_subs, degradations) = self.resolve_render_fonts(
    self.styles.map(s => s.font),
    strict_fonts,
  )
  guard font_res is Some((probe, eff_profile)) else {
    @failure.reject(
      "missing-font",
      "Font context is required to render print pages",
      part=sheet_id,
    )
  }
  let saved_sheet = self.sheets[index]
  let temp_sheet_installed = if is_sparse {
    let print_range = self.read_print_range(index)
    let blocks = self.row_blocks.unwrap()
    let target_areas = match range {
      Some(r) => print_areas(r)
      None =>
        if !print_range.area.is_empty() {
          print_areas(print_range.area)
        } else {
          [
            {
              top: 1,
              left: 1,
              bottom: blocks.max_row.max(1),
              right: blocks.scan_state.max_col.max(1),
            },
          ]
        }
    }
    let (cells_map, r_styles, _, r_heights) = self.read_sparse_areas_full(
      index,
      target_areas,
      max_cells=32768,
      collect_row_meta=true,
      collect_row_heights=true,
      cache_tag=9,
    )
    let parsed_meta = Sheet::read(
      current.id,
      current.name,
      current.state,
      meta_doc,
      self.strings,
      self.styles.length(),
      partial_window=true,
    )
    let grid_cells : Map[String, Cell] = Map([])
    let cell_cols : Map[Int32, Array[Int32]] = Map([])
    for coord, cell in cells_map {
      let addr : Address = { row: coord.0, column: coord.1, }
      grid_cells[addr.name()] = cell
      let cols = cell_cols.get_or_init(coord.0, () => [])
      if !cols.contains(coord.1) {
        cols.push(coord.1)
      }
    }
    for _, cols in cell_cols {
      cols.sort()
    }
    let dims = dimensions_with_row_heights(parsed_meta.dimensions, r_heights)
    self.sheets[index] = {
      ..parsed_meta,
      cells: CellGrid::from_cells(grid_cells),
      cell_columns: cell_cols,
      dimensions: dims,
      row_styles: r_styles,
      locked: current.locked || parsed_meta.locked,
      protection_reason: if current.protection_reason.is_empty() {
        parsed_meta.protection_reason
      } else {
        current.protection_reason
      },
      merges: if current.merges.is_empty() {
        parsed_meta.merges
      } else {
        current.merges
      },
      sparse_edits: current.sparse_edits,
      sparse_cache_edits: current.sparse_cache_edits,
      sparse_audit: current.sparse_audit,
    }
    true
  } else {
    false
  }
  defer (if temp_sheet_installed { self.sheets[index] = saved_sheet })
  let work : PrintWork = {
    cells: 0L,
    graphics: 0L,
    pages: 0,
    destinations: Map([]),
    formulas: self.formula_work(),
  }
  let printed = self.print_sheet(index, range, probe, eff_profile, None, work)
  let page_count = printed.pages.length()
  guard page_1based >= 1 && page_1based <= page_count else {
    @failure.reject(
      "invalid-page",
      "Print page \{page_1based} exceeds page count \{page_count}",
      part=sheet_id,
    )
  }
  let ordinal = page_1based - 1
  let base_page = printed.pages[ordinal]
  let (headers, units) = self.paint_header_footer(
    printed.name,
    printed.headers,
    printed.setup,
    printed.scale,
    ordinal,
    printed.first_page + ordinal,
    work.pages,
    probe,
    eff_profile,
  )
  guard printed.units[ordinal] + units <= 262144 else {
    @failure.reject(
      "limit-exceeded", "Printed text including headers exceeds page budget",
    )
  }
  let primitives : Array[@layout.PositionedPrimitive] = []
  if !transparent {
    primitives.push(
      Rectangle({
        x: 0.0,
        y: 0.0,
        width: base_page.width,
        height: base_page.height,
        color: "ffffff",
      }),
    )
  }
  primitives.append(base_page.primitives)
  primitives.append(headers)
  let target_json : Json = {
    "kind": Json("sheetPage"),
    "sheetId": Json(sheet_id),
    "page": Json(page_1based),
    "pageCount": Json(page_count),
    "range": range.map(Json::string).unwrap_or(Json::null()),
  }
  finish_render_scene(
    target_json,
    self.revision,
    base_page.width,
    base_page.height,
    0.0,
    0.0,
    transparent,
    font_subs,
    degradations,
    primitives,
    probe.font_info(),
  )
}

///|
fn Session::paint_fallback_cells(
  self : Session,
  sheet : Sheet,
  dimensions : Dimensions,
  rows : Array[Int32],
  columns : Array[Int32],
  page : PagePaint,
  dx : Double,
  dy : Double,
  mirror_width : Double,
  conditional : ConditionalRules,
  work : FormulaWork,
  sheet_index : Int32,
  extra_cells : Map[(Int32, Int32), Cell]?,
  extra_row_styles : Map[Int32, Int32]?,
) -> Unit raise @failure.Failure {
  let seen : Map[String, Bool] = Map([])
  for row in rows {
    for column in columns {
      let range = sheet.cell_range({ row, column, })
      let address : Address = { row: range.top, column: range.left, }
      let key = address.name()
      if seen.contains(key) {
        continue
      }
      seen[key] = true
      let extra_cell = extra_cells.bind(m => {
        m.get((address.row, address.column))
      })
      let cell = match extra_cell {
        Some(c) => Some(c)
        None => sheet.effective_cell(address)
      }
      let base_style = self.cell_base_style(
        sheet, range, address, cell, extra_cell, extra_cells, extra_row_styles,
      )
      let style = conditional.applied(
        base_style,
        address,
        self.sheets,
        sheet_index,
        self.calculation.map(c => c.values).unwrap_or(Map([])),
        work,
      )
      let rect = grid_rect(
        {
          x: dimensions.columns.position(range.left) + dx,
          y: dimensions.rows.position(range.top) + dy,
          width: dimensions.columns.position(range.right + 1) -
          dimensions.columns.position(range.left),
          height: dimensions.rows.position(range.bottom + 1) -
          dimensions.rows.position(range.top),
        },
        mirror_width,
        sheet.view.rtl,
      )
      if !style.fill.is_empty() {
        page.fills.push({
          x: rect.x,
          y: rect.y,
          width: rect.width + 0.75,
          height: rect.height + 0.75,
          color: style.fill,
        })
      }
      if sheet.view.grid_lines {
        page.bars.push(Stroke(rect, "d9dce1", 0.5))
      }
      for side, edge in style.borders {
        if edge.style == "none" {
          continue
        }
        for
          (piece, edge_rect) in sheet.border_pieces(
            range, rect, side, rows, columns, dimensions, false, work,
          ) {
          if self.border_line(
              style,
              { row: piece.top, column: piece.left, },
              piece,
              edge_rect,
              side,
              rows,
              columns,
              conditional,
              sheet_index,
              work,
              dimensions,
              false,
            )
            is Some((resolved_edge, resolved_rect)) {
            resolved_edge.paint(resolved_rect, page.strokes)
          }
        }
      }
    }
  }
}

///|
fn Session::render_chart_target(
  self : Session,
  current : Sheet,
  sheet_id : String,
  range : String?,
  transparent : Bool,
  strict_fonts : Bool,
) -> (Json, Bytes) raise @failure.Failure {
  if range is Some(_) {
    @failure.reject(
      "invalid-address",
      "Chart sheets do not support cell ranges",
      part=sheet_id,
    )
  }
  let (font_res, font_subs, degradations) = self.resolve_render_fonts(
    [],
    strict_fonts,
  )
  let dimensions = match font_res {
    Some((probe, eff_profile)) =>
      self.resolved_dimensions(current, probe, eff_profile)
    None => current.dimensions.resolved(7.0, current.view.formulas)
  }
  let objects = self.sheet_objects(current, dimensions) catch {
    @failure.Failure(code="limit-exceeded", ..) as err => raise err
    @failure.Failure(message~, ..) => {
      degradations.push("unrendered-objects:" + message)
      []
    }
  }
  let visible_objects = objects.filter(o => o.visible)
  let mut width = 640.0
  let mut height = 400.0
  for obj in visible_objects {
    width = width.max(obj.rect.x + obj.rect.width)
    height = height.max(obj.rect.y + obj.rect.height)
  }
  width = width.min(14400.0).max(1.0)
  height = height.min(14400.0).max(1.0)
  let region_clip : @layout.Border = { x: 0.0, y: 0.0, width, height, }
  let primitives : Array[@layout.PositionedPrimitive] = []
  if !transparent {
    primitives.push(
      Rectangle({ x: 0.0, y: 0.0, width, height, color: "ffffff", }),
    )
  }
  primitives.push(Clip(region_clip))
  if font_res is Some((probe, eff_profile)) {
    let chart_tiles = if visible_objects.any(o => o.chart is Some(_)) {
      Some(
        self.chart_tiles(current.id, probe, eff_profile, None, visible_objects),
      )
    } else {
      None
    }
    for obj in visible_objects {
      obj.paint(
        primitives,
        obj.rect,
        probe,
        eff_profile,
        view=true,
        chart_tiles~,
      )
    }
  } else if !visible_objects.is_empty() {
    degradations.push("objects-skipped-missing-fonts")
  }
  primitives.push(Restore)
  let fonts = match font_res {
    Some((probe, _)) => probe.font_info()
    None => []
  }
  let target_json : Json = {
    "kind": Json("sheet"),
    "sheetId": Json(sheet_id),
    "range": Json::null(),
    "thumbnail": Json(true),
  }
  finish_render_scene(
    target_json,
    self.revision,
    width,
    height,
    0.0,
    0.0,
    transparent,
    font_subs,
    degradations,
    primitives,
    fonts,
  )
}

///|
pub fn Session::render_sheet_target(
  self : Session,
  sheet_id : String,
  range? : String,
  page_1based? : Int32,
  allow_hidden~ : Bool = false,
  transparent~ : Bool = false,
  strict_fonts~ : Bool = false,
  max_rows~ : Int32 = 40,
  max_cols~ : Int32 = 16,
) -> (Json, Bytes) raise @failure.Failure {
  let index = self.find_sheet_index_no_load(sheet_id)
  let initial_sheet = self.sheets[index]
  if initial_sheet.state != "visible" && !allow_hidden {
    @failure.reject(
      "hidden-target",
      "Worksheet is hidden; allowHidden is required",
      part=sheet_id,
    )
  }
  if page_1based is Some(p) {
    return self.render_sheet_page_target(
      index, sheet_id, range, p, transparent, strict_fonts,
    )
  }
  guard max_rows >= 1 &&
    max_rows <= 4096 &&
    max_cols >= 1 &&
    max_cols <= 4096 &&
    max_rows.to_int64() * max_cols.to_int64() <= 4096L else {
    @failure.reject(
      "invalid-viewport",
      "Thumbnail bounds must be within 1..=4096 cells",
      part=sheet_id,
    )
  }
  let is_sparse = self.is_sparse_sheet(sheet_id)
  if !is_sparse && initial_sheet.deferred && initial_sheet.cells.is_empty() {
    self.load_deferred_sheet(index)
  }
  let current = self.sheets[index]
  if current.is_chart() {
    return self.render_chart_target(
      current, sheet_id, range, transparent, strict_fonts,
    )
  }
  let target_range : Range = match range {
    Some(r) => Range::parse(r)
    None =>
      {
        top: 1,
        left: 1,
        bottom: max_rows.min(WorksheetRows),
        right: max_cols.min(WorksheetColumns),
      }
  }
  if is_sparse {
    self.pump_sparse_to(Some(target_range.bottom))
  }
  let current = self.sheets[index]
  let mut extra_cells : Map[(Int32, Int32), Cell]? = None
  let mut extra_row_styles : Map[Int32, Int32]? = None
  let mut sparse_heights : Map[Int32, Double] = Map([])
  if is_sparse {
    let blocks = self.row_blocks.unwrap()
    let (zh, drh) = sparse_row_height_defaults(current, current.dimensions)
    let extra_meta_rows = edited_rows_in_range(
      current.sparse_edits,
      target_range,
    )
    let raw = self.read_sparse_rect_raw(
      index,
      target_range,
      max_cells=4096,
      collect_row_meta=true,
      collect_row_heights=true,
      extra_meta_rows~,
      default_row_height=drh,
      zero_height=zh,
      cache_tag=10,
    )
    let overlaid = overlay_sparse_rect(current, target_range, raw.cells)
    for r in raw.hidden_rows {
      raw.row_heights[r] = 0.0
    }
    if blocks.zero_height {
      for coord, _ in current.sparse_edits {
        if coord.0 >= target_range.top &&
          coord.0 <= target_range.bottom &&
          !raw.row_heights.contains(coord.0) &&
          current.dimensions.rows.size(coord.0) == 0.0 {
          raw.row_heights[coord.0] = blocks.default_row_height
        }
      }
    }
    extra_cells = Some(overlaid)
    extra_row_styles = Some(raw.row_styles)
    sparse_heights = raw.row_heights
  }
  let requested_fonts : Array[String] = []
  let seen_styles : Set[Int32] = Set([])
  if extra_cells is Some(ec) {
    for _, cell in ec {
      if !seen_styles.contains(cell.style) {
        seen_styles.insert(cell.style)
        requested_fonts.push(self.styles[cell.style].font)
      }
    }
  } else {
    for cell in current.cells.values() {
      if target_range.contains(cell.address) &&
        !seen_styles.contains(cell.style) {
        seen_styles.insert(cell.style)
        requested_fonts.push(self.styles[cell.style].font)
      }
    }
  }
  let (font_res, font_subs, degradations) = self.resolve_render_fonts(
    requested_fonts, strict_fonts,
  )
  let mut dimensions = match font_res {
    Some((probe, eff_profile)) =>
      self.resolved_dimensions(current, probe, eff_profile)
    None => current.dimensions.resolved(7.0, current.view.formulas)
  }
  if is_sparse {
    if self.row_blocks is Some(blocks) &&
      blocks.part == current.id &&
      blocks.zero_height {
      dimensions = dimensions_with_axis_spans(
        dimensions,
        blocks.visible_row_spans,
      )
    }
    dimensions = dimensions_with_row_heights(dimensions, sparse_heights)
  }
  let visible_rows = dimensions.rows.visible(
    target_range.top,
    target_range.bottom,
  )
  let visible_cols = dimensions.columns.visible(
    target_range.left,
    target_range.right,
  )
  guard !visible_rows.is_empty() && !visible_cols.is_empty() else {
    @failure.reject(
      "empty-target",
      "Target range has no visible rows or columns",
      part=sheet_id,
    )
  }
  guard visible_rows.length().to_int64() * visible_cols.length().to_int64() <=
    4096L else {
    @failure.reject("limit-exceeded", "Target range exceeds 4096 visible cells")
  }
  let x0 = dimensions.columns.position(target_range.left)
  let y0 = dimensions.rows.position(target_range.top)
  let width = (dimensions.columns.position(target_range.right + 1) - x0)
    .min(14400.0)
    .max(1.0)
  let height = (dimensions.rows.position(target_range.bottom + 1) - y0)
    .min(14400.0)
    .max(1.0)
  let region_clip : @layout.Border = { x: 0.0, y: 0.0, width, height, }
  let objects = self.sheet_objects(current, dimensions) catch {
    @failure.Failure(code="limit-exceeded", ..) as err => raise err
    @failure.Failure(message~, ..) => {
      degradations.push("unrendered-objects:" + message)
      []
    }
  }
  let work : FormulaWork = self.formula_work()
  let conditional = self.read_conditional_rules(index, work) catch {
    @failure.Failure(code="limit-exceeded", message~, ..) => {
      degradations.push("conditional-format:" + message)
      {
        rules: [],
        table_styles: TableStyles::empty(),
        reason: message,
        scales: ConditionalMemo::new(),
        duplicates: ConditionalMemo::new(),
      }
    }
    err => raise err
  }
  for d in self.diagnostics {
    if d.has_prefix("unrendered:" + current.id + ":") &&
      !conditional.renders(d, current) {
      degradations.push(d)
    }
  }
  let page : PagePaint = {
    width,
    height,
    fills: if transparent {
      []
    } else {
      [{ x: 0.0, y: 0.0, width, height, color: "ffffff", }]
    },
    bars: [],
    strokes: [],
    texts: [],
    cells: [],
    anchors: [],
  }
  let visible_objects = objects.filter(o => o.visible)
  let object_primitives : Array[@layout.PositionedPrimitive] = []
  match font_res {
    Some((probe, eff_profile)) => {
      let saved = self.sheets[index]
      if saved.view.headings {
        self.sheets[index] = {
          ..saved,
          view: { ..saved.view, headings: false, },
        }
      }
      defer (if saved.view.headings { self.sheets[index] = saved })
      ignore(
        self.paint_cells(
          index,
          dimensions,
          visible_rows,
          visible_cols,
          page,
          -x0,
          -y0,
          probe,
          eff_profile,
          false,
          width,
          conditional,
          work,
          compact=true,
          extra_cells~,
          extra_row_styles~,
        ),
      )
      let chart_tiles = if visible_objects.any(o => o.chart is Some(_)) {
        Some(
          self.chart_tiles(
            current.id,
            probe,
            eff_profile,
            None,
            visible_objects,
          ),
        )
      } else {
        None
      }
      for obj in visible_objects {
        let rect = grid_rect(
          { ..obj.rect, x: obj.rect.x - x0, y: obj.rect.y - y0, },
          width,
          current.view.rtl,
        )
        let clipped = grid_intersection(obj.paint_bounds(rect), region_clip)
        if clipped.width > 0 && clipped.height > 0 {
          if obj.chart_pending {
            degradations.push("uncalculated-chart:" + current.id + ":" + obj.id)
          }
          object_primitives.push(Clip(region_clip))
          obj.paint(
            object_primitives,
            rect,
            probe,
            eff_profile,
            view=true,
            chart_tiles~,
          )
          object_primitives.push(Restore)
        }
      }
    }
    None => {
      self.paint_fallback_cells(
        current,
        dimensions,
        visible_rows,
        visible_cols,
        page,
        -x0,
        -y0,
        width,
        conditional,
        work,
        index,
        extra_cells,
        extra_row_styles,
      )
      for obj in visible_objects {
        let rect = grid_rect(
          { ..obj.rect, x: obj.rect.x - x0, y: obj.rect.y - y0, },
          width,
          current.view.rtl,
        )
        let clipped = grid_intersection(obj.paint_bounds(rect), region_clip)
        if clipped.width > 0 && clipped.height > 0 {
          degradations.push("object-skipped-missing-fonts:" + obj.id)
        }
      }
    }
  }
  let primitives : Array[@layout.PositionedPrimitive] = [
    Clip(region_clip),
    ..page.positioned().primitives,
    Restore,
    ..object_primitives,
  ]
  let fonts = match font_res {
    Some((probe, _)) => probe.font_info()
    None => []
  }
  let target_json : Json = {
    "kind": Json("sheet"),
    "sheetId": Json(sheet_id),
    "range": Json(target_range.name()),
    "thumbnail": Json(range is None),
  }
  finish_render_scene(
    target_json,
    self.revision,
    width,
    height,
    -x0,
    -y0,
    transparent,
    font_subs,
    degradations,
    primitives,
    fonts,
  )
}
