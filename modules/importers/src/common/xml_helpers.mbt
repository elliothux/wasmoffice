///|
/// Looks up an attribute by local name regardless of XML namespace prefix/URI.
pub fn xml_attr(node : @xml.Node, local_name : String) -> String? {
  for attr in node.attributes {
    if attr.name == local_name {
      return Some(attr.value)
    }
  }
  None
}

///|
/// Returns direct child element nodes of `parent_id` in document order.
pub fn xml_children(doc : @xml.Document, parent_id : Int32) -> Array[@xml.Node] {
  let result : Array[@xml.Node] = []
  let nodes = doc.nodes()
  for i = parent_id + 1; i < nodes.length(); i = i + 1 {
    let n = nodes[i]
    if n.parent == parent_id {
      result.push(n)
    }
  }
  result
}

///|
/// Returns the first direct child element with matching local name.
pub fn xml_first_child(
  doc : @xml.Document,
  parent_id : Int32,
  local_name : String,
) -> @xml.Node? {
  let nodes = doc.nodes()
  for i = parent_id + 1; i < nodes.length(); i = i + 1 {
    let n = nodes[i]
    if n.parent == parent_id && n.name == local_name {
      return Some(n)
    }
  }
  None
}

///|
/// Decodes standard XML character references and named entities in raw markup slices.
pub fn decode_xml_entities(raw : StringView) -> String {
  if !raw.contains("&") {
    return raw.to_owned()
  }
  let out = StringBuilder()
  let len = raw.length()
  let mut i = 0
  while i < len {
    if raw[i] == '&' {
      match raw[i:].find(";") {
        Some(rel) if rel > 1 && rel <= 12 => {
          let ent = raw[i + 1:i + rel].to_owned()
          let decoded = match ent {
            "amp" => Some("&")
            "lt" => Some("<")
            "gt" => Some(">")
            "quot" => Some("\"")
            "apos" => Some("'")
            "nbsp" => Some("\u{00a0}")
            _ if ent.has_prefix("#x") || ent.has_prefix("#X") =>
              parse_hex_u32(ent[2:])
              .bind(v => v.to_char())
              .map(c => c.to_string())
            _ if ent.has_prefix("#") =>
              parse_dec_u32(ent[1:])
              .bind(v => v.to_char())
              .map(c => c.to_string())
            _ => None
          }
          if decoded is Some(text) {
            out.write_string(text)
            i += rel + 1
            continue
          }
        }
        _ => ()
      }
    }
    if raw.get_char(i) is Some(ch) {
      out.write_char(ch)
      i += if ch.to_int() > 0xffff { 2 } else { 1 }
    } else {
      i += 1
    }
  }
  out.to_string()
}

///|
fn write_raw_xml_text(out : StringBuilder, raw : StringView) -> Unit {
  let len = raw.length()
  let mut i = 0
  while i < len {
    let rest = raw[i:]
    if rest.has_prefix("<!--") {
      match rest.find("-->") {
        Some(end) => {
          i += end + 3
          continue
        }
        None => break
      }
    }
    if rest.has_prefix("<![CDATA[") {
      match rest.find("]]>") {
        Some(end) => {
          out.write_string(rest[9:end].to_owned())
          i += end + 3
          continue
        }
        None => break
      }
    }
    if rest.has_prefix("<?") {
      match rest.find("?>") {
        Some(end) => {
          i += end + 2
          continue
        }
        None => break
      }
    }
    match rest.find("<") {
      Some(rel) => {
        if rel > 0 {
          out.write_string(decode_xml_entities(rest[:rel]))
        }
        i += rel + 1
      }
      None => {
        out.write_string(decode_xml_entities(rest))
        break
      }
    }
  }
}

///|
/// Iterates interleaved text pieces and direct child elements inside `node` in source order.
pub fn xml_mixed_parts(
  doc : @xml.Document,
  node : @xml.Node,
) -> Array[(String?, @xml.Node?)] {
  if node.empty || node.closing_start <= node.opening_end {
    return []
  }
  let parts : Array[(String?, @xml.Node?)] = []
  let children = xml_children(doc, node.id)
  let mut cursor = node.opening_end
  for child in children {
    if child.start > cursor {
      let buf = StringBuilder()
      write_raw_xml_text(buf, doc.source_view(cursor, child.start))
      let text = buf.to_string()
      if !text.is_empty() {
        parts.push((Some(text), None))
      }
    }
    parts.push((None, Some(child)))
    cursor = child.end
  }
  if cursor < node.closing_start {
    let buf = StringBuilder()
    write_raw_xml_text(buf, doc.source_view(cursor, node.closing_start))
    let text = buf.to_string()
    if !text.is_empty() {
      parts.push((Some(text), None))
    }
  }
  parts
}

///|
/// Collects all descendant text content of `node` in exact document order.
pub fn xml_collect_text(doc : @xml.Document, node : @xml.Node) -> String {
  let out = StringBuilder()
  for item in xml_mixed_parts(doc, node) {
    match item {
      (Some(t), _) => out.write_string(t)
      (_, Some(child)) => out.write_string(xml_collect_text(doc, child))
      _ => ()
    }
  }
  out.to_string()
}

///|
/// Strips XML-1.0-illegal control characters and escapes text/attribute values safely.
pub fn escape_xml(input : String) -> String {
  let out = StringBuilder()
  for ch in input {
    let cp = ch.to_int()
    if cp == 0x09 ||
      cp == 0x0A ||
      cp == 0x0D ||
      (cp >= 0x20 && cp <= 0xD7FF) ||
      (cp >= 0xE000 && cp <= 0xFFFD) ||
      (cp >= 0x10000 && cp <= 0x10FFFF) {
      match ch {
        '&' => out.write_string("&amp;")
        '<' => out.write_string("&lt;")
        '>' => out.write_string("&gt;")
        '"' => out.write_string("&quot;")
        '\'' => out.write_string("&apos;")
        _ => out.write_char(ch)
      }
    }
  }
  out.to_string()
}

///|
pub fn parse_dec_u32(view : StringView) -> Int32? {
  if view.is_empty() {
    return None
  }
  let mut acc = 0L
  for i = 0; i < view.length(); i = i + 1 {
    let c = view[i].to_int()
    if c < '0'.to_int() || c > '9'.to_int() {
      return None
    }
    acc = acc * 10L + (c - '0'.to_int()).to_int64()
    if acc > 0x10FFFFL {
      return None
    }
  }
  Some(acc.to_int())
}

///|
pub fn parse_hex_u32(view : StringView) -> Int32? {
  if view.is_empty() {
    return None
  }
  let mut acc = 0L
  for i = 0; i < view.length(); i = i + 1 {
    let c = view[i].to_int()
    let d = if c >= '0'.to_int() && c <= '9'.to_int() {
      c - '0'.to_int()
    } else if c >= 'a'.to_int() && c <= 'f'.to_int() {
      c - 'a'.to_int() + 10
    } else if c >= 'A'.to_int() && c <= 'F'.to_int() {
      c - 'A'.to_int() + 10
    } else {
      return None
    }
    acc = acc * 16L + d.to_int64()
    if acc > 0x10FFFFL {
      return None
    }
  }
  Some(acc.to_int())
}

///|
/// Parses a CSS/ODF/OOXML length (cm, mm, in, pt, pc, px, emu) into points.
pub fn parse_length_pt(raw : String) -> Double? {
  let s = raw.trim(chars=" \t\r\n").to_owned().to_lower()
  if s.is_empty() {
    return None
  }
  let units : Array[(String, Double)] = [
    ("emu", 1.0 / 12700.0),
    ("cm", 72.0 / 2.54),
    ("mm", 72.0 / 25.4),
    ("in", 72.0),
    ("pt", 1.0),
    ("pc", 12.0),
    ("px", 0.75),
  ]
  for pair in units {
    let (suffix, scale) = pair
    if s.has_suffix(suffix) {
      let num_str = s[:s.length() - suffix.length()].trim(chars=" \t")
      let v = @string.parse_double(num_str) catch { _ => return None }
      if v.is_nan() || v.is_inf() {
        return None
      }
      return Some(v * scale)
    }
  }
  let v = @string.parse_double(s[:]) catch { _ => return None }
  if v.is_nan() || v.is_inf() {
    None
  } else {
    Some(v)
  }
}

///|
/// Parses a length string into integer EMUs (914400 EMU = 1 inch, 12700 EMU = 1 pt).
pub fn parse_length_emu(raw : String) -> Int64? {
  match parse_length_pt(raw) {
    Some(pt) => {
      let emu = (pt * 12700.0).round()
      if emu.is_nan() || emu.is_inf() || emu < -1.0e15 || emu > 1.0e15 {
        None
      } else {
        Some(emu.to_int64())
      }
    }
    None => None
  }
}

///|
/// Parses a plain decimal integer safely (supports optional leading sign).
pub fn parse_int_safe(raw : String) -> Int32? {
  let s = raw.trim(chars=" \t\r\n")
  if s.is_empty() {
    return None
  }
  let (neg, start) = if s[0] == '-' {
    (true, 1)
  } else if s[0] == '+' {
    (false, 1)
  } else {
    (false, 0)
  }
  if start >= s.length() {
    return None
  }
  let mut acc = 0L
  for i = start; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c < '0'.to_int() || c > '9'.to_int() {
      return None
    }
    acc = acc * 10L + (c - '0'.to_int()).to_int64()
    if acc > 2_147_483_647L {
      return None
    }
  }
  Some(if neg { (-acc).to_int() } else { acc.to_int() })
}

///|
/// Parses a finite floating-point number safely.
pub fn parse_double_safe(raw : String) -> Double? {
  let s = raw.trim(chars=" \t\r\n")
  if s.is_empty() {
    return None
  }
  let v = @string.parse_double(s) catch { _ => return None }
  if v.is_nan() || v.is_inf() {
    None
  } else {
    Some(v)
  }
}

///|
/// Normalizes `#RGB`, `#RRGGBB`, or `RRGGBB` to uppercase 6-digit hex `RRGGBB`.
pub fn normalize_hex_color(raw : String) -> String? {
  let trimmed = raw.trim(chars=" \t\r\n").to_owned()
  let hex = if trimmed.has_prefix("#") {
    trimmed[1:].to_owned()
  } else {
    trimmed
  }
  let expanded = if hex.length() == 3 {
    let r = hex[0:1].to_owned()
    let g = hex[1:2].to_owned()
    let b = hex[2:3].to_owned()
    r + r + g + g + b + b
  } else if hex.length() == 6 {
    hex
  } else {
    return None
  }
  for i = 0; i < 6; i = i + 1 {
    let c = expanded[i].to_int()
    let ok = (c >= '0'.to_int() && c <= '9'.to_int()) ||
      (c >= 'a'.to_int() && c <= 'f'.to_int()) ||
      (c >= 'A'.to_int() && c <= 'F'.to_int())
    if !ok {
      return None
    }
  }
  Some(expanded.to_upper())
}

///|
/// Helper to build a valid ZIP archive byte buffer from named parts while charging output budget.
pub fn build_zip_package(
  parts : Map[String, Bytes],
  budget : ImportBudget,
) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, budget.to_archive_budget())
  defer pkg.close()
  let out = pkg.save(Map([]))
  budget.charge_output(out.length().to_int64())
  out
}
