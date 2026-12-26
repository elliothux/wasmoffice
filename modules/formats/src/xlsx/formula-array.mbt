///|
#derive(Eq)
priv struct FormulaArray {
  rows : Int32
  columns : Int32
  cells : Array[Value]
}

///|
priv enum FormulaValue {
  Scalar(Value)
  Matrix(FormulaArray)
  Closure(FormulaClosure)
  MissingArgument
}

///|
priv struct FormulaContext {
  sheets : Array[Sheet]
  sheet : Int32
  values : Map[(Int32, Address), Value]
  work : FormulaWork
}

///|
fn FormulaValue::cell(self : FormulaValue) -> Value {
  match self {
    Scalar(value) => value
    Matrix(array) if array.cells.length() == 1 => array.cells[0]
    Matrix(_) => Error("#VALUE!")
    Closure(_) => Error("#CALC!")
    MissingArgument => Blank
  }
}

///|
fn FormulaValue::matrix(self : FormulaValue) -> FormulaArray {
  match self {
    Matrix(array) => array
    value => { rows: 1, columns: 1, cells: [value.cell()], }
  }
}

///|
fn FormulaArray::at(self : FormulaArray, row : Int32, column : Int32) -> Value {
  self.cells[row * self.columns + column]
}

///|
fn FormulaArray::broadcast(
  self : FormulaArray,
  row : Int32,
  column : Int32,
) -> Value {
  let row = if self.rows == 1 { 0 } else { row }
  let column = if self.columns == 1 { 0 } else { column }
  if row < self.rows && column < self.columns {
    self.at(row, column)
  } else {
    Error("#N/A")
  }
}

///|
fn FormulaArray::build(
  rows : Int32,
  columns : Int32,
  work : FormulaWork,
  cell : (Int32, Int32) -> Value raise @failure.Failure,
) -> FormulaValue raise @failure.Failure {
  if rows <= 0 || columns <= 0 {
    return Scalar(Error("#CALC!"))
  }
  let size = rows.to_int64() * columns.to_int64()
  guard size <= work.remaining.to_int64() else {
    @failure.reject(
      "limit-exceeded", "Array exceeds formula calculation work budget",
    )
  }
  work.spend(amount=size.to_int())
  let cells = Array::makei(size.to_int(), i => cell(i / columns, i % columns))
  Matrix({ rows, columns, cells, })
}

///|
fn FormulaRange::array(
  self : FormulaRange,
  context : FormulaContext,
) -> FormulaValue raise @failure.Failure {
  let rows = self.bounds.bottom - self.bounds.top + 1
  let columns = self.bounds.right - self.bounds.left + 1
  FormulaArray::build(rows, columns, context.work, (row, column) => {
    calculated_cell(context.sheets, context.values, self.sheet, {
      row: self.bounds.top + row,
      column: self.bounds.left + column,
    })
  })
}

///|
fn Expression::potential_array(self : Expression) -> Bool {
  match self {
    Reference(_, first, Some(last)) => first.address != last.address
    ArrayLiteral(_)
    | Named(_, _)
    | Structured(_, _)
    | Invocation(_, _)
    | External(_, _) => true
    Unary("#", _) => true
    Unary("@", _) => false
    Unary(_, value) => value.potential_array()
    Binary(_, a, b) => a.potential_array() || b.potential_array()
    Function(
      "FILTER"
      | "SORT"
      | "SORTBY"
      | "UNIQUE"
      | "SEQUENCE"
      | "INDEX"
      | "XLOOKUP"
      | "LET"
      | "LAMBDA"
      | "MAP"
      | "REDUCE"
      | "SCAN"
      | "MAKEARRAY"
      | "BYROW"
      | "BYCOL",
      _,
    ) => true
    Function("IF" | "IFERROR" | "IFNA", args) =>
      args.any(Expression::potential_array)
    Function(_, _) => true
    _ => false
  }
}

///|
fn Expression::evaluate_value(
  self : Expression,
  context : FormulaContext,
  depth : Int32,
  hyperlink~ : Ref[String?]? = None,
) -> FormulaValue raise @failure.Failure {
  let { sheets, sheet, values, work, } = context
  work.spend()
  guard depth <= 64 else {
    @failure.reject("limit-exceeded", "Formula evaluation depth exceeded")
  }
  let next = (arg : Expression) => arg.evaluate_value(context, depth + 1)
  match self {
    Omitted => MissingArgument
    ArrayLiteral(rows) =>
      FormulaArray::build(rows.length(), rows[0].length(), work, (r, c) => {
        rows[r][c]
      })
    External(qualifier, reference) =>
      external_value(qualifier, reference, work, depth)
    Reference(_, first, Some(last)) if first.address != last.address =>
      self.aggregate_range(sheets, sheet).unwrap().array(context)
    Named(None, name) if work.names.scratch.lexical.get(lexical_name(name))
      is Some(value) => value
    Named(_, _) | Structured(_, _) =>
      next(self.resolve_names(sheets, sheet, work.origin, work))
    Unary("#", Reference(target, at, None)) => {
      let index = referenced_sheet(sheets, sheet, target)
      match work.names.scratch.spills.get((index, at.address)) {
        Some(array) => Matrix(array)
        None => Scalar(Error("#REF!"))
      }
    }
    Unary("@", arg) =>
      if arg is Reference(_, _, _) {
        Scalar(arg.scalar_argument(sheets, sheet, values, work, depth + 1))
      } else {
        match next(arg) {
          Matrix(array) => Scalar(array.cells[0])
          value => value
        }
      }
    Unary(op, arg) if arg.potential_array() => {
      let value = next(arg)
      let apply = value => {
        match numeric_value(value) {
          Number(number) =>
            finite_result(
              match op {
                "-" => -number
                "%" => number / 100
                _ => number
              },
            )
          value => value
        }
      }
      match value {
        Matrix(array) =>
          FormulaArray::build(array.rows, array.columns, work, (r, c) => {
            apply(array.at(r, c))
          })
        value => Scalar(apply(value.cell()))
      }
    }
    Binary(op, a, b) if a.potential_array() || b.potential_array() => {
      let left = next(a)
      if left is Scalar(Error(_)) {
        return left
      }
      let right = next(b)
      if right is Scalar(Error(_)) {
        return right
      }
      if !(left is Matrix(_) || right is Matrix(_)) {
        return Scalar(binary_cell(op, left.cell(), right.cell(), work))
      }
      let left = left.matrix()
      let right = right.matrix()
      FormulaArray::build(
        left.rows.max(right.rows),
        left.columns.max(right.columns),
        work,
        (r, c) => {
          binary_cell(op, left.broadcast(r, c), right.broadcast(r, c), work)
        },
      )
    }
    Function(name, args) if information_formula(name) =>
      information_function(name, args, context, depth)
    Function("ROW" | "COLUMN" as name, [argument]) if work.names.scratch.array_positions => {
      let reference = argument.resolve_names(sheets, sheet, work.origin, work)
      guard reference.aggregate_range(sheets, sheet) is Some(range) else {
        return Scalar(Error("#REF!"))
      }
      let bounds = range.bounds
      if name == "ROW" {
        FormulaArray::build(bounds.bottom - bounds.top + 1, 1, work, (row, _) => {
          Number((bounds.top + row).to_double())
        })
      } else {
        FormulaArray::build(1, bounds.right - bounds.left + 1, work, (_, column) => {
          Number((bounds.left + column).to_double())
        })
      }
    }
    Function(name, args) if array_shape_arity(name) is Some(_) =>
      array_shape_function(name, args, context, depth)
    Function(name, args) if extended_text_arity(name) is Some(_) =>
      extended_text_array(name, args, context, depth)
    Function(name, args) if numeric_formula(name) &&
      args.any(arg => !(arg is Reference(_, _, _)) && arg.potential_array()) =>
      numeric_array_function(name, args, context, depth)
    Function(name, args) if text_delimiter_arity(name) is Some(_) =>
      delimiter_function(name, args, context, depth)
    Function(name, args) if extended_statistics_arity(name) is Some(_) =>
      extended_statistics(name, args, context, depth)
    Function("RANDARRAY", args) =>
      random_formula("RANDARRAY", args, context, depth)
    Function("IF", args) => {
      let condition = next(args[0])
      if UdfEvalContext::is_deferred(work) {
        return Scalar(Blank)
      }
      if condition is Matrix(array) {
        let yes = next(args[1]).matrix()
        let no = args
          .get(2)
          .map(next)
          .unwrap_or(Scalar(Boolean(false)))
          .matrix()
        return FormulaArray::build(
          array.rows.max(yes.rows).max(no.rows),
          array.columns.max(yes.columns).max(no.columns),
          work,
          (r, c) => {
            match logical_value(array.broadcast(r, c)) {
              Boolean(true) => yes.broadcast(r, c)
              Boolean(false) => no.broadcast(r, c)
              error => error
            }
          },
        )
      }
      match logical_value(condition.cell()) {
        Boolean(flag) =>
          match args.get(if flag { 1 } else { 2 }) {
            Some(branch) =>
              branch.evaluate_value(context, depth + 1, hyperlink~)
            None => Scalar(Boolean(false))
          }
        value => Scalar(value)
      }
    }
    Function("FILTER" | "SORT" | "SORTBY" | "UNIQUE" | "SEQUENCE" as name, args) =>
      array_function(name, args, context, depth)
    Function("INDEX" | "XLOOKUP" as name, args) => {
      let spill = Ref(None)
      let value = lookup_function(
        name,
        args,
        sheets,
        sheet,
        values,
        work,
        depth,
        hyperlink~,
        spill=Some(spill),
      )
      match spill.val {
        Some(array) => Matrix(array)
        None => Scalar(value)
      }
    }
    Function(
      "LET"
      | "LAMBDA"
      | "ISOMITTED"
      | "MAP"
      | "REDUCE"
      | "SCAN"
      | "MAKEARRAY"
      | "BYROW"
      | "BYCOL" as name,
      args,
    ) => lexical_function(name, args, context, depth)
    Invocation(callee, args) =>
      invoke_formula(next(callee), args.map(next), context, depth)
    Function(name, args) if work.names.scratch.lexical.contains(
        lexical_name(name),
      ) ||
      formula_definition(work.names, sheet, name) is Some(_) =>
      invoke_formula(
        defined_callable(name, context, depth),
        args.map(next),
        context,
        depth,
      )
    Function(name, args) if work.names.scratch.udf_registry.bind(r => {
        r.lookup(name)
      })
      is Some(spec) => Expression::evaluate_udf_call(spec, args, context, depth)
    _ => Scalar(self.evaluate(sheets, sheet, values, work, depth, hyperlink~))
  }
}

///|
fn binary_cell(
  op : String,
  left : Value,
  right : Value,
  work : FormulaWork,
) -> Value raise @failure.Failure {
  if left is Error(_) {
    return left
  }
  if right is Error(_) {
    return right
  }
  if op == "&" {
    let text = FormulaText::new()
    return if text.append(left.display(), work) &&
      text.append(right.display(), work) {
      Text(text.output.to_string())
    } else {
      Error("#VALUE!")
    }
  }
  scalar_operator(op, left, right)
}

///|
fn scalar_operator(op : String, left : Value, right : Value) -> Value {
  if left is Error(_) {
    return left
  }
  if right is Error(_) {
    return right
  }
  let comparison = comparable(left, right)
  match op {
    "=" => return Boolean(comparison == 0)
    "<>" => return Boolean(comparison != 0)
    "<" => return Boolean(comparison < 0)
    ">" => return Boolean(comparison > 0)
    "<=" => return Boolean(comparison <= 0)
    ">=" => return Boolean(comparison >= 0)
    _ => ()
  }
  match (numeric_value(left), numeric_value(right)) {
    (Error(error), _) | (_, Error(error)) => Error(error)
    (Number(a), Number(b)) =>
      match op {
        "+" => finite_result(a + b)
        "-" => finite_result(a - b)
        "*" => finite_result(a * b)
        "/" => if b == 0 { Error("#DIV/0!") } else { finite_result(a / b) }
        "^" => formula_power(a, b)
        _ => Error("#VALUE!")
      }
    _ => Error("#VALUE!")
  }
}
