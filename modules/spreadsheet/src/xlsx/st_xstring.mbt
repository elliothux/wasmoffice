///|
/// ECMA-376 SpreadsheetML `ST_Xstring` single-pass `_xHHHH_` escape and unescape codecs.

///|
fn is_ascii_hex_digit(cu : UInt16) -> Bool {
  (cu >= '0' && cu <= '9') ||
  (cu >= 'a' && cu <= 'f') ||
  (cu >= 'A' && cu <= 'F')
}

///|
fn ascii_hex_value(cu : UInt16) -> Int32 {
  if cu >= '0' && cu <= '9' {
    cu.to_int() - '0'.to_int()
  } else if cu >= 'a' && cu <= 'f' {
    10 + cu.to_int() - 'a'.to_int()
  } else {
    10 + cu.to_int() - 'A'.to_int()
  }
}

///|
fn match_xstring_escape(s : String, i : Int32) -> Int32? {
  if i + 6 >= s.length() {
    return None
  }
  if s[i] != '_' || s[i + 1] != 'x' || s[i + 6] != '_' {
    return None
  }
  let h0 = s[i + 2]
  let h1 = s[i + 3]
  let h2 = s[i + 4]
  let h3 = s[i + 5]
  if !is_ascii_hex_digit(h0) ||
    !is_ascii_hex_digit(h1) ||
    !is_ascii_hex_digit(h2) ||
    !is_ascii_hex_digit(h3) {
    return None
  }
  Some(
    (ascii_hex_value(h0) << 12) |
    (ascii_hex_value(h1) << 8) |
    (ascii_hex_value(h2) << 4) |
    ascii_hex_value(h3),
  )
}

///|
fn is_xstring_escaped_control(code : Int32) -> Bool {
  code == 0x000d ||
  (code < 0x0020 && code != 0x0009 && code != 0x000a) ||
  code == 0xfffe ||
  code == 0xffff
}

///|
fn match_xstring_escape_boundary(s : String, i : Int32) -> Bool {
  if i + 6 >= s.length() {
    return false
  }
  if s[i] != '_' || s[i + 1] != 'x' {
    return false
  }
  if !is_ascii_hex_digit(s[i + 2]) ||
    !is_ascii_hex_digit(s[i + 3]) ||
    !is_ascii_hex_digit(s[i + 4]) ||
    !is_ascii_hex_digit(s[i + 5]) {
    return false
  }
  let boundary = s[i + 6]
  boundary == '_' || is_xstring_escaped_control(boundary.to_int())
}

///|
fn write_hex_nibble_upper(out : StringBuilder, nibble : Int32) -> Unit {
  let code = if nibble < 10 { 0x30 + nibble } else { 0x41 + (nibble - 10) }
  out.write_char(Int32::unsafe_to_char(code))
}

///|
fn write_xstring_escape_code(out : StringBuilder, code : Int32) -> Unit {
  out.write_string("_x")
  write_hex_nibble_upper(out, (code >> 12) & 0x0f)
  write_hex_nibble_upper(out, (code >> 8) & 0x0f)
  write_hex_nibble_upper(out, (code >> 4) & 0x0f)
  write_hex_nibble_upper(out, code & 0x0f)
  out.write_char('_')
}

///|
fn write_utf16_scalar_or_unit(
  out : StringBuilder,
  text : String,
  i : Int32,
) -> Int32 {
  let len = text.length()
  let code = text[i].to_int()
  if code >= 0xd800 && code <= 0xdbff && i + 1 < len {
    let next = text[i + 1].to_int()
    if next >= 0xdc00 && next <= 0xdfff {
      let scalar = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00)
      out.write_char(Int32::unsafe_to_char(scalar))
      return i + 2
    }
  }
  out.write_char(Int32::unsafe_to_char(code))
  i + 1
}

///|
/// Decode ECMA-376 SpreadsheetML `_xHHHH_` escapes in a single non-recursive pass.
/// Valid escaped UTF-16 surrogate pairs (`_xD800_.._xDBFF_` followed by `_xDC00_.._xDFFF_`)
/// combine into one Unicode scalar; lone escaped surrogates remain literal.
pub fn unescape_xstring(raw : String) -> String {
  if raw.find("_x") is None {
    return raw
  }
  let len = raw.length()
  let out = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    match match_xstring_escape(raw, i) {
      Some(code) =>
        if code >= 0xd800 && code <= 0xdbff {
          match match_xstring_escape(raw, i + 7) {
            Some(lo) if lo >= 0xdc00 && lo <= 0xdfff => {
              let scalar = 0x10000 + ((code - 0xd800) << 10) + (lo - 0xdc00)
              out.write_char(Int32::unsafe_to_char(scalar))
              i += 14
            }
            _ => {
              out.write_view(raw[i:i + 7])
              i += 7
            }
          }
        } else if code >= 0xdc00 && code <= 0xdfff {
          out.write_view(raw[i:i + 7])
          i += 7
        } else {
          out.write_char(Int32::unsafe_to_char(code))
          i += 7
        }
      None => i = write_utf16_scalar_or_unit(out, raw, i)
    }
  }
  out.to_string()
}

///|
/// Encode text as an ECMA-376 SpreadsheetML `ST_Xstring` in a single pass.
/// Any literal `_xHHHH` followed by `_` or an escaped control character emits `_x005F_`
/// and advances by 1 code unit so output-boundary sequences round-trip bijectively
/// through `unescape_xstring`.
pub fn escape_xstring(text : String) -> String {
  let len = text.length()
  let mut needs_escape = false
  for i in 0..<len {
    if is_xstring_escaped_control(text[i].to_int()) ||
      match_xstring_escape_boundary(text, i) {
      needs_escape = true
      break
    }
  }
  if !needs_escape {
    return text
  }
  let out = StringBuilder(capacity=len + 7)
  let mut i = 0
  while i < len {
    if match_xstring_escape_boundary(text, i) {
      out.write_string("_x005F_")
      i += 1
    } else if is_xstring_escaped_control(text[i].to_int()) {
      write_xstring_escape_code(out, text[i].to_int())
      i += 1
    } else {
      i = write_utf16_scalar_or_unit(out, text, i)
    }
  }
  out.to_string()
}
