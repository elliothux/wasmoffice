///|
/// Detected character encoding of raw XML bytes.
#derive(Debug, Eq)
pub(all) enum XmlEncoding {
  Utf8
  Utf8Bom
  Utf16Le
  Utf16Be
  Iso88591
  Windows1252
  Ascii
}

///|
fn is_xml_ws_byte(b : Byte) -> Bool {
  b == 0x20 || b == 0x09 || b == 0x0d || b == 0x0a
}

///|
fn cp1252_to_char(byte : Int32) -> Char? {
  if byte < 0x80 || byte >= 0xa0 {
    return byte.to_char()
  }
  let code = match byte {
    0x80 => 0x20ac
    0x82 => 0x201a
    0x83 => 0x0192
    0x84 => 0x201e
    0x85 => 0x2026
    0x86 => 0x2020
    0x87 => 0x2021
    0x88 => 0x02c6
    0x89 => 0x2030
    0x8a => 0x0160
    0x8b => 0x2039
    0x8c => 0x0152
    0x8e => 0x017d
    0x91 => 0x2018
    0x92 => 0x2019
    0x93 => 0x201c
    0x94 => 0x201d
    0x95 => 0x2022
    0x96 => 0x2013
    0x97 => 0x2014
    0x98 => 0x02dc
    0x99 => 0x2122
    0x9a => 0x0161
    0x9b => 0x203a
    0x9c => 0x0153
    0x9e => 0x017e
    0x9f => 0x0178
    _ => return None
  }
  code.to_char()
}

///|
fn decode_iso8859_1(bytes : BytesView) -> String {
  let out = StringBuilder()
  for b in bytes {
    out.write_char(b.to_int().to_char().unwrap())
  }
  out.to_string()
}

///|
fn decode_windows_1252(bytes : BytesView) -> String raise @base.CoreError {
  let out = StringBuilder()
  for i in 0..<bytes.length() {
    let b = bytes[i].to_int()
    match cp1252_to_char(b) {
      Some(ch) => out.write_char(ch)
      None =>
        raise @base.CorruptFormat(
          part="xml",
          reason="undefined Windows-1252 byte 0x\{b} at offset \{i}",
        )
    }
  }
  out.to_string()
}

///|
fn decode_ascii(bytes : BytesView) -> String raise @base.CoreError {
  let out = StringBuilder()
  for i in 0..<bytes.length() {
    let b = bytes[i].to_int()
    if b >= 0x80 {
      raise @base.CorruptFormat(
        part="xml",
        reason="non-ASCII byte 0x\{b} at offset \{i} in US-ASCII XML",
      )
    }
    out.write_char(b.to_char().unwrap())
  }
  out.to_string()
}

///|
/// Sniff the ASCII `encoding="..."` pseudo-attribute from an 8-bit XML declaration prefix.
fn sniff_decl_encoding(bytes : BytesView) -> String? {
  if bytes.length() < 6 ||
    bytes[0] != 0x3c ||
    bytes[1] != 0x3f ||
    bytes[2] != 0x78 ||
    bytes[3] != 0x6d ||
    bytes[4] != 0x6c ||
    !is_xml_ws_byte(bytes[5]) {
    return None
  }
  let limit = bytes.length().min(256)
  let mut end = -1
  for i in 5..<(limit - 1) {
    if bytes[i] == 0x3f && bytes[i + 1] == 0x3e {
      end = i
      break
    }
  }
  if end < 0 {
    return None
  }
  let prefix = StringBuilder()
  for i in 5..<end {
    let b = bytes[i].to_int()
    if b >= 0x80 {
      return None
    }
    prefix.write_char(b.to_char().unwrap())
  }
  extract_encoding_attr(prefix.to_string())
}

///|
fn extract_encoding_attr(body : String) -> String? {
  let mut i = 0
  let len = body.length()
  while i < len {
    while i < len && is_ws_cu(body[i]) {
      i += 1
    }
    let name_start = i
    while i < len && !is_ws_cu(body[i]) && body[i] != '=' {
      i += 1
    }
    let name = body[name_start:i].to_owned()
    while i < len && is_ws_cu(body[i]) {
      i += 1
    }
    if i >= len || body[i] != '=' {
      return None
    }
    i += 1
    while i < len && is_ws_cu(body[i]) {
      i += 1
    }
    if i >= len || (body[i] != '"' && body[i] != '\'') {
      return None
    }
    let quote = body[i]
    i += 1
    let val_start = i
    while i < len && body[i] != quote {
      i += 1
    }
    if i >= len {
      return None
    }
    let value = body[val_start:i].to_owned()
    i += 1
    if name == "encoding" {
      return Some(value.to_lower())
    }
  }
  None
}

///|
fn is_valid_xml_scalar(code : Int32) -> Bool {
  code == 0x09 ||
  code == 0x0a ||
  code == 0x0d ||
  (code >= 0x20 && code <= 0xd7ff) ||
  (code >= 0xe000 && code <= 0xfffd) ||
  (code >= 0x10000 && code <= 0x10ffff)
}

///|
fn is_high_surrogate_cu(cu : UInt16) -> Bool {
  cu >= 0xd800 && cu <= 0xdbff
}

///|
fn is_low_surrogate_cu(cu : UInt16) -> Bool {
  cu >= 0xdc00 && cu <= 0xdfff
}

///|
/// Return whether `text` contains only valid XML 1.0 characters and well-formed UTF-16 pairs.
pub fn is_valid_xml_text(text : String) -> Bool {
  let len = text.length()
  let mut i = 0
  while i < len {
    let cu = text[i]
    if is_high_surrogate_cu(cu) {
      if i + 1 >= len || !is_low_surrogate_cu(text[i + 1]) {
        return false
      }
      let hi = cu.to_int() - 0xd800
      let lo = text[i + 1].to_int() - 0xdc00
      let scalar = 0x10000 + (hi << 10) + lo
      if !is_valid_xml_scalar(scalar) {
        return false
      }
      i += 2
    } else if is_low_surrogate_cu(cu) {
      return false
    } else {
      if !is_valid_xml_scalar(cu.to_int()) {
        return false
      }
      i += 1
    }
  }
  true
}

///|
/// Decode raw XML bytes into a validated UTF-16 `String`, detecting BOM and XML declaration encoding.
pub fn decode_xml_bytes(
  bytes : Bytes,
) -> (String, XmlEncoding) raise @base.CoreError {
  let view = bytes[:]
  if view.length() >= 3 && view[0] == 0xef && view[1] == 0xbb && view[2] == 0xbf {
    let text = @utf8.decode(view[3:]) catch {
      _ =>
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid UTF-8 XML byte sequence",
        )
    }
    guard is_valid_xml_text(text) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid XML 1.0 character in UTF-8 input",
      )
    }
    check_decl_encoding_compat(text, Utf8Bom)
    return (text, Utf8Bom)
  }
  if view.length() >= 2 && view[0] == 0xff && view[1] == 0xfe {
    let payload = view[2:]
    guard (payload.length() & 1) == 0 else {
      raise @base.CorruptFormat(
        part="xml",
        reason="truncated UTF-16LE XML byte sequence",
      )
    }
    let text = @utf16.decode(payload, endianness=@utf16.Little) catch {
      _ =>
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid UTF-16LE XML surrogate sequence",
        )
    }
    guard is_valid_xml_text(text) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid XML 1.0 character in UTF-16LE input",
      )
    }
    check_decl_encoding_compat(text, Utf16Le)
    return (text, Utf16Le)
  }
  if view.length() >= 2 && view[0] == 0xfe && view[1] == 0xff {
    let payload = view[2:]
    guard (payload.length() & 1) == 0 else {
      raise @base.CorruptFormat(
        part="xml",
        reason="truncated UTF-16BE XML byte sequence",
      )
    }
    let text = @utf16.decode(payload, endianness=@utf16.Big) catch {
      _ =>
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid UTF-16BE XML surrogate sequence",
        )
    }
    guard is_valid_xml_text(text) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid XML 1.0 character in UTF-16BE input",
      )
    }
    check_decl_encoding_compat(text, Utf16Be)
    return (text, Utf16Be)
  }
  if view.length() >= 4 &&
    view[0] == 0x3c &&
    view[1] == 0x00 &&
    view[2] == 0x3f &&
    view[3] == 0x00 {
    guard (view.length() & 1) == 0 else {
      raise @base.CorruptFormat(
        part="xml",
        reason="truncated UTF-16LE XML byte sequence",
      )
    }
    let text = @utf16.decode(view, endianness=@utf16.Little) catch {
      _ =>
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid UTF-16LE XML surrogate sequence",
        )
    }
    guard is_valid_xml_text(text) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid XML 1.0 character in UTF-16LE input",
      )
    }
    check_decl_encoding_compat(text, Utf16Le)
    return (text, Utf16Le)
  }
  if view.length() >= 4 &&
    view[0] == 0x00 &&
    view[1] == 0x3c &&
    view[2] == 0x00 &&
    view[3] == 0x3f {
    guard (view.length() & 1) == 0 else {
      raise @base.CorruptFormat(
        part="xml",
        reason="truncated UTF-16BE XML byte sequence",
      )
    }
    let text = @utf16.decode(view, endianness=@utf16.Big) catch {
      _ =>
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid UTF-16BE XML surrogate sequence",
        )
    }
    guard is_valid_xml_text(text) else {
      raise @base.CorruptFormat(
        part="xml",
        reason="invalid XML 1.0 character in UTF-16BE input",
      )
    }
    check_decl_encoding_compat(text, Utf16Be)
    return (text, Utf16Be)
  }
  let declared = sniff_decl_encoding(view)
  match declared {
    Some("iso-8859-1")
    | Some("iso8859-1")
    | Some("iso_8859-1")
    | Some("latin1")
    | Some("latin-1") => {
      let text = decode_iso8859_1(view)
      guard is_valid_xml_text(text) else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid XML 1.0 character in ISO-8859-1 input",
        )
      }
      (text, Iso88591)
    }
    Some("windows-1252") | Some("cp1252") => {
      let text = decode_windows_1252(view)
      guard is_valid_xml_text(text) else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid XML 1.0 character in Windows-1252 input",
        )
      }
      (text, Windows1252)
    }
    Some("us-ascii") | Some("ascii") => {
      let text = decode_ascii(view)
      guard is_valid_xml_text(text) else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid XML 1.0 character in US-ASCII input",
        )
      }
      (text, Ascii)
    }
    None | Some("utf-8") | Some("utf8") => {
      let text = @utf8.decode(view) catch {
        _ =>
          raise @base.CorruptFormat(
            part="xml",
            reason="invalid UTF-8 XML byte sequence",
          )
      }
      guard is_valid_xml_text(text) else {
        raise @base.CorruptFormat(
          part="xml",
          reason="invalid XML 1.0 character in UTF-8 input",
        )
      }
      (text, Utf8)
    }
    Some(other) =>
      raise @base.UnsupportedConstruct(
        reason="unsupported XML encoding: \{other}",
      )
  }
}

///|
fn check_decl_encoding_compat(
  text : String,
  detected : XmlEncoding,
) -> Unit raise @base.CoreError {
  if !text.has_prefix("<?xml") || text.length() <= 5 || !is_ws_cu(text[5]) {
    return
  }
  guard text.find("?>") is Some(end) else { return }
  match extract_encoding_attr(text[5:end].to_owned()) {
    None => ()
    Some(enc) => {
      let ok = match detected {
        Utf8 | Utf8Bom => enc == "utf-8" || enc == "utf8"
        Utf16Le => enc == "utf-16" || enc == "utf-16le" || enc == "utf16le"
        Utf16Be => enc == "utf-16" || enc == "utf-16be" || enc == "utf16be"
        Iso88591 =>
          enc == "iso-8859-1" ||
          enc == "iso8859-1" ||
          enc == "iso_8859-1" ||
          enc == "latin1" ||
          enc == "latin-1"
        Windows1252 => enc == "windows-1252" || enc == "cp1252"
        Ascii => enc == "us-ascii" || enc == "ascii"
      }
      if !ok {
        raise @base.CorruptFormat(
          part="xml",
          reason="XML declaration encoding '\{enc}' conflicts with detected byte encoding",
        )
      }
    }
  }
}
