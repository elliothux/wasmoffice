///|
/// Formula evaluator, dynamic-array spill manager, structural mutation handlers,
/// incremental Salsa recalculation, and cold-oracle verification.

///|
priv enum EvalVal {
  Scalar(@store.CellValue)
  Array(rows~ : Int32, cols~ : Int32, values~ : ReadOnlyArray[@store.CellValue])
}

///|
priv struct EvalCtx {
  wb : CalcWorkbook
  sheet_id : Int32
  dr : Int32
  dc : Int32
  deps : Array[FacetDep]
  visiting : Map[CellKey, Bool]
  stats_eval : Array[Int32] // [evaluated, cutoffs, spills]
  current_anchor : CellKey?
  cancel : @base.CancellationToken?
  visiting_names : Array[String]
  mut array_error : @base.CoreError?
}

///|
fn EvalCtx::record_dep(
  self : EvalCtx,
  target : DepTarget,
  facet : DepFacet,
) -> Unit {
  let rev = self.wb.get_facet_rev(target, facet)
  for d in self.deps {
    if d.target == target && d.facet == facet {
      return
    }
  }
  self.deps.push(FacetDep::{ target, facet, rev, })
}

///|
fn EvalVal::as_scalar(self : EvalVal) -> @store.CellValue {
  match self {
    Scalar(v) => v
    Array(values~, ..) =>
      if values.is_empty() {
        @store.CellValue::Error("#CALC!")
      } else {
        values[0]
      }
  }
}

///|
fn coerce_number(val : @store.CellValue) -> Result[Double, String] {
  match val {
    Empty => Ok(0.0)
    Number(n) => Ok(n)
    Bool(b) => Ok(if b { 1.0 } else { 0.0 })
    Text(s) =>
      match parse_double_ascii(s.trim()) {
        Ok(n) => Ok(n)
        Err(_) => Err("#VALUE!")
      }
    Error(e) => Err(e)
  }
}

///|
fn format_number_excel(n : Double) -> String {
  if !n.is_finite() {
    return "#NUM!"
  }
  if n == 0.0 {
    return "0"
  }
  let i = n.to_int64()
  if i.to_double() == n && n.abs() < 1.0e15 {
    i.to_string()
  } else {
    n.to_string()
  }
}

///|
fn coerce_text(val : @store.CellValue) -> Result[String, String] {
  match val {
    Empty => Ok("")
    Text(s) => Ok(s)
    Number(n) => Ok(format_number_excel(n))
    Bool(b) => Ok(if b { "TRUE" } else { "FALSE" })
    Error(e) => Err(e)
  }
}

///|
fn coerce_bool(val : @store.CellValue) -> Result[Bool, String] {
  match val {
    Empty => Ok(false)
    Bool(b) => Ok(b)
    Number(n) => Ok(n != 0.0)
    Text(s) => {
      let u = s.trim().to_owned().to_upper()
      if u == "TRUE" {
        Ok(true)
      } else if u == "FALSE" {
        Ok(false)
      } else {
        Err("#VALUE!")
      }
    }
    Error(e) => Err(e)
  }
}

///|
fn excel_round_half_away(x : Double, digits : Int32) -> Double {
  if !x.is_finite() {
    return x
  }
  let sign = if x < 0.0 { -1.0 } else { 1.0 }
  let mag = x.abs()
  if digits == 0 {
    let f = mag.floor()
    let frac = mag - f
    return sign * (if frac >= 0.5 { f + 1.0 } else { f })
  }
  if digits > 0 {
    let scale = pow10_pos(digits)
    let scaled = mag * scale
    let f = scaled.floor()
    let frac = scaled - f
    return sign * (if frac >= 0.5 { f + 1.0 } else { f }) / scale
  }
  let scale = pow10_pos(-digits)
  let scaled = mag / scale
  let f = scaled.floor()
  let frac = scaled - f
  sign * (if frac >= 0.5 { f + 1.0 } else { f }) * scale
}

///|
fn ln_pos(x : Double) -> Double {
  let mut v = x
  let mut k : Int32 = 0
  while v >= 2.0 {
    v *= 0.5
    k += 1
  }
  while v < 0.5 {
    v *= 2.0
    k -= 1
  }
  let y = (v - 1.0) / (v + 1.0)
  let y2 = y * y
  let mut term = y
  let mut sum = 0.0
  for n in 0..<24 {
    sum += term / (2 * n + 1).to_double()
    term *= y2
  }
  2.0 * sum + k.to_double() * 0.6931471805599453
}

///|
fn exp_double(x : Double) -> Double {
  if x > 709.78 {
    return 1.0 / 0.0
  }
  if x < -745.0 {
    return 0.0
  }
  let k = (x / 0.6931471805599453).round()
  let r = x - k * 0.6931471805599453
  let mut term = 1.0
  let mut sum = 1.0
  for n in 1..<=24 {
    term *= r / n.to_double()
    sum += term
  }
  let mut ki = k.to_int()
  let mut res = sum
  if ki > 0 {
    while ki > 0 {
      res *= 2.0
      ki -= 1
    }
  } else {
    while ki < 0 {
      res *= 0.5
      ki += 1
    }
  }
  res
}

///|
fn excel_pow(base : Double, exp : Double) -> Result[Double, String] {
  if base == 0.0 {
    if exp == 0.0 {
      return Err("#NUM!")
    }
    if exp < 0.0 {
      return Err("#DIV/0!")
    }
    return Ok(0.0)
  }
  let ei = exp.to_int()
  if ei.to_double() == exp && ei.abs() <= 1024 {
    let mut e = ei.abs()
    let mut b = base
    let mut r = 1.0
    while e > 0 {
      if (e & 1) == 1 {
        r *= b
      }
      e = e >> 1
      if e > 0 {
        b *= b
      }
    }
    return Ok(if ei < 0 { 1.0 / r } else { r })
  }
  if base < 0.0 {
    return Err("#NUM!")
  }
  if exp == 0.5 {
    return Ok(base.sqrt())
  }
  Ok(exp_double(exp * ln_pos(base)))
}

///|
fn compare_values(
  left : @store.CellValue,
  right : @store.CellValue,
) -> Result[Int32, String] {
  match (left, right) {
    (Error(e), _) | (_, Error(e)) => Err(e)
    (Empty, Empty) => Ok(0)
    (Empty, Number(n)) => Ok(0.0.compare(n))
    (Number(n), Empty) => Ok(n.compare(0.0))
    (Empty, Text(s)) => Ok("".compare(s.to_lower()))
    (Text(s), Empty) => Ok(s.to_lower().compare(""))
    (Empty, Bool(b)) => Ok(false.compare(b))
    (Bool(b), Empty) => Ok(b.compare(false))
    (Number(a), Number(b)) => Ok(a.compare(b))
    (Text(a), Text(b)) => Ok(a.to_lower().compare(b.to_lower()))
    (Bool(a), Bool(b)) => Ok(a.compare(b))
    (Number(_), Text(_)) | (Number(_), Bool(_)) | (Text(_), Bool(_)) => Ok(-1)
    (Text(_), Number(_)) | (Bool(_), Number(_)) | (Bool(_), Text(_)) => Ok(1)
  }
}

///|
fn excel_date_serial(
  year : Int32,
  month : Int32,
  day : Int32,
  ds : DateSystem,
) -> Result[Double, String] {
  let mut y = year
  if y >= 0 && y < 1900 {
    y += 1900
  }
  let m = month - 1
  let total_months = y * 12 + m
  let norm_y = if total_months >= 0 {
    total_months / 12
  } else {
    (total_months - 11) / 12
  }
  let norm_m = total_months - norm_y * 12 + 1
  if norm_y < 1900 || norm_y > 9999 {
    return Err("#NUM!")
  }
  let days = days_from_civil(norm_y, norm_m, 1) + day - 1
  let epoch_1900 = days_from_civil(1899, 12, 31)
  let mut serial_1900 = days - epoch_1900
  if serial_1900 >= 60 {
    serial_1900 += 1
  }
  let serial = match ds {
    Date1900 => serial_1900
    Date1904 => serial_1900 - 1462
  }
  if serial < 0 {
    Err("#NUM!")
  } else {
    Ok(serial.to_double())
  }
}

///|
fn days_from_civil(y_in : Int32, m : Int32, d : Int32) -> Int32 {
  let y = if m <= 2 { y_in - 1 } else { y_in }
  let era = if y >= 0 { y / 400 } else { (y - 399) / 400 }
  let yoe = y - era * 400
  let mp = if m > 2 { m - 3 } else { m + 9 }
  let doy = (153 * mp + 2) / 5 + d - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

///|
fn EvalCtx::resolve_target_sheet(self : EvalCtx, sheet : String?) -> Int32? {
  match sheet {
    None => Some(self.sheet_id)
    Some(name) => self.wb.find_sheet_id(name)
  }
}

///|
fn EvalCtx::read_cell_value(
  self : EvalCtx,
  sheet_id : Int32,
  row : Int32,
  col : Int32,
) -> @store.CellValue {
  let key = CellKey::{ sheet_id, row, col, }
  if self.wb.formulas.contains(key) {
    self.wb.ensure_fresh(
      key,
      self.visiting,
      self.stats_eval,
      cancel?=self.cancel,
    )
  }
  self.record_dep(DepTarget::Cell(sheet_id~, row~, col~), DepFacet::Value)
  match self.wb.formulas.get(key) {
    Some(entry) => entry.cached_value
    None => self.wb.raw_grid_value(sheet_id, row, col)
  }
}

///|
fn EvalCtx::ensure_range_formulas_fresh(
  self : EvalCtx,
  sheet_id : Int32,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> Unit {
  if self.wb.dirty_formula_set.is_empty() {
    return
  }
  let target_name = self.wb.sheet_name_of(sheet_id)
  let dirty_keys : Array[CellKey] = []
  self.wb.dirty_formula_set.each((pair, _) => {
    if @store.eq_sheet_name(pair.0, target_name) &&
      pair.1.row >= r1 &&
      pair.1.row <= r2 &&
      pair.1.col >= c1 &&
      pair.1.col <= c2 {
      dirty_keys.push(CellKey::{ sheet_id, row: pair.1.row, col: pair.1.col, })
    }
  })
  for k in dirty_keys {
    self.wb.ensure_fresh(k, self.visiting, self.stats_eval)
  }
}

///|
fn EvalCtx::eval_range_values(
  self : EvalCtx,
  sheet_id : Int32,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> (Int32, Int32, ReadOnlyArray[@store.CellValue]) {
  let lo_r = r1.min(r2)
  let hi_r = r1.max(r2)
  let lo_c = c1.min(c2)
  let hi_c = c1.max(c2)
  self.ensure_range_formulas_fresh(sheet_id, lo_r, lo_c, hi_r, hi_c)
  self.record_dep(
    DepTarget::Range(sheet_id~, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
    DepFacet::Value,
  )
  let rows = hi_r - lo_r + 1
  let cols = hi_c - lo_c + 1
  if rows.to_int64() * cols.to_int64() > 100000L {
    return (1, 1, ReadOnlyArray::from_array([@store.CellValue::Error("#NUM!")]))
  }
  let out : Array[@store.CellValue] = []
  for r in lo_r..<=hi_r {
    for c in lo_c..<=hi_c {
      let key = CellKey::{ sheet_id, row: r, col: c, }
      let v = match self.wb.formulas.get(key) {
        Some(entry) => entry.cached_value
        None => self.wb.raw_grid_value(sheet_id, r, c)
      }
      out.push(v)
    }
  }
  (rows, cols, ReadOnlyArray::from_array(out))
}

///|
fn EvalCtx::eval_arg_aggregate(
  self : EvalCtx,
  arg : Expr,
  acc : Kulisch34,
  non_empty_out : Array[Int32],
) -> String? {
  match arg {
    EmptyArg => None
    RefUnion(items) => {
      for item in items {
        match self.eval_arg_aggregate(item, acc, non_empty_out) {
          Some(err) => return Some(err)
          None => ()
        }
      }
      None
    }
    RangeRef(sheet~, start~, end~) => {
      let sid = match self.resolve_target_sheet(sheet) {
        Some(id) => id
        None => return Some("#REF!")
      }
      let (s, e) = match
        (start.resolve(self.dr, self.dc), end.resolve(self.dr, self.dc)) {
        (Some(a), Some(b)) => (a, b)
        _ => return Some("#REF!")
      }
      let lo_r = s.0.min(e.0)
      let hi_r = s.0.max(e.0)
      let lo_c = s.1.min(e.1)
      let hi_c = s.1.max(e.1)
      self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
      self.record_dep(
        DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
        DepFacet::Value,
      )
      let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
      match
        self.wb.aggregates_reg.subscribe_and_kulisch(
          sid, grid, lo_r, lo_c, hi_r, hi_c,
        ) {
        Ok((sub_acc, _, ne)) => {
          acc.add_inplace(sub_acc)
          non_empty_out[0] += ne
          None
        }
        Err(err) => Some(err)
      }
    }
    SpillRef(sheet~, anchor~) =>
      match self.eval_spill_ref(sheet, anchor) {
        Scalar(Error(e)) => Some(e)
        Scalar(Empty) => None
        Scalar(Number(n)) => {
          acc.add(n)
          non_empty_out[0] += 1
          None
        }
        Scalar(_) => {
          non_empty_out[0] += 1
          None
        }
        Array(values~, ..) => {
          for v in values {
            match v {
              Empty => ()
              Number(n) => {
                acc.add(n)
                non_empty_out[0] += 1
              }
              Text(_) | Bool(_) => non_empty_out[0] += 1
              Error(e) => return Some(e)
            }
          }
          None
        }
      }
    StructuredRef(table~, specifier~, column~) =>
      match self.wb.resolve_structured_ref(table, specifier, column) {
        None => Some("#REF!")
        Some((sid, lo_r, lo_c, hi_r, hi_c)) => {
          self.ensure_range_formulas_fresh(sid, lo_r, lo_c, hi_r, hi_c)
          self.record_dep(
            DepTarget::Range(sheet_id=sid, r1=lo_r, c1=lo_c, r2=hi_r, c2=hi_c),
            DepFacet::Value,
          )
          let grid = self.wb.sheet_entry_by_id(sid).unwrap().grid
          match
            self.wb.aggregates_reg.subscribe_and_kulisch(
              sid, grid, lo_r, lo_c, hi_r, hi_c,
            ) {
            Ok((sub_acc, _, ne)) => {
              acc.add_inplace(sub_acc)
              non_empty_out[0] += ne
              None
            }
            Err(err) => Some(err)
          }
        }
      }
    NameRef(name) => self.eval_defined_name_aggregate(name, acc, non_empty_out)
    _ =>
      match self.eval_expr(arg) {
        Array(values~, ..) => {
          for v in values {
            match v {
              Empty => ()
              Number(n) => {
                acc.add(n)
                non_empty_out[0] += 1
              }
              Text(_) | Bool(_) => non_empty_out[0] += 1
              Error(e) => return Some(e)
            }
          }
          None
        }
        Scalar(v) =>
          match v {
            Empty => None
            Error(e) => Some(e)
            _ => {
              non_empty_out[0] += 1
              match coerce_number(v) {
                Ok(n) => {
                  acc.add(n)
                  None
                }
                Err(e) => Some(e)
              }
            }
          }
      }
  }
}

///|
fn EvalCtx::eval_spill_ref(
  self : EvalCtx,
  sheet : String?,
  anchor : RefCoord,
) -> EvalVal {
  let sid = match self.resolve_target_sheet(sheet) {
    Some(id) => id
    None => return Scalar(Error("#REF!"))
  }
  let (r, c) = match anchor.resolve(self.dr, self.dc) {
    Some(pair) => pair
    None => return Scalar(Error("#REF!"))
  }
  let key = CellKey::{ sheet_id: sid, row: r, col: c, }
  if self.wb.formulas.contains(key) {
    self.wb.ensure_fresh(
      key,
      self.visiting,
      self.stats_eval,
      cancel?=self.cancel,
    )
  }
  self.record_dep(
    DepTarget::Cell(sheet_id=sid, row=r, col=c),
    DepFacet::SpillShape,
  )
  self.record_dep(
    DepTarget::Cell(sheet_id=sid, row=r, col=c),
    DepFacet::SpillValues,
  )
  match self.wb.spill_regions.get(key) {
    Some(reg) => Array(rows=reg.rows, cols=reg.cols, values=reg.values)
    None => {
      self.record_dep(
        DepTarget::Cell(sheet_id=sid, row=r, col=c),
        DepFacet::Value,
      )
      match self.wb.formulas.get(key) {
        Some(entry) => Scalar(entry.cached_value)
        None => Scalar(self.wb.raw_grid_value(sid, r, c))
      }
    }
  }
}

///|
fn EvalCtx::eval_expr(self : EvalCtx, expr : Expr) -> EvalVal {
  match expr {
    EmptyArg => Scalar(Empty)
    Number(n) => Scalar(Number(n))
    Text(s) => Scalar(Text(s))
    Bool(b) => Scalar(Bool(b))
    Error(e) => Scalar(Error(e))
    CellRef(sheet~, coord~) => {
      let sid = match self.resolve_target_sheet(sheet) {
        Some(id) => id
        None => return Scalar(Error("#REF!"))
      }
      match coord.resolve(self.dr, self.dc) {
        Some((r, c)) => Scalar(self.read_cell_value(sid, r, c))
        None => Scalar(Error("#REF!"))
      }
    }
    RangeRef(sheet~, start~, end~) => {
      let sid = match self.resolve_target_sheet(sheet) {
        Some(id) => id
        None => return Scalar(Error("#REF!"))
      }
      match (start.resolve(self.dr, self.dc), end.resolve(self.dr, self.dc)) {
        (Some(s), Some(e)) => {
          let (rows, cols, values) = self.eval_range_values(
            sid,
            s.0,
            s.1,
            e.0,
            e.1,
          )
          Array(rows~, cols~, values~)
        }
        _ => Scalar(Error("#REF!"))
      }
    }
    SpillRef(sheet~, anchor~) => self.eval_spill_ref(sheet, anchor)
    StructuredRef(table~, specifier~, column~) =>
      match self.wb.resolve_structured_ref(table, specifier, column) {
        None => Scalar(Error("#REF!"))
        Some((sid, r1, c1, r2, c2)) => {
          let (rows, cols, values) = self.eval_range_values(sid, r1, c1, r2, c2)
          Array(rows~, cols~, values~)
        }
      }
    NameRef(name) => self.eval_defined_name_expr(name)
    RefUnion(items) => {
      let out : Array[@store.CellValue] = []
      for item in items {
        match self.eval_expr(item) {
          Scalar(v) => out.push(v)
          Array(values~, ..) =>
            for v in values {
              out.push(v)
            }
        }
      }
      Array(rows=1, cols=out.length(), values=ReadOnlyArray::from_array(out))
    }
    Unary(op~, expr~) => {
      let v = self.eval_expr(expr).as_scalar()
      match coerce_number(v) {
        Err(e) => Scalar(Error(e))
        Ok(n) =>
          match op {
            Plus => Scalar(Number(n))
            Neg => Scalar(Number(-n))
            Percent => Scalar(Number(n / 100.0))
          }
      }
    }
    Binary(op~, left~, right~) => {
      let lv = self.eval_expr(left).as_scalar()
      let rv = self.eval_expr(right).as_scalar()
      match op {
        Concat =>
          match (coerce_text(lv), coerce_text(rv)) {
            (Ok(a), Ok(b)) => Scalar(Text(a + b))
            (Err(e), _) | (_, Err(e)) => Scalar(Error(e))
          }
        Eq | Ne | Lt | Le | Gt | Ge =>
          match compare_values(lv, rv) {
            Err(e) => Scalar(Error(e))
            Ok(cmp) =>
              Scalar(
                Bool(
                  match op {
                    Eq => cmp == 0
                    Ne => cmp != 0
                    Lt => cmp < 0
                    Le => cmp <= 0
                    Gt => cmp > 0
                    Ge => cmp >= 0
                    _ => false
                  },
                ),
              )
          }
        Add | Sub | Mul | Div | Pow =>
          match (coerce_number(lv), coerce_number(rv)) {
            (Err(e), _) | (_, Err(e)) => Scalar(Error(e))
            (Ok(a), Ok(b)) =>
              match op {
                Add => Scalar(Number(a + b))
                Sub => Scalar(Number(a - b))
                Mul => Scalar(Number(a * b))
                Div =>
                  if b == 0.0 {
                    Scalar(Error("#DIV/0!"))
                  } else {
                    Scalar(Number(a / b))
                  }
                Pow =>
                  match excel_pow(a, b) {
                    Ok(res) => Scalar(Number(res))
                    Err(e) => Scalar(Error(e))
                  }
                _ => Scalar(Error("#VALUE!"))
              }
          }
      }
    }
    Call(name~, args~) => self.eval_call(name, args)
  }
}
