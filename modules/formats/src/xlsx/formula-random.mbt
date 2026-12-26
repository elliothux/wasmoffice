///|
fn formula_random(seed : Bytes?) -> @random.Rand? raise @failure.Failure {
  let seed = match seed {
    Some(_) => seed
    None => @env.rand(32)
  }
  guard seed is Some(seed) else { return None }
  guard seed.length() == 32 else {
    @failure.reject(
      "invalid-operation", "Formula random seed must contain 32 bytes",
    )
  }
  Some(@random.Rand::chacha8(seed~))
}

///|
fn Expression::contains_volatile(self : Expression) -> Bool {
  self.contains_volatile_with(None)
}

///|
fn Expression::contains_volatile_with(
  self : Expression,
  udf : UdfRegistry?,
) -> Bool {
  match self {
    Function("RAND" | "RANDBETWEEN" | "RANDARRAY" | "TODAY" | "NOW", _) => true
    Function(name, args) =>
      (match udf {
        Some(reg) =>
          reg.lookup(name).map(spec => spec.is_volatile).unwrap_or(false)
        None => false
      }) ||
      args.any(arg => arg.contains_volatile_with(udf))
    Invocation(callee, args) =>
      callee.contains_volatile_with(udf) ||
      args.any(arg => arg.contains_volatile_with(udf))
    Unary(_, value) => value.contains_volatile_with(udf)
    Binary(_, left, right) =>
      left.contains_volatile_with(udf) || right.contains_volatile_with(udf)
    _ => false
  }
}

///|
priv struct VolatileResult {
  value : Value
  hyperlink : String?
  array : FormulaArray?
  watch : Range?
}

///|
fn Calculation::volatile_values(
  self : Calculation,
  sheets : Array[Sheet],
) -> Map[(Int32, Address), VolatileResult] raise @failure.Failure {
  let result = Map([])
  for (sheet, address) in self.volatile_cells {
    let key = (sheet, address)
    let value = match self.values.get(key) {
      Some(value) => value
      None => sheets[sheet].cells[address.name()].value
    }
    result[key] = {
      value,
      hyperlink: self.hyperlinks.get(key).bind(target => target),
      array: self.spills.arrays.get(key),
      watch: self.spills.watches.get(key),
    }
  }
  result
}

///|
fn volatile_history_bytes(
  values : Map[(Int32, Address), VolatileResult],
) -> Int64 raise @failure.Failure {
  values
  .iter()
  .fold(init=0L, (sum, item) => {
    sum +
    64 +
    2 *
    (
      item.0.1.name().length().to_int64() +
      item.1.value.display().length().to_int64() +
      item.1.hyperlink.map(target => target.length().to_int64()).unwrap_or(0)
    ) +
    item.1.array
    .map(array => {
      array.cells.fold(init=0L, (units, cell) => {
        units + 16 + 2 * cell.display().length().to_int64()
      })
    })
    .unwrap_or(0)
  })
}

///|
fn random_array_arity(name : String) -> (Int32, Int32)? {
  match name {
    "RANDARRAY" => Some((0, 5))
    "RANDBETWEEN" => Some((2, 2))
    _ => None
  }
}

///|
fn random_formula(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let work = context.work
  guard work.random is Some(random) else {
    @failure.reject(
      "unsupported-formula",
      name + " requires platform entropy and cell calculation",
    )
  }
  if name == "RAND" {
    return Scalar(Number(random.double()))
  }
  let array = name == "RANDARRAY"
  let parameter = (index : Int32, fallback : Value) => {
    match args.get(index) {
      None | Some(Omitted) => fallback
      Some(expression) => expression.evaluate_value(context, depth + 1).cell()
    }
  }
  let lower = numeric_value(parameter(if array { 2 } else { 0 }, Number(0)))
  let upper = numeric_value(parameter(if array { 3 } else { 1 }, Number(1)))
  guard lower is Number(lower) else { return Scalar(lower) }
  guard upper is Number(upper) else { return Scalar(upper) }
  let rows = numeric_value(
    if array {
      parameter(0, Number(1))
    } else {
      Number(1)
    },
  )
  let columns = numeric_value(
    if array {
      parameter(1, Number(1))
    } else {
      Number(1)
    },
  )
  let whole = logical_value(
    if array {
      parameter(4, Boolean(false))
    } else {
      Boolean(true)
    },
  )
  guard rows is Number(rows) else { return Scalar(rows) }
  guard columns is Number(columns) else { return Scalar(columns) }
  guard whole is Boolean(whole) else { return Scalar(whole) }
  guard rows >= 1 &&
    rows <= WorksheetRows.to_double() &&
    columns >= 1 &&
    columns <= WorksheetColumns.to_double() else {
    return Scalar(Error("#VALUE!"))
  }
  let lower = if whole { lower.ceil() } else { lower }
  let upper = if whole { upper.floor() } else { upper }
  guard upper >= lower &&
    (!whole || (lower >= -9007199254740991.0 && upper <= 9007199254740991.0)) else {
    return Scalar(Error("#NUM!"))
  }
  let draw = () => {
    if lower == upper {
      Number(lower)
    } else if whole {
      let low = lower.to_int64()
      let width = upper.to_int64() - low + 1
      Number((low + random.int64(limit=width)).to_double())
    } else {
      let weight = random.double()
      finite_result(lower * (1 - weight) + upper * weight)
    }
  }
  if !array {
    return Scalar(draw())
  }
  FormulaArray::build(rows.to_int(), columns.to_int(), work, (_, _) => draw())
}
