///|
/// Shared-formula relative reference translation preserving `$` absolute markers.

///|
/// Construct a `FormulaCell` for a shared-formula slave by shifting relative refs
/// from `master_coord` to `slave_coord`, falling back conservatively if shifting fails.
pub fn FormulaCell::from_shared_master(
  master_expr~ : String,
  master_coord~ : CellCoord,
  slave_coord~ : CellCoord,
  raw_f_xml~ : String,
  cached_value~ : CellValue,
) -> FormulaCell {
  let dr = slave_coord.row - master_coord.row
  let dc = slave_coord.col - master_coord.col
  let (shifted, failed) = shift_formula_expr(master_expr, dr, dc, false)
  FormulaCell::from_xml(
    expr=if failed { master_expr } else { shifted },
    raw_f_xml~,
    cached_value~,
    unresolved_override=failed,
  )
}

///|
/// Shift relative cell, range, column, and row references by `(dr, dc)` while
/// preserving `$` absolute anchors and sheet prefixes. Out-of-bounds shifted
/// references become `#REF!`.
pub fn shift_formula_relative(
  expr : String,
  dr : Int32,
  dc : Int32,
) -> (String, Bool) {
  shift_formula_expr(expr, dr, dc, true)
}

///|
fn shift_cell_token_str(
  tok : StringView,
  dr : Int32,
  dc : Int32,
  ref_on_oob : Bool,
) -> (String, Bool)? {
  if tok.is_empty() {
    return None
  }
  let mut i = 0
  let len = tok.length()
  let abs_col = if tok[i] == '$' {
    i += 1
    true
  } else {
    false
  }
  let col_start = i
  while i < len && is_ascii_letter_cu(tok[i]) {
    i += 1
  }
  let col_end = i
  if col_end == col_start || col_end - col_start > 3 {
    return None
  }
  let abs_row = if i < len && tok[i] == '$' {
    i += 1
    true
  } else {
    false
  }
  let row_start = i
  while i < len && is_ascii_digit_cu(tok[i]) {
    i += 1
  }
  if i != len || i == row_start || i - row_start > 7 {
    return None
  }
  let col = match
    (Some(parse_col_letters(tok[col_start:col_end])) catch { _ => None }) {
    Some(v) => v
    None => return None
  }
  let row = match
    (Some(parse_row_digits(tok[row_start:len])) catch { _ => None }) {
    Some(v) => v
    None => return None
  }
  let next_col = if abs_col { col } else { col + dc }
  let next_row = if abs_row { row } else { row + dr }
  if next_col < 1 || next_col > MAX_COL || next_row < 1 || next_row > MAX_ROW {
    return Some((if ref_on_oob { "#REF!" } else { tok.to_owned() }, true))
  }
  let col_letters = col_to_letters(next_col) catch {
    _ => return Some((tok.to_owned(), true))
  }
  let out = StringBuilder()
  if abs_col {
    out.write_char('$')
  }
  out.write_string(col_letters)
  if abs_row {
    out.write_char('$')
  }
  out.write_string(next_row.to_string())
  Some((out.to_string(), false))
}

///|
fn shift_col_token_str(
  tok : StringView,
  dc : Int32,
  ref_on_oob : Bool,
) -> (String, Bool)? {
  if tok.is_empty() {
    return None
  }
  let abs_col = tok[0] == '$'
  let col_slice = if abs_col { tok[1:] } else { tok }
  if col_slice.is_empty() || col_slice.length() > 3 {
    return None
  }
  for i in 0..<col_slice.length() {
    if !is_ascii_letter_cu(col_slice[i]) {
      return None
    }
  }
  let col = match (Some(parse_col_letters(col_slice)) catch { _ => None }) {
    Some(v) => v
    None => return None
  }
  let next_col = if abs_col { col } else { col + dc }
  if next_col < 1 || next_col > MAX_COL {
    return Some((if ref_on_oob { "#REF!" } else { tok.to_owned() }, true))
  }
  let col_letters = col_to_letters(next_col) catch {
    _ => return Some((tok.to_owned(), true))
  }
  if abs_col {
    Some(("$\{col_letters}", false))
  } else {
    Some((col_letters, false))
  }
}

///|
fn shift_row_token_str(
  tok : StringView,
  dr : Int32,
  ref_on_oob : Bool,
) -> (String, Bool)? {
  if tok.is_empty() {
    return None
  }
  let abs_row = tok[0] == '$'
  let row_slice = if abs_row { tok[1:] } else { tok }
  let row = match (Some(parse_row_digits(row_slice)) catch { _ => None }) {
    Some(v) => v
    None => return None
  }
  let next_row = if abs_row { row } else { row + dr }
  if next_row < 1 || next_row > MAX_ROW {
    return Some((if ref_on_oob { "#REF!" } else { tok.to_owned() }, true))
  }
  if abs_row {
    Some(("$\{next_row}", false))
  } else {
    Some((next_row.to_string(), false))
  }
}

///|
fn shift_ref_after_sheet(
  c : FormulaCursor,
  dr : Int32,
  dc : Int32,
  ref_on_oob : Bool,
  out : StringBuilder,
) -> Bool {
  let first = read_ref_token(c)
  if first.is_empty() {
    return true
  }
  if c.pos < c.len && c.src[c.pos] == ':' {
    c.pos += 1
    let rhs_sheet_start = c.pos
    let mut bad_prefix = false
    if c.pos < c.len && c.src[c.pos] == '\'' {
      let (_, bad) = c.read_quoted_sheet()
      bad_prefix = bad
    } else {
      let saved = c.pos
      while c.pos < c.len && is_ident_char_cu(c.src[c.pos]) {
        c.pos += 1
      }
      if c.pos < c.len && c.src[c.pos] == '!' {
        c.pos += 1
      } else {
        c.pos = saved
      }
    }
    let rhs_prefix = c.src[rhs_sheet_start:c.pos]
    let second = read_ref_token(c)
    if bad_prefix {
      return true
    }
    match
      (
        shift_cell_token_str(first, dr, dc, ref_on_oob),
        shift_cell_token_str(second, dr, dc, ref_on_oob),
      ) {
      (Some((a, ba)), Some((b, bb))) => {
        if ref_on_oob && (a == "#REF!" || b == "#REF!") {
          out.write_string("#REF!")
        } else {
          out.write_string(a)
          out.write_char(':')
          out.write_view(rhs_prefix)
          out.write_string(b)
        }
        return ba || bb
      }
      _ => ()
    }
    match
      (
        shift_col_token_str(first, dc, ref_on_oob),
        shift_col_token_str(second, dc, ref_on_oob),
      ) {
      (Some((a, ba)), Some((b, bb))) => {
        if ref_on_oob && (a == "#REF!" || b == "#REF!") {
          out.write_string("#REF!")
        } else {
          out.write_string(a)
          out.write_char(':')
          out.write_view(rhs_prefix)
          out.write_string(b)
        }
        return ba || bb
      }
      _ => ()
    }
    match
      (
        shift_row_token_str(first, dr, ref_on_oob),
        shift_row_token_str(second, dr, ref_on_oob),
      ) {
      (Some((a, ba)), Some((b, bb))) => {
        if ref_on_oob && (a == "#REF!" || b == "#REF!") {
          out.write_string("#REF!")
        } else {
          out.write_string(a)
          out.write_char(':')
          out.write_view(rhs_prefix)
          out.write_string(b)
        }
        return ba || bb
      }
      _ => return true
    }
  }
  match shift_cell_token_str(first, dr, dc, ref_on_oob) {
    Some((s, bad)) => {
      out.write_string(s)
      bad
    }
    None => true
  }
}

///|
fn shift_formula_expr(
  expr : String,
  dr : Int32,
  dc : Int32,
  ref_on_oob : Bool,
) -> (String, Bool) {
  let c = FormulaCursor::{ src: expr, len: expr.length(), pos: 0, }
  let out = StringBuilder()
  let mut failed = false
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
      out.write_char(cu.to_int().to_char().unwrap())
      c.pos += 1
      continue
    }
    if cu == '"' {
      let start = c.pos
      c.skip_string_literal()
      out.write_view(c.src[start:c.pos])
      continue
    }
    if cu == '#' {
      let start = c.pos
      skip_error_literal(c)
      out.write_view(c.src[start:c.pos])
      continue
    }
    if cu == '[' || cu == ']' {
      failed = true
      out.write_char(cu.to_int().to_char().unwrap())
      c.pos += 1
      continue
    }
    if cu == '\'' {
      let start = c.pos
      let (_, bad) = c.read_quoted_sheet()
      let prefix_view = c.src[start:c.pos]
      if bad {
        out.write_view(prefix_view)
        failed = true
      } else {
        let tmp = StringBuilder()
        let sub_bad = shift_ref_after_sheet(c, dr, dc, ref_on_oob, tmp)
        let shifted_body = tmp.to_string()
        if ref_on_oob && shifted_body == "#REF!" {
          out.write_string("#REF!")
        } else {
          out.write_view(prefix_view)
          out.write_string(shifted_body)
        }
        if sub_bad {
          failed = true
        }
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
          (
            shift_row_token_str(first_tok, dr, ref_on_oob),
            shift_row_token_str(second_tok, dr, ref_on_oob),
          ) {
          (Some((a, ba)), Some((b, bb))) => {
            if ref_on_oob && (a == "#REF!" || b == "#REF!") {
              out.write_string("#REF!")
            } else {
              out.write_string(a)
              out.write_char(':')
              out.write_string(b)
            }
            if ba || bb {
              failed = true
            }
          }
          _ => {
            out.write_view(c.src[num_start:c.pos])
            failed = true
          }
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
      out.write_view(c.src[num_start:c.pos])
      continue
    }
    if cu == '$' || is_ident_start_cu(cu) {
      let tok_start = c.pos
      let tok = read_ref_token(c)
      if c.pos < c.len && c.src[c.pos] == '!' {
        c.pos += 1
        let prefix_view = c.src[tok_start:c.pos]
        let tmp = StringBuilder()
        let sub_bad = shift_ref_after_sheet(c, dr, dc, ref_on_oob, tmp)
        let shifted_body = tmp.to_string()
        if ref_on_oob && shifted_body == "#REF!" {
          out.write_string("#REF!")
        } else {
          out.write_view(prefix_view)
          out.write_string(shifted_body)
        }
        if sub_bad {
          failed = true
        }
        continue
      }
      if c.pos < c.len && c.src[c.pos] == ':' {
        c.pos += 1
        let rhs = read_ref_token(c)
        if c.pos < c.len && c.src[c.pos] == '!' {
          c.pos += 1
          out.write_view(c.src[tok_start:c.pos])
          failed = true
          continue
        }
        match
          (
            shift_cell_token_str(tok, dr, dc, ref_on_oob),
            shift_cell_token_str(rhs, dr, dc, ref_on_oob),
          ) {
          (Some((a, ba)), Some((b, bb))) => {
            if ref_on_oob && (a == "#REF!" || b == "#REF!") {
              out.write_string("#REF!")
            } else {
              out.write_string(a)
              out.write_char(':')
              out.write_string(b)
            }
            if ba || bb {
              failed = true
            }
            continue
          }
          _ => ()
        }
        match
          (
            shift_col_token_str(tok, dc, ref_on_oob),
            shift_col_token_str(rhs, dc, ref_on_oob),
          ) {
          (Some((a, ba)), Some((b, bb))) => {
            if ref_on_oob && (a == "#REF!" || b == "#REF!") {
              out.write_string("#REF!")
            } else {
              out.write_string(a)
              out.write_char(':')
              out.write_string(b)
            }
            if ba || bb {
              failed = true
            }
            continue
          }
          _ => ()
        }
        match
          (
            shift_row_token_str(tok, dr, ref_on_oob),
            shift_row_token_str(rhs, dr, ref_on_oob),
          ) {
          (Some((a, ba)), Some((b, bb))) => {
            if ref_on_oob && (a == "#REF!" || b == "#REF!") {
              out.write_string("#REF!")
            } else {
              out.write_string(a)
              out.write_char(':')
              out.write_string(b)
            }
            if ba || bb {
              failed = true
            }
            continue
          }
          _ => {
            out.write_view(c.src[tok_start:c.pos])
            failed = true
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
        out.write_view(tok)
        if is_dynamic_volatile_fn(tok.to_owned()) {
          failed = true
        }
        continue
      }
      let upper = tok.to_owned().to_upper()
      if upper == "TRUE" || upper == "FALSE" {
        out.write_view(tok)
        continue
      }
      match shift_cell_token_str(tok, dr, dc, ref_on_oob) {
        Some((s, bad)) => {
          out.write_string(s)
          if bad {
            failed = true
          }
        }
        None => {
          out.write_view(tok)
          failed = true
        }
      }
      continue
    }
    out.write_char(cu.to_int().to_char().unwrap())
    failed = true
    c.pos += 1
  }
  (out.to_string(), failed)
}
