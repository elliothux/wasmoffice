///|
fn is_ident_char(cu : Int32) -> Bool {
  (cu >= 65 && cu <= 90) ||
  (cu >= 97 && cu <= 122) ||
  (cu >= 48 && cu <= 57) ||
  cu == 95 ||
  cu == 36
}

///|
fn hex_digit_val(c : Int32) -> Int32 {
  if c >= 48 && c <= 57 {
    c - 48
  } else if c >= 65 && c <= 70 {
    c - 55
  } else if c >= 97 && c <= 102 {
    c - 87
  } else {
    -1
  }
}

///|
fn is_line_terminator(c : Int32) -> Bool {
  c == 10 || c == 13 || c == 0x2028 || c == 0x2029
}

///|
fn valid_scalar(code : Int32) -> Bool {
  code >= 0 && code <= 0x10FFFF && !(code >= 0xD800 && code <= 0xDFFF)
}

///|
fn parse_hex4(text : String, pos : Int32) -> Int32 {
  if pos + 4 > text.length() {
    return -1
  }
  let mut val = 0
  for off in 0..<4 {
    let d = hex_digit_val(text.code_unit_at(pos + off).to_int())
    if d < 0 {
      return -1
    }
    val = val * 16 + d
  }
  val
}

///|
/// Reads a JS single/double-quoted string literal.
/// Returns `(decoded, next_pos, closed_ok, valid_spec_ok)`:
/// - `closed_ok` is false only when the string is unterminated or has a broken escape syntax.
/// - `valid_spec_ok` is additionally false when a lone UTF-16 surrogate appears (normal skipped
///   strings still advance cleanly to the closing quote so later imports are never missed).
fn read_js_string(
  text : String,
  start : Int32,
  quote : Int32,
) -> (String, Int32, Bool, Bool) {
  let len = text.length()
  let mut j = start + 1
  let mut valid_spec = true
  let buf = StringBuilder()
  while j < len {
    let c = text.code_unit_at(j).to_int()
    if c == 92 {
      if j + 1 >= len {
        return ("", len, false, false)
      }
      let esc = text.code_unit_at(j + 1).to_int()
      if esc == 10 || esc == 0x2028 || esc == 0x2029 {
        j += 2
        continue
      }
      if esc == 13 {
        j += if j + 2 < len && text.code_unit_at(j + 2).to_int() == 10 {
          3
        } else {
          2
        }
        continue
      }
      if esc == 120 {
        if j + 3 >= len {
          return ("", len, false, false)
        }
        let h1 = hex_digit_val(text.code_unit_at(j + 2).to_int())
        let h2 = hex_digit_val(text.code_unit_at(j + 3).to_int())
        if h1 < 0 || h2 < 0 {
          return ("", j + 2, false, false)
        }
        buf.write_char((h1 * 16 + h2).unsafe_to_char())
        j += 4
        continue
      }
      if esc == 117 {
        if j + 2 < len && text.code_unit_at(j + 2).to_int() == 123 {
          let mut k = j + 3
          let mut val = 0
          let mut digits = 0
          while k < len && text.code_unit_at(k).to_int() != 125 {
            let d = hex_digit_val(text.code_unit_at(k).to_int())
            if d < 0 || digits > 6 {
              return ("", k, false, false)
            }
            val = val * 16 + d
            digits += 1
            k += 1
          }
          if k >= len || digits == 0 || val < 0 || val > 0x10FFFF {
            return ("", k, false, false)
          }
          if valid_scalar(val) {
            buf.write_char(val.unsafe_to_char())
          } else {
            valid_spec = false
            buf.write_char('\u{FFFD}')
          }
          j = k + 1
          continue
        }
        let val = parse_hex4(text, j + 2)
        if val < 0 {
          return ("", j + 2, false, false)
        }
        if val >= 0xD800 && val <= 0xDBFF {
          // Handle legitimate UTF-16 surrogate pairs such as "\uD83D\uDE00".
          if j + 7 < len &&
            text.code_unit_at(j + 6).to_int() == 92 &&
            text.code_unit_at(j + 7).to_int() == 117 {
            let low = parse_hex4(text, j + 8)
            if low >= 0xDC00 && low <= 0xDFFF {
              let combined = 0x10000 + (val - 0xD800) * 0x400 + (low - 0xDC00)
              buf.write_char(combined.unsafe_to_char())
              j += 12
              continue
            }
          }
          valid_spec = false
          buf.write_char('\u{FFFD}')
          j += 6
          continue
        }
        if val >= 0xDC00 && val <= 0xDFFF {
          valid_spec = false
          buf.write_char('\u{FFFD}')
          j += 6
          continue
        }
        buf.write_char(val.unsafe_to_char())
        j += 6
        continue
      }
      let ch = match esc {
        110 => '\n'
        114 => '\r'
        116 => '\t'
        98 => '\b'
        102 => '\u{0C}'
        118 => '\u{0B}'
        48 => '\u{00}'
        _ => esc.unsafe_to_char()
      }
      buf.write_char(ch)
      j += 2
      continue
    }
    if c == quote {
      return (buf.to_string(), j + 1, true, valid_spec)
    }
    if c == 10 || c == 13 {
      return ("", j, false, false)
    }
    if c >= 0xD800 && c <= 0xDBFF && j + 1 < len {
      let low = text.code_unit_at(j + 1).to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        let combined = 0x10000 + (c - 0xD800) * 0x400 + (low - 0xDC00)
        buf.write_char(combined.unsafe_to_char())
        j += 2
        continue
      }
    }
    if c >= 0xD800 && c <= 0xDFFF {
      valid_spec = false
      buf.write_char('\u{FFFD}')
    } else {
      buf.write_char(c.unsafe_to_char())
    }
    j += 1
  }
  ("", j, false, false)
}

///|
fn skip_js_ws_comments(text : String, start : Int32) -> Int32 raise {
  let len = text.length()
  let mut j = start
  while j < len {
    let c = text.code_unit_at(j).to_int()
    if c == 32 || c == 9 || c == 11 || c == 12 || is_line_terminator(c) {
      j += 1
    } else if c == 47 && j + 1 < len && text.code_unit_at(j + 1).to_int() == 47 {
      j += 2
      while j < len && !is_line_terminator(text.code_unit_at(j).to_int()) {
        j += 1
      }
    } else if c == 47 && j + 1 < len && text.code_unit_at(j + 1).to_int() == 42 {
      j += 2
      let mut closed = false
      while j + 1 < len {
        if text.code_unit_at(j).to_int() == 42 &&
          text.code_unit_at(j + 1).to_int() == 47 {
          j += 2
          closed = true
          break
        }
        j += 1
      }
      guard closed else {
        fail("Unterminated JS block comment during dependency audit")
      }
    } else {
      break
    }
  }
  j
}

///|
fn match_js_kw(text : String, pos : Int32, kw : String) -> Bool {
  let len = text.length()
  if pos > 0 && is_ident_char(text.code_unit_at(pos - 1).to_int()) {
    return false
  }
  if pos + kw.length() > len {
    return false
  }
  for k in 0..<kw.length() {
    if text.code_unit_at(pos + k) != kw.code_unit_at(k) {
      return false
    }
  }
  pos + kw.length() == len ||
  !is_ident_char(text.code_unit_at(pos + kw.length()).to_int())
}

///|
fn scan_js_template(
  text : String,
  start : Int32,
  out : Array[String],
) -> Int32 raise {
  let len = text.length()
  let mut j = start + 1
  while j < len {
    let c = text.code_unit_at(j).to_int()
    if c == 92 {
      if j + 1 >= len {
        fail("Unterminated escape in JS template literal")
      }
      j += 2
      continue
    }
    if c == 96 {
      return j + 1
    }
    if c == 36 && j + 1 < len && text.code_unit_at(j + 1).to_int() == 123 {
      j = scan_js_range(text, j + 2, true, out)
      continue
    }
    j += 1
  }
  fail("Unterminated JS template literal")
}

///|
fn is_regex_preceding_kw(text : String, pos : Int32) -> Bool {
  for
    kw in [
      "return", "case", "throw", "new", "typeof", "void", "delete", "in", "instanceof",
      "of", "await", "yield", "else", "do",
    ] {
    if match_js_kw(text, pos, kw) {
      return true
    }
  }
  false
}

///|
fn scan_js_regex(text : String, start : Int32) -> (Int32, Bool) {
  let len = text.length()
  let mut j = start + 1
  let mut in_class = false
  while j < len {
    let c = text.code_unit_at(j).to_int()
    if is_line_terminator(c) {
      return (j, false)
    }
    if c == 92 {
      if j + 1 >= len || is_line_terminator(text.code_unit_at(j + 1).to_int()) {
        return (j + 1, false)
      }
      j += 2
      continue
    }
    if c == 91 {
      in_class = true
    } else if c == 93 {
      in_class = false
    } else if c == 47 && !in_class {
      j += 1
      while j < len {
        let fc = text.code_unit_at(j).to_int()
        if (fc >= 65 && fc <= 90) || (fc >= 97 && fc <= 122) {
          j += 1
        } else {
          break
        }
      }
      return (j, true)
    }
    j += 1
  }
  (j, false)
}

///|
fn is_ident_start(cu : Int32) -> Bool {
  (cu >= 65 && cu <= 90) || (cu >= 97 && cu <= 122) || cu == 95 || cu == 36
}

///|
fn scan_js_range(
  text : String,
  start : Int32,
  stop_on_brace : Bool,
  out : Array[String],
) -> Int32 raise {
  let len = text.length()
  let mut i = start
  let mut brace_depth = 0
  let mut allow_regex = true
  let mut after_dot = false
  while i < len {
    i = skip_js_ws_comments(text, i)
    if i >= len {
      break
    }
    let cu = text.code_unit_at(i).to_int()
    let was_dot = after_dot
    after_dot = false
    if stop_on_brace {
      if cu == 123 {
        brace_depth += 1
        allow_regex = true
        i += 1
        continue
      }
      if cu == 125 {
        if brace_depth == 0 {
          return i + 1
        }
        brace_depth -= 1
        allow_regex = false
        i += 1
        continue
      }
    }
    if cu == 47 && allow_regex {
      let (next, ok) = scan_js_regex(text, i)
      if ok {
        i = next
        allow_regex = false
        continue
      }
    }
    if cu == 34 || cu == 39 {
      let (_, next, closed, _) = read_js_string(text, i, cu)
      guard closed else {
        fail("Failed to parse JS string literal during dependency audit")
      }
      i = next
      allow_regex = false
      continue
    }
    if cu == 96 {
      i = scan_js_template(text, i, out)
      allow_regex = false
      continue
    }
    if !was_dot && match_js_kw(text, i, "from") {
      let after = skip_js_ws_comments(text, i + 4)
      if after < len {
        let q = text.code_unit_at(after).to_int()
        if q == 34 || q == 39 {
          let (spec, next, closed, valid_spec) = read_js_string(text, after, q)
          guard closed && valid_spec else {
            fail("Failed to decode JS module specifier after 'from'")
          }
          out.push(spec)
          i = next
          allow_regex = false
          continue
        }
      }
    } else if !was_dot && match_js_kw(text, i, "import") {
      let after = skip_js_ws_comments(text, i + 6)
      if after < len {
        let q = text.code_unit_at(after).to_int()
        if q == 34 || q == 39 {
          let (spec, next, closed, valid_spec) = read_js_string(text, after, q)
          guard closed && valid_spec else {
            fail("Failed to decode JS side-effect import specifier")
          }
          out.push(spec)
          i = next
          allow_regex = false
          continue
        } else if q == 40 {
          let arg = skip_js_ws_comments(text, after + 1)
          if arg < len {
            let aq = text.code_unit_at(arg).to_int()
            if aq == 34 || aq == 39 {
              let (spec, next, closed, valid_spec) = read_js_string(
                text, arg, aq,
              )
              guard closed && valid_spec else {
                fail("Failed to decode JS dynamic import specifier")
              }
              out.push(spec)
              i = next
              allow_regex = false
              continue
            }
          }
        }
      }
    }
    if is_ident_start(cu) {
      let kw_regex = !was_dot && is_regex_preceding_kw(text, i)
      i += 1
      while i < len && is_ident_char(text.code_unit_at(i).to_int()) {
        i += 1
      }
      allow_regex = kw_regex
      continue
    }
    if cu == 46 {
      if i + 2 < len &&
        text.code_unit_at(i + 1).to_int() == 46 &&
        text.code_unit_at(i + 2).to_int() == 46 {
        // Spread/rest `...` is not member access, so keep `after_dot = false`.
        allow_regex = true
        i += 3
        continue
      }
      after_dot = true
      allow_regex = false
      i += 1
      continue
    }
    if cu >= 48 && cu <= 57 {
      i += 1
      while i < len && is_ident_char(text.code_unit_at(i).to_int()) {
        i += 1
      }
      allow_regex = false
      continue
    }
    if (cu == 43 || cu == 45) &&
      i + 1 < len &&
      text.code_unit_at(i + 1).to_int() == cu {
      // Preserve `allow_regex`: postfix `++`/`--` yields a value (next `/` is division),
      // while prefix `++`/`--` leaves `allow_regex` true.
      i += 2
      continue
    }
    allow_regex = cu == 40 ||
      cu == 91 ||
      cu == 123 ||
      cu == 44 ||
      cu == 59 ||
      cu == 58 ||
      cu == 63 ||
      cu == 33 ||
      cu == 61 ||
      cu == 38 ||
      cu == 124 ||
      cu == 94 ||
      cu == 126 ||
      cu == 43 ||
      cu == 45 ||
      cu == 42 ||
      cu == 37 ||
      cu == 60 ||
      cu == 62
    i += 1
  }
  if stop_on_brace {
    fail("Unterminated JS template interpolation expression")
  }
  i
}

///|
fn extract_module_specifiers(text : String) -> Array[String] raise {
  let out : Array[String] = []
  let _ = scan_js_range(text, 0, false, out)
  out
}
