///|
priv struct FormulaClosure {
  parameters : Array[String]
  body : Expression
  bindings : Map[String, FormulaValue]
  sheet : Int32
}

///|
fn lexical_name(name : String) -> String {
  let key = name.to_upper()
  key.strip_prefix("_XLPM.").unwrap_or(key[:]).to_owned()
}

///|
fn binding_name(expression : Expression) -> String? {
  guard expression is Named(None, name) else { return None }
  let name = lexical_name(name)
  guard name_identifier(name) && name != "R" && name != "C" else { return None }
  try formula_address(name) catch {
    _ => Some(name)
  } noraise {
    _ => None
  }
}

///|
fn formula_definition(
  names : NamedDefinitions,
  sheet : Int32,
  name : String,
) -> String? {
  let name = name.to_upper()
  match names.sources.get((sheet, name)) {
    Some(source) => Some(source)
    None => names.sources.get((-1, name))
  }
}

///|
fn FormulaWork::definition(
  self : FormulaWork,
  sheet : Int32,
  name : String,
) -> Expression? raise @failure.Failure {
  let key = if self.names.sources.contains((sheet, name)) {
    (sheet, name)
  } else {
    (-1, name)
  }
  if self.names.scratch.callables.get(key) is Some(expression) {
    return Some(expression)
  }
  guard self.names.sources.get(key) is Some(source) else { return None }
  self.spend(amount=source.length())
  let expression = parse_formula(
    source.strip_prefix("=").unwrap_or(source[:]).to_owned(),
  )
  self.names.scratch.callables[key] = expression
  Some(expression)
}

///|
fn defined_callable(
  name : String,
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  if context.work.names.scratch.lexical.get(lexical_name(name)) is Some(value) {
    return value
  }
  let work = context.work
  guard work.definition(context.sheet, name) is Some(body) else {
    return Scalar(Error("#NAME?"))
  }
  let outer = work.names.scratch.lexical
  work.names.scratch.lexical = Map([])
  defer {
    work.names.scratch.lexical = outer
  }
  body.evaluate_value(context, depth + 1)
}

///|
fn invoke_formula(
  callable : FormulaValue,
  args : Array[FormulaValue],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  guard callable is Closure(closure) else {
    return match callable {
      Scalar(Error(_)) => callable
      _ => Scalar(Error("#VALUE!"))
    }
  }
  if args.length() > closure.parameters.length() {
    return Scalar(Error("#VALUE!"))
  }
  let work = context.work
  work.spend(amount=1 + closure.parameters.length() + closure.bindings.length())
  let outer = work.names.scratch.lexical
  work.names.scratch.lexical = closure.bindings.copy()
  defer {
    work.names.scratch.lexical = outer
  }
  for i, parameter in closure.parameters {
    work.names.scratch.lexical[parameter] = args
      .get(i)
      .unwrap_or(MissingArgument)
  }
  closure.body.evaluate_value({ ..context, sheet: closure.sheet, }, depth + 1)
}

///|
fn lexical_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let next = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  let work = context.work
  let last = args.length() - 1
  match name {
    "ISOMITTED" => Scalar(Boolean(next(args[0]) is MissingArgument))
    "LAMBDA" => {
      let parameters = []
      let seen : Set[String] = Set([])
      for i in 0..<last {
        guard binding_name(args[i]) is Some(parameter) &&
          !seen.contains(parameter) else {
          return Scalar(Error("#VALUE!"))
        }
        seen.insert(parameter)
        parameters.push(parameter)
      }
      work.spend(amount=work.names.scratch.lexical.length())
      Closure({
        parameters,
        body: args[last],
        bindings: work.names.scratch.lexical.copy(),
        sheet: context.sheet,
      })
    }
    "LET" => {
      let outer = work.names.scratch.lexical
      work.spend(amount=outer.length())
      work.names.scratch.lexical = outer.copy()
      defer {
        work.names.scratch.lexical = outer
      }
      for i = 0; i < last; i = i + 2 {
        guard binding_name(args[i]) is Some(name) else {
          return Scalar(Error("#VALUE!"))
        }
        work.names.scratch.lexical[name] = next(args[i + 1])
      }
      next(args[last])
    }
    _ => higher_order_function(name, args, context, depth)
  }
}

///|
fn higher_order_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let next = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  let last = args.length() - 1
  let callable = next(args[last])
  guard callable is Closure(closure) else {
    return if callable is Scalar(Error(_)) {
      callable
    } else {
      Scalar(Error("#VALUE!"))
    }
  }
  let arity = match name {
    "MAP" => last
    "MAKEARRAY" | "REDUCE" | "SCAN" => 2
    _ => 1
  }
  if closure.parameters.length() != arity {
    return Scalar(Error("#VALUE!"))
  }
  let call = arguments => invoke_formula(callable, arguments, context, depth)
  let work = context.work
  if name == "MAKEARRAY" {
    let rows = numeric_value(next(args[0]).cell())
    let columns = numeric_value(next(args[1]).cell())
    guard rows is Number(rows) else { return Scalar(rows) }
    guard columns is Number(columns) else { return Scalar(columns) }
    if rows < 1 ||
      columns < 1 ||
      rows > WorksheetRows.to_double() ||
      columns > WorksheetColumns.to_double() {
      return Scalar(Error("#VALUE!"))
    }
    return FormulaArray::build(rows.to_int(), columns.to_int(), work, (r, c) => {
      lambda_array_cell(
        call([
          Scalar(Number((r + 1).to_double())),
          Scalar(Number((c + 1).to_double())),
        ]),
      )
    })
  }
  if name == "MAP" {
    let inputs = []
    for i in 0..<last {
      let value = next(args[i])
      if value is Scalar(Error(_)) {
        return value
      }
      inputs.push(value.matrix())
    }
    let rows = inputs.fold(init=1, (max, array) => max.max(array.rows))
    let columns = inputs.fold(init=1, (max, array) => max.max(array.columns))
    return FormulaArray::build(rows, columns, work, (r, c) => {
      lambda_array_cell(
        call(inputs.map(array => Scalar(array.broadcast(r, c)))),
      )
    })
  }
  let input = next(args[last - 1])
  if input is Scalar(Error(_)) {
    return input
  }
  let array = input.matrix()
  if name == "BYROW" || name == "BYCOL" {
    let by_row = name == "BYROW"
    let rows = if by_row { array.rows } else { 1 }
    let columns = if by_row { 1 } else { array.columns }
    return FormulaArray::build(rows, columns, work, (r, c) => {
      let group = if by_row {
        FormulaArray::build(1, array.columns, work, (_, i) => array.at(r, i))
      } else {
        FormulaArray::build(array.rows, 1, work, (i, _) => array.at(i, c))
      }
      lambda_array_cell(call([group]))
    })
  }
  let initial = if last == 2 { next(args[0]) } else { MissingArgument }
  let omitted = initial is MissingArgument
  let mut accumulator = if omitted { Scalar(array.cells[0]) } else { initial }
  if name == "REDUCE" {
    for i in (if omitted { 1 } else { 0 })..<array.cells.length() {
      accumulator = call([accumulator, Scalar(array.cells[i])])
    }
    return accumulator
  }
  FormulaArray::build(array.rows, array.columns, work, (r, c) => {
    if !omitted || r != 0 || c != 0 {
      accumulator = call([accumulator, Scalar(array.at(r, c))])
    }
    lambda_array_cell(accumulator)
  })
}

///|
fn lambda_array_cell(value : FormulaValue) -> Value {
  if value is Matrix(array) && array.cells.length() > 1 {
    Error("#CALC!")
  } else {
    value.cell()
  }
}
