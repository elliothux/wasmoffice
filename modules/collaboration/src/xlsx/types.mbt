///|
/// Core types, constants, A1 addressing helpers, and sheet-name escaping rules
/// for P48 collaborative XLSX engine.

///|
pub const ExcelMaxRows : Int32 = 1_048_576

///|
pub const ExcelMaxCols : Int32 = 16_384

///|
/// Default 32 MiB collaboration index memory budget.
pub const DefaultMaxIndexBytes : Int64 = 33_554_432L

///|
/// Error raised by collaborative XLSX operations.
#derive(Debug)
pub(all) suberror XlsxCollabError {
  XlsxCollabError(code~ : @protocol.CollabErrorCode, message~ : String)
}

///|
/// Sheet axis dimension.
#derive(Eq, Debug)
pub(all) enum AxisKind {
  Row
  Column
}

///|
pub fn AxisKind::max_limit(self : AxisKind) -> Int32 {
  match self {
    Row => ExcelMaxRows
    Column => ExcelMaxCols
  }
}

///|
pub fn AxisKind::as_str(self : AxisKind) -> String {
  match self {
    Row => "row"
    Column => "col"
  }
}

///|
/// Sparse stable axis identity.
/// - `Seed(seed, index)`: represents an initial axis member without per-cell CRDT entities.
/// - `Insert(op_id, offset)`: represents the `offset`-th member of an inserted run.
#derive(Eq, Debug)
pub(all) enum AxisId {
  Seed(seed~ : String, index~ : Int32)
  Insert(op_id~ : String, offset~ : Int32)
}

///|
pub fn AxisId::origin_key(self : AxisId) -> String {
  match self {
    Seed(seed~, ..) => "S:" + seed
    Insert(op_id~, ..) => "I:" + op_id
  }
}

///|
pub fn AxisId::offset_index(self : AxisId) -> Int32 {
  match self {
    Seed(index~, ..) => index
    Insert(offset~, ..) => offset
  }
}

///|
pub fn AxisId::key(self : AxisId) -> String {
  match self {
    Seed(seed~, index~) => "S:" + seed + ":" + index.to_string()
    Insert(op_id~, offset~) => "I:" + op_id + ":" + offset.to_string()
  }
}

///|
pub fn AxisId::with_offset(self : AxisId, new_offset : Int32) -> AxisId {
  match self {
    Seed(seed~, ..) => Seed(seed~, index=new_offset)
    Insert(op_id~, ..) => Insert(op_id~, offset=new_offset)
  }
}

///|
pub fn AxisId::same_origin(self : AxisId, other : AxisId) -> Bool {
  match (self, other) {
    (Seed(seed=a, ..), Seed(seed=b, ..)) => a == b
    (Insert(op_id=a, ..), Insert(op_id=b, ..)) => a == b
    _ => false
  }
}

///|
/// Stable logical key identifying one cell across rename/reorder/insert/delete.
#derive(Eq, Debug)
pub(all) struct CellKey {
  sheet : String
  row : AxisId
  column : AxisId
}

///|
pub fn CellKey::key(self : CellKey) -> String {
  self.sheet + "|" + self.row.key() + "|" + self.column.key()
}

///|
/// Single cell reference bound to stable identities plus copy-fill `$` flags.
#derive(Eq, Debug)
pub(all) struct CellRef {
  target : CellKey
  absolute_row : Bool
  absolute_column : Bool
}

///|
/// Sheet metadata preserved across rename and reorder operations.
#derive(Eq, Debug)
pub(all) struct SheetMeta {
  id : String
  mut name : String
  mut order : Int32
  origin_op : String?
}

///|
/// Immutable run insertion operation along one sheet axis.
#derive(Eq, Debug)
pub(all) struct InsertRunOp {
  id : @crdt.OpId
  lamport : UInt64
  preds : Array[@crdt.OpId]
  sheet : String
  axis : AxisKind
  left : AxisId?
  right : AxisId?
  count : Int32
  author_id : String
  is_agent_batch : Bool
  executor_id : String?
  approver_id : String?
  batch_id : String
}

///|
/// Immutable axis deletion operation hiding observed IDs while preserving gaps.
#derive(Eq, Debug)
pub(all) struct DeleteAxisOp {
  id : @crdt.OpId
  lamport : UInt64
  preds : Array[@crdt.OpId]
  sheet : String
  axis : AxisKind
  targets : Array[AxisId]
  author_id : String
  is_agent_batch : Bool
  executor_id : String?
  approver_id : String?
  batch_id : String
}

///|
/// Unified structural axis operation ordered by P46 causal topological order.
#derive(Eq, Debug)
pub(all) enum AxisOp {
  Insert(InsertRunOp)
  Delete(DeleteAxisOp)
}

///|
pub fn AxisOp::op_id(self : AxisOp) -> @crdt.OpId {
  match self {
    Insert(op) => op.id
    Delete(op) => op.id
  }
}

///|
pub fn AxisOp::lamport(self : AxisOp) -> UInt64 {
  match self {
    Insert(op) => op.lamport
    Delete(op) => op.lamport
  }
}

///|
pub fn AxisOp::preds(self : AxisOp) -> Array[@crdt.OpId] {
  match self {
    Insert(op) => op.preds
    Delete(op) => op.preds
  }
}

///|
pub fn AxisOp::sheet(self : AxisOp) -> String {
  match self {
    Insert(op) => op.sheet
    Delete(op) => op.sheet
  }
}

///|
pub fn AxisOp::axis(self : AxisOp) -> AxisKind {
  match self {
    Insert(op) => op.axis
    Delete(op) => op.axis
  }
}

///|
/// Contiguous run of IDs sharing the same origin and visibility flag.
#derive(Eq, Debug)
pub(all) struct AxisSegment {
  id_start : AxisId
  length : Int32
  hidden : Bool
}

///|
pub fn AxisSegment::id_at(self : AxisSegment, offset : Int32) -> AxisId {
  self.id_start.with_offset(self.id_start.offset_index() + offset)
}

///|
pub fn AxisSegment::end_index_exclusive(self : AxisSegment) -> Int32 {
  self.id_start.offset_index() + self.length
}

///|
pub fn AxisSegment::can_merge_with(
  self : AxisSegment,
  next : AxisSegment,
) -> Bool {
  self.hidden == next.hidden &&
  self.id_start.same_origin(next.id_start) &&
  self.end_index_exclusive() == next.id_start.offset_index()
}

///|
/// Converts a 0-based column index to Excel column letters (0 -> "A", 26 -> "AA").
pub fn col_index_to_letters(idx : Int32) -> String {
  let mut n = idx + 1
  if n <= 0 {
    return "A"
  }
  let chars : Array[Char] = []
  while n > 0 {
    let rem = (n - 1) % 26
    chars.push((65 + rem).unsafe_to_char())
    n = (n - 1) / 26
  }
  let sb = StringBuilder()
  let mut i = chars.length() - 1
  while i >= 0 {
    sb.write_char(chars[i])
    i = i - 1
  }
  sb.to_string()
}

///|
/// Parses Excel column letters to a 0-based column index (case-insensitive).
pub fn col_letters_to_index(s : String) -> Int32? {
  if s.is_empty() || s.length() > 4 {
    return None
  }
  let mut acc : Int32 = 0
  for i in 0..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    let digit = if cu >= 65 && cu <= 90 {
      cu - 65 + 1
    } else if cu >= 97 && cu <= 122 {
      cu - 97 + 1
    } else {
      return None
    }
    acc = acc * 26 + digit
  }
  let zero_based = acc - 1
  if zero_based < 0 || zero_based >= ExcelMaxCols {
    None
  } else {
    Some(zero_based)
  }
}

///|
/// Formats a 0-based `(row, col)` address into Excel A1 notation with optional `$` flags.
pub fn format_a1_addr(
  row_idx : Int32,
  col_idx : Int32,
  abs_row~ : Bool = false,
  abs_col~ : Bool = false,
) -> String {
  let sb = StringBuilder()
  if abs_col {
    sb.write_char('$')
  }
  sb.write_string(col_index_to_letters(col_idx))
  if abs_row {
    sb.write_char('$')
  }
  sb.write_string((row_idx + 1).to_string())
  sb.to_string()
}

///|
/// Parses an A1 cell address (no sheet qualifier) into 0-based `(row, col, abs_row, abs_col)`.
pub fn parse_a1_addr(s : String) -> (Int32, Int32, Bool, Bool)? {
  let n = s.length()
  if n < 2 {
    return None
  }
  let mut pos = 0
  let abs_col = if s.code_unit_at(pos) == 36 {
    pos = pos + 1
    true
  } else {
    false
  }
  let col_start = pos
  while pos < n {
    let cu = s.code_unit_at(pos).to_int()
    if (cu >= 65 && cu <= 90) || (cu >= 97 && cu <= 122) {
      pos = pos + 1
    } else {
      break
    }
  }
  if pos == col_start {
    return None
  }
  let col_str = s[col_start:pos].to_owned()
  let col_idx = match col_letters_to_index(col_str) {
    Some(c) => c
    None => return None
  }
  if pos >= n {
    return None
  }
  let abs_row = if s.code_unit_at(pos) == 36 {
    pos = pos + 1
    true
  } else {
    false
  }
  let row_start = pos
  if pos >= n {
    return None
  }
  // Reject leading zero in row number.
  if s.code_unit_at(pos) == 48 {
    return None
  }
  let mut row_num : Int64 = 0L
  while pos < n {
    let cu = s.code_unit_at(pos).to_int()
    if cu >= 48 && cu <= 57 {
      row_num = row_num * 10L + (cu - 48).to_int64()
      if row_num > ExcelMaxRows.to_int64() {
        return None
      }
      pos = pos + 1
    } else {
      return None
    }
  }
  if pos == row_start || row_num < 1L {
    return None
  }
  Some(((row_num - 1L).to_int(), col_idx, abs_row, abs_col))
}

///|
fn is_simple_sheet_char(cu : Int32) -> Bool {
  (cu >= 65 && cu <= 90) ||
  (cu >= 97 && cu <= 122) ||
  (cu >= 48 && cu <= 57) ||
  cu == 95
}

///|
fn sheet_name_needs_quoting(name : String) -> Bool {
  if name.is_empty() {
    return true
  }
  let first = name.code_unit_at(0).to_int()
  if first >= 48 && first <= 57 {
    return true
  }
  for i in 0..<name.length() {
    let cu = name.code_unit_at(i).to_int()
    if !is_simple_sheet_char(cu) {
      return true
    }
  }
  // Names that parse as a cell reference (e.g. "A1") or "TRUE"/"FALSE" must be quoted.
  if parse_a1_addr(name) is Some(_) {
    return true
  }
  let upper = name.to_upper()
  upper == "TRUE" || upper == "FALSE" || upper == "R" || upper == "C"
}

///|
/// Formats a sheet qualifier prefix with Excel single-quote escaping (`'` -> `''`).
pub fn format_sheet_qualifier(name : String) -> String {
  if !sheet_name_needs_quoting(name) {
    return name + "!"
  }
  let sb = StringBuilder()
  sb.write_char('\'')
  for i in 0..<name.length() {
    let cu = name.code_unit_at(i).to_int()
    if cu == 39 {
      sb.write_string("''")
    } else {
      sb.write_string(name[i:i + 1].to_owned())
    }
  }
  sb.write_string("'!")
  sb.to_string()
}

///|
/// Unquotes a raw sheet qualifier (without trailing `!`).
pub fn unquote_sheet_name(raw : String) -> String {
  if raw.length() >= 2 &&
    raw.code_unit_at(0) == 39 &&
    raw.code_unit_at(raw.length() - 1) == 39 {
    let sb = StringBuilder()
    let mut i = 1
    let end = raw.length() - 1
    while i < end {
      let cu = raw.code_unit_at(i).to_int()
      if cu == 39 && i + 1 < end && raw.code_unit_at(i + 1) == 39 {
        sb.write_char('\'')
        i = i + 2
      } else {
        sb.write_string(raw[i:i + 1].to_owned())
        i = i + 1
      }
    }
    sb.to_string()
  } else {
    raw
  }
}

///|
/// Rough deterministic byte-size estimate for a string in the collaboration index.
pub fn estimate_string_bytes(s : String) -> Int64 {
  48L + @utf8.encode(s).length().to_int64()
}

///|
/// Deterministic byte-size estimate for one `AxisId`.
pub fn estimate_axis_id_bytes(id : AxisId) -> Int64 {
  match id {
    Seed(seed~, ..) => 32L + estimate_string_bytes(seed)
    Insert(op_id~, ..) => 32L + estimate_string_bytes(op_id)
  }
}
