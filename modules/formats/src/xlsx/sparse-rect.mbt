///|
fn edited_rows_in_range(
  edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
  range : Range,
) -> Set[Int32]? {
  let rows : Set[Int32] = Set([])
  for coord, _ in edits {
    if coord.0 >= range.top &&
      coord.0 <= range.bottom &&
      coord.1 >= range.left &&
      coord.1 <= range.right {
      rows.insert(coord.0)
    }
  }
  if rows.is_empty() {
    None
  } else {
    Some(rows)
  }
}

///|
fn edited_rows_in_areas(
  edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
  areas : Array[Range],
) -> Set[Int32]? {
  let rows : Set[Int32] = Set([])
  for coord, _ in edits {
    for area in areas {
      if coord.0 >= area.top &&
        coord.0 <= area.bottom &&
        coord.1 >= area.left &&
        coord.1 <= area.right {
        rows.insert(coord.0)
        break
      }
    }
  }
  if rows.is_empty() {
    None
  } else {
    Some(rows)
  }
}

///|
fn scan_sparse_rect_rows(
  data : Bytes,
  range : Range,
  prev_row_init : Int32,
  sheet_depth_init : Int32,
  row_styles : Map[Int32, Int32],
  column_styles : Array[(Int32, Int32, Int32)],
  strings : Array[(String, Bool)],
  style_count : Int32,
  result : SparseRectResult,
  max_cells : Int32,
  sml_prefixes~ : Set[String] = Set([]),
  known_shared~ : Map[Int32, (Address, Range, String)] = Map([]),
  wanted_coords~ : Set[(Int32, Int32)]? = None,
  collect_row_heights~ : Bool = false,
  collect_row_meta~ : Bool = false,
  extra_meta_rows~ : Set[Int32]? = None,
  default_row_height~ : Double = 15.0,
  zero_height~ : Bool = false,
  work~ : FormulaWork? = None,
) -> (Int32, Int32, Int32, Bool) raise @failure.Failure {
  let mut cursor = 0
  let mut prev_row = prev_row_init
  let mut sheet_depth = sheet_depth_init
  let is_single_cell = range.top == range.bottom && range.left == range.right
  while cursor < data.length() {
    guard find_from(data, b"<", cursor) is Some(lt) else {
      return (data.length(), prev_row, sheet_depth, false)
    }
    guard complete_markup_end(data, lt) is Some(tag_close) else {
      return (lt, prev_row, sheet_depth, false)
    }
    if starts_with(data, lt, b"<!--") ||
      starts_with(data, lt, b"<?") ||
      starts_with(data, lt, b"<![CDATA[") {
      cursor = tag_close
      continue
    }
    if starts_with(data, lt, b"</") {
      if sheet_depth == 0 && is_sheet_data_end(data, lt) {
        return (tag_close, prev_row, sheet_depth, true)
      }
      if sheet_depth > 0 {
        sheet_depth -= 1
      }
      cursor = tag_close
      continue
    }
    if sheet_depth == 0 &&
      is_row_start(data, lt) &&
      (sml_prefixes.is_empty() || is_sml_tag(data, lt, tag_close, sml_prefixes)) {
      guard row_element_end(data, lt) is Some(re) else {
        return (lt, prev_row, sheet_depth, false)
      }
      let row_num = parse_row_number(data, lt, prev_row)
      prev_row = row_num
      if row_num > range.bottom {
        return (re, prev_row, sheet_depth, true)
      }
      if row_num >= range.top {
        if collect_row_meta {
          result.existing_rows.insert(row_num)
        }
        if work is Some(w) {
          w.spend()
          result.work_units += 1
        }
        let row_bytes = data[lt:re].to_owned()
        if tag_end(row_bytes, 0) is Some(open_end) {
          let mut row_is_hidden = false
          let mut row_ht : Double? = None
          for (an, av, _) in scan_tag_attributes(row_bytes, 1, open_end) {
            if an == "hidden" && (av == "1" || av == "true") {
              row_is_hidden = true
            } else if collect_row_heights && an == "ht" {
              row_ht = Some(dimension(av, 409.5))
            }
          }
          if collect_row_heights {
            if row_is_hidden {
              result.row_heights[row_num] = 0.0
            } else if row_ht is Some(h) {
              result.row_heights[row_num] = h
            } else if zero_height {
              result.row_heights[row_num] = default_row_height
            }
          }
          let row_style = match
            parse_row_style(row_bytes, open_end, style_count) {
            Some(s) => Some(s)
            None => row_styles.get(row_num)
          }
          let mut row_had_cell = false
          let row_scope = scope_sml_prefixes(
            row_bytes, 1, open_end, sml_prefixes,
          )
          let mut rc = open_end
          let mut prev_col = 0
          let mut depth = 0
          while rc < row_bytes.length() {
            guard find_from(row_bytes, b"<", rc) is Some(clt) else { break }
            guard complete_markup_end(row_bytes, clt) is Some(ctag_end) else {
              break
            }
            if starts_with(row_bytes, clt, b"<!--") ||
              starts_with(row_bytes, clt, b"<?") ||
              starts_with(row_bytes, clt, b"<![CDATA[") {
              rc = ctag_end
              continue
            }
            if starts_with(row_bytes, clt, b"</") {
              if depth == 0 {
                break
              }
              depth -= 1
              rc = ctag_end
              continue
            }
            if depth == 0 && is_cell_start(row_bytes, clt) {
              if !row_scope.is_empty() &&
                !is_sml_tag(row_bytes, clt, ctag_end, row_scope) {
                if !(ctag_end >= 2 && row_bytes[ctag_end - 2] == b'/') {
                  depth += 1
                }
                rc = ctag_end
                continue
              }
              guard cell_element_end(row_bytes, clt) is Some(ce) else { break }
              let raw_cell = row_bytes[clt:ce].to_owned()
              let col = parse_cell_column(raw_cell, prev_col)
              prev_col = col
              if work is Some(w) {
                w.spend()
                result.work_units += 1
              }
              if col >= range.left && col <= range.right {
                let coord = (row_num, col)
                if wanted_coords is Some(wanted) && !wanted.contains(coord) {
                  rc = ce
                  continue
                }
                guard result.cells.contains(coord) ||
                  result.cells.length() < max_cells else {
                  @failure.reject(
                    "limit-exceeded", "Query exceeds cell budget; request a smaller rectangle",
                  )
                }
                let cell = parse_sparse_cell(
                  raw_cell,
                  row_num,
                  col,
                  row_style,
                  column_styles,
                  strings,
                  style_count,
                  sml_prefixes=row_scope,
                  known_shared~,
                )
                result.cells[coord] = cell
                row_had_cell = true
              }
              rc = ce
              continue
            }
            if !(ctag_end >= 2 && row_bytes[ctag_end - 2] == b'/') {
              depth += 1
            }
            rc = ctag_end
          }
          let need_row_meta = collect_row_meta ||
            row_had_cell ||
            (extra_meta_rows is Some(rows) && rows.contains(row_num))
          if (need_row_meta || is_single_cell) && row_style is Some(s) {
            result.row_styles[row_num] = s
          }
          if row_is_hidden && need_row_meta {
            result.hidden_rows.insert(row_num)
          }
        }
      }
      cursor = re
      continue
    }
    if !(tag_close >= 2 && data[tag_close - 2] == b'/') {
      sheet_depth += 1
    }
    cursor = tag_close
  }
  (data.length(), prev_row, sheet_depth, false)
}

///|
fn Session::read_sparse_rect_raw(
  self : Session,
  sheet_index : Int32,
  range : Range,
  max_cells~ : Int32 = 4096,
  wanted_coords~ : Set[(Int32, Int32)]? = None,
  collect_row_heights~ : Bool = false,
  collect_row_meta~ : Bool = false,
  extra_meta_rows~ : Set[Int32]? = None,
  default_row_height~ : Double = 15.0,
  zero_height~ : Bool = false,
  work~ : FormulaWork? = None,
  cache_tag~ : Int32 = 0,
) -> SparseRectResult raise @failure.Failure {
  let sheet = self.sheets[sheet_index]
  guard self.row_blocks is Some(blocks) && blocks.part == sheet.id else {
    let cells : Map[(Int32, Int32), Cell] = Map([])
    for cell in sheet.cells.values() {
      if range.contains(cell.address) {
        cells[(cell.address.row, cell.address.column)] = cell
      }
    }
    return {
      cells,
      row_styles: sheet.row_styles.copy(),
      hidden_rows: Set([]),
      row_heights: Map([]),
      existing_rows: Set([]),
      work_units: 0,
    }
  }
  if !blocks.complete && blocks.max_row < range.bottom {
    self.pump_rows(Some(range.bottom))
  }
  let sheet = self.sheets[sheet_index]
  let style_count = self.styles.length()
  let state = match blocks.rect_scan {
    Some(existing) if existing.range == range &&
      existing.max_cells == max_cells &&
      existing.cache_tag == cache_tag &&
      existing.wanted_coords == wanted_coords &&
      existing.collect_row_heights == collect_row_heights &&
      existing.collect_row_meta == collect_row_meta &&
      existing.extra_meta_rows == extra_meta_rows &&
      existing.revision == self.revision &&
      existing.window_version == blocks.window_version => {
      if work is Some(w) && existing.result.work_units > 0 {
        w.spend(amount=existing.result.work_units)
      }
      existing
    }
    _ => {
      let fresh : SparseRectScanState = {
        range,
        max_cells,
        cache_tag,
        wanted_coords,
        collect_row_heights,
        collect_row_meta,
        extra_meta_rows,
        revision: self.revision,
        window_version: blocks.window_version,
        next_idx: 0,
        active_stream: None,
        run_start_offset: 0L,
        run_end_offset: 0L,
        run_end_idx: 0,
        carry: b"",
        prev_row: 0,
        sheet_depth: 0,
        result: {
          cells: Map([]),
          row_styles: Map([]),
          hidden_rows: Set([]),
          row_heights: Map([]),
          existing_rows: Set([]),
          work_units: 0,
        },
      }
      blocks.rect_scan = Some(fresh)
      fresh
    }
  }
  try {
    while state.next_idx < blocks.blocks.length() {
      if state.active_stream is Some(stream) {
        let mut stop = false
        while !stop {
          let chunk_start = stream.decoded_offset()
          let (chunk, done) = stream.pull()
          if chunk.length() > 0 && work is Some(w) {
            let chunk_cost = 1 + chunk.length() / 4096
            w.spend(amount=chunk_cost)
            state.result.work_units += chunk_cost
          }
          if chunk.length() > 0 &&
            chunk_start < state.run_end_offset &&
            chunk_start + chunk.length().to_int64() > state.run_start_offset {
            let skip = if chunk_start < state.run_start_offset {
              (state.run_start_offset - chunk_start).to_int()
            } else {
              0
            }
            let take_end = (state.run_end_offset - chunk_start)
              .to_int()
              .min(chunk.length())
            if take_end > skip {
              let slice = if skip == 0 && take_end == chunk.length() {
                chunk
              } else {
                chunk[skip:take_end].to_owned()
              }
              state.carry = state.carry + slice
              let (consumed, next_row, next_depth, stopped) = scan_sparse_rect_rows(
                state.carry,
                range,
                state.prev_row,
                state.sheet_depth,
                sheet.row_styles,
                sheet.column_styles,
                self.strings,
                style_count,
                state.result,
                max_cells,
                sml_prefixes=blocks.sml_prefixes,
                known_shared=blocks.scan_state.shared_anchors,
                wanted_coords~,
                collect_row_heights~,
                collect_row_meta~,
                extra_meta_rows~,
                default_row_height~,
                zero_height~,
                work~,
              )
              state.prev_row = next_row
              state.sheet_depth = next_depth
              stop = stopped
              state.carry = if consumed >= state.carry.length() {
                b""
              } else {
                state.carry[consumed:].to_owned()
              }
            }
          }
          if done || stream.decoded_offset() >= state.run_end_offset {
            break
          }
        }
        state.active_stream = None
        state.carry = b""
        state.sheet_depth = 0
        state.next_idx = state.run_end_idx + 1
        continue
      }
      let idx = state.next_idx
      let blk = blocks.blocks[idx]
      if blk.last_row < range.top {
        state.next_idx = idx + 1
        continue
      }
      if blk.first_row > range.bottom {
        break
      }
      if blk.xml is Some(xml) {
        if xml.length() > 0 && work is Some(w) {
          let blk_cost = 1 + xml.length() / 4096
          w.spend(amount=blk_cost)
          state.result.work_units += blk_cost
        }
        let prev_row = if idx > 0 { blocks.blocks[idx - 1].last_row } else { 0 }
        ignore(
          scan_sparse_rect_rows(
            xml,
            range,
            prev_row,
            0,
            sheet.row_styles,
            sheet.column_styles,
            self.strings,
            style_count,
            state.result,
            max_cells,
            sml_prefixes=blocks.sml_prefixes,
            known_shared=blocks.scan_state.shared_anchors,
            wanted_coords~,
            collect_row_heights~,
            collect_row_meta~,
            extra_meta_rows~,
            default_row_height~,
            zero_height~,
            work~,
          ),
        )
        state.next_idx = idx + 1
        continue
      }
      let run_start = idx
      let mut run_end = idx
      while run_end + 1 < blocks.blocks.length() &&
            blocks.blocks[run_end + 1].xml is None &&
            blocks.blocks[run_end + 1].first_row <= range.bottom {
        run_end += 1
      }
      let start_offset = blocks.blocks[run_start].start_offset
      let end_offset = blocks.blocks[run_end].end_offset
      let stream = if blocks.is_stored {
        @archive.record_stream_io(recovery_hit=true)
        self.opc.open_entry_stream_at_offset(blocks.part, start_offset)
      } else if blocks.checkpoint_before(start_offset) is Some(point) {
        @archive.record_stream_io(recovery_hit=true)
        self.opc.open_entry_stream_at_point(blocks.part, point)
      } else {
        self.opc.open_entry_stream(blocks.part)
      }
      state.active_stream = Some(stream)
      state.run_start_offset = start_offset
      state.run_end_offset = end_offset
      state.run_end_idx = run_end
      state.carry = b""
      state.sheet_depth = 0
      state.prev_row = if run_start > 0 {
        blocks.blocks[run_start - 1].last_row
      } else {
        0
      }
    }
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => {
      blocks.record_metrics()
      raise err
    }
    err => {
      blocks.rect_scan = None
      raise err
    }
  }
  blocks.rect_scan = None
  state.result
}

///|
fn Session::read_sparse_rect(
  self : Session,
  sheet_index : Int32,
  range : Range,
  max_cells~ : Int32 = 4096,
) -> (Map[(Int32, Int32), Cell], Map[Int32, Int32], Set[Int32]) raise @failure.Failure {
  let extra_meta_rows = edited_rows_in_range(
    self.sheets[sheet_index].sparse_edits,
    range,
  )
  let raw = self.read_sparse_rect_raw(
    sheet_index,
    range,
    max_cells~,
    extra_meta_rows~,
    cache_tag=1,
  )
  let overlaid = overlay_sparse_rect(self.sheets[sheet_index], range, raw.cells)
  guard overlaid.length() <= max_cells else {
    @failure.reject(
      "limit-exceeded", "Query exceeds cell budget; request a smaller rectangle",
    )
  }
  (overlaid, raw.row_styles, raw.hidden_rows)
}
