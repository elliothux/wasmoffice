///|
fn FormulaParser::arguments(
  self : FormulaParser,
  depth : Int32,
) -> Array[Expression] raise @failure.Failure {
  let args = []
  if self.accept(")") {
    return args
  }
  for ;; {
    guard args.length() < 255 else {
      @failure.reject("limit-exceeded", "Function argument budget exceeded")
    }
    args.push(
      if self.tokens[self.cursor] is Operator(",") ||
        self.tokens[self.cursor] is Operator(")") {
        Omitted
      } else {
        self.expression(1, depth + 1)
      },
    )
    if self.accept(")") {
      return args
    }
    guard self.accept(",") else {
      @failure.reject("formula-syntax", "Expected argument separator")
    }
  }
}

///|
fn spill_expression(value : Expression) -> Expression raise @failure.Failure {
  guard value is Reference(_, _, None) else {
    @failure.reject("formula-syntax", "Spill reference requires a cell address")
  }
  Unary("#", value)
}

///|
fn FormulaParser::array_literal(
  self : FormulaParser,
) -> Expression raise @failure.Failure {
  let rows : Array[Array[Value]] = []
  let mut row = []
  for ;; {
    let sign = if self.accept("-") {
      -1.0
    } else if self.accept("+") {
      1.0
    } else {
      0.0
    }
    let value : Value = match self.take() {
      Numeric(value, _) => Number(if sign == 0 { value } else { sign * value })
      Quoted(value, false) if sign == 0 => Text(value)
      ErrorLiteral(value) if sign == 0 => Error(value)
      Word(value) if sign == 0 && value.to_upper() == "TRUE" => Boolean(true)
      Word(value) if sign == 0 && value.to_upper() == "FALSE" => Boolean(false)
      _ => @failure.reject("formula-syntax", "Expected an array constant")
    }
    row.push(value)
    if self.accept(",") {
      continue
    }
    guard rows.is_empty() || rows[0].length() == row.length() else {
      @failure.reject("formula-syntax", "Array constants must be rectangular")
    }
    rows.push(row)
    if self.accept("}") {
      return ArrayLiteral(rows)
    }
    guard self.accept(";") else {
      @failure.reject("formula-syntax", "Expected an array row separator")
    }
    row = []
  }
}
