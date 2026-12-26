///|
/// Token-preserving formula AST, stable AxisId binder/rewriter, copy-fill
/// shifter, dependency closure invalidator, and arithmetic + SUM evaluator for P48.

///|
/// Cell reference bound to immutable sheet/row/column IDs plus copy-fill `$` flags.
#derive(Eq, Debug)
pub(all) struct BoundCellRef {
  raw : String
  sheet_id : String?
  explicit_sheet : Bool
  abs_row : Bool
  abs_col : Bool
  row_id : AxisId
  col_id : AxisId
}

///|
/// Range reference bound to immutable sheet and endpoint AxisIds (inner boundaries).
#derive(Eq, Debug)
pub(all) struct BoundRangeRef {
  raw : String
  sheet_id : String?
  explicit_sheet : Bool
  start_abs_row : Bool
  start_abs_col : Bool
  end_abs_row : Bool
  end_abs_col : Bool
  start_row_id : AxisId
  start_col_id : AxisId
  end_row_id : AxisId
  end_col_id : AxisId
}

///|
/// Token inside a parsed formula preserving all formatting, operators, and comments.
#derive(Eq, Debug)
pub(all) enum FormulaToken {
  Raw(String)
  CellRef(BoundCellRef)
  RangeRef(BoundRangeRef)
  InvalidRef(String)
}

///|
/// Token-preserving bound formula AST.
#derive(Eq, Debug)
pub(all) struct FormulaAst {
  has_equals : Bool
  tokens : Array[FormulaToken]
}

///|
/// Canonical key for MV-Register equality/provenance checks.
pub fn FormulaAst::canonical_key(self : FormulaAst) -> String {
  let sb = StringBuilder()
  if self.has_equals {
    sb.write_char('=')
  }
  for tok in self.tokens {
    match tok {
      Raw(s) => {
        sb.write_string("R(")
        sb.write_string(s)
        sb.write_char(')')
      }
      InvalidRef(s) => {
        sb.write_string("E(")
        sb.write_string(s)
        sb.write_char(')')
      }
      CellRef(r) => {
        sb.write_string("C(")
        match r.sheet_id {
          Some(sid) => sb.write_string(sid)
          None => sb.write_string("_")
        }
        sb.write_char(',')
        sb.write_string(if r.explicit_sheet { "1" } else { "0" })
        sb.write_char(',')
        sb.write_string(if r.abs_col { "$" } else { "" })
        sb.write_string(r.col_id.key())
        sb.write_char(',')
        sb.write_string(if r.abs_row { "$" } else { "" })
        sb.write_string(r.row_id.key())
        sb.write_char(')')
      }
      RangeRef(r) => {
        sb.write_string("G(")
        match r.sheet_id {
          Some(sid) => sb.write_string(sid)
          None => sb.write_string("_")
        }
        sb.write_char(',')
        sb.write_string(if r.explicit_sheet { "1" } else { "0" })
        sb.write_char(',')
        sb.write_string(if r.start_abs_col { "$" } else { "" })
        sb.write_string(r.start_col_id.key())
        sb.write_char(',')
        sb.write_string(if r.start_abs_row { "$" } else { " " })
        sb.write_string(r.start_row_id.key())
        sb.write_char(':')
        sb.write_string(if r.end_abs_col { "$" } else { "" })
        sb.write_string(r.end_col_id.key())
        sb.write_char(',')
        sb.write_string(if r.end_abs_row { "$" } else { "" })
        sb.write_string(r.end_row_id.key())
        sb.write_char(')')
      }
    }
  }
  sb.to_string()
}

///|
/// Rough byte estimate for storing one bound `FormulaAst`.
pub fn FormulaAst::estimated_bytes(self : FormulaAst) -> Int64 {
  let mut total = 32L
  for tok in self.tokens {
    match tok {
      Raw(s) | InvalidRef(s) => total = total + estimate_string_bytes(s)
      CellRef(r) =>
        total = total +
          64L +
          estimate_axis_id_bytes(r.row_id) +
          estimate_axis_id_bytes(r.col_id)
      RangeRef(r) =>
        total = total +
          96L +
          estimate_axis_id_bytes(r.start_row_id) +
          estimate_axis_id_bytes(r.start_col_id) +
          estimate_axis_id_bytes(r.end_row_id) +
          estimate_axis_id_bytes(r.end_col_id)
    }
  }
  total
}

///|
/// Evaluated value returned by the arithmetic + `SUM(...)` helper.
#derive(Eq, Debug)
pub(all) enum EvalValue {
  Empty
  Num(Double)
  Text(String)
  Bool(Bool)
  Err(String)
}

///|
fn is_ident_start(cu : Int32) -> Bool {
  (cu >= 65 && cu <= 90) || (cu >= 97 && cu <= 122) || cu == 95 || cu == 36
}

///|
fn is_ident_char(cu : Int32) -> Bool {
  is_ident_start(cu) || (cu >= 48 && cu <= 57) || cu == 46
}

///|
fn is_digit(cu : Int32) -> Bool {
  cu >= 48 && cu <= 57
}

///|
/// Scans a quoted sheet name starting at `pos` (pointing to opening `'`).
/// Returns `(unquoted_name, end_pos_after_bang)` if followed by `!`.
fn scan_quoted_sheet(s : String, pos : Int32) -> (String, Int32)? {
  let n = s.length()
  if pos >= n || s.code_unit_at(pos) != 39 {
    return None
  }
  let mut i = pos + 1
  while i < n {
    let cu = s.code_unit_at(i).to_int()
    if cu == 39 {
      if i + 1 < n && s.code_unit_at(i + 1) == 39 {
        i = i + 2
      } else if i + 1 < n && s.code_unit_at(i + 1) == 33 {
        let raw_sheet = s[pos:i + 1].to_owned()
        return Some((unquote_sheet_name(raw_sheet), i + 2))
      } else {
        return None
      }
    } else {
      i = i + 1
    }
  }
  None
}

///|
/// Scans an A1 address starting at `pos`. Returns `(raw, row, col, abs_row, abs_col, end_pos)`.
fn scan_a1_ref(
  s : String,
  pos : Int32,
) -> (String, Int32, Int32, Bool, Bool, Int32)? {
  let n = s.length()
  let mut i = pos
  if i >= n {
    return None
  }
  if s.code_unit_at(i) == 36 {
    i = i + 1
  }
  let col_start = i
  while i < n {
    let cu = s.code_unit_at(i).to_int()
    if (cu >= 65 && cu <= 90) || (cu >= 97 && cu <= 122) {
      i = i + 1
    } else {
      break
    }
  }
  if i == col_start || i - col_start > 3 {
    return None
  }
  if i < n && s.code_unit_at(i) == 36 {
    i = i + 1
  }
  let row_start = i
  while i < n && is_digit(s.code_unit_at(i).to_int()) {
    i = i + 1
  }
  if i == row_start {
    return None
  }
  // Reject if immediately followed by identifier char (e.g. `A1B` or `LOG10_x`) or `(` (function call).
  if i < n {
    let next_cu = s.code_unit_at(i).to_int()
    if is_ident_char(next_cu) || next_cu == 40 || next_cu == 33 {
      return None
    }
  }
  let raw = s[pos:i].to_owned()
  match parse_a1_addr(raw) {
    Some((r, c, ar, ac)) => Some((raw, r, c, ar, ac, i))
    None => None
  }
}

///|
/// Parses a formula string in the author's current sheet view into a bound `FormulaAst`.
pub fn parse_and_bind_formula(
  formula : String,
  host_sheet_id : String,
  resolve_sheet_id : (String) -> String?,
  get_axis_tree : (String, AxisKind) -> AxisTree?,
) -> FormulaAst {
  let has_equals = !formula.is_empty() && formula.code_unit_at(0) == 61
  let body_start = if has_equals { 1 } else { 0 }
  let n = formula.length()
  let tokens : Array[FormulaToken] = []
  let raw_buf = StringBuilder()
  let flush_raw = fn() -> Unit {
    let s = raw_buf.to_string()
    if !s.is_empty() {
      tokens.push(Raw(s))
      raw_buf.reset()
    }
  }
  let bind_single_ref = fn(
    raw : String,
    target_sheet_id : String?,
    explicit_sheet : Bool,
    row_idx : Int32,
    col_idx : Int32,
    abs_row : Bool,
    abs_col : Bool,
  ) -> FormulaToken {
    let sid = match target_sheet_id {
      Some(id) => id
      None => host_sheet_id
    }
    match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
      (Some(rt), Some(ct)) =>
        match (rt.rank_to_id(row_idx), ct.rank_to_id(col_idx)) {
          (Some(rid), Some(cid)) =>
            CellRef({
              raw,
              sheet_id: target_sheet_id,
              explicit_sheet,
              abs_row,
              abs_col,
              row_id: rid,
              col_id: cid,
            })
          _ => InvalidRef("#REF!")
        }
      _ => InvalidRef("#REF!")
    }
  }
  let bind_range_ref = fn(
    raw : String,
    target_sheet_id : String?,
    explicit_sheet : Bool,
    sr : Int32,
    sc : Int32,
    sar : Bool,
    sac : Bool,
    er : Int32,
    ec : Int32,
    ear : Bool,
    eac : Bool,
  ) -> FormulaToken {
    let sid = match target_sheet_id {
      Some(id) => id
      None => host_sheet_id
    }
    match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
      (Some(rt), Some(ct)) =>
        match
          (
            rt.rank_to_id(sr),
            ct.rank_to_id(sc),
            rt.rank_to_id(er),
            ct.rank_to_id(ec),
          ) {
          (Some(srid), Some(scid), Some(erid), Some(ecid)) =>
            RangeRef({
              raw,
              sheet_id: target_sheet_id,
              explicit_sheet,
              start_abs_row: sar,
              start_abs_col: sac,
              end_abs_row: ear,
              end_abs_col: eac,
              start_row_id: srid,
              start_col_id: scid,
              end_row_id: erid,
              end_col_id: ecid,
            })
          _ => InvalidRef("#REF!")
        }
      _ => InvalidRef("#REF!")
    }
  }
  let mut i = body_start
  while i < n {
    let cu = formula.code_unit_at(i).to_int()
    // Preserve string literals verbatim.
    if cu == 34 {
      raw_buf.write_char('"')
      i = i + 1
      while i < n {
        let sc = formula.code_unit_at(i).to_int()
        raw_buf.write_string(formula[i:i + 1].to_owned())
        i = i + 1
        if sc == 34 {
          if i < n && formula.code_unit_at(i) == 34 {
            raw_buf.write_char('"')
            i = i + 1
          } else {
            break
          }
        }
      }
      continue
    }
    // Preserve error literals like #REF!, #DIV/0!, #VALUE!, #NAME?, #N/A.
    if cu == 35 {
      let start = i
      i = i + 1
      while i < n {
        let ec = formula.code_unit_at(i).to_int()
        if (ec >= 65 && ec <= 90) ||
          (ec >= 97 && ec <= 122) ||
          (ec >= 48 && ec <= 57) ||
          ec == 47 {
          i = i + 1
        } else if ec == 33 || ec == 63 {
          i = i + 1
          break
        } else {
          break
        }
      }
      raw_buf.write_string(formula[start:i].to_owned())
      continue
    }
    // Skip numbers cleanly so scientific notation like 1E5 isn't parsed as a ref.
    if is_digit(cu) {
      let start = i
      while i < n &&
            (
              is_digit(formula.code_unit_at(i).to_int()) ||
              formula.code_unit_at(i) == 46
            ) {
        i = i + 1
      }
      if i < n &&
        (formula.code_unit_at(i) == 69 || formula.code_unit_at(i) == 101) {
        i = i + 1
        if i < n &&
          (formula.code_unit_at(i) == 43 || formula.code_unit_at(i) == 45) {
          i = i + 1
        }
        while i < n && is_digit(formula.code_unit_at(i).to_int()) {
          i = i + 1
        }
      }
      raw_buf.write_string(formula[start:i].to_owned())
      continue
    }
    // Quoted sheet qualifier: 'Q1 Sales'!$C1:C$5
    if cu == 39 {
      match scan_quoted_sheet(formula, i) {
        Some((sheet_name, after_bang)) => {
          let resolved_sheet = resolve_sheet_id(sheet_name)
          match scan_a1_ref(formula, after_bang) {
            Some((_r1, sr, sc, sar, sac, end1)) => {
              flush_raw()
              if end1 < n && formula.code_unit_at(end1) == 58 {
                match scan_a1_ref(formula, end1 + 1) {
                  Some((_r2, er, ec, ear, eac, end2)) => {
                    let full_raw = formula[i:end2].to_owned()
                    match resolved_sheet {
                      Some(sid) =>
                        tokens.push(
                          bind_range_ref(
                            full_raw,
                            Some(sid),
                            true,
                            sr,
                            sc,
                            sar,
                            sac,
                            er,
                            ec,
                            ear,
                            eac,
                          ),
                        )
                      None => tokens.push(InvalidRef("#REF!"))
                    }
                    i = end2
                    continue
                  }
                  None => ()
                }
              }
              let full_raw = formula[i:end1].to_owned()
              match resolved_sheet {
                Some(sid) =>
                  tokens.push(
                    bind_single_ref(full_raw, Some(sid), true, sr, sc, sar, sac),
                  )
                None => tokens.push(InvalidRef("#REF!"))
              }
              i = end1
              continue
            }
            None => ()
          }
        }
        None => ()
      }
      raw_buf.write_char('\'')
      i = i + 1
      continue
    }
    // Unquoted sheet qualifier OR plain A1 cell/range ref OR identifier/function name.
    if is_ident_start(cu) {
      // First check unquoted `SheetName!`
      let mut j = i
      while j < n && is_ident_char(formula.code_unit_at(j).to_int()) {
        j = j + 1
      }
      if j < n && formula.code_unit_at(j) == 33 && formula.code_unit_at(i) != 36 {
        let sheet_name = formula[i:j].to_owned()
        let resolved_sheet = resolve_sheet_id(sheet_name)
        match scan_a1_ref(formula, j + 1) {
          Some((_r1, sr, sc, sar, sac, end1)) => {
            flush_raw()
            if end1 < n && formula.code_unit_at(end1) == 58 {
              match scan_a1_ref(formula, end1 + 1) {
                Some((_r2, er, ec, ear, eac, end2)) => {
                  let full_raw = formula[i:end2].to_owned()
                  match resolved_sheet {
                    Some(sid) =>
                      tokens.push(
                        bind_range_ref(
                          full_raw,
                          Some(sid),
                          true,
                          sr,
                          sc,
                          sar,
                          sac,
                          er,
                          ec,
                          ear,
                          eac,
                        ),
                      )
                    None => tokens.push(InvalidRef("#REF!"))
                  }
                  i = end2
                  continue
                }
                None => ()
              }
            }
            let full_raw = formula[i:end1].to_owned()
            match resolved_sheet {
              Some(sid) =>
                tokens.push(
                  bind_single_ref(full_raw, Some(sid), true, sr, sc, sar, sac),
                )
              None => tokens.push(InvalidRef("#REF!"))
            }
            i = end1
            continue
          }
          None => ()
        }
      }
      // Check plain A1 cell or A1:A1 range ref.
      match scan_a1_ref(formula, i) {
        Some((_r1, sr, sc, sar, sac, end1)) => {
          flush_raw()
          if end1 < n && formula.code_unit_at(end1) == 58 {
            match scan_a1_ref(formula, end1 + 1) {
              Some((_r2, er, ec, ear, eac, end2)) => {
                let full_raw = formula[i:end2].to_owned()
                tokens.push(
                  bind_range_ref(
                    full_raw,
                    None,
                    false,
                    sr,
                    sc,
                    sar,
                    sac,
                    er,
                    ec,
                    ear,
                    eac,
                  ),
                )
                i = end2
                continue
              }
              None => ()
            }
          }
          let full_raw = formula[i:end1].to_owned()
          tokens.push(bind_single_ref(full_raw, None, false, sr, sc, sar, sac))
          i = end1
          continue
        }
        None => {
          // Consume whole identifier so sub-slices aren't mistaken for cell refs.
          let end_ident = if j > i { j } else { i + 1 }
          raw_buf.write_string(formula[i:end_ident].to_owned())
          i = end_ident
          continue
        }
      }
    }
    raw_buf.write_string(formula[i:i + 1].to_owned())
    i = i + 1
  }
  flush_raw()
  { has_equals, tokens, }
}

///|
/// Resolves a `BoundRangeRef` into visible `(top_row, bottom_row, left_col, right_col)`
/// using P48 inner-boundary rules:
/// - Inner inserts expand the range.
/// - Outer inserts on either side are excluded.
/// - Endpoint deletes shrink inward to first/last survivor.
/// - Deleting all members returns `None` (`#REF!`).
pub fn resolve_range_visible_bounds(
  r : BoundRangeRef,
  host_sheet_id : String,
  get_axis_tree : (String, AxisKind) -> AxisTree?,
) -> (String, Int32, Int32, Int32, Int32)? {
  let sid = match r.sheet_id {
    Some(id) => id
    None => host_sheet_id
  }
  match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
    (Some(rt), Some(ct)) => {
      let (sr_raw, er_raw) = match
        (rt.id_to_raw_pos(r.start_row_id), rt.id_to_raw_pos(r.end_row_id)) {
        (Some((a, _)), Some((b, _))) => if a <= b { (a, b) } else { (b, a) }
        _ => return None
      }
      let (sc_raw, ec_raw) = match
        (ct.id_to_raw_pos(r.start_col_id), ct.id_to_raw_pos(r.end_col_id)) {
        (Some((a, _)), Some((b, _))) => if a <= b { (a, b) } else { (b, a) }
        _ => return None
      }
      let r_first = rt.first_visible_in_raw_range(sr_raw, er_raw)
      let r_last = rt.last_visible_in_raw_range(sr_raw, er_raw)
      let c_first = ct.first_visible_in_raw_range(sc_raw, ec_raw)
      let c_last = ct.last_visible_in_raw_range(sc_raw, ec_raw)
      match (r_first, r_last, c_first, c_last) {
        (Some((_, r0)), Some((_, r1)), Some((_, c0)), Some((_, c1))) =>
          Some((sid, r0, r1, c0, c1))
        _ => None
      }
    }
    _ => None
  }
}

///|
/// Serializes a bound `FormulaAst` in the final workbook view, rewriting sheet names
/// with proper escaping and emitting `#REF!` for deleted targets.
pub fn serialize_formula_ast(
  ast : FormulaAst,
  host_sheet_id : String,
  get_sheet_name : (String) -> String?,
  get_axis_tree : (String, AxisKind) -> AxisTree?,
) -> String {
  let sb = StringBuilder()
  if ast.has_equals {
    sb.write_char('=')
  }
  for tok in ast.tokens {
    match tok {
      Raw(s) | InvalidRef(s) => sb.write_string(s)
      CellRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        let sheet_prefix = if r.explicit_sheet {
          match get_sheet_name(sid) {
            Some(name) => format_sheet_qualifier(name)
            None => {
              sb.write_string("#REF!")
              continue
            }
          }
        } else {
          ""
        }
        match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
          (Some(rt), Some(ct)) =>
            match (rt.id_to_rank(r.row_id), ct.id_to_rank(r.col_id)) {
              (Some(ri), Some(ci)) => {
                sb.write_string(sheet_prefix)
                sb.write_string(
                  format_a1_addr(ri, ci, abs_row=r.abs_row, abs_col=r.abs_col),
                )
              }
              _ => sb.write_string("#REF!")
            }
          _ => sb.write_string("#REF!")
        }
      }
      RangeRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        let sheet_prefix = if r.explicit_sheet {
          match get_sheet_name(sid) {
            Some(name) => format_sheet_qualifier(name)
            None => {
              sb.write_string("#REF!")
              continue
            }
          }
        } else {
          ""
        }
        match resolve_range_visible_bounds(r, host_sheet_id, get_axis_tree) {
          Some((_, r0, r1, c0, c1)) => {
            sb.write_string(sheet_prefix)
            sb.write_string(
              format_a1_addr(
                r0,
                c0,
                abs_row=r.start_abs_row,
                abs_col=r.start_abs_col,
              ),
            )
            sb.write_char(':')
            sb.write_string(
              format_a1_addr(
                r1,
                c1,
                abs_row=r.end_abs_row,
                abs_col=r.end_abs_col,
              ),
            )
          }
          None => sb.write_string("#REF!")
        }
      }
    }
  }
  sb.to_string()
}

///|
/// Shifts a formula during copy-fill: shifts relative components in the author's
/// view first, then binds the shifted coordinates to target `AxisId`s.
pub fn copy_fill_shift_and_bind(
  formula : String,
  host_sheet_id : String,
  row_delta : Int32,
  col_delta : Int32,
  resolve_sheet_id : (String) -> String?,
  get_axis_tree : (String, AxisKind) -> AxisTree?,
) -> FormulaAst {
  let ast = parse_and_bind_formula(
    formula, host_sheet_id, resolve_sheet_id, get_axis_tree,
  )
  let shifted_tokens : Array[FormulaToken] = []
  let shift_one = fn(
    sid : String,
    row_id : AxisId,
    col_id : AxisId,
    abs_row : Bool,
    abs_col : Bool,
  ) -> (AxisId, AxisId)? {
    match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
      (Some(rt), Some(ct)) =>
        match (rt.id_to_rank(row_id), ct.id_to_rank(col_id)) {
          (Some(r), Some(c)) => {
            let nr = if abs_row { r } else { r + row_delta }
            let nc = if abs_col { c } else { c + col_delta }
            if nr < 0 || nr >= ExcelMaxRows || nc < 0 || nc >= ExcelMaxCols {
              return None
            }
            match (rt.rank_to_id(nr), ct.rank_to_id(nc)) {
              (Some(nrid), Some(ncid)) => Some((nrid, ncid))
              _ => None
            }
          }
          _ => None
        }
      _ => None
    }
  }
  for tok in ast.tokens {
    match tok {
      Raw(_) | InvalidRef(_) => shifted_tokens.push(tok)
      CellRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        match shift_one(sid, r.row_id, r.col_id, r.abs_row, r.abs_col) {
          Some((nrid, ncid)) =>
            shifted_tokens.push(CellRef({ ..r, row_id: nrid, col_id: ncid, }))
          None => shifted_tokens.push(InvalidRef("#REF!"))
        }
      }
      RangeRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        let s = shift_one(
          sid,
          r.start_row_id,
          r.start_col_id,
          r.start_abs_row,
          r.start_abs_col,
        )
        let e = shift_one(
          sid,
          r.end_row_id,
          r.end_col_id,
          r.end_abs_row,
          r.end_abs_col,
        )
        match (s, e) {
          (Some((srid, scid)), Some((erid, ecid))) =>
            shifted_tokens.push(
              RangeRef({
                ..r,
                start_row_id: srid,
                start_col_id: scid,
                end_row_id: erid,
                end_col_id: ecid,
              }),
            )
          _ => shifted_tokens.push(InvalidRef("#REF!"))
        }
      }
    }
  }
  { has_equals: ast.has_equals, tokens: shifted_tokens, }
}

///|
/// Returns true if a formula references any of the provided `(sheet, axis, id)` targets.
pub fn formula_references_axis_id(
  ast : FormulaAst,
  host_sheet_id : String,
  target_sheet : String,
  axis : AxisKind,
  target_id : AxisId,
  get_axis_tree : (String, AxisKind) -> AxisTree?,
) -> Bool {
  for tok in ast.tokens {
    match tok {
      CellRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        if sid == target_sheet {
          match axis {
            Row => if r.row_id == target_id { return true }
            Column => if r.col_id == target_id { return true }
          }
        }
      }
      RangeRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        if sid == target_sheet {
          match get_axis_tree(sid, axis) {
            Some(tree) => {
              let (a_id, b_id) = match axis {
                Row => (r.start_row_id, r.end_row_id)
                Column => (r.start_col_id, r.end_col_id)
              }
              match
                (
                  tree.id_to_raw_pos(a_id),
                  tree.id_to_raw_pos(b_id),
                  tree.id_to_raw_pos(target_id),
                ) {
                (Some((p0, _)), Some((p1, _)), Some((pt, _))) => {
                  let lo = if p0 <= p1 { p0 } else { p1 }
                  let hi = if p0 <= p1 { p1 } else { p0 }
                  if pt >= lo && pt <= hi {
                    return true
                  }
                }
                _ => ()
              }
            }
            None => ()
          }
        }
      }
      _ => ()
    }
  }
  false
}
