///|
const RowBlockRows : Int32 = 256

///|
const RowBlockBudget : Int32 = 1048576

///|
const CheckpointRows : Int32 = 4096

///|
const CheckpointBytes : Int64 = 1048576L

///|
const InflateIndexBudget : Int32 = 2097152

///|
const SheetMetaBudget : Int32 = 4194304

///|
priv struct RowBlock {
  first_row : Int32
  mut last_row : Int32
  start_offset : Int64
  mut end_offset : Int64
  mut row_count : Int32
  mut xml : Bytes?
}

///|
priv struct RevisitState {
  stream : @archive.EntryStream
  target_blocks : Array[Int32]
  mut current_idx : Int32
  mut buf : FixedArray[Byte]
  mut buf_pos : Int32
}

///|
priv struct RowBlocks {
  part : String
  is_stored : Bool
  mut stream : @archive.EntryStream?
  mut carry : Bytes
  mut carry_at : Int32
  mut carry_base : Int64
  mut prefix : Bytes
  prefix_parts : Array[Bytes]
  mut prefix_len : Int32
  mut prefix_done : Bool
  mut data_closed : Bool
  mut suffix : Bytes
  suffix_parts : Array[Bytes]
  mut suffix_len : Int32
  mut fatal_error : (String, String)?
  blocks : Array[RowBlock]
  checkpoints : Array[@archive.InflatePoint]
  mut last_checkpoint_rows : Int32
  mut last_checkpoint_offset : Int64
  checkpoint_budget : Int32
  mut indexed_rows : Int32
  mut max_row : Int32
  mut last_row : Int32
  mut complete : Bool
  mut focus : Int32
  mut data_close : String
  mut sheet_close : String
  mut revisit : RevisitState?
  mut row_bytes_used : Int32
  mut dict_bytes_used : Int32
  mut audit_resident_bytes : Int32
  mut installed_span : (Int32, Int32)?
  mut installed_version : Int32
  mut window_version : Int32
  mut meta_doc : @xml.Document?
  mut meta_doc_bytes : Int32
  mut tail_meta_checked : Bool
  mut tail_meta_doc : @xml.Document?
  mut sml_prefixes : Set[String]
  mut rect_scan : SparseRectScanState?
  mut area_cache : SparseAreaCache?
  mut viewport_state : SparseViewportState?
  mut baseline_cache : (Int32, Int32, Range, SparseRectResult)?
  mut frozen_heights_cache : (Int32, Int32, Int32, Map[Int32, Double])?
  mut agg_scan : SparseRangeAggState?
  agg_cache : Map[
    SparseAggCacheKey,
    (SparseAggAcc, Int32, Array[((Int32, Address), Value, Int32)]),
  ]
  mut budget_scan : SparseRowBudgetScanState?
  mut materialize_fallback : (Int32, UInt64)?
  mut zero_height : Bool
  mut default_row_height : Double
  visible_row_spans : Array[AxisSpan]
  mut candidate_rev : Int32
  mut candidate_deltas : Array[(Int32, Int32, Value)]
  mut candidate_point_work : Int32
  mut prefix_depth : Int32
  mut root_seen : Bool
  mut sheet_data_depth : Int32
  scan_state : SparseScanState
}

///|
fn RowBlocks::new(
  part : String,
  is_stored : Bool,
  stream : @archive.EntryStream,
  checkpoint_budget~ : Int32 = InflateIndexBudget,
) -> RowBlocks {
  {
    part,
    is_stored,
    stream: Some(stream),
    carry: b"",
    carry_at: 0,
    carry_base: 0L,
    prefix: b"",
    prefix_parts: [],
    prefix_len: 0,
    prefix_done: false,
    data_closed: false,
    suffix: b"",
    suffix_parts: [],
    suffix_len: 0,
    fatal_error: None,
    blocks: [],
    checkpoints: [],
    last_checkpoint_rows: 0,
    last_checkpoint_offset: 0L,
    checkpoint_budget,
    indexed_rows: 0,
    max_row: 0,
    last_row: 0,
    complete: false,
    focus: 1,
    data_close: "</sheetData>",
    sheet_close: "</worksheet>",
    revisit: None,
    row_bytes_used: 0,
    dict_bytes_used: 0,
    audit_resident_bytes: 0,
    installed_span: None,
    installed_version: -1,
    window_version: 0,
    meta_doc: None,
    meta_doc_bytes: 0,
    tail_meta_checked: false,
    tail_meta_doc: None,
    sml_prefixes: Set([]),
    rect_scan: None,
    area_cache: None,
    viewport_state: None,
    baseline_cache: None,
    frozen_heights_cache: None,
    agg_scan: None,
    agg_cache: Map([]),
    budget_scan: None,
    materialize_fallback: None,
    zero_height: false,
    default_row_height: 15.0,
    visible_row_spans: [],
    candidate_rev: -1,
    candidate_deltas: [],
    candidate_point_work: 0,
    prefix_depth: 0,
    root_seen: false,
    sheet_data_depth: 0,
    scan_state: SparseScanState::new(),
  }
}

///|
fn RowBlocks::append_prefix(
  self : RowBlocks,
  bytes : BytesView,
) -> Unit raise @failure.Failure {
  if bytes.length() == 0 {
    return
  }
  let next_len = self.prefix_len.to_int64() +
    self.suffix_len.to_int64() +
    bytes.length().to_int64()
  guard next_len <= SheetMetaBudget.to_int64() else {
    self.fatal_error = Some(
      ("limit-exceeded", "Worksheet metadata exceeds budget"),
    )
    @failure.reject(
      "limit-exceeded",
      "Worksheet metadata exceeds budget",
      part=self.part,
    )
  }
  self.prefix_parts.push(bytes.to_owned())
  self.prefix_len += bytes.length()
}

///|
fn RowBlocks::append_suffix(
  self : RowBlocks,
  bytes : BytesView,
) -> Unit raise @failure.Failure {
  if bytes.length() == 0 {
    return
  }
  let next_len = self.prefix_len.to_int64() +
    self.suffix_len.to_int64() +
    bytes.length().to_int64()
  guard next_len <= SheetMetaBudget.to_int64() else {
    self.fatal_error = Some(
      ("limit-exceeded", "Worksheet metadata exceeds budget"),
    )
    @failure.reject(
      "limit-exceeded",
      "Worksheet metadata exceeds budget",
      part=self.part,
    )
  }
  self.suffix_parts.push(bytes.to_owned())
  self.suffix_len += bytes.length()
}

///|
fn RowBlocks::join_prefix(self : RowBlocks) -> Bytes raise @failure.Failure {
  if !self.prefix_parts.is_empty() {
    let parts = if self.prefix.is_empty() {
      self.prefix_parts
    } else {
      [self.prefix, ..self.prefix_parts]
    }
    self.prefix = join_raw_bytes(parts)
    self.prefix_parts.clear()
    self.prefix_len = self.prefix.length()
  }
  self.prefix
}

///|
fn RowBlocks::join_suffix(self : RowBlocks) -> Bytes raise @failure.Failure {
  if !self.suffix_parts.is_empty() {
    let parts = if self.suffix.is_empty() {
      self.suffix_parts
    } else {
      [self.suffix, ..self.suffix_parts]
    }
    self.suffix = join_raw_bytes(parts)
    self.suffix_parts.clear()
    self.suffix_len = self.suffix.length()
  }
  self.suffix
}

///|
fn RowBlocks::scan_resident_bytes(self : RowBlocks) -> Int32 {
  let meta_bytes = (if self.prefix_parts.is_empty() {
      self.prefix.length()
    } else {
      self.prefix_len
    }) +
    (if self.suffix_parts.is_empty() {
      self.suffix.length()
    } else {
      self.suffix_len
    })
  let mut active_bytes = self.carry.length()
  if self.revisit is Some(rev) {
    active_bytes += rev.buf.length()
  }
  let area_owns_meta = self.area_cache
    .map(ac => ac.extra_meta_rows is Some(_))
    .unwrap_or(false)
  if self.rect_scan is Some(rect) {
    active_bytes += rect.carry.length() +
      sparse_rect_result_bytes(rect.result) +
      rect.wanted_coords.map(s => s.length() * 16).unwrap_or(0) +
      (if area_owns_meta {
        0
      } else {
        rect.extra_meta_rows.map(s => s.length() * 8).unwrap_or(0)
      })
  }
  if self.area_cache is Some(ac) {
    active_bytes += sparse_cell_map_bytes(ac.cells) +
      ac.row_styles.length() * 16 +
      ac.hidden_rows.length() * 8 +
      ac.extra_meta_rows.map(s => s.length() * 8).unwrap_or(0) +
      ac.row_heights.length() * 16
  }
  if self.viewport_state is Some(vs) {
    active_bytes += sparse_cell_map_bytes(vs.extra_cells) +
      vs.extra_row_styles.length() * 16 +
      vs.extra_row_heights.length() * 16 +
      vs.fetched_ranges.length() * 24
  }
  active_bytes += self.visible_row_spans.length() * 24
  if self.baseline_cache is Some((_, _, _, cached)) {
    active_bytes += sparse_rect_result_bytes(cached)
  }
  if self.frozen_heights_cache is Some((_, _, _, heights)) {
    active_bytes += heights.length() * 16
  }
  if self.agg_scan is Some(agg) {
    active_bytes += agg.carry.length() +
      agg.overlays.length() * 32 +
      agg_prereqs_bytes(agg.prereqs)
  }
  active_bytes += agg_cache_total_bytes(self.agg_cache)
    .min(2147483647L)
    .to_int()
  if self.budget_scan is Some(bs) {
    active_bytes += bs.carry.length() + bs.sorted_rows.length() * 4
  }
  self.blocks.length() * 40 +
  self.scan_state.formula_bytes +
  self.meta_doc_bytes +
  (if self.meta_doc is None {
    self.tail_meta_doc.map(d => d.source().length() * 2).unwrap_or(0)
  } else {
    0
  }) +
  meta_bytes +
  active_bytes
}

///|
fn RowBlocks::all_resident(self : RowBlocks) -> Bool {
  self.complete &&
  self.blocks.all(b => b.xml is Some(_)) &&
  (
    self.blocks.is_empty() ||
    self.installed_span == Some((0, self.blocks.length() - 1))
  )
}

///|
fn RowBlocks::record_metrics(self : RowBlocks) -> Unit {
  let resident = self.row_bytes_used +
    self.dict_bytes_used +
    self.scan_resident_bytes() +
    self.audit_resident_bytes
  @archive.measure_reader_payload(
    row_blocks=self.row_bytes_used,
    dictionary=self.dict_bytes_used,
    resident=Some(resident),
  )
}

///|
fn RowBlocks::add_checkpoint(
  self : RowBlocks,
  point : @archive.InflatePoint,
) -> Unit {
  if self.is_stored || point.decoded_offset <= 0L {
    return
  }
  if self.checkpoints.last() is Some(prev) &&
    prev.decoded_offset >= point.decoded_offset {
    return
  }
  let size = point.window.length() + 48
  if size > self.checkpoint_budget {
    return
  }
  self.checkpoints.push(point)
  self.dict_bytes_used += size
  self.last_checkpoint_rows = self.indexed_rows
  self.last_checkpoint_offset = point.decoded_offset
  while self.dict_bytes_used > self.checkpoint_budget {
    if self.checkpoints.length() <= 1 {
      let dropped = self.checkpoints.remove(0)
      self.dict_bytes_used -= dropped.window.length() + 48
      break
    }
    // Thin the checkpoint that leaves the smallest decoded gap between neighbors.
    let mut best_idx = 0
    let mut best_gap = self.checkpoints[0].decoded_offset
    if self.checkpoints.length() > 2 {
      for i in 1..<(self.checkpoints.length() - 1) {
        let gap = self.checkpoints[i + 1].decoded_offset -
          self.checkpoints[i - 1].decoded_offset
        if i == 1 || gap < best_gap {
          best_gap = gap
          best_idx = i
        }
      }
    }
    let dropped = self.checkpoints.remove(best_idx)
    self.dict_bytes_used -= dropped.window.length() + 48
  }
  self.record_metrics()
}

///|
fn RowBlocks::checkpoint_before(
  self : RowBlocks,
  offset : Int64,
) -> @archive.InflatePoint? {
  let mut chosen : @archive.InflatePoint? = None
  for point in self.checkpoints {
    if point.decoded_offset <= offset {
      chosen = Some(point)
    } else {
      break
    }
  }
  chosen
}

///|
fn RowBlocks::block_index_for(self : RowBlocks, row : Int32) -> Int32? {
  let mut low = 0
  let mut high = self.blocks.length()
  while low < high {
    let mid = low + (high - low) / 2
    let blk = self.blocks[mid]
    if row < blk.first_row {
      high = mid
    } else if row > blk.last_row {
      low = mid + 1
    } else {
      return Some(mid)
    }
  }
  None
}

///|
fn RowBlocks::evict(self : RowBlocks) -> Unit raise @failure.Failure {
  while self.row_bytes_used > RowBlockBudget {
    let mut choice = -1
    let mut distance = -1
    for index, block in self.blocks {
      guard block.xml is Some(_) else { continue }
      if self.focus >= block.first_row && self.focus <= block.last_row {
        continue
      }
      if !self.complete && index == self.blocks.length() - 1 {
        continue
      }
      let middle = block.first_row + (block.last_row - block.first_row) / 2
      let gap = if middle >= self.focus {
        middle - self.focus
      } else {
        self.focus - middle
      }
      if gap > distance {
        distance = gap
        choice = index
      }
    }
    if choice < 0 {
      for index, block in self.blocks {
        guard block.xml is Some(_) else { continue }
        if !self.complete && index == self.blocks.length() - 1 {
          continue
        }
        choice = index
        break
      }
    }
    if choice < 0 {
      for index, block in self.blocks {
        guard block.xml is Some(_) else { continue }
        if self.focus >= block.first_row && self.focus <= block.last_row {
          continue
        }
        choice = index
        break
      }
    }
    if choice < 0 {
      break
    }
    let size = self.blocks[choice].xml.unwrap().length()
    self.blocks[choice].xml = None
    self.row_bytes_used -= size
    self.viewport_state = None
    self.window_version += 1
  }
  self.record_metrics()
  guard self.row_bytes_used <= RowBlockBudget else {
    @failure.reject(
      "limit-exceeded",
      "Worksheet row cache exceeds budget",
      part=self.part,
    )
  }
}

///|
fn RowBlocks::ensure_meta_doc(
  self : RowBlocks,
  depth : Int32,
  limit : Int64,
) -> @xml.Document? raise @failure.Failure {
  if self.meta_doc is Some(doc) {
    return Some(doc)
  }
  guard self.prefix_done && self.data_closed && self.complete else {
    return None
  }
  let prefix = self.join_prefix()
  let suffix = self.join_suffix()
  let stub = if suffix.is_empty() {
    prefix + @utf8.encode(self.data_close + self.sheet_close)
  } else {
    prefix + suffix
  }
  let doc = @xml.Document::parse(stub, self.part, depth, limit)
  self.meta_doc = Some(doc)
  self.tail_meta_doc = None
  self.meta_doc_bytes = doc.source().length() * 2
  Some(doc)
}

///|
fn RowBlocks::begin_revisit(
  self : RowBlocks,
  opc : @opc.Package,
  goal : Int32,
) -> Bool raise @failure.Failure {
  guard self.block_index_for(goal) is Some(target_idx) else { return false }
  if self.blocks[target_idx].xml is Some(_) {
    return false
  }
  // Collect the target block plus adjacent missing blocks if small enough.
  let chosen : Array[Int32] = [target_idx]
  let target_blk = self.blocks[target_idx]
  let mut span_bytes = target_blk.end_offset - target_blk.start_offset
  if target_idx + 1 < self.blocks.length() {
    let next_blk = self.blocks[target_idx + 1]
    let next_size = next_blk.end_offset - next_blk.start_offset
    if next_blk.xml is None &&
      span_bytes + next_size <= RowBlockBudget.to_int64() / 2L {
      chosen.push(target_idx + 1)
      span_bytes += next_size
    }
  }
  let start_offset = self.blocks[chosen[0]].start_offset
  let stream = if self.is_stored {
    @archive.record_stream_io(recovery_hit=true)
    opc.open_entry_stream_at_offset(self.part, start_offset)
  } else if self.checkpoint_before(start_offset) is Some(point) {
    @archive.record_stream_io(recovery_hit=true)
    opc.open_entry_stream_at_point(self.part, point)
  } else {
    opc.open_entry_stream(self.part)
  }
  let first_blk = self.blocks[chosen[0]]
  let size_i64 = first_blk.end_offset - first_blk.start_offset
  guard size_i64 >= 0L && size_i64 <= RowBlockBudget.to_int64() else {
    @failure.reject(
      "limit-exceeded",
      "Worksheet row block exceeds cache budget",
      part=self.part,
    )
  }
  let size = size_i64.to_int()
  self.revisit = Some({
    stream,
    target_blocks: chosen,
    current_idx: 0,
    buf: FixedArray::make(size, b'\x00'),
    buf_pos: 0,
  })
  self.record_metrics()
  true
}

///|
fn RowBlocks::step_revisit(self : RowBlocks) -> Bool raise @failure.Failure {
  guard self.revisit is Some(state) else { return true }
  let chunk_start = state.stream.decoded_offset()
  let (chunk, done) = state.stream.pull() catch {
    @failure.Failure(code="source-range-required", ..) as err => {
      self.record_metrics()
      raise err
    }
    err => raise err
  }
  let chunk_len = chunk.length()
  let chunk_end = chunk_start + chunk_len.to_int64()
  let mut offset = 0
  while state.current_idx < state.target_blocks.length() && offset < chunk_len {
    let blk_idx = state.target_blocks[state.current_idx]
    let blk = self.blocks[blk_idx]
    let file_pos = chunk_start + offset.to_int64()
    if file_pos < blk.start_offset {
      let skip = (blk.start_offset - file_pos)
        .min((chunk_len - offset).to_int64())
        .to_int()
      offset += skip
      continue
    }
    let need = state.buf.length() - state.buf_pos
    let avail = chunk_len - offset
    let take = need.min(avail)
    if take > 0 {
      state.buf.blit_from_bytesview(state.buf_pos, chunk[offset:offset + take])
      state.buf_pos += take
      offset += take
    }
    if state.buf_pos == state.buf.length() {
      let owned = Bytes::from_array(state.buf)
      if blk.xml is Some(old) {
        self.row_bytes_used -= old.length()
      }
      blk.xml = Some(owned)
      self.row_bytes_used += owned.length()
      self.window_version += 1
      self.evict()
      state.current_idx += 1
      if state.current_idx < state.target_blocks.length() {
        let next_blk = self.blocks[state.target_blocks[state.current_idx]]
        state.buf = FixedArray::make(
          (next_blk.end_offset - next_blk.start_offset).to_int(),
          b'\x00',
        )
        state.buf_pos = 0
      } else {
        state.buf = FixedArray::make(0, b'\x00')
        state.buf_pos = 0
      }
    }
  }
  ignore(chunk_end)
  if state.current_idx >= state.target_blocks.length() || done {
    self.revisit = None
    self.evict()
    return true
  }
  false
}

///|
fn parse_row_number(
  data : Bytes,
  at : Int32,
  prev_row : Int32,
) -> Int32 raise @failure.Failure {
  guard tag_end(data, at) is Some(start_end) else { return prev_row + 1 }
  let mut cursor = at + 1
  while cursor < start_end &&
        !is_xml_space(data[cursor]) &&
        data[cursor] != b'>' &&
        data[cursor] != b'/' {
    cursor += 1
  }
  while cursor < start_end {
    while cursor < start_end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= start_end || data[cursor] == b'>' || data[cursor] == b'/' {
      break
    }
    let name_start = cursor
    while cursor < start_end &&
          data[cursor] != b'=' &&
          !is_xml_space(data[cursor]) &&
          data[cursor] != b'>' &&
          data[cursor] != b'/' {
      cursor += 1
    }
    let name_end = cursor
    while cursor < start_end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= start_end || data[cursor] != b'=' {
      break
    }
    cursor += 1
    while cursor < start_end && is_xml_space(data[cursor]) {
      cursor += 1
    }
    if cursor >= start_end {
      break
    }
    let quote = data[cursor]
    if quote != b'"' && quote != b'\'' {
      break
    }
    cursor += 1
    let val_start = cursor
    while cursor < start_end && data[cursor] != quote {
      cursor += 1
    }
    let val_end = cursor
    if cursor < start_end {
      cursor += 1
    }
    if name_end - name_start == 1 && data[name_start] == b'r' {
      let mut value = 0
      if find_from_until(data, b"&", val_start, val_end) is Some(_) {
        let decoded = unescape_xml(@utf8.decode_lossy(data[val_start:val_end]))
        for ch in decoded {
          let code = ch.to_int()
          guard code >= 48 && code <= 57 else {
            @failure.reject("malformed-xlsx", "Invalid row number attribute")
          }
          value = value * 10 + (code - 48)
          guard value <= WorksheetRows else {
            @failure.reject(
              "malformed-xlsx", "Row number exceeds worksheet limit",
            )
          }
        }
      } else {
        for i in val_start..<val_end {
          let ch = data[i].to_int()
          guard ch >= 48 && ch <= 57 else {
            @failure.reject("malformed-xlsx", "Invalid row number attribute")
          }
          value = value * 10 + (ch - 48)
          guard value <= WorksheetRows else {
            @failure.reject(
              "malformed-xlsx", "Row number exceeds worksheet limit",
            )
          }
        }
      }
      if value > 0 {
        return value
      }
    }
  }
  prev_row + 1
}
