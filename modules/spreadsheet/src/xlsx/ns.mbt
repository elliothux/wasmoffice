///|
/// SpreadsheetML OOXML namespace constants, MCE allowlist, and XML scalar helpers.

///|
pub const SPREADSHEETML_NS : String = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

///|
pub const REL_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
pub const OFFICE_DOC_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"

///|
pub const WORKSHEET_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet"

///|
pub const CHARTSHEET_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chartsheet"

///|
pub const DIALOGSHEET_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/dialogsheet"

///|
pub const MACROSHEET_REL : String = "http://schemas.microsoft.com/office/2006/relationships/xlMacrosheet"

///|
pub const SHARED_STRINGS_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings"

///|
pub const STYLES_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"

///|
pub const CHART_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
pub const XML_NS : String = "http://www.w3.org/XML/1998/namespace"

///|
/// Supported Transitional and Strict OOXML namespace URIs for MCE evaluation.
pub fn supported_ooxml_uris() -> Array[String] {
  [
    "http://schemas.openxmlformats.org/spreadsheetml/2006/main",
    "http://purl.oclc.org/ooxml/spreadsheetml/main",
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
    "http://purl.oclc.org/ooxml/officeDocument/relationships",
    "http://schemas.openxmlformats.org/markup-compatibility/2006",
    "http://schemas.openxmlformats.org/drawingml/2006/main",
    "http://purl.oclc.org/ooxml/drawingml/main",
    "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing",
    "http://purl.oclc.org/ooxml/drawingml/spreadsheetDrawing",
    "http://schemas.openxmlformats.org/drawingml/2006/chart",
    "http://purl.oclc.org/ooxml/drawingml/chart",
    XML_NS,
  ]
}

///|
fn element_prefix(node : @xml.XmlNode) -> String {
  match node.prefix {
    Some(p) => p + ":"
    None => ""
  }
}

///|
fn is_xml_bool_true(value : String?) -> Bool {
  match value {
    Some("1") | Some("true") => true
    _ => false
  }
}

///|
fn is_xml_bool_false(value : String?) -> Bool {
  match value {
    Some("0") | Some("false") => true
    _ => false
  }
}

///|
fn parse_xml_bool_strict(value : String) -> Bool raise @base.CoreError {
  match value {
    "1" | "true" => true
    "0" | "false" => false
    _ =>
      raise @base.InvalidTarget(
        reason="invalid SpreadsheetML boolean cell value: \{value}",
      )
  }
}

///|
fn parse_non_negative_int(
  raw : String,
  label : String,
) -> Int32 raise @base.CoreError {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    raise @base.InvalidTarget(reason="empty integer for \{label}")
  }
  let parsed = @string.parse_int(trimmed[:]) catch {
    _ =>
      raise @base.InvalidTarget(reason="invalid integer for \{label}: \{raw}")
  }
  guard parsed >= 0 else {
    raise @base.InvalidTarget(reason="negative integer for \{label}: \{raw}")
  }
  parsed
}

///|
fn parse_non_negative_int64(
  raw : String,
  label : String,
) -> Int64 raise @base.CoreError {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    raise @base.InvalidTarget(reason="empty integer for \{label}")
  }
  let mut acc = 0L
  let max_div10 = 922337203685477580L
  for i in 0..<trimmed.length() {
    let cu = trimmed[i].to_int()
    if cu < '0'.to_int() || cu > '9'.to_int() {
      raise @base.InvalidTarget(reason="invalid integer for \{label}: \{raw}")
    }
    let digit = (cu - '0'.to_int()).to_int64()
    if acc > max_div10 || (acc == max_div10 && digit > 7L) {
      raise @base.InvalidTarget(reason="integer overflow for \{label}: \{raw}")
    }
    acc = acc * 10L + digit
  }
  acc
}

///|
fn parse_finite_double(raw : String) -> Double raise @base.CoreError {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else {
    raise @base.InvalidTarget(reason="empty numeric cell value")
  }
  let parsed = @string.parse_double(trimmed[:]) catch {
    _ => raise @base.InvalidTarget(reason="invalid numeric cell value: \{raw}")
  }
  guard !parsed.is_nan() && !parsed.is_inf() else {
    raise @base.InvalidTarget(reason="non-finite numeric cell value: \{raw}")
  }
  parsed
}

///|
fn find_attr_canonical_ns(
  node : @xml.XmlNode,
  local_name : String,
  canonical_ns : String,
) -> String? {
  for attr in node.attributes {
    if attr.local_name == local_name &&
      @xml.normalize_ooxml_uri(attr.namespace_uri) == canonical_ns {
      return Some(attr.value)
    }
  }
  None
}

///|
fn find_effective_child(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  local_name : String,
  supported : Array[String],
) -> Int32? raise @base.CoreError {
  for cid in @xml.effective_children(doc, parent_id, supported) {
    let child = doc.node(cid).unwrap()
    if child.local_name == local_name &&
      child.canonical_namespace_uri() == SPREADSHEETML_NS {
      return Some(cid)
    }
  }
  None
}

///|
fn extract_text_item(
  doc : @xml.XmlDocument,
  item_id : Int32,
  supported : Array[String],
) -> String raise @base.CoreError {
  let out = StringBuilder()
  for cid in @xml.effective_children(doc, item_id, supported) {
    let child = doc.node(cid).unwrap()
    if child.canonical_namespace_uri() != SPREADSHEETML_NS {
      continue
    }
    if child.local_name == "t" {
      out.write_string(unescape_xstring(child.text))
    } else if child.local_name == "r" {
      for rcid in @xml.effective_children(doc, cid, supported) {
        let rchild = doc.node(rcid).unwrap()
        if rchild.local_name == "t" &&
          rchild.canonical_namespace_uri() == SPREADSHEETML_NS {
          out.write_string(unescape_xstring(rchild.text))
        }
      }
    }
  }
  out.to_string()
}

///|
fn needs_xml_space_preserve(text : String) -> Bool {
  if text.is_empty() {
    return false
  }
  if text[0] == ' ' || text[text.length() - 1] == ' ' {
    return true
  }
  for i in 0..<text.length() {
    let cu = text[i]
    if cu == '\t' || cu == '\r' || cu == '\n' {
      return true
    }
    if cu == ' ' && i + 1 < text.length() && text[i + 1] == ' ' {
      return true
    }
  }
  false
}

///|
fn utf8_decl_patch(doc : @xml.XmlDocument) -> @xml.XmlPatch? {
  let decl_end = doc.declaration_end()
  if decl_end <= 0 {
    return None
  }
  match doc.encoding() {
    Utf8 | Utf8Bom | Ascii => return None
    Utf16Le | Utf16Be | Iso88591 | Windows1252 => ()
  }
  let decl = doc.source()[0:decl_end].to_owned()
  match decl.find("encoding") {
    None => None
    Some(enc_idx) => {
      let rest = decl[enc_idx:].to_owned()
      match rest.find("=") {
        None => None
        Some(eq_rel) => {
          let mut i = enc_idx + eq_rel + 1
          while i < decl.length() &&
                (
                  decl[i] == ' ' ||
                  decl[i] == '\t' ||
                  decl[i] == '\r' ||
                  decl[i] == '\n'
                ) {
            i += 1
          }
          if i >= decl.length() || (decl[i] != '"' && decl[i] != '\'') {
            return None
          }
          let q = decl[i]
          let val_start = i + 1
          let mut val_end = val_start
          while val_end < decl.length() && decl[val_end] != q {
            val_end += 1
          }
          if val_end >= decl.length() {
            return None
          }
          Some(
            @xml.XmlPatch::new(
              start=val_start,
              end=val_end,
              replacement="UTF-8",
            ),
          )
        }
      }
    }
  }
}
