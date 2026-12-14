///|
priv struct SpillState {
  arrays : Map[(Int32, Address), FormulaArray]
  owners : Map[(Int32, Address), Address]
  watches : Map[(Int32, Address), Range]
}

///|
fn SpillState::new() -> SpillState {
  { arrays: Map([]), owners: Map([]), watches: Map([]), }
}

///|
fn Session::query_spill(
  self : Session,
  sheet : Int32,
  address : Address,
) -> QuerySpill? raise @failure.Failure {
  guard self.calculation is Some(calculation) &&
    calculation.spills.owners.get((sheet, address)) is Some(anchor) &&
    calculation.spills.arrays.get((sheet, anchor)) is Some(array) else {
    return None
  }
  Some({
    anchor: anchor.name(),
    range: array.footprint(anchor),
    shadow: address != anchor,
  })
}

///|
fn FormulaArray::footprint(self : FormulaArray, anchor : Address) -> Range {
  {
    top: anchor.row,
    left: anchor.column,
    bottom: anchor.row + self.rows - 1,
    right: anchor.column + self.columns - 1,
  }
}

///|
fn Address::singleton(self : Address) -> Range {
  { top: self.row, left: self.column, bottom: self.row, right: self.column, }
}

///|
fn SpillState::install(
  self : SpillState,
  key : (Int32, Address),
  array : FormulaArray,
  values : Map[(Int32, Address), Value],
) -> Unit {
  let (sheet, anchor) = key
  self.arrays[key] = array
  for i, value in array.cells {
    let address = {
      row: anchor.row + i / array.columns,
      column: anchor.column + i % array.columns,
    }
    self.owners[(sheet, address)] = anchor
    values[(sheet, address)] = formula_result(value)
  }
}

///|
fn SpillState::place(
  self : SpillState,
  key : (Int32, Address),
  array : FormulaArray,
  sheets : Array[Sheet],
  values : Map[(Int32, Address), Value],
  imported : Map[(Int32, Address), Address],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let (index, anchor) = key
  let sheet = sheets[index]
  let bounds = array.footprint(anchor)
  if bounds.bottom > WorksheetRows || bounds.right > WorksheetColumns {
    return Error("#SPILL!")
  }
  self.watches[key] = bounds
  if sheet.merges.any(r => r.intersects(bounds)) ||
    work.names.tables.any(table => {
      table.sheet == sheet.id && table.range.intersects(bounds)
    }) {
    return Error("#SPILL!")
  }
  for row in bounds.top..<=bounds.bottom {
    for column in bounds.left..<=bounds.right {
      let address = Address::{ row, column, }
      if address == anchor {
        continue
      }
      work.spend()
      if self.owners.contains((index, address)) {
        return Error("#SPILL!")
      }
      if sheet.cells.get(address.name()) is Some(cell) &&
        (
          cell.formula is Some(_) ||
          (cell.value != Blank && !imported.contains((index, address)))
        ) {
        return Error("#SPILL!")
      }
    }
  }
  self.install(key, array, values)
  array.cells[0]
}

///|
fn imported_spill_owners(
  sheets : Array[Sheet],
  work : FormulaWork,
) -> Map[(Int32, Address), Address] raise @failure.Failure {
  let result = Map([])
  for index, sheet in sheets {
    for cell in sheet.cells.values() {
      guard cell.array_range() is Some(range) else { continue }
      let count = (range.bottom - range.top + 1).to_int64() *
        (range.right - range.left + 1).to_int64()
      guard count <= work.remaining.to_int64() else {
        @failure.reject(
          "limit-exceeded", "Stored spill range exceeds formula work budget",
        )
      }
      work.spend(amount=count.to_int())
      for row in range.top..<=range.bottom {
        for column in range.left..<=range.right {
          let address = Address::{ row, column, }
          if address != cell.address &&
            !sheet.cells
            .get(address.name())
            .map(c => c.formula is Some(_))
            .unwrap_or(false) {
            result[(index, address)] = cell.address
          }
        }
      }
    }
  }
  result
}

///|
fn SpillState::place_result(
  self : SpillState,
  key : (Int32, Address),
  result : FormulaValue,
  sheets : Array[Sheet],
  values : Map[(Int32, Address), Value],
  imported : Map[(Int32, Address), Address],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let cell = sheets[key.0].cells.get(key.1.name())
  let result = if cell.bind(cell => cell.legacy_array_range) is Some(range) {
    let array = result.matrix()
    FormulaArray::build(
      range.bottom - range.top + 1,
      range.right - range.left + 1,
      work,
      (row, column) => array.broadcast(row, column),
    )
  } else {
    result
  }
  match result {
    Matrix(array) => self.place(key, array, sheets, values, imported, work)
    value => value.cell()
  }
}

///|
fn Calculation::spill_cache_owners(
  self : Calculation,
  previous : Calculation?,
  changed : Array[(Int32, Range)],
  work : FormulaWork,
) -> Map[(Int32, Address), Address] raise @failure.Failure {
  let cached = self.imported_spills.copy()
  if previous is Some(previous) && !previous.spills.owners.is_empty() {
    let invalid = FormulaChanges::new(changed)
    for (sheet, address), anchor in previous.spills.owners {
      if address != anchor &&
        !invalid.intersects(sheet, address.singleton(), work) {
        cached[(sheet, address)] = anchor
      }
    }
  }
  cached
}
