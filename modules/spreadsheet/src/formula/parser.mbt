///|
/// Recursive-descent Excel formula parser producing `Expr` and `SharedFormulaTemplate`.

///|
priv struct Parser {
  src : String
  len : Int32
  mut pos : Int32
}

///|
fn is_ws(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\r' || cu == '\n'
}

///|
fn is_alpha(cu : UInt16) -> Bool {
  (cu >= 'A' && cu <= 'Z') || (cu >= 'a' && cu <= 'z')
}

///|
fn is_digit(cu : UInt16) -> Bool {
  cu >= '0' && cu <= '9'
}

///|
fn is_ident_start(cu : UInt16) -> Bool {
  is_alpha(cu) || cu == '_'
}

///|
fn is_ident_char(cu : UInt16) -> Bool {
  is_alpha(cu) || is_digit(cu) || cu == '_' || cu == '.'
}

///|
fn Parser::skip_ws(self : Parser) -> Unit {
  while self.pos < self.len && is_ws(self.src[self.pos]) {
    self.pos += 1
  }
}

///|
fn Parser::peek(self : Parser) -> UInt16? {
  if self.pos < self.len {
    Some(self.src[self.pos])
  } else {
    None
  }
}

///|
fn Parser::read_string(self : Parser) -> Result[String, String] {
  self.pos += 1
  let out = StringBuilder()
  while self.pos < self.len {
    let cu = self.src[self.pos]
    self.pos += 1
    if cu == '"' {
      if self.pos < self.len && self.src[self.pos] == '"' {
        self.pos += 1
        out.write_char('"')
      } else {
        return Ok(out.to_string())
      }
    } else {
      out.write_char(cu.to_int().to_char().unwrap())
    }
  }
  Err("unterminated string literal")
}

///|
fn Parser::read_quoted_sheet(self : Parser) -> Result[String, String] {
  self.pos += 1
  let out = StringBuilder()
  while self.pos < self.len {
    let cu = self.src[self.pos]
    self.pos += 1
    if cu == '\'' {
      if self.pos < self.len && self.src[self.pos] == '\'' {
        self.pos += 1
        out.write_char('\'')
      } else {
        if self.pos < self.len && self.src[self.pos] == '!' {
          self.pos += 1
          return Ok(out.to_string())
        }
        return Err("expected '!' after quoted sheet name")
      }
    } else {
      out.write_char(cu.to_int().to_char().unwrap())
    }
  }
  Err("unterminated quoted sheet name")
}

///|
fn Parser::read_error_literal(self : Parser) -> Result[String, String] {
  let start = self.pos
  self.pos += 1
  while self.pos < self.len {
    let cu = self.src[self.pos]
    if is_alpha(cu) || cu == '/' || cu == '0' {
      self.pos += 1
    } else if cu == '!' || cu == '?' {
      self.pos += 1
      break
    } else {
      break
    }
  }
  let upper = self.src[start:self.pos].to_owned().to_upper()
  match upper {
    "#DIV/0!"
    | "#VALUE!"
    | "#REF!"
    | "#NAME?"
    | "#N/A"
    | "#NUM!"
    | "#SPILL!"
    | "#CALC!"
    | "#NULL!" => Ok(upper)
    _ => Err("unknown error literal: \{upper}")
  }
}

///|
fn parse_double_ascii(raw : StringView) -> Result[Double, String] {
  if raw.is_empty() {
    return Err("empty numeric literal")
  }
  let mut i = 0
  let len = raw.length()
  let mut neg = false
  if raw[i] == '+' {
    i += 1
  } else if raw[i] == '-' {
    neg = true
    i += 1
  }
  let mut int_part = 0.0
  let mut frac_part = 0.0
  let mut frac_scale = 1.0
  let mut saw_digit = false
  while i < len && is_digit(raw[i]) {
    saw_digit = true
    int_part = int_part * 10.0 + (raw[i].to_int() - 48).to_double()
    i += 1
  }
  if i < len && raw[i] == '.' {
    i += 1
    while i < len && is_digit(raw[i]) {
      saw_digit = true
      frac_scale *= 10.0
      frac_part = frac_part * 10.0 + (raw[i].to_int() - 48).to_double()
      i += 1
    }
  }
  if !saw_digit {
    return Err("invalid numeric literal: \{raw}")
  }
  let mut exp_val : Int32 = 0
  if i < len && (raw[i] == 'e' || raw[i] == 'E') {
    i += 1
    let mut exp_neg = false
    if i < len && raw[i] == '+' {
      i += 1
    } else if i < len && raw[i] == '-' {
      exp_neg = true
      i += 1
    }
    let exp_start = i
    while i < len && is_digit(raw[i]) {
      if exp_val < 10000 {
        exp_val = exp_val * 10 + (raw[i].to_int() - 48)
      }
      i += 1
    }
    if i == exp_start {
      return Err("invalid exponent in numeric literal: \{raw}")
    }
    if exp_neg {
      exp_val = -exp_val
    }
  }
  if i != len {
    return Err("invalid numeric literal: \{raw}")
  }
  let mant = int_part + frac_part / frac_scale
  let scaled = apply_pow10(mant, exp_val)
  Ok(if neg { -scaled } else { scaled })
}

///|
fn pow10_pos(exp : Int32) -> Double {
  let mut result = 1.0
  let mut base = 10.0
  let mut e = exp
  while e > 0 {
    if (e & 1) == 1 {
      result *= base
    }
    e = e >> 1
    if e > 0 {
      base *= base
    }
  }
  result
}

///|
fn apply_pow10(mant : Double, exp : Int32) -> Double {
  if mant == 0.0 || exp == 0 {
    return mant
  }
  if exp > 308 {
    return mant * 1.0e308 * 1.0e20
  }
  if exp < -340 {
    return 0.0
  }
  if exp > 0 {
    mant * pow10_pos(exp)
  } else {
    let abs_e = -exp
    if abs_e <= 308 {
      mant / pow10_pos(abs_e)
    } else {
      mant / pow10_pos(300) / pow10_pos(abs_e - 300)
    }
  }
}

///|
fn Parser::read_number(self : Parser) -> Result[Double, String] {
  let start = self.pos
  while self.pos < self.len && is_digit(self.src[self.pos]) {
    self.pos += 1
  }
  if self.pos < self.len && self.src[self.pos] == '.' {
    self.pos += 1
    while self.pos < self.len && is_digit(self.src[self.pos]) {
      self.pos += 1
    }
  }
  if self.pos < self.len &&
    (self.src[self.pos] == 'e' || self.src[self.pos] == 'E') {
    let saved = self.pos
    self.pos += 1
    if self.pos < self.len &&
      (self.src[self.pos] == '+' || self.src[self.pos] == '-') {
      self.pos += 1
    }
    let exp_start = self.pos
    while self.pos < self.len && is_digit(self.src[self.pos]) {
      self.pos += 1
    }
    if self.pos == exp_start {
      self.pos = saved
    }
  }
  parse_double_ascii(self.src[start:self.pos])
}

///|
fn parse_cell_ref_token(tok : StringView) -> RefCoord? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let mut i = 0
  let abs_col = if tok[i] == '$' {
    i += 1
    true
  } else {
    false
  }
  let col_start = i
  while i < len && is_alpha(tok[i]) {
    i += 1
  }
  let col_end = i
  if col_end == col_start || col_end - col_start > 3 {
    return None
  }
  let abs_row = if i < len && tok[i] == '$' {
    i += 1
    true
  } else {
    false
  }
  let row_start = i
  while i < len && is_digit(tok[i]) {
    i += 1
  }
  if i != len || i == row_start {
    return None
  }
  let col = @store.parse_col_letters(tok[col_start:col_end]) catch {
    _ => return None
  }
  let row = @store.parse_row_digits(tok[row_start:len]) catch {
    _ => return None
  }
  Some(RefCoord::{ row, col, abs_row, abs_col, })
}

///|
fn parse_col_only_token(tok : StringView) -> (Int32, Bool)? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let abs_col = tok[0] == '$'
  let slice = if abs_col { tok[1:] } else { tok }
  if slice.is_empty() || slice.length() > 3 {
    return None
  }
  for i in 0..<slice.length() {
    if !is_alpha(slice[i]) {
      return None
    }
  }
  let col = @store.parse_col_letters(slice) catch { _ => return None }
  Some((col, abs_col))
}

///|
fn parse_row_only_token(tok : StringView) -> (Int32, Bool)? {
  let len = tok.length()
  if len == 0 {
    return None
  }
  let abs_row = tok[0] == '$'
  let slice = if abs_row { tok[1:] } else { tok }
  if slice.is_empty() {
    return None
  }
  for i in 0..<slice.length() {
    if !is_digit(slice[i]) {
      return None
    }
  }
  let row = @store.parse_row_digits(slice) catch { _ => return None }
  Some((row, abs_row))
}

///|
fn Parser::read_ref_word(self : Parser) -> StringView {
  let start = self.pos
  while self.pos < self.len {
    let cu = self.src[self.pos]
    if is_ident_char(cu) || cu == '$' {
      self.pos += 1
    } else {
      break
    }
  }
  self.src[start:self.pos]
}

///|
fn Parser::skip_optional_sheet_prefix(self : Parser) -> Unit {
  let saved = self.pos
  if self.pos < self.len && self.src[self.pos] == '\'' {
    match self.read_quoted_sheet() {
      Ok(_) => return
      Err(_) => {
        self.pos = saved
        return
      }
    }
  }
  while self.pos < self.len && is_ident_char(self.src[self.pos]) {
    self.pos += 1
  }
  if self.pos < self.len && self.src[self.pos] == '!' {
    self.pos += 1
  } else {
    self.pos = saved
  }
}

///|
fn Parser::finish_ref(
  self : Parser,
  sheet : String?,
  first_tok : StringView,
) -> Result[Expr, String] {
  if self.pos < self.len && self.src[self.pos] == ':' {
    self.pos += 1
    self.skip_optional_sheet_prefix()
    let second_tok = self.read_ref_word()
    match (parse_cell_ref_token(first_tok), parse_cell_ref_token(second_tok)) {
      (Some(a), Some(b)) => return Ok(Expr::RangeRef(sheet~, start=a, end=b))
      _ => ()
    }
    match (parse_col_only_token(first_tok), parse_col_only_token(second_tok)) {
      (Some((c1, ac1)), Some((c2, ac2))) =>
        return Ok(
          Expr::RangeRef(
            sheet~,
            start=RefCoord::{ row: 1, col: c1, abs_row: true, abs_col: ac1, },
            end=RefCoord::{
              row: @store.MAX_ROW,
              col: c2,
              abs_row: true,
              abs_col: ac2,
            },
          ),
        )
      _ => ()
    }
    match (parse_row_only_token(first_tok), parse_row_only_token(second_tok)) {
      (Some((r1, ar1)), Some((r2, ar2))) =>
        return Ok(
          Expr::RangeRef(
            sheet~,
            start=RefCoord::{ row: r1, col: 1, abs_row: ar1, abs_col: true, },
            end=RefCoord::{
              row: r2,
              col: @store.MAX_COL,
              abs_row: ar2,
              abs_col: true,
            },
          ),
        )
      _ => return Err("invalid range reference: \{first_tok}:\{second_tok}")
    }
  }
  match parse_cell_ref_token(first_tok) {
    Some(coord) =>
      if self.pos < self.len && self.src[self.pos] == '#' {
        self.pos += 1
        Ok(Expr::SpillRef(sheet~, anchor=coord))
      } else {
        Ok(Expr::CellRef(sheet~, coord~))
      }
    None => Err("invalid cell reference: \{first_tok}")
  }
}

///|
fn Parser::parse_call_args(
  self : Parser,
) -> Result[ReadOnlyArray[Expr], String] {
  self.pos += 1
  self.skip_ws()
  let args : Array[Expr] = []
  if self.pos < self.len && self.src[self.pos] == ')' {
    self.pos += 1
    return Ok(ReadOnlyArray::from_array(args))
  }
  for ;; {
    self.skip_ws()
    match self.peek() {
      Some(',') => {
        args.push(Expr::EmptyArg)
        self.pos += 1
        continue
      }
      Some(')') => {
        args.push(Expr::EmptyArg)
        self.pos += 1
        return Ok(ReadOnlyArray::from_array(args))
      }
      _ => ()
    }
    let expr = match self.parse_cmp() {
      Ok(e) => e
      Err(msg) => return Err(msg)
    }
    args.push(expr)
    self.skip_ws()
    match self.peek() {
      Some(',') => self.pos += 1
      Some(')') => {
        self.pos += 1
        return Ok(ReadOnlyArray::from_array(args))
      }
      _ => return Err("expected ',' or ')' in function call")
    }
  }
}

///|
fn Parser::parse_primary(self : Parser) -> Result[Expr, String] {
  self.skip_ws()
  let cu = match self.peek() {
    Some(c) => c
    None => return Err("unexpected end of formula")
  }
  if cu == '(' {
    self.pos += 1
    let first = match self.parse_cmp() {
      Ok(e) => e
      Err(msg) => return Err(msg)
    }
    self.skip_ws()
    if self.peek() == Some(',') {
      let items : Array[Expr] = [first]
      while self.peek() == Some(',') {
        self.pos += 1
        let item = match self.parse_cmp() {
          Ok(e) => e
          Err(msg) => return Err(msg)
        }
        items.push(item)
        self.skip_ws()
      }
      if self.peek() != Some(')') {
        return Err("missing closing ')'")
      }
      self.pos += 1
      return Ok(Expr::RefUnion(items))
    }
    if self.peek() != Some(')') {
      return Err("missing closing ')'")
    }
    self.pos += 1
    return Ok(first)
  }
  if cu == '"' {
    return match self.read_string() {
      Ok(s) => Ok(Expr::Text(s))
      Err(msg) => Err(msg)
    }
  }
  if cu == '#' {
    return match self.read_error_literal() {
      Ok(e) => Ok(Expr::Error(e))
      Err(msg) => Err(msg)
    }
  }
  if cu == '\'' {
    let sheet = match self.read_quoted_sheet() {
      Ok(s) => s
      Err(msg) => return Err(msg)
    }
    let tok = self.read_ref_word()
    return self.finish_ref(Some(sheet), tok)
  }
  if is_digit(cu) || cu == '.' {
    if is_digit(cu) {
      let saved = self.pos
      let tok = self.read_ref_word()
      if self.pos < self.len &&
        self.src[self.pos] == ':' &&
        parse_row_only_token(tok) is Some(_) {
        return self.finish_ref(None, tok)
      }
      self.pos = saved
    }
    return match self.read_number() {
      Ok(n) => Ok(Expr::Number(n))
      Err(msg) => Err(msg)
    }
  }
  if cu == '$' || is_ident_start(cu) {
    let tok = self.read_ref_word()
    if self.pos < self.len && self.src[self.pos] == '!' {
      self.pos += 1
      let ref_tok = self.read_ref_word()
      return self.finish_ref(Some(tok.to_owned()), ref_tok)
    }
    let saved = self.pos
    self.skip_ws()
    if self.pos < self.len && self.src[self.pos] == '(' {
      let name = tok.to_owned().to_upper()
      return match self.parse_call_args() {
        Ok(args) => Ok(Expr::Call(name~, args~))
        Err(msg) => Err(msg)
      }
    }
    self.pos = saved
    if self.pos < self.len && self.src[self.pos] == '[' {
      return self.parse_structured_ref(tok.to_owned())
    }
    if self.pos < self.len &&
      (self.src[self.pos] == ':' || self.src[self.pos] == '#') {
      return self.finish_ref(None, tok)
    }
    let upper = tok.to_owned().to_upper()
    if upper == "TRUE" {
      return Ok(Expr::Bool(true))
    }
    if upper == "FALSE" {
      return Ok(Expr::Bool(false))
    }
    if cu != '$' && parse_cell_ref_token(tok) is None {
      if is_valid_defined_name_ident(tok) {
        return Ok(Expr::NameRef(tok.to_owned()))
      }
    }
    return self.finish_ref(None, tok)
  }
  Err("unexpected character in formula at position \{self.pos}")
}

///|
fn Parser::parse_postfix(self : Parser) -> Result[Expr, String] {
  let mut expr = match self.parse_primary() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  for ;; {
    self.skip_ws()
    if self.peek() == Some('%') {
      self.pos += 1
      expr = Expr::Unary(op=UnaryOp::Percent, expr~)
    } else {
      break
    }
  }
  Ok(expr)
}

///|
fn Parser::parse_unary(self : Parser) -> Result[Expr, String] {
  self.skip_ws()
  match self.peek() {
    Some('+') => {
      self.pos += 1
      match self.parse_unary() {
        Ok(expr) => Ok(Expr::Unary(op=UnaryOp::Plus, expr~))
        Err(msg) => Err(msg)
      }
    }
    Some('-') => {
      self.pos += 1
      match self.parse_unary() {
        Ok(expr) => Ok(Expr::Unary(op=UnaryOp::Neg, expr~))
        Err(msg) => Err(msg)
      }
    }
    _ => self.parse_postfix()
  }
}

///|
fn Parser::parse_power(self : Parser) -> Result[Expr, String] {
  let mut left = match self.parse_unary() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  for ;; {
    self.skip_ws()
    if self.peek() == Some('^') {
      self.pos += 1
      let right = match self.parse_unary() {
        Ok(e) => e
        Err(msg) => return Err(msg)
      }
      left = Expr::Binary(op=BinaryOp::Pow, left~, right~)
    } else {
      break
    }
  }
  Ok(left)
}

///|
fn Parser::parse_mul(self : Parser) -> Result[Expr, String] {
  let mut left = match self.parse_power() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  for ;; {
    self.skip_ws()
    let op = match self.peek() {
      Some('*') => BinaryOp::Mul
      Some('/') => BinaryOp::Div
      _ => break
    }
    self.pos += 1
    let right = match self.parse_power() {
      Ok(e) => e
      Err(msg) => return Err(msg)
    }
    left = Expr::Binary(op~, left~, right~)
  }
  Ok(left)
}

///|
fn Parser::parse_add(self : Parser) -> Result[Expr, String] {
  let mut left = match self.parse_mul() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  for ;; {
    self.skip_ws()
    let op = match self.peek() {
      Some('+') => BinaryOp::Add
      Some('-') => BinaryOp::Sub
      _ => break
    }
    self.pos += 1
    let right = match self.parse_mul() {
      Ok(e) => e
      Err(msg) => return Err(msg)
    }
    left = Expr::Binary(op~, left~, right~)
  }
  Ok(left)
}

///|
fn Parser::parse_concat(self : Parser) -> Result[Expr, String] {
  let mut left = match self.parse_add() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  for ;; {
    self.skip_ws()
    if self.peek() == Some('&') {
      self.pos += 1
      let right = match self.parse_add() {
        Ok(e) => e
        Err(msg) => return Err(msg)
      }
      left = Expr::Binary(op=BinaryOp::Concat, left~, right~)
    } else {
      break
    }
  }
  Ok(left)
}

///|
fn Parser::parse_cmp(self : Parser) -> Result[Expr, String] {
  let mut left = match self.parse_concat() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  for ;; {
    self.skip_ws()
    let op = match self.peek() {
      Some('=') => {
        self.pos += 1
        BinaryOp::Eq
      }
      Some('<') => {
        self.pos += 1
        match self.peek() {
          Some('>') => {
            self.pos += 1
            BinaryOp::Ne
          }
          Some('=') => {
            self.pos += 1
            BinaryOp::Le
          }
          _ => BinaryOp::Lt
        }
      }
      Some('>') => {
        self.pos += 1
        match self.peek() {
          Some('=') => {
            self.pos += 1
            BinaryOp::Ge
          }
          _ => BinaryOp::Gt
        }
      }
      _ => break
    }
    let right = match self.parse_concat() {
      Ok(e) => e
      Err(msg) => return Err(msg)
    }
    left = Expr::Binary(op~, left~, right~)
  }
  Ok(left)
}

///|
/// Parse an Excel formula string (with or without a leading `=`) into an `Expr`.
pub fn parse_formula(input : String) -> Result[Expr, String] {
  let p = Parser::{ src: input, len: input.length(), pos: 0, }
  p.skip_ws()
  if p.peek() == Some('=') {
    p.pos += 1
  }
  let expr = match p.parse_cmp() {
    Ok(e) => e
    Err(msg) => return Err(msg)
  }
  p.skip_ws()
  if p.pos != p.len {
    return Err("unexpected trailing input at position \{p.pos}")
  }
  Ok(expr)
}

///|
/// Compile a shared-formula master expression once into a reusable template.
pub fn SharedFormulaTemplate::compile(
  formula : String,
) -> Result[SharedFormulaTemplate, String] {
  let trimmed = formula.trim().to_owned()
  let raw_master = if trimmed.has_prefix("=") { trimmed } else { "=" + trimmed }
  match parse_formula(raw_master) {
    Ok(ast) => Ok(SharedFormulaTemplate::{ raw_master, ast, })
    Err(msg) => Err(msg)
  }
}
