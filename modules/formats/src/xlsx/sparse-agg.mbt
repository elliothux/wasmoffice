///|
#derive(Eq, Hash)
priv struct SparseAggCacheKey {
  caller_sheet : Int32
  caller_row : Int32
  caller_col : Int32
  call_id : Int32
  arg_index : Int32
  target_sheet : Int32
  top : Int32
  left : Int32
  bottom : Int32
  right : Int32
  func : String
}

///|
priv struct SparseAggAcc {
  name : String
  mut sum : Double
  mut prod : Double
  mut count : Int32
  mut counta : Int32
  mut min_v : Double
  mut max_v : Double
  mut has_num : Bool
  mut err : Value?
}

///|
fn SparseAggAcc::new(name : String) -> SparseAggAcc {
  {
    name,
    sum: 0.0,
    prod: 1.0,
    count: 0,
    counta: 0,
    min_v: 0.0,
    max_v: 0.0,
    has_num: false,
    err: None,
  }
}

///|
fn SparseAggAcc::consume_range(
  self : SparseAggAcc,
  v : Value,
  work : FormulaWork,
) -> Int32 raise @failure.Failure {
  if self.name == "COUNTA" {
    if v != Blank {
      self.counta += 1
    }
    return 0
  }
  if self.err is Some(_) {
    return 0
  }
  if self.name == "PRODUCT" {
    match v {
      Blank => ()
      Boolean(_) => ()
      Error(_) => self.err = Some(v)
      Text(text) => {
        work.spend(amount=text.length())
        match numeric_value(v) {
          Number(n) => {
            self.prod *= n
            self.has_num = true
            if self.prod.is_nan() || self.prod.is_inf() {
              self.err = Some(Error("#NUM!"))
            }
          }
          _ => ()
        }
        return text.length()
      }
      Number(n) => {
        self.prod *= n
        self.has_num = true
        if self.prod.is_nan() || self.prod.is_inf() {
          self.err = Some(Error("#NUM!"))
        }
      }
    }
    return 0
  }
  match v {
    Error(_) if self.name != "COUNT" => self.err = Some(v)
    Number(n) => {
      self.sum += n
      self.count += 1
      if !self.has_num {
        self.min_v = n
        self.max_v = n
        self.has_num = true
      } else {
        if n < self.min_v {
          self.min_v = n
        }
        if n > self.max_v {
          self.max_v = n
        }
      }
    }
    _ => ()
  }
  0
}

///|
fn SparseAggAcc::consume_scalar(
  self : SparseAggAcc,
  v : Value,
  work : FormulaWork,
) -> Int32 raise @failure.Failure {
  if self.name == "COUNTA" {
    if v != Blank {
      self.counta += 1
    }
    return 0
  }
  if self.err is Some(_) {
    return 0
  }
  if self.name == "PRODUCT" {
    if v == Blank {
      return 0
    }
    let mut extra = 0
    if v is Text(text) {
      work.spend(amount=text.length())
      extra = text.length()
    }
    match numeric_value(v) {
      Error(e) => self.err = Some(Error(e))
      Number(n) => {
        self.prod *= n
        self.has_num = true
        if self.prod.is_nan() || self.prod.is_inf() {
          self.err = Some(Error("#NUM!"))
        }
      }
      _ => ()
    }
    return extra
  }
  match numeric_value(v) {
    Error(e) if self.name != "COUNT" => self.err = Some(Error(e))
    Number(n) => return self.consume_range(Number(n), work)
    _ => ()
  }
  0
}

///|
fn SparseAggAcc::clone(self : SparseAggAcc) -> SparseAggAcc {
  {
    name: self.name,
    sum: self.sum,
    prod: self.prod,
    count: self.count,
    counta: self.counta,
    min_v: self.min_v,
    max_v: self.max_v,
    has_num: self.has_num,
    err: self.err,
  }
}

///|
fn SparseAggAcc::copy_from(self : SparseAggAcc, other : SparseAggAcc) -> Unit {
  self.sum = other.sum
  self.prod = other.prod
  self.count = other.count
  self.counta = other.counta
  self.min_v = other.min_v
  self.max_v = other.max_v
  self.has_num = other.has_num
  self.err = other.err
}

///|
fn SparseAggAcc::finish(self : SparseAggAcc) -> Value {
  if self.err is Some(e) {
    return e
  }
  match self.name {
    "SUM" => finite_result(self.sum)
    "PRODUCT" =>
      if self.has_num {
        finite_result(self.prod)
      } else {
        Number(0.0)
      }
    "AVERAGE" =>
      if self.count == 0 {
        Error("#DIV/0!")
      } else {
        finite_result(self.sum / self.count.to_double())
      }
    "MIN" => if self.has_num { Number(self.min_v) } else { Number(0.0) }
    "MAX" => if self.has_num { Number(self.max_v) } else { Number(0.0) }
    "COUNT" => Number(self.count.to_double())
    _ => Number(self.counta.to_double())
  }
}

///|
priv struct SparseRangeAggState {
  key : SparseAggCacheKey
  window_version : Int32
  stream : @archive.EntryStream
  start_offset : Int64
  end_offset : Int64
  mut carry : Bytes
  mut carry_at : Int32
  mut prev_row : Int32
  mut sheet_depth : Int32
  overlays : Array[((Int32, Int32), Value?)]
  mut overlay_idx : Int32
  acc : SparseAggAcc
  mut work_units : Int32
  prereqs : Array[((Int32, Address), Value, Int32)]
}

///|
fn SparseRangeAggState::flush_before(
  self : SparseRangeAggState,
  row : Int32,
  col : Int32,
  work : FormulaWork,
) -> Unit raise @failure.Failure {
  while self.overlay_idx < self.overlays.length() {
    let ((orow, ocol), oval) = self.overlays[self.overlay_idx]
    if orow > row || (orow == row && ocol >= col) {
      break
    }
    self.overlay_idx += 1
    work.spend()
    self.work_units += 1
    if oval is Some(v) {
      self.work_units += self.acc.consume_range(v, work)
    }
  }
}

///|
fn agg_prereqs_bytes(
  prereqs : Array[((Int32, Address), Value, Int32)],
) -> Int32 {
  let mut total = 0L
  for item in prereqs {
    total += value_history_bytes(item.1) + 32L
  }
  total.min(2147483647L).to_int()
}

///|
fn agg_cache_total_bytes(
  cache : Map[
    SparseAggCacheKey,
    (SparseAggAcc, Int32, Array[((Int32, Address), Value, Int32)]),
  ],
) -> Int64 {
  let mut total = 0L
  for _, entry in cache {
    total += 128L + agg_prereqs_bytes(entry.2).to_int64()
  }
  total
}

///|
fn Session::sparse_read_point(
  self : Session,
  sheet_index : Int32,
  address : Address,
  audit : SparseAudit,
  overrides : Map[(Int32, Address), Value],
  work : FormulaWork,
  point_work_spent~ : Array[Int32]? = None,
) -> Value raise @failure.Failure {
  let key = (sheet_index, address)
  if overrides.get(key) is Some(v) {
    return v
  }
  let sheet = self.sheets[sheet_index]
  let coord = (address.row, address.column)
  if sheet.sparse_edits.get(coord) is Some(edit) {
    return edit.value()
  }
  if sheet.sparse_cache_edits.get(coord) is Some(v) {
    return v
  }
  if sheet.cells.get(address.name()) is Some(cell) {
    guard cell.calculation_supported else {
      @failure.reject(
        "unsupported-formula",
        "Formula references an unsupported cell value: " + address.name(),
      )
    }
    return cell.value
  }
  if !self.is_sparse_sheet(sheet.id) {
    return Blank
  }
  work.spend()
  if audit.unsupported_points.contains(key) {
    @failure.reject(
      "unsupported-formula",
      "Formula references an unsupported cell value: " + address.name(),
    )
  }
  if audit.point_cache.get(key) is Some(v) {
    return v
  }
  let point_range : Range = {
    top: address.row,
    left: address.column,
    bottom: address.row,
    right: address.column,
  }
  let found = if self.sparse_range_resident(sheet.id, point_range) {
    Blank
  } else {
    let raw = self.read_sparse_rect_raw(
      sheet_index,
      point_range,
      max_cells=1,
      work=Some(work),
      cache_tag=6,
    )
    if self.row_blocks is Some(blocks) &&
      blocks.part == sheet.id &&
      raw.work_units > 0 {
      blocks.candidate_point_work = (blocks.candidate_point_work.to_int64() +
        raw.work_units.to_int64())
        .min(2147483647L)
        .to_int()
      if point_work_spent is Some(acc) {
        acc[0] += raw.work_units
      }
    }
    match raw.cells.get(coord) {
      Some(c) => {
        guard c.calculation_supported else {
          @failure.reject(
            "unsupported-formula",
            "Formula references an unsupported cell value: " + address.name(),
          )
        }
        c.value
      }
      None => Blank
    }
  }
  audit.point_cache[key] = found
  if self.row_blocks is Some(blocks) && blocks.part == sheet.id {
    let added = value_history_bytes(found) + 16L
    blocks.audit_resident_bytes = (blocks.audit_resident_bytes.to_int64() +
      added)
      .min(2147483647L)
      .to_int()
    blocks.record_metrics()
  }
  found
}
