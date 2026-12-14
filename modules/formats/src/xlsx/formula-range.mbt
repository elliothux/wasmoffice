///|
priv struct FormulaRange {
  sheet : Int32
  bounds : Range
}

///|
fn Expression::scalar_argument(
  self : Expression,
  sheets : Array[Sheet],
  sheet : Int32,
  values : Map[(Int32, Address), Value],
  work : FormulaWork,
  depth : Int32,
) -> Value raise @failure.Failure {
  guard self.aggregate_range(sheets, sheet) is Some(range) else {
    return self.evaluate(sheets, sheet, values, work, depth)
  }
  work.spend()
  let bounds = range.bounds
  let address = if bounds.top == bounds.bottom && bounds.left == bounds.right {
    Address::{ row: bounds.top, column: bounds.left, }
  } else if bounds.left == bounds.right &&
    work.origin.row >= bounds.top &&
    work.origin.row <= bounds.bottom {
    Address::{ row: work.origin.row, column: bounds.left, }
  } else if bounds.top == bounds.bottom &&
    work.origin.column >= bounds.left &&
    work.origin.column <= bounds.right {
    Address::{ row: bounds.top, column: work.origin.column, }
  } else {
    return Error("#VALUE!")
  }
  calculated_cell(sheets, values, range.sheet, address)
}

///|
fn Expression::aggregate_range(
  self : Expression,
  sheets : Array[Sheet],
  sheet : Int32,
) -> FormulaRange? raise @failure.Failure {
  guard self is Reference(target, first, last) else { return None }
  Some({
    sheet: referenced_sheet(sheets, sheet, target),
    bounds: first.range(last.unwrap_or(first)),
  })
}

///|
fn FormulaRange::fit(self : FormulaRange, shape : Range) -> FormulaRange? {
  let bottom = self.bounds.top + shape.bottom - shape.top
  let right = self.bounds.left + shape.right - shape.left
  guard bottom <= WorksheetRows && right <= WorksheetColumns else {
    return None
  }
  Some({ sheet: self.sheet, bounds: { ..self.bounds, bottom, right, }, })
}

///|
fn FormulaRange::area(self : FormulaRange) -> Int64 {
  (self.bounds.bottom - self.bounds.top + 1).to_int64() *
  (self.bounds.right - self.bounds.left + 1).to_int64()
}

///|
fn FormulaRange::offset(self : FormulaRange, address : Address) -> Int64 {
  (address.row - self.bounds.top).to_int64() *
  (self.bounds.right - self.bounds.left + 1).to_int64() +
  (address.column - self.bounds.left).to_int64()
}

///|
fn FormulaRange::value(
  self : FormulaRange,
  offset : Int64,
  sheets : Array[Sheet],
  calculated : Map[(Int32, Address), Value],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  work.spend()
  calculated_cell(sheets, calculated, self.sheet, self.address_at(offset))
}

///|
fn FormulaRange::address_at(self : FormulaRange, offset : Int64) -> Address {
  let width = (self.bounds.right - self.bounds.left + 1).to_int64()
  {
    row: self.bounds.top + (offset / width).to_int(),
    column: self.bounds.left + (offset % width).to_int(),
  }
}

///|
fn aggregate_offsets(
  ranges : Array[FormulaRange],
  sheets : Array[Sheet],
  work : FormulaWork,
) -> Array[Int64] raise @failure.Failure {
  let offsets : Map[Int64, Bool] = Map([])
  for range in ranges {
    for _, cell in sheets[range.sheet].cells {
      work.spend()
      if range.bounds.contains(cell.address) {
        offsets[range.offset(cell.address)] = true
      }
    }
    for (sheet, anchor), array in work.names.scratch.spills {
      if sheet != range.sheet {
        continue
      }
      let bounds = array.footprint(anchor)
      work.spend()
      if !bounds.intersects(range.bounds) {
        continue
      }
      for
        row in bounds.top.max(range.bounds.top)..<=bounds.bottom.min(
          range.bounds.bottom,
        ) {
        for
          column in bounds.left.max(range.bounds.left)..<=bounds.right.min(
            range.bounds.right,
          ) {
          work.spend()
          offsets[range.offset({ row, column, })] = true
        }
      }
    }
  }
  let result = offsets.keys().to_array()
  work.spend(amount=result.length())
  result.sort()
  result
}
