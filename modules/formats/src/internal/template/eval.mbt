///|
pub struct TemplateContext {
  scopes : Array[Json]
  missing : MissingPolicy
  timezone_offset_minutes : Int32
  default_date : String?
  limits : TemplateLimits
  mut expanded_units : Int32
  mut output_bytes : Int64
  diagnostics : Array[TemplateDiagnostic]
}

///|
pub fn TemplateContext::new(
  data : Json,
  missing~ : MissingPolicy = MissingPolicy::Error,
  timezone_offset_minutes~ : Int32 = 0,
  default_date~ : String = "",
  limits~ : TemplateLimits = TemplateLimits::default(),
) -> TemplateContext raise @failure.Failure {
  limits.validate()
  guard data is Object(_) else {
    @failure.reject(
      "invalid-data",
      "Data root must be a JSON object",
      part="data",
      offset=0,
    )
  }
  guard timezone_offset_minutes >= -840 && timezone_offset_minutes <= 840 else {
    @failure.reject(
      "invalid-option",
      "Timezone offset must be between -840 and 840 minutes",
      part="timezone_offset_minutes",
      offset=0,
    )
  }
  {
    scopes: [data],
    missing,
    timezone_offset_minutes,
    default_date: if default_date.is_empty() {
      None
    } else {
      Some(default_date)
    },
    limits,
    expanded_units: 0,
    output_bytes: 0L,
    diagnostics: [],
  }
}

///|
fn walk_object_path(
  start : Json,
  path : Array[String],
  from_idx : Int32,
) -> Json? {
  let mut current = start
  for i = from_idx; i < path.length(); i = i + 1 {
    let seg = path[i]
    if is_forbidden_segment(seg) {
      return None
    }
    match current {
      Object(map) =>
        match map.get(seg) {
          Some(next) => current = next
          None => return None
        }
      _ => return None
    }
  }
  Some(current)
}

///|
pub fn TemplateContext::resolve(
  self : TemplateContext,
  path : Array[String],
) -> Json? {
  if has_forbidden_path(path) || self.scopes.is_empty() {
    return None
  }
  if path.is_empty() || (path.length() == 1 && path[0] == "this") {
    return self.scopes.last()
  }
  let top = self.scopes.length() - 1
  if path[0] == "this" {
    return walk_object_path(self.scopes[top], path, 1)
  }
  let first = path[0]
  for s = top; s >= 0; s = s - 1 {
    match self.scopes[s] {
      Object(map) =>
        match map.get(first) {
          Some(value) => return walk_object_path(value, path, 1)
          None => continue
        }
      _ => continue
    }
  }
  None
}

///|
fn is_truthy(value : Json?) -> Bool {
  match value {
    None | Some(Null) | Some(False) => false
    Some(True) => true
    Some(Number(n, ..)) => !n.is_nan() && n != 0.0
    Some(String(s)) => !s.is_empty()
    Some(Array(items)) => !items.is_empty()
    Some(Object(_)) => true
  }
}

///|
fn literal_to_json(lit : TemplateLiteral) -> Json {
  match lit {
    LitString(s) => Json::string(s)
    LitNumber(n) => Json::number(n)
    LitBool(b) => Json::boolean(b)
    LitNull => Json::null()
  }
}

///|
fn check_expr_paths(
  expr : TemplateExpr,
  span : TemplateSpan,
) -> Unit raise @failure.Failure {
  match expr {
    Path(segments) =>
      if has_forbidden_path(segments) {
        reject_at(
          "forbidden-path",
          format_path(segments),
          "Forbidden segment",
          span,
        )
      }
    Literal(LitNumber(n)) =>
      if n.is_nan() || n.is_inf() {
        reject_at("invalid-expression", "number", "Non-finite number", span)
      }
    Literal(_) => ()
    Not(inner) => check_expr_paths(inner, span)
    And(left, right) | Or(left, right) => {
      check_expr_paths(left, span)
      check_expr_paths(right, span)
    }
    Compare(_, left, LitNumber(n)) => {
      check_expr_paths(left, span)
      if n.is_nan() || n.is_inf() {
        reject_at("invalid-expression", "number", "Non-finite number", span)
      }
    }
    Compare(_, left, _) => check_expr_paths(left, span)
  }
}

///|
fn TemplateContext::eval_value(
  self : TemplateContext,
  expr : TemplateExpr,
  span : TemplateSpan,
) -> Json? raise @failure.Failure {
  match expr {
    Path(segments) => self.resolve(segments)
    Literal(lit) => Some(literal_to_json(lit))
    Not(_) | And(_, _) | Or(_, _) | Compare(_, _, _) =>
      Some(Json::boolean(self.eval_bool(expr, span)))
  }
}

///|
fn compare_values(
  op : TemplateCompareOp,
  left : Json?,
  right : TemplateLiteral,
) -> Bool {
  match op {
    Eq | Ne => {
      let eq = match (left, right) {
        (None, LitNull) | (Some(Null), LitNull) => true
        (Some(True), LitBool(b)) => b
        (Some(False), LitBool(b)) => !b
        (Some(Number(a, ..)), LitNumber(b)) =>
          !a.is_nan() && !b.is_nan() && a == b
        (Some(String(a)), LitString(b)) => a == b
        _ => false
      }
      if op is Eq {
        eq
      } else {
        !eq
      }
    }
    Lt | Le | Gt | Ge =>
      match (left, right) {
        (Some(Number(a, ..)), LitNumber(b)) =>
          if a.is_nan() || a.is_inf() || b.is_nan() || b.is_inf() {
            false
          } else {
            match op {
              Lt => a < b
              Le => a <= b
              Gt => a > b
              Ge => a >= b
              Eq | Ne => false
            }
          }
        (Some(String(a)), LitString(b)) => {
          let cmp = compare_string_lex(a, b)
          match op {
            Lt => cmp < 0
            Le => cmp <= 0
            Gt => cmp > 0
            Ge => cmp >= 0
            Eq | Ne => false
          }
        }
        _ => false
      }
  }
}

///|
fn compare_string_lex(a : String, b : String) -> Int32 {
  let limit = a.length().min(b.length())
  for i in 0..<limit {
    let ca = a.code_unit_at(i).to_int()
    let cb = b.code_unit_at(i).to_int()
    if ca != cb {
      return ca.compare(cb)
    }
  }
  a.length().compare(b.length())
}

///|
pub fn TemplateContext::eval_bool(
  self : TemplateContext,
  expr : TemplateExpr,
  span : TemplateSpan,
) -> Bool raise @failure.Failure {
  check_expr_paths(expr, span)
  match expr {
    Path(segments) => is_truthy(self.resolve(segments))
    Literal(lit) => is_truthy(Some(literal_to_json(lit)))
    Not(inner) => !self.eval_bool(inner, span)
    And(left, right) =>
      if self.eval_bool(left, span) {
        self.eval_bool(right, span)
      } else {
        false
      }
    Or(left, right) =>
      if self.eval_bool(left, span) {
        true
      } else {
        self.eval_bool(right, span)
      }
    Compare(op, left, right) =>
      compare_values(op, self.eval_value(left, span), right)
  }
}

///|
fn format_plain_number(
  value : Double,
  span : TemplateSpan,
) -> String raise @failure.Failure {
  guard !value.is_nan() && !value.is_inf() else {
    reject_at("invalid-format", "number", "Non-finite number", span)
  }
  if value == 0.0 {
    return "0"
  }
  if value.floor() == value && value.abs() <= 9007199254740991.0 {
    value.to_int64().to_string()
  } else {
    value.to_string()
  }
}

///|
fn parse_precision(
  arg : String?,
  default_decimals : Int32,
  fmt_name : String,
  span : TemplateSpan,
) -> Int32 raise @failure.Failure {
  match arg {
    None => default_decimals
    Some(text) => {
      let trimmed = text.trim().to_owned()
      let value = @string.parse_int(trimmed, radix=10) catch {
        _ =>
          reject_at(
            "invalid-format",
            fmt_name,
            "Invalid precision '\{trimmed}'",
            span,
          )
      }
      guard value >= 0 && value <= 12 else {
        reject_at("invalid-format", fmt_name, "Precision must be 0..12", span)
      }
      value
    }
  }
}

///|
fn parse_number_value(
  value : Json,
  fmt_name : String,
  span : TemplateSpan,
) -> Double raise @failure.Failure {
  let num = match value {
    Number(n, ..) => n
    String(s) =>
      @string.parse_double(s.trim()) catch {
        _ =>
          reject_at("invalid-format", fmt_name, "Expected numeric value", span)
      }
    _ => reject_at("invalid-format", fmt_name, "Expected numeric value", span)
  }
  guard !num.is_nan() && !num.is_inf() else {
    reject_at("invalid-format", fmt_name, "Non-finite number", span)
  }
  num
}

///|
fn insert_thousands(digits : String) -> String {
  let len = digits.length()
  if len <= 3 {
    return digits
  }
  let out = StringBuilder()
  for i = 0; i < len; i = i + 1 {
    if i > 0 && (len - i) % 3 == 0 {
      out.write_char(',')
    }
    out.write_stringview(digits[i:i + 1])
  }
  out.to_string()
}

///|
fn pow10_i64(decimals : Int32) -> Int64 {
  let mut result = 1L
  for i = 0; i < decimals; i = i + 1 {
    result = result * 10L
  }
  result
}

///|
fn format_fixed_decimal(
  value : Double,
  decimals : Int32,
  span : TemplateSpan,
  group_thousands~ : Bool = false,
) -> String raise @failure.Failure {
  guard !value.is_nan() && !value.is_inf() else {
    reject_at("invalid-format", "number", "Non-finite number", span)
  }
  let scale_i64 = pow10_i64(decimals)
  let scale = scale_i64.to_double()
  let abs_val = value.abs()
  if abs_val * scale > 9.0e15 {
    return format_plain_number(value, span)
  }
  let scaled = (abs_val * scale + 0.5).floor().to_int64()
  let int_str = (scaled / scale_i64).to_string()
  let out = StringBuilder()
  if value < 0.0 && scaled != 0L {
    out.write_char('-')
  }
  out.write_string(
    if group_thousands {
      insert_thousands(int_str)
    } else {
      int_str
    },
  )
  if decimals > 0 {
    out.write_char('.')
    out.write_string((scaled % scale_i64).to_string().pad_start(decimals, '0'))
  }
  out.to_string()
}

///|
fn currency_spec(arg : String?) -> (String, Int32, Bool) {
  match arg {
    None | Some("") | Some("USD") => ("$", 2, false)
    Some("EUR") => ("€", 2, false)
    Some("GBP") => ("£", 2, false)
    Some("JPY") => ("¥", 0, false)
    Some("CNY") => ("¥", 2, false)
    Some(symbol) => {
      let is_code = symbol.length() == 3 &&
        symbol.to_upper() == symbol &&
        code_at(symbol, 0) >= 65 &&
        code_at(symbol, 0) <= 90
      (symbol, 2, is_code)
    }
  }
}

///|
fn days_in_month(year : Int64, month : Int64) -> Int64 {
  match month {
    1L | 3L | 5L | 7L | 8L | 10L | 12L => 31L
    4L | 6L | 9L | 11L => 30L
    2L =>
      if (year % 4L == 0L && year % 100L != 0L) || year % 400L == 0L {
        29L
      } else {
        28L
      }
    _ => 0L
  }
}

///|
fn days_from_civil(y : Int64, m : Int64, d : Int64) -> Int64 {
  let adj_y = if m <= 2L { y - 1L } else { y }
  let era = if adj_y >= 0L { adj_y / 400L } else { (adj_y - 399L) / 400L }
  let yoe = adj_y - era * 400L
  let adj_m = if m > 2L { m - 3L } else { m + 9L }
  let doy = (153L * adj_m + 2L) / 5L + d - 1L
  era * 146097L + (yoe * 365L + yoe / 4L - yoe / 100L + doy) - 719468L
}

///|
fn civil_from_days(z : Int64) -> (Int64, Int64, Int64) {
  let shifted = z + 719468L
  let era = if shifted >= 0L {
    shifted / 146097L
  } else {
    (shifted - 146096L) / 146097L
  }
  let doe = shifted - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  (yoe + era * 400L + (if m <= 2L { 1L } else { 0L }), m, d)
}

///|
fn parse_fixed_digits(
  text : String,
  start : Int32,
  count : Int32,
  span : TemplateSpan,
) -> Int64 raise @failure.Failure {
  guard start + count <= text.length() else {
    reject_at("invalid-format", "date", "Invalid ISO date '\{text}'", span)
  }
  let mut value = 0L
  for i = 0; i < count; i = i + 1 {
    let ch = code_at(text, start + i)
    guard is_ascii_digit(ch) else {
      reject_at("invalid-format", "date", "Invalid ISO date '\{text}'", span)
    }
    value = value * 10L + (ch - 48).to_int64()
  }
  value
}

///|
fn parse_iso_utc_seconds(
  raw : String,
  span : TemplateSpan,
) -> Int64 raise @failure.Failure {
  let text = raw.trim().to_owned()
  let len = text.length()
  guard len >= 10 && code_at(text, 4) == 45 && code_at(text, 7) == 45 else {
    reject_at("invalid-format", "date", "Invalid ISO date '\{text}'", span)
  }
  let year = parse_fixed_digits(text, 0, 4, span)
  let month = parse_fixed_digits(text, 5, 2, span)
  let day = parse_fixed_digits(text, 8, 2, span)
  guard year >= 1L &&
    year <= 9999L &&
    month >= 1L &&
    month <= 12L &&
    day >= 1L &&
    day <= days_in_month(year, month) else {
    reject_at("invalid-format", "date", "Invalid calendar date '\{text}'", span)
  }
  let mut hour = 0L
  let mut minute = 0L
  let mut second = 0L
  let mut offset_secs = 0L
  if len > 10 {
    let sep = code_at(text, 10)
    guard sep == 84 || sep == 116 || sep == 32 else {
      reject_at(
        "invalid-format",
        "date",
        "Invalid ISO datetime '\{text}'",
        span,
      )
    }
    guard len >= 16 && code_at(text, 13) == 58 else {
      reject_at("invalid-format", "date", "Invalid ISO time '\{text}'", span)
    }
    hour = parse_fixed_digits(text, 11, 2, span)
    minute = parse_fixed_digits(text, 14, 2, span)
    let mut pos : Int32 = 16
    if pos < len && code_at(text, pos) == 58 {
      second = parse_fixed_digits(text, pos + 1, 2, span)
      pos += 3
    }
    guard hour <= 23L && minute <= 59L && second <= 59L else {
      reject_at(
        "invalid-format",
        "date",
        "Invalid time component '\{text}'",
        span,
      )
    }
    if pos < len && code_at(text, pos) == 46 {
      pos += 1
      let frac_start = pos
      while pos < len && is_ascii_digit(code_at(text, pos)) {
        pos += 1
      }
      guard pos > frac_start else {
        reject_at("invalid-format", "date", "Invalid fractional seconds", span)
      }
    }
    if pos < len {
      let tz = code_at(text, pos)
      if tz == 90 || tz == 122 {
        pos += 1
      } else if tz == 43 || tz == 45 {
        let sign = if tz == 43 { 1L } else { -1L }
        let oh = parse_fixed_digits(text, pos + 1, 2, span)
        let mut tz_pos = pos + 3
        if tz_pos < len && code_at(text, tz_pos) == 58 {
          tz_pos += 1
        }
        let om = parse_fixed_digits(text, tz_pos, 2, span)
        guard oh <= 23L && om <= 59L else {
          reject_at("invalid-format", "date", "Invalid timezone offset", span)
        }
        offset_secs = sign * (oh * 3600L + om * 60L)
        pos = tz_pos + 2
      } else {
        reject_at("invalid-format", "date", "Invalid timezone suffix", span)
      }
    }
    guard pos == len else {
      reject_at("invalid-format", "date", "Trailing chars in date", span)
    }
  }
  days_from_civil(year, month, day) * 86400L +
  hour * 3600L +
  minute * 60L +
  second -
  offset_secs
}

///|
fn format_date_pattern(
  epoch_secs : Int64,
  offset_minutes : Int32,
  pattern : String,
) -> String {
  let local_secs = epoch_secs + offset_minutes.to_int64() * 60L
  let mut days = local_secs / 86400L
  let mut tod = local_secs % 86400L
  if tod < 0L {
    tod += 86400L
    days -= 1L
  }
  let (y, m, d) = civil_from_days(days)
  let ys = y.to_string().pad_start(4, '0')
  let ms = m.to_string().pad_start(2, '0')
  let ds = d.to_string().pad_start(2, '0')
  let hhs = (tod / 3600L).to_string().pad_start(2, '0')
  let mms = (tod % 3600L / 60L).to_string().pad_start(2, '0')
  let sss = (tod % 60L).to_string().pad_start(2, '0')
  let out = StringBuilder()
  let len = pattern.length()
  let mut i = 0
  while i < len {
    let view = pattern[i:]
    if view.has_prefix("YYYY") {
      out.write_string(ys)
      i += 4
    } else if view.has_prefix("MM") {
      out.write_string(ms)
      i += 2
    } else if view.has_prefix("DD") {
      out.write_string(ds)
      i += 2
    } else if view.has_prefix("HH") {
      out.write_string(hhs)
      i += 2
    } else if view.has_prefix("mm") {
      out.write_string(mms)
      i += 2
    } else if view.has_prefix("ss") {
      out.write_string(sss)
      i += 2
    } else {
      let step = utf16_step(pattern, i)
      out.write_stringview(pattern[i:i + step])
      i += step
    }
  }
  out.to_string()
}

///|
pub fn TemplateContext::format_value(
  self : TemplateContext,
  value : Json,
  fmt : TemplateFormatSpec?,
  span : TemplateSpan,
) -> String raise @failure.Failure {
  match fmt {
    None =>
      match value {
        Null => ""
        True => "true"
        False => "false"
        String(s) => s
        Number(n, ..) => format_plain_number(n, span)
        Array(_) | Object(_) => value.stringify()
      }
    Some(spec) =>
      match spec.name {
        "upper" => {
          guard spec.arg is None else {
            reject_at(
              "invalid-format", "upper", "Unexpected formatter arg", span,
            )
          }
          self.format_value(value, None, span).to_upper()
        }
        "lower" => {
          guard spec.arg is None else {
            reject_at(
              "invalid-format", "lower", "Unexpected formatter arg", span,
            )
          }
          self.format_value(value, None, span).to_lower()
        }
        "number" => {
          let num = parse_number_value(value, "number", span)
          format_fixed_decimal(
            num,
            parse_precision(spec.arg, 2, "number", span),
            span,
          )
        }
        "currency" => {
          let num = parse_number_value(value, "currency", span)
          let (symbol, decimals, space_sep) = currency_spec(spec.arg)
          let body = format_fixed_decimal(
            num.abs(),
            decimals,
            span,
            group_thousands=true,
          )
          let zero_rounded = num < 0.0 &&
            (num.abs() * pow10_i64(decimals).to_double() + 0.5).floor() == 0.0
          let sign = if num < 0.0 && !zero_rounded { "-" } else { "" }
          if space_sep {
            "\{sign}\{symbol} \{body}"
          } else {
            "\{sign}\{symbol}\{body}"
          }
        }
        "percent" => {
          let num = parse_number_value(value, "percent", span)
          let decimals = parse_precision(spec.arg, 0, "percent", span)
          "\{format_fixed_decimal(num * 100.0, decimals, span)}%"
        }
        "date" => {
          let raw = match (value, self.default_date) {
            (String(s), Some(fb)) => if s.is_empty() { fb } else { s }
            (String(s), None) => s
            (Null, Some(fb)) => fb
            _ =>
              reject_at(
                "invalid-format", "date", "Expected ISO date string", span,
              )
          }
          format_date_pattern(
            parse_iso_utc_seconds(raw, span),
            self.timezone_offset_minutes,
            spec.arg.unwrap_or("YYYY-MM-DD"),
          )
        }
        other =>
          reject_at(
            "invalid-format",
            other,
            "Unsupported formatter '\{other}'",
            span,
          )
      }
  }
}

///|
pub fn TemplateContext::spend_unit(
  self : TemplateContext,
  count~ : Int32 = 1,
) -> Unit raise @failure.Failure {
  guard count >= 0 else {
    @failure.reject(
      "invalid-limit",
      "Negative unit count",
      part="limits.maxExpandedUnits",
      offset=0,
    )
  }
  let next = self.expanded_units.to_int64() + count.to_int64()
  guard next <= self.limits.maxExpandedUnits.to_int64() else {
    @failure.reject(
      "limit-exceeded",
      "Expanded units exceed limit \{self.limits.maxExpandedUnits}",
      part="limits.maxExpandedUnits",
      offset=0,
    )
  }
  self.expanded_units = next.to_int()
}

///|
fn utf8_byte_length(text : String) -> Int64 {
  let len = text.length()
  let mut total = 0L
  let mut i = 0
  while i < len {
    let cu = code_at(text, i)
    if cu < 0x80 {
      total += 1L
      i += 1
    } else if cu < 0x800 {
      total += 2L
      i += 1
    } else if utf16_step(text, i) == 2 {
      total += 4L
      i += 2
    } else {
      total += 3L
      i += 1
    }
  }
  total
}

///|
pub fn TemplateContext::spend_bytes(
  self : TemplateContext,
  bytes : Int64,
  span : TemplateSpan,
) -> Unit raise @failure.Failure {
  let next = self.output_bytes + bytes
  guard next <= self.limits.maxOutputBytes.to_int64() else {
    reject_at("limit-exceeded", "template", "Output exceeds byte limit", span)
  }
  self.output_bytes = next
}

///|
fn TemplateContext::append_output(
  self : TemplateContext,
  out : StringBuilder,
  text : String,
  span : TemplateSpan,
) -> Unit raise @failure.Failure {
  self.spend_bytes(utf8_byte_length(text), span)
  out.write_string(text)
}

///|
fn TemplateContext::record_missing(
  self : TemplateContext,
  path : Array[String],
  message : String,
  span : TemplateSpan,
) -> Unit raise @failure.Failure {
  let field = format_path(path)
  match self.missing {
    Error => reject_at("missing-field", field, message, span)
    Empty =>
      self.diagnostics.push({
        code: "missing-field",
        severity: "warning",
        field,
        message: "\{message}: '\{field}'",
        startUtf16: span.startUtf16,
        endUtf16: span.endUtf16,
      })
  }
}

///|
fn TemplateContext::render_into(
  self : TemplateContext,
  nodes : Array[TemplateNode],
  out : StringBuilder,
  depth : Int32,
) -> Unit raise @failure.Failure {
  guard depth <= self.limits.maxDepth else {
    @failure.reject(
      "limit-exceeded",
      "Nesting depth exceeds limit \{self.limits.maxDepth}",
      part="limits.maxDepth",
      offset=0,
    )
  }
  for node in nodes {
    match node {
      LiteralText(text) =>
        self.append_output(out, text, {
          startUtf16: 0,
          endUtf16: text.length(),
        })
      Interp(path, fmt, span) => {
        if has_forbidden_path(path) {
          reject_at(
            "forbidden-path",
            format_path(path),
            "Forbidden segment",
            span,
          )
        }
        match self.resolve(path) {
          None => self.record_missing(path, "Missing template field", span)
          Some(value) =>
            self.append_output(out, self.format_value(value, fmt, span), span)
        }
      }
      ImageRef(name, span) =>
        if has_forbidden_path(split_dotted(name)) {
          reject_at("forbidden-path", name, "Forbidden segment", span)
        }
      If(expr, then_nodes, else_nodes, span) =>
        if self.eval_bool(expr, span) {
          self.render_into(then_nodes, out, depth + 1)
        } else {
          self.render_into(else_nodes, out, depth + 1)
        }
      Each(path, body_nodes, span) => {
        if has_forbidden_path(path) {
          reject_at(
            "forbidden-path",
            format_path(path),
            "Forbidden segment",
            span,
          )
        }
        match self.resolve(path) {
          None =>
            self.record_missing(path, "Missing array field for #each", span)
          Some(Null) => ()
          Some(Array(items)) =>
            for item in items {
              self.spend_unit()
              self.scopes.push(item)
              defer ignore(self.scopes.pop())
              self.render_into(body_nodes, out, depth + 1)
            }
          Some(_) =>
            reject_at(
              "invalid-type",
              format_path(path),
              "Expected array for #each",
              span,
            )
        }
      }
    }
  }
}

///|
pub fn TemplateContext::render_nodes(
  self : TemplateContext,
  nodes : Array[TemplateNode],
) -> String raise @failure.Failure {
  let out = StringBuilder()
  self.render_into(nodes, out, 0)
  out.to_string()
}

///|
pub fn render_template(
  source : String,
  data : Json,
  missing~ : MissingPolicy = MissingPolicy::Error,
  limits~ : TemplateLimits = TemplateLimits::default(),
  timezone_offset_minutes~ : Int32 = 0,
) -> (String, Array[TemplateDiagnostic]) raise @failure.Failure {
  let nodes = parse_template(source, limits~)
  let ctx = TemplateContext::new(
    data,
    missing~,
    timezone_offset_minutes~,
    limits~,
  )
  let rendered = ctx.render_nodes(nodes)
  (rendered, ctx.diagnostics)
}
