///|
fn is_page_value_field(code : String) -> Bool {
  code == "PAGE" ||
  code == "NUMPAGES" ||
  code.has_prefix("PAGE:") ||
  code.has_prefix("NUMPAGES:") ||
  code.has_prefix("IF:")
}

///|
fn conditional_field_tokens(source : String) -> Array[String]? {
  let tokens = []
  let buffer = StringBuilder()
  let mut quoted = false
  let mut token_started = false
  for character in source {
    if character == '"' {
      quoted = !quoted
      token_started = true
    } else if [' ', '\t', '\n', '\r'].contains(character) && !quoted {
      if token_started {
        tokens.push(buffer.to_string())
        buffer.reset()
        token_started = false
      }
    } else {
      buffer.write_char(character)
      token_started = true
    }
  }
  guard !quoted else { return None }
  if token_started {
    tokens.push(buffer.to_string())
  }
  Some(tokens)
}

///|
fn conditional_field_code(
  expression : String,
  values : Array[String],
) -> String? {
  guard conditional_field_tokens(expression)
    is Some([command, left, op, right, yes, no]) &&
    command.to_upper() == "IF" &&
    ["=", "<>", "<", "<=", ">", ">="].contains(op) else {
    return None
  }
  let parameters : Array[Json] = []
  for token in [left, right, yes, no] {
    if token is ['\u0001', .. index, '\u0001'] {
      let index = @string.parse_int(index) catch { _ => return None }
      guard values.get(index) is Some(code) else { return None }
      parameters.push(Json([Json("field"), Json(code)]))
    } else {
      guard !token.contains("\u0001") else { return None }
      parameters.push(Json(token))
    }
  }
  let code = "IF:" + Json([Json(op), ..parameters]).stringify()
  if code.length() <= 4096 {
    Some(code)
  } else {
    None
  }
}
