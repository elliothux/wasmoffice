///|
fn FormulaParser::sheet_span(
  self : FormulaParser,
  first : String,
) -> Expression? raise @failure.Failure {
  if self.tokens.get(self.cursor) is Some(Operator(":")) &&
    self.tokens.get(self.cursor + 2) is Some(Operator("!")) {
    let last = match self.tokens[self.cursor + 1] {
      Word(name) | Quoted(name, true) => name
      _ =>
        @failure.reject("formula-syntax", "Expected a worksheet span endpoint")
    }
    self.cursor += 3
    return Some(SheetSpan(first, last, self.span_range()))
  }
  if self.tokens.get(self.cursor) is Some(Operator("!")) && !first.contains("[") {
    let endpoints = first.split(":").to_array()
    if endpoints.length() == 2 {
      self.cursor += 1
      return Some(
        SheetSpan(
          endpoints[0].to_owned(),
          endpoints[1].to_owned(),
          self.span_range(),
        ),
      )
    }
  }
  None
}

///|
fn FormulaParser::span_range(
  self : FormulaParser,
) -> Expression raise @failure.Failure {
  let reference = self.reference(None, self.reference_token())
  guard reference is Reference(_, _, _) else {
    @failure.reject("formula-syntax", "Worksheet spans require cell references")
  }
  reference
}

///|
fn sheet_span_references(
  first : String,
  last : String,
  reference : Expression,
  sheets : Array[Sheet],
  current : Int32,
) -> Array[Expression] raise @failure.Failure {
  let first = referenced_sheet(sheets, current, Some(first))
  let last = referenced_sheet(sheets, current, Some(last))
  let result = []
  guard reference is Reference(_, start, end) else { return result }
  for index in first.min(last)..<=first.max(last) {
    if !sheets[index].is_chart() {
      result.push(Reference(Some(sheets[index].name), start, end))
    }
  }
  result
}

///|
fn supports_sheet_span(name : String) -> Bool {
  [
    "SUM", "AVERAGE", "COUNT", "COUNTA", "MIN", "MAX", "PRODUCT", "SUMSQ", "DEVSQ",
    "VAR", "VAR.S", "VAR.P", "VARP", "STDEV", "STDEV.S", "STDEV.P", "STDEVP", "MEDIAN",
  ].contains(name)
}

///|
fn sheet_token(token : Token) -> String? {
  match token {
    Word(name) | Quoted(name, true) => Some(name)
    _ => None
  }
}

///|
fn span_tokens(tokens : Array[Token], bang : Int32) -> (Int32, String, String)? {
  if bang < 1 {
    return None
  }
  guard sheet_token(tokens[bang - 1]) is Some(last) else { return None }
  if bang >= 3 &&
    tokens[bang - 2] is Operator(":") &&
    sheet_token(tokens[bang - 3]) is Some(first) {
    return Some((bang - 3, first, last))
  }
  if last.contains("[") {
    return None
  }
  match last.split(":").to_array() {
    [first, last] => Some((bang - 1, first.to_owned(), last.to_owned()))
    _ => None
  }
}

///|
fn quote_sheet_token(name : String) -> String {
  "'" + name.replace_all(old="'", new="''") + "'"
}

///|
fn replace_span_endpoint(
  first : String,
  last : String,
  old : String,
  rename : String?,
  order : Array[String],
) -> String? {
  let old = old.to_lower()
  let a = first.to_lower() == old
  let b = last.to_lower() == old
  if !a && !b {
    return None
  }
  let replacement = if rename is Some(name) {
    name
  } else {
    if a && b {
      return Some("#REF!")
    }
    let other = (if a { last } else { first }).to_lower()
    guard order.search_by(name => name.to_lower() == old) is Some(start) &&
      order.search_by(name => name.to_lower() == other) is Some(end) else {
      return Some("#REF!")
    }
    order[start + (if start < end { 1 } else { -1 })]
  }
  let first = if a { replacement } else { first }
  let last = if b { replacement } else { last }
  Some(
    if first.to_lower() == last.to_lower() {
      quote_sheet_token(first)
    } else {
      quote_sheet_token(first + ":" + last)
    },
  )
}
