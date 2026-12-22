///|
priv struct ExtractedCellInfo {
  json : Json
  a1 : String
  row : Int32
  col : Int32
  display_value : String
  formula_text : String?
  is_missing : Bool
  is_cleared_unstyled : Bool
}

///|
fn value_to_scalar_json(value : Value) -> Json {
  match value {
    Blank => Json::null()
    Text(s) => Json::string(s)
    Number(n) => Json::number(n)
    Boolean(b) => Json::boolean(b)
    Error(e) => Json::string(e)
  }
}

///|
fn value_kind_name(value : Value) -> String {
  match value {
    Blank => "blank"
    Text(_) => "string"
    Number(_) => "number"
    Boolean(_) => "boolean"
    Error(_) => "error"
  }
}

///|
fn opt_i32_json(value : Int32?) -> Json {
  match value {
    Some(v) => Json(v)
    None => Json::null()
  }
}

///|
fn make_row_segment_json(
  row : Int32,
  segment_index : Int32,
  has_more : Bool,
  start_col : Int32,
  end_col : Int32,
  cells : Array[Json],
) -> Json {
  {
    "row": Json(row),
    "segmentIndex": Json(segment_index),
    "hasMore": Json(has_more),
    "startCol": Json(start_col),
    "endCol": Json(end_col),
    "cells": Json::array(cells),
  }
}

///|
fn Session::build_extracted_cell(
  self : Session,
  sheet : Sheet,
  sheet_index : Int32,
  row : Int32,
  col : Int32,
  raw_cell : Cell?,
  row_style : Int32?,
) -> ExtractedCellInfo raise @failure.Failure {
  let address : Address = { row, column: col, }
  let a1 = address.name()
  let coord = (row, col)
  let edit_opt = sheet.sparse_edits.get(coord)
  let is_missing = edit_opt is None && raw_cell is None
  let is_cleared_unstyled = match edit_opt {
    Some(Cleared(style~, ..)) => style <= 0
    _ => false
  }
  let formula = match edit_opt {
    Some(_) => None
    None => raw_cell.bind(c => c.formula)
  }
  let raw_value = match edit_opt {
    Some(Cleared(..)) => Blank
    Some(Written(value~, ..)) => value
    None => raw_cell.map(c => c.value).unwrap_or(Blank)
  }
  let resolved_style_id = match edit_opt {
    Some(e) => e.style()
    None =>
      match raw_cell {
        Some(c) => c.style
        None =>
          match row_style {
            Some(rs) => rs
            None =>
              sheet.row_styles
              .get(row)
              .unwrap_or(column_style(sheet.column_styles, col))
          }
      }
  }
  let style = self.styles.get(resolved_style_id).unwrap_or(default_style())
  let hide_formula = sheet.locked && style.formula_hidden && formula is Some(_)
  let calculated = match edit_opt {
    Some(_) => None
    None =>
      match self.calculation.bind(c => c.values.get((sheet_index, address))) {
        Some(v) => Some(v)
        None => sheet.sparse_cache_edits.get(coord)
      }
  }
  let effective_value = calculated.unwrap_or(raw_value)
  let style_only = !is_missing &&
    formula is None &&
    effective_value == Blank &&
    resolved_style_id > 0
  let value_kind = if is_missing {
    "missing"
  } else {
    value_kind_name(effective_value)
  }
  let value_json = if is_missing {
    Json::null()
  } else {
    value_to_scalar_json(effective_value)
  }
  let (cached_json, cache_status) = if is_missing {
    (Json::null(), "none")
  } else if formula is Some(_) {
    let status = if calculated is Some(_) {
      "calculated"
    } else if raw_value != Blank {
      "imported-cache"
    } else {
      "uncalculated"
    }
    (value_to_scalar_json(raw_value), status)
  } else {
    (Json::null(), "value")
  }
  let display_value = if is_missing {
    ""
  } else if formula is Some(src) && effective_value == Blank {
    if sheet.view.formulas && !hide_formula {
      "=" + src
    } else {
      "Not calculated"
    }
  } else {
    sheet.view.display(
      formula,
      effective_value,
      style.format,
      self.date1904,
      hidden=hide_formula,
    )
  }
  let error_json = match effective_value {
    Error(err) => Json::string(err)
    _ => Json::null()
  }
  let merge_master = match
    sheet.merges.iter().find_first(m => m.contains(address)) {
    Some(m) => Json::string(Address::{ row: m.top, column: m.left, }.name())
    None => Json::null()
  }
  let visible_formula = if hide_formula { None } else { formula }
  let json : Json = {
    "a1": Json(a1),
    "row": Json(row),
    "col": Json(col),
    "valueKind": Json(value_kind),
    "value": value_json,
    "formula": visible_formula.map(Json::string).unwrap_or(Json::null()),
    "cachedValue": cached_json,
    "cacheStatus": Json(cache_status),
    "displayValue": Json(display_value),
    "error": error_json,
    "mergeMaster": merge_master,
    "styleOnly": Json(style_only),
  }
  {
    json,
    a1,
    row,
    col,
    display_value,
    formula_text: visible_formula,
    is_missing,
    is_cleared_unstyled,
  }
}

///|
fn Session::read_block_rows_raw(
  self : Session,
  sheet_index : Int32,
  blk_idx : Int32,
  range : Range,
) -> SparseRectResult raise @failure.Failure {
  let blocks = self.row_blocks.unwrap()
  let blk = blocks.blocks[blk_idx]
  if blk.xml is None {
    self.pump_sparse_to(Some(blk.first_row))
  }
  let blocks = self.row_blocks.unwrap()
  let sheet = self.sheets[sheet_index]
  let blk = blocks.blocks[blk_idx]
  if blk.xml is Some(xml) {
    let prev_row = if blk_idx > 0 {
      blocks.blocks[blk_idx - 1].last_row
    } else {
      0
    }
    let result : SparseRectResult = {
      cells: Map([]),
      row_styles: Map([]),
      hidden_rows: Set([]),
      row_heights: Map([]),
      existing_rows: Set([]),
      work_units: 0,
    }
    ignore(
      scan_sparse_rect_rows(
        xml,
        range,
        prev_row,
        0,
        sheet.row_styles,
        sheet.column_styles,
        self.strings,
        self.styles.length(),
        result,
        131072,
        sml_prefixes=blocks.sml_prefixes,
        known_shared=blocks.scan_state.shared_anchors,
        collect_row_meta=true,
      ),
    )
    result
  } else {
    self.read_sparse_rect_raw(
      sheet_index,
      range,
      max_cells=131072,
      collect_row_meta=true,
      cache_tag=8,
    )
  }
}

///|
fn Session::collect_sparse_edit_rows(
  sheet : Sheet,
  top : Int32,
  bottom : Int32,
  left : Int32,
  right : Int32,
) -> (Array[Int32], Map[Int32, Array[Int32]]) {
  let row_cols : Map[Int32, Array[Int32]] = Map([])
  for coord, edit in sheet.sparse_edits {
    let (r, c) = coord
    if r >= top && r <= bottom && c >= left && c <= right {
      let skip = match edit {
        Cleared(style~, ..) => style <= 0
        _ => false
      }
      if !skip {
        row_cols.get_or_init(r, () => []).push(c)
      }
    }
  }
  let rows = row_cols.keys().to_array()
  rows.sort()
  for _, cols in row_cols {
    cols.sort()
  }
  (rows, row_cols)
}

///|
fn Session::for_each_sparse_row(
  self : Session,
  sheet_index : Int32,
  eff_top : Int32,
  eff_bottom : Int32,
  eff_left : Int32,
  eff_right : Int32,
  on_row : (Int32, Array[Int32], Map[(Int32, Int32), Cell]?, Int32?) -> Bool raise @failure.Failure,
) -> Unit raise @failure.Failure {
  let sheet = self.sheets[sheet_index]
  let (edit_rows, edit_cols_by_row) = Session::collect_sparse_edit_rows(
    sheet, eff_top, eff_bottom, eff_left, eff_right,
  )
  if self.is_sparse_sheet(sheet.id) {
    let blocks = self.row_blocks.unwrap()
    if !blocks.complete && blocks.max_row < eff_top {
      self.pump_sparse_to(Some(eff_top))
    }
    let mut edit_pos = 0
    let mut blk_idx = 0
    while blk_idx < blocks.blocks.length() &&
          blocks.blocks[blk_idx].last_row < eff_top {
      blk_idx += 1
    }
    let mut keep_going = true
    while keep_going {
      while blk_idx >= blocks.blocks.length() &&
            !blocks.complete &&
            blocks.max_row < eff_bottom {
        self.pump_sparse_to(Some((blocks.max_row + 256).min(eff_bottom)))
      }
      let next_er = edit_rows.get(edit_pos)
      let next_blk = if blk_idx < blocks.blocks.length() &&
        blocks.blocks[blk_idx].first_row <= eff_bottom {
        Some(blocks.blocks[blk_idx])
      } else {
        None
      }
      match (next_er, next_blk) {
        (Some(er), None) => {
          keep_going = on_row(
            er,
            edit_cols_by_row.get(er).unwrap_or([]),
            Some(Map([])),
            None,
          )
          edit_pos += 1
        }
        (Some(er), Some(blk)) if er < blk.first_row => {
          keep_going = on_row(
            er,
            edit_cols_by_row.get(er).unwrap_or([]),
            Some(Map([])),
            None,
          )
          edit_pos += 1
        }
        (_, Some(blk)) => {
          let sub_range : Range = {
            top: blk.first_row.max(eff_top),
            bottom: blk.last_row.min(eff_bottom),
            left: eff_left,
            right: eff_right,
          }
          let raw = self.read_block_rows_raw(sheet_index, blk_idx, sub_range)
          let cols_by_row : Map[Int32, Array[Int32]] = Map([])
          for coord, _ in raw.cells {
            cols_by_row.get_or_init(coord.0, () => []).push(coord.1)
          }
          while edit_pos < edit_rows.length() &&
                edit_rows[edit_pos] <= sub_range.bottom {
            let er = edit_rows[edit_pos]
            let rcols = cols_by_row.get_or_init(er, () => [])
            for c in edit_cols_by_row.get(er).unwrap_or([]) {
              if !rcols.contains(c) {
                rcols.push(c)
              }
            }
            edit_pos += 1
          }
          let rows_in_blk = cols_by_row.keys().to_array()
          rows_in_blk.sort()
          for r in rows_in_blk {
            let cols = cols_by_row[r]
            cols.sort()
            keep_going = on_row(r, cols, Some(raw.cells), raw.row_styles.get(r))
            if !keep_going {
              break
            }
          }
          blk_idx += 1
        }
        (None, None) => break
      }
    }
  } else {
    let cols_by_row : Map[Int32, Array[Int32]] = Map([])
    for row, cols in sheet.cell_columns {
      if row >= eff_top && row <= eff_bottom {
        let filtered = cols.filter(c => c >= eff_left && c <= eff_right)
        if !filtered.is_empty() {
          cols_by_row[row] = filtered
        }
      }
    }
    for er in edit_rows {
      let rcols = cols_by_row.get_or_init(er, () => [])
      for c in edit_cols_by_row.get(er).unwrap_or([]) {
        if !rcols.contains(c) {
          rcols.push(c)
        }
      }
    }
    let rows_sorted = cols_by_row.keys().to_array()
    rows_sorted.sort()
    for r in rows_sorted {
      let cols = cols_by_row[r]
      cols.sort()
      if !on_row(r, cols, None, sheet.row_styles.get(r)) {
        break
      }
    }
  }
}

///|
pub fn Session::extract_rows_batch(
  self : Session,
  sheet_id : String,
  range? : String,
  sparse~ : Bool = true,
  batch_size~ : Int32 = 256,
  start_row~ : Int32 = 1,
  start_col~ : Int32 = 1,
  max_bytes~ : Int32 = 1_048_576,
  allow_hidden~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check()
  guard batch_size >= 1 && batch_size <= 256 else {
    @failure.reject("invalid-operation", "batch_size must be between 1 and 256")
  }
  guard max_bytes >= 1 && max_bytes <= 1_048_576 else {
    @failure.reject(
      "invalid-operation", "max_bytes must be between 1 and 1048576",
    )
  }
  guard start_row >= 1 &&
    start_row <= WorksheetRows &&
    start_col >= 1 &&
    start_col <= WorksheetColumns else {
    @failure.reject("invalid-address", "Invalid start_row or start_col")
  }
  if !sparse && range is None {
    @failure.reject(
      "invalid-operation", "Dense extraction (sparse=false) requires an explicit bounded range",
    )
  }
  let parsed_range = range.map(Range::parse)
  let sheet_index = self.find_sheet_index_no_load(sheet_id)
  let initial_sheet = self.sheets[sheet_index]
  if initial_sheet.state != "visible" && !allow_hidden {
    @failure.reject(
      "hidden-target",
      "Worksheet is hidden; allowHidden is required",
      part=sheet_id,
    )
  }
  let eff_top = parsed_range.map(r => r.top).unwrap_or(1).max(start_row)
  let eff_bottom = parsed_range.map(r => r.bottom).unwrap_or(WorksheetRows)
  let eff_left = parsed_range.map(r => r.left).unwrap_or(1)
  let eff_right = parsed_range.map(r => r.right).unwrap_or(WorksheetColumns)
  if initial_sheet.is_chart() || eff_top > eff_bottom || start_col > eff_right {
    return {
      "sheetId": Json(sheet_id),
      "rows": Json::array([]),
      "nextRow": Json::null(),
      "nextCol": Json::null(),
      "done": Json(true),
      "truncated": Json(false),
      "endReason": Json("complete"),
      "revision": Json(self.revision),
    }
  }
  let is_sparse_sheet = self.is_sparse_sheet(sheet_id)
  if !is_sparse_sheet &&
    initial_sheet.deferred &&
    initial_sheet.cells.is_empty() {
    self.load_deferred_sheet(sheet_index)
  }
  let sheet = self.sheets[sheet_index]
  let rows_out : Array[Json] = []
  let mut used_bytes = (160).min(max_bytes / 2)
  let mut next_row : Int32? = None
  let mut next_col : Int32? = None
  let mut end_reason = "complete"
  let mut stopped = false
  let emit_row = fn(
    r : Int32,
    cols : Array[Int32],
    raw_map : Map[(Int32, Int32), Cell]?,
    row_style : Int32?,
  ) -> Bool raise @failure.Failure {
    if stopped {
      return false
    }
    let row_start_col = if r == start_row {
      start_col.max(eff_left)
    } else {
      eff_left
    }
    if rows_out.length() >= batch_size {
      next_row = Some(r)
      next_col = Some(row_start_col)
      end_reason = "batch-limit"
      stopped = true
      return false
    }
    let seg_cells : Array[Json] = []
    let mut seg_bytes = (84).min(max_bytes / 4)
    let mut seg_start_col = 0
    let mut seg_end_col = 0
    let seg_index = if row_start_col > eff_left { 1 } else { 0 }
    for col in cols {
      if col < row_start_col || col > eff_right {
        continue
      }
      let raw_cell = match raw_map {
        Some(m) => m.get((r, col))
        None => sheet.cells.get(Address::{ row: r, column: col, }.name())
      }
      let info = self.build_extracted_cell(
        sheet, sheet_index, r, col, raw_cell, row_style,
      )
      if sparse && (info.is_missing || info.is_cleared_unstyled) {
        continue
      }
      let cell_bytes = @utf8.encode(info.json.stringify()).length() +
        (if seg_cells.is_empty() { 0 } else { 1 })
      if used_bytes + seg_bytes + cell_bytes > max_bytes {
        if !rows_out.is_empty() {
          next_row = Some(r)
          next_col = Some(row_start_col)
          end_reason = "byte-budget"
          stopped = true
          return false
        }
        if !seg_cells.is_empty() {
          rows_out.push(
            make_row_segment_json(
              r, seg_index, true, seg_start_col, seg_end_col, seg_cells,
            ),
          )
          next_row = Some(r)
          next_col = Some(col)
          end_reason = "byte-budget"
          stopped = true
          return false
        }
        @failure.reject(
          "limit-exceeded",
          "Single cell exceeds max_bytes budget",
          part=sheet_id,
        )
      }
      if seg_start_col == 0 {
        seg_start_col = col
      }
      seg_end_col = col
      seg_bytes += cell_bytes
      seg_cells.push(info.json)
    }
    if !seg_cells.is_empty() {
      rows_out.push(
        make_row_segment_json(
          r, seg_index, false, seg_start_col, seg_end_col, seg_cells,
        ),
      )
      used_bytes += seg_bytes + 1
    }
    true
  }
  if sparse {
    self.for_each_sparse_row(
      sheet_index, eff_top, eff_bottom, eff_left, eff_right, emit_row,
    )
  } else if is_sparse_sheet {
    let blocks = self.row_blocks.unwrap()
    if !blocks.complete && blocks.max_row < eff_top {
      self.pump_sparse_to(Some(eff_top))
    }
    let mut blk_idx = 0
    while blk_idx < blocks.blocks.length() &&
          blocks.blocks[blk_idx].last_row < eff_top {
      blk_idx += 1
    }
    let dense_cols = Array::makei(eff_right - eff_left + 1, i => eff_left + i)
    let mut r = eff_top
    while r <= eff_bottom && !stopped {
      while blk_idx >= blocks.blocks.length() &&
            !blocks.complete &&
            blocks.max_row < r {
        self.pump_sparse_to(Some((blocks.max_row + 256).min(eff_bottom)))
      }
      if blk_idx < blocks.blocks.length() &&
        r >= blocks.blocks[blk_idx].first_row &&
        r <= blocks.blocks[blk_idx].last_row {
        let blk = blocks.blocks[blk_idx]
        let sub_range : Range = {
          top: blk.first_row.max(r),
          bottom: blk.last_row.min(eff_bottom),
          left: eff_left,
          right: eff_right,
        }
        let raw = self.read_block_rows_raw(sheet_index, blk_idx, sub_range)
        while r <= sub_range.bottom && !stopped {
          if emit_row(r, dense_cols, Some(raw.cells), raw.row_styles.get(r)) {
            r += 1
          }
        }
        blk_idx += 1
      } else {
        let gap_end = if blk_idx < blocks.blocks.length() {
          (blocks.blocks[blk_idx].first_row - 1).min(eff_bottom)
        } else {
          eff_bottom
        }
        while r <= gap_end && !stopped {
          if emit_row(r, dense_cols, Some(Map([])), None) {
            r += 1
          }
        }
      }
    }
  } else {
    let dense_cols = Array::makei(eff_right - eff_left + 1, i => eff_left + i)
    for r in eff_top..<=eff_bottom {
      if !emit_row(r, dense_cols, None, sheet.row_styles.get(r)) {
        break
      }
    }
  }
  {
    "sheetId": Json(sheet_id),
    "rows": Json::array(rows_out),
    "nextRow": opt_i32_json(next_row),
    "nextCol": opt_i32_json(next_col),
    "done": Json(next_row is None),
    "truncated": Json(false),
    "endReason": Json(end_reason),
    "revision": Json(self.revision),
  }
}

///|
pub fn Session::extract_blocks(
  self : Session,
  start_sheet_index~ : Int32 = 0,
  start_row~ : Int32 = 1,
  start_col~ : Int32 = 1,
  limit~ : Int32 = 64,
  max_bytes~ : Int32 = 1_048_576,
  allow_hidden~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check()
  guard start_sheet_index >= 0 else {
    @failure.reject("invalid-sheet", "start_sheet_index must be >= 0")
  }
  guard start_row >= 1 &&
    start_row <= WorksheetRows &&
    start_col >= 1 &&
    start_col <= WorksheetColumns else {
    @failure.reject("invalid-address", "Invalid start_row or start_col")
  }
  guard limit >= 1 && limit <= 1024 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 1024")
  }
  guard max_bytes >= 1 && max_bytes <= 1_048_576 else {
    @failure.reject(
      "invalid-operation", "max_bytes must be between 1 and 1048576",
    )
  }
  let blocks_out : Array[Json] = []
  let mut used_bytes = (160).min(max_bytes / 2)
  let mut next_sheet_idx : Int32? = None
  let mut next_row : Int32? = None
  let mut next_col : Int32? = None
  let mut end_reason = "complete"
  let mut s_idx = start_sheet_index
  while s_idx < self.sheets.length() {
    let sheet = self.sheets[s_idx]
    if (sheet.state != "visible" && !allow_hidden) || sheet.is_chart() {
      s_idx += 1
      continue
    }
    let mut cur_r = if s_idx == start_sheet_index { start_row } else { 1 }
    let mut cur_c = if s_idx == start_sheet_index { start_col } else { 1 }
    let mut sheet_done = false
    while !sheet_done {
      let rem_limit = (limit - blocks_out.length()).min(256)
      if rem_limit <= 0 {
        next_sheet_idx = Some(s_idx)
        next_row = Some(cur_r)
        next_col = Some(cur_c)
        end_reason = "batch-limit"
        break
      }
      let rem_bytes = max_bytes - used_bytes
      if rem_bytes < 128 && !blocks_out.is_empty() {
        next_sheet_idx = Some(s_idx)
        next_row = Some(cur_r)
        next_col = Some(cur_c)
        end_reason = "byte-budget"
        break
      }
      let batch = self.extract_rows_batch(
        sheet.id,
        sparse=true,
        batch_size=rem_limit,
        start_row=cur_r,
        start_col=cur_c,
        max_bytes=rem_bytes.max(1),
        allow_hidden~,
      )
      guard batch is Object(fields) else { break }
      let batch_rows = match fields.get("rows") {
        Some(Array(arr)) => arr
        _ => []
      }
      let mut budget_hit = false
      for row_obj in batch_rows {
        guard row_obj is Object(rf) else { continue }
        let row_num = match rf.get("row") {
          Some(Number(n, ..)) => n.to_int()
          _ => 1
        }
        let seg_idx = match rf.get("segmentIndex") {
          Some(Number(n, ..)) => n.to_int()
          _ => 0
        }
        let has_more = rf.get("hasMore") == Some(Json::boolean(true))
        let sc = match rf.get("startCol") {
          Some(Number(n, ..)) => n.to_int()
          _ => 1
        }
        let ec = match rf.get("endCol") {
          Some(Number(n, ..)) => n.to_int()
          _ => 1
        }
        let cells = match rf.get("cells") {
          Some(Array(cs)) => cs
          _ => []
        }
        let displays : Array[String] = []
        for c in cells {
          if c is Object(cf) &&
            cf.get("displayValue") is Some(String(dv)) &&
            !dv.is_empty() {
            displays.push(dv)
          }
        }
        let range_str = Range::{
          top: row_num,
          left: sc,
          bottom: row_num,
          right: ec,
        }.name()
        let block_json : Json = {
          "kind": Json("row"),
          "sheetId": Json(sheet.id),
          "sheetName": Json(sheet.name),
          "sheetIndex": Json(s_idx),
          "row": Json(row_num),
          "segmentIndex": Json(seg_idx),
          "hasMore": Json(has_more),
          "startCol": Json(sc),
          "endCol": Json(ec),
          "text": Json(displays.join("\t")),
          "cells": Json::array(cells),
          "location": {
            "format": Json("xlsx"),
            "sheetId": Json(sheet.id),
            "row": Json(row_num),
            "startCol": Json(sc),
            "endCol": Json(ec),
            "range": Json(range_str),
          },
        }
        let block_bytes = @utf8.encode(block_json.stringify()).length() + 1
        if used_bytes + block_bytes > max_bytes && !blocks_out.is_empty() {
          next_sheet_idx = Some(s_idx)
          next_row = Some(row_num)
          next_col = Some(sc)
          end_reason = "byte-budget"
          budget_hit = true
          break
        }
        used_bytes += block_bytes
        blocks_out.push(block_json)
      }
      if budget_hit {
        break
      }
      if fields.get("done") == Some(Json::boolean(true)) {
        sheet_done = true
      } else {
        let nr = match fields.get("nextRow") {
          Some(Number(n, ..)) => n.to_int()
          _ => cur_r + 1
        }
        let nc = match fields.get("nextCol") {
          Some(Number(n, ..)) => n.to_int()
          _ => 1
        }
        if blocks_out.length() >= limit {
          next_sheet_idx = Some(s_idx)
          next_row = Some(nr)
          next_col = Some(nc)
          end_reason = "batch-limit"
          break
        }
        cur_r = nr
        cur_c = nc
      }
    }
    if next_sheet_idx is Some(_) {
      break
    }
    s_idx += 1
  }
  {
    "blocks": Json::array(blocks_out),
    "nextSheetIndex": opt_i32_json(next_sheet_idx),
    "nextRow": opt_i32_json(next_row),
    "nextCol": opt_i32_json(next_col),
    "done": Json(next_sheet_idx is None),
    "truncated": Json(false),
    "endReason": Json(end_reason),
    "revision": Json(self.revision),
  }
}

///|
pub fn Session::search_structured(
  self : Session,
  query : String,
  match_case~ : Bool = false,
  limit~ : Int32 = 50,
  allow_hidden~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check()
  guard limit >= 1 && limit <= 1000 else {
    @failure.reject(
      "invalid-operation", "Search limit must be between 1 and 1000",
    )
  }
  let pattern = SearchPattern::new(
    query,
    FindOptions::new(
      matchCase=match_case,
      wholeCell=false,
      formulas=true,
      workbook=true,
    ),
  )
  let hits : Array[Json] = []
  let mut scanned = 0
  let mut truncated = false
  for s_idx in 0..<self.sheets.length() {
    if truncated {
      break
    }
    let initial_sheet = self.sheets[s_idx]
    if (initial_sheet.state != "visible" && !allow_hidden) ||
      initial_sheet.is_chart() {
      continue
    }
    if !self.is_sparse_sheet(initial_sheet.id) &&
      initial_sheet.deferred &&
      initial_sheet.cells.is_empty() {
      self.load_deferred_sheet(s_idx)
    }
    let sheet = self.sheets[s_idx]
    self.for_each_sparse_row(s_idx, 1, WorksheetRows, 1, WorksheetColumns, fn(
      r,
      cols,
      raw_map,
      rs,
    ) -> Bool raise @failure.Failure {
      for col in cols {
        let raw_cell = match raw_map {
          Some(m) => m.get((r, col))
          None => sheet.cells.get(Address::{ row: r, column: col, }.name())
        }
        let info = self.build_extracted_cell(sheet, s_idx, r, col, raw_cell, rs)
        if info.is_missing || info.is_cleared_unstyled {
          continue
        }
        let formula_text = info.formula_text.map(s => "=" + s)
        scanned += info.display_value.length() +
          formula_text.map(s => s.length()).unwrap_or(0)
        guard scanned <= 8388608 else {
          @failure.reject("limit-exceeded", "Search text budget exceeded")
        }
        let disp_matches = if info.display_value.is_empty() {
          []
        } else {
          pattern.matches(info.display_value, true)
        }
        let (matched_field, matched_text, span) = if disp_matches is [m, ..] {
          ("display", info.display_value, Some(m))
        } else if formula_text is Some(ft) {
          match pattern.matches(ft, true) {
            [m, ..] => ("formula", ft, Some(m))
            _ => ("", "", None)
          }
        } else {
          ("", "", None)
        }
        if span is Some((start, end)) {
          if hits.length() >= limit {
            truncated = true
            return false
          }
          let excerpt = String::from_array(
            matched_text.iter().take(80).to_array(),
          )
          hits.push({
            "sheetId": Json(sheet.id),
            "sheetName": Json(sheet.name),
            "sheetIndex": Json(s_idx),
            "a1": Json(info.a1),
            "row": Json(info.row),
            "col": Json(info.col),
            "hidden": Json(sheet.state != "visible"),
            "matchField": Json(matched_field),
            "matchStart": Json(start),
            "matchEnd": Json(end),
            "excerpt": Json(excerpt),
            "location": {
              "format": Json("xlsx"),
              "sheetId": Json(sheet.id),
              "a1": Json(info.a1),
              "row": Json(info.row),
              "col": Json(info.col),
              "matchStart": Json(start),
              "matchEnd": Json(end),
            },
          })
        }
      }
      !truncated
    })
  }
  {
    "hits": Json::array(hits),
    "truncated": Json(truncated),
    "endReason": Json(if truncated { "limit" } else { "complete" }),
    "revision": Json(self.revision),
  }
}
