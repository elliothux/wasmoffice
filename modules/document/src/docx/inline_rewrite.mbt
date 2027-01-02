///|
/// Pure XML fragment helpers for authoritative single-pass DOCX writing
/// (no repeated `XmlDocument::parse_string` reparsing).

///|
fn build_xml_text_node(
  w_prefix : String,
  text : String,
) -> String raise @base.CoreError {
  let buf = StringBuilder()
  append_inline_run_content(
    text,
    w_prefix,
    "",
    seg => {
      let preserve = if needs_xml_space_preserve(seg) {
        " xml:space=\"preserve\""
      } else {
        ""
      }
      let esc = @xml.escape_xml_text(seg)
      buf.write_string("<\{w_prefix}t\{preserve}>\{esc}</\{w_prefix}t>")
    },
    buf,
  )
  buf.to_string()
}

///|
fn write_rpr_override_flags(
  w_prefix : String,
  bold : Bool?,
  italic : Bool?,
  color_hex : String?,
  wrote_b : Bool,
  wrote_i : Bool,
  wrote_color : Bool,
  buf : StringBuilder,
) -> Unit raise @base.CoreError {
  if !wrote_b {
    if bold is Some(b) {
      buf.write_string(
        if b {
          "<\{w_prefix}b/>"
        } else {
          "<\{w_prefix}b \{w_prefix}val=\"0\"/>"
        },
      )
    }
  }
  if !wrote_i {
    if italic is Some(it) {
      buf.write_string(
        if it {
          "<\{w_prefix}i/>"
        } else {
          "<\{w_prefix}i \{w_prefix}val=\"0\"/>"
        },
      )
    }
  }
  if !wrote_color {
    if color_hex is Some(hex) {
      buf.write_string(
        "<\{w_prefix}color \{w_prefix}val=\"\{@xml.escape_xml_attr(hex)}\"/>",
      )
    }
  }
}

///|
fn build_rpr_xml_from_format(
  w_prefix : String,
  fmt : @model.RunFormat,
) -> String raise @base.CoreError {
  if fmt.is_empty() {
    return ""
  }
  let buf = StringBuilder()
  buf.write_string("<\{w_prefix}rPr>")
  write_rpr_override_flags(
    w_prefix,
    fmt.bold,
    fmt.italic,
    fmt.color_hex,
    false,
    false,
    false,
    buf,
  )
  buf.write_string("</\{w_prefix}rPr>")
  buf.to_string()
}

///|
fn merge_rpr_node_xml(
  doc : @xml.XmlDocument,
  rpr_node_id : Int32,
  w_prefix : String,
  fmt : @model.RunFormat,
) -> String raise @base.CoreError {
  if rpr_node_id < 0 {
    return build_rpr_xml_from_format(w_prefix, fmt)
  }
  let pr = doc.nodes()[rpr_node_id]
  let buf = StringBuilder()
  buf.write_string("<\{w_prefix}rPr>")
  let mut wrote_b = false
  let mut wrote_i = false
  let mut wrote_color = false
  for cid in pr.children {
    let c = doc.nodes()[cid]
    if is_w(c, "b") && fmt.bold is Some(b) {
      wrote_b = true
      buf.write_string(
        if b {
          "<\{w_prefix}b/>"
        } else {
          "<\{w_prefix}b \{w_prefix}val=\"0\"/>"
        },
      )
    } else if is_w(c, "i") && fmt.italic is Some(it) {
      wrote_i = true
      buf.write_string(
        if it {
          "<\{w_prefix}i/>"
        } else {
          "<\{w_prefix}i \{w_prefix}val=\"0\"/>"
        },
      )
    } else if is_w(c, "color") && fmt.color_hex is Some(hex) {
      wrote_color = true
      buf.write_string(
        "<\{w_prefix}color \{w_prefix}val=\"\{@xml.escape_xml_attr(hex)}\"/>",
      )
    } else {
      buf.write_view(doc.raw_slice(cid))
    }
  }
  write_rpr_override_flags(
    w_prefix,
    fmt.bold,
    fmt.italic,
    fmt.color_hex,
    wrote_b,
    wrote_i,
    wrote_color,
    buf,
  )
  buf.write_string("</\{w_prefix}rPr>")
  buf.to_string()
}

///|
fn render_rpr_xml(
  doc : @xml.XmlDocument,
  rpr_node_id : Int32,
  fmt : @model.RunFormat,
  format_dirty : Bool,
  w_prefix : String,
) -> String raise @base.CoreError {
  if !format_dirty {
    if rpr_node_id >= 0 {
      return doc.raw_slice(rpr_node_id).to_owned()
    }
    return ""
  }
  merge_rpr_node_xml(doc, rpr_node_id, w_prefix, fmt)
}

///|
fn find_ppr_node(
  doc : @xml.XmlDocument,
  p_node : @xml.XmlNode,
) -> @xml.XmlNode? {
  if p_node.empty {
    return None
  }
  for cid in p_node.children {
    let ch = doc.nodes()[cid]
    if is_w(ch, "pPr") {
      return Some(ch)
    }
  }
  None
}

///|
fn build_ppr_xml_from_state(
  doc : @xml.XmlDocument,
  p_node_opt : @xml.XmlNode?,
  p : @model.Paragraph,
  w_prefix : String,
) -> String raise @base.CoreError {
  let ppr_node = match p_node_opt {
    Some(pn) => find_ppr_node(doc, pn)
    None => None
  }
  if !p.props_dirty {
    return match ppr_node {
      Some(pr) => doc.raw_slice(pr.id).to_owned()
      None => ""
    }
  }
  let buf = StringBuilder()
  buf.write_string("<\{w_prefix}pPr>")
  let mut has_children = false
  if p.style_id is Some(sid) {
    buf.write_string(
      "<\{w_prefix}pStyle \{w_prefix}val=\"\{@xml.escape_xml_attr(sid)}\"/>",
    )
    has_children = true
  }
  let numpr_xml = match p.num_id {
    Some(nid) => {
      let lvl = p.ilvl.unwrap_or(0)
      "<\{w_prefix}numPr><\{w_prefix}ilvl \{w_prefix}val=\"\{lvl}\"/><\{w_prefix}numId \{w_prefix}val=\"\{nid}\"/></\{w_prefix}numPr>"
    }
    None => ""
  }
  let before_numpr = (name : String) => {
    name == "keepNext" ||
    name == "keepLines" ||
    name == "pageBreakBefore" ||
    name == "framePr" ||
    name == "widowControl"
  }
  let mut wrote_numpr = false
  if ppr_node is Some(pr) {
    for cid in pr.children {
      let c = doc.nodes()[cid]
      if is_w(c, "pStyle") {
        continue
      }
      if is_w(c, "numPr") {
        wrote_numpr = true
        if !numpr_xml.is_empty() {
          buf.write_string(numpr_xml)
          has_children = true
        }
      } else {
        if !wrote_numpr && !numpr_xml.is_empty() && !before_numpr(c.local_name) {
          buf.write_string(numpr_xml)
          wrote_numpr = true
          has_children = true
        }
        buf.write_view(doc.raw_slice(cid))
        has_children = true
      }
    }
  }
  if !wrote_numpr && !numpr_xml.is_empty() {
    buf.write_string(numpr_xml)
    has_children = true
  }
  buf.write_string("</\{w_prefix}pPr>")
  if has_children {
    buf.to_string()
  } else {
    ""
  }
}

///|
fn emit_run_chunk(
  w_prefix : String,
  rpr_xml : String,
  chunk_text : String,
  buf : StringBuilder,
) -> Unit raise @base.CoreError {
  if chunk_text.is_empty() {
    return
  }
  buf.write_string("<\{w_prefix}r>\{rpr_xml}")
  buf.write_string(build_xml_text_node(w_prefix, chunk_text))
  buf.write_string("</\{w_prefix}r>")
}

///|
fn id_after_prefix(id : String, prefix : String) -> String? {
  if id.has_prefix(prefix) {
    let tail = id.unsafe_substring(start=prefix.length(), end=id.length())
    if !tail.is_empty() {
      return Some(tail)
    }
  }
  None
}

///|
fn comment_id_from_anchor_id(id : String) -> String? {
  if id_after_prefix(id, "comment:") is Some(cid) {
    Some(cid)
  } else if id_after_prefix(id, "comment-start:") is Some(cid) {
    Some(cid)
  } else {
    id_after_prefix(id, "comment-end:")
  }
}

///|
fn bookmark_id_from_anchor_id(id : String) -> String? {
  if id_after_prefix(id, "bookmark:") is Some(bid) {
    Some(bid)
  } else if id_after_prefix(id, "bookmark-start:") is Some(bid) {
    Some(bid)
  } else {
    id_after_prefix(id, "bookmark-end:")
  }
}

///|
fn collect_deleted_comment_set(
  state : @model.DocumentState,
) -> Map[String, Bool] {
  let out : Map[String, Bool] = Map([])
  for cid in state.deleted_comment_ids() {
    out[cid] = true
  }
  out
}

///|
fn has_deleted_comment_ref_in_node(
  doc : @xml.XmlDocument,
  node_id : Int32,
  deleted_comment_set : Map[String, Bool],
) -> Bool {
  if deleted_comment_set.is_empty() {
    return false
  }
  let node = doc.nodes()[node_id]
  if is_w(node, "commentReference") ||
    is_w(node, "commentRangeStart") ||
    is_w(node, "commentRangeEnd") {
    if attr_ooxml_or_unqualified(node, "id", W_NS) is Some(cid) {
      if deleted_comment_set.contains(cid) {
        return true
      }
    }
  }
  for cid in node.children {
    if has_deleted_comment_ref_in_node(doc, cid, deleted_comment_set) {
      return true
    }
  }
  false
}

///|
fn collect_surviving_comment_refs(
  doc : @xml.XmlDocument,
  node_id : Int32,
  deleted_comment_set : Map[String, Bool],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
  out : Map[String, Bool],
) -> Unit {
  let node = doc.nodes()[node_id]
  if is_w(node, "ins") || is_w(node, "del") {
    match resolved_revisions.get(node.id) {
      Some(false) => return
      Some(true) if is_w(node, "del") => return
      _ => ()
    }
  }
  if is_w(node, "commentReference") {
    if attr_ooxml_or_unqualified(node, "id", W_NS) is Some(cid) {
      if !deleted_comment_set.contains(cid) {
        out[cid] = true
      }
    }
    return
  }
  for cid in node.children {
    collect_surviving_comment_refs(
      doc, cid, deleted_comment_set, resolved_revisions, out,
    )
  }
}

///|
fn has_format_dirty_run(p : @model.Paragraph) -> Bool {
  for sl in p.runs {
    if sl.format_dirty {
      return true
    }
  }
  false
}

///|
fn has_new_direct_anchor(p : @model.Paragraph) -> Bool {
  for a in p.anchors {
    if a.xml_direct_child && a.xml_node_id < 0 {
      return true
    }
  }
  false
}
