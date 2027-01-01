///|
/// Validated 1-based worksheet coordinates and A1-notation conversion.

///|
pub const MAX_ROW : Int32 = 1048576

///|
pub const MAX_COL : Int32 = 16384

///|
/// Immutable 1-based cell coordinate (`1 <= row <= 1048576`, `1 <= col <= 16384`).
#derive(Debug, Eq, Compare, Hash)
pub struct CellCoord {
  row : Int32
  col : Int32
}

///|
/// Construct a validated 1-based `CellCoord`.
pub fn CellCoord::new(
  row~ : Int32,
  col~ : Int32,
) -> CellCoord raise @base.CoreError {
  guard row >= 1 && row <= MAX_ROW else {
    raise @base.OutOfBounds(index=row, len=MAX_ROW)
  }
  guard col >= 1 && col <= MAX_COL else {
    raise @base.OutOfBounds(index=col, len=MAX_COL)
  }
  CellCoord::{ row, col, }
}

///|
/// Parse ASCII column letters (`A`..`XFD`, case-insensitive) into a 1-based column index.
pub fn parse_col_letters(raw : StringView) -> Int32 raise @base.CoreError {
  guard !raw.is_empty() && raw.length() <= 3 else {
    raise @base.InvalidTarget(reason="invalid spreadsheet column: \{raw}")
  }
  let mut col = 0
  for i in 0..<raw.length() {
    let cu = raw[i]
    let digit = if cu >= 'A' && cu <= 'Z' {
      cu.to_int() - 64
    } else if cu >= 'a' && cu <= 'z' {
      cu.to_int() - 96
    } else {
      raise @base.InvalidTarget(reason="invalid character in column: \{raw}")
    }
    col = col * 26 + digit
  }
  guard col >= 1 && col <= MAX_COL else {
    raise @base.OutOfBounds(index=col, len=MAX_COL)
  }
  col
}

///|
/// Parse 1-based positive decimal row digits (`1`..`1048576`, no leading zero).
pub fn parse_row_digits(raw : StringView) -> Int32 raise @base.CoreError {
  guard !raw.is_empty() && raw.length() <= 7 else {
    raise @base.InvalidTarget(reason="invalid spreadsheet row: \{raw}")
  }
  guard raw[0] >= '1' && raw[0] <= '9' else {
    raise @base.InvalidTarget(reason="invalid spreadsheet row: \{raw}")
  }
  let mut row = 0
  for i in 0..<raw.length() {
    let cu = raw[i]
    guard cu >= '0' && cu <= '9' else {
      raise @base.InvalidTarget(reason="invalid character in row: \{raw}")
    }
    row = row * 10 + (cu.to_int() - 48)
  }
  guard row >= 1 && row <= MAX_ROW else {
    raise @base.OutOfBounds(index=row, len=MAX_ROW)
  }
  row
}

///|
/// Convert a 1-based column index (`1`..`16384`) to uppercase A1 column letters.
pub fn col_to_letters(col : Int32) -> String raise @base.CoreError {
  guard col >= 1 && col <= MAX_COL else {
    raise @base.OutOfBounds(index=col, len=MAX_COL)
  }
  let chars : Array[Char] = []
  let mut n = col
  while n > 0 {
    let rem = (n - 1) % 26
    chars.push((65 + rem).to_char().unwrap())
    n = (n - 1) / 26
  }
  let out = StringBuilder()
  for i = chars.length() - 1; i >= 0; i = i - 1 {
    out.write_char(chars[i])
  }
  out.to_string()
}

///|
fn is_ascii_letter_cu(cu : UInt16) -> Bool {
  (cu >= 'A' && cu <= 'Z') || (cu >= 'a' && cu <= 'z')
}

///|
fn is_ascii_digit_cu(cu : UInt16) -> Bool {
  cu >= '0' && cu <= '9'
}

///|
/// Parse an A1 cell reference (`A1`, `$A1`, `A$1`, `$A$1`, `xfd1048576`).
pub fn CellCoord::parse_a1(raw : String) -> CellCoord raise @base.CoreError {
  let view = raw[:]
  let len = view.length()
  let mut i = 0
  if i < len && view[i] == '$' {
    i += 1
  }
  let col_start = i
  while i < len && is_ascii_letter_cu(view[i]) {
    i += 1
  }
  let col_end = i
  guard col_end > col_start else {
    raise @base.InvalidTarget(reason="invalid A1 cell reference: \{raw}")
  }
  if i < len && view[i] == '$' {
    i += 1
  }
  let row_start = i
  while i < len && is_ascii_digit_cu(view[i]) {
    i += 1
  }
  guard i == len && i > row_start else {
    raise @base.InvalidTarget(reason="invalid A1 cell reference: \{raw}")
  }
  let col = parse_col_letters(view[col_start:col_end])
  let row = parse_row_digits(view[row_start:len])
  CellCoord::{ row, col, }
}

///|
/// Format this coordinate as canonical uppercase A1 notation (e.g., `B12`).
pub fn CellCoord::to_a1(self : CellCoord) -> String {
  let mut n = self.col
  let chars : Array[Char] = []
  while n > 0 {
    let rem = (n - 1) % 26
    chars.push((65 + rem).to_char().unwrap())
    n = (n - 1) / 26
  }
  let out = StringBuilder()
  for i = chars.length() - 1; i >= 0; i = i - 1 {
    out.write_char(chars[i])
  }
  out.write_string(self.row.to_string())
  out.to_string()
}

///|
/// Compare two worksheet names using OOXML case-insensitive matching.
pub fn eq_sheet_name(a : String, b : String) -> Bool {
  a.to_lower() == b.to_lower()
}
