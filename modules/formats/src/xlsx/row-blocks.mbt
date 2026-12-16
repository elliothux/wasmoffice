///|
priv struct RowBlock {
  first : Int32
  mut last : Int32
  mut xml : Bytes?
}

///|
struct RowBlocks {
  part : String
  mut stream : @archive.EntryStream?
  mut carry : Bytes
  mut prefix : Bytes
  mut prefix_done : Bool
  mut data_closed : Bool
  mut suffix : Bytes
  blocks : Array[RowBlock]
  mut indexed_rows : Int32
  mut complete : Bool
  mut focus : Int32
  mut data_close : String
  mut sheet_close : String
}

///|
const RowBlockRows : Int32 = 256

///|
const RowBlockBudget : Int32 = 1048576

///|
fn Session::open_row_blocks(
  self : Session,
  part : String,
) -> Unit raise @failure.Failure {
  self.row_blocks = Some({
    part,
    stream: Some(self.opc.open_entry_stream(part)),
    carry: b"",
    prefix: b"",
    prefix_done: false,
    data_closed: false,
    suffix: b"",
    blocks: [],
    indexed_rows: 0,
    complete: false,
    focus: 1,
    data_close: "</sheetData>",
    sheet_close: "</worksheet>",
  })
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
/// Inflates toward `target`. `None` reads the entry to the end for an edit.
/// A viewport that is still behind the target reports `row-index-required`.
pub fn Session::pump_rows(
  self : Session,
  target : Int32?,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) && !blocks.complete else { return }
  let goal = target.unwrap_or(2147483647)
  blocks.focus = goal
  if blocks.indexed_rows >= goal &&
    goal > 0 &&
    !row_is_resident(blocks, goal.min(blocks.indexed_rows)) {
    self.rewind_rows(blocks, goal)
  }
  let mut steps = 0
  while !blocks.complete && blocks.indexed_rows < goal && steps < 8 {
    blocks.pull()
    steps += 1
  }
  if blocks.indexed_rows > 0 || blocks.complete {
    self.install_row_window(full=false)
  }
  if !blocks.complete && blocks.indexed_rows < goal {
    @failure.reject(
      "row-index-required",
      "Row index required",
      part=blocks.indexed_rows.to_string(),
      offset=goal,
    )
  }
  if blocks.complete {
    self.calculate_loaded()
  }
}

///|
pub fn Session::finish_row_blocks(
  self : Session,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) else { return }
  let index = self.sheet_index_loaded(blocks.part)
  if blocks.complete && !self.sheets[index].deferred {
    return
  }
  if blocks.complete && blocks_resident(blocks) {
    self.sheets[index] = { ..self.sheets[index], deferred: false, }
    self.calculate_loaded()
    return
  }
  let stream = self.opc.open_entry_stream(blocks.part)
  let mut exact = b""
  for ;; {
    let (chunk, done) = stream.pull()
    exact = exact + chunk
    if done {
      break
    }
  }
  self.install_sheet_bytes(index, exact, deferred=false)
  blocks.complete = true
  blocks.stream = None
  blocks.carry = b""
  for block in blocks.blocks {
    block.xml = None
  }
  self.calculate_loaded()
}

///|
fn RowBlocks::pull(self : RowBlocks) -> Unit raise @failure.Failure {
  guard self.stream is Some(stream) else {
    self.complete = true
    return
  }
  let (chunk, done) = stream.pull()
  self.carry = self.carry + chunk
  self.scan()
  if done {
    if !self.data_closed {
      self.suffix = self.suffix + self.carry
      self.carry = b""
    }
    self.complete = true
    self.stream = None
  }
}

///|
fn RowBlocks::scan(self : RowBlocks) -> Unit {
  for ;; {
    if !self.prefix_done {
      guard self.take_prefix() else { break }
    } else if self.data_closed {
      self.suffix = self.suffix + self.carry
      self.carry = b""
      break
    } else {
      guard self.take_row() else { break }
    }
  }
}

///|
fn RowBlocks::take_prefix(self : RowBlocks) -> Bool {
  guard find_from(self.carry, b"<sheetData", 0) is Some(at) else {
    self.keep_tail(b"<sheetData".length())
    false
  }
  guard tag_end(self.carry, at) is Some(end) else { false }
  let token = tag_token(self.carry, at)
  if token.contains(":") {
    let mut prefix = ""
    for ch in token {
      if ch == ':' {
        break
      }
      prefix = prefix + "\{ch}"
    }
    self.data_close = "</" + prefix + ":sheetData>"
    self.sheet_close = "</" + prefix + ":worksheet>"
  }
  self.prefix = self.prefix + self.carry[:end].to_owned()
  let closed = self.carry[end - 2] == b'/'
  self.carry = self.carry[end:].to_owned()
  self.prefix_done = true
  if closed {
    self.data_closed = true
  }
  true
}

///|
fn RowBlocks::keep_tail(self : RowBlocks, width : Int32) -> Unit {
  if self.carry.length() <= width {
    return
  }
  let cut = self.carry.length() - width
  self.prefix = self.prefix + self.carry[:cut].to_owned()
  self.carry = self.carry[cut:].to_owned()
}

///|
fn RowBlocks::take_row(self : RowBlocks) -> Bool {
  let mut cursor = 0
  while cursor < self.carry.length() {
    guard find_from(self.carry, b"<", cursor) is Some(at) else {
      self.carry = b""
      return false
    }
    if self.carry.length() - at < 2 {
      self.carry = self.carry[at:].to_owned()
      return false
    }
    if is_sheet_data_end(self.carry, at) {
      guard tag_end(self.carry, at) is Some(_) else {
        self.carry = self.carry[at:].to_owned()
        return false
      }
      self.suffix = self.carry[at:].to_owned()
      self.carry = b""
      self.data_closed = true
      return true
    }
    if is_row_start(self.carry, at) {
      guard row_element_end(self.carry, at) is Some(end) else {
        self.carry = self.carry[at:].to_owned()
        return false
      }
      let row = self.carry[at:end].to_owned()
      self.carry = self.carry[end:].to_owned()
      self.push_row(row)
      return true
    }
    cursor = at + 1
  }
  self.carry = b""
  false
}

///|
fn RowBlocks::push_row(self : RowBlocks, row : Bytes) -> Unit {
  self.indexed_rows += 1
  let number = self.indexed_rows
  if self.blocks.is_empty() ||
    self.blocks[self.blocks.length() - 1].last -
    self.blocks[self.blocks.length() - 1].first +
    1 >=
    RowBlockRows {
    self.blocks.push({ first: number, last: number, xml: Some(row), })
  } else {
    let block = self.blocks[self.blocks.length() - 1]
    block.last = number
    block.xml = Some(block.xml.unwrap_or(b"") + row)
  }
  self.evict()
}

///|
fn RowBlocks::evict(self : RowBlocks) -> Unit {
  let mut used = 0
  for block in self.blocks {
    used += block.xml.map(bytes => bytes.length()).unwrap_or(0)
  }
  while used > RowBlockBudget {
    let mut choice = -1
    let mut distance = -1
    for index, block in self.blocks {
      guard block.xml is Some(_) else { continue }
      if index == self.blocks.length() - 1 {
        continue
      }
      let middle = (block.first + block.last) / 2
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
      break
    }
    used -= self.blocks[choice].xml.unwrap().length()
    self.blocks[choice].xml = None
  }
}

///|
fn Session::install_row_window(
  self : Session,
  full~ : Bool,
) -> Unit raise @failure.Failure {
  guard self.row_blocks is Some(blocks) else { return }
  guard blocks.prefix_done else { return }
  let index = self.sheet_index_loaded(blocks.part)
  if blocks.complete && blocks.suffix.length() > 0 && blocks_resident(blocks) {
    let mut rows = b""
    for block in blocks.blocks {
      rows = rows + block.xml.unwrap_or(b"")
    }
    self.install_sheet_bytes(
      index,
      blocks.prefix + rows + blocks.suffix,
      deferred=!full,
    )
    return
  }
  guard resident_rows(blocks) is Some(rows) else { return }
  let closing = if blocks.data_closed {
    blocks.suffix
  } else {
    @utf8.encode(blocks.data_close + blocks.sheet_close)
  }
  self.install_sheet_bytes(
    index,
    blocks.prefix + rows + closing,
    deferred=!full,
  )
}

///|
fn row_is_resident(blocks : RowBlocks, goal : Int32) -> Bool {
  for block in blocks.blocks {
    if goal >= block.first && goal <= block.last {
      return block.xml is Some(_)
    }
  }
  false
}

///|
fn resident_rows(blocks : RowBlocks) -> Bytes? {
  let mut start = 0
  for index, block in blocks.blocks {
    if block.xml is None {
      start = index + 1
    }
  }
  if start >= blocks.blocks.length() {
    return None
  }
  let mut rows = b""
  for index in start..<blocks.blocks.length() {
    match blocks.blocks[index].xml {
      Some(xml) => rows = rows + xml
      None => return None
    }
  }
  Some(rows)
}

///|
fn Session::rewind_rows(
  self : Session,
  blocks : RowBlocks,
  goal : Int32,
) -> Unit raise @failure.Failure {
  blocks.stream = Some(self.opc.open_entry_stream(blocks.part))
  blocks.carry = b""
  blocks.prefix = b""
  blocks.prefix_done = false
  blocks.data_closed = false
  blocks.suffix = b""
  blocks.blocks.clear()
  blocks.indexed_rows = 0
  blocks.complete = false
  blocks.focus = goal
  blocks.data_close = "</sheetData>"
  blocks.sheet_close = "</worksheet>"
  self.calculation = None
}

///|
fn Session::calculate_loaded(self : Session) -> Unit raise @failure.Failure {
  if self.row_blocks is Some(blocks) && !blocks.complete {
    self.calculation = None
    return
  }
  self.calculation = Some(self.calculate(self.sheets, None, [], self.workbook)) catch {
    @failure.Failure(code~, message~, ..) if code == "unsupported-formula" ||
      code == "formula-syntax" ||
      code == "invalid-address" ||
      code == "circular-reference" => {
      if self.read_only.is_empty() {
        self.read_only = message
      }
      None
    }
    error => raise error
  }
}

///|
fn blocks_resident(blocks : RowBlocks) -> Bool {
  blocks.blocks.all(block => block.xml is Some(_))
}

///|
fn Session::install_sheet_bytes(
  self : Session,
  index : Int32,
  bytes : Bytes,
  deferred~ : Bool,
) -> Unit raise @failure.Failure {
  let current = self.sheets[index]
  let document = @xml.Document::parse(
    bytes,
    current.id,
    self.budget.xml_depth,
    self.budget.entry_bytes,
  )
  let loaded = Sheet::read(
    current.id,
    current.name,
    current.state,
    document,
    self.strings,
    self.styles.length(),
  )
  self.sheets[index] = { ..loaded, deferred, }
}

///|
fn Session::sheet_index_loaded(
  self : Session,
  part : String,
) -> Int32 raise @failure.Failure {
  for index, sheet in self.sheets {
    if sheet.id == part {
      return index
    }
  }
  @failure.reject("invalid-sheet", "Unknown worksheet identity")
}

///|
fn Session::load_deferred_sheet(
  self : Session,
  index : Int32,
) -> Unit raise @failure.Failure {
  let current = self.sheets[index]
  guard current.deferred && current.cells.is_empty() else { return }
  let document = self.opc.xml(current.id)
  let loaded = Sheet::read(
    current.id,
    current.name,
    current.state,
    document,
    self.strings,
    self.styles.length(),
  )
  self.sheets[index] = loaded
}

///|
fn placeholder_sheet(
  id : String,
  name : String,
  state : String,
  strings : Array[(String, Bool)],
  style_count : Int32,
  depth : Int32,
  limit : Int32,
) -> Sheet raise @failure.Failure {
  let document = @xml.Document::parse(
    @utf8.encode(
      "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>",
    ),
    id,
    depth,
    limit,
  )
  {
    ..Sheet::read(id, name, state, document, strings, style_count),
    deferred: true,
  }
}

///|
fn find_from(data : Bytes, needle : Bytes, from : Int32) -> Int32? {
  if needle.is_empty() || from >= data.length() {
    return None
  }
  let last = data.length() - needle.length()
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
        data[end] != b' ' &&
        data[end] != b'>' &&
        data[end] != b'/' {
    end += 1
  }
  @utf8.decode(data[at + 1:end]) catch {
    _ => "sheetData"
  }
}

///|
fn is_sheet_data_end(data : Bytes, at : Int32) -> Bool {
  find_from(data, b"</sheetData", at) == Some(at) ||
  ({
    let token = tag_token(data, at)
    token.has_prefix("/") && token.has_suffix(":sheetData")
  })
}

///|
fn is_row_start(data : Bytes, at : Int32) -> Bool {
  let token = tag_token(data, at)
  (token == "row" || token.has_suffix(":row")) && !token.has_prefix("/")
}

///|
fn row_element_end(data : Bytes, at : Int32) -> Int32? {
  guard tag_end(data, at) is Some(start_end) else { return None }
  if start_end >= 2 && data[start_end - 2] == b'/' {
    return Some(start_end)
  }
  let token = tag_token(data, at)
  let close = @utf8.encode("</" + token + ">")
  find_from(data, close, start_end).map(found => found + close.length())
}
