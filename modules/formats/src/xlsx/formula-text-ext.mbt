///|
fn extended_text_arity(name : String) -> (Int32, Int32)? {
  match name {
    "CLEAN" | "CHAR" | "CODE" | "PROPER" | "VALUE" | "ARABIC" => Some((1, 1))
    "NUMBERVALUE" | "FIXED" => Some((1, 3))
    "DOLLAR" | "ROMAN" => Some((1, 2))
    "REPLACE" => Some((4, 4))
    _ => None
  }
}

///|
let windows_1252_extensions : ReadOnlyArray[Int32] = [
  0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160,
  0x2039, 0x0152, 0x8d, 0x017d, 0x8f, 0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022,
  0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
]

///|
fn scalar_numeric_text(text : String, decimal : Char, group : Char) -> Value {
  guard decimal != group && decimal != '%' && group != '%' else {
    return Error("#VALUE!")
  }
  let out = StringBuilder()
  let mut has_decimal = false
  let mut had_percent = false
  let mut percentages = 0
  for ch in text {
    if ch == ' ' {
      continue
    }
    if ch == '%' {
      had_percent = true
      percentages += 1
      continue
    }
    if had_percent {
      return Error("#VALUE!")
    }
    if ch == decimal {
      guard !has_decimal else { return Error("#VALUE!") }
      has_decimal = true
      out.write_char('.')
    } else if ch == group {
      guard !has_decimal else { return Error("#VALUE!") }
    } else {
      out.write_char(ch)
    }
  }
  let number = out.to_string()
  if number.is_empty() && percentages == 0 {
    return Number(0)
  }
  match numeric_value(Text(number)) {
    Number(value) => Number(value / @math.pow(100.0, percentages.to_double()))
    error => error
  }
}

///|
fn extended_text_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> Value raise @failure.Failure {
  extended_text_cell(
    name,
    args.map(arg => extended_text_argument(name, arg, context, depth).cell()),
    context.work,
  )
}

///|
fn extended_text_argument(
  name : String,
  arg : Expression,
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let { sheets, sheet, values, work, } = context
  if name is ("FIXED" | "DOLLAR") &&
    arg is Reference(_, _, Some(_)) &&
    sheets[sheet].cells.get(work.origin.name()).bind(Cell::array_range) is None {
    Scalar(arg.scalar_argument(sheets, sheet, values, work, depth + 1))
  } else {
    arg.evaluate_value(context, depth + 1)
  }
}

///|
fn extended_text_array(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let arrays = args.map(arg => {
    extended_text_argument(name, arg, context, depth).matrix()
  })
  let rows = arrays.fold(init=1, (rows, array) => rows.max(array.rows))
  let columns = arrays.fold(init=1, (columns, array) => {
    columns.max(array.columns)
  })
  if rows == 1 && columns == 1 {
    return Scalar(
      extended_text_cell(
        name,
        arrays.map(array => array.cells[0]),
        context.work,
      ),
    )
  }
  FormulaArray::build(rows, columns, context.work, (row, column) => {
    extended_text_cell(
      name,
      arrays.map(array => array.broadcast(row, column)),
      context.work,
    )
  })
}

///|
fn extended_text_cell(
  name : String,
  values : Array[Value],
  work : FormulaWork,
) -> Value raise @failure.Failure {
  for value in values {
    if value is Error(_) {
      return value
    }
  }
  let text = values[0].display()
  work.spend(amount=text.length())
  match name {
    "VALUE" => {
      let plain = text.trim().to_owned()
      if plain.is_empty() {
        return Error("#VALUE!")
      }
      let number = scalar_numeric_text(
        if plain.has_prefix("$") {
          plain[1:].to_owned()
        } else {
          plain
        },
        '.',
        ',',
      )
      if number is Number(_) {
        number
      } else {
        formula_date_text(plain, work.date1904)
      }
    }
    "NUMBERVALUE" => {
      let decimal = values.get(1).unwrap_or(Text(".")).display()
      let group = values.get(2).unwrap_or(Text(",")).display()
      guard decimal.get_char(0) is Some(decimal) &&
        group.get_char(0) is Some(group) else {
        return Error("#VALUE!")
      }
      scalar_numeric_text(text, decimal, group)
    }
    "CHAR" => {
      let value = numeric_value(values[0])
      guard value is Number(number) else { return value }
      guard number >= 1 && number < 256 else { return Error("#VALUE!") }
      let code = number.to_int()
      let code = if code >= 128 && code < 160 {
        windows_1252_extensions[code - 128]
      } else {
        code
      }
      Text(code.to_char().unwrap().to_string())
    }
    "CODE" => {
      guard text.get_char(0) is Some(character) else { return Error("#VALUE!") }
      let code = character.to_int()
      for index, candidate in windows_1252_extensions {
        if candidate == code {
          return Number((index + 128).to_double())
        }
      }
      if code <= 255 && !(code >= 128 && code < 160) {
        Number(code.to_double())
      } else {
        Number(63)
      }
    }
    "CLEAN" | "PROPER" => {
      let out = FormulaText::new()
      let mut start = true
      for ch in text {
        if name == "CLEAN" && ch < ' ' {
          continue
        }
        let literal = ch.to_string()
        let lower = literal.to_lower()
        let upper = literal.to_upper()
        let output = if name == "CLEAN" {
          literal
        } else if start {
          upper
        } else {
          lower
        }
        start = lower == upper
        if !out.append(output, work) {
          return Error("#VALUE!")
        }
      }
      Text(out.output.to_string())
    }
    "REPLACE" => {
      let position = numeric_value(values[1])
      let count = numeric_value(values[2])
      guard position is Number(position) else { return position }
      guard count is Number(count) else { return count }
      guard position >= 1 && count >= 0 else { return Error("#VALUE!") }
      let start = (position - 1).min(text.length().to_double()).to_int()
      let end = start + count.min((text.length() - start).to_double()).to_int()
      guard text.get_view(end=start) is Some(before) &&
        text.get_view(start=end) is Some(after) else {
        return Error("#VALUE!")
      }
      let out = FormulaText::new()
      if out.append(before.to_owned(), work) &&
        out.append(values[3].display(), work) &&
        out.append(after.to_owned(), work) {
        Text(out.output.to_string())
      } else {
        Error("#VALUE!")
      }
    }
    "FIXED" | "DOLLAR" => {
      let value = match values[0] {
        Text(text) if text.contains(",") => scalar_numeric_text(text, '.', ',')
        value => numeric_value(value)
      }
      let places = numeric_value(values.get(1).unwrap_or(Number(2)))
      let ungrouped = logical_value(values.get(2).unwrap_or(Boolean(false)))
      guard value is Number(number) else { return value }
      guard places is Number(places) else { return places }
      guard ungrouped is Boolean(ungrouped) else { return ungrouped }
      guard places < 31 else { return Error("#VALUE!") }
      let places = places.trunc()
      let value = if places < 0 {
        let scale = @math.pow(10, (-places).min(309))
        if scale.is_inf() {
          0.0
        } else {
          (number / scale).round() * scale
        }
      } else {
        number
      }
      let mask = (if ungrouped { "0" } else { "#,##0" }) +
        (if places > 0 { "." + "0".repeat(places.to_int()) } else { "" })
      let mask = if name == "DOLLAR" {
        "$" + mask + ";($" + mask + ")"
      } else {
        mask
      }
      Text(formatted(Number(value), mask, work.date1904))
    }
    "ROMAN" => roman_formula(values)
    "ARABIC" => arabic_formula(text)
    _ => Error("#VALUE!")
  }
}
