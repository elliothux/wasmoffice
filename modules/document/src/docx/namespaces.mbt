///|
/// Canonical OOXML namespace URIs, MCE support set, and settings protection inspection.

///|
const W_NS : String = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"

///|
const M_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/math"

///|
const R_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const XML_NS : String = "http://www.w3.org/XML/1998/namespace"

///|
const OFFICE_DOC_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"

///|
const SETTINGS_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings"

///|
const IMAGE_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"

///|
const MEDIA_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/media"

///|
const CUSTOM_XML_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXml"

///|
const STYLES_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"

///|
const FOOTNOTES_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footnotes"

///|
const HEADER_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/header"

///|
const FOOTER_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer"

///|
const COMMENTS_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments"

///|
const COMMENTS_CONTENT_TYPE : String = "application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml"

///|
const RELATIONSHIPS_NS : String = "http://schemas.openxmlformats.org/package/2006/relationships"

///|
const WP_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing"

///|
fn supported_docx_namespaces() -> Array[String] {
  [
    W_NS,
    "http://schemas.openxmlformats.org/drawingml/2006/main",
    "http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing",
    "http://schemas.openxmlformats.org/drawingml/2006/picture",
    "http://schemas.openxmlformats.org/drawingml/2006/chart",
    "http://schemas.openxmlformats.org/drawingml/2006/diagram",
    "http://schemas.openxmlformats.org/drawingml/2006/compatibility",
    "http://schemas.openxmlformats.org/drawingml/2006/lockedCanvas",
    R_NS,
    @xml.MCE_NAMESPACE_URI,
    M_NS,
    "urn:schemas-microsoft-com:vml",
    "urn:schemas-microsoft-com:office:office",
    "urn:schemas-microsoft-com:office:word",
    XML_NS,
  ]
}

///|
fn is_w(node : @xml.XmlNode, local_name : String) -> Bool {
  node.local_name == local_name && node.canonical_namespace_uri() == W_NS
}

///|
fn is_m(node : @xml.XmlNode, local_name : String) -> Bool {
  node.local_name == local_name && node.canonical_namespace_uri() == M_NS
}

///|
fn is_mce(node : @xml.XmlNode, local_name : String) -> Bool {
  node.local_name == local_name && node.namespace_uri == @xml.MCE_NAMESPACE_URI
}

///|
fn attr_ooxml(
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
fn attr_ooxml_or_unqualified(
  node : @xml.XmlNode,
  local_name : String,
  canonical_ns : String,
) -> String? {
  match attr_ooxml(node, local_name, canonical_ns) {
    Some(v) => Some(v)
    None => node.attribute(local_name)
  }
}

///|
fn is_known_docx_element_ns(canonical_uri : String) -> Bool {
  for ns in supported_docx_namespaces() {
    if canonical_uri == ns {
      return true
    }
  }
  false
}

///|
fn is_known_docx_attr_ns(canonical_uri : String) -> Bool {
  canonical_uri.is_empty() || is_known_docx_element_ns(canonical_uri)
}

///|
fn count_unknown_attrs(node : @xml.XmlNode) -> Int32 {
  let mut count = 0
  for attr in node.attributes {
    let canonical = @xml.normalize_ooxml_uri(attr.namespace_uri)
    if !is_known_docx_attr_ns(canonical) {
      count += 1
    }
  }
  count
}

///|
fn is_standard_part_name(name : String) -> Bool {
  let lower = name.to_lower()
  if lower == "[content_types].xml" ||
    lower.has_suffix(".rels") ||
    lower.has_prefix("docprops/") ||
    lower.has_prefix("customxml/") {
    return true
  }
  if lower.has_prefix("word/") {
    let rest = lower[5:].to_owned()
    return rest == "document.xml" ||
      rest == "settings.xml" ||
      rest == "websettings.xml" ||
      rest == "styles.xml" ||
      rest == "styleswitheffects.xml" ||
      rest == "numbering.xml" ||
      rest == "fonttable.xml" ||
      rest == "footnotes.xml" ||
      rest == "endnotes.xml" ||
      rest == "comments.xml" ||
      rest == "commentsextended.xml" ||
      rest == "commentsids.xml" ||
      rest == "people.xml" ||
      rest.has_prefix("header") ||
      rest.has_prefix("footer") ||
      rest.has_prefix("theme/") ||
      rest.has_prefix("media/") ||
      rest.has_prefix("embeddings/") ||
      rest.has_prefix("charts/") ||
      rest.has_prefix("diagrams/")
  }
  false
}

///|
fn classify_field_instruction(
  raw_instr : String,
) -> (@model.ProtectedSpanKind, String) {
  let trimmed = raw_instr.trim().to_owned()
  let upper = trimmed.to_upper()
  let label = if trimmed.is_empty() { "FIELD" } else { trimmed }
  if upper.has_prefix("CITATION") {
    (@model.Citation, label)
  } else if upper.has_prefix("BIBLIOGRAPHY") {
    (@model.Bibliography, label)
  } else if upper.has_prefix("TOC") {
    (@model.Toc, label)
  } else if upper.has_prefix("PAGE") || upper.has_prefix("NUMPAGES") {
    (@model.PageNumber, label)
  } else {
    (@model.Field, label)
  }
}

///|
fn inspect_settings_protection(
  settings_doc : @xml.XmlDocument,
  supported_uris : Array[String],
) -> (Bool, String?, String?) raise @base.CoreError {
  @xml.check_document_must_understand(settings_doc, supported_uris)
  let root = settings_doc.root()
  if !is_w(root, "settings") {
    return (false, None, None)
  }
  let children = @xml.effective_children(settings_doc, root.id, supported_uris)
  for cid in children {
    let node = settings_doc.nodes()[cid]
    if is_w(node, "documentProtection") {
      let enforcement = attr_ooxml_or_unqualified(node, "enforcement", W_NS)
      let enforced = match enforcement {
        Some(val) => {
          let lower = val.trim().to_owned().to_lower()
          lower == "1" || lower == "true" || lower == "on"
        }
        None => false
      }
      if enforced {
        let edit_mode = attr_ooxml_or_unqualified(node, "edit", W_NS)
        let reason = match edit_mode {
          Some(mode) => "w:documentProtection enforced (edit=\{mode})"
          None => "w:documentProtection enforced"
        }
        return (true, edit_mode, Some(reason))
      }
    }
  }
  (false, None, None)
}

///|
fn hex_u32(value : UInt32) -> String {
  let buf = StringBuilder()
  for shift in [28, 24, 20, 16, 12, 8, 4, 0] {
    let n = (value >> shift) & 0xfU
    let ch = if n < 10U {
      ('0'.to_int() + n.reinterpret_as_int()).unsafe_to_char()
    } else {
      ('a'.to_int() + (n.reinterpret_as_int() - 10)).unsafe_to_char()
    }
    buf.write_char(ch)
  }
  buf.to_string()
}
