///|
fn wrap_row_block_json(
  sheet_id : String,
  sheet_name : String,
  sheet_index : Int32,
  rf : Map[String, Json],
) -> (Json, Int32, Int32, Int32, Int32, Bool) raise @failure.Failure {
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
  let range_str = Range::{ top: row_num, left: sc, bottom: row_num, right: ec, }.name()
  let block_json : Json = {
    "kind": Json("row"),
    "sheetId": Json(sheet_id),
    "sheetName": Json(sheet_name),
    "sheetIndex": Json(sheet_index),
    "row": Json(row_num),
    "segmentIndex": Json(seg_idx),
    "hasMore": Json(has_more),
    "startCol": Json(sc),
    "endCol": Json(ec),
    "text": Json(displays.join("\t")),
    "cells": Json::array(cells),
    "location": {
      "format": Json("xlsx"),
      "sheetId": Json(sheet_id),
      "row": Json(row_num),
      "startCol": Json(sc),
      "endCol": Json(ec),
      "range": Json(range_str),
    },
  }
  (block_json, row_num, seg_idx, sc, ec, has_more)
}

///|
fn json_cell_col(cell : Json, fallback : Int32) -> Int32 {
  match cell {
    Object(cf) =>
      match cf.get("col") {
        Some(Number(n, ..)) => n.to_int()
        _ => fallback
      }
    _ => fallback
  }
}

///|
fn opt_json_int(fields : Map[String, Json], key : String) -> Int32? {
  match fields.get(key) {
    Some(Number(n, ..)) => Some(n.to_int())
    _ => None
  }
}

///|
/// A-06: Trim the wrapped row segment's cell array directly from the right to
/// find the largest non-empty prefix whose final serialized block fits max_bytes.
fn trim_row_block_to_fit(
  sheet_id : String,
  sheet_name : String,
  s_idx : Int32,
  rf : Map[String, Json],
  orig_done : Bool,
  orig_nr : Int32?,
  orig_nc : Int32?,
  orig_ns : Int32?,
  used_bytes : Int32,
  max_bytes : Int32,
) -> (Json, Int32, Bool, Int32?, Int32?, Int32?) raise @failure.Failure {
  let row_num = match rf.get("row") {
    Some(Number(n, ..)) => n.to_int()
    _ => 1
  }
  let seg_idx = match rf.get("segmentIndex") {
    Some(Number(n, ..)) => n.to_int()
    _ => 0
  }
  let orig_has_more = rf.get("hasMore") == Some(Json::boolean(true))
  let orig_sc = match rf.get("startCol") {
    Some(Number(n, ..)) => n.to_int()
    _ => 1
  }
  let orig_ec = match rf.get("endCol") {
    Some(Number(n, ..)) => n.to_int()
    _ => orig_sc
  }
  let cells = match rf.get("cells") {
    Some(Array(cs)) => cs
    _ => []
  }
  guard !cells.is_empty() else {
    @failure.reject(
      "limit-exceeded",
      "Single structured row block exceeds max_bytes budget",
      part=sheet_id,
    )
  }
  let build_prefix = fn(k : Int32) -> (Json, Int32) raise @failure.Failure {
    let trimmed = cells[:k].to_owned()
    let sc = json_cell_col(trimmed[0], orig_sc)
    let ec = json_cell_col(trimmed[k - 1], orig_ec)
    let trimmed_rf : Map[String, Json] = {
      "row": Json(row_num),
      "segmentIndex": Json(seg_idx),
      "hasMore": Json(k < cells.length() || orig_has_more),
      "startCol": Json(sc),
      "endCol": Json(ec),
      "cells": Json::array(trimmed),
    }
    let (block_json, _, _, _, _, _) = wrap_row_block_json(
      sheet_id, sheet_name, s_idx, trimmed_rf,
    )
    (block_json, utf8_json_len(block_json))
  }
  let (first_json, first_bytes) = build_prefix(1)
  guard used_bytes + first_bytes <= max_bytes else {
    @failure.reject(
      "limit-exceeded",
      "Single structured row block exceeds max_bytes budget",
      part=sheet_id,
    )
  }
  let mut best_k = 1
  let mut best_json = first_json
  let mut best_bytes = first_bytes
  let mut lo = 2
  let mut hi = cells.length() - 1
  while lo <= hi {
    let mid = lo + (hi - lo) / 2
    let (cand_json, cand_bytes) = build_prefix(mid)
    if used_bytes + cand_bytes <= max_bytes {
      best_k = mid
      best_json = cand_json
      best_bytes = cand_bytes
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  if best_k < cells.length() {
    let next_col = json_cell_col(cells[best_k], orig_ec + 1)
    return (
      best_json,
      best_bytes,
      false,
      Some(row_num),
      Some(next_col),
      Some(seg_idx + 1),
    )
  }
  (best_json, best_bytes, orig_done, orig_nr, orig_nc, orig_ns)
}

///|
pub fn Session::extract_blocks(
  self : Session,
  start_sheet_index~ : Int32 = 0,
  start_row~ : Int32 = 1,
  start_col~ : Int32 = 1,
  start_segment_index? : Int32,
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
  if start_segment_index is Some(seg) {
    guard seg >= 0 else {
      @failure.reject(
        "invalid-operation", "start_segment_index must be non-negative",
      )
    }
  }
  guard limit >= 1 && limit <= 1024 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 1024")
  }
  guard max_bytes >= 1 && max_bytes <= 1_048_576 else {
    @failure.reject(
      "invalid-operation", "max_bytes must be between 1 and 1048576",
    )
  }
  let env_reserve = utf8_json_len({
    "blocks": Json::array([]),
    "nextSheetIndex": Json(WorksheetCount),
    "nextRow": Json(WorksheetRows),
    "nextCol": Json(WorksheetColumns),
    "nextSegmentIndex": Json(WorksheetColumns),
    "done": Json(false),
    "truncated": Json(false),
    "endReason": Json("byte-budget"),
    "mergesComplete": Json(false),
    "revision": Json(self.revision),
  })
  guard env_reserve < max_bytes else {
    @failure.reject(
      "limit-exceeded", "max_bytes is smaller than response envelope",
    )
  }
  let blocks_out : Array[Json] = []
  let mut used_bytes = env_reserve
  let mut next_sheet_idx : Int32? = None
  let mut next_row : Int32? = None
  let mut next_col : Int32? = None
  let mut next_segment_index : Int32? = None
  let mut end_reason = "complete"
  let mut merges_complete = true
  let mut s_idx = start_sheet_index
  while s_idx < self.sheets.length() {
    let sheet = self.sheets[s_idx]
    if (sheet.state != "visible" && !allow_hidden) || sheet.is_chart() {
      s_idx += 1
      continue
    }
    let mut cur_r = if s_idx == start_sheet_index { start_row } else { 1 }
    let mut cur_c = if s_idx == start_sheet_index { start_col } else { 1 }
    let mut cur_seg = if s_idx == start_sheet_index {
      match start_segment_index {
        Some(seg) => seg
        None => if cur_c > 1 { 1 } else { 0 }
      }
    } else {
      0
    }
    let mut sheet_done = false
    while !sheet_done {
      let rem_limit = (limit - blocks_out.length()).min(256)
      if rem_limit <= 0 {
        next_sheet_idx = Some(s_idx)
        next_row = Some(cur_r)
        next_col = Some(cur_c)
        next_segment_index = Some(cur_seg)
        end_reason = "batch-limit"
        break
      }
      let rem_bytes = max_bytes - used_bytes
      if rem_bytes <= 0 {
        next_sheet_idx = Some(s_idx)
        next_row = Some(cur_r)
        next_col = Some(cur_c)
        next_segment_index = Some(cur_seg)
        end_reason = "byte-budget"
        break
      }
      let batch_res : Result[Json, @failure.Failure] = Ok(
        self.extract_rows_batch(
          sheet.id,
          sparse=true,
          batch_size=rem_limit,
          start_row=cur_r,
          start_col=cur_c,
          start_segment_index=cur_seg,
          max_bytes=rem_bytes,
          allow_hidden~,
        ),
      ) catch {
        err => Err(err)
      }
      let batch = match batch_res {
        Ok(val) => val
        Err(@failure.Failure(code="limit-exceeded", ..)) => {
          if !blocks_out.is_empty() {
            // A-06: Row simply belongs in the next batch, not a fatal error.
            next_sheet_idx = Some(s_idx)
            next_row = Some(cur_r)
            next_col = Some(cur_c)
            next_segment_index = Some(cur_seg)
            end_reason = "byte-budget"
            break
          }
          @failure.reject(
            "limit-exceeded",
            "Single structured row block exceeds max_bytes budget",
            part=sheet.id,
          )
        }
        Err(err) => raise err
      }
      guard batch is Object(fields) else { break }
      if fields.get("mergesComplete") == Some(Json::boolean(false)) {
        merges_complete = false
      }
      let batch_rows = match fields.get("rows") {
        Some(Array(arr)) => arr
        _ => []
      }
      let mut budget_hit = false
      for row_obj in batch_rows {
        guard row_obj is Object(rf) else { continue }
        let sheet_now = self.sheets[s_idx]
        let (block_json, row_num, seg_idx, sc, _, _) = wrap_row_block_json(
          sheet_now.id,
          sheet_now.name,
          s_idx,
          rf,
        )
        let comma = if blocks_out.is_empty() { 0 } else { 1 }
        let block_bytes = utf8_json_len(block_json) + comma
        if used_bytes + block_bytes > max_bytes {
          if !blocks_out.is_empty() {
            next_sheet_idx = Some(s_idx)
            next_row = Some(row_num)
            next_col = Some(sc)
            next_segment_index = Some(seg_idx)
            end_reason = "byte-budget"
            budget_hit = true
            break
          }
          let (fit_json, fit_bytes, fit_done, nr, nc, ns) = trim_row_block_to_fit(
            sheet_now.id,
            sheet_now.name,
            s_idx,
            rf,
            fields.get("done") == Some(Json::boolean(true)),
            opt_json_int(fields, "nextRow"),
            opt_json_int(fields, "nextCol"),
            opt_json_int(fields, "nextSegmentIndex"),
            used_bytes,
            max_bytes,
          )
          used_bytes += fit_bytes
          blocks_out.push(fit_json)
          if fit_done {
            sheet_done = true
          } else {
            next_sheet_idx = Some(s_idx)
            next_row = Some(nr.unwrap_or(row_num + 1))
            next_col = Some(nc.unwrap_or(1))
            next_segment_index = Some(ns.unwrap_or(0))
            end_reason = "byte-budget"
          }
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
        let ns = match fields.get("nextSegmentIndex") {
          Some(Number(n, ..)) => n.to_int()
          _ => 0
        }
        if blocks_out.length() >= limit {
          next_sheet_idx = Some(s_idx)
          next_row = Some(nr)
          next_col = Some(nc)
          next_segment_index = Some(ns)
          end_reason = "batch-limit"
          break
        }
        cur_r = nr
        cur_c = nc
        cur_seg = ns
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
    "nextSegmentIndex": opt_i32_json(next_segment_index),
    "done": Json(next_sheet_idx is None),
    "truncated": Json(false),
    "endReason": Json(end_reason),
    "mergesComplete": Json(merges_complete),
    "revision": Json(self.revision),
  }
}

///|
fn xlsx_centered_excerpt(text : String, start : Int32, end : Int32) -> String {
  let boundaries = @layout.grapheme_boundaries(text)
  let raw_start = (start - 24).max(0)
  let raw_end = (end + 48).min(start + 120).min(text.length())
  let mut safe_start = 0
  for b in boundaries {
    if b <= raw_start {
      safe_start = b
    } else {
      break
    }
  }
  let mut safe_end = text.length()
  for b in boundaries {
    if b >= raw_end {
      safe_end = b
      break
    }
  }
  text[safe_start:safe_end].to_owned()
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
    } else if self.is_sparse_sheet(initial_sheet.id) {
      self.ensure_sparse_meta_loaded(s_idx)
    }
    self.for_each_sparse_row(s_idx, 1, WorksheetRows, 1, WorksheetColumns, fn(
      r,
      cols,
      raw_map,
      rs,
    ) -> Bool raise @failure.Failure {
      let sheet = self.sheets[s_idx]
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
        // A-18: Find all matches within each cell, not only the first match,
        // and keep matches strictly on extended grapheme cluster boundaries.
        let disp_matches = if info.display_value.is_empty() {
          []
        } else {
          pattern.matches(info.display_value, false, grapheme_aligned=true)
        }
        let (matched_field, matched_text, matches) = if !disp_matches.is_empty() {
          ("display", info.display_value, disp_matches)
        } else if formula_text is Some(ft) {
          let fm = pattern.matches(ft, false, grapheme_aligned=true)
          if !fm.is_empty() {
            ("formula", ft, fm)
          } else {
            ("", "", [])
          }
        } else {
          ("", "", [])
        }
        for (start, end) in matches {
          if hits.length() >= limit {
            truncated = true
            return false
          }
          let excerpt = xlsx_centered_excerpt(matched_text, start, end)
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
