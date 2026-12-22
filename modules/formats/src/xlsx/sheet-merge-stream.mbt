///|
priv enum MergedWriteKind {
  ReplaceValue(Value, Int32?)
  UpdateFormulaCache(Value)
}

///|
priv struct MergedWriteCell {
  row : Int32
  column : Int32
  address : String
  kind : MergedWriteKind
}

///|
priv enum MergePhase {
  Prefix
  ExpandSelfClosingSheetData
  Rows
  InUntouchedRow
  InEditedRow(Int32)
  ExpandSelfClosingRow(Int32, Bytes)
  EmitPendingRows
  EmitPendingCells
  Suffix
  Done
}

///|
const MergeChunkLimit : Int32 = 262144

///|
/// Bounded streaming merger for a worksheet XML part.
/// Never allocates the full worksheet XML bytes or DOM tree.
priv struct SheetMergeStream {
  mut stream : @archive.EntryStream?
  edits : Array[MergedWriteCell]
  dimension_bounds : Range?
  mut edit_idx : Int32
  mut carry : Bytes
  mut carry_at : Int32
  mut source_eof : Bool
  mut phase : MergePhase
  mut prefix : String
  mut sml_prefixes : Set[String]
  mut row_sml_prefixes : Set[String]
  mut row_cell_prefix : String
  mut row_tag : String
  mut active_row_close_prefix : Bytes
  mut row_depth : Int32
  mut prefix_depth : Int32
  mut root_seen : Bool
  mut sheet_depth : Int32
  mut data_close : String
  mut prev_row : Int32
  mut prev_col : Int32
  mut open_pending_row : Int32
  mut pending_rows_limit : Int32
  mut pending_cells_row : Int32
  mut pending_cells_limit : Int32
  mut emit_after_bytes : Bytes
  mut after_pending : MergePhase
  mut out : Array[Byte]
  mut out_pos : Int32
  mut pending_xml : Bytes
  mut pending_xml_pos : Int32
  mut copy_carry_remaining : Int32
  cell_parts : Array[CellStreamPart]
  mut cell_part_idx : Int32
  mut cell_part_end : Int32
  mut cancelled : Bool
}

///|
fn SheetMergeStream::new(
  opc : @opc.Package,
  part : String,
  edits : Array[MergedWriteCell],
  dimension_bounds~ : Range? = None,
) -> SheetMergeStream raise @failure.Failure {
  let sorted = edits.copy()
  sorted.sort_by((a, b) => {
    if a.row == b.row {
      a.column.compare(b.column)
    } else {
      a.row.compare(b.row)
    }
  })
  {
    stream: Some(opc.open_entry_stream(part)),
    edits: sorted,
    dimension_bounds,
    edit_idx: 0,
    carry: b"",
    carry_at: 0,
    source_eof: false,
    phase: Prefix,
    prefix: "",
    sml_prefixes: Set([]),
    row_sml_prefixes: Set([]),
    row_cell_prefix: "",
    row_tag: "row",
    active_row_close_prefix: b"</row",
    row_depth: 0,
    prefix_depth: 0,
    root_seen: false,
    sheet_depth: 0,
    data_close: "</sheetData>",
    prev_row: 0,
    prev_col: 0,
    open_pending_row: 0,
    pending_rows_limit: 0,
    pending_cells_row: 0,
    pending_cells_limit: 0,
    emit_after_bytes: b"",
    after_pending: Rows,
    out: [],
    out_pos: 0,
    pending_xml: b"",
    pending_xml_pos: 0,
    copy_carry_remaining: 0,
    cell_parts: [],
    cell_part_idx: 0,
    cell_part_end: 0,
    cancelled: false,
  }
}

///|
fn SheetMergeStream::replacement(
  self : SheetMergeStream,
) -> @archive.StreamReplacement {
  {
    next_chunk: () => self.next_chunk(),
    cancel: () => self.cancel(),
    verifies_original: true,
  }
}

///|
fn SheetMergeStream::cancel(self : SheetMergeStream) -> Unit {
  self.cancelled = true
  self.stream = None
  self.carry = b""
  self.carry_at = 0
  self.emit_after_bytes = b""
  self.out = []
  self.out_pos = 0
  self.pending_xml = b""
  self.pending_xml_pos = 0
  self.copy_carry_remaining = 0
  self.phase = Done
}

///|
fn SheetMergeStream::queue_carry_span(
  self : SheetMergeStream,
  end : Int32,
) -> Unit {
  let avail = end - self.carry_at
  if avail <= 0 {
    return
  }
  let space = (MergeChunkLimit - self.out_len()).max(0)
  let take = avail.min(space)
  if take > 0 {
    self.emit_bytes(self.carry[self.carry_at:self.carry_at + take])
    self.carry_at += take
  }
  self.copy_carry_remaining = avail - take
}

///|
fn SheetMergeStream::flush_copy_carry(self : SheetMergeStream) -> Bool {
  if self.copy_carry_remaining <= 0 {
    return false
  }
  let space = MergeChunkLimit - self.out_len()
  if space <= 0 {
    return true
  }
  let take = self.copy_carry_remaining.min(space)
  self.emit_bytes(self.carry[self.carry_at:self.carry_at + take])
  self.carry_at += take
  self.copy_carry_remaining -= take
  true
}

///|
fn SheetMergeStream::flush_cell_parts(self : SheetMergeStream) -> Bool {
  if self.cell_part_idx >= self.cell_parts.length() {
    if !self.cell_parts.is_empty() {
      self.cell_parts.clear()
      self.cell_part_idx = 0
      self.carry_at = self.cell_part_end
    }
    return false
  }
  let part = self.cell_parts[self.cell_part_idx]
  self.cell_part_idx += 1
  match part {
    Literal(bytes) => self.queue_xml_bytes(bytes)
    CarrySpan(start, end) => {
      self.carry_at = start
      self.queue_carry_span(end)
    }
  }
  true
}

///|
fn SheetMergeStream::out_len(self : SheetMergeStream) -> Int32 {
  self.out.length() - self.out_pos
}

///|
fn SheetMergeStream::queue_xml_bytes(
  self : SheetMergeStream,
  bytes : Bytes,
) -> Unit {
  if bytes.length() == 0 {
    return
  }
  let space = MergeChunkLimit - self.out_len()
  if space >= bytes.length() {
    self.emit_bytes(bytes[:])
    return
  }
  if space > 0 {
    self.emit_bytes(bytes[:space])
    self.pending_xml = bytes[space:].to_owned()
    self.pending_xml_pos = 0
  } else {
    self.pending_xml = bytes
    self.pending_xml_pos = 0
  }
}

///|
fn SheetMergeStream::queue_xml_str(self : SheetMergeStream, s : String) -> Unit {
  self.queue_xml_bytes(@utf8.encode(s))
}

///|
fn SheetMergeStream::flush_pending_xml(self : SheetMergeStream) -> Bool {
  let rem = self.pending_xml.length() - self.pending_xml_pos
  if rem <= 0 {
    self.pending_xml = b""
    self.pending_xml_pos = 0
    return false
  }
  let space = MergeChunkLimit - self.out_len()
  if space <= 0 {
    return true
  }
  let take = rem.min(space)
  self.emit_bytes(
    self.pending_xml[self.pending_xml_pos:self.pending_xml_pos + take],
  )
  self.pending_xml_pos += take
  if self.pending_xml_pos >= self.pending_xml.length() {
    self.pending_xml = b""
    self.pending_xml_pos = 0
  }
  true
}

///|
fn SheetMergeStream::emit_bytes(
  self : SheetMergeStream,
  bytes : BytesView,
) -> Unit {
  for i in 0..<bytes.length() {
    self.out.push(bytes[i])
  }
}

///|
fn SheetMergeStream::emit_str(self : SheetMergeStream, s : String) -> Unit {
  self.emit_bytes(@utf8.encode(s)[:])
}

///|
fn SheetMergeStream::drain_out(self : SheetMergeStream) -> Bytes {
  let avail = self.out_len()
  if avail <= 0 {
    self.out = []
    self.out_pos = 0
    return b""
  }
  if self.pending_xml_pos > 0 {
    if self.pending_xml_pos >= self.pending_xml.length() {
      self.pending_xml = b""
    } else {
      self.pending_xml = self.pending_xml[self.pending_xml_pos:].to_owned()
    }
    self.pending_xml_pos = 0
  }
  let buffered = self.out.length() + self.pending_xml.length()
  @archive.measure_reader_payload(output_buffer=buffered)
  let n = avail.min(MergeChunkLimit)
  let out = FixedArray::make(n, b'\x00')
  let start = self.out_pos
  for i in 0..<n {
    out[i] = self.out[start + i]
  }
  let next_pos = start + n
  if next_pos >= self.out.length() {
    self.out = []
    self.out_pos = 0
  } else {
    let rem = self.out.length() - next_pos
    let compacted : Array[Byte] = Array::make(rem, b'\x00')
    for i in 0..<rem {
      compacted[i] = self.out[next_pos + i]
    }
    self.out = compacted
    self.out_pos = 0
  }
  Bytes::from_array(out)
}

///|
fn SheetMergeStream::fill_carry(
  self : SheetMergeStream,
) -> Unit raise @failure.Failure {
  guard !self.source_eof && self.stream is Some(stream) else { return }
  // EntryStream::pull reads source BEFORE mutating state, safe for range retry.
  let (chunk, done) = stream.pull()
  if done {
    self.source_eof = true
    self.stream = None
  }
  if chunk.length() == 0 {
    return
  }
  if self.carry_at == 0 {
    self.carry = self.carry + chunk
  } else if self.carry_at >= self.carry.length() {
    self.carry = chunk
    self.carry_at = 0
  } else {
    self.carry = self.carry[self.carry_at:].to_owned() + chunk
    self.carry_at = 0
  }
}

///|
fn SheetMergeStream::next_chunk(
  self : SheetMergeStream,
) -> (Bytes, Bool) raise @failure.Failure {
  guard !self.cancelled else {
    @failure.reject("invalid-operation", "Worksheet merge stream was cancelled")
  }
  while self.out_len() < MergeChunkLimit &&
        (
          !(self.phase is Done) ||
          self.copy_carry_remaining > 0 ||
          self.pending_xml_pos < self.pending_xml.length() ||
          self.cell_part_idx < self.cell_parts.length()
        ) {
    let progressed = self.step()
    if !progressed {
      if self.source_eof {
        if !(self.phase is Done) {
          @failure.reject(
            "malformed-xlsx", "Worksheet XML ended before all sparse edits were merged",
          )
        }
        break
      }
      self.fill_carry()
    }
  }
  if self.phase is Done && self.edit_idx < self.edits.length() {
    @failure.reject(
      "malformed-xlsx", "Worksheet XML ended before all sparse edits were merged",
    )
  }
  let chunk = self.drain_out()
  let done = self.phase is Done &&
    self.out_len() == 0 &&
    self.copy_carry_remaining == 0 &&
    self.pending_xml_pos >= self.pending_xml.length() &&
    self.cell_part_idx >= self.cell_parts.length()
  (chunk, done)
}

///|
fn SheetMergeStream::step(
  self : SheetMergeStream,
) -> Bool raise @failure.Failure {
  if self.flush_copy_carry() ||
    self.flush_pending_xml() ||
    self.flush_cell_parts() {
    return true
  }
  match self.phase {
    Done => false
    Prefix => self.step_prefix()
    ExpandSelfClosingSheetData => {
      if self.out_len() >= MergeChunkLimit {
        return true
      }
      self.carry_at += 2
      self.emit_bytes(b">")
      self.queue_pending_rows(2147483647, Suffix, @utf8.encode(self.data_close))
      true
    }
    Rows => self.step_rows()
    InUntouchedRow => self.step_untouched_row()
    InEditedRow(row_num) => self.step_edited_row(row_num)
    ExpandSelfClosingRow(row_num, close_bytes) => {
      if self.out_len() >= MergeChunkLimit {
        return true
      }
      self.carry_at += 2
      self.emit_bytes(b">")
      self.queue_pending_cells(row_num, 2147483647, Rows, close_bytes)
      true
    }
    EmitPendingRows => self.step_emit_pending_rows()
    EmitPendingCells => self.step_emit_pending_cells()
    Suffix => {
      let avail = self.carry.length() - self.carry_at
      if avail > 0 {
        let take = avail.min((MergeChunkLimit - self.out_len()).max(1))
        self.emit_bytes(self.carry[self.carry_at:self.carry_at + take])
        self.carry_at += take
        if self.carry_at >= self.carry.length() {
          self.carry = b""
          self.carry_at = 0
        }
        return true
      }
      if self.source_eof {
        guard self.edit_idx >= self.edits.length() else {
          @failure.reject(
            "malformed-xlsx", "Worksheet XML ended before all sparse edits were merged",
          )
        }
        self.phase = Done
        return true
      }
      false
    }
  }
}

///|
fn SheetMergeStream::queue_pending_rows(
  self : SheetMergeStream,
  max_row : Int32,
  after : MergePhase,
  after_bytes : Bytes,
) -> Unit {
  self.open_pending_row = 0
  self.pending_rows_limit = max_row
  self.after_pending = after
  self.emit_after_bytes = after_bytes
  self.phase = EmitPendingRows
}

///|
fn SheetMergeStream::queue_pending_cells(
  self : SheetMergeStream,
  row_num : Int32,
  max_col : Int32,
  after : MergePhase,
  after_bytes : Bytes,
) -> Unit {
  self.pending_cells_row = row_num
  self.pending_cells_limit = max_col
  self.after_pending = after
  self.emit_after_bytes = after_bytes
  self.phase = EmitPendingCells
}

///|
fn SheetMergeStream::step_emit_pending_rows(
  self : SheetMergeStream,
) -> Bool raise @failure.Failure {
  if self.open_pending_row > 0 {
    let row_num = self.open_pending_row
    let mut progressed = false
    while self.edit_idx < self.edits.length() &&
          self.edits[self.edit_idx].row == row_num {
      if self.out_len() >= MergeChunkLimit {
        return true
      }
      let edit = self.edits[self.edit_idx]
      self.edit_idx += 1
      progressed = true
      match edit.kind {
        ReplaceValue(Blank, None) => ()
        _ => self.queue_xml_str(format_new_cell(edit, self.prefix))
      }
    }
    if self.edit_idx >= self.edits.length() ||
      self.edits[self.edit_idx].row != row_num {
      if self.pending_xml_pos < self.pending_xml.length() {
        return true
      }
      self.emit_str("</\{self.row_tag}>")
      self.open_pending_row = 0
      progressed = true
    }
    return progressed
  }
  while self.edit_idx < self.edits.length() &&
        self.edits[self.edit_idx].row <= self.pending_rows_limit {
    if self.out_len() >= MergeChunkLimit {
      return true
    }
    let row_num = self.edits[self.edit_idx].row
    let mut scan = self.edit_idx
    let mut has_content = false
    while scan < self.edits.length() && self.edits[scan].row == row_num {
      if !(self.edits[scan].kind is ReplaceValue(Blank, None)) {
        has_content = true
        break
      }
      scan += 1
    }
    if !has_content {
      self.edit_idx = scan
      continue
    }
    self.emit_str("<\{self.row_tag} r=\"\{row_num}\">")
    self.open_pending_row = row_num
    return true
  }
  if self.pending_xml_pos < self.pending_xml.length() {
    return true
  }
  if self.emit_after_bytes.length() > 0 {
    self.queue_xml_bytes(self.emit_after_bytes)
    self.emit_after_bytes = b""
  }
  self.phase = self.after_pending
  true
}

///|
fn SheetMergeStream::step_emit_pending_cells(
  self : SheetMergeStream,
) -> Bool raise @failure.Failure {
  while self.edit_idx < self.edits.length() &&
        self.edits[self.edit_idx].row == self.pending_cells_row &&
        self.edits[self.edit_idx].column <= self.pending_cells_limit {
    if self.out_len() >= MergeChunkLimit {
      return true
    }
    let edit = self.edits[self.edit_idx]
    self.edit_idx += 1
    match edit.kind {
      ReplaceValue(Blank, None) => ()
      _ => self.queue_xml_str(format_new_cell(edit, self.row_cell_prefix))
    }
  }
  if self.pending_xml_pos < self.pending_xml.length() {
    return true
  }
  if self.emit_after_bytes.length() > 0 {
    self.queue_xml_bytes(self.emit_after_bytes)
    self.emit_after_bytes = b""
  }
  self.phase = self.after_pending
  true
}

///|
fn SheetMergeStream::step_prefix(
  self : SheetMergeStream,
) -> Bool raise @failure.Failure {
  let search = self.carry_at
  while search < self.carry.length() {
    guard find_from(self.carry, b"<", search) is Some(lt) else {
      if self.carry.length() > self.carry_at {
        self.queue_carry_span(self.carry.length())
        return true
      }
      return false
    }
    if lt > self.carry_at {
      self.queue_carry_span(lt)
      return true
    }
    guard complete_markup_end(self.carry, lt) is Some(end) else {
      guard self.carry.length() - self.carry_at <= RowBlockBudget else {
        @failure.reject(
          "limit-exceeded", "Worksheet prefix markup exceeds budget",
        )
      }
      return false
    }
    if starts_with(self.carry, lt, b"<!--") ||
      starts_with(self.carry, lt, b"<?") ||
      starts_with(self.carry, lt, b"<![CDATA[") {
      self.queue_carry_span(end)
      return true
    }
    if starts_with(self.carry, lt, b"</") {
      if self.prefix_depth > 0 {
        self.prefix_depth -= 1
      }
      self.queue_carry_span(end)
      return true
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
      )
    } else if self.prefix_depth == 1 {
      if self.dimension_bounds is Some(bounds) &&
        (token == "dimension" || token.has_suffix(":dimension")) &&
        (
          self.sml_prefixes.is_empty() ||
          is_sml_tag(self.carry, lt, end, self.sml_prefixes)
        ) {
        let parts = build_dimension_stream_parts(self.carry, lt, end, bounds)
        self.cell_parts.clear()
        for part in parts {
          self.cell_parts.push(part)
        }
        self.cell_part_idx = 0
        self.cell_part_end = end
        if !is_self_closing {
          self.prefix_depth += 1
        }
        return true
      }
      if (token == "sheetData" || token.has_suffix(":sheetData")) &&
        (
          self.sml_prefixes.is_empty() ||
          is_sml_tag(self.carry, lt, end, self.sml_prefixes)
        ) {
        self.sml_prefixes = scope_sml_prefixes(
          self.carry,
          lt + 1,
          end,
          self.sml_prefixes,
        )
        if token.contains(":") {
          let mut prefix = ""
          for ch in token {
            if ch == ':' {
              break
            }
            prefix = prefix + "\{ch}"
          }
          self.prefix = prefix + ":"
          self.row_tag = prefix + ":row"
          self.active_row_close_prefix = @utf8.encode("</" + prefix + ":row")
          self.data_close = "</" + prefix + ":sheetData>"
        }
        self.sheet_depth = 0
        if is_self_closing {
          if self.edit_idx < self.edits.length() {
            self.queue_carry_span(end - 2)
            self.phase = ExpandSelfClosingSheetData
          } else {
            self.queue_carry_span(end)
            self.phase = Suffix
          }
        } else {
          self.queue_carry_span(end)
          self.phase = Rows
        }
        return true
      }
    }
    if !is_self_closing {
      self.prefix_depth += 1
    }
    self.queue_carry_span(end)
    return true
  }
  false
}

///|
fn SheetMergeStream::step_rows(
  self : SheetMergeStream,
) -> Bool raise @failure.Failure {
  let cursor = self.carry_at
  while cursor < self.carry.length() {
    guard find_from(self.carry, b"<", cursor) is Some(at) else {
      if self.carry.length() > self.carry_at {
        self.queue_carry_span(self.carry.length())
        return true
      }
      return false
    }
    if at > self.carry_at {
      self.queue_carry_span(at)
      return true
    }
    guard complete_markup_end(self.carry, at) is Some(end) else {
      guard self.carry.length() - self.carry_at <= RowBlockBudget else {
        @failure.reject("limit-exceeded", "Worksheet markup tag exceeds budget")
      }
      return false
    }
    if starts_with(self.carry, at, b"<!--") ||
      starts_with(self.carry, at, b"<?") ||
      starts_with(self.carry, at, b"<![CDATA[") {
      self.queue_carry_span(end)
      return true
    }
    if starts_with(self.carry, at, b"</") {
      if self.sheet_depth == 0 && is_sheet_data_end(self.carry, at) {
        if self.edit_idx < self.edits.length() {
          self.queue_pending_rows(2147483647, Rows, b"")
        } else {
          self.queue_carry_span(end)
          self.phase = Suffix
        }
        return true
      }
      if self.sheet_depth > 0 {
        self.sheet_depth -= 1
      }
      self.queue_carry_span(end)
      return true
    }
    if self.sheet_depth == 0 &&
      is_row_start(self.carry, at) &&
      (
        self.sml_prefixes.is_empty() ||
        is_sml_tag(self.carry, at, end, self.sml_prefixes)
      ) {
      let row_scope = scope_sml_prefixes(
        self.carry,
        at + 1,
        end,
        self.sml_prefixes,
      )
      self.row_sml_prefixes = row_scope
      let actual_tag = tag_token(self.carry, at)
      self.row_cell_prefix = resolve_row_cell_prefix(
        row_scope,
        actual_tag,
        self.prefix,
      )
      let row_num = parse_row_number(self.carry, at, self.prev_row)
      if self.edit_idx < self.edits.length() &&
        self.edits[self.edit_idx].row < row_num {
        self.queue_pending_rows(row_num - 1, Rows, b"")
        return true
      }
      self.active_row_close_prefix = @utf8.encode("</" + actual_tag)
      self.prev_row = row_num
      let is_self_closing = end >= 2 && self.carry[end - 2] == b'/'
      let has_edit = self.edit_idx < self.edits.length() &&
        self.edits[self.edit_idx].row == row_num
      if !has_edit {
        self.queue_carry_span(end)
        if !is_self_closing {
          self.row_depth = 0
          self.phase = InUntouchedRow
        }
        return true
      }
      self.prev_col = 0
      if is_self_closing {
        self.queue_carry_span(end - 2)
        self.phase = ExpandSelfClosingRow(
          row_num,
          @utf8.encode("</" + actual_tag + ">"),
        )
        return true
      }
      self.queue_carry_span(end)
      self.row_depth = 0
      self.phase = InEditedRow(row_num)
      return true
    }
    if !(end >= 2 && self.carry[end - 2] == b'/') {
      self.sheet_depth += 1
    }
    self.queue_carry_span(end)
    return true
  }
  false
}

///|
fn SheetMergeStream::step_untouched_row(
  self : SheetMergeStream,
) -> Bool raise @failure.Failure {
  guard find_from(self.carry, b"<", self.carry_at) is Some(at) else {
    if self.carry.length() > self.carry_at {
      self.queue_carry_span(self.carry.length())
      return true
    }
    return false
  }
  if at > self.carry_at {
    self.queue_carry_span(at)
    return true
  }
  guard complete_markup_end(self.carry, at) is Some(end) else {
    guard self.carry.length() - self.carry_at <= RowBlockBudget else {
      @failure.reject("limit-exceeded", "Worksheet row markup exceeds budget")
    }
    return false
  }
  if starts_with(self.carry, at, b"<!--") ||
    starts_with(self.carry, at, b"<?") ||
    starts_with(self.carry, at, b"<![CDATA[") {
    self.queue_carry_span(end)
    return true
  }
  if starts_with(self.carry, at, b"</") {
    let closes = self.row_depth == 0 &&
      starts_with(self.carry, at, self.active_row_close_prefix) &&
      is_close_name_end(
        self.carry,
        at + self.active_row_close_prefix.length(),
        end,
      )
    self.queue_carry_span(end)
    if closes {
      self.phase = Rows
    } else if self.row_depth > 0 {
      self.row_depth -= 1
    }
    return true
  }
  if !(end >= 2 && self.carry[end - 2] == b'/') {
    self.row_depth += 1
  }
  self.queue_carry_span(end)
  true
}

///|
fn SheetMergeStream::step_edited_row(
  self : SheetMergeStream,
  row_num : Int32,
) -> Bool raise @failure.Failure {
  guard find_from(self.carry, b"<", self.carry_at) is Some(at) else {
    if self.carry.length() > self.carry_at {
      self.queue_carry_span(self.carry.length())
      return true
    }
    return false
  }
  if at > self.carry_at {
    self.queue_carry_span(at)
    return true
  }
  guard complete_markup_end(self.carry, at) is Some(end) else {
    guard self.carry.length() - self.carry_at <= RowBlockBudget else {
      @failure.reject("limit-exceeded", "Worksheet cell markup exceeds budget")
    }
    return false
  }
  if starts_with(self.carry, at, b"<!--") ||
    starts_with(self.carry, at, b"<?") ||
    starts_with(self.carry, at, b"<![CDATA[") {
    self.queue_carry_span(end)
    return true
  }
  if self.row_depth > 0 {
    if starts_with(self.carry, at, b"</") {
      self.row_depth -= 1
    } else if !(end >= 2 && self.carry[end - 2] == b'/') {
      self.row_depth += 1
    }
    self.queue_carry_span(end)
    return true
  }
  if starts_with(self.carry, at, self.active_row_close_prefix) &&
    is_close_name_end(
      self.carry,
      at + self.active_row_close_prefix.length(),
      end,
    ) {
    if self.edit_idx < self.edits.length() &&
      self.edits[self.edit_idx].row == row_num {
      self.queue_pending_cells(row_num, 2147483647, InEditedRow(row_num), b"")
    } else {
      self.queue_carry_span(end)
      self.phase = Rows
    }
    return true
  }
  if is_cell_start(self.carry, at) &&
    (
      self.row_sml_prefixes.is_empty() ||
      is_sml_tag(self.carry, at, end, self.row_sml_prefixes)
    ) {
    guard cell_element_end(self.carry, at) is Some(cell_end) else {
      guard self.carry.length() - self.carry_at <= RowBlockBudget else {
        @failure.reject("limit-exceeded", "Worksheet cell exceeds cache budget")
      }
      return false
    }
    let raw_cell = self.carry[at:cell_end].to_owned()
    let col = parse_cell_column(raw_cell, self.prev_col)
    if self.edit_idx < self.edits.length() &&
      self.edits[self.edit_idx].row == row_num &&
      self.edits[self.edit_idx].column < col {
      self.queue_pending_cells(row_num, col - 1, InEditedRow(row_num), b"")
      return true
    }
    self.prev_col = col
    if self.edit_idx < self.edits.length() &&
      self.edits[self.edit_idx].row == row_num &&
      self.edits[self.edit_idx].column == col {
      let edit = self.edits[self.edit_idx]
      self.edit_idx += 1
      let parts = build_cell_stream_parts(
        self.carry,
        at,
        cell_end,
        edit,
        self.row_cell_prefix,
        sml_prefixes=self.row_sml_prefixes,
      )
      self.cell_parts.clear()
      for p in parts {
        self.cell_parts.push(p)
      }
      self.cell_part_idx = 0
      self.cell_part_end = cell_end
      ignore(self.flush_cell_parts())
    } else {
      self.queue_carry_span(cell_end)
    }
    return true
  }
  // Only flush remaining pending cells at an SML <extLst> boundary; pass foreign elements through.
  let opens_nested = !starts_with(self.carry, at, b"</") &&
    !(end >= 2 && self.carry[end - 2] == b'/')
  let is_sml_ext = local_xml_name(tag_token(self.carry, at)) == "extLst" &&
    (
      self.row_sml_prefixes.is_empty() ||
      is_sml_tag(self.carry, at, end, self.row_sml_prefixes)
    )
  if is_sml_ext &&
    self.edit_idx < self.edits.length() &&
    self.edits[self.edit_idx].row == row_num {
    self.queue_pending_cells(row_num, 2147483647, InEditedRow(row_num), b"")
    return true
  }
  if opens_nested {
    self.row_depth = 1
  }
  self.queue_carry_span(end)
  true
}
