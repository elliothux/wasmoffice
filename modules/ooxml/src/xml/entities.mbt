///|
/// Escape XML 1.0 character data (`&`, `<`, `>`, and `\r`).
pub fn escape_xml_text(text : String) -> String raise @base.CoreError {
  guard is_valid_xml_text(text) else {
    raise @base.InvalidTarget(reason="invalid XML 1.0 character in text")
  }
  let out = StringBuilder()
  let len = text.length()
  let mut i = 0
  while i < len {
    let cu = text[i]
    if cu == '&' {
      out.write_string("&amp;")
      i += 1
    } else if cu == '<' {
      out.write_string("&lt;")
      i += 1
    } else if cu == '>' {
      out.write_string("&gt;")
      i += 1
    } else if cu == '\r' {
      out.write_string("&#13;")
      i += 1
    } else if is_high_surrogate_cu(cu) {
      out.write_char(text.get_char(i).unwrap())
      i += 2
    } else {
      out.write_char(cu.to_int().to_char().unwrap())
      i += 1
    }
  }
  out.to_string()
}

///|
/// Escape XML 1.0 attribute value text (`&`, `<`, `>`, `"`, `'`, `\t`, `\n`, `\r`).
pub fn escape_xml_attr(text : String) -> String raise @base.CoreError {
  guard is_valid_xml_text(text) else {
    raise @base.InvalidTarget(reason="invalid XML 1.0 character in attribute")
  }
  let out = StringBuilder()
  let len = text.length()
  let mut i = 0
  while i < len {
    let cu = text[i]
    if cu == '&' {
      out.write_string("&amp;")
      i += 1
    } else if cu == '<' {
      out.write_string("&lt;")
      i += 1
    } else if cu == '>' {
      out.write_string("&gt;")
      i += 1
    } else if cu == '"' {
      out.write_string("&quot;")
      i += 1
    } else if cu == '\'' {
      out.write_string("&apos;")
      i += 1
    } else if cu == '\t' {
      out.write_string("&#9;")
      i += 1
    } else if cu == '\n' {
      out.write_string("&#10;")
      i += 1
    } else if cu == '\r' {
      out.write_string("&#13;")
      i += 1
    } else if is_high_surrogate_cu(cu) {
      out.write_char(text.get_char(i).unwrap())
      i += 2
    } else {
      out.write_char(cu.to_int().to_char().unwrap())
      i += 1
    }
  }
  out.to_string()
}

///|
fn parse_char_ref(entity : StringView) -> Char raise @base.CoreError {
  let (is_hex, digits) = if entity.length() >= 2 &&
    (entity[1] == 'x' || entity[1] == 'X') {
    (true, entity[2:])
  } else {
    (false, entity[1:])
  }
  guard !digits.is_empty() else {
    raise @base.CorruptFormat(
      part="xml",
      reason="empty numeric XML character reference",
    )
  }
  let mut code = 0
  let base_radix = if is_hex { 16 } else { 10 }
  for i in 0..<digits.length() {
    let cu = digits[i]
    let d = if cu >= '0' && cu <= '9' {
      cu.to_int() - 48
    } else if is_hex && cu >= 'a' && cu <= 'f' {
      cu.to_int() - 87
    } else if is_hex && cu >= 'A' && cu <= 'F' {
      cu.to_int() - 55
    } else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid digit in XML character reference",
      )
    }
    if code > (0x10ffff - d) / base_radix {
      raise @base.CorruptFormat(
        part="xml",
        reason="XML character reference out of Unicode range",
      )
    }
    code = code * base_radix + d
  }
  guard is_valid_xml_scalar(code) else {
    raise @base.CorruptFormat(
      part="xml",
      reason="XML character reference resolves to invalid XML 1.0 character: \{code}",
    )
  }
  match code.to_char() {
    Some(ch) => ch
    None =>
      raise @base.CorruptFormat(
        part="xml",
        reason="XML character reference resolves to invalid scalar value: \{code}",
      )
  }
}

///|
/// Unescape XML predefined entities and numeric character references safely (including surrogate pairs).
pub fn unescape_xml(raw : StringView) -> String raise @base.CoreError {
  let out = StringBuilder()
  let len = raw.length()
  let mut i = 0
  while i < len {
    let cu = raw[i]
    if cu == '&' {
      let mut semi = -1
      let mut j = i + 1
      while j < len {
        if raw[j] == ';' {
          semi = j
          break
        }
        j += 1
      }
      guard semi > i + 1 else {
        raise @base.CorruptFormat(
          part="xml",
          reason="unterminated or empty XML entity reference",
        )
      }
      let entity = raw[i + 1:semi]
      if entity == "amp" {
        out.write_char('&')
      } else if entity == "lt" {
        out.write_char('<')
      } else if entity == "gt" {
        out.write_char('>')
      } else if entity == "quot" {
        out.write_char('"')
      } else if entity == "apos" {
        out.write_char('\'')
      } else if entity[0] == '#' {
        out.write_char(parse_char_ref(entity))
      } else {
        raise @base.UnsupportedConstruct(
          reason="unsupported XML entity reference: &\{entity};",
        )
      }
      i = semi + 1
    } else if is_high_surrogate_cu(cu) {
      guard i + 1 < len && is_low_surrogate_cu(raw[i + 1]) else {
        raise @base.CorruptFormat(
          part="xml",
          reason="lone high surrogate in XML text",
        )
      }
      let hi = cu.to_int() - 0xd800
      let lo = raw[i + 1].to_int() - 0xdc00
      let scalar = 0x10000 + (hi << 10) + lo
      guard is_valid_xml_scalar(scalar) else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid supplementary XML character",
        )
      }
      out.write_char(scalar.to_char().unwrap())
      i += 2
    } else if is_low_surrogate_cu(cu) {
      raise @base.CorruptFormat(
        part="xml",
        reason="lone low surrogate in XML text",
      )
    } else {
      out.write_char(cu.to_int().to_char().unwrap())
      i += 1
    }
  }
  out.to_string()
}
