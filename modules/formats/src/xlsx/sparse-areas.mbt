///|
priv struct SparseAreaCache {
  revision : Int32
  window_version : Int32
  apply_overlay : Bool
  cache_tag : Int32
  collect_row_meta : Bool
  collect_row_heights : Bool
  default_row_height : Double
  zero_height : Bool
  extra_meta_rows : Set[Int32]?
  areas : Array[Range]
  mut next_area : Int32
  cells : Map[(Int32, Int32), Cell]
  row_styles : Map[Int32, Int32]
  hidden_rows : Set[Int32]
  row_heights : Map[Int32, Double]
}

///|
fn sparse_cell_map_bytes(cells : Map[(Int32, Int32), Cell]) -> Int32 {
  let mut total = 0L
  for _, cell in cells {
    total += value_history_bytes(cell.value) +
      cell.formula.map(s => s.length().to_int64() * 2L).unwrap_or(0L) +
      64L
  }
  total.min(2147483647L).to_int()
}

///|
fn sparse_rect_result_bytes(res : SparseRectResult) -> Int32 {
  let total = sparse_cell_map_bytes(res.cells).to_int64() +
    res.row_styles.length().to_int64() * 16L +
    res.hidden_rows.length().to_int64() * 8L +
    res.existing_rows.length().to_int64() * 8L +
    res.row_heights.length().to_int64() * 16L
  total.min(2147483647L).to_int()
}

///|
fn sparse_audit_bytes(audit : SparseAudit, sheet : Sheet) -> Int32 {
  let mut total = 0L
  for f in audit.formulas {
    total += f.source.length().to_int64() * 2L +
      64L +
      f.dependencies.length().to_int64() * 24L
  }
  for pair in audit.cross_sheet_formulas {
    total += pair.1.source.length().to_int64() * 2L +
      64L +
      pair.1.dependencies.length().to_int64() * 24L
  }
  for _, v in audit.point_cache {
    total += value_history_bytes(v) + 16L
  }
  for _, edit in sheet.sparse_edits {
    total += value_history_bytes(edit.value()) + 24L
  }
  for _, cached in sheet.sparse_cache_edits {
    total += value_history_bytes(cached) + 16L
  }
  total.min(2147483647L).to_int()
}

///|
fn sparse_overlay_bytes(
  edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
  caches : @sorted_map.SortedMap[(Int32, Int32), Value],
) -> Int64 {
  let mut total = 0L
  for _, edit in edits {
    total += value_history_bytes(edit.value()) + 24L
  }
  for _, cached in caches {
    total += value_history_bytes(cached) + 16L
  }
  total
}

///|
fn Session::read_sparse_areas(
  self : Session,
  sheet_index : Int32,
  areas : Array[Range],
  max_cells~ : Int32 = 4096,
  apply_overlay~ : Bool = true,
  collect_row_meta~ : Bool = false,
  extra_meta_rows~ : Set[Int32]? = None,
  cache_tag~ : Int32 = 0,
) -> (Map[(Int32, Int32), Cell], Map[Int32, Int32], Set[Int32]) raise @failure.Failure {
  let (cells, styles, hidden, _) = self.read_sparse_areas_full(
    sheet_index,
    areas,
    max_cells~,
    apply_overlay~,
    collect_row_meta~,
    extra_meta_rows~,
    cache_tag~,
  )
  (cells, styles, hidden)
}

///|
fn Session::read_sparse_areas_full(
  self : Session,
  sheet_index : Int32,
  areas : Array[Range],
  max_cells~ : Int32 = 4096,
  apply_overlay~ : Bool = true,
  collect_row_meta~ : Bool = false,
  collect_row_heights~ : Bool = false,
  default_row_height~ : Double = 15.0,
  zero_height~ : Bool = false,
  extra_meta_rows~ : Set[Int32]? = None,
  cache_tag~ : Int32 = 0,
) -> (
  Map[(Int32, Int32), Cell],
  Map[Int32, Int32],
  Set[Int32],
  Map[Int32, Double],
) raise @failure.Failure {
  if areas.is_empty() {
    return (Map([]), Map([]), Set([]), Map([]))
  }
  let sheet = self.sheets[sheet_index]
  guard self.row_blocks is Some(blocks) && blocks.part == sheet.id else {
    let cells : Map[(Int32, Int32), Cell] = Map([])
    let hidden : Set[Int32] = Set([])
    let heights : Map[Int32, Double] = Map([])
    for area in areas {
      for cell in sheet.cells.values() {
        if area.contains(cell.address) {
          let coord = (cell.address.row, cell.address.column)
          if !cells.contains(coord) {
            guard cells.length() < max_cells else {
              @failure.reject(
                "limit-exceeded", "Query exceeds cell budget; request a smaller rectangle",
              )
            }
            cells[coord] = cell
          }
          let h = sheet.dimensions.rows.size(cell.address.row)
          if h == 0 {
            hidden.insert(cell.address.row)
          }
          if collect_row_heights {
            heights[cell.address.row] = h
          }
        }
      }
    }
    return (cells, sheet.row_styles.copy(), hidden, heights)
  }
  let mut max_bottom = 0
  for area in areas {
    if area.bottom > max_bottom {
      max_bottom = area.bottom
    }
  }
  if !blocks.complete && blocks.max_row < max_bottom {
    self.pump_rows(Some(max_bottom))
  }
  let sheet = self.sheets[sheet_index]
  let state = match blocks.area_cache {
    Some(existing) if existing.revision == self.revision &&
      existing.window_version == blocks.window_version &&
      existing.apply_overlay == apply_overlay &&
      existing.cache_tag == cache_tag &&
      existing.collect_row_meta == collect_row_meta &&
      existing.collect_row_heights == collect_row_heights &&
      existing.default_row_height == default_row_height &&
      existing.zero_height == zero_height &&
      existing.extra_meta_rows == extra_meta_rows &&
      existing.areas == areas => existing
    _ => {
      let fresh : SparseAreaCache = {
        revision: self.revision,
        window_version: blocks.window_version,
        apply_overlay,
        cache_tag,
        collect_row_meta,
        collect_row_heights,
        default_row_height,
        zero_height,
        extra_meta_rows,
        areas: areas.copy(),
        next_area: 0,
        cells: Map([]),
        row_styles: Map([]),
        hidden_rows: Set([]),
        row_heights: Map([]),
      }
      blocks.area_cache = Some(fresh)
      fresh
    }
  }
  let rect_tag = if cache_tag != 0 {
    cache_tag
  } else if apply_overlay {
    1
  } else {
    0
  }
  try {
    while state.next_area < state.areas.length() {
      let area = state.areas[state.next_area]
      if apply_overlay && self.sparse_range_resident(sheet.id, area) {
        for cell in sheet.cells.values() {
          if area.contains(cell.address) {
            let coord = (cell.address.row, cell.address.column)
            if !state.cells.contains(coord) {
              guard state.cells.length() < max_cells else {
                @failure.reject(
                  "limit-exceeded", "Query exceeds cell budget; request a smaller rectangle",
                )
              }
              state.cells[coord] = cell
            }
            let h = sheet.dimensions.rows.size(cell.address.row)
            if h == 0.0 {
              state.hidden_rows.insert(cell.address.row)
            }
            if collect_row_heights {
              state.row_heights[cell.address.row] = h
            }
          }
        }
        if collect_row_heights || collect_row_meta {
          for span in sheet.dimensions.rows.spans {
            if span.last < area.top || span.first > area.bottom {
              continue
            }
            let first = span.first.max(area.top)
            let last = span.last.min(area.bottom)
            for r in first..<=last {
              if span.size == 0.0 {
                state.hidden_rows.insert(r)
              }
              if collect_row_heights {
                state.row_heights[r] = span.size
              }
            }
          }
        }
        for r, s in sheet.row_styles {
          if r >= area.top && r <= area.bottom {
            state.row_styles[r] = s
          }
        }
      } else {
        let area_meta_rows = match extra_meta_rows {
          Some(_) => extra_meta_rows
          None =>
            if apply_overlay {
              edited_rows_in_range(sheet.sparse_edits, area)
            } else {
              None
            }
        }
        let raw = self.read_sparse_rect_raw(
          sheet_index,
          area,
          max_cells~,
          collect_row_heights~,
          collect_row_meta~,
          extra_meta_rows=area_meta_rows,
          default_row_height~,
          zero_height~,
          cache_tag=rect_tag,
        )
        let area_cells = if apply_overlay {
          overlay_sparse_rect(sheet, area, raw.cells)
        } else {
          raw.cells
        }
        for coord, cell in area_cells {
          if !state.cells.contains(coord) {
            guard state.cells.length() < max_cells else {
              @failure.reject(
                "limit-exceeded", "Query exceeds cell budget; request a smaller rectangle",
              )
            }
            state.cells[coord] = cell
          }
        }
        for r, s in raw.row_styles {
          state.row_styles[r] = s
        }
        for r in raw.hidden_rows {
          state.hidden_rows.insert(r)
        }
        for r, h in raw.row_heights {
          state.row_heights[r] = h
        }
      }
      state.next_area += 1
    }
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => {
      blocks.record_metrics()
      raise err
    }
    err => {
      blocks.area_cache = None
      raise err
    }
  }
  blocks.area_cache = None
  blocks.record_metrics()
  (state.cells, state.row_styles, state.hidden_rows, state.row_heights)
}

///|
fn Session::prefetch_sparse_points(
  self : Session,
  sheet_index : Int32,
  audit : SparseAudit,
  coords : Array[(Int32, Int32)],
  work : FormulaWork,
) -> Unit raise @failure.Failure {
  if coords.is_empty() {
    return
  }
  let sheet = self.sheets[sheet_index]
  guard self.row_blocks is Some(blocks) && blocks.part == sheet.id else {
    return
  }
  let by_block : Map[Int32, Set[(Int32, Int32)]] = Map([])
  for coord in coords {
    let addr : Address = { row: coord.0, column: coord.1, }
    let key = (sheet_index, addr)
    if audit.point_cache.contains(key) ||
      sheet.sparse_edits.contains(coord) ||
      sheet.sparse_cache_edits.contains(coord) ||
      sheet.cells.get(addr.name()) is Some(_) {
      continue
    }
    let pt_range : Range = {
      top: coord.0,
      left: coord.1,
      bottom: coord.0,
      right: coord.1,
    }
    if self.sparse_range_resident(sheet.id, pt_range) {
      audit.point_cache[key] = Blank
      blocks.audit_resident_bytes = (blocks.audit_resident_bytes.to_int64() +
        32L)
        .min(2147483647L)
        .to_int()
      continue
    }
    match blocks.block_index_for(coord.0) {
      None => {
        audit.point_cache[key] = Blank
        blocks.audit_resident_bytes = (blocks.audit_resident_bytes.to_int64() +
          32L)
          .min(2147483647L)
          .to_int()
      }
      Some(bidx) => by_block.get_or_init(bidx, () => Set([])).insert(coord)
    }
  }
  if by_block.is_empty() {
    return
  }
  let sorted_blocks = by_block.keys().to_array()
  sorted_blocks.sort()
  for bidx in sorted_blocks {
    let wanted = by_block[bidx]
    let blk = blocks.blocks[bidx]
    let blk_range : Range = {
      top: blk.first_row,
      bottom: blk.last_row,
      left: 1,
      right: WorksheetColumns,
    }
    let raw = self.read_sparse_rect_raw(
      sheet_index,
      blk_range,
      max_cells=wanted.length().max(1),
      wanted_coords=Some(wanted),
      work=Some(work),
      cache_tag=4,
    )
    if raw.work_units > 0 {
      blocks.candidate_point_work = (blocks.candidate_point_work.to_int64() +
        raw.work_units.to_int64())
        .min(2147483647L)
        .to_int()
    }
    let mut added_bytes = 0L
    for coord in wanted {
      let addr : Address = { row: coord.0, column: coord.1, }
      let val = match raw.cells.get(coord) {
        Some(c) =>
          if c.calculation_supported {
            c.value
          } else {
            audit.unsupported_points.insert((sheet_index, addr))
            Blank
          }
        None => Blank
      }
      audit.point_cache[(sheet_index, addr)] = val
      added_bytes += value_history_bytes(val) + 16L
    }
    blocks.audit_resident_bytes = (blocks.audit_resident_bytes.to_int64() +
      added_bytes)
      .min(2147483647L)
      .to_int()
    blocks.record_metrics()
  }
}

///|
fn value_history_bytes(value : Value) -> Int64 {
  match value {
    Text(s) => s.length().to_int64() * 2L + 16L
    Error(s) => s.length().to_int64() * 2L + 16L
    _ => 16L
  }
}

///|
fn Sheet::overlay_sparse_onto_grid(
  self : Sheet,
  cells : Map[String, Cell],
  cell_columns : Map[Int32, Array[Int32]],
  min_row : Int32,
  max_row : Int32,
) -> Unit raise @failure.Failure {
  for coord, edit in self.sparse_edits {
    let (row, col) = coord
    if row < min_row || row > max_row {
      continue
    }
    let address : Address = { row, column: col, }
    let key = address.name()
    match edit {
      Cleared(style~, ..) => {
        cells[key] = make_cleared_cell(address, style)
        let cols = cell_columns.get_or_init(row, () => [])
        if !cols.contains(col) {
          cols.push(col)
          cols.sort()
        }
      }
      Written(..) => {
        cells[key] = make_sparse_cell(address, edit)
        let cols = cell_columns.get_or_init(row, () => [])
        if !cols.contains(col) {
          cols.push(col)
          cols.sort()
        }
      }
    }
  }
  for coord, cached in self.sparse_cache_edits {
    let (row, col) = coord
    if row < min_row || row > max_row {
      continue
    }
    let address : Address = { row, column: col, }
    let key = address.name()
    if cells.get(key) is Some(cell) {
      cells[key] = { ..cell, value: cached, }
    }
  }
}

///|
fn overlay_sparse_maps(
  edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
  caches : @sorted_map.SortedMap[(Int32, Int32), Value],
  range : Range,
  raw_cells : Map[(Int32, Int32), Cell],
) -> Map[(Int32, Int32), Cell] {
  let out : Map[(Int32, Int32), Cell] = Map([])
  for coord, cell in raw_cells {
    let (row, col) = coord
    if row >= range.top &&
      row <= range.bottom &&
      col >= range.left &&
      col <= range.right {
      out[coord] = cell
    }
  }
  for coord, edit in edits {
    let (row, col) = coord
    if row >= range.top &&
      row <= range.bottom &&
      col >= range.left &&
      col <= range.right {
      let addr : Address = { row, column: col, }
      match edit {
        Cleared(style~, ..) => out[coord] = make_cleared_cell(addr, style)
        Written(..) as written => out[coord] = make_sparse_cell(addr, written)
      }
    }
  }
  for coord, cached in caches {
    let (row, col) = coord
    if !edits.contains(coord) &&
      row >= range.top &&
      row <= range.bottom &&
      col >= range.left &&
      col <= range.right {
      if out.get(coord) is Some(cell) {
        out[coord] = { ..cell, value: cached, }
      }
    }
  }
  out
}

///|
fn overlay_sparse_rect(
  sheet : Sheet,
  range : Range,
  raw_cells : Map[(Int32, Int32), Cell],
) -> Map[(Int32, Int32), Cell] {
  overlay_sparse_maps(
    sheet.sparse_edits,
    sheet.sparse_cache_edits,
    range,
    raw_cells,
  )
}
