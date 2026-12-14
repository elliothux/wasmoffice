///|
fn array_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let work = context.work
  let next = (i, default) => {
    match args.get(i) {
      None | Some(Omitted) => Scalar(default)
      Some(arg) => arg.evaluate_value(context, depth + 1)
    }
  }
  let first = next(0, Blank)
  if first is Scalar(Error(_)) {
    return first
  }
  if name == "SEQUENCE" {
    let numbers = []
    for i in 0..<4 {
      let value = if i == 0 { first } else { next(i, Number(1)) }
      guard numeric_value(value.cell()) is Number(number) else {
        return Scalar(numeric_value(value.cell()))
      }
      numbers.push(number)
    }
    if numbers[0] < 1 || numbers[1] < 1 {
      return Scalar(Error("#VALUE!"))
    }
    if numbers[0] > WorksheetRows.to_double() ||
      numbers[1] > WorksheetColumns.to_double() {
      return Scalar(Error("#SPILL!"))
    }
    let rows = numbers[0].to_int()
    let columns = numbers[1].to_int()
    return FormulaArray::build(rows, columns, work, (r, c) => {
      finite_result(numbers[2] + (r * columns + c).to_double() * numbers[3])
    })
  }
  let array = first.matrix()
  if name == "FILTER" {
    let included = next(1, Blank)
    if included is Scalar(Error(_)) {
      return included
    }
    let mask = included.matrix()
    let by_column = mask.rows == 1 && mask.columns == array.columns
    if !by_column && !(mask.columns == 1 && mask.rows == array.rows) {
      return Scalar(Error("#VALUE!"))
    }
    let selected = []
    for i, cell in mask.cells {
      work.spend()
      match logical_value(cell) {
        Boolean(true) => selected.push(i)
        Boolean(false) => ()
        value => return Scalar(value)
      }
    }
    if selected.is_empty() {
      return next(2, Error("#CALC!"))
    }
    return array.select_groups(selected, by_column, work)
  }
  if name == "UNIQUE" {
    let by_column = logical_value(next(1, Boolean(false)).cell())
    let once = logical_value(next(2, Boolean(false)).cell())
    guard by_column is Boolean(by_column) else { return Scalar(by_column) }
    guard once is Boolean(once) else { return Scalar(once) }
    return unique_groups(array, by_column, once, work)
  }
  if name == "SORT" {
    let index = numeric_value(next(1, Number(1)).cell())
    let order = numeric_value(next(2, Number(1)).cell())
    let by_column = logical_value(next(3, Boolean(false)).cell())
    guard index is Number(index) else { return Scalar(index) }
    guard order is Number(order) else { return Scalar(order) }
    guard by_column is Boolean(by_column) else { return Scalar(by_column) }
    let width = if by_column { array.rows } else { array.columns }
    if index < 1 ||
      index.trunc() > width.to_double() ||
      (order != 1 && order != -1) {
      return Scalar(Error("#VALUE!"))
    }
    let count = if by_column { array.columns } else { array.rows }
    let offset = index.to_int() - 1
    let keys = Array::makei(count, i => {
      if by_column {
        array.at(offset, i)
      } else {
        array.at(i, offset)
      }
    })
    return sort_groups(array, by_column, [(keys, order.to_int())], work)
  }
  let orders = []
  let mut by_column = false
  for i = 1; i < args.length(); i = i + 2 {
    let key = next(i, Blank)
    if key is Scalar(Error(_)) {
      return key
    }
    let key = key.matrix()
    if i == 1 {
      by_column = key.rows == 1 &&
        key.columns == array.columns &&
        key.columns > 1
    }
    if (by_column && (key.rows != 1 || key.columns != array.columns)) ||
      (!by_column && (key.columns != 1 || key.rows != array.rows)) {
      return Scalar(Error("#VALUE!"))
    }
    let order = numeric_value(next(i + 1, Number(1)).cell())
    guard order is Number(order) else { return Scalar(order) }
    if order != 1 && order != -1 {
      return Scalar(Error("#VALUE!"))
    }
    orders.push((key.cells, order.to_int()))
  }
  sort_groups(array, by_column, orders, work)
}

///|
fn FormulaArray::select_groups(
  self : FormulaArray,
  selected : Array[Int32],
  by_column : Bool,
  work : FormulaWork,
) -> FormulaValue raise @failure.Failure {
  let rows = if by_column { self.rows } else { selected.length() }
  let columns = if by_column { selected.length() } else { self.columns }
  FormulaArray::build(rows, columns, work, (r, c) => {
    if by_column {
      self.at(r, selected[c])
    } else {
      self.at(selected[r], c)
    }
  })
}

///|
fn sort_groups(
  array : FormulaArray,
  by_column : Bool,
  orders : Array[(Array[Value], Int32)],
  work : FormulaWork,
) -> FormulaValue raise @failure.Failure {
  let count = if by_column { array.columns } else { array.rows }
  let mut levels = 1
  for width = count; width > 1; width = (width + 1) / 2 {
    levels += 1
  }
  let cost = levels.to_int64() * count.to_int64() * orders.length().to_int64()
  guard cost <= work.remaining.to_int64() else {
    @failure.reject(
      "limit-exceeded", "Array sort exceeds formula calculation work budget",
    )
  }
  work.spend(amount=cost.to_int())
  let indices = Array::makei(count, i => i)
  indices.sort_by((left, right) => {
    for (keys, order) in orders {
      let a = keys[left]
      let b = keys[right]
      let compared = match (a, b) {
        (Blank, Blank) => 0
        (Blank, _) => return 1
        (_, Blank) => return -1
        (Error(a), Error(b)) => a.compare(b)
        (Error(_), _) => 1
        (_, Error(_)) => -1
        _ => comparable(a, b)
      }
      if compared != 0 {
        return compared * order
      }
    }
    left.compare(right)
  })
  array.select_groups(indices, by_column, work)
}

///|
fn unique_groups(
  array : FormulaArray,
  by_column : Bool,
  once : Bool,
  work : FormulaWork,
) -> FormulaValue raise @failure.Failure {
  let count = if by_column { array.columns } else { array.rows }
  let width = if by_column { array.rows } else { array.columns }
  let keys : Map[String, (Int32, Int32)] = Map([])
  for i in 0..<count {
    let key = StringBuilder()
    for j in 0..<width {
      let cell = if by_column { array.at(j, i) } else { array.at(i, j) }
      let (kind, text) = match cell {
        Blank => ("b", "")
        Number(_) => ("n", cell.display())
        Boolean(_) => ("l", cell.display())
        Text(text) => ("t", text.to_lower())
        Error(text) => ("e", text)
      }
      work.spend(amount=1 + text.length())
      key.write_string("\{kind}\{text.length()}:\{text}")
    }
    let key = key.to_string()
    let (first, repeats) = keys.get(key).unwrap_or((i, 0))
    keys[key] = (first, repeats + 1)
  }
  let selected = []
  for (first, repeats) in keys.values() {
    if !once || repeats == 1 {
      selected.push(first)
    }
  }
  array.select_groups(selected, by_column, work)
}
