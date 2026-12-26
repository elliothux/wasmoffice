///|
/// Decodes standard Base64 payload bytes, ignoring ASCII whitespace.
pub fn decode_base64(input : String) -> Bytes {
  let out : Array[Byte] = []
  let mut buf = 0
  let mut bits = 0
  for i = 0; i < input.length(); i = i + 1 {
    let c = input[i].to_int()
    if c == ' '.to_int() ||
      c == '\t'.to_int() ||
      c == '\r'.to_int() ||
      c == '\n'.to_int() {
      continue
    }
    if c == '='.to_int() {
      break
    }
    let val = if c >= 'A'.to_int() && c <= 'Z'.to_int() {
      c - 'A'.to_int()
    } else if c >= 'a'.to_int() && c <= 'z'.to_int() {
      c - 'a'.to_int() + 26
    } else if c >= '0'.to_int() && c <= '9'.to_int() {
      c - '0'.to_int() + 52
    } else if c == '+'.to_int() || c == '-'.to_int() {
      62
    } else if c == '/'.to_int() || c == '_'.to_int() {
      63
    } else {
      continue
    }
    buf = (buf << 6) | val
    bits += 6
    if bits >= 8 {
      bits -= 8
      out.push(((buf >> bits) & 0xff).to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
fn hex_nibble(ch : Int32) -> Int32 {
  if ch >= '0'.to_int() && ch <= '9'.to_int() {
    ch - '0'.to_int()
  } else if ch >= 'A'.to_int() && ch <= 'F'.to_int() {
    ch - 'A'.to_int() + 10
  } else if ch >= 'a'.to_int() && ch <= 'f'.to_int() {
    ch - 'a'.to_int() + 10
  } else {
    -1
  }
}

///|
/// Decodes RFC 2045 quoted-printable content bytes.
pub fn decode_quoted_printable(
  input : BytesView,
  header_mode~ : Bool = false,
) -> Bytes {
  let out : Array[Byte] = []
  let len = input.length()
  let mut i = 0
  while i < len {
    let b = input[i]
    if header_mode && b == b'_' {
      out.push(b' ')
      i += 1
      continue
    }
    if b == b'=' {
      if i + 1 < len && input[i + 1] == b'\n' {
        i += 2
        continue
      }
      if i + 2 < len && input[i + 1] == b'\r' && input[i + 2] == b'\n' {
        i += 3
        continue
      }
      if i + 2 < len {
        let hi = hex_nibble(input[i + 1].to_int())
        let lo = hex_nibble(input[i + 2].to_int())
        if hi >= 0 && lo >= 0 {
          out.push(((hi << 4) | lo).to_byte())
          i += 3
          continue
        }
      }
    }
    out.push(b)
    i += 1
  }
  Bytes::from_array(out)
}

///|
fn win1252_char(byte : Int32) -> Char {
  match byte {
    0x80 => '\u{20AC}'
    0x82 => '\u{201A}'
    0x83 => '\u{0192}'
    0x84 => '\u{201E}'
    0x85 => '\u{2026}'
    0x86 => '\u{2020}'
    0x87 => '\u{2021}'
    0x88 => '\u{02C6}'
    0x89 => '\u{2030}'
    0x8A => '\u{0160}'
    0x8B => '\u{2039}'
    0x8C => '\u{0152}'
    0x8E => '\u{017D}'
    0x91 => '\u{2018}'
    0x92 => '\u{2019}'
    0x93 => '\u{201C}'
    0x94 => '\u{201D}'
    0x95 => '\u{2022}'
    0x96 => '\u{2013}'
    0x97 => '\u{2014}'
    0x98 => '\u{02DC}'
    0x99 => '\u{2122}'
    0x9A => '\u{0161}'
    0x9B => '\u{203A}'
    0x9C => '\u{0153}'
    0x9E => '\u{017E}'
    0x9F => '\u{0178}'
    _ => byte.to_char().unwrap_or('\u{FFFD}')
  }
}

///|
/// Decodes bytes under UTF-8, US-ASCII, ISO-8859-1, or Windows-1252.
/// Returns `(decoded_text, had_fallback_warning)`.
pub fn decode_charset(bytes : Bytes, charset : String) -> (String, Bool) {
  let cs = charset.trim(chars=" \t\r\n\"").to_owned().to_lower()
  if cs == "iso-8859-1" || cs == "latin1" || cs == "latin-1" {
    let out = StringBuilder()
    for i = 0; i < bytes.length(); i = i + 1 {
      out.write_char(bytes[i].to_int().to_char().unwrap_or('\u{FFFD}'))
    }
    return (out.to_string(), false)
  }
  if cs == "windows-1252" || cs == "cp1252" || cs == "win-1252" {
    let out = StringBuilder()
    for i = 0; i < bytes.length(); i = i + 1 {
      out.write_char(win1252_char(bytes[i].to_int()))
    }
    return (out.to_string(), false)
  }
  let known = cs.is_empty() ||
    cs == "utf-8" ||
    cs == "utf8" ||
    cs == "us-ascii" ||
    cs == "ascii"
  let text = @utf8.decode(bytes[:]) catch {
    _ => {
      // Lossy byte-wise fallback so invalid sequences never crash mail/HTML import.
      let out = StringBuilder()
      for i = 0; i < bytes.length(); i = i + 1 {
        let b = bytes[i].to_int()
        out.write_char(
          if b < 0x80 {
            b.to_char().unwrap()
          } else {
            win1252_char(b)
          },
        )
      }
      return (out.to_string(), true)
    }
  }
  (text, !known)
}

///|
/// Decodes RFC 2047 encoded-words (`=?charset?B/Q?payload?=`) in MIME headers.
pub fn decode_mime_words(header : String) -> String {
  if !header.contains("=?") {
    return header
  }
  let out = StringBuilder()
  let mut cursor = 0
  while cursor < header.length() {
    guard header[cursor:].find("=?") is Some(rel_start) else {
      out.write_string(header[cursor:].to_owned())
      break
    }
    let start = cursor + rel_start
    if start > cursor {
      out.write_string(header[cursor:start].to_owned())
    }
    let rest = header[start + 2:]
    guard rest.find("?") is Some(q1) else {
      out.write_string(header[start:].to_owned())
      break
    }
    let rest2 = rest[q1 + 1:]
    guard rest2.find("?") is Some(q2) else {
      out.write_string(header[start:].to_owned())
      break
    }
    let rest3 = rest2[q2 + 1:]
    guard rest3.find("?=") is Some(end_rel) else {
      out.write_string(header[start:].to_owned())
      break
    }
    let charset = rest[:q1].to_owned()
    let enc = rest2[:q2].to_owned().to_upper()
    let payload = rest3[:end_rel].to_owned()
    let raw_bytes = if enc == "B" {
      decode_base64(payload)
    } else if enc == "Q" {
      decode_quoted_printable(@utf8.encode(payload)[:], header_mode=true)
    } else {
      out.write_string(
        header[start:start + 2 + q1 + 1 + q2 + 1 + end_rel + 2].to_owned(),
      )
      cursor = start + 2 + q1 + 1 + q2 + 1 + end_rel + 2
      continue
    }
    let (decoded, _) = decode_charset(raw_bytes, charset)
    out.write_string(decoded)
    cursor = start + 2 + q1 + 1 + q2 + 1 + end_rel + 2
  }
  out.to_string()
}

///|
/// Splits a raw MIME message into `(headers, body_bytes)`.
pub fn split_mime_message(raw : Bytes) -> (Array[(String, String)], Bytes) {
  let len = raw.length()
  let mut sep = len
  let mut body_start = len
  let mut i = 0
  while i < len {
    if i + 3 < len &&
      raw[i] == b'\r' &&
      raw[i + 1] == b'\n' &&
      raw[i + 2] == b'\r' &&
      raw[i + 3] == b'\n' {
      sep = i
      body_start = i + 4
      break
    }
    if i + 1 < len && raw[i] == b'\n' && raw[i + 1] == b'\n' {
      sep = i
      body_start = i + 2
      break
    }
    i += 1
  }
  let (hdr_text, _) = decode_charset(raw[:sep].to_owned(), "utf-8")
  let headers : Array[(String, String)] = []
  let mut cur_name = ""
  let cur_val = StringBuilder()
  let flush = () => {
    if !cur_name.is_empty() {
      headers.push(
        (cur_name, cur_val.to_string().trim(chars=" \t\r\n").to_owned()),
      )
    }
  }
  for raw_line in hdr_text.split("\n") {
    let line = if raw_line.has_suffix("\r") {
      raw_line[:raw_line.length() - 1]
    } else {
      raw_line
    }
    if line.is_empty() {
      continue
    }
    if (line[0] == ' ' || line[0] == '\t') && !cur_name.is_empty() {
      cur_val.write_char(' ')
      cur_val.write_string(line.trim(chars=" \t").to_owned())
      continue
    }
    match line.find(":") {
      Some(colon) if colon > 0 => {
        flush()
        cur_name = line[:colon].trim(chars=" \t").to_owned().to_lower()
        cur_val.reset()
        cur_val.write_string(line[colon + 1:].trim(chars=" \t").to_owned())
      }
      _ => ()
    }
  }
  flush()
  (headers, raw[body_start:].to_owned())
}

///|
/// Parses a MIME header value such as `multipart/related; boundary="abc"` into
/// `(lowercase_main_value, lowercase_param_map)`.
pub fn parse_header_params(value : String) -> (String, Map[String, String]) {
  let params : Map[String, String] = Map([])
  let segments : Array[String] = []
  let buf = StringBuilder()
  let mut in_quote = false
  let mut escaped = false
  for ch in value {
    if escaped {
      buf.write_char(ch)
      escaped = false
      continue
    }
    if ch == '\\' && in_quote {
      escaped = true
      continue
    }
    if ch == '"' {
      in_quote = !in_quote
      continue
    }
    if ch == ';' && !in_quote {
      segments.push(buf.to_string())
      buf.reset()
      continue
    }
    buf.write_char(ch)
  }
  segments.push(buf.to_string())
  let main = if segments.is_empty() {
    ""
  } else {
    segments[0].trim(chars=" \t\r\n").to_owned().to_lower()
  }
  for i = 1; i < segments.length(); i = i + 1 {
    let seg = segments[i]
    match seg.find("=") {
      Some(eq) => {
        let k = seg[:eq].trim(chars=" \t\r\n").to_owned().to_lower()
        let v = seg[eq + 1:].trim(chars=" \t\r\n\"").to_owned()
        if !k.is_empty() {
          params[k] = v
        }
      }
      None => ()
    }
  }
  (main, params)
}

///|
fn find_bytes_from(
  haystack : BytesView,
  needle : BytesView,
  start : Int32,
) -> Int32? {
  let nlen = needle.length()
  if nlen == 0 {
    return Some(start)
  }
  let limit = haystack.length() - nlen
  for i = start; i <= limit; i = i + 1 {
    if haystack[i:i + nlen] == needle {
      return Some(i)
    }
  }
  None
}

///|
/// Splits a MIME multipart body by `boundary` while enforcing `budget.charge_objects`.
pub fn split_mime_multipart(
  body : Bytes,
  boundary : String,
  budget : ImportBudget,
) -> Array[Bytes] raise @failure.Failure {
  let marker = @utf8.encode("--" + boundary)
  let parts : Array[Bytes] = []
  let view = body[:]
  let mut pos = 0
  let mut started = false
  let mut part_start = 0
  while pos < view.length() {
    budget.charge_steps(1, part="mime-multipart")
    guard find_bytes_from(view, marker[:], pos) is Some(hit) else { break }
    let after = hit + marker.length()
    if started {
      let mut end = hit
      if end >= 2 && view[end - 2] == b'\r' && view[end - 1] == b'\n' {
        end -= 2
      } else if end >= 1 && view[end - 1] == b'\n' {
        end -= 1
      }
      if end >= part_start {
        budget.charge_objects(1, part="mime-part")
        parts.push(body[part_start:end].to_owned())
      }
    }
    if after + 1 < view.length() &&
      view[after] == b'-' &&
      view[after + 1] == b'-' {
      break
    }
    let mut next_start = after
    if next_start + 1 < view.length() &&
      view[next_start] == b'\r' &&
      view[next_start + 1] == b'\n' {
      next_start += 2
    } else if next_start < view.length() && view[next_start] == b'\n' {
      next_start += 1
    }
    started = true
    part_start = next_start
    pos = next_start
  }
  parts
}

///|
/// Decodes transfer-encoding (`base64`, `quoted-printable`, `7bit`, `8bit`, `binary`).
pub fn decode_transfer_encoding(raw : Bytes, encoding : String) -> Bytes {
  match encoding.trim(chars=" \t\r\n").to_owned().to_lower() {
    "base64" => {
      let (text, _) = decode_charset(raw, "us-ascii")
      decode_base64(text)
    }
    "quoted-printable" => decode_quoted_printable(raw[:])
    _ => raw
  }
}
