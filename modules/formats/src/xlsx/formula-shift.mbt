///|
fn stored_formula_names(formula : String) -> String raise @failure.Failure {
  let spans : Array[(Int32, Int32)] = []
  let tokens = formula_tokens(formula, spans~)
  if tokens.any(token => token is Operator("@" | "#")) ||
    tokens_have_lambda(tokens) {
    return parse_formula(formula).source()
  }
  let output = StringBuilder()
  let mut copied = 0
  for index in 0..<(tokens.length() - 1) {
    if tokens[index] is Word(name) &&
      formula_function_prefix(name.to_upper()) != "" &&
      tokens[index + 1] is Operator("(") {
      let (start, end) = spans[index]
      output.write_view(formula[copied:start])
      output.write_string(formula_function_prefix(name.to_upper()))
      output.write_view(formula[start:end])
      copied = end
    }
  }
  output.write_view(formula[copied:])
  output.to_string()
}

///|
fn tokens_have_lambda(tokens : Array[Token]) -> Bool {
  for index in 0..<(tokens.length() - 1) {
    if tokens[index] is Word(name) &&
      ["LAMBDA", "_XLFN.LAMBDA"].contains(name.to_upper()) &&
      tokens[index + 1] is Operator("(") {
      return true
    }
  }
  false
}

///|
fn lambda_parameter_source(name : String) -> String {
  if name.to_upper().has_prefix("_XLPM.") {
    name
  } else {
    "_xlpm." + name
  }
}

///|
fn formula_function_prefix(name : String) -> String {
  match name {
    "FILTER" | "SORT" => "_xlfn._xlws."
    "IFNA"
    | "FORMULATEXT"
    | "CONCAT"
    | "TEXTJOIN"
    | "DAYS"
    | "XLOOKUP"
    | "VAR.S"
    | "VAR.P"
    | "STDEV.S"
    | "STDEV.P"
    | "MODE.SNGL"
    | "MINIFS"
    | "MAXIFS"
    | "CEILING.MATH"
    | "FLOOR.MATH"
    | "CEILING.PRECISE"
    | "ISO.CEILING"
    | "FLOOR.PRECISE"
    | "ISOWEEKNUM"
    | "NETWORKDAYS.INTL"
    | "WORKDAY.INTL"
    | "COMBINA"
    | "XOR"
    | "SORTBY"
    | "UNIQUE"
    | "SEQUENCE"
    | "LET"
    | "LAMBDA"
    | "ISOMITTED"
    | "MAP"
    | "REDUCE"
    | "SCAN"
    | "MAKEARRAY"
    | "BYROW"
    | "BYCOL"
    | "IFS"
    | "SWITCH"
    | "NUMBERVALUE"
    | "ARABIC"
    | "HSTACK"
    | "VSTACK"
    | "TAKE"
    | "DROP"
    | "CHOOSEROWS"
    | "CHOOSECOLS"
    | "TOCOL"
    | "TOROW"
    | "WRAPROWS"
    | "WRAPCOLS"
    | "EXPAND"
    | "TEXTBEFORE"
    | "TEXTAFTER"
    | "TEXTSPLIT"
    | "MODE.MULT"
    | "RANK.EQ"
    | "RANK.AVG"
    | "PERCENTILE.INC"
    | "PERCENTILE.EXC"
    | "QUARTILE.INC"
    | "QUARTILE.EXC"
    | "COVARIANCE.P"
    | "COVARIANCE.S"
    | "FORECAST.LINEAR"
    | "AGGREGATE"
    | "RANDARRAY"
    | "ORG.OPENOFFICE.ERRORTYPE"
    | "XMATCH" => "_xlfn."
    _ => ""
  }
}

///|
fn FormulaAddress::shift(
  self : FormulaAddress,
  rows : Int32,
  columns : Int32,
) -> FormulaAddress raise @failure.Failure {
  let address = {
    row: self.address.row + (if self.fixed_row { 0 } else { rows }),
    column: self.address.column + (if self.fixed_column { 0 } else { columns }),
  }
  ignore(address.name())
  { ..self, address, }
}

///|
fn FormulaAddress::source(
  self : FormulaAddress,
) -> String raise @failure.Failure {
  let name = self.address.name()
  let letters = name[:name.length() - self.address.row.to_string().length()].to_owned()
  (if self.fixed_column { "$" } else { "" }) +
  letters +
  (if self.fixed_row { "$" } else { "" }) +
  self.address.row.to_string()
}

///|
fn Expression::source(
  self : Expression,
  rows~ : Int32 = 0,
  columns~ : Int32 = 0,
  depth~ : Int32 = 0,
  invalid_ref~ : Bool = false,
  bindings~ : Map[String, Bool] = Map([]),
) -> String raise @failure.Failure {
  guard depth <= 64 else {
    @failure.reject("limit-exceeded", "Formula expression depth exceeded")
  }
  fn child(expression : Expression) -> String raise @failure.Failure {
    expression.source(rows~, columns~, depth=depth + 1, invalid_ref~, bindings~)
  }
  match self {
    External(qualifier, reference) => {
      let source = child(reference)
      if source == "#REF!" {
        source
      } else {
        qualifier.source() + source
      }
    }
    SheetSpan(first, last, reference) => {
      let source = child(reference)
      if source == "#REF!" {
        source
      } else {
        "'" +
        first.replace_all(old="'", new="''") +
        ":" +
        last.replace_all(old="'", new="''") +
        "'!" +
        source
      }
    }
    Omitted => ""
    ArrayLiteral(rows) =>
      "{" +
      rows
      .map(row => {
        row.map(value => Expression::Constant(value).source()).join(",")
      })
      .join(";") +
      "}"
    Structured(name, selector) => name.unwrap_or("") + selector
    Named(None, name) if bindings.get(lexical_name(name)) == Some(true) =>
      lambda_parameter_source(name)
    Named(sheet, name) =>
      sheet
      .map(sheet => "'" + sheet.replace_all(old="'", new="''") + "'!")
      .unwrap_or("") +
      name
    Constant(Text(value)) =>
      "\"" + value.replace_all(old="\"", new="\"\"") + "\""
    Constant(value) => value.display()
    Reference(sheet, first, last) =>
      try {
        let prefix = sheet
          .map(name => "'" + name.replace_all(old="'", new="''") + "'!")
          .unwrap_or("")
        let a = first.shift(rows, columns)
        if last is Some(last) {
          let b = last.shift(rows, columns)
          let range = a.range(b)
          if a.fixed_row &&
            b.fixed_row &&
            range.top == 1 &&
            range.bottom == WorksheetRows {
            return prefix +
              (if a.fixed_column { "$" } else { "" }) +
              print_column(a.address.column) +
              ":" +
              (if b.fixed_column { "$" } else { "" }) +
              print_column(b.address.column)
          }
          if a.fixed_column &&
            b.fixed_column &&
            range.left == 1 &&
            range.right == WorksheetColumns {
            return prefix +
              (if a.fixed_row { "$" } else { "" }) +
              a.address.row.to_string() +
              ":" +
              (if b.fixed_row { "$" } else { "" }) +
              b.address.row.to_string()
          }
        }
        prefix +
        a.source() +
        last.map(last => ":" + last.shift(rows, columns).source()).unwrap_or("")
      } catch {
        @failure.Failure(code~, ..) if invalid_ref && code == "invalid-address" =>
          "#REF!"
        error => raise error
      }
    Unary("%", value) => "(" + child(value) + ")%"
    Unary("#", value) => {
      let source = child(value)
      if source == "#REF!" {
        source
      } else {
        "_xlfn.ANCHORARRAY(" + source + ")"
      }
    }
    Unary("@", value) => "_xlfn.SINGLE(" + child(value) + ")"
    Unary(operator, value) => operator + "(" + child(value) + ")"
    Binary(operator, left, right) =>
      "(" + child(left) + operator + child(right) + ")"
    Function("LAMBDA" | "LET" as name, args) => {
      let scoped = bindings.copy()
      let lambda = name == "LAMBDA"
      let written = []
      for index, arg in args {
        let parameter = index < args.length() - 1 && (lambda || index % 2 == 0)
        if parameter && arg is Named(None, name) {
          if lambda {
            scoped[lexical_name(name)] = true
          }
          written.push(
            if lambda {
              lambda_parameter_source(name)
            } else {
              name
            },
          )
        } else {
          written.push(
            arg.source(
              rows~,
              columns~,
              depth=depth + 1,
              invalid_ref~,
              bindings=scoped,
            ),
          )
          if !lambda && index % 2 == 1 && args[index - 1] is Named(None, name) {
            scoped[lexical_name(name)] = false
          }
        }
      }
      formula_function_prefix(name) + name + "(" + written.join(",") + ")"
    }
    Function(name, args) =>
      (if bindings.get(lexical_name(name)) == Some(true) {
        lambda_parameter_source(name)
      } else {
        formula_function_prefix(name) + name
      }) +
      "(" +
      args.map(child).join(",") +
      ")"
    Invocation(callee, args) =>
      child(callee) + "(" + args.map(child).join(",") + ")"
  }
}
