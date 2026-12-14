///|
fn PageNumbering::conditional_text(
  self : PageNumbering,
  code : String,
  page : Int32,
  total : Int32,
  depth : Int32,
) -> String raise @failure.Failure {
  guard depth < 16 && code.length() <= 4096 else {
    @failure.reject("limit-exceeded", "Conditional page field exceeds bounds")
  }
  let expression = @json.parse(code[3:]) catch {
    _ => @failure.reject("unsupported-layout", "Invalid conditional page field")
  }
  guard expression is [String(op), left, right, yes, no] else {
    @failure.reject("unsupported-layout", "Invalid conditional page field")
  }
  fn value(operand : Json) -> String raise @failure.Failure {
    match operand {
      String(text) => text
      ["field", String(field)] if field.has_prefix("IF:") =>
        self.conditional_text(field, page, total, depth + 1)
      ["field", String(field)] => self.field_text(field, page, total)
      _ =>
        @failure.reject(
          "unsupported-layout", "Invalid conditional field operand",
        )
    }
  }
  let left = value(left)
  let right = value(right)
  let a = Some(@string.parse_int64(left[:])) catch { _ => None }
  let b = Some(@string.parse_int64(right[:])) catch { _ => None }
  let order = match (a, b) {
    (Some(a), Some(b)) => a.compare(b)
    _ => left.compare(right)
  }
  let matches = match op {
    "=" => order == 0
    "<>" => order != 0
    "<" => order < 0
    "<=" => order <= 0
    ">" => order > 0
    ">=" => order >= 0
    _ =>
      @failure.reject(
        "unsupported-layout", "Invalid conditional field comparison",
      )
  }
  value(if matches { yes } else { no })
}
