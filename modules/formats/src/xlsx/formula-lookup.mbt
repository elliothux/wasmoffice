///|
fn position_function(
  name : String,
  args : Array[Expression],
  sheets : Array[Sheet],
  sheet : Int32,
  work : FormulaWork,
) -> Value raise @failure.Failure {
  let range = if args.is_empty() {
    {
      top: work.origin.row,
      bottom: work.origin.row,
      left: work.origin.column,
      right: work.origin.column,
    }
  } else {
    guard args[0].aggregate_range(sheets, sheet) is Some(range) else {
      return Error(
        if name == "ROW" || name == "COLUMN" {
          "#REF!"
        } else {
          "#VALUE!"
        },
      )
    }
    range.bounds
  }
  Number(
    (match name {
      "ROW" => range.top
      "COLUMN" => range.left
      "ROWS" => range.bottom - range.top + 1
      _ => range.right - range.left + 1
    }).to_double(),
  )
}

///|
fn lookup_function(
  name : String,
  args : Array[Expression],
  sheets : Array[Sheet],
  sheet : Int32,
  calculated : Map[(Int32, Address), Value],
  work : FormulaWork,
  depth : Int32,
  hyperlink~ : Ref[String?]? = None,
  spill~ : Ref[FormulaArray?]? = None,
) -> Value raise @failure.Failure {
  let argument = (index : Int32, default : Value) => {
    match args.get(index) {
      Some(Omitted) => default
      Some(arg) => arg.evaluate(sheets, sheet, calculated, work, depth + 1)
      None => default
    }
  }
  if name == "INDEX" {
    let range = args[0].aggregate_range(sheets, sheet)
    let scalar_link : Ref[String?] = Ref(None)
    let context = { sheets, sheet, values: calculated, work, }
    let input = if range is None {
      args[0].evaluate_value(context, depth + 1, hyperlink=Some(scalar_link))
    } else {
      Scalar(Blank)
    }
    if input is Scalar(Error(_) as error) {
      return error
    }
    let input = input.matrix()
    let parameters : Array[Double] = []
    for index in 1..<args.length() {
      let value = argument(index, Number(if index == 3 { 1 } else { 0 }))
      let value = numeric_value(
        if index == 3 && value == Blank {
          Number(1)
        } else {
          value
        },
      )
      guard value is Number(value) else { return value }
      if index < 3 && value < 0 {
        return Error("#VALUE!")
      }
      parameters.push(if index == 3 { value } else { value.trunc() })
    }
    if parameters.get(2).unwrap_or(1) != 1 {
      return Error("#REF!")
    }
    let height = range
      .map(range => range.bounds.bottom - range.bounds.top + 1)
      .unwrap_or(input.rows)
    let width = range
      .map(range => range.bounds.right - range.bounds.left + 1)
      .unwrap_or(input.columns)
    let row = parameters[0]
    let column = parameters.get(1).unwrap_or(if height == 1 { row } else { 1 })
    let row = if args.length() == 2 && height == 1 { 1.0 } else { row }
    if row < 0 || column < 0 {
      return Error("#VALUE!")
    }
    if row > height.to_double() || column > width.to_double() {
      return Error("#REF!")
    }
    let row = row.to_int()
    let column = column.to_int()
    let at = (r : Int32, c : Int32) => {
      match range {
        Some(range) =>
          range.value(
            r.to_int64() * width.to_int64() + c.to_int64(),
            sheets,
            calculated,
            work,
          )
        None => input.at(r, c)
      }
    }
    let rows = if row == 0 { height } else { 1 }
    let columns = if column == 0 { width } else { 1 }
    if rows > 1 || columns > 1 {
      let result = FormulaArray::build(rows, columns, work, (r, c) => {
        at(
          if row == 0 {
            r
          } else {
            row - 1
          },
          if column == 0 {
            c
          } else {
            column - 1
          },
        )
      })
      if result is Matrix(array) && spill is Some(spill) {
        spill.val = Some(array)
      }
      return result.cell()
    }
    if range is None && hyperlink is Some(hyperlink) {
      hyperlink.val = scalar_link.val
    }
    return formula_result(at((row - 1).max(0), (column - 1).max(0)))
  }
  let needle = argument(0, Blank)
  if needle is Error(_) {
    return needle
  }
  let needle = formula_result(needle)
  if name == "XLOOKUP" {
    let match_mode = numeric_value(argument(4, Number(0)))
    guard match_mode is Number(match_mode) else { return match_mode }
    let search_mode = numeric_value(argument(5, Number(1)))
    guard search_mode is Number(search_mode) else { return search_mode }
    let result = xlookup_array(
      args,
      needle,
      match_mode.trunc(),
      search_mode.trunc(),
      { sheets, sheet, values: calculated, work, },
      depth,
      hyperlink,
    )
    if result is Matrix(array) {
      if spill is Some(spill) {
        spill.val = Some(array)
      }
      return formula_result(array.cells[0])
    }
    return formula_result(result.cell())
  }
  guard args[1].aggregate_range(sheets, sheet) is Some(table) else {
    let value = argument(1, Blank)
    return if value is Error(_) { value } else { Error("#N/A") }
  }
  let height = table.bounds.bottom - table.bounds.top + 1
  let width = table.bounds.right - table.bounds.left + 1
  let mut range = table
  let mut result_index = 0
  let mut mode = 0
  let mut search = 1
  let mut last_equal = false
  if name == "MATCH" {
    if height != 1 && width != 1 {
      return Error("#N/A")
    }
    let value = numeric_value(argument(2, Number(1)))
    guard value is Number(value) else { return value }
    let value = value.floor()
    if value != -1 && value != 0 && value != 1 {
      return Error("#VALUE!")
    }
    mode = if value == 0 { 2 } else if value > 0 { -1 } else { 1 }
    search = if value == 0 { 1 } else if value > 0 { 2 } else { -2 }
    last_equal = value != 0
  } else {
    let value = numeric_value(argument(2, Number(0)))
    guard value is Number(value) else { return value }
    if value < 1 {
      return Error("#VALUE!")
    }
    let maximum = if name == "VLOOKUP" { width } else { height }
    if value.trunc() > maximum.to_double() {
      return Error("#REF!")
    }
    result_index = value.trunc().to_int() - 1
    let approximate = logical_value(argument(3, Boolean(true)))
    guard approximate is Boolean(approximate) else { return approximate }
    mode = if approximate { -1 } else { 2 }
    search = if approximate { 2 } else { 1 }
    last_equal = approximate
    range = {
      sheet: table.sheet,
      bounds: if name == "VLOOKUP" {
        { ..table.bounds, right: table.bounds.left, }
      } else {
        { ..table.bounds, bottom: table.bounds.top, }
      },
    }
  }
  match
    lookup_search(
      range.area().to_int(),
      index => range.value(index.to_int64(), sheets, calculated, work),
      range.lookup_indices(search, sheets, work),
      needle,
      mode,
      search,
      last_equal,
      false,
      work,
    ) {
    Failed(error) => Error(error)
    Missing => Error("#N/A")
    Found(index) => {
      if name == "MATCH" {
        return Number((index + 1).to_double())
      }
      let offset = match name {
        "VLOOKUP" =>
          index.to_int64() * width.to_int64() + result_index.to_int64()
        "HLOOKUP" =>
          result_index.to_int64() * width.to_int64() + index.to_int64()
        _ => index.to_int64()
      }
      formula_result(table.value(offset, sheets, calculated, work))
    }
  }
}
