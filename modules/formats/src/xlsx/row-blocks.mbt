///|
fn Session::open_row_blocks(
  self : Session,
  part : String,
) -> Unit raise @failure.Failure {
  let is_stored = self.opc.entry_is_stored(part)
  let stream = self.opc.open_entry_stream(part)
  self.row_blocks = Some(RowBlocks::new(part, is_stored, stream))
}

///|
fn Session::sheet_blocks_partial(self : Session, part : String) -> Bool {
  self.row_blocks is Some({ part: blocks, complete: false, .. }) &&
  blocks == part
}

///|
pub fn Session::indexed_row_count(self : Session) -> Int32 {
  match self.row_blocks {
    Some(blocks) => blocks.indexed_rows
    None => 0
  }
}

///|
pub fn Session::row_blocks_complete(self : Session) -> Bool {
  match self.row_blocks {
    Some(blocks) => blocks.complete
    None => true
  }
}

///|
/// Inflates toward `target`. `None` reads the entry to the end.
/// A viewport or revisit still behind its goal reports `row-index-required`.
pub fn Session::pump_rows(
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
  let goal = target.unwrap_or(2147483647)
  blocks.focus = goal
  // Resume an in-progress non-destructive revisit first.
  if blocks.revisit is Some(_) {
    let mut steps = 0
    while blocks.revisit is Some(_) && steps < 8 {
      ignore(blocks.step_revisit())
      steps += 1
    }
    if blocks.revisit is Some(rev) {
      @failure.reject(
        "row-index-required",
        "Row index required",
        part="revisit:\{rev.current_idx}:\{rev.stream.decoded_offset()}",
        offset=goal,
      )
    }
    self.install_row_window(full=false)
    return
  }
  if blocks.max_row >= goal && goal > 0 {
    if blocks.block_index_for(goal) is Some(idx) &&
      blocks.blocks[idx].xml is None {
      if blocks.begin_revisit(self.opc, goal) {
        let mut steps = 0
        while blocks.revisit is Some(_) && steps < 8 {
          ignore(blocks.step_revisit())
          steps += 1
        }
        if blocks.revisit is Some(rev) {
          @failure.reject(
            "row-index-required",
            "Row index required",
            part="revisit:\{rev.current_idx}:\{rev.stream.decoded_offset()}",
            offset=goal,
          )
        }
        self.install_row_window(full=false)
      }
      return
    }
    // Check if the window already has the requested row (or it's a sparse gap).
    if blocks.complete ||
      row_is_resident(blocks, goal) ||
      blocks.block_index_for(goal) is None {
      self.install_row_window(full=false)
      return
    }
  } else if blocks.complete {
    self.install_row_window(full=false)
    return
  }
  let mut steps = 0
  while !blocks.complete && blocks.max_row < goal && steps < 8 {
    blocks.pull()
    steps += 1
  }
  if (blocks.complete || blocks.max_row >= goal) &&
    (blocks.indexed_rows > 0 || blocks.complete) {
    self.install_row_window(full=false)
    if blocks.complete && blocks.all_resident() && self.calculation is None {
      self.calculate_loaded()
    }
  }
  if !blocks.complete && blocks.max_row < goal {
    let stream_pos = match blocks.stream {
      Some(s) => s.decoded_offset()
      None => blocks.carry_base + blocks.carry_at.to_int64()
    }
    @failure.reject(
      "row-index-required",
      "Row index required",
      part="\{blocks.indexed_rows}:\{stream_pos}",
      offset=goal,
    )
  }
  if blocks.complete {
    self.calculate_loaded()
  }
}

///|
fn RowBlocks::pull(self : RowBlocks) -> Unit raise @failure.Failure {
  if self.fatal_error is Some((code, msg)) {
    @failure.reject(code, msg, part=self.part)
  }
  guard self.stream is Some(stream) else {
    self.complete = true
    return
  }
  let should_checkpoint = !self.is_stored &&
    (
      self.indexed_rows - self.last_checkpoint_rows >= CheckpointRows ||
      stream.decoded_offset() - self.last_checkpoint_offset >= CheckpointBytes
    )
  if should_checkpoint {
    stream.request_checkpoint()
  }
  let (chunk, done) = stream.pull()
  if stream.take_checkpoint() is Some(point) {
    self.add_checkpoint(point)
  }
  if chunk.length() > 0 {
    @archive.record_stream_io(scan=chunk.length().to_int64())
  }
  self.append_chunk(chunk)
  self.scan()
  if done {
    if !self.data_closed {
      self.keep_suffix()
    }
    ignore(self.join_prefix())
    ignore(self.join_suffix())
    self.complete = true
    self.stream = None
    self.window_version += 1
  }
  self.record_metrics()
}

///|
fn RowBlocks::append_chunk(self : RowBlocks, chunk : Bytes) -> Unit {
  if chunk.length() == 0 {
    return
  }
  if self.carry_at == 0 {
    self.carry = self.carry + chunk
  } else if self.carry_at >= self.carry.length() {
    self.carry_base += self.carry_at.to_int64()
    self.carry = chunk
    self.carry_at = 0
  } else {
    let rest = self.carry[self.carry_at:].to_owned()
    self.carry_base += self.carry_at.to_int64()
    self.carry = rest + chunk
    self.carry_at = 0
  }
}

///|
fn RowBlocks::keep_suffix(self : RowBlocks) -> Unit raise @failure.Failure {
  if self.carry_at < self.carry.length() {
    self.append_suffix(self.carry[self.carry_at:])
  }
  self.carry_base += self.carry.length().to_int64()
  self.carry = b""
  self.carry_at = 0
}

///|
fn RowBlocks::scan(self : RowBlocks) -> Unit raise @failure.Failure {
  if self.fatal_error is Some((code, msg)) {
    @failure.reject(code, msg, part=self.part)
  }
  for ;; {
    if !self.prefix_done {
      guard self.take_prefix() else { break }
    } else if self.data_closed {
      self.keep_suffix()
      break
    } else {
      guard self.take_row() else { break }
    }
  }
}

///|
fn RowBlocks::take_prefix(self : RowBlocks) -> Bool raise @failure.Failure {
  let mut search = self.carry_at
  while search < self.carry.length() {
    guard find_from(self.carry, b"<", search) is Some(lt) else {
      self.append_prefix(self.carry[self.carry_at:])
      self.carry_at = self.carry.length()
      return false
    }
    if lt > self.carry_at {
      self.append_prefix(self.carry[self.carry_at:lt])
      self.carry_at = lt
    }
    guard complete_markup_end(self.carry, lt) is Some(end) else {
      guard self.carry.length() - self.carry_at <= RowBlockBudget else {
        self.fatal_error = Some(
          ("limit-exceeded", "Worksheet prefix markup exceeds budget"),
        )
        @failure.reject(
          "limit-exceeded",
          "Worksheet prefix markup exceeds budget",
          part=self.part,
        )
      }
      return false
    }
    if starts_with(self.carry, lt, b"<!--") ||
      starts_with(self.carry, lt, b"<?") ||
      starts_with(self.carry, lt, b"<![CDATA[") {
      self.append_prefix(self.carry[lt:end])
      self.carry_at = end
      search = end
      continue
    }
    if starts_with(self.carry, lt, b"</") {
      if self.prefix_depth > 0 {
        self.prefix_depth -= 1
      }
      self.append_prefix(self.carry[lt:end])
      self.carry_at = end
      search = end
      continue
    }
    let token = tag_token(self.carry, lt)
    let is_self_closing = end >= 2 && self.carry[end - 2] == b'/'
    if self.prefix_depth == 0 &&
      !self.root_seen &&
      (token == "worksheet" || token.has_suffix(":worksheet")) {
      self.root_seen = true
      self.sml_prefixes = scope_sml_prefixes(
        self.carry,
        lt + 1,
        end,
        self.sml_prefixes,
      ) catch {
        @failure.Failure(code~, message~, ..) as err => {
          self.fatal_error = Some((code, message))
          raise err
        }
      }
      if self.sml_prefixes.is_empty() ||
        is_sml_tag(self.carry, lt, end, self.sml_prefixes) {
        self.sheet_close = "</" + token + ">"
      }
    } else if self.prefix_depth == 1 &&
      (token == "sheetData" || token.has_suffix(":sheetData")) {
      let is_sml_sd = if self.sml_prefixes.is_empty() {
        true
      } else {
        is_sml_tag(self.carry, lt, end, self.sml_prefixes) catch {
          @failure.Failure(code~, message~, ..) as err => {
            self.fatal_error = Some((code, message))
            raise err
          }
        }
      }
      if is_sml_sd {
        self.sml_prefixes = scope_sml_prefixes(
          self.carry,
          lt + 1,
          end,
          self.sml_prefixes,
        ) catch {
          @failure.Failure(code~, message~, ..) as err => {
            self.fatal_error = Some((code, message))
            raise err
          }
        }
        self.data_close = "</" + token + ">"
        self.append_prefix(self.carry[lt:end])
        ignore(self.join_prefix())
        self.parse_sheet_format_pr()
        self.carry_at = end
        self.prefix_done = true
        self.sheet_data_depth = 0
        if is_self_closing {
          self.data_closed = true
        }
        return true
      }
    }
    if !is_self_closing {
      self.prefix_depth += 1
    }
    self.append_prefix(self.carry[lt:end])
    self.carry_at = end
    search = end
  }
  false
}

///|
fn RowBlocks::take_row(self : RowBlocks) -> Bool raise @failure.Failure {
  let mut cursor = self.carry_at
  while cursor < self.carry.length() {
    guard find_from(self.carry, b"<", cursor) is Some(at) else {
      self.carry_at = self.carry.length()
      return false
    }
    guard complete_markup_end(self.carry, at) is Some(tag_close) else {
      self.carry_at = at
      guard self.carry.length() - self.carry_at <= RowBlockBudget else {
        self.fatal_error = Some(
          ("limit-exceeded", "Worksheet markup exceeds sparse row cache budget"),
        )
        @failure.reject(
          "limit-exceeded",
          "Worksheet markup exceeds sparse row cache budget",
          part=self.part,
        )
      }
      return false
    }
    if starts_with(self.carry, at, b"<!--") ||
      starts_with(self.carry, at, b"<?") ||
      starts_with(self.carry, at, b"<![CDATA[") {
      self.carry_at = tag_close
      cursor = tag_close
      continue
    }
    if starts_with(self.carry, at, b"</") {
      if self.sheet_data_depth == 0 && is_sheet_data_end(self.carry, at) {
        self.append_suffix(self.carry[at:])
        self.carry_base += self.carry.length().to_int64()
        self.carry = b""
        self.carry_at = 0
        self.data_closed = true
        return true
      }
      if self.sheet_data_depth > 0 {
        self.sheet_data_depth -= 1
      }
      self.carry_at = tag_close
      cursor = tag_close
      continue
    }
    if self.sheet_data_depth == 0 && is_row_start(self.carry, at) {
      let is_sml_row = if self.sml_prefixes.is_empty() {
        true
      } else {
        is_sml_tag(self.carry, at, tag_close, self.sml_prefixes) catch {
          @failure.Failure(code~, message~, ..) as err => {
            self.fatal_error = Some((code, message))
            raise err
          }
        }
      }
      if !is_sml_row {
        if !(tag_close >= 2 && self.carry[tag_close - 2] == b'/') {
          self.sheet_data_depth += 1
        }
        self.carry_at = tag_close
        cursor = tag_close
        continue
      }
      guard row_element_end(self.carry, at) is Some(end) else {
        self.carry_at = at
        guard self.carry.length() - self.carry_at <= RowBlockBudget else {
          self.fatal_error = Some(
            ("limit-exceeded", "Worksheet row exceeds sparse row cache budget"),
          )
          @failure.reject(
            "limit-exceeded",
            "Worksheet row exceeds sparse row cache budget",
            part=self.part,
          )
        }
        return false
      }
      guard end - at <= RowBlockBudget else {
        self.fatal_error = Some(
          ("limit-exceeded", "Worksheet row exceeds sparse row cache budget"),
        )
        @failure.reject(
          "limit-exceeded",
          "Worksheet row exceeds sparse row cache budget",
          part=self.part,
        )
      }
      let row = self.carry[at:end].to_owned()
      let start_offset = self.carry_base + at.to_int64()
      let end_offset = self.carry_base + end.to_int64()
      let row_num = try {
        let row_scope = scope_sml_prefixes(
          self.carry,
          at + 1,
          tag_close,
          self.sml_prefixes,
        )
        let num = parse_row_number(self.carry, at, self.last_row)
        self.scan_state.observe_row(row, num, sml_prefixes=row_scope)
        if self.zero_height {
          self.record_visible_row_span(num, row)
        }
        self.push_row(num, start_offset, end_offset, row)
        num
      } catch {
        @failure.Failure(code~, message~, ..) as err => {
          self.fatal_error = Some((code, message))
          raise err
        }
      }
      self.carry_at = end
      self.last_row = row_num
      if row_num > self.max_row {
        self.max_row = row_num
      }
      return true
    }
    if !(tag_close >= 2 && self.carry[tag_close - 2] == b'/') {
      self.sheet_data_depth += 1
    }
    self.carry_at = tag_close
    cursor = tag_close
  }
  self.carry_at = cursor
  self.carry_at = self.carry.length()
  false
}

///|
fn RowBlocks::parse_sheet_format_pr(
  self : RowBlocks,
) -> Unit raise @failure.Failure {
  let data = self.prefix
  let mut cursor = 0
  while cursor < data.length() {
    guard find_from(data, b"<", cursor) is Some(lt) else { break }
    guard complete_markup_end(data, lt) is Some(end) else { break }
    if starts_with(data, lt, b"<!--") ||
      starts_with(data, lt, b"<?") ||
      starts_with(data, lt, b"<![CDATA[") ||
      starts_with(data, lt, b"</") {
      cursor = end
      continue
    }
    let name = local_xml_name(tag_token(data, lt))
    if name == "sheetFormatPr" &&
      (
        self.sml_prefixes.is_empty() ||
        (is_sml_tag(data, lt, end, self.sml_prefixes) catch { _ => false })
      ) {
      for (an, av, _) in scan_tag_attributes(data, lt + 1, end) {
        if an == "zeroHeight" && (av == "1" || av == "true") {
          self.zero_height = true
        } else if an == "defaultRowHeight" {
          self.default_row_height = dimension(av, 409.5)
        }
      }
      return
    }
    cursor = end
  }
}

///|
fn RowBlocks::record_visible_row_span(
  self : RowBlocks,
  row_num : Int32,
  row_bytes : Bytes,
) -> Unit raise @failure.Failure {
  guard tag_end(row_bytes, 0) is Some(open_end) else { return }
  let mut hidden = false
  let mut ht : Double? = None
  for (an, av, _) in scan_tag_attributes(row_bytes, 1, open_end) {
    if an == "hidden" && (av == "1" || av == "true") {
      hidden = true
    } else if an == "ht" {
      ht = Some(dimension(av, 409.5))
    }
  }
  if hidden {
    return
  }
  let h = ht.unwrap_or(self.default_row_height)
  if h <= 0.0 {
    return
  }
  let n = self.visible_row_spans.length()
  if n > 0 {
    let last = self.visible_row_spans[n - 1]
    if last.last >= row_num {
      return
    }
    if last.last + 1 == row_num && last.size == h {
      self.visible_row_spans[n - 1] = { ..last, last: row_num, }
      return
    }
  }
  guard n < 65536 else {
    @failure.reject(
      "limit-exceeded", "Worksheet explicit visible row spans exceed budget",
    )
  }
  self.visible_row_spans.push({ first: row_num, last: row_num, size: h, })
}

///|
fn RowBlocks::push_row(
  self : RowBlocks,
  row_num : Int32,
  start_offset : Int64,
  end_offset : Int64,
  row : Bytes,
) -> Unit raise @failure.Failure {
  let size = row.length()
  guard size <= RowBlockBudget else {
    @failure.reject(
      "limit-exceeded",
      "Worksheet row exceeds sparse row cache budget",
      part=self.part,
    )
  }
  self.indexed_rows += 1
  if self.blocks.is_empty() ||
    self.blocks[self.blocks.length() - 1].row_count >= RowBlockRows ||
    self.blocks[self.blocks.length() - 1].xml is None {
    self.blocks.push({
      first_row: row_num,
      last_row: row_num,
      start_offset,
      end_offset,
      row_count: 1,
      xml: Some(row),
    })
    self.row_bytes_used += size
  } else {
    let block = self.blocks[self.blocks.length() - 1]
    let prev = block.xml.unwrap_or(b"")
    // Only merge into the active block if both XML sum and raw span stay within half the cache budget.
    if (
        prev.length() + size > RowBlockBudget / 2 ||
        end_offset - block.start_offset > RowBlockBudget.to_int64() / 2L
      ) &&
      block.row_count > 0 {
      self.blocks.push({
        first_row: row_num,
        last_row: row_num,
        start_offset,
        end_offset,
        row_count: 1,
        xml: Some(row),
      })
      self.row_bytes_used += size
    } else {
      block.last_row = row_num
      block.end_offset = end_offset
      block.row_count += 1
      block.xml = Some(prev + row)
      self.row_bytes_used += size
    }
  }
  self.window_version += 1
  self.evict()
}

///|
fn window_row_bounds(
  blocks : RowBlocks,
  span : (Int32, Int32)?,
) -> (Int32, Int32) {
  match span {
    None => (1, WorksheetRows)
    Some((start, stop)) => {
      let min_row = if start == 0 {
        1
      } else {
        blocks.blocks[start - 1].last_row + 1
      }
      let max_row = if stop == blocks.blocks.length() - 1 && blocks.complete {
        WorksheetRows
      } else {
        blocks.blocks[stop].last_row
      }
      (min_row, max_row)
    }
  }
}

///|
fn resident_span_around(blocks : RowBlocks, focus : Int32) -> (Int32, Int32)? {
  if blocks.blocks.is_empty() {
    return None
  }
  let anchor = match blocks.block_index_for(focus) {
    Some(idx) if blocks.blocks[idx].xml is Some(_) => idx
    _ => {
      let mut last = -1
      for idx, blk in blocks.blocks {
        if blk.xml is Some(_) {
          last = idx
        }
      }
      last
    }
  }
  if anchor < 0 {
    return None
  }
  let mut start = anchor
  while start > 0 && blocks.blocks[start - 1].xml is Some(_) {
    start -= 1
  }
  let mut stop = anchor
  while stop + 1 < blocks.blocks.length() &&
        blocks.blocks[stop + 1].xml is Some(_) {
    stop += 1
  }
  Some((start, stop))
}

///|
fn Session::build_row_window_sheet(
  self : Session,
  previous : Sheet,
  blocks : RowBlocks,
  full~ : Bool,
) -> (Sheet, (Int32, Int32)?) raise @failure.Failure {
  let span = resident_span_around(blocks, blocks.focus)
  let rows = match span {
    Some((start, stop)) => {
      let parts : Array[Bytes] = []
      for idx in start..<=stop {
        if blocks.blocks[idx].xml is Some(xml) {
          parts.push(xml)
        }
      }
      join_raw_bytes(parts)
    }
    None => b""
  }
  let prefix = blocks.join_prefix()
  let closing = if blocks.complete && blocks.data_closed {
    blocks.join_suffix()
  } else {
    @utf8.encode(blocks.data_close + blocks.sheet_close)
  }
  let bytes = prefix + rows + closing
  let document = @xml.Document::parse(
    bytes,
    previous.id,
    self.budget.xml_depth,
    self.budget.entry_bytes,
  )
  let initial_row = match span {
    Some((start, _)) if start > 0 => blocks.blocks[start - 1].last_row
    _ => 0
  }
  let parsed = Sheet::read(
    previous.id,
    previous.name,
    previous.state,
    document,
    self.strings,
    self.styles.length(),
    initial_row~,
    known_shared=blocks.scan_state.shared_anchors,
    partial_window=!full,
  )
  // Carry forward sparse edits, cache edits, and audited metadata so newly
  // loaded row windows NEVER overwrite edited values or lose protection state.
  let merged_cells_map : Map[String, Cell] = Map([])
  for name, cell in parsed.cells.iter2() {
    merged_cells_map[name] = cell
  }
  let merged_cols : Map[Int32, Array[Int32]] = Map([])
  for row, cols in parsed.cell_columns {
    merged_cols[row] = cols.copy()
  }
  let (min_row, max_row) = window_row_bounds(blocks, span)
  previous.overlay_sparse_onto_grid(
    merged_cells_map, merged_cols, min_row, max_row,
  )
  let sheet : Sheet = if previous.sparse_audit is Some(_) && blocks.complete {
    {
      ..parsed,
      cells: CellGrid::from_cells(merged_cells_map),
      cell_columns: merged_cols,
      deferred: !full,
      locked: previous.locked,
      protection_reason: previous.protection_reason,
      merges: previous.merges,
      has_validation_markup: previous.has_validation_markup,
      has_hyperlink_markup: previous.has_hyperlink_markup,
      has_conditional_markup: previous.has_conditional_markup,
      has_reference_markup: previous.has_reference_markup,
      column_styles: previous.column_styles,
      sparse_edits: previous.sparse_edits,
      sparse_cache_edits: previous.sparse_cache_edits,
      sparse_audit: previous.sparse_audit,
    }
  } else if !blocks.complete && blocks.tail_meta_doc is Some(_) {
    {
      ..parsed,
      cells: CellGrid::from_cells(merged_cells_map),
      cell_columns: merged_cols,
      deferred: !full,
      locked: previous.locked,
      protection_reason: previous.protection_reason,
      merges: previous.merges,
      has_validation_markup: previous.has_validation_markup,
      has_hyperlink_markup: previous.has_hyperlink_markup,
      has_conditional_markup: previous.has_conditional_markup,
      has_reference_markup: previous.has_reference_markup,
      sparse_edits: previous.sparse_edits,
      sparse_cache_edits: previous.sparse_cache_edits,
      sparse_audit: previous.sparse_audit,
    }
  } else {
    {
      ..parsed,
      cells: CellGrid::from_cells(merged_cells_map),
      cell_columns: merged_cols,
      deferred: !full,
      sparse_edits: previous.sparse_edits,
      sparse_cache_edits: previous.sparse_cache_edits,
      sparse_audit: previous.sparse_audit,
    }
  }
  (sheet, span)
}

///|
fn Session::install_row_window(
  self : Session,
  full~ : Bool,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) else { return }
  guard blocks.prefix_done else { return }
  let span = resident_span_around(blocks, blocks.focus)
  if !full &&
    span is Some(cur_span) &&
    blocks.installed_span == Some(cur_span) &&
    blocks.installed_version == blocks.window_version {
    return
  }
  let index = self.sheet_index_loaded(blocks.part)
  let previous = self.sheets[index]
  let (sheet, built_span) = self.build_row_window_sheet(previous, blocks, full~)
  self.sheets[index] = sheet
  self.grid = None
  self.measured_rows.remove(blocks.part)
  blocks.installed_span = built_span
  blocks.installed_version = blocks.window_version
}

///|
fn row_is_resident(blocks : RowBlocks, goal : Int32) -> Bool {
  match blocks.block_index_for(goal) {
    Some(idx) => blocks.blocks[idx].xml is Some(_)
    None => false
  }
}

///|
fn find_from_until(
  data : Bytes,
  needle : Bytes,
  from : Int32,
  until : Int32,
) -> Int32? {
  let limit = until.min(data.length())
  if needle.is_empty() || from >= limit || needle.length() > limit - from {
    return None
  }
  let last = limit - needle.length()
  for at in from..<=last {
    let mut matched = true
    for i in 0..<needle.length() {
      if data[at + i] != needle[i] {
        matched = false
        break
      }
    }
    if matched {
      return Some(at)
    }
  }
  None
}

///|
fn find_from(data : Bytes, needle : Bytes, from : Int32) -> Int32? {
  find_from_until(data, needle, from, data.length())
}

///|
fn tag_end(data : Bytes, at : Int32) -> Int32? {
  let mut quote = 0
  for i in at..<data.length() {
    let byte = data[i]
    if quote == 0 && (byte == b'"' || byte == b'\'') {
      quote = byte.to_int()
    } else if quote != 0 && byte.to_int() == quote {
      quote = 0
    } else if quote == 0 && byte == b'>' {
      return Some(i + 1)
    }
  }
  None
}

///|
fn tag_token(data : Bytes, at : Int32) -> String {
  let mut end = at + 1
  while end < data.length() &&
        !is_xml_space(data[end]) &&
        data[end] != b'>' &&
        data[end] != b'/' {
    end += 1
  }
  @utf8.decode(data[at + 1:end]) catch {
    _ => "sheetData"
  }
}

///|
fn starts_with(data : Bytes, at : Int32, needle : Bytes) -> Bool {
  if at < 0 || needle.length() > data.length() - at {
    return false
  }
  for i in 0..<needle.length() {
    if data[at + i] != needle[i] {
      return false
    }
  }
  true
}

///|
fn is_sheet_data_end(data : Bytes, at : Int32) -> Bool {
  if !starts_with(data, at, b"</") {
    return false
  }
  guard complete_markup_end(data, at) is Some(end) else { return false }
  if starts_with(data, at, b"</sheetData") &&
    is_close_name_end(data, at + 11, end) {
    return true
  }
  let token = tag_token(data, at + 1)
  token.has_suffix(":sheetData") &&
  is_close_name_end(data, at + 2 + @utf8.encode(token).length(), end)
}

///|
fn is_plain_row(data : Bytes, at : Int32) -> Bool {
  starts_with(data, at, b"<row") && is_open_name_end(data, at + 4)
}

///|
fn is_row_start(data : Bytes, at : Int32) -> Bool {
  if is_plain_row(data, at) {
    return true
  }
  if !starts_with(data, at, b"<") ||
    starts_with(data, at, b"</") ||
    starts_with(data, at, b"<!") ||
    starts_with(data, at, b"<?") {
    return false
  }
  let token = tag_token(data, at)
  token.has_suffix(":row") && !token.has_prefix("/")
}

///|
fn row_element_end(data : Bytes, at : Int32) -> Int32? {
  guard tag_end(data, at) is Some(start_end) else { return None }
  if start_end >= 2 && data[start_end - 2] == b'/' {
    return Some(start_end)
  }
  let token = if is_plain_row(data, at) { "row" } else { tag_token(data, at) }
  let open_prefix = @utf8.encode("<" + token)
  let close_prefix = @utf8.encode("</" + token)
  let mut depth = 0
  let mut cursor = start_end
  while cursor < data.length() {
    guard find_from(data, b"<", cursor) is Some(lt) else { return None }
    guard complete_markup_end(data, lt) is Some(end) else { return None }
    if starts_with(data, lt, b"<!--") ||
      starts_with(data, lt, b"<?") ||
      starts_with(data, lt, b"<![CDATA[") {
      cursor = end
      continue
    }
    if starts_with(data, lt, close_prefix) &&
      is_close_name_end(data, lt + close_prefix.length(), end) {
      if depth == 0 {
        return Some(end)
      }
      depth -= 1
      cursor = end
      continue
    }
    if starts_with(data, lt, open_prefix) &&
      is_open_name_end(data, lt + open_prefix.length()) &&
      !(end >= 2 && data[end - 2] == b'/') {
      depth += 1
    }
    cursor = end
  }
  None
}
