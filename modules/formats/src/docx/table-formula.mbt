///|
priv struct TableFormulaGrid {
  cells : Array[Array[@layout.Paragraph]]
  slots : Array[Array[Int32]]
  bounds : Array[(Int32, Int32, Int32, Int32)]
  results : Map[Int32, Result[Double, String]]
  evaluating : Set[Int32]
  mut work : Int32
}

///|
fn TableFormulaGrid::spend(self : TableFormulaGrid, units : Int32) -> Bool {
  if units > self.work {
    self.work = 0
    false
  } else {
    self.work -= units
    true
  }
}

///|
fn table_formula_number(text : StringView) -> Double? {
  let number = @string.parse_double(text.trim()) catch { _ => return None }
  if number.is_nan() || number.is_inf() {
    None
  } else {
    Some(number)
  }
}

///|
fn table_formula_address(text : StringView) -> (Int32, Int32)? {
  let mut column = 0
  let mut offset = 0
  if text.get_char(offset) == Some('$') {
    offset += 1
  }
  while text.get_char(offset) is Some('A'..<='Z' as letter) {
    if column >= 10000 {
      return None
    }
    column = column * 26 + letter.to_int() - 'A'.to_int() + 1
    offset += 1
  }
  if text.get_char(offset) == Some('$') {
    offset += 1
  }
  guard column > 0 && offset < text.length() else { return None }
  let row = @string.parse_int(text[offset:]) catch { _ => return None }
  if row > 0 {
    Some((row - 1, column - 1))
  } else {
    None
  }
}

///|
fn TableFormulaGrid::new(table : @layout.Table) -> TableFormulaGrid {
  let slots = table.rows.map(_ => Array::make(table.widths.length(), -1))
  let cells = []
  let bounds = []
  for r, row in table.rows {
    let mut start = 0
    for c, cell in row {
      let width = table.columnSpans[r][c]
      let height = table.rowSpans[r][c]
      if height > 0 {
        let id = cells.length()
        cells.push(cell)
        bounds.push((r, start, r + height, start + width))
        for y in r..<(r + height) {
          for x in start..<(start + width) {
            slots[y][x] = id
          }
        }
      }
      start += width
    }
  }
  {
    cells,
    slots,
    bounds,
    results: Map([]),
    evaluating: Set([]),
    work: 1048576,
  }
}

///|
fn TableFormulaGrid::cell_number(
  self : TableFormulaGrid,
  cell : Int32,
) -> Result[Double?, String] {
  if cell < 0 {
    return Ok(None)
  }
  let text = StringBuilder()
  let mut fields = 0
  let mut field_value = None
  for paragraph in self.cells[cell] {
    if !text.is_empty() {
      text.write_char(' ')
    }
    for span in paragraph.spans {
      guard self.spend(span.text.length() + 1) else { return Err("#NUM!") }
      if span.field.has_prefix("TABLEFORMULA:") {
        match self.evaluate(cell, span) {
          Ok(number) => {
            field_value = Some(number)
            fields += 1
          }
          Err(error) => return Err(error)
        }
      } else {
        text.write_string(span.text)
      }
    }
  }
  let plain = text.to_string()
  if fields == 1 && plain.trim().is_empty() {
    Ok(field_value)
  } else if fields == 0 {
    Ok(table_formula_number(plain))
  } else {
    Ok(None)
  }
}

///|
fn TableFormulaGrid::direction_values(
  self : TableFormulaGrid,
  cell : Int32,
  direction : StringView,
  values : Array[Double],
) -> Result[Unit, String] {
  let (top, left, bottom, right) = self.bounds[cell]
  let (y, x, dy, dx) = match direction {
    "ABOVE" => (top - 1, left, -1, 0)
    "BELOW" => (bottom, left, 1, 0)
    "LEFT" => (top, left - 1, 0, -1)
    _ => (top, right, 0, 1)
  }
  let seen : Set[Int32] = Set([])
  let initial = values.length()
  let columns = self.slots[top].length()
  let mut y = y
  let mut x = x
  while y >= 0 && y < self.slots.length() && x >= 0 && x < columns {
    guard self.spend(1) else { return Err("#NUM!") }
    let other = self.slots[y][x]
    if !seen.contains(other) {
      seen.insert(other)
      match self.cell_number(other) {
        Ok(Some(number)) => values.push(number)
        Ok(None) if values.length() > initial => break
        Ok(None) => ()
        Err(error) => return Err(error)
      }
    }
    y += dy
    x += dx
  }
  if values.length() == initial {
    Err("#REF!")
  } else {
    Ok(())
  }
}

///|
fn TableFormulaGrid::range_values(
  self : TableFormulaGrid,
  first : StringView,
  last : StringView,
  values : Array[Double],
) -> Result[Unit, String] {
  guard table_formula_address(first) is Some((r1, c1)) &&
    table_formula_address(last) is Some((r2, c2)) &&
    r1.max(r2) < self.slots.length() &&
    c1.max(c2) < self.slots[0].length() else {
    return Err("#REF!")
  }
  let seen : Set[Int32] = Set([])
  for r in r1.min(r2)..<=r1.max(r2) {
    for c in c1.min(c2)..<=c1.max(c2) {
      guard self.spend(1) else { return Err("#NUM!") }
      let cell = self.slots[r][c]
      if !seen.contains(cell) {
        seen.insert(cell)
        match self.cell_number(cell) {
          Ok(Some(number)) => values.push(number)
          Ok(None) => ()
          Err(error) => return Err(error)
        }
      }
    }
  }
  Ok(())
}

///|
fn TableFormulaGrid::calculate(
  self : TableFormulaGrid,
  cell : Int32,
  instruction : StringView,
) -> Result[Double, String] {
  guard self.spend(instruction.length() + 1) else { return Err("#NUM!") }
  let formula = instruction.split("\\").next().unwrap().trim().to_owned()
  let formula = formula.to_upper()
  guard formula.find("(") is Some(open) && formula.has_suffix(")") else {
    return Err("#VALUE!")
  }
  let operation = formula[1:open].trim()
  let values : Array[Double] = []
  let arguments = formula[open + 1:formula.length() - 1].trim().to_owned()
  if !arguments.is_empty() {
    for argument in arguments.split(",") {
      let argument = argument.trim()
      let result = if ["ABOVE", "BELOW", "LEFT", "RIGHT"].contains(
          argument.to_owned(),
        ) {
        self.direction_values(cell, argument, values)
      } else if table_formula_number(argument) is Some(number) {
        values.push(number)
        Ok(())
      } else {
        let range = argument.split(":").to_array()
        match range {
          [first] => self.range_values(first, first, values)
          [first, last] => self.range_values(first.trim(), last.trim(), values)
          _ => Err("#VALUE!")
        }
      }
      if result is Err(error) {
        return Err(error)
      }
    }
  }
  let result = match operation {
    "SUM" => values.fold(init=0.0, (a, b) => a + b)
    "AVERAGE" => {
      guard !values.is_empty() else { return Err("#DIV/0!") }
      values.fold(init=0.0, (a, b) => a + b) / values.length().to_double()
    }
    "COUNT" => values.length().to_double()
    "MIN" => values.fold(init=values.get(0).unwrap_or(0), (a, b) => a.min(b))
    "MAX" => values.fold(init=values.get(0).unwrap_or(0), (a, b) => a.max(b))
    _ => return Err("#NAME?")
  }
  if result.is_inf() || result.is_nan() {
    Err("#NUM!")
  } else {
    Ok(result)
  }
}

///|
fn TableFormulaGrid::evaluate(
  self : TableFormulaGrid,
  cell : Int32,
  span : @layout.Span,
) -> Result[Double, String] {
  if self.results.get(span.node) is Some(result) {
    return result
  }
  guard !self.evaluating.contains(span.node) else { return Err("#CIRC!") }
  guard self.evaluating.length() < 128 else { return Err("#NUM!") }
  self.evaluating.insert(span.node)
  let result = self.calculate(cell, span.field[13:])
  self.evaluating.remove(span.node)
  self.results[span.node] = result
  result
}

///|
fn recalculate_table_formulas(table : @layout.Table) -> @layout.Table {
  guard table.rows.any(row => {
    row.any(cell => {
      cell.any(p => p.spans.any(span => span.field.has_prefix("TABLEFORMULA:")))
    })
  }) else {
    return table
  }
  let grid = TableFormulaGrid::new(table)
  let rows = table.rows.mapi((r, row) => {
    let mut column = 0
    row.mapi((c, cell) => {
      let owner = grid.slots[r][column]
      column += table.columnSpans[r][c]
      cell.map(p => {
        let spans = p.spans.map(span => {
          if span.field.has_prefix("TABLEFORMULA:") {
            let text = match grid.evaluate(owner, span) {
              Ok(number) if number == number.trunc() &&
                number >= -2147483648.0 &&
                number <= 2147483647.0 => number.to_int().to_string()
              Ok(number) => number.to_string()
              Err(error) => error
            }
            { ..span, text, }
          } else {
            span
          }
        })
        { ..p, spans, }
      })
    })
  })
  { ..table, rows, }
}
