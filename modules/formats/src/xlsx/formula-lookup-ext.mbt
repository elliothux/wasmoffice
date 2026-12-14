///|
fn extended_lookup_arity(name : String) -> (Int32, Int32)? {
  match name {
    "ADDRESS" => Some((2, 5))
    "XMATCH" => Some((2, 4))
    "LOOKUP" => Some((2, 3))
    _ => None
  }
}

///|
fn extended_lookup(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> Value raise @failure.Failure {
  let { sheets, sheet, values, work, } = context
  let arg = (i : Int32, fallback : Value) => {
    match args.get(i) {
      None | Some(Omitted) => fallback
      Some(value) => value.evaluate_value(context, depth + 1).cell()
    }
  }
  if name == "ADDRESS" {
    let row = numeric_value(arg(0, Blank))
    let column = numeric_value(arg(1, Blank))
    let mode = numeric_value(arg(2, Number(1)))
    let a1 = logical_value(arg(3, Boolean(true)))
    let sheet_name = arg(4, Blank)
    guard row is Number(row) else { return row }
    guard column is Number(column) else { return column }
    guard mode is Number(mode) else { return mode }
    guard a1 is Boolean(a1) else { return a1 }
    if sheet_name is Error(_) {
      return sheet_name
    }
    return formatted_address(
      row.trunc(),
      column.trunc(),
      mode.trunc(),
      a1,
      sheet_name.display(),
    )
  }
  let needle = arg(0, Blank)
  if needle is Error(_) {
    return needle
  }
  let expression = args[1].resolve_names(sheets, sheet, work.origin, work)
  let reference = expression.aggregate_range(sheets, sheet)
  let data = if reference is None {
    expression.evaluate_value(context, depth + 1)
  } else {
    Scalar(Blank)
  }
  if data is Scalar(Error(_)) {
    return data.cell()
  }
  let data = data.matrix()
  let height = reference
    .map(range => range.bounds.bottom - range.bounds.top + 1)
    .unwrap_or(data.rows)
  let width = reference
    .map(range => range.bounds.right - range.bounds.left + 1)
    .unwrap_or(data.columns)
  let at = (r : Int32, c : Int32) => {
    match reference {
      Some(range) =>
        range.value(
          r.to_int64() * width.to_int64() + c.to_int64(),
          sheets,
          values,
          work,
        )
      None => data.at(r, c)
    }
  }
  let xmatch = name == "XMATCH"
  let array_form = !xmatch && args.length() == 2
  if !array_form && height > 1 && width > 1 {
    return Error(if xmatch { "#VALUE!" } else { "#N/A" })
  }
  let horizontal = width > height
  let length = if horizontal { width } else { height }
  let mode = numeric_value(if xmatch { arg(2, Number(0)) } else { Number(-1) })
  let search = numeric_value(if xmatch { arg(3, Number(1)) } else { Number(2) })
  guard mode is Number(mode) else { return mode }
  guard search is Number(search) else { return search }
  let mode = mode.trunc()
  let search = search.trunc()
  guard mode >= -1 &&
    mode <= 2 &&
    (search == -2 || search == -1 || search == 1 || search == 2) else {
    return Error("#VALUE!")
  }
  let candidates = if (height == 1 || width == 1) && reference is Some(range) {
    range.lookup_indices(search.to_int(), sheets, work)
  } else {
    None
  }
  let found = lookup_search(
    length,
    index => if horizontal { at(0, index) } else { at(index, 0) },
    candidates,
    needle,
    mode.to_int(),
    search.to_int(),
    !xmatch,
    !xmatch,
    work,
  )
  let index = match found {
    Failed(error) => return Error(error)
    Missing => return Error("#N/A")
    Found(index) => index
  }
  if xmatch {
    return Number((index + 1).to_double())
  }
  if array_form {
    return formula_result(
      if horizontal {
        at(height - 1, index)
      } else {
        at(index, width - 1)
      },
    )
  }
  let output = args[2].resolve_names(sheets, sheet, work.origin, work)
  if output.aggregate_range(sheets, sheet) is Some(range) {
    let rows = range.bounds.bottom - range.bounds.top + 1
    let cols = range.bounds.right - range.bounds.left + 1
    guard (rows == 1 || cols == 1) && index < rows.max(cols) else {
      return Error("#N/A")
    }
    return formula_result(range.value(index.to_int64(), sheets, values, work))
  }
  let output = output.evaluate_value(context, depth + 1)
  if output is Scalar(Error(_)) {
    return output.cell()
  }
  let output = output.matrix()
  guard output.columns == 1 || output.rows == 1 else { return Error("#N/A") }
  formula_result(output.cells.get(index).unwrap_or(Error("#N/A")))
}

///|
fn formatted_address(
  row : Double,
  column : Double,
  mode : Double,
  a1 : Bool,
  sheet : String,
) -> Value raise @failure.Failure {
  guard row >= 1 &&
    row <= WorksheetRows.to_double() &&
    column >= 1 &&
    column <= WorksheetColumns.to_double() &&
    mode >= 1 &&
    mode <= 4 else {
    return Error("#VALUE!")
  }
  let row = row.to_int()
  let column = column.to_int()
  let fixed_row = mode == 1 || mode == 2
  let fixed_column = mode == 1 || mode == 3
  let address = if a1 {
    FormulaAddress::{ address: { row, column, }, fixed_row, fixed_column, }.source()
  } else {
    let row = if fixed_row { row.to_string() } else { "[\{row}]" }
    let column = if fixed_column { column.to_string() } else { "[\{column}]" }
    "R\{row}C\{column}"
  }
  if sheet.is_empty() {
    Text(address)
  } else {
    let qualifier = if sheet
      .iter()
      .all(char => char is ('0'..<='9' | 'a'..<='z' | 'A'..<='Z' | '_' | '.')) {
      sheet
    } else {
      quote_sheet_token(sheet)
    }
    Text(qualifier + "!" + address)
  }
}
