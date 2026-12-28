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
const SparseTailMetaBytes : Int64 = 65536L

///|
const SparseSmallDeflateBytes : Int64 = 262144L

///|
fn Session::apply_sparse_meta_doc(
  self : Session,
  sheet_index : Int32,
  meta_doc : @xml.Document,
) -> Unit raise @failure.Failure {
  let current = self.sheets[sheet_index]
  let meta_sheet = Sheet::read(
    current.id,
    current.name,
    current.state,
    meta_doc,
    self.strings,
    self.styles.length(),
    partial_window=true,
  )
  self.sheets[sheet_index] = {
    ..current,
    merges: meta_sheet.merges,
    locked: current.locked || meta_sheet.locked,
    protection_reason: if current.protection_reason.is_empty() {
      meta_sheet.protection_reason
    } else {
      current.protection_reason
    },
    has_validation_markup: current.has_validation_markup ||
    meta_sheet.has_validation_markup,
    has_hyperlink_markup: current.has_hyperlink_markup ||
    meta_sheet.has_hyperlink_markup,
    has_conditional_markup: current.has_conditional_markup ||
    meta_sheet.has_conditional_markup,
    has_reference_markup: current.has_reference_markup ||
    meta_sheet.has_reference_markup,
  }
}

///|
fn Session::read_stored_tail_meta_doc(
  self : Session,
  blocks : RowBlocks,
) -> @xml.Document? raise @failure.Failure {
  let entry_size = self.opc.entry_size(blocks.part)
  let tail_len = entry_size.min(SparseTailMetaBytes).to_int()
  let tail_start = entry_size - tail_len.to_int64()
  let stream = self.opc.open_entry_stream_at_offset(blocks.part, tail_start)
  let parts : Array[Bytes] = []
  for ;; {
    let (chunk, done) = stream.pull()
    if !chunk.is_empty() {
      parts.push(chunk)
    }
    if done {
      break
    }
  }
  let tail_bytes = join_raw_bytes(parts)
  let candidates : Array[Int32] = []
  let mut scan_pos = 0
  while scan_pos < tail_bytes.length() {
    guard find_from(tail_bytes, b"</", scan_pos) is Some(lt) else { break }
    guard complete_markup_end(tail_bytes, lt) is Some(end) else { break }
    if local_xml_name(tag_token(tail_bytes, lt + 1)) == "sheetData" {
      candidates.push(end)
    }
    scan_pos = end
  }
  let prefix = blocks.join_prefix()
  let data_close = @utf8.encode(blocks.data_close)
  for i = candidates.length() - 1; i >= 0; i = i - 1 {
    let close_end = candidates[i]
    let suffix = tail_bytes[close_end:].to_owned()
    let stub = prefix + data_close + suffix
    let parsed = @xml.Document::parse(
      stub,
      blocks.part,
      self.budget.xml_depth,
      self.budget.entry_bytes,
    ) catch {
      _ => continue
    }
    return Some(parsed)
  }
  None
}

///|
/// A-05 / A-25: Load trailing worksheet metadata (<mergeCells>, <sheetProtection>)
/// without scanning large worksheets to EOF.
fn Session::ensure_sparse_meta_loaded(
  self : Session,
  sheet_index : Int32,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) &&
    blocks.part == self.sheets[sheet_index].id else {
    return
  }
  if blocks.complete {
    if blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
      is Some(meta_doc) {
      self.apply_sparse_meta_doc(sheet_index, meta_doc)
    }
    return
  }
  if blocks.is_stored {
    if !blocks.prefix_done {
      self.pump_sparse_to(Some(1))
    }
    let blocks = self.row_blocks.unwrap()
    if blocks.complete {
      if blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
        is Some(meta_doc) {
        self.apply_sparse_meta_doc(sheet_index, meta_doc)
      }
      return
    }
    if blocks.data_closed {
      self.pump_sparse_to(None)
      let blocks = self.row_blocks.unwrap()
      if blocks.complete &&
        blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
        is Some(meta_doc) {
        self.apply_sparse_meta_doc(sheet_index, meta_doc)
      }
      return
    }
    if !blocks.tail_meta_checked {
      let doc_opt = self.read_stored_tail_meta_doc(blocks)
      let blocks = self.row_blocks.unwrap()
      blocks.tail_meta_checked = true
      blocks.tail_meta_doc = doc_opt
    }
    if self.row_blocks.unwrap().tail_meta_doc is Some(meta_doc) {
      self.apply_sparse_meta_doc(sheet_index, meta_doc)
    }
    return
  }
  // Deflate worksheet: only pump to EOF when the entry is small enough to stay cheap.
  let identity = self.opc.entry_identity(blocks.part)
  if identity.compressed <= SparseSmallDeflateBytes &&
    identity.decoded <= SparseSmallDeflateBytes {
    self.pump_sparse_to(None)
    let blocks = self.row_blocks.unwrap()
    if blocks.complete &&
      blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes)
      is Some(meta_doc) {
      self.apply_sparse_meta_doc(sheet_index, meta_doc)
    }
  }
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
  images : @layout.Images?,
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
  let meta_doc = if is_sparse {
    // A-26: Print pagination requires exact <pageSetup> and full used range
    // on both large Deflate and large Stored sparse worksheets.
    if self.row_blocks is Some(blocks) &&
      blocks.part == sheet_id &&
      !blocks.complete {
      self.pump_sparse_to(None)
    }
    let blocks = self.row_blocks.unwrap()
    let doc = match
      blocks.ensure_meta_doc(self.budget.xml_depth, self.budget.entry_bytes) {
      Some(doc) => doc
      None => blocks.tail_meta_doc.unwrap_or(self.sheets[index].document)
    }
    self.apply_sparse_meta_doc(index, doc)
    doc
  } else {
    self.sheets[index].document
  }
  let current = self.sheets[index]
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
    let (cells_map, r_styles, r_hidden, r_heights) = self.read_sparse_areas_full(
      index,
      target_areas,
      max_cells=32768,
      collect_row_meta=true,
      collect_row_heights=true,
      cache_tag=9,
    )
    let current = self.sheets[index]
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
    for r in r_hidden {
      r_heights[r] = 0.0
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
    self,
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
    images,
    probe~,
    trailing_metadata_complete=true,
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
  images? : @layout.Images,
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
      index, sheet_id, range, p, transparent, strict_fonts, images,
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
  if self.sheets[index].is_chart() {
    return self.render_chart_target(
      self.sheets[index],
      sheet_id,
      range,
      transparent,
      strict_fonts,
      images,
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
    // A-05: Ensure trailing mergeCells and sheetProtection metadata are loaded before reading.
    self.ensure_sparse_meta_loaded(index)
  }
  let mut extra_cells : Map[(Int32, Int32), Cell]? = None
  let mut extra_row_styles : Map[Int32, Int32]? = None
  let mut sparse_heights : Map[Int32, Double] = Map([])
  if is_sparse {
    let cur_before = self.sheets[index]
    let blocks = self.row_blocks.unwrap()
    let (zh, drh) = sparse_row_height_defaults(
      cur_before,
      cur_before.dimensions,
    )
    let extra_meta_rows = edited_rows_in_range(
      cur_before.sparse_edits,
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
    let cur_after = self.sheets[index]
    let overlaid = overlay_sparse_rect(cur_after, target_range, raw.cells)
    for r in raw.hidden_rows {
      raw.row_heights[r] = 0.0
    }
    if blocks.zero_height {
      for coord, _ in cur_after.sparse_edits {
        if coord.0 >= target_range.top &&
          coord.0 <= target_range.bottom &&
          !raw.row_heights.contains(coord.0) &&
          cur_after.dimensions.rows.size(coord.0) == 0.0 {
          raw.row_heights[coord.0] = blocks.default_row_height
        }
      }
    }
    extra_cells = Some(overlaid)
    extra_row_styles = Some(raw.row_styles)
    sparse_heights = raw.row_heights
  }
  // A-05: Re-read self.sheets[index] after any install_row_window / sparse load.
  let current = self.sheets[index]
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
  let trailing_meta_complete = self.sheet_merges_complete(sheet_id)
  if !trailing_meta_complete {
    degradations.push("trailing-sheet-metadata-deferred")
  }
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
  let raw_width = dimensions.columns.position(target_range.right + 1) - x0
  let raw_height = dimensions.rows.position(target_range.bottom + 1) - y0
  // A-16: Reject ranges exceeding the engine dimension cap instead of silently clamping.
  let (width, height) = check_render_dimensions(raw_width, raw_height, sheet_id)
  let region_clip : @layout.Border = { x: 0.0, y: 0.0, width, height, }
  let objects = self.sheet_objects(current, dimensions) catch {
    @failure.Failure(code="limit-exceeded" | "source-range-required", ..) as err =>
      raise err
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
    self,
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
    images,
    probe?=font_res.map(pair => pair.0),
    trailing_metadata_complete=trailing_meta_complete,
  )
}
