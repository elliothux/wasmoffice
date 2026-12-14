///|
fn numeric_formula(name : String) -> Bool {
  name
  is ("ABS"
  | "INT"
  | "MOD"
  | "ROUND"
  | "ROUNDUP"
  | "ROUNDDOWN"
  | "SQRT"
  | "POWER"
  | "PI"
  | "SIN"
  | "COS"
  | "TAN"
  | "ACOS"
  | "ASIN"
  | "ATAN"
  | "ATAN2"
  | "EXP"
  | "LN"
  | "LOG"
  | "LOG10"
  | "RADIANS"
  | "DEGREES"
  | "SINH"
  | "COSH"
  | "TANH"
  | "ACOSH"
  | "ASINH"
  | "ATANH"
  | "SIGN"
  | "CEILING.MATH"
  | "FLOOR.MATH"
  | "CEILING.PRECISE"
  | "FLOOR.PRECISE"
  | "CEILING"
  | "FLOOR"
  | "TRUNC"
  | "FACT"
  | "FACTDOUBLE"
  | "EVEN"
  | "ODD"
  | "COMBIN"
  | "COMBINA"
  | "MROUND"
  | "QUOTIENT"
  | "ISO.CEILING"
  | "PERMUT")
}

///|
fn numeric_array_function(
  name : String,
  args : Array[Expression],
  context : FormulaContext,
  depth : Int32,
) -> FormulaValue raise @failure.Failure {
  let arrays : Array[FormulaArray] = []
  let mut rows = 1
  let mut columns = 1
  let mut shaped = false
  for arg in args {
    let value = arg.evaluate_value(context, depth + 1)
    shaped = shaped || value is Matrix(_)
    let array = value.matrix()
    rows = rows.max(array.rows)
    columns = columns.max(array.columns)
    arrays.push(array)
  }
  let cell = (r : Int32, c : Int32) => {
    let numbers : Array[Double] = []
    for i, array in arrays {
      let value = array.broadcast(r, c)
      if value is Text(text) {
        context.work.spend(amount=text.length())
        if name is ("ROUND" | "ROUNDDOWN") && args[i] is Reference(_, _, _) {
          return Error("#VALUE!")
        }
      }
      match numeric_value(value) {
        Number(number) => numbers.push(number)
        error => return error
      }
    }
    numeric_calculation(name, numbers, context.work)
  }
  if shaped {
    FormulaArray::build(rows, columns, context.work, cell)
  } else {
    Scalar(cell(0, 0))
  }
}
