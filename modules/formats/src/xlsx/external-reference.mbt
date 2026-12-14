///|
#derive(Eq)
priv struct ExternalQualifier {
  book : String
  path : String
  sheet : String?
}

///|
fn FormulaParser::external_reference(
  self : FormulaParser,
  qualifier : String,
) -> Expression? raise @failure.Failure {
  guard qualifier.find("[") is Some(start) &&
    qualifier.rev_find("]") is Some(end) &&
    start + 1 < end else {
    return None
  }
  let next = self.tokens.get(self.cursor)
  let sheet = qualifier[end + 1:].to_owned()
  let book = qualifier[start + 1:end].to_owned()
  let path = qualifier[:start].to_owned()
  if !sheet.is_empty() && self.accept("!") {
    return Some(
      External(
        { book, path, sheet: Some(sheet), },
        self.reference(None, self.reference_token()),
      ),
    )
  }
  if next is Some(Word(sheet)) &&
    self.tokens.get(self.cursor + 1) is Some(Operator("!")) {
    self.cursor += 2
    return Some(
      External(
        { book, path, sheet: Some(sheet), },
        self.reference(None, self.reference_token()),
      ),
    )
  }
  if self.accept("!") {
    return Some(
      External(
        { book, path, sheet: None, },
        self.reference(None, self.reference_token()),
      ),
    )
  }
  None
}

///|
fn ExternalQualifier::source(self : ExternalQualifier) -> String {
  quote_sheet_token(
    self.path + "[" + self.book + "]" + self.sheet.unwrap_or(""),
  ) +
  "!"
}

///|
fn external_leaf(path : String) -> String {
  let parts = path.replace_all(old="\\", new="/").split("/").to_array()
  parts.last().map(part => part.to_owned()).unwrap_or("")
}

///|
fn ExternalQualifier::key(
  self : ExternalQualifier,
  links : Array[ExternalLink],
) -> String {
  if !self.book.is_empty() && self.book.iter().all(c => c >= '0' && c <= '9') {
    let index = @string.parse_int(self.book) catch { _ => return self.book }
    if links.get(index - 1) is Some(link) && !link.name.is_empty() {
      return link.name.to_lower()
    }
  }
  self.book.to_lower()
}
