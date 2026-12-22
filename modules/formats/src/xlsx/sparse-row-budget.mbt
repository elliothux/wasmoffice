///|
priv struct SparseRowBudgetScanState {
  sorted_rows : Array[Int32]
  mut row_pos : Int32
  mut next_block_idx : Int32
  mut active_stream : @archive.EntryStream?
  mut run_start_offset : Int64
  mut run_end_offset : Int64
  mut run_end_idx : Int32
  mut carry : Bytes
  mut prev_row : Int32
  mut sheet_depth : Int32
}

///|
fn row_cache_xml_bytes(
  cached : Value,
  prefix : String,
) -> Int64 raise @failure.Failure {
  match cached {
    Blank => 0L
    Number(v) =>
      @utf8.encode("<\{prefix}v>\{v}</\{prefix}v>").length().to_int64()
    Boolean(_) => @utf8.encode("<\{prefix}v>1</\{prefix}v>").length().to_int64()
    Text(text) =>
      @utf8.encode("<\{prefix}v>\{encode_text(text)}</\{prefix}v>")
      .length()
      .to_int64()
    Error(err) =>
      @utf8.encode("<\{prefix}v>\{@xml.escape_text(err)}</\{prefix}v>")
      .length()
      .to_int64()
  }
}

///|
fn sparse_edit_write_cell(
  row : Int32,
  col : Int32,
  edit : SparseCellEdit,
) -> MergedWriteCell raise @failure.Failure {
  let address = Address::{ row, column: col, }.name()
  match edit {
    Cleared(style~, ..) =>
      {
        row,
        column: col,
        address,
        kind: ReplaceValue(Blank, if style > 0 { Some(style) } else { None }),
      }
    Written(value~, style~, ..) =>
      {
        row,
        column: col,
        address,
        kind: ReplaceValue(value, if style > 0 { Some(style) } else { None }),
      }
  }
}

///|
fn exact_merged_row_bytes(
  row_bytes : Bytes,
  row : Int32,
  edits : Map[Int32, SparseCellEdit],
  caches : Map[Int32, Value],
  prefix : String,
  sml_prefixes : Set[String],
) -> Int64 raise @failure.Failure {
  guard tag_end(row_bytes, 0) is Some(open_end) else {
    return row_bytes.length().to_int64()
  }
  let mut merged_len = row_bytes.length().to_int64()
  let self_closing = open_end >= 2 && row_bytes[open_end - 2] == b'/'
  let row_scope = scope_sml_prefixes(row_bytes, 1, open_end, sml_prefixes)
  let cell_prefix = resolve_row_cell_prefix(
    row_scope,
    tag_token(row_bytes, 0),
    prefix,
  )
  let seen_edits : Set[Int32] = Set([])
  let seen_caches : Set[Int32] = Set([])
  if !self_closing {
    let mut rc = open_end
    let mut prev_col = 0
    let mut depth = 0
    while rc < row_bytes.length() {
      guard find_from(row_bytes, b"<", rc) is Some(clt) else { break }
      guard complete_markup_end(row_bytes, clt) is Some(ctag_end) else { break }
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
        let col = parse_cell_column(row_bytes[clt:ce].to_owned(), prev_col)
        prev_col = col
        if edits.get(col) is Some(edit) {
          seen_edits.insert(col)
          let mcell = sparse_edit_write_cell(row, col, edit)
          let next_len = rewritten_cell_length(
            row_bytes,
            clt,
            ce,
            mcell,
            cell_prefix,
            sml_prefixes=row_scope,
          )
          merged_len += next_len - (ce - clt).to_int64()
        } else if caches.get(col) is Some(cached) {
          seen_caches.insert(col)
          let mcell : MergedWriteCell = {
            row,
            column: col,
            address: Address::{ row, column: col, }.name(),
            kind: UpdateFormulaCache(cached),
          }
          let next_len = rewritten_cell_length(
            row_bytes,
            clt,
            ce,
            mcell,
            cell_prefix,
            sml_prefixes=row_scope,
          )
          merged_len += next_len - (ce - clt).to_int64()
        }
        rc = ce
        continue
      }
      if !(ctag_end >= 2 && row_bytes[ctag_end - 2] == b'/') {
        depth += 1
      }
      rc = ctag_end
    }
  } else if !edits.is_empty() || !caches.is_empty() {
    merged_len += (2 + @utf8.encode(tag_token(row_bytes, 0)).length()).to_int64()
  }
  for col, edit in edits {
    if !seen_edits.contains(col) {
      let mcell = sparse_edit_write_cell(row, col, edit)
      if !(mcell.kind is ReplaceValue(Blank, None)) {
        merged_len += @utf8.encode(format_new_cell(mcell, cell_prefix))
          .length()
          .to_int64()
      }
    }
  }
  for col, cached in caches {
    if !seen_caches.contains(col) && !edits.contains(col) {
      let mcell : MergedWriteCell = {
        row,
        column: col,
        address: Address::{ row, column: col, }.name(),
        kind: UpdateFormulaCache(cached),
      }
      merged_len += @utf8.encode(format_new_cell(mcell, cell_prefix))
        .length()
        .to_int64()
    }
  }
  merged_len
}

///|
fn scan_budget_rows(
  data : Bytes,
  state : SparseRowBudgetScanState,
  edits_by_row : Map[Int32, Map[Int32, SparseCellEdit]],
  caches_by_row : Map[Int32, Map[Int32, Value]],
  prefix : String,
  sml_prefixes : Set[String],
) -> (Int32, Bool) raise @failure.Failure {
  let mut cursor = 0
  while cursor < data.length() && state.row_pos < state.sorted_rows.length() {
    guard find_from(data, b"<", cursor) is Some(lt) else {
      return (data.length(), false)
    }
    guard complete_markup_end(data, lt) is Some(tag_close) else {
      return (lt, false)
    }
    if starts_with(data, lt, b"<!--") ||
      starts_with(data, lt, b"<?") ||
      starts_with(data, lt, b"<![CDATA[") {
      cursor = tag_close
      continue
    }
    if starts_with(data, lt, b"</") {
      if state.sheet_depth == 0 && is_sheet_data_end(data, lt) {
        return (tag_close, true)
      }
      if state.sheet_depth > 0 {
        state.sheet_depth -= 1
      }
      cursor = tag_close
      continue
    }
    if state.sheet_depth == 0 &&
      is_row_start(data, lt) &&
      (sml_prefixes.is_empty() || is_sml_tag(data, lt, tag_close, sml_prefixes)) {
      guard row_element_end(data, lt) is Some(re) else { return (lt, false) }
      let row_num = parse_row_number(data, lt, state.prev_row)
      state.prev_row = row_num
      while state.row_pos < state.sorted_rows.length() &&
            state.sorted_rows[state.row_pos] < row_num {
        // Row did not exist in source XML; validate inserted cells directly.
        let missing_row = state.sorted_rows[state.row_pos]
        state.row_pos += 1
        let m_edits = edits_by_row.get(missing_row).unwrap_or(Map([]))
        let m_caches = caches_by_row.get(missing_row).unwrap_or(Map([]))
        let mut total = (16 +
        missing_row.to_string().length() +
        @utf8.encode(prefix).length() * 2).to_int64()
        for col, edit in m_edits {
          let mcell = sparse_edit_write_cell(missing_row, col, edit)
          if !(mcell.kind is ReplaceValue(Blank, None)) {
            total += @utf8.encode(format_new_cell(mcell, prefix))
              .length()
              .to_int64()
          }
        }
        for col, cached in m_caches {
          if !m_edits.contains(col) {
            total += row_cache_xml_bytes(cached, prefix) + 16L
          }
        }
        guard total <= RowBlockBudget.to_int64() else {
          @failure.reject(
            "limit-exceeded", "Edited worksheet row exceeds sparse row cache budget",
          )
        }
      }
      if state.row_pos < state.sorted_rows.length() &&
        state.sorted_rows[state.row_pos] == row_num {
        state.row_pos += 1
        let row_bytes = data[lt:re].to_owned()
        let r_edits = edits_by_row.get(row_num).unwrap_or(Map([]))
        let r_caches = caches_by_row.get(row_num).unwrap_or(Map([]))
        let exact = exact_merged_row_bytes(
          row_bytes, row_num, r_edits, r_caches, prefix, sml_prefixes,
        )
        guard exact <= RowBlockBudget.to_int64() else {
          @failure.reject(
            "limit-exceeded", "Edited worksheet row exceeds sparse row cache budget",
          )
        }
      }
      cursor = re
      if state.row_pos >= state.sorted_rows.length() {
        return (re, true)
      }
      continue
    }
    if !(tag_close >= 2 && data[tag_close - 2] == b'/') {
      state.sheet_depth += 1
    }
    cursor = tag_close
  }
  (data.length(), state.row_pos >= state.sorted_rows.length())
}

///|
fn Session::validate_merged_row_budgets(
  self : Session,
  saved_sheet : Sheet,
  next_edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
  next_caches : @sorted_map.SortedMap[(Int32, Int32), Value],
  touched_rows : Set[Int32],
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) && blocks.part == saved_sheet.id else {
    return
  }
  let prefix = if blocks.data_close.contains(":") {
    let body = blocks.data_close[2:].to_owned()
    match body.find(":") {
      Some(i) => body[:i + 1].to_owned()
      None => ""
    }
  } else {
    ""
  }
  // Single O(E + C) grouping pass over edits and caches for touched rows only.
  let prefix_utf8 = @utf8.encode(prefix).length()
  let max_cell_p = blocks.scan_state.max_cell_prefix_bytes.max(prefix_utf8)
  let extra_per_cell = ((max_cell_p - prefix_utf8).max(0) * 6).to_int64()
  let max_row_close = (2 +
  blocks.scan_state.max_row_tag_bytes.max(prefix_utf8 + 3)).to_int64()
  let edits_by_row : Map[Int32, Map[Int32, SparseCellEdit]] = Map([])
  let added_by_row : Map[Int32, Int64] = Map([])
  let cells_by_row : Map[Int32, Int32] = Map([])
  for coord, edit in next_edits {
    let (row, col) = coord
    if !touched_rows.contains(row) {
      continue
    }
    let m = edits_by_row.get_or_init(row, () => Map([]))
    m[col] = edit
    cells_by_row[row] = cells_by_row.get(row).unwrap_or(0) + 1
    let mcell = sparse_edit_write_cell(row, col, edit)
    if !(mcell.kind is ReplaceValue(Blank, None)) {
      let bytes = @utf8.encode(format_new_cell(mcell, prefix))
        .length()
        .to_int64()
      added_by_row[row] = added_by_row.get(row).unwrap_or(0L) + bytes
    } else {
      let bytes = (24 + mcell.address.length() + prefix_utf8 * 2).to_int64()
      added_by_row[row] = added_by_row.get(row).unwrap_or(0L) + bytes
    }
  }
  let caches_by_row : Map[Int32, Map[Int32, Value]] = Map([])
  for coord, cached in next_caches {
    let (row, col) = coord
    if !touched_rows.contains(row) || next_edits.contains(coord) {
      continue
    }
    let m = caches_by_row.get_or_init(row, () => Map([]))
    m[col] = cached
    cells_by_row[row] = cells_by_row.get(row).unwrap_or(0) + 1
    let bytes = row_cache_xml_bytes(cached, prefix) + 24L
    added_by_row[row] = added_by_row.get(row).unwrap_or(0L) + bytes
  }
  let need_exact : Array[Int32] = []
  let rows_sorted = touched_rows.to_array()
  rows_sorted.sort()
  for row in rows_sorted {
    let added = added_by_row.get(row).unwrap_or(0L)
    let cell_count = cells_by_row.get(row).unwrap_or(0).to_int64()
    match blocks.block_index_for(row) {
      None => {
        let total = (16 + row.to_string().length() + prefix_utf8 * 2).to_int64() +
          added
        guard total <= RowBlockBudget.to_int64() else {
          @failure.reject(
            "limit-exceeded", "Edited worksheet row exceeds sparse row cache budget",
          )
        }
      }
      Some(idx) => {
        let blk = blocks.blocks[idx]
        let blk_len = blk.end_offset - blk.start_offset
        if blk_len + added + cell_count * extra_per_cell + max_row_close >
          RowBlockBudget.to_int64() {
          need_exact.push(row)
        }
      }
    }
  }
  if need_exact.is_empty() {
    blocks.budget_scan = None
    return
  }
  let state = match blocks.budget_scan {
    Some(existing) if existing.sorted_rows == need_exact => existing
    _ => {
      let fresh : SparseRowBudgetScanState = {
        sorted_rows: need_exact,
        row_pos: 0,
        next_block_idx: 0,
        active_stream: None,
        run_start_offset: 0L,
        run_end_offset: 0L,
        run_end_idx: 0,
        carry: b"",
        prev_row: 0,
        sheet_depth: 0,
      }
      blocks.budget_scan = Some(fresh)
      fresh
    }
  }
  try {
    while state.row_pos < state.sorted_rows.length() &&
          state.next_block_idx < blocks.blocks.length() {
      if state.active_stream is Some(stream) {
        let mut stop = false
        while !stop {
          let chunk_start = stream.decoded_offset()
          let (chunk, done) = stream.pull()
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
              let (consumed, stopped) = scan_budget_rows(
                state.carry,
                state,
                edits_by_row,
                caches_by_row,
                prefix,
                blocks.sml_prefixes,
              )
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
        state.next_block_idx = state.run_end_idx + 1
        continue
      }
      let target_row = state.sorted_rows[state.row_pos]
      let idx = state.next_block_idx
      let blk = blocks.blocks[idx]
      if blk.last_row < target_row {
        state.next_block_idx = idx + 1
        continue
      }
      if blk.first_row > target_row {
        // Missing row before this block; validate as inserted row.
        let m_edits = edits_by_row.get(target_row).unwrap_or(Map([]))
        let m_caches = caches_by_row.get(target_row).unwrap_or(Map([]))
        let mut total = (16 +
        target_row.to_string().length() +
        prefix.length() * 2).to_int64()
        for col, edit in m_edits {
          let mcell = sparse_edit_write_cell(target_row, col, edit)
          if !(mcell.kind is ReplaceValue(Blank, None)) {
            total += @utf8.encode(format_new_cell(mcell, prefix))
              .length()
              .to_int64()
          }
        }
        for col, cached in m_caches {
          if !m_edits.contains(col) {
            total += row_cache_xml_bytes(cached, prefix) + 16L
          }
        }
        guard total <= RowBlockBudget.to_int64() else {
          @failure.reject(
            "limit-exceeded", "Edited worksheet row exceeds sparse row cache budget",
          )
        }
        state.row_pos += 1
        continue
      }
      if blk.xml is Some(xml) {
        state.prev_row = if idx > 0 {
          blocks.blocks[idx - 1].last_row
        } else {
          0
        }
        state.sheet_depth = 0
        ignore(
          scan_budget_rows(
            xml,
            state,
            edits_by_row,
            caches_by_row,
            prefix,
            blocks.sml_prefixes,
          ),
        )
        state.next_block_idx = idx + 1
        continue
      }
      let run_start = idx
      let mut run_end = idx
      let mut next_target = state.row_pos
      while run_end + 1 < blocks.blocks.length() &&
            blocks.blocks[run_end + 1].xml is None {
        while next_target < state.sorted_rows.length() &&
              state.sorted_rows[next_target] <
              blocks.blocks[run_end + 1].first_row {
          next_target += 1
        }
        if next_target >= state.sorted_rows.length() ||
          state.sorted_rows[next_target] > blocks.blocks[run_end + 1].last_row {
          break
        }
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
    while state.row_pos < state.sorted_rows.length() {
      let missing_row = state.sorted_rows[state.row_pos]
      state.row_pos += 1
      let m_edits = edits_by_row.get(missing_row).unwrap_or(Map([]))
      let m_caches = caches_by_row.get(missing_row).unwrap_or(Map([]))
      let mut total = (16 +
      missing_row.to_string().length() +
      prefix.length() * 2).to_int64()
      for col, edit in m_edits {
        let mcell = sparse_edit_write_cell(missing_row, col, edit)
        if !(mcell.kind is ReplaceValue(Blank, None)) {
          total += @utf8.encode(format_new_cell(mcell, prefix))
            .length()
            .to_int64()
        }
      }
      for col, cached in m_caches {
        if !m_edits.contains(col) {
          total += row_cache_xml_bytes(cached, prefix) + 16L
        }
      }
      guard total <= RowBlockBudget.to_int64() else {
        @failure.reject(
          "limit-exceeded", "Edited worksheet row exceeds sparse row cache budget",
        )
      }
    }
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => {
      blocks.record_metrics()
      raise err
    }
    err => {
      blocks.budget_scan = None
      raise err
    }
  }
  blocks.budget_scan = None
}
