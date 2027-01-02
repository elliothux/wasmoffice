///|
/// Excel Table (`xl/tables/table*.xml`) schema registry, structured reference
/// parsing/resolution, workbook-scoped formula classification, and `SUMIF`.

///|
/// Metadata describing one OOXML Worksheet Table range and its column names.
#derive(Debug, Eq)
pub(all) struct TableDef {
  name : String
  sheet_name : String
  r1 : Int32
  c1 : Int32
  r2 : Int32
  c2 : Int32
  header_row_count : Int32
  totals_row_count : Int32
  columns : ReadOnlyArray[String]
}

///|
fn clone_tables_map(src : Map[String, TableDef]) -> Map[String, TableDef] {
  let out : Map[String, TableDef] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
/// Register or replace an Excel table definition used to resolve structured references.
pub fn CalcWorkbook::register_table(
  self : CalcWorkbook,
  table : TableDef,
) -> Unit {
  self.tables[table.name.to_lower()] = table
}

///|
/// Return all registered table definitions.
pub fn CalcWorkbook::table_defs(self : CalcWorkbook) -> Array[TableDef] {
  let out : Array[TableDef] = []
  self.tables.each((_, v) => out.push(v))
  out
}

///|
/// Resolve a structured table reference (`Table1[Col]`, `Table1[[#Data],[Col]]`,
/// `Table1[#All]`, etc.) into `(sheet_id, r1, c1, r2, c2)`.
pub fn CalcWorkbook::resolve_structured_ref(
  self : CalcWorkbook,
  table_name : String,
  specifier : String?,
  column : String?,
) -> (Int32, Int32, Int32, Int32, Int32)? {
  guard self.tables.get(table_name.to_lower()) is Some(td) else { return None }
  guard self.find_sheet_id(td.sheet_name) is Some(sid) else { return None }
  let (lo_r, hi_r) = match specifier {
    None => (td.r1 + td.header_row_count, td.r2 - td.totals_row_count)
    Some(raw_spec) =>
      match raw_spec.to_upper() {
        "#DATA" => (td.r1 + td.header_row_count, td.r2 - td.totals_row_count)
        "#ALL" => (td.r1, td.r2)
        "#HEADERS" =>
          if td.header_row_count <= 0 {
            return None
          } else {
            (td.r1, td.r1 + td.header_row_count - 1)
          }
        "#TOTALS" =>
          if td.totals_row_count <= 0 {
            return None
          } else {
            (td.r2 - td.totals_row_count + 1, td.r2)
          }
        _ => return None
      }
  }
  if lo_r < 1 || hi_r < lo_r || hi_r > @store.MAX_ROW {
    return None
  }
  let (lo_c, hi_c) = match column {
    None => (td.c1, td.c2)
    Some(col_name) => {
      let target = col_name.to_lower()
      let mut found : Int32? = None
      for i in 0..<td.columns.length() {
        if td.columns[i].to_lower() == target {
          found = Some(td.c1 + i)
          break
        }
      }
      match found {
        Some(c) if c >= 1 && c <= @store.MAX_COL => (c, c)
        _ => return None
      }
    }
  }
  if lo_c < 1 || hi_c < lo_c || hi_c > @store.MAX_COL {
    return None
  }
  Some((sid, lo_r, lo_c, hi_r, hi_c))
}

///|
fn CalcWorkbook::classify_ast_in_wb(
  self : CalcWorkbook,
  formula_sheet_id : Int32,
  expr : Expr,
  unsupported : Array[String],
  visiting_names : Array[String],
) -> String? {
  match expr {
    EmptyArg
    | Number(_)
    | Text(_)
    | Bool(_)
    | Error(_)
    | CellRef(..)
    | RangeRef(..)
    | SpillRef(..) => None
    StructuredRef(table~, specifier~, column~) =>
      if self.resolve_structured_ref(table, specifier, column) is Some(_) {
        None
      } else {
        Some("structured table reference: \{table}")
      }
    NameRef(name) => {
      guard self.resolve_defined_name_entry(formula_sheet_id, name)
        is Some((key, entry)) else {
        return Some("undefined name: \{name}")
      }
      guard entry.ast is Some(dn_ast) else {
        return Some("unresolved defined name: \{name}")
      }
      let vkey = defined_name_visit_key(key.0, key.1)
      if visiting_names.length() >= 16 ||
        !push_unique_visit(visiting_names, vkey) {
        return Some("cyclic defined name: \{name}")
      }
      let next_sid = self
        .resolve_defined_name_target_sid(formula_sheet_id, entry)
        .unwrap_or(formula_sheet_id)
      let res = self.classify_ast_in_wb(
        next_sid, dn_ast, unsupported, visiting_names,
      )
      ignore(visiting_names.pop())
      res
    }
    RefUnion(items) => {
      for item in items {
        if self.classify_ast_in_wb(
            formula_sheet_id, item, unsupported, visiting_names,
          )
          is Some(reason) {
          return Some(reason)
        }
      }
      None
    }
    Unary(expr~, ..) =>
      self.classify_ast_in_wb(
        formula_sheet_id, expr, unsupported, visiting_names,
      )
    Binary(left~, right~, ..) => {
      if self.classify_ast_in_wb(
          formula_sheet_id, left, unsupported, visiting_names,
        )
        is Some(reason) {
        return Some(reason)
      }
      self.classify_ast_in_wb(
        formula_sheet_id, right, unsupported, visiting_names,
      )
    }
    Call(name~, args~) => {
      let upper = name.to_upper()
      if is_dynamic_ref_function(upper) {
        return Some("dynamic reference function: \{upper}")
      }
      if !is_supported_function(upper) {
        push_unique_string(unsupported, upper)
      }
      for arg in args {
        if self.classify_ast_in_wb(
            formula_sheet_id, arg, unsupported, visiting_names,
          )
          is Some(reason) {
          return Some(reason)
        }
      }
      None
    }
  }
}

///|
fn CalcWorkbook::classify_formula_ast(
  self : CalcWorkbook,
  formula_sheet_id : Int32,
  ast : Expr,
) -> FormulaCapability {
  let unsupported : Array[String] = []
  match self.classify_ast_in_wb(formula_sheet_id, ast, unsupported, []) {
    Some(reason) => FormulaCapability::UnresolvedDeps(reason)
    None =>
      if unsupported.is_empty() {
        FormulaCapability::Computable
      } else {
        FormulaCapability::UnsupportedFunction(unsupported)
      }
  }
}

///|
fn CalcWorkbook::shift_tables_for_axis(
  self : CalcWorkbook,
  sheet_name : String,
  t : AxisTransform,
) -> Unit {
  let next : Map[String, TableDef] = Map([])
  self.tables.each((k, td) => {
    if !@store.eq_sheet_name(td.sheet_name, sheet_name) {
      next[k] = td
      return
    }
    let (rs, _) = transform_span(td.r1, td.r2, t, true)
    let (cs, _) = transform_span(td.c1, td.c2, t, false)
    match (rs, cs) {
      (Some((r1, r2)), Some((c1, c2))) =>
        next[k] = TableDef::{ ..td, r1, c1, r2, c2, }
      _ => ()
    }
  })
  self.tables = next
}

///|
fn format_structured_ref(
  table : String,
  specifier : String?,
  column : String?,
) -> String {
  match (specifier, column) {
    (None, Some(col)) => "\{table}[\{col}]"
    (Some(spec), None) => "\{table}[\{spec}]"
    (Some(spec), Some(col)) => "\{table}[[\{spec}],[\{col}]]"
    (None, None) => "\{table}[]"
  }
}

///|
fn Parser::read_bracket_item(self : Parser) -> Result[String, String] {
  guard self.peek() == Some('[') else {
    return Err("expected '[' in structured reference")
  }
  self.pos += 1
  let out = StringBuilder()
  while self.pos < self.len {
    let cu = self.src[self.pos]
    self.pos += 1
    if cu == '\'' && self.pos < self.len {
      let next_cu = self.src[self.pos]
      if next_cu == '\'' ||
        next_cu == '#' ||
        next_cu == '[' ||
        next_cu == ']' ||
        next_cu == '@' {
        out.write_char(next_cu.to_int().to_char().unwrap())
        self.pos += 1
        continue
      }
    }
    if cu == ']' {
      return Ok(out.to_string().trim().to_owned())
    }
    out.write_char(cu.to_int().to_char().unwrap())
  }
  Err("unterminated structured reference bracket")
}

///|
fn Parser::parse_structured_ref(
  self : Parser,
  table : String,
) -> Result[Expr, String] {
  // Handle nested `Table1[[#Data],[Col]]` as well as `Table1[Col]` and `Table1[#Data]`.
  guard self.peek() == Some('[') else {
    return Err("expected '[' in structured reference")
  }
  if self.pos + 1 < self.len && self.src[self.pos + 1] == '[' {
    self.pos += 1
    let first = match self.read_bracket_item() {
      Ok(s) => s
      Err(msg) => return Err(msg)
    }
    self.skip_ws()
    if self.peek() == Some(']') {
      self.pos += 1
      if first.has_prefix("#") {
        return Ok(
          Expr::StructuredRef(table~, specifier=Some(first), column=None),
        )
      }
      return Ok(Expr::StructuredRef(table~, specifier=None, column=Some(first)))
    }
    guard self.peek() == Some(',') else {
      return Err("expected ',' or ']' in structured reference")
    }
    self.pos += 1
    self.skip_ws()
    let second = match self.read_bracket_item() {
      Ok(s) => s
      Err(msg) => return Err(msg)
    }
    self.skip_ws()
    guard self.peek() == Some(']') else {
      return Err("expected closing ']' in structured reference")
    }
    self.pos += 1
    return Ok(
      Expr::StructuredRef(table~, specifier=Some(first), column=Some(second)),
    )
  }
  let inner = match self.read_bracket_item() {
    Ok(s) => s
    Err(msg) => return Err(msg)
  }
  if inner.has_prefix("#") {
    Ok(Expr::StructuredRef(table~, specifier=Some(inner), column=None))
  } else {
    Ok(Expr::StructuredRef(table~, specifier=None, column=Some(inner)))
  }
}

///|
fn EvalCtx::resolve_rect_arg(
  self : EvalCtx,
  arg : Expr,
) -> (Int32, Int32, Int32, Int32, Int32)? {
  match arg {
    RangeRef(sheet~, start~, end~) => {
      guard self.resolve_target_sheet(sheet) is Some(sid) else { return None }
      guard start.resolve(self.dr, self.dc) is Some(s) else { return None }
      guard end.resolve(self.dr, self.dc) is Some(e) else { return None }
      Some((sid, s.0.min(e.0), s.1.min(e.1), s.0.max(e.0), s.1.max(e.1)))
    }
    CellRef(sheet~, coord~) => {
      guard self.resolve_target_sheet(sheet) is Some(sid) else { return None }
      guard coord.resolve(self.dr, self.dc) is Some((r, c)) else { return None }
      Some((sid, r, c, r, c))
    }
    StructuredRef(table~, specifier~, column~) =>
      self.wb.resolve_structured_ref(table, specifier, column)
    NameRef(name) =>
      match self.with_defined_name_scope(name) {
        Some((sub, dn_ast, _)) => {
          let res = sub.resolve_rect_arg(dn_ast)
          ignore(self.visiting_names.pop())
          res
        }
        None => None
      }
    _ => None
  }
}

///|
fn wildcard_match_ci(pattern : String, text : String) -> Bool {
  let p = pattern.to_lower()
  let t = text.to_lower()
  let plen = p.length()
  let tlen = t.length()
  let mut pi = 0
  let mut ti = 0
  let mut star_pi = -1
  let mut star_ti = -1
  while ti < tlen {
    if pi < plen {
      let pch = p[pi]
      if pch == '*' {
        star_pi = pi
        star_ti = ti
        pi += 1
        continue
      }
      if pch == '~' && pi + 1 < plen {
        if t[ti] == p[pi + 1] {
          pi += 2
          ti += 1
          continue
        }
      } else if pch == '?' || pch == t[ti] {
        pi += 1
        ti += 1
        continue
      }
    }
    if star_pi >= 0 {
      pi = star_pi + 1
      star_ti += 1
      ti = star_ti
    } else {
      return false
    }
  }
  while pi < plen && p[pi] == '*' {
    pi += 1
  }
  pi == plen
}

///|
fn matches_criteria(
  value : @store.CellValue,
  criteria : @store.CellValue,
) -> Bool {
  match criteria {
    Empty =>
      match value {
        Empty => true
        Number(n) => n == 0.0
        _ => false
      }
    Number(cn) =>
      match value {
        Number(vn) => vn == cn
        _ => false
      }
    Bool(cb) =>
      match value {
        Bool(vb) => vb == cb
        _ => false
      }
    Error(ce) =>
      match value {
        Error(ve) => ve == ce
        _ => false
      }
    Text(raw) => {
      let (op, rhs_str) = if raw.has_prefix(">=") {
        (">=", raw[2:].to_owned())
      } else if raw.has_prefix("<=") {
        ("<=", raw[2:].to_owned())
      } else if raw.has_prefix("<>") {
        ("<>", raw[2:].to_owned())
      } else if raw.has_prefix(">") {
        (">", raw[1:].to_owned())
      } else if raw.has_prefix("<") {
        ("<", raw[1:].to_owned())
      } else if raw.has_prefix("=") {
        ("=", raw[1:].to_owned())
      } else {
        ("", raw)
      }
      if op.is_empty() {
        return match value {
          Text(vt) => wildcard_match_ci(rhs_str, vt)
          Number(vn) =>
            match parse_double_ascii(rhs_str.trim()) {
              Ok(cn) => vn == cn
              Err(_) => false
            }
          Bool(vb) => {
            let u = rhs_str.trim().to_owned().to_upper()
            (u == "TRUE" && vb) || (u == "FALSE" && !vb)
          }
          Empty => rhs_str.is_empty()
          Error(_) => false
        }
      }
      if op == "=" && rhs_str.is_empty() {
        return value is Empty
      }
      if op == "<>" && rhs_str.is_empty() {
        return !(value is Empty)
      }
      if parse_double_ascii(rhs_str.trim()) is Ok(cn) {
        return match value {
          Number(vn) =>
            match op {
              "=" => vn == cn
              "<>" => vn != cn
              ">" => vn > cn
              ">=" => vn >= cn
              "<" => vn < cn
              "<=" => vn <= cn
              _ => false
            }
          _ => op == "<>"
        }
      }
      match value {
        Text(vt) =>
          match op {
            "=" => wildcard_match_ci(rhs_str, vt)
            "<>" => !wildcard_match_ci(rhs_str, vt)
            ">" => vt.to_lower().compare(rhs_str.to_lower()) > 0
            ">=" => vt.to_lower().compare(rhs_str.to_lower()) >= 0
            "<" => vt.to_lower().compare(rhs_str.to_lower()) < 0
            "<=" => vt.to_lower().compare(rhs_str.to_lower()) <= 0
            _ => false
          }
        Empty => op == "<>"
        _ => op == "<>"
      }
    }
  }
}

///|
fn EvalCtx::eval_sumif(self : EvalCtx, args : ReadOnlyArray[Expr]) -> EvalVal {
  if args.length() < 2 || args.length() > 3 {
    return Scalar(Error("#VALUE!"))
  }
  let (cond_sid, cr1, cc1, cr2, cc2) = match self.resolve_rect_arg(args[0]) {
    Some(rect) => rect
    None => return Scalar(Error("#REF!"))
  }
  let criteria = self.eval_expr(args[1]).as_scalar()
  if criteria is Error(e) {
    return Scalar(Error(e))
  }
  let (sum_sid, sr1, sc1) = if args.length() == 3 && !(args[2] is EmptyArg) {
    match self.resolve_rect_arg(args[2]) {
      Some((sid, r1, c1, _, _)) => (sid, r1, c1)
      None => return Scalar(Error("#REF!"))
    }
  } else {
    (cond_sid, cr1, cc1)
  }
  let rows = cr2 - cr1 + 1
  let cols = cc2 - cc1 + 1
  let sr2 = sr1 + rows - 1
  let sc2 = sc1 + cols - 1
  if sr2 > @store.MAX_ROW || sc2 > @store.MAX_COL {
    return Scalar(Error("#VALUE!"))
  }
  self.ensure_range_formulas_fresh(cond_sid, cr1, cc1, cr2, cc2)
  self.ensure_range_formulas_fresh(sum_sid, sr1, sc1, sr2, sc2)
  self.record_dep(
    DepTarget::Range(sheet_id=cond_sid, r1=cr1, c1=cc1, r2=cr2, c2=cc2),
    DepFacet::Value,
  )
  self.record_dep(
    DepTarget::Range(sheet_id=sum_sid, r1=sr1, c1=sc1, r2=sr2, c2=sc2),
    DepFacet::Value,
  )
  let acc = Kulisch34::zero()
  for dr in 0..<rows {
    for dc in 0..<cols {
      let ckey = CellKey::{ sheet_id: cond_sid, row: cr1 + dr, col: cc1 + dc, }
      let cval = match self.wb.formulas.get(ckey) {
        Some(fe) => fe.cached_value
        None => self.wb.raw_grid_value(cond_sid, cr1 + dr, cc1 + dc)
      }
      if matches_criteria(cval, criteria) {
        let skey = CellKey::{ sheet_id: sum_sid, row: sr1 + dr, col: sc1 + dc, }
        let sval = match self.wb.formulas.get(skey) {
          Some(fe) => fe.cached_value
          None => self.wb.raw_grid_value(sum_sid, sr1 + dr, sc1 + dc)
        }
        match sval {
          Number(n) => acc.add(n)
          Error(e) => return Scalar(Error(e))
          _ => ()
        }
      }
    }
  }
  Scalar(Number(acc.finalize()))
}
