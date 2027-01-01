///|
/// Formula metadata and conservative direct-dependency analysis.

///|
/// Direct cell, range, column, or row reference extracted from a formula.
#derive(Debug, Eq)
pub(all) enum FormulaRef {
  Cell(sheet~ : String?, coord~ : CellCoord)
  Range(sheet~ : String?, start~ : CellCoord, end~ : CellCoord)
  Cols(sheet~ : String?, start_col~ : Int32, end_col~ : Int32)
  Rows(sheet~ : String?, start_row~ : Int32, end_row~ : Int32)
}

///|
/// Return whether this reference covers `(target_sheet, target)` when evaluated on `formula_sheet`.
pub fn FormulaRef::matches(
  self : FormulaRef,
  formula_sheet~ : String,
  target_sheet~ : String,
  target~ : CellCoord,
) -> Bool {
  let ref_sheet = match self {
    Cell(sheet~, ..) => sheet
    Range(sheet~, ..) => sheet
    Cols(sheet~, ..) => sheet
    Rows(sheet~, ..) => sheet
  }
  let effective_sheet = match ref_sheet {
    Some(s) => s
    None => formula_sheet
  }
  if !eq_sheet_name(effective_sheet, target_sheet) {
    return false
  }
  match self {
    Cell(coord~, ..) => coord == target
    Range(start~, end~, ..) =>
      target.row >= start.row &&
      target.row <= end.row &&
      target.col >= start.col &&
      target.col <= end.col
    Cols(start_col~, end_col~, ..) =>
      target.col >= start_col && target.col <= end_col
    Rows(start_row~, end_row~, ..) =>
      target.row >= start_row && target.row <= end_row
  }
}

///|
/// Return a copy of this reference with explicit matches for `old_name` rewritten to `new_name`.
pub fn FormulaRef::with_renamed_sheet(
  self : FormulaRef,
  old_name : String,
  new_name : String,
) -> FormulaRef {
  match self {
    Cell(sheet=Some(s), coord~) if eq_sheet_name(s, old_name) =>
      Cell(sheet=Some(new_name), coord~)
    Range(sheet=Some(s), start~, end~) if eq_sheet_name(s, old_name) =>
      Range(sheet=Some(new_name), start~, end~)
    Cols(sheet=Some(s), start_col~, end_col~) if eq_sheet_name(s, old_name) =>
      Cols(sheet=Some(new_name), start_col~, end_col~)
    Rows(sheet=Some(s), start_row~, end_row~) if eq_sheet_name(s, old_name) =>
      Rows(sheet=Some(new_name), start_row~, end_row~)
    _ => self
  }
}

///|
/// Immutable formula cell metadata preserving raw XML, cached value, and dependency summary.
#derive(Debug, Eq)
pub struct FormulaCell {
  expr : String
  raw_f_xml : String
  cached_value : CellValue
  refs : ReadOnlyArray[FormulaRef]
  conservative_volatile_or_unresolved : Bool
  formula_type : String?
  array_ref : String?
}

///|
/// Return a copy of this formula metadata with explicit sheet references to `old_name`
/// updated to `new_name`.
pub fn FormulaCell::with_renamed_sheet(
  self : FormulaCell,
  old_name : String,
  new_name : String,
) -> FormulaCell {
  let mut changed = false
  let next_refs : Array[FormulaRef] = Array(capacity=self.refs.length())
  for r in self.refs {
    let nr = r.with_renamed_sheet(old_name, new_name)
    if nr != r {
      changed = true
    }
    next_refs.push(nr)
  }
  if !changed {
    self
  } else {
    FormulaCell::{
      expr: self.expr,
      raw_f_xml: self.raw_f_xml,
      cached_value: self.cached_value,
      refs: ReadOnlyArray::from_array(next_refs),
      conservative_volatile_or_unresolved: self.conservative_volatile_or_unresolved,
      formula_type: self.formula_type,
      array_ref: self.array_ref,
    }
  }
}

///|
/// Construct a `FormulaCell` and analyze its direct references conservatively.
pub fn FormulaCell::from_xml(
  expr~ : String,
  raw_f_xml~ : String,
  cached_value~ : CellValue,
  unresolved_override~ : Bool = false,
  formula_type~ : String? = None,
  array_ref~ : String? = None,
) -> FormulaCell {
  let (refs, is_unresolved) = parse_formula_dependencies(expr)
  FormulaCell::{
    expr,
    raw_f_xml,
    cached_value,
    refs,
    conservative_volatile_or_unresolved: unresolved_override || is_unresolved,
    formula_type,
    array_ref,
  }
}

///|
/// Return whether editing `(target_sheet, target)` might invalidate this formula's cached value.
pub fn FormulaCell::depends_on(
  self : FormulaCell,
  formula_sheet~ : String,
  target_sheet~ : String,
  target~ : CellCoord,
) -> Bool {
  if self.conservative_volatile_or_unresolved {
    return true
  }
  for r in self.refs {
    if r.matches(formula_sheet~, target_sheet~, target~) {
      return true
    }
  }
  false
}

///|
priv struct FormulaCursor {
  src : String
  len : Int32
  mut pos : Int32
}

///|
fn is_formula_ws(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\r' || cu == '\n'
}

///|
fn is_non_ascii_ws(cu : UInt16) -> Bool {
  let code = cu.to_int()
  code == 0x00A0 ||
  code == 0x1680 ||
  (code >= 0x2000 && code <= 0x200A) ||
  code == 0x2028 ||
  code == 0x2029 ||
  code == 0x202F ||
  code == 0x205F ||
  code == 0x3000 ||
  code == 0xFEFF
}

///|
fn is_non_ascii_ident_cu(cu : UInt16) -> Bool {
  cu.to_int() >= 0x80 && !is_non_ascii_ws(cu)
}

///|
fn is_ident_start_cu(cu : UInt16) -> Bool {
  is_ascii_letter_cu(cu) || cu == '_' || cu == '\\' || is_non_ascii_ident_cu(cu)
}

///|
fn is_ident_char_cu(cu : UInt16) -> Bool {
  is_ascii_letter_cu(cu) ||
  is_ascii_digit_cu(cu) ||
  cu == '_' ||
  cu == '.' ||
  cu == '\\' ||
  is_non_ascii_ident_cu(cu)
}

///|
fn try_parse_cell_token(tok : StringView) -> CellCoord? {
  if tok.is_empty() {
    return None
  }
  let mut i = 0
  let len = tok.length()
  if tok[i] == '$' {
    i += 1
  }
  let col_start = i
  while i < len && is_ascii_letter_cu(tok[i]) {
    i += 1
  }
  let col_end = i
  if col_end == col_start || col_end - col_start > 3 {
    return None
  }
  if i < len && tok[i] == '$' {
    i += 1
  }
  let row_start = i
  while i < len && is_ascii_digit_cu(tok[i]) {
    i += 1
  }
  if i != len || i == row_start || i - row_start > 7 {
    return None
  }
  let col = Some(parse_col_letters(tok[col_start:col_end])) catch { _ => None }
  let row = Some(parse_row_digits(tok[row_start:len])) catch { _ => None }
  match (col, row) {
    (Some(c), Some(r)) => Some(CellCoord::{ row: r, col: c, })
    _ => None
  }
}

///|
fn try_parse_col_token(tok : StringView) -> Int32? {
  if tok.is_empty() {
    return None
  }
  let mut i = 0
  if tok[i] == '$' {
    i += 1
  }
  if i >= tok.length() {
    return None
  }
  let col_slice = tok[i:]
  if col_slice.length() > 3 {
    return None
  }
  for j in 0..<col_slice.length() {
    if !is_ascii_letter_cu(col_slice[j]) {
      return None
    }
  }
  Some(parse_col_letters(col_slice)) catch {
    _ => None
  }
}

///|
fn try_parse_row_token(tok : StringView) -> Int32? {
  if tok.is_empty() {
    return None
  }
  let mut i = 0
  if tok[i] == '$' {
    i += 1
  }
  if i >= tok.length() {
    return None
  }
  let row_slice = tok[i:]
  Some(parse_row_digits(row_slice)) catch {
    _ => None
  }
}

///|
fn FormulaCursor::skip_ws(self : FormulaCursor) -> Unit {
  while self.pos < self.len && is_formula_ws(self.src[self.pos]) {
    self.pos += 1
  }
}

///|
fn FormulaCursor::skip_string_literal(self : FormulaCursor) -> Unit {
  self.pos += 1
  while self.pos < self.len {
    if self.src[self.pos] == '"' {
      self.pos += 1
      if self.pos < self.len && self.src[self.pos] == '"' {
        self.pos += 1
      } else {
        return
      }
    } else {
      self.pos += 1
    }
  }
}

///|
/// Read a single-quoted sheet name starting at `'`, unescaping `''` -> `'`.
/// Returns `(sheet_name, has_3d_range_colon)`.
fn FormulaCursor::read_quoted_sheet(self : FormulaCursor) -> (String?, Bool) {
  self.pos += 1
  let buf = StringBuilder()
  let mut saw_colon = false
  while self.pos < self.len {
    let cu = self.src[self.pos]
    if cu == '\'' {
      self.pos += 1
      if self.pos < self.len && self.src[self.pos] == '\'' {
        buf.write_char('\'')
        self.pos += 1
      } else {
        let name = buf.to_string()
        if self.pos < self.len && self.src[self.pos] == '!' {
          self.pos += 1
          return (Some(name), saw_colon || name.contains(":"))
        }
        return (None, true)
      }
    } else {
      if cu == ':' {
        saw_colon = true
      }
      match self.src.get_char(self.pos) {
        Some(ch) => {
          buf.write_char(ch)
          self.pos += if ch.to_int() > 0xffff { 2 } else { 1 }
        }
        None => return (None, true)
      }
    }
  }
  (None, true)
}

///|
fn is_dynamic_volatile_fn(name : String) -> Bool {
  let upper = name.to_upper()
  let stripped = if upper.has_prefix("_XLFN.") {
    upper[6:].to_owned()
  } else {
    upper
  }
  stripped == "INDIRECT" || stripped == "OFFSET"
}

///|
fn read_ref_token(c : FormulaCursor) -> StringView {
  let start = c.pos
  while c.pos < c.len {
    let cu = c.src[c.pos]
    if cu == '$' || is_ident_char_cu(cu) || is_ascii_digit_cu(cu) {
      c.pos += 1
    } else {
      break
    }
  }
  c.src[start:c.pos]
}

///|
fn skip_optional_same_sheet_prefix(
  c : FormulaCursor,
  expected_sheet : String?,
) -> (Bool, Bool) {
  let saved = c.pos
  if c.pos < c.len && c.src[c.pos] == '\'' {
    let (s, bad) = c.read_quoted_sheet()
    if bad {
      return (false, true)
    }
    match (s, expected_sheet) {
      (Some(s2), Some(s1)) =>
        if eq_sheet_name(s1, s2) {
          return (true, false)
        } else {
          return (false, true)
        }
      _ => return (false, true)
    }
  }
  let tok_start = c.pos
  while c.pos < c.len && is_ident_char_cu(c.src[c.pos]) {
    c.pos += 1
  }
  if c.pos < c.len && c.src[c.pos] == '!' {
    let s2 = c.src[tok_start:c.pos].to_owned()
    c.pos += 1
    match expected_sheet {
      Some(s1) =>
        if eq_sheet_name(s1, s2) {
          return (true, false)
        } else {
          return (false, true)
        }
      None => return (false, true)
    }
  }
  c.pos = saved
  (true, false)
}

///|
fn push_normalized_range(
  refs : Array[FormulaRef],
  sheet : String?,
  a : CellCoord,
  b : CellCoord,
) -> Unit {
  let r1 = a.row.min(b.row)
  let r2 = a.row.max(b.row)
  let c1 = a.col.min(b.col)
  let c2 = a.col.max(b.col)
  refs.push(
    FormulaRef::Range(sheet~, start=CellCoord::{ row: r1, col: c1, }, end=CellCoord::{
      row: r2,
      col: c2,
    }),
  )
}

///|
fn parse_ref_after_sheet(
  c : FormulaCursor,
  sheet : String?,
  refs : Array[FormulaRef],
) -> Bool {
  let first = read_ref_token(c)
  if first.is_empty() {
    return true
  }
  if c.pos < c.len && c.src[c.pos] == ':' {
    c.pos += 1
    let (_, bad_sheet) = skip_optional_same_sheet_prefix(c, sheet)
    if bad_sheet {
      return true
    }
    let second = read_ref_token(c)
    match (try_parse_cell_token(first), try_parse_cell_token(second)) {
      (Some(a), Some(b)) => {
        push_normalized_range(refs, sheet, a, b)
        return false
      }
      _ => ()
    }
    match (try_parse_col_token(first), try_parse_col_token(second)) {
      (Some(a), Some(b)) => {
        refs.push(
          FormulaRef::Cols(sheet~, start_col=a.min(b), end_col=a.max(b)),
        )
        return false
      }
      _ => ()
    }
    match (try_parse_row_token(first), try_parse_row_token(second)) {
      (Some(a), Some(b)) => {
        refs.push(
          FormulaRef::Rows(sheet~, start_row=a.min(b), end_row=b.max(a)),
        )
        return false
      }
      _ => return true
    }
  }
  match try_parse_cell_token(first) {
    Some(coord) => {
      refs.push(FormulaRef::Cell(sheet~, coord~))
      false
    }
    None => true
  }
}

///|
fn skip_error_literal(c : FormulaCursor) -> Unit {
  c.pos += 1
  while c.pos < c.len {
    let cu = c.src[c.pos]
    c.pos += 1
    if cu == '!' || cu == '?' {
      return
    }
    if cu == 'A' &&
      c.pos >= 3 &&
      c.src[c.pos - 3] == '#' &&
      c.src[c.pos - 2] == 'N' &&
      c.src[c.pos - 1] == '/' {
      return
    }
    if is_formula_ws(cu) || cu == ',' || cu == ')' || cu == '+' || cu == '-' {
      return
    }
  }
}

///|
fn parse_formula_dependencies(
  expr : String,
) -> (ReadOnlyArray[FormulaRef], Bool) {
  let c = FormulaCursor::{ src: expr, len: expr.length(), pos: 0, }
  c.skip_ws()
  if c.pos < c.len && c.src[c.pos] == '=' {
    c.pos += 1
  }
  let refs : Array[FormulaRef] = []
  let mut is_unresolved = false
  while c.pos < c.len {
    let cu = c.src[c.pos]
    if is_formula_ws(cu) ||
      cu == '+' ||
      cu == '-' ||
      cu == '*' ||
      cu == '/' ||
      cu == '^' ||
      cu == '&' ||
      cu == '=' ||
      cu == '<' ||
      cu == '>' ||
      cu == ',' ||
      cu == ';' ||
      cu == '(' ||
      cu == ')' ||
      cu == '{' ||
      cu == '}' ||
      cu == '%' ||
      cu == '@' {
      c.pos += 1
      continue
    }
    if cu == '"' {
      c.skip_string_literal()
      continue
    }
    if cu == '#' {
      skip_error_literal(c)
      continue
    }
    if cu == '[' || cu == ']' {
      is_unresolved = true
      c.pos += 1
      continue
    }
    if cu == '\'' {
      let (sheet_opt, bad) = c.read_quoted_sheet()
      if bad {
        is_unresolved = true
        continue
      }
      if parse_ref_after_sheet(c, sheet_opt, refs) {
        is_unresolved = true
      }
      continue
    }
    if is_ascii_digit_cu(cu) || cu == '.' {
      let num_start = c.pos
      while c.pos < c.len &&
            (is_ascii_digit_cu(c.src[c.pos]) || c.src[c.pos] == '.') {
        c.pos += 1
      }
      if c.pos < c.len && c.src[c.pos] == ':' {
        let first_tok = c.src[num_start:c.pos]
        c.pos += 1
        let second_tok = read_ref_token(c)
        match
          (try_parse_row_token(first_tok), try_parse_row_token(second_tok)) {
          (Some(r1), Some(r2)) =>
            refs.push(
              FormulaRef::Rows(
                sheet=None,
                start_row=r1.min(r2),
                end_row=r1.max(r2),
              ),
            )
          _ => is_unresolved = true
        }
        continue
      }
      if c.pos < c.len && (c.src[c.pos] == 'E' || c.src[c.pos] == 'e') {
        c.pos += 1
        if c.pos < c.len && (c.src[c.pos] == '+' || c.src[c.pos] == '-') {
          c.pos += 1
        }
        while c.pos < c.len && is_ascii_digit_cu(c.src[c.pos]) {
          c.pos += 1
        }
      }
      continue
    }
    if cu == '$' || is_ident_start_cu(cu) {
      let tok_start = c.pos
      let tok = read_ref_token(c)
      // Unquoted sheet qualification or 3D sheet range `Sheet1:Sheet3!A1`
      if c.pos < c.len && c.src[c.pos] == '!' {
        let sheet_name = tok.to_owned()
        c.pos += 1
        if parse_ref_after_sheet(c, Some(sheet_name), refs) {
          is_unresolved = true
        }
        continue
      }
      if c.pos < c.len && c.src[c.pos] == ':' {
        let saved_after_colon = c.pos + 1
        c.pos = saved_after_colon
        let rhs = read_ref_token(c)
        if c.pos < c.len && c.src[c.pos] == '!' {
          // 3D sheet range like `Sheet1:Sheet3!A1`
          is_unresolved = true
          c.pos += 1
          continue
        }
        match (try_parse_cell_token(tok), try_parse_cell_token(rhs)) {
          (Some(a), Some(b)) => {
            push_normalized_range(refs, None, a, b)
            continue
          }
          _ => ()
        }
        match (try_parse_col_token(tok), try_parse_col_token(rhs)) {
          (Some(a), Some(b)) => {
            refs.push(
              FormulaRef::Cols(sheet=None, start_col=a.min(b), end_col=a.max(b)),
            )
            continue
          }
          _ => ()
        }
        match (try_parse_row_token(tok), try_parse_row_token(rhs)) {
          (Some(a), Some(b)) => {
            refs.push(
              FormulaRef::Rows(sheet=None, start_row=a.min(b), end_row=a.max(b)),
            )
            continue
          }
          _ => {
            is_unresolved = true
            continue
          }
        }
      }
      let next_ws_skipped = {
        let mut p = c.pos
        while p < c.len && is_formula_ws(c.src[p]) {
          p += 1
        }
        p
      }
      if next_ws_skipped < c.len && c.src[next_ws_skipped] == '(' {
        if is_dynamic_volatile_fn(tok.to_owned()) {
          is_unresolved = true
        }
        continue
      }
      if next_ws_skipped < c.len && c.src[next_ws_skipped] == '[' {
        is_unresolved = true
        continue
      }
      let upper = tok.to_owned().to_upper()
      if upper == "TRUE" || upper == "FALSE" {
        continue
      }
      match try_parse_cell_token(tok) {
        Some(coord) => refs.push(FormulaRef::Cell(sheet=None, coord~))
        None =>
          // Defined name or unrecognized identifier — stay conservative.
          if tok_start < c.pos {
            is_unresolved = true
          }
      }
      continue
    }
    is_unresolved = true
    c.pos += 1
  }
  (ReadOnlyArray::from_array(refs), is_unresolved)
}
