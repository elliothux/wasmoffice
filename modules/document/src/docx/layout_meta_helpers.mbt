///|
/// Low-level OOXML layout parsing helpers for styles, section geometry,
/// header/footer field templates, footnotes, and anchored drawing floats.

///|
fn is_wp(node : @xml.XmlNode, local_name : String) -> Bool {
  node.local_name == local_name && node.canonical_namespace_uri() == WP_NS
}

///|
fn parse_i64_opt(raw : String) -> Int64? {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    return None
  }
  let mut idx = 0
  let mut neg = false
  if trimmed[0] == '-' {
    neg = true
    idx = 1
  } else if trimmed[0] == '+' {
    idx = 1
  }
  if idx >= trimmed.length() {
    return None
  }
  let mut acc = 0L
  while idx < trimmed.length() {
    let cu = trimmed[idx].to_int()
    if cu < '0'.to_int() || cu > '9'.to_int() {
      return None
    }
    acc = acc * 10L + (cu - '0'.to_int()).to_int64()
    idx += 1
  }
  Some(if neg { -acc } else { acc })
}

///|
fn parse_twips_pt(raw : String?) -> Double? {
  match raw {
    Some(s) =>
      match parse_i64_opt(s) {
        Some(v) => Some(v.to_double() / 20.0)
        None => None
      }
    None => None
  }
}

///|
fn parse_emu_pt(raw : String?) -> Double? {
  match raw {
    Some(s) =>
      match parse_i64_opt(s) {
        Some(v) => Some(v.to_double() / 12700.0)
        None => None
      }
    None => None
  }
}

///|
fn parse_half_pt(raw : String?) -> Double? {
  match raw {
    Some(s) =>
      match parse_i64_opt(s) {
        Some(v) => if v > 0L { Some(v.to_double() / 2.0) } else { None }
        None => None
      }
    None => None
  }
}

///|
fn parse_w_bool(node : @xml.XmlNode) -> Bool {
  match attr_ooxml_or_unqualified(node, "val", W_NS) {
    None => true
    Some(v) => {
      let lower = v.trim().to_owned().to_lower()
      lower != "0" && lower != "false" && lower != "off"
    }
  }
}

///|
priv struct StyleRunProps {
  based_on : String?
  font_family : String?
  font_size_pt : Double?
}

///|
priv struct StyleTable {
  default_font : String?
  default_size_pt : Double?
  by_id : Map[String, StyleRunProps]
}

///|
fn StyleTable::empty() -> StyleTable {
  { default_font: None, default_size_pt: None, by_id: Map([]), }
}

///|
fn extract_rpr_font_and_size(
  doc : @xml.XmlDocument,
  rpr_node : @xml.XmlNode,
) -> (String?, Double?) {
  let mut font_family : String? = None
  let mut font_size_pt : Double? = None
  for cid in rpr_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "rFonts") {
      if font_family is None {
        font_family = match attr_ooxml_or_unqualified(child, "ascii", W_NS) {
          Some(f) if !f.is_empty() => Some(f)
          _ =>
            match attr_ooxml_or_unqualified(child, "hAnsi", W_NS) {
              Some(f) if !f.is_empty() => Some(f)
              _ => attr_ooxml_or_unqualified(child, "cs", W_NS)
            }
        }
      }
    } else if is_w(child, "sz") {
      if font_size_pt is None {
        font_size_pt = parse_half_pt(
          attr_ooxml_or_unqualified(child, "val", W_NS),
        )
      }
    }
  }
  (font_family, font_size_pt)
}

///|
fn parse_styles_xml(doc : @xml.XmlDocument) -> StyleTable {
  let root = doc.root()
  if !is_w(root, "styles") {
    return StyleTable::empty()
  }
  let mut default_font : String? = None
  let mut default_size_pt : Double? = None
  let by_id : Map[String, StyleRunProps] = Map([])
  for cid in root.children {
    let child = doc.nodes()[cid]
    if is_w(child, "docDefaults") {
      for dcid in child.children {
        let dnode = doc.nodes()[dcid]
        if is_w(dnode, "rPrDefault") {
          for rcid in dnode.children {
            let rnode = doc.nodes()[rcid]
            if is_w(rnode, "rPr") {
              let (ff, fs) = extract_rpr_font_and_size(doc, rnode)
              if default_font is None {
                default_font = ff
              }
              if default_size_pt is None {
                default_size_pt = fs
              }
            }
          }
        }
      }
    } else if is_w(child, "style") {
      let sid = attr_ooxml_or_unqualified(child, "styleId", W_NS).unwrap_or("")
      if sid.is_empty() {
        continue
      }
      let mut based_on : String? = None
      let mut font_family : String? = None
      let mut font_size_pt : Double? = None
      for scid in child.children {
        let snode = doc.nodes()[scid]
        if is_w(snode, "basedOn") {
          based_on = attr_ooxml_or_unqualified(snode, "val", W_NS)
        } else if is_w(snode, "rPr") {
          let (ff, fs) = extract_rpr_font_and_size(doc, snode)
          if font_family is None {
            font_family = ff
          }
          if font_size_pt is None {
            font_size_pt = fs
          }
        }
      }
      by_id[sid] = { based_on, font_family, font_size_pt, }
    }
  }
  { default_font, default_size_pt, by_id, }
}

///|
fn StyleTable::resolve(
  self : StyleTable,
  style_id : String?,
) -> (String?, Double?) {
  let mut font_family : String? = None
  let mut font_size_pt : Double? = None
  let visited : Map[String, Bool] = Map([])
  let mut cur = style_id
  while cur is Some(sid) && !sid.is_empty() {
    if visited.contains(sid) {
      break
    }
    visited[sid] = true
    match self.by_id.get(sid) {
      Some(props) => {
        if font_family is None {
          font_family = props.font_family
        }
        if font_size_pt is None {
          font_size_pt = props.font_size_pt
        }
        cur = props.based_on
      }
      None => break
    }
  }
  if font_family is None {
    font_family = self.default_font
  }
  if font_size_pt is None {
    font_size_pt = self.default_size_pt
  }
  (font_family, font_size_pt)
}

///|
priv struct RawSectionSpec {
  meta : @model.DocSectionMeta
  header_rid : String?
  footer_rid : String?
}

///|
fn parse_sect_pr(
  doc : @xml.XmlDocument,
  sect_node : @xml.XmlNode,
) -> RawSectionSpec {
  let base = @model.DocSectionMeta::default()
  let mut page_width_pt = base.page_width_pt
  let mut page_height_pt = base.page_height_pt
  let mut margin_top_pt = base.margin_top_pt
  let mut margin_bottom_pt = base.margin_bottom_pt
  let mut margin_left_pt = base.margin_left_pt
  let mut margin_right_pt = base.margin_right_pt
  let mut columns = base.columns
  let mut column_gap_pt = base.column_gap_pt
  let mut default_hdr_rid : String? = None
  let mut fallback_hdr_rid : String? = None
  let mut default_ftr_rid : String? = None
  let mut fallback_ftr_rid : String? = None
  for cid in sect_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "pgSz") {
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "w", W_NS)) is Some(w) &&
        w > 0.0 {
        page_width_pt = w
      }
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "h", W_NS)) is Some(h) &&
        h > 0.0 {
        page_height_pt = h
      }
    } else if is_w(child, "pgMar") {
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "top", W_NS))
        is Some(v) &&
        v >= 0.0 {
        margin_top_pt = v
      }
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "bottom", W_NS))
        is Some(v) &&
        v >= 0.0 {
        margin_bottom_pt = v
      }
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "left", W_NS))
        is Some(v) &&
        v >= 0.0 {
        margin_left_pt = v
      }
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "right", W_NS))
        is Some(v) &&
        v >= 0.0 {
        margin_right_pt = v
      }
    } else if is_w(child, "cols") {
      if attr_ooxml_or_unqualified(child, "num", W_NS) is Some(raw_num) {
        if parse_i64_opt(raw_num) is Some(n) && n >= 1L && n <= 64L {
          columns = n.to_int()
        }
      }
      if parse_twips_pt(attr_ooxml_or_unqualified(child, "space", W_NS))
        is Some(v) &&
        v >= 0.0 {
        column_gap_pt = v
      }
    } else if is_w(child, "headerReference") {
      let rid = attr_ooxml(child, "id", R_NS)
      let htype = attr_ooxml_or_unqualified(child, "type", W_NS).unwrap_or(
        "default",
      )
      if fallback_hdr_rid is None {
        fallback_hdr_rid = rid
      }
      if htype == "default" {
        default_hdr_rid = rid
      }
    } else if is_w(child, "footerReference") {
      let rid = attr_ooxml(child, "id", R_NS)
      let ftype = attr_ooxml_or_unqualified(child, "type", W_NS).unwrap_or(
        "default",
      )
      if fallback_ftr_rid is None {
        fallback_ftr_rid = rid
      }
      if ftype == "default" {
        default_ftr_rid = rid
      }
    }
  }
  {
    meta: {
      page_width_pt,
      page_height_pt,
      margin_top_pt,
      margin_bottom_pt,
      margin_left_pt,
      margin_right_pt,
      columns,
      column_gap_pt,
      header_template: "",
      footer_template: "",
    },
    header_rid: match default_hdr_rid {
      Some(r) => Some(r)
      None => fallback_hdr_rid
    },
    footer_rid: match default_ftr_rid {
      Some(r) => Some(r)
      None => fallback_ftr_rid
    },
  }
}

///|
fn field_token_for_instr(raw_instr : String) -> String? {
  let upper = raw_instr.trim().to_owned().to_upper()
  if upper.contains("NUMPAGES") {
    Some("{NUMPAGES}")
  } else if upper.contains("PAGE") {
    Some("{PAGE}")
  } else {
    None
  }
}

///|
priv struct HfFieldFrame {
  instr : StringBuilder
  mut in_result : Bool
  mut token : String?
}

///|
fn collect_hf_template_node(
  doc : @xml.XmlDocument,
  node_id : Int32,
  buf : StringBuilder,
  stack : Array[HfFieldFrame],
) -> Unit {
  let node = doc.nodes()[node_id]
  if is_w(node, "fldSimple") {
    let instr = attr_ooxml_or_unqualified(node, "instr", W_NS).unwrap_or("")
    match field_token_for_instr(instr) {
      Some(tok) => buf.write_string(tok)
      None =>
        for cid in node.children {
          collect_hf_template_node(doc, cid, buf, stack)
        }
    }
    return
  }
  if is_w(node, "fldChar") {
    let ftype = attr_ooxml_or_unqualified(node, "fldCharType", W_NS).unwrap_or(
      "",
    )
    if ftype == "begin" {
      stack.push({ instr: StringBuilder(), in_result: false, token: None, })
    } else if ftype == "separate" {
      if stack.last() is Some(top) {
        top.token = field_token_for_instr(top.instr.to_string())
        if top.token is Some(tok) {
          buf.write_string(tok)
        }
        top.in_result = true
      }
    } else if ftype == "end" {
      if stack.pop() is Some(frame) {
        if !frame.in_result {
          if field_token_for_instr(frame.instr.to_string()) is Some(tok) {
            buf.write_string(tok)
          }
        }
      }
    }
    return
  }
  if is_w(node, "instrText") {
    if stack.last() is Some(top) && !top.in_result {
      top.instr.write_string(node.text)
    }
    return
  }
  if is_w(node, "t") {
    let suppress = match stack.last() {
      Some(top) => top.token is Some(_)
      None => false
    }
    if !suppress {
      buf.write_string(node.text)
    }
    return
  }
  if is_w(node, "tab") {
    buf.write_char('\t')
    return
  }
  if is_w(node, "br") || is_w(node, "cr") {
    buf.write_char('\n')
    return
  }
  if is_w(node, "delText") || is_w(node, "delInstrText") {
    return
  }
  for cid in node.children {
    collect_hf_template_node(doc, cid, buf, stack)
  }
}

///|
fn parse_header_footer_template(doc : @xml.XmlDocument) -> String {
  let root = doc.root()
  let buf = StringBuilder()
  let stack : Array[HfFieldFrame] = []
  let mut wrote_any_p = false
  for cid in root.children {
    let child = doc.nodes()[cid]
    if is_w(child, "p") {
      let p_buf = StringBuilder()
      collect_hf_template_node(doc, child.id, p_buf, stack)
      let p_text = p_buf.to_string()
      if !p_text.is_empty() {
        if wrote_any_p {
          buf.write_char('\n')
        }
        buf.write_string(p_text)
        wrote_any_p = true
      }
    }
  }
  buf.to_string()
}

///|
fn collect_plain_text_in_node(
  doc : @xml.XmlDocument,
  node_id : Int32,
  buf : StringBuilder,
) -> Unit {
  let node = doc.nodes()[node_id]
  if is_w(node, "t") {
    buf.write_string(node.text)
    return
  }
  if is_w(node, "tab") {
    buf.write_char('\t')
    return
  }
  if is_w(node, "br") || is_w(node, "cr") {
    buf.write_char('\n')
    return
  }
  if is_w(node, "delText") ||
    is_w(node, "delInstrText") ||
    is_w(node, "instrText") {
    return
  }
  for cid in node.children {
    collect_plain_text_in_node(doc, cid, buf)
  }
}

///|
fn parse_paragraphs_plain_text(
  doc : @xml.XmlDocument,
  container_node : @xml.XmlNode,
) -> String {
  let buf = StringBuilder()
  let mut first = true
  for cid in container_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "p") {
      if !first {
        buf.write_char('\n')
      }
      collect_plain_text_in_node(doc, child.id, buf)
      first = false
    }
  }
  buf.to_string()
}

///|
fn parse_footnotes_xml(
  doc : @xml.XmlDocument,
) -> Map[String, @model.DocFootnoteMeta] {
  let out : Map[String, @model.DocFootnoteMeta] = Map([])
  let root = doc.root()
  if !is_w(root, "footnotes") {
    return out
  }
  for cid in root.children {
    let child = doc.nodes()[cid]
    if !is_w(child, "footnote") {
      continue
    }
    let ftype = attr_ooxml_or_unqualified(child, "type", W_NS).unwrap_or("")
    if ftype == "separator" ||
      ftype == "continuationSeparator" ||
      ftype == "continuationNotice" {
      continue
    }
    let fid = attr_ooxml_or_unqualified(child, "id", W_NS).unwrap_or("")
    if fid.is_empty() {
      continue
    }
    let text = parse_paragraphs_plain_text(doc, child)
    out[fid] = { id: fid, text, }
  }
  out
}

///|
fn collect_anchor_floats(
  doc : @xml.XmlDocument,
  node_id : Int32,
  next_float_id : Ref[UInt64],
  out : Array[@model.InlineFloatMeta],
) -> Unit {
  let node = doc.nodes()[node_id]
  if is_wp(node, "anchor") {
    let mut width_pt = 0.0
    let mut height_pt = 0.0
    let mut align_right = false
    for cid in node.children {
      let child = doc.nodes()[cid]
      if is_wp(child, "extent") {
        if parse_emu_pt(child.attribute("cx")) is Some(w) && w > 0.0 {
          width_pt = w
        }
        if parse_emu_pt(child.attribute("cy")) is Some(h) && h > 0.0 {
          height_pt = h
        }
      } else if is_wp(child, "positionH") {
        for pcid in child.children {
          let pchild = doc.nodes()[pcid]
          if is_wp(pchild, "align") {
            let align_val = pchild.text.trim().to_owned().to_lower()
            if align_val == "right" || align_val == "outside" {
              align_right = true
            }
          }
        }
      }
    }
    if width_pt > 0.0 || height_pt > 0.0 {
      let id = next_float_id.val
      next_float_id.val += 1UL
      out.push({ id, width_pt, height_pt, align_right, })
    }
    return
  }
  for cid in node.children {
    collect_anchor_floats(doc, cid, next_float_id, out)
  }
}

///|
fn collect_footnote_refs(
  doc : @xml.XmlDocument,
  node_id : Int32,
  out : Array[String],
) -> Unit {
  let node = doc.nodes()[node_id]
  if is_w(node, "footnoteReference") {
    let fid = attr_ooxml_or_unqualified(node, "id", W_NS).unwrap_or("")
    if !fid.is_empty() {
      out.push(fid)
    }
    return
  }
  for cid in node.children {
    collect_footnote_refs(doc, cid, out)
  }
}
