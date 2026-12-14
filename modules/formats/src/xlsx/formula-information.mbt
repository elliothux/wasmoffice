///|
fn information_formula(name : String) -> Bool {
  name
  is ("NA"
  | "ISNA"
  | "ISERROR"
  | "ISERR"
  | "ISLOGICAL"
  | "ISNONTEXT"
  | "ISEVEN"
  | "ISODD"
  | "ISREF"
  | "FORMULATEXT"
  | "TYPE"
  | "ERROR.TYPE"
  | "ORG.OPENOFFICE.ERRORTYPE"
  | "N"
  | "T"
  | "IFS"
  | "SWITCH"
  | "CHOOSE")
}

///|
fn information_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  if name == "NA" {
    return Scalar(Error("#N/A"))
  }
  let evaluate = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  if name == "CHOOSE" {
    let index = numeric_value(evaluate(args[0]).cell())
    guard index is Number(index) else { return Scalar(index) }
    guard index >= 1 && index < args.length().to_double() else {
      return Scalar(Error("#VALUE!"))
    }
    return evaluate(args[index.to_int()])
  }
  if name == "IFS" || name == "SWITCH" {
    let subject = if name == "SWITCH" {
      evaluate(args[0]).cell()
    } else {
      Boolean(true)
    }
    if subject is Error(_) {
      return Scalar(subject)
    }
    let mut index = if name == "SWITCH" { 1 } else { 0 }
    while index + 1 < args.length() {
      let candidate = evaluate(args[index]).cell()
      let candidate = if name == "IFS" {
        logical_value(candidate)
      } else {
        candidate
      }
      if candidate is Error(_) {
        return Scalar(candidate)
      }
      if comparable(subject, candidate) == 0 {
        return evaluate(args[index + 1])
      }
      index += 2
    }
    return if index < args.length() {
      evaluate(args[index])
    } else {
      Scalar(Error("#N/A"))
    }
  }
  if name == "ISREF" {
    let arg = args[0]
    let arg = if arg is (Named(_, _) | Structured(_, _)) {
      arg.resolve_names(
        context.sheets,
        context.sheet,
        context.work.origin,
        context.work,
      ) catch {
        _ => return Scalar(Boolean(false))
      }
    } else {
      arg
    }
    return Scalar(
      Boolean(arg is (Reference(_, _, _) | SheetSpan(_, _, _) | External(_, _))),
    )
  }
  if name == "FORMULATEXT" {
    let { sheets, sheet, work, .. } = context
    let reference = args[0].resolve_names(sheets, sheet, work.origin, work)
    guard reference is Reference(target, first, last) else {
      return Scalar(Error("#N/A"))
    }
    let index = referenced_sheet(sheets, sheet, target)
    let bounds = first.range(last.unwrap_or(first))
    let address = Address::{ row: bounds.top, column: bounds.left, }
    let source = sheets[index].cells
      .get(address.name())
      .bind(cell => cell.formula)
    return Scalar(
      match source {
        Some(source) if source.length() < FormulaSourceUnits =>
          Text("=" + source)
        _ => Error("#N/A")
      },
    )
  }
  let result = evaluate(args[0])
  if name == "TYPE" && result is Matrix(_) {
    return Scalar(Number(64))
  }
  if result is Matrix(array) {
    return FormulaArray::build(array.rows, array.columns, context.work, (
      row,
      column,
    ) => information_cell(name, array.at(row, column)))
  }
  Scalar(information_cell(name, result.cell()))
}

///|
fn information_cell(name : String, value : Value) -> Value {
  match name {
    "ISNA" => Boolean(value is Error("#N/A"))
    "ISERROR" => Boolean(value is Error(_))
    "ISERR" => Boolean(value is Error(message) && message != "#N/A")
    "ISLOGICAL" => Boolean(value is Boolean(_))
    "ISNONTEXT" => Boolean(!(value is Text(_)))
    "ISEVEN" | "ISODD" =>
      match numeric_value(value) {
        Number(number) =>
          Boolean((number.trunc() % 2 == 0) == (name == "ISEVEN"))
        error => error
      }
    "TYPE" =>
      Number(
        match value {
          Blank | Number(_) => 1
          Text(_) => 2
          Boolean(_) => 4
          Error(_) => 16
        },
      )
    "ERROR.TYPE" => {
      let code = match value {
        Error("#NULL!") => 1
        Error("#DIV/0!") => 2
        Error("#VALUE!") => 3
        Error("#REF!") => 4
        Error("#NAME?") => 5
        Error("#NUM!") => 6
        Error("#N/A") => 7
        Error("#GETTING_DATA") => 8
        Error("#SPILL!") => 9
        _ => 0
      }
      if code == 0 {
        Error("#N/A")
      } else {
        Number(code.to_double())
      }
    }
    "ORG.OPENOFFICE.ERRORTYPE" =>
      // Calc exports its internal formula error codes for this OOXML extension.
      match value {
        Error("#NUM!") => Number(503)
        Error("#VALUE!") => Number(519)
        Error("#NULL!") => Number(521)
        Error("#REF!") => Number(524)
        Error("#NAME?") => Number(525)
        Error("#DIV/0!") => Number(532)
        Error("#N/A") => Number(32767)
        _ => Error("#N/A")
      }
    "N" => if value is Text(_) { Number(0) } else { numeric_value(value) }
    "T" => if value is (Text(_) | Error(_)) { value } else { Text("") }
    _ => Error("#VALUE!")
  }
}
