///|
const MaxExprDepth : Int32 = 16

///|
fn code_at(text : String, index : Int32) -> Int32 {
  text[index].to_int()
}

///|
fn is_ascii_space(code : Int32) -> Bool {
  code == 32 || code == 9 || code == 10 || code == 13
}

///|
fn is_ascii_alpha(code : Int32) -> Bool {
  (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95
}

///|
fn is_ascii_digit(code : Int32) -> Bool {
  code >= 48 && code <= 57
}

///|
fn is_ascii_ident_char(code : Int32) -> Bool {
  is_ascii_alpha(code) || is_ascii_digit(code)
}

///|
fn is_valid_ident(segment : String, allow_dash~ : Bool = false) -> Bool {
  let len = segment.length()
  if len == 0 || !is_ascii_alpha(code_at(segment, 0)) {
    return false
  }
  for i = 1; i < len; i = i + 1 {
    let ch = code_at(segment, i)
    if !is_ascii_ident_char(ch) && !(allow_dash && ch == 45) {
      return false
    }
  }
  true
}

///|
fn utf16_step(text : String, index : Int32) -> Int32 {
  let len = text.length()
  if index + 1 < len {
    let hi = code_at(text, index)
    let lo = code_at(text, index + 1)
    if hi >= 0xd800 && hi <= 0xdbff && lo >= 0xdc00 && lo <= 0xdfff {
      return 2
    }
  }
  1
}

///|
fn parse_quoted_string(
  text : String,
  start : Int32,
  span : TemplateSpan,
) -> (String, Int32) raise @failure.Failure {
  let len = text.length()
  let quote = code_at(text, start)
  let buf = StringBuilder()
  let mut i = start + 1
  while i < len {
    let ch = code_at(text, i)
    if ch == 92 {
      guard i + 1 < len else {
        reject_at(
          "invalid-expression", "expression", "Unterminated escape", span,
        )
      }
      match code_at(text, i + 1) {
        34 => buf.write_char('"')
        39 => buf.write_char('\'')
        92 => buf.write_char('\\')
        110 => buf.write_char('\n')
        114 => buf.write_char('\r')
        116 => buf.write_char('\t')
        _ => reject_at("invalid-expression", "expression", "Bad escape", span)
      }
      i += 2
    } else if ch == quote {
      return (buf.to_string(), i + 1)
    } else {
      let step = utf16_step(text, i)
      buf.write_stringview(text[i:i + step])
      i += step
    }
  }
  reject_at("invalid-expression", "expression", "Unterminated string", span)
}

///|
fn parse_path(
  raw : String,
  span : TemplateSpan,
) -> Array[String] raise @failure.Failure {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    reject_at("invalid-path", "", "Empty template path", span)
  }
  if trimmed == "." || trimmed == "this" {
    return []
  }
  if trimmed.contains("[") || trimmed.contains("]") {
    reject_at(
      "forbidden-expression", trimmed, "Dynamic indexing forbidden", span,
    )
  }
  if trimmed.contains("(") || trimmed.contains(")") {
    reject_at("forbidden-expression", trimmed, "Function calls forbidden", span)
  }
  if trimmed.contains("=") {
    reject_at("forbidden-expression", trimmed, "Assignment forbidden", span)
  }
  let parts = split_dotted(trimmed)
  let result : Array[String] = []
  for idx = 0; idx < parts.length(); idx = idx + 1 {
    let seg = parts[idx]
    guard !seg.is_empty() else {
      reject_at("invalid-path", trimmed, "Empty path segment", span)
    }
    guard !is_forbidden_segment(seg) else {
      reject_at("forbidden-path", trimmed, "Forbidden segment '\{seg}'", span)
    }
    guard is_valid_ident(seg) else {
      reject_at("invalid-path", trimmed, "Invalid identifier '\{seg}'", span)
    }
    if idx == 0 && seg == "this" && parts.length() > 1 {
      continue
    }
    result.push(seg)
  }
  result
}

///|
fn validate_image_name(
  raw : String,
  span : TemplateSpan,
) -> String raise @failure.Failure {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() && trimmed != "." && trimmed != "this" else {
    reject_at("invalid-path", trimmed, "Missing image name", span)
  }
  if trimmed.contains("[") ||
    trimmed.contains("]") ||
    trimmed.contains("(") ||
    trimmed.contains(")") ||
    trimmed.contains("/") ||
    trimmed.contains("\\") {
    reject_at("forbidden-path", trimmed, "Invalid image reference", span)
  }
  for seg in split_dotted(trimmed) {
    guard !seg.is_empty() else {
      reject_at("invalid-path", trimmed, "Empty image segment", span)
    }
    guard !is_forbidden_segment(seg) else {
      reject_at("forbidden-path", trimmed, "Forbidden segment '\{seg}'", span)
    }
    guard is_valid_ident(seg, allow_dash=true) else {
      reject_at("invalid-path", trimmed, "Invalid image segment '\{seg}'", span)
    }
  }
  trimmed
}

///|
fn parse_format_spec(
  raw : String,
  span : TemplateSpan,
) -> TemplateFormatSpec raise @failure.Failure {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    reject_at("invalid-format", "format", "Empty formatter", span)
  }
  let mut colon : Int32 = -1
  for i = 0; i < trimmed.length(); i = i + 1 {
    if code_at(trimmed, i) == 58 {
      colon = i
      break
    }
  }
  let name = if colon < 0 {
    trimmed
  } else {
    trimmed[0:colon].trim().to_owned()
  }
  guard is_allowed_formatter(name) else {
    reject_at("invalid-format", name, "Unsupported formatter '\{name}'", span)
  }
  if colon < 0 {
    return { name, arg: None, }
  }
  let arg_raw = trimmed[colon + 1:].trim().to_owned()
  guard !arg_raw.is_empty() else {
    reject_at("invalid-format", name, "Missing formatter argument", span)
  }
  let first = code_at(arg_raw, 0)
  guard first == 34 || first == 39 else {
    reject_at("invalid-format", name, "Formatter arg must be quoted", span)
  }
  let (arg_val, next_pos) = parse_quoted_string(arg_raw, 0, span)
  guard next_pos == arg_raw.length() else {
    reject_at("invalid-format", name, "Trailing chars in formatter arg", span)
  }
  { name, arg: Some(arg_val), }
}

///|
fn split_pipe(
  raw : String,
  span : TemplateSpan,
) -> (String, String?) raise @failure.Failure {
  let len = raw.length()
  let mut quote : Int32 = 0
  let mut pipe_idx : Int32 = -1
  let mut i = 0
  while i < len {
    let ch = code_at(raw, i)
    if quote != 0 {
      if ch == 92 && i + 1 < len {
        i += 2
        continue
      }
      if ch == quote {
        quote = 0
      }
    } else if ch == 34 || ch == 39 {
      quote = ch
    } else if ch == 124 {
      guard pipe_idx < 0 else {
        reject_at(
          "invalid-template", "format", "Multiple pipes unsupported", span,
        )
      }
      pipe_idx = i
    }
    i += 1
  }
  if pipe_idx < 0 {
    (raw, None)
  } else {
    (raw[0:pipe_idx].to_owned(), Some(raw[pipe_idx + 1:].to_owned()))
  }
}

///|
priv enum ExprToken {
  Ident(String)
  Dot
  Str(String)
  Num(Double)
  And
  Or
  Not
  Cmp(TemplateCompareOp)
  LParen
  RParen
  Eof
}

///|
fn scan_number_token(
  raw : String,
  start : Int32,
  span : TemplateSpan,
) -> (Double, Int32) raise @failure.Failure {
  let len = raw.length()
  let mut i = start
  if code_at(raw, i) == 45 {
    i += 1
  }
  while i < len && is_ascii_digit(code_at(raw, i)) {
    i += 1
  }
  if i < len && code_at(raw, i) == 46 {
    guard i + 1 < len && is_ascii_digit(code_at(raw, i + 1)) else {
      reject_at("invalid-expression", raw, "Invalid fractional literal", span)
    }
    i += 1
    while i < len && is_ascii_digit(code_at(raw, i)) {
      i += 1
    }
  }
  if i < len && (code_at(raw, i) == 101 || code_at(raw, i) == 69) {
    i += 1
    if i < len && (code_at(raw, i) == 43 || code_at(raw, i) == 45) {
      i += 1
    }
    guard i < len && is_ascii_digit(code_at(raw, i)) else {
      reject_at("invalid-expression", raw, "Invalid exponent literal", span)
    }
    while i < len && is_ascii_digit(code_at(raw, i)) {
      i += 1
    }
  }
  let num_str = raw[start:i].to_owned()
  let value = @string.parse_double(num_str) catch {
    _ => reject_at("invalid-expression", num_str, "Invalid number", span)
  }
  guard !value.is_nan() && !value.is_inf() else {
    reject_at("invalid-expression", num_str, "Non-finite number", span)
  }
  (value, i)
}

///|
fn tokenize_expr(
  raw : String,
  span : TemplateSpan,
) -> Array[ExprToken] raise @failure.Failure {
  let tokens : Array[ExprToken] = []
  let len = raw.length()
  let mut i = 0
  while i < len {
    let ch = code_at(raw, i)
    let next = if i + 1 < len { code_at(raw, i + 1) } else { 0 }
    if is_ascii_space(ch) {
      i += 1
    } else if ch == 34 || ch == 39 {
      let (text, end_pos) = parse_quoted_string(raw, i, span)
      tokens.push(Str(text))
      i = end_pos
    } else if ch == 46 {
      guard !is_ascii_digit(next) else {
        reject_at("invalid-expression", raw, "Leading '.' in number", span)
      }
      tokens.push(Dot)
      i += 1
    } else if ch == 40 {
      tokens.push(LParen)
      i += 1
    } else if ch == 41 {
      tokens.push(RParen)
      i += 1
    } else if ch == 91 || ch == 93 {
      reject_at("forbidden-expression", raw, "Dynamic indexing forbidden", span)
    } else if ch == 38 && next == 38 {
      tokens.push(And)
      i += 2
    } else if ch == 124 && next == 124 {
      tokens.push(Or)
      i += 2
    } else if ch == 33 {
      if next == 61 {
        tokens.push(Cmp(Ne))
        i += 2
      } else {
        tokens.push(Not)
        i += 1
      }
    } else if ch == 61 && next == 61 {
      tokens.push(Cmp(Eq))
      i += 2
    } else if ch == 61 {
      reject_at("forbidden-expression", raw, "Assignment '=' forbidden", span)
    } else if ch == 60 {
      if next == 61 {
        tokens.push(Cmp(Le))
        i += 2
      } else {
        tokens.push(Cmp(Lt))
        i += 1
      }
    } else if ch == 62 {
      if next == 61 {
        tokens.push(Cmp(Ge))
        i += 2
      } else {
        tokens.push(Cmp(Gt))
        i += 1
      }
    } else if is_ascii_digit(ch) || (ch == 45 && is_ascii_digit(next)) {
      let (value, end_pos) = scan_number_token(raw, i, span)
      tokens.push(Num(value))
      i = end_pos
    } else if is_ascii_alpha(ch) {
      let start = i
      i += 1
      while i < len && is_ascii_ident_char(code_at(raw, i)) {
        i += 1
      }
      let word = raw[start:i].to_owned()
      guard word != "NaN" && word != "Infinity" else {
        reject_at("invalid-expression", word, "Non-finite number", span)
      }
      tokens.push(Ident(word))
    } else if ch == 43 && next == 61 {
      reject_at("forbidden-expression", raw, "Assignment '+=' forbidden", span)
    } else {
      let bad = raw[i:i + utf16_step(raw, i)].to_owned()
      reject_at("invalid-expression", raw, "Unsupported token '\{bad}'", span)
    }
  }
  tokens.push(Eof)
  tokens
}

///|
priv struct ExprParser {
  tokens : Array[ExprToken]
  mut pos : Int32
  raw : String
  span : TemplateSpan
}

///|
fn ExprParser::peek(self : ExprParser) -> ExprToken {
  self.tokens[self.pos]
}

///|
fn ExprParser::advance(self : ExprParser) -> ExprToken {
  let tok = self.tokens[self.pos]
  if self.pos + 1 < self.tokens.length() {
    self.pos += 1
  }
  tok
}

///|
fn ExprParser::parse_or(
  self : ExprParser,
  depth : Int32,
) -> TemplateExpr raise @failure.Failure {
  let mut left = self.parse_and(depth)
  while self.peek() is Or {
    ignore(self.advance())
    left = Or(left, self.parse_and(depth))
  }
  left
}

///|
fn ExprParser::parse_and(
  self : ExprParser,
  depth : Int32,
) -> TemplateExpr raise @failure.Failure {
  let mut left = self.parse_unary(depth)
  while self.peek() is And {
    ignore(self.advance())
    left = And(left, self.parse_unary(depth))
  }
  left
}

///|
fn ExprParser::parse_unary(
  self : ExprParser,
  depth : Int32,
) -> TemplateExpr raise @failure.Failure {
  guard depth <= MaxExprDepth else {
    reject_at(
      "limit-exceeded",
      self.raw,
      "Expression depth exceeded",
      self.span,
    )
  }
  if self.peek() is Not {
    ignore(self.advance())
    return Not(self.parse_unary(depth + 1))
  }
  let left = self.parse_primary(depth)
  match self.peek() {
    Cmp(op) => {
      ignore(self.advance())
      Compare(op, left, self.parse_literal())
    }
    LParen =>
      reject_at(
        "forbidden-expression",
        self.raw,
        "Function calls forbidden",
        self.span,
      )
    _ => left
  }
}

///|
fn ExprParser::parse_literal(
  self : ExprParser,
) -> TemplateLiteral raise @failure.Failure {
  match self.advance() {
    Str(s) => LitString(s)
    Num(n) => LitNumber(n)
    Ident("true") => LitBool(true)
    Ident("false") => LitBool(false)
    Ident("null") => LitNull
    _ =>
      reject_at(
        "invalid-expression",
        self.raw,
        "Expected literal on RHS",
        self.span,
      )
  }
}

///|
fn ExprParser::parse_primary(
  self : ExprParser,
  depth : Int32,
) -> TemplateExpr raise @failure.Failure {
  match self.peek() {
    LParen => {
      guard depth + 1 <= MaxExprDepth else {
        reject_at(
          "limit-exceeded",
          self.raw,
          "Expression depth exceeded",
          self.span,
        )
      }
      ignore(self.advance())
      let inner = self.parse_or(depth + 1)
      guard self.peek() is RParen else {
        reject_at(
          "invalid-expression",
          self.raw,
          "Missing closing ')'",
          self.span,
        )
      }
      ignore(self.advance())
      inner
    }
    Str(s) => {
      ignore(self.advance())
      Literal(LitString(s))
    }
    Num(n) => {
      ignore(self.advance())
      Literal(LitNumber(n))
    }
    Dot => {
      ignore(self.advance())
      guard !(self.peek() is Ident(_)) else {
        reject_at("invalid-path", self.raw, "Unexpected leading '.'", self.span)
      }
      Path([])
    }
    Ident("true") => {
      ignore(self.advance())
      Literal(LitBool(true))
    }
    Ident("false") => {
      ignore(self.advance())
      Literal(LitBool(false))
    }
    Ident("null") => {
      ignore(self.advance())
      Literal(LitNull)
    }
    Ident(first) => {
      ignore(self.advance())
      guard !is_forbidden_segment(first) else {
        reject_at(
          "forbidden-path",
          first,
          "Forbidden segment '\{first}'",
          self.span,
        )
      }
      let segments : Array[String] = []
      if first != "this" {
        segments.push(first)
      }
      while self.peek() is Dot {
        ignore(self.advance())
        match self.advance() {
          Ident(next) => {
            guard !is_forbidden_segment(next) else {
              reject_at(
                "forbidden-path",
                next,
                "Forbidden segment '\{next}'",
                self.span,
              )
            }
            segments.push(next)
          }
          _ =>
            reject_at(
              "invalid-path",
              self.raw,
              "Expected ident after '.'",
              self.span,
            )
        }
      }
      if self.peek() is LParen {
        reject_at(
          "forbidden-expression",
          self.raw,
          "Function calls forbidden",
          self.span,
        )
      }
      Path(segments)
    }
    _ =>
      reject_at("invalid-expression", self.raw, "Unexpected token", self.span)
  }
}

///|
pub fn parse_expr(
  raw : String,
  span : TemplateSpan,
) -> TemplateExpr raise @failure.Failure {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    reject_at("invalid-expression", "expression", "Empty expression", span)
  }
  let parser : ExprParser = {
    tokens: tokenize_expr(trimmed, span),
    pos: 0,
    raw: trimmed,
    span,
  }
  let expr = parser.parse_or(0)
  guard parser.peek() is Eof else {
    reject_at("invalid-expression", trimmed, "Trailing token in expr", span)
  }
  expr
}

///|
fn directive_matches(raw : String, prefix : String) -> Bool {
  let plen = prefix.length()
  raw.has_prefix(prefix) &&
  (raw.length() == plen || is_ascii_space(code_at(raw, plen)))
}

///|
fn parse_tag(
  raw : String,
  span : TemplateSpan,
) -> TemplateToken raise @failure.Failure {
  guard !raw.is_empty() else {
    reject_at("invalid-template", "template", "Empty template tag", span)
  }
  if raw == "else" {
    return Else(span)
  }
  if raw == "/if" {
    return IfClose(span)
  }
  if raw == "/each" {
    return EachClose(span)
  }
  if directive_matches(raw, "#if") {
    let expr_raw = raw[3:].trim().to_owned()
    guard !expr_raw.is_empty() else {
      reject_at("invalid-template", "#if", "Missing condition in #if", span)
    }
    return IfOpen(parse_expr(expr_raw, span), span)
  }
  if directive_matches(raw, "#each") {
    let path_raw = raw[5:].trim().to_owned()
    guard !path_raw.is_empty() else {
      reject_at("invalid-template", "#each", "Missing path in #each", span)
    }
    return EachOpen(parse_path(path_raw, span), span)
  }
  if directive_matches(raw, "@image") {
    return Image(validate_image_name(raw[6:].trim().to_owned(), span), span)
  }
  let head = code_at(raw, 0)
  if head == 35 || head == 47 || head == 64 {
    reject_at("invalid-template", raw, "Unknown directive '\{raw}'", span)
  }
  let (path_raw, fmt_raw) = split_pipe(raw, span)
  let path = parse_path(path_raw, span)
  let fmt = fmt_raw.map(s => parse_format_spec(s, span))
  Value(path, fmt, span)
}

///|
fn find_tag_close(
  source : String,
  tag_start : Int32,
) -> Int32 raise @failure.Failure {
  let len = source.length()
  let mut j = tag_start + 2
  let mut quote : Int32 = 0
  while j < len {
    let tc = code_at(source, j)
    if quote != 0 {
      if tc == 92 && j + 1 < len {
        j += 2
        continue
      }
      if tc == quote {
        quote = 0
      }
      j += 1
    } else if tc == 34 || tc == 39 {
      quote = tc
      j += 1
    } else if tc == 123 && j + 1 < len && code_at(source, j + 1) == 123 {
      reject_at("invalid-template", "template", "Nested '{{' in tag", {
        startUtf16: j,
        endUtf16: j + 2,
      })
    } else if tc == 125 && j + 1 < len && code_at(source, j + 1) == 125 {
      return j
    } else {
      j += utf16_step(source, j)
    }
  }
  reject_at("invalid-template", "template", "Unclosed template tag", {
    startUtf16: tag_start,
    endUtf16: len,
  })
}

///|
pub fn has_template_syntax(source : String) -> Bool {
  source.contains("{{") || source.contains("\\}}")
}

///|
pub fn parse_tokens(
  source : String,
  limits~ : TemplateLimits = TemplateLimits::default(),
) -> Array[TemplateToken] raise @failure.Failure {
  limits.validate()
  let len = source.length()
  if !has_template_syntax(source) {
    return [Text(source, { startUtf16: 0, endUtf16: len, })]
  }
  let tokens : Array[TemplateToken] = []
  let mut buf = StringBuilder()
  let mut text_start : Int32 = 0
  let mut has_buf = false
  let mut i = 0
  while i < len {
    let ch = code_at(source, i)
    if ch == 92 && i + 2 < len {
      let c1 = code_at(source, i + 1)
      let c2 = code_at(source, i + 2)
      if (c1 == 123 && c2 == 123) || (c1 == 125 && c2 == 125) {
        if !has_buf {
          text_start = i
          has_buf = true
        }
        buf.write_string(if c1 == 123 { "{{" } else { "}}" })
        i += 3
        continue
      }
    }
    if ch == 123 && i + 1 < len && code_at(source, i + 1) == 123 {
      if has_buf {
        tokens.push(
          Text(buf.to_string(), { startUtf16: text_start, endUtf16: i, }),
        )
        buf = StringBuilder()
        has_buf = false
      }
      let close = find_tag_close(source, i)
      let span : TemplateSpan = { startUtf16: i, endUtf16: close + 2, }
      tokens.push(parse_tag(source[i + 2:close].trim().to_owned(), span))
      i = close + 2
      text_start = i
      continue
    }
    if !has_buf {
      text_start = i
      has_buf = true
    }
    let step = utf16_step(source, i)
    buf.write_stringview(source[i:i + step])
    i += step
  }
  if has_buf {
    tokens.push(
      Text(buf.to_string(), { startUtf16: text_start, endUtf16: len, }),
    )
  }
  tokens
}

///|
priv enum OpenFrame {
  OpenIf(
    TemplateExpr,
    Array[TemplateNode],
    Array[TemplateNode],
    Bool,
    TemplateSpan,
  )
  OpenEach(Array[String], Array[TemplateNode], TemplateSpan)
}

///|
fn push_template_node(
  stack : Array[OpenFrame],
  root : Array[TemplateNode],
  node : TemplateNode,
) -> Unit {
  if stack.is_empty() {
    root.push(node)
    return
  }
  match stack[stack.length() - 1] {
    OpenIf(_, then_nodes, else_nodes, in_else, _) =>
      if in_else {
        else_nodes.push(node)
      } else {
        then_nodes.push(node)
      }
    OpenEach(_, body_nodes, _) => body_nodes.push(node)
  }
}

///|
pub fn parse_template(
  source : String,
  limits~ : TemplateLimits = TemplateLimits::default(),
) -> Array[TemplateNode] raise @failure.Failure {
  limits.validate()
  let root : Array[TemplateNode] = []
  let stack : Array[OpenFrame] = []
  for token in parse_tokens(source, limits~) {
    match token {
      Text(text, _) => push_template_node(stack, root, LiteralText(text))
      Value(path, fmt, span) =>
        push_template_node(stack, root, Interp(path, fmt, span))
      Image(name, span) => push_template_node(stack, root, ImageRef(name, span))
      IfOpen(expr, span) => {
        guard stack.length() + 1 <= limits.maxDepth else {
          reject_at(
            "limit-exceeded",
            "template",
            "Max depth \{limits.maxDepth} exceeded",
            span,
          )
        }
        stack.push(OpenIf(expr, [], [], false, span))
      }
      Else(span) => {
        guard !stack.is_empty() else {
          reject_at("invalid-template", "else", "Unexpected {{else}}", span)
        }
        let top = stack.length() - 1
        match stack[top] {
          OpenIf(expr, then_nodes, else_nodes, in_else, open_span) => {
            guard !in_else else {
              reject_at("invalid-template", "else", "Duplicate {{else}}", span)
            }
            stack[top] = OpenIf(expr, then_nodes, else_nodes, true, open_span)
          }
          OpenEach(_, _, _) =>
            reject_at("invalid-template", "else", "{{else}} inside #each", span)
        }
      }
      IfClose(span) =>
        match stack.pop() {
          Some(OpenIf(expr, then_nodes, else_nodes, _, open_span)) =>
            push_template_node(
              stack,
              root,
              If(expr, then_nodes, else_nodes, open_span),
            )
          _ => reject_at("invalid-template", "/if", "Unmatched {{/if}}", span)
        }
      EachOpen(path, span) => {
        guard stack.length() + 1 <= limits.maxDepth else {
          reject_at(
            "limit-exceeded",
            "template",
            "Max depth \{limits.maxDepth} exceeded",
            span,
          )
        }
        stack.push(OpenEach(path, [], span))
      }
      EachClose(span) =>
        match stack.pop() {
          Some(OpenEach(path, body, open_span)) =>
            push_template_node(stack, root, Each(path, body, open_span))
          _ =>
            reject_at("invalid-template", "/each", "Unmatched {{/each}}", span)
        }
    }
  }
  match stack.pop() {
    Some(OpenIf(_, _, _, _, open_span)) =>
      reject_at("invalid-template", "#if", "Unclosed {{#if}} block", open_span)
    Some(OpenEach(_, _, open_span)) =>
      reject_at(
        "invalid-template", "#each", "Unclosed {{#each}} block", open_span,
      )
    None => ()
  }
  root
}
