///|
/// Dependency closure index and arithmetic + SUM formula evaluator for P48 XLSX.

///|
/// Dependency index for invalidating affected formula closures.
pub struct DependencyIndex {
  /// `formula_cell_key` -> `(host_sheet_id, direct_cell_keys, range_deps, sheet_deps)`
  formula_deps : Map[
    String,
    (String, Array[String], Array[(String, BoundRangeRef)], Array[String]),
  ]
  /// Reverse map `target_cell_key` -> formula_cell_keys
  direct_rev : Map[String, Array[String]]
}

///|
pub fn DependencyIndex::new() -> DependencyIndex {
  { formula_deps: Map([]), direct_rev: Map([]), }
}

///|
pub fn DependencyIndex::estimated_bytes(self : DependencyIndex) -> Int64 {
  let mut total = 64L
  for k, v in self.formula_deps {
    total = total + estimate_string_bytes(k) + 64L
    total = total + v.1.length().to_int64() * 48L
    total = total + v.2.length().to_int64() * 128L
    total = total + v.3.length().to_int64() * 32L
  }
  for k, list in self.direct_rev {
    total = total + estimate_string_bytes(k) + list.length().to_int64() * 40L
  }
  total
}

///|
pub fn DependencyIndex::remove_formula(
  self : DependencyIndex,
  formula_key : String,
) -> Unit {
  match self.formula_deps.get(formula_key) {
    Some((_, directs, _, _)) => {
      for dk in directs {
        match self.direct_rev.get(dk) {
          Some(list) => {
            let kept : Array[String] = []
            for item in list {
              if item != formula_key {
                kept.push(item)
              }
            }
            if kept.is_empty() {
              self.direct_rev.remove(dk)
            } else {
              self.direct_rev[dk] = kept
            }
          }
          None => ()
        }
      }
      self.formula_deps.remove(formula_key)
    }
    None => ()
  }
}

///|
pub fn DependencyIndex::set_formula(
  self : DependencyIndex,
  formula_key : String,
  host_sheet_id : String,
  ast : FormulaAst,
) -> Unit {
  self.remove_formula(formula_key)
  let directs : Array[String] = []
  let ranges : Array[(String, BoundRangeRef)] = []
  let sheets : Array[String] = []
  for tok in ast.tokens {
    match tok {
      CellRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        let ck = CellKey::{ sheet: sid, row: r.row_id, column: r.col_id, }.key()
        if !directs.contains(ck) {
          directs.push(ck)
        }
        if !sheets.contains(sid) {
          sheets.push(sid)
        }
      }
      RangeRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        ranges.push((sid, r))
        if !sheets.contains(sid) {
          sheets.push(sid)
        }
      }
      _ => ()
    }
  }
  self.formula_deps[formula_key] = (host_sheet_id, directs, ranges, sheets)
  for dk in directs {
    match self.direct_rev.get(dk) {
      Some(list) => if !list.contains(formula_key) { list.push(formula_key) }
      None => self.direct_rev[dk] = [formula_key]
    }
  }
}

///|
/// Computes the full transitive closure of formula cell keys affected by
/// `changed_cells` or `changed_sheets`.
pub fn DependencyIndex::invalidate_closure(
  self : DependencyIndex,
  changed_cells : Array[CellKey],
  changed_sheets : Array[String],
  get_axis_tree : (String, AxisKind) -> AxisTree?,
) -> Array[String] {
  let visited : Map[String, Bool] = Map([])
  let queue : Array[CellKey] = changed_cells.copy()
  let result : Array[String] = []
  let mark_formula = fn(fk : String) -> Unit {
    if !visited.contains(fk) {
      visited[fk] = true
      result.push(fk)
    }
  }
  for fk, entry in self.formula_deps {
    let (_, _, _, sheets) = entry
    for cs in changed_sheets {
      if sheets.contains(cs) {
        mark_formula(fk)
        break
      }
    }
  }
  let mut q_idx = 0
  let key_to_cell : Map[String, CellKey] = Map([])
  for ck in queue {
    key_to_cell[ck.key()] = ck
  }
  while q_idx < queue.length() {
    let ck = queue[q_idx]
    q_idx = q_idx + 1
    let ckey = ck.key()
    match self.direct_rev.get(ckey) {
      Some(list) =>
        for fk in list {
          mark_formula(fk)
        }
      None => ()
    }
    for fk, entry in self.formula_deps {
      if visited.contains(fk) {
        continue
      }
      let (host_sid, _, ranges, _) = entry
      for pair in ranges {
        let (sid, r) = pair
        if sid != ck.sheet {
          continue
        }
        match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
          (Some(rt), Some(ct)) =>
            match
              (
                rt.id_to_raw_pos(r.start_row_id),
                rt.id_to_raw_pos(r.end_row_id),
                ct.id_to_raw_pos(r.start_col_id),
                ct.id_to_raw_pos(r.end_col_id),
                rt.id_to_raw_pos(ck.row),
                ct.id_to_raw_pos(ck.column),
              ) {
              (
                Some((r0, _)),
                Some((r1, _)),
                Some((c0, _)),
                Some((c1, _)),
                Some((cr, _)),
                Some((cc, _)),
              ) => {
                let rlo = if r0 <= r1 { r0 } else { r1 }
                let rhi = if r0 <= r1 { r1 } else { r0 }
                let clo = if c0 <= c1 { c0 } else { c1 }
                let chi = if c0 <= c1 { c1 } else { c0 }
                if cr >= rlo && cr <= rhi && cc >= clo && cc <= chi {
                  mark_formula(fk)
                  break
                }
              }
              _ => ()
            }
          _ => ()
        }
        let _ = host_sid
      }
    }
  }
  // Propagate transitively across downstream formula-to-formula references.
  let mut r_idx = 0
  while r_idx < result.length() {
    let fk = result[r_idx]
    r_idx = r_idx + 1
    match self.direct_rev.get(fk) {
      Some(downstream) =>
        for dfk in downstream {
          mark_formula(dfk)
        }
      None => ()
    }
  }
  result.sort()
  result
}

///|
/// Simple evaluator token stream produced when lowering `FormulaAst` for arithmetic + SUM.
priv enum EvalTok {
  ENum(Double)
  EVal(EvalValue)
  EIdent(String)
  EOp(String)
  ELParen
  ERParen
  EComma
  ERange(Array[EvalValue])
}

///|
priv struct EvalParser {
  tokens : Array[EvalTok]
  mut pos : Int32
}

///|
fn eval_as_num(v : EvalValue) -> Result[Double, String] {
  match v {
    Empty => Ok(0.0)
    Num(n) => Ok(n)
    Bool(b) => Ok(if b { 1.0 } else { 0.0 })
    Err(e) => Err(e)
    Text(_) => Err("#VALUE!")
  }
}

///|
fn EvalParser::peek(self : EvalParser) -> EvalTok? {
  if self.pos < self.tokens.length() {
    Some(self.tokens[self.pos])
  } else {
    None
  }
}

///|
fn EvalParser::parse_expr(self : EvalParser) -> EvalValue {
  let mut left = self.parse_term()
  while self.pos < self.tokens.length() {
    match self.peek() {
      Some(EOp("+")) => {
        self.pos = self.pos + 1
        let right = self.parse_term()
        match (eval_as_num(left), eval_as_num(right)) {
          (Ok(a), Ok(b)) => left = Num(a + b)
          (Err(e), _) => left = Err(e)
          (_, Err(e)) => left = Err(e)
        }
      }
      Some(EOp("-")) => {
        self.pos = self.pos + 1
        let right = self.parse_term()
        match (eval_as_num(left), eval_as_num(right)) {
          (Ok(a), Ok(b)) => left = Num(a - b)
          (Err(e), _) => left = Err(e)
          (_, Err(e)) => left = Err(e)
        }
      }
      _ => break
    }
  }
  left
}

///|
fn EvalParser::parse_term(self : EvalParser) -> EvalValue {
  let mut left = self.parse_unary()
  while self.pos < self.tokens.length() {
    match self.peek() {
      Some(EOp("*")) => {
        self.pos = self.pos + 1
        let right = self.parse_unary()
        match (eval_as_num(left), eval_as_num(right)) {
          (Ok(a), Ok(b)) => left = Num(a * b)
          (Err(e), _) => left = Err(e)
          (_, Err(e)) => left = Err(e)
        }
      }
      Some(EOp("/")) => {
        self.pos = self.pos + 1
        let right = self.parse_unary()
        match (eval_as_num(left), eval_as_num(right)) {
          (Ok(a), Ok(b)) =>
            if b == 0.0 {
              left = Err("#DIV/0!")
            } else {
              left = Num(a / b)
            }
          (Err(e), _) => left = Err(e)
          (_, Err(e)) => left = Err(e)
        }
      }
      _ => break
    }
  }
  left
}

///|
fn EvalParser::parse_unary(self : EvalParser) -> EvalValue {
  match self.peek() {
    Some(EOp("+")) => {
      self.pos = self.pos + 1
      match eval_as_num(self.parse_unary()) {
        Ok(v) => Num(v)
        Err(e) => Err(e)
      }
    }
    Some(EOp("-")) => {
      self.pos = self.pos + 1
      match eval_as_num(self.parse_unary()) {
        Ok(v) => Num(-v)
        Err(e) => Err(e)
      }
    }
    _ => self.parse_primary()
  }
}

///|
fn EvalParser::parse_primary(self : EvalParser) -> EvalValue {
  match self.peek() {
    Some(ENum(n)) => {
      self.pos = self.pos + 1
      Num(n)
    }
    Some(EVal(v)) => {
      self.pos = self.pos + 1
      v
    }
    Some(ERange(_)) => {
      self.pos = self.pos + 1
      Err("#VALUE!")
    }
    Some(ELParen) => {
      self.pos = self.pos + 1
      let v = self.parse_expr()
      if self.peek() is Some(ERParen) {
        self.pos = self.pos + 1
      }
      v
    }
    Some(EIdent(name)) => {
      self.pos = self.pos + 1
      let upper = name.to_upper()
      if upper == "TRUE" {
        return Bool(true)
      }
      if upper == "FALSE" {
        return Bool(false)
      }
      if self.peek() is Some(ELParen) {
        self.pos = self.pos + 1
        if upper == "SUM" {
          let mut acc = 0.0
          let mut first_err : String? = None
          if !(self.peek() is Some(ERParen)) {
            while true {
              match self.peek() {
                Some(ERange(vals)) => {
                  self.pos = self.pos + 1
                  for item in vals {
                    match item {
                      Num(x) => acc = acc + x
                      Bool(b) => if b { acc = acc + 1.0 }
                      Err(e) => if first_err is None { first_err = Some(e) }
                      Empty | Text(_) => ()
                    }
                  }
                }
                _ => {
                  let v = self.parse_expr()
                  match v {
                    Num(x) => acc = acc + x
                    Bool(b) => if b { acc = acc + 1.0 }
                    Err(e) => if first_err is None { first_err = Some(e) }
                    Empty | Text(_) => ()
                  }
                }
              }
              if self.peek() is Some(EComma) {
                self.pos = self.pos + 1
              } else {
                break
              }
            }
          }
          if self.peek() is Some(ERParen) {
            self.pos = self.pos + 1
          }
          match first_err {
            Some(e) => Err(e)
            None => Num(acc)
          }
        } else {
          Err("#NAME?")
        }
      } else {
        Err("#NAME?")
      }
    }
    _ => Err("#VALUE!")
  }
}

///|
fn tokenize_raw_for_eval(s : String, out : Array[EvalTok]) -> Unit {
  let n = s.length()
  let mut i = 0
  while i < n {
    let cu = s.code_unit_at(i).to_int()
    if cu == 32 || cu == 9 || cu == 10 || cu == 13 {
      i = i + 1
      continue
    }
    if cu == 40 {
      out.push(ELParen)
      i = i + 1
      continue
    }
    if cu == 41 {
      out.push(ERParen)
      i = i + 1
      continue
    }
    if cu == 44 {
      out.push(EComma)
      i = i + 1
      continue
    }
    if cu == 43 || cu == 45 || cu == 42 || cu == 47 || cu == 94 {
      out.push(EOp(s[i:i + 1].to_owned()))
      i = i + 1
      continue
    }
    if cu == 35 {
      let start = i
      i = i + 1
      while i < n {
        let ec = s.code_unit_at(i).to_int()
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
      out.push(EVal(Err(s[start:i].to_owned())))
      continue
    }
    if is_digit(cu) || cu == 46 {
      let start = i
      while i < n &&
            (is_digit(s.code_unit_at(i).to_int()) || s.code_unit_at(i) == 46) {
        i = i + 1
      }
      let num_str = s[start:i].to_owned()
      let parsed = parse_decimal_double(num_str)
      out.push(ENum(parsed))
      continue
    }
    if is_ident_start(cu) {
      let start = i
      while i < n && is_ident_char(s.code_unit_at(i).to_int()) {
        i = i + 1
      }
      out.push(EIdent(s[start:i].to_owned()))
      continue
    }
    if cu == 34 {
      i = i + 1
      let sb = StringBuilder()
      while i < n {
        let sc = s.code_unit_at(i).to_int()
        if sc == 34 {
          if i + 1 < n && s.code_unit_at(i + 1) == 34 {
            sb.write_char('"')
            i = i + 2
          } else {
            i = i + 1
            break
          }
        } else {
          sb.write_string(s[i:i + 1].to_owned())
          i = i + 1
        }
      }
      out.push(EVal(Text(sb.to_string())))
      continue
    }
    i = i + 1
  }
}

///|
/// Evaluates a bound `FormulaAst` supporting basic arithmetic (`+ - * /`), parens,
/// cell refs, range refs, and `SUM(...)`, propagating `#REF!` and `#DIV/0!`.
pub fn eval_formula_ast(
  ast : FormulaAst,
  host_sheet_id : String,
  get_axis_tree : (String, AxisKind) -> AxisTree?,
  eval_cell_fn : (String, AxisId, AxisId) -> EvalValue,
) -> EvalValue {
  let eval_tokens : Array[EvalTok] = []
  for tok in ast.tokens {
    match tok {
      Raw(s) => tokenize_raw_for_eval(s, eval_tokens)
      InvalidRef(e) => eval_tokens.push(EVal(Err(e)))
      CellRef(r) => {
        let sid = match r.sheet_id {
          Some(id) => id
          None => host_sheet_id
        }
        match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
          (Some(rt), Some(ct)) =>
            match (rt.id_to_rank(r.row_id), ct.id_to_rank(r.col_id)) {
              (Some(_), Some(_)) =>
                eval_tokens.push(EVal(eval_cell_fn(sid, r.row_id, r.col_id)))
              _ => eval_tokens.push(EVal(Err("#REF!")))
            }
          _ => eval_tokens.push(EVal(Err("#REF!")))
        }
      }
      RangeRef(r) =>
        match resolve_range_visible_bounds(r, host_sheet_id, get_axis_tree) {
          Some((sid, r0, r1, c0, c1)) => {
            let vals : Array[EvalValue] = []
            match (get_axis_tree(sid, Row), get_axis_tree(sid, Column)) {
              (Some(rt), Some(ct)) =>
                for ri in r0..<=r1 {
                  match rt.rank_to_id(ri) {
                    Some(rid) =>
                      for ci in c0..<=c1 {
                        match ct.rank_to_id(ci) {
                          Some(cid) => vals.push(eval_cell_fn(sid, rid, cid))
                          None => ()
                        }
                      }
                    None => ()
                  }
                }
              _ => ()
            }
            eval_tokens.push(ERange(vals))
          }
          None => eval_tokens.push(EVal(Err("#REF!")))
        }
    }
  }
  if eval_tokens.is_empty() {
    return Empty
  }
  let parser : EvalParser = { tokens: eval_tokens, pos: 0, }
  parser.parse_expr()
}

///|
fn parse_decimal_double(s : String) -> Double {
  let n = s.length()
  let mut i = 0
  let mut acc = 0.0
  while i < n {
    let cu = s.code_unit_at(i).to_int()
    if cu >= 48 && cu <= 57 {
      acc = acc * 10.0 + (cu - 48).to_double()
      i = i + 1
    } else {
      break
    }
  }
  if i < n && s.code_unit_at(i) == 46 {
    i = i + 1
    let mut scale = 0.1
    while i < n {
      let cu = s.code_unit_at(i).to_int()
      if cu >= 48 && cu <= 57 {
        acc = acc + (cu - 48).to_double() * scale
        scale = scale * 0.1
        i = i + 1
      } else {
        break
      }
    }
  }
  acc
}
