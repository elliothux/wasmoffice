///|
fn text_delimiter_arity(name : String) -> (Int32, Int32)? {
  if name is ("TEXTBEFORE" | "TEXTAFTER" | "TEXTSPLIT") {
    Some((2, 6))
  } else {
    None
  }
}

///|
fn delimiter_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let at = (index : Int32) => {
    args
    .get(index)
    .map(arg => arg.evaluate_value(context, depth + 1))
    .unwrap_or(MissingArgument)
  }
  let optional = (index : Int32, fallback : Value) => {
    let value = at(index)
    if value is MissingArgument {
      fallback
    } else {
      value.cell()
    }
  }
  let source = at(0).cell()
  if source is Error(_) {
    return Scalar(source)
  }
  let columns = at(1)
  if columns is Scalar(Error(_)) {
    return columns
  }
  let text = source.display()
  let work = context.work
  work.spend(amount=text.length())
  if name == "TEXTSPLIT" {
    let rows = at(2)
    if rows is Scalar(Error(_)) {
      return rows
    }
    let empty = logical_value(optional(3, Boolean(false)))
    let mode = numeric_value(optional(4, Number(0)))
    guard empty is Boolean(ignore_empty) else { return Scalar(empty) }
    guard mode is Number(mode) else { return Scalar(mode) }
    guard mode == 0 || mode == 1 else { return Scalar(Error("#VALUE!")) }
    let columns = text_delimiters(columns)
    let rows = text_delimiters(rows)
    guard columns is Some(columns) &&
      rows is Some(rows) &&
      !(columns.is_empty() && rows.is_empty()) else {
      return Scalar(Error("#VALUE!"))
    }
    let pad = optional(5, Error("#N/A"))
    let result : Array[Array[String]] = []
    for row in delimiter_split(text, rows, mode == 1, ignore_empty, work) {
      let cells = delimiter_split(row, columns, mode == 1, ignore_empty, work)
      if !cells.is_empty() {
        result.push(cells)
      }
    }
    let width = result.fold(init=0, (width, row) => width.max(row.length()))
    return FormulaArray::build(result.length(), width, work, (r, c) => {
      result[r].get(c).map(cell => Value::Text(cell)).unwrap_or(pad)
    })
  }
  let delimiters = text_delimiters(columns)
  guard delimiters is Some(delimiters) && !delimiters.is_empty() else {
    return Scalar(Error("#VALUE!"))
  }
  let occurrence = numeric_value(optional(2, Number(1)))
  let mode = numeric_value(optional(3, Number(0)))
  let match_end = logical_value(optional(4, Boolean(false)))
  guard occurrence is Number(occurrence) else { return Scalar(occurrence) }
  guard mode is Number(mode) else { return Scalar(mode) }
  guard match_end is Boolean(match_end) else { return Scalar(match_end) }
  let occurrence = occurrence.trunc()
  guard occurrence != 0 && (mode == 0 || mode == 1) else {
    return Scalar(Error("#VALUE!"))
  }
  if text.is_empty() {
    return Scalar(Text(""))
  }
  if delimiters.contains("") {
    let keep_text = (name == "TEXTBEFORE") != (occurrence > 0)
    return Scalar(Text(if keep_text { text } else { "" }))
  }
  let matches = delimiter_matches(text, delimiters, mode == 1, work)
  if match_end && occurrence > 0 {
    matches.push((text.length(), 0))
  }
  if match_end && occurrence < 0 {
    matches.insert(0, (0, 0))
  }
  guard occurrence.abs() <= matches.length().to_double() else {
    return Scalar(optional(5, Error("#N/A")))
  }
  let occurrence = occurrence.to_int()
  let index = if occurrence > 0 {
    occurrence - 1
  } else {
    matches.length() + occurrence
  }
  let (offset, length) = matches[index]
  let text = if name == "TEXTBEFORE" {
    text[:offset]
  } else {
    text[offset + length:]
  }
  Scalar(Text(text.to_owned()))
}

///|
fn text_delimiters(value : FormulaValue) -> Array[String]? {
  if value is MissingArgument {
    return Some([])
  }
  let delimiters : Array[String] = []
  for cell in value.matrix().cells {
    if cell is Error(_) {
      return None
    }
    delimiters.push(cell.display())
  }
  Some(delimiters)
}

///|
fn delimiter_matches(
  source : String,
  delimiters : Array[String],
  insensitive : Bool,
  work : FormulaWork,
) -> Array[(Int32, Int32)] raise @failure.Failure {
  let matches : Array[(Int32, Int32)] = []
  if delimiters.is_empty() {
    return matches
  }
  let mut offset = 0
  while offset < source.length() {
    let mut width = 0
    for delimiter in delimiters {
      work.spend(amount=1 + delimiter.length())
      let length = delimiter.length()
      if length == 0 || length > source.length() - offset {
        continue
      }
      guard source.get_view(start=offset, end=offset + length)
        is Some(candidate) else {
        continue
      }
      let matched = if insensitive {
        candidate.to_owned().to_lower() == delimiter.to_lower()
      } else {
        candidate == delimiter[:]
      }
      if matched {
        width = length
        break
      }
    }
    if width > 0 {
      matches.push((offset, width))
      offset += width
    } else {
      offset += 1
    }
  }
  matches
}

///|
fn delimiter_split(
  source : String,
  delimiters : Array[String],
  insensitive : Bool,
  ignore_empty : Bool,
  work : FormulaWork,
) -> Array[String] raise @failure.Failure {
  let fields : Array[String] = []
  let mut start = 0
  for (offset, size) in delimiter_matches(source, delimiters, insensitive, work) {
    if !ignore_empty || offset > start {
      fields.push(source[start:offset].to_owned())
    }
    start = offset + size
  }
  if !ignore_empty || start < source.length() {
    fields.push(source[start:].to_owned())
  }
  fields
}
