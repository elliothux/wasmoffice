///|
/// Canonical OOXML PresentationML / DrawingML / Chart / Diagram namespaces and XML helpers.

///|
const P_NS : String = "http://schemas.openxmlformats.org/presentationml/2006/main"

///|
const A_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/main"

///|
const R_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const C_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
const DGM_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/diagram"

///|
const PIC_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/picture"

///|
const XML_NS : String = "http://www.w3.org/XML/1998/namespace"

///|
const OFFICE_DOC_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"

///|
const SLIDE_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide"

///|
const SLIDE_LAYOUT_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout"

///|
const SLIDE_MASTER_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster"

///|
const CHART_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart"

///|
const NOTES_SLIDE_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/notesSlide"

///|
const COMMENTS_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/comments"

///|
const THEME_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme"

///|
const IMAGE_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"

///|
const MEDIA_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/media"

///|
const DIAGRAM_DATA_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/diagramData"

///|
const DIAGRAM_DRAWING_REL : String = "http://schemas.microsoft.com/office/2007/relationships/diagramDrawing"

///|
const PACKAGE_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/package"

///|
const OLE_OBJECT_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/oleObject"

///|
const RELS_NS : String = "http://schemas.openxmlformats.org/package/2006/relationships"

///|
const SLIDE_CONTENT_TYPE : String = "application/vnd.openxmlformats-officedocument.presentationml.slide+xml"

///|
const CHART_CONTENT_TYPE : String = "application/vnd.openxmlformats-officedocument.drawingml.chart+xml"

///|
const XLSX_CONTENT_TYPE : String = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

///|
const XML_HEADER : String = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"

///|
fn supported_pptx_namespaces() -> Array[String] {
  [
    P_NS,
    A_NS,
    R_NS,
    C_NS,
    DGM_NS,
    PIC_NS,
    @xml.MCE_NAMESPACE_URI,
    XML_NS,
    "http://schemas.microsoft.com/office/drawing/2008/diagram",
    "http://schemas.microsoft.com/office/powerpoint/2010/main",
    "http://schemas.microsoft.com/office/drawing/2010/main",
  ]
}

///|
fn is_ns(
  node : @xml.XmlNode,
  canonical_ns : String,
  local_name : String,
) -> Bool {
  node.local_name == local_name &&
  node.canonical_namespace_uri() == canonical_ns
}

///|
fn is_p(node : @xml.XmlNode, local_name : String) -> Bool {
  is_ns(node, P_NS, local_name)
}

///|
fn is_a(node : @xml.XmlNode, local_name : String) -> Bool {
  is_ns(node, A_NS, local_name)
}

///|
fn is_c(node : @xml.XmlNode, local_name : String) -> Bool {
  is_ns(node, C_NS, local_name)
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
fn first_child(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  canonical_ns : String,
  local_name : String,
) -> Int32? {
  let nodes = doc.nodes()
  for cid in nodes[parent_id].children {
    if is_ns(nodes[cid], canonical_ns, local_name) {
      return Some(cid)
    }
  }
  None
}

///|
fn parse_u32_str(raw : String) -> UInt32? {
  let trimmed = raw.trim()
  if trimmed.is_empty() {
    return None
  }
  let val = @string.parse_uint(trimmed) catch { _ => return None }
  Some(val)
}

///|
fn parse_i32_str(raw : String) -> Int32? {
  let trimmed = raw.trim()
  if trimmed.is_empty() {
    return None
  }
  let val = @string.parse_int(trimmed) catch { _ => return None }
  Some(val)
}

///|
fn parse_i64_str(raw : String) -> Int64? {
  let trimmed = raw.trim()
  if trimmed.is_empty() {
    return None
  }
  let val = @string.parse_int64(trimmed) catch { _ => return None }
  Some(val)
}

///|
fn parse_double_str(raw : String) -> Double? {
  let trimmed = raw.trim()
  if trimmed.is_empty() {
    return None
  }
  let val = @string.parse_double(trimmed) catch { _ => return None }
  Some(val)
}

///|
fn hex_nibble(cu : UInt16) -> Int32 {
  if cu >= '0' && cu <= '9' {
    cu.to_int() - 48
  } else if cu >= 'A' && cu <= 'F' {
    cu.to_int() - 55
  } else if cu >= 'a' && cu <= 'f' {
    cu.to_int() - 87
  } else {
    -1
  }
}

///|
fn parse_hex_rgb(raw : String) -> (Byte, Byte, Byte)? {
  let s = raw.trim().to_owned()
  if s.length() != 6 {
    return None
  }
  let d0 = hex_nibble(s[0])
  let d1 = hex_nibble(s[1])
  let d2 = hex_nibble(s[2])
  let d3 = hex_nibble(s[3])
  let d4 = hex_nibble(s[4])
  let d5 = hex_nibble(s[5])
  if d0 < 0 || d1 < 0 || d2 < 0 || d3 < 0 || d4 < 0 || d5 < 0 {
    return None
  }
  Some(
    (
      ((d0 << 4) | d1).to_byte(),
      ((d2 << 4) | d3).to_byte(),
      ((d4 << 4) | d5).to_byte(),
    ),
  )
}

///|
fn hex_upper_byte(b : Byte) -> String {
  let v = b.to_int()
  let hi = (v >> 4) & 0xf
  let lo = v & 0xf
  let buf = StringBuilder(capacity=2)
  buf.write_char(
    if hi < 10 {
      ('0'.to_int() + hi).unsafe_to_char()
    } else {
      ('A'.to_int() + (hi - 10)).unsafe_to_char()
    },
  )
  buf.write_char(
    if lo < 10 {
      ('0'.to_int() + lo).unsafe_to_char()
    } else {
      ('A'.to_int() + (lo - 10)).unsafe_to_char()
    },
  )
  buf.to_string()
}

///|
fn format_hex_rgb(r : Byte, g : Byte, b : Byte) -> String {
  hex_upper_byte(r) + hex_upper_byte(g) + hex_upper_byte(b)
}

///|
fn parse_solid_fill(
  doc : @xml.XmlDocument,
  parent_id : Int32,
) -> @model.ShapeColor? {
  guard first_child(doc, parent_id, A_NS, "solidFill") is Some(fill_id) else {
    return None
  }
  let nodes = doc.nodes()
  for cid in nodes[fill_id].children {
    let child = nodes[cid]
    if is_a(child, "srgbClr") {
      if child.attribute("val") is Some(hex) &&
        parse_hex_rgb(hex) is Some((r, g, b)) {
        let mut a = b'\xff'
        if first_child(doc, cid, A_NS, "alpha") is Some(alpha_id) {
          if nodes[alpha_id].attribute("val") is Some(aval) &&
            parse_i32_str(aval) is Some(pct_1000) {
            let scaled = (pct_1000.to_int64() * 255L + 50000L) / 100000L
            let clamped = if scaled < 0L {
              0L
            } else if scaled > 255L {
              255L
            } else {
              scaled
            }
            a = clamped.to_int().to_byte()
          }
        }
        return Some(@model.Rgb(r~, g~, b~, a~))
      }
    } else if is_a(child, "schemeClr") {
      if child.attribute("val") is Some(slot) && !slot.is_empty() {
        return Some(@model.ThemeScheme(slot~))
      }
    }
  }
  None
}

///|
fn parse_xfrm_bounds(
  doc : @xml.XmlDocument,
  xfrm_id : Int32,
) -> @model.ShapeBoundsEmu raise @base.CoreError {
  let nodes = doc.nodes()
  let mut x = 0L
  let mut y = 0L
  let mut cx = 0L
  let mut cy = 0L
  if first_child(doc, xfrm_id, A_NS, "off") is Some(off_id) {
    let off = nodes[off_id]
    if off.attribute("x") is Some(vx) && parse_i64_str(vx) is Some(px) {
      x = px
    }
    if off.attribute("y") is Some(vy) && parse_i64_str(vy) is Some(py) {
      y = py
    }
  }
  if first_child(doc, xfrm_id, A_NS, "ext") is Some(ext_id) {
    let ext = nodes[ext_id]
    if ext.attribute("cx") is Some(vcx) && parse_i64_str(vcx) is Some(pcx) {
      cx = if pcx < 0L { 0L } else { pcx }
    }
    if ext.attribute("cy") is Some(vcy) && parse_i64_str(vcy) is Some(pcy) {
      cy = if pcy < 0L { 0L } else { pcy }
    }
  }
  @model.ShapeBoundsEmu::new(x~, y~, cx~, cy~)
}

///|
fn find_rel_by_id(
  rels : ReadOnlyArray[@opc.Relationship],
  rel_id : String,
) -> @opc.Relationship? {
  for rel in rels {
    if rel.id == rel_id {
      return Some(rel)
    }
  }
  None
}

///|
fn is_xml_ws(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\r' || cu == '\n'
}

///|
fn needs_xml_space_preserve(text : String) -> Bool {
  let len = text.length()
  if len == 0 {
    return false
  }
  if is_xml_ws(text[0]) || is_xml_ws(text[len - 1]) {
    return true
  }
  let mut prev_space = false
  for i in 0..<len {
    let cu = text[i]
    if cu == '\t' || cu == '\r' || cu == '\n' {
      return true
    }
    if cu == ' ' {
      if prev_space {
        return true
      }
      prev_space = true
    } else {
      prev_space = false
    }
  }
  false
}

///|
fn collect_subtree_text(doc : @xml.XmlDocument, node_id : Int32) -> String {
  let nodes = doc.nodes()
  let node = nodes[node_id]
  if node.children.is_empty() {
    return node.text
  }
  let buf = StringBuilder()
  for cid in node.children {
    buf.write_string(collect_subtree_text(doc, cid))
  }
  buf.to_string()
}

///|
fn is_xlsx_target(target : String) -> Bool {
  let lower = target.to_lower()
  lower.has_suffix(".xlsx") || lower.has_suffix(".xlsm")
}

///|
fn is_media_rel(rel : @opc.Relationship) -> Bool {
  !rel.external &&
  (rel.canonical_kind == IMAGE_REL || rel.canonical_kind == MEDIA_REL)
}

///|
fn is_media_or_media_path(rel : @opc.Relationship) -> Bool {
  is_media_rel(rel) ||
  (!rel.external && rel.target.to_lower().has_prefix("ppt/media/"))
}
