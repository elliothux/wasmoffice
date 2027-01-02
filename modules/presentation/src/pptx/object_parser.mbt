///|
/// DrawingML picture style (`<a:srcRect>`, `<a:alphaModFix>`), table (`<a:tbl>`),
/// and slide-layout/master relationship parsers for PPTX.

///|
fn clamp_pct_100k(val : Int32) -> Int32 {
  if val < 0 {
    0
  } else if val > 100000 {
    100000
  } else {
    val
  }
}

///|
fn parse_picture_style(
  doc : @xml.XmlDocument,
  blip_fill_id : Int32,
  blip_id_opt : Int32?,
) -> @model.PictureStyle {
  let nodes = doc.nodes()
  let mut crop_l = 0
  let mut crop_t = 0
  let mut crop_r = 0
  let mut crop_b = 0
  if first_child(doc, blip_fill_id, A_NS, "srcRect") is Some(sr_id) {
    let sr = nodes[sr_id]
    if sr.attribute("l") is Some(v) && parse_i32_str(v) is Some(n) {
      crop_l = clamp_pct_100k(n)
    }
    if sr.attribute("t") is Some(v) && parse_i32_str(v) is Some(n) {
      crop_t = clamp_pct_100k(n)
    }
    if sr.attribute("r") is Some(v) && parse_i32_str(v) is Some(n) {
      crop_r = clamp_pct_100k(n)
    }
    if sr.attribute("b") is Some(v) && parse_i32_str(v) is Some(n) {
      crop_b = clamp_pct_100k(n)
    }
  }
  let mut opacity_pct = 100000
  if blip_id_opt is Some(blip_id) {
    if first_child(doc, blip_id, A_NS, "alphaModFix") is Some(amf_id) {
      if nodes[amf_id].attribute("amt") is Some(v) &&
        parse_i32_str(v) is Some(n) {
        opacity_pct = clamp_pct_100k(n)
      }
    }
  }
  { crop_l, crop_t, crop_r, crop_b, opacity_pct, }
}

///|
fn parse_bool_attr(raw : String?) -> Bool {
  match raw {
    Some("1") | Some("true") => true
    _ => false
  }
}

///|
fn parse_table_model(
  doc : @xml.XmlDocument,
  tbl_id : Int32,
) -> @model.TableModel {
  let nodes = doc.nodes()
  let col_widths : Array[Int64] = []
  if first_child(doc, tbl_id, A_NS, "tblGrid") is Some(grid_id) {
    for cid in nodes[grid_id].children {
      let col_node = nodes[cid]
      if is_a(col_node, "gridCol") {
        let w = match col_node.attribute("w") {
          Some(vw) => parse_i64_str(vw).unwrap_or(0L).max(0L)
          None => 0L
        }
        col_widths.push(w)
      }
    }
  }
  let rows : Array[@model.TableRowModel] = []
  for cid in nodes[tbl_id].children {
    let row_node = nodes[cid]
    if !is_a(row_node, "tr") {
      continue
    }
    let height_emu = match row_node.attribute("h") {
      Some(vh) => parse_i64_str(vh).unwrap_or(0L).max(0L)
      None => 0L
    }
    let cells : Array[@model.TableCellModel] = []
    for tcid in row_node.children {
      let tc_node = nodes[tcid]
      if !is_a(tc_node, "tc") {
        continue
      }
      let grid_span = match tc_node.attribute("gridSpan") {
        Some(v) => parse_i32_str(v).unwrap_or(1).max(1)
        None => 1
      }
      let row_span = match tc_node.attribute("rowSpan") {
        Some(v) => parse_i32_str(v).unwrap_or(1).max(1)
        None => 1
      }
      let h_merge = parse_bool_attr(tc_node.attribute("hMerge"))
      let v_merge = parse_bool_attr(tc_node.attribute("vMerge"))
      let paragraphs = match first_child(doc, tcid, A_NS, "txBody") {
        Some(tx_id) => parse_tx_body_paragraphs(doc, tx_id)
        None => ReadOnlyArray::from_array([])
      }
      let fill = match first_child(doc, tcid, A_NS, "tcPr") {
        Some(pr_id) => parse_solid_fill(doc, pr_id)
        None => None
      }
      cells.push({ paragraphs, fill, grid_span, row_span, h_merge, v_merge, })
    }
    rows.push({ height_emu, cells: ReadOnlyArray::from_array(cells), })
  }
  {
    col_widths_emu: ReadOnlyArray::from_array(col_widths),
    rows: ReadOnlyArray::from_array(rows),
  }
}

///|
fn master_part_for_layout_opc(
  opc : @opc.OpcPackage,
  layout_part : String,
) -> String? raise @base.CoreError {
  if !opc.has_part(layout_part) {
    return None
  }
  for rel in opc.relationships_for(layout_part) {
    if !rel.external && rel.canonical_kind == SLIDE_MASTER_REL {
      return Some(rel.target)
    }
  }
  None
}

///|
fn relative_target(from_part : String, to_part : String) -> String {
  let from_clean = if from_part.has_prefix("/") {
    from_part[1:].to_owned()
  } else {
    from_part
  }
  let to_clean = if to_part.has_prefix("/") {
    to_part[1:].to_owned()
  } else {
    to_part
  }
  let from_segs : Array[String] = []
  for seg in from_clean.split("/") {
    from_segs.push(seg.to_owned())
  }
  let to_segs : Array[String] = []
  for seg in to_clean.split("/") {
    to_segs.push(seg.to_owned())
  }
  let from_dir_len = if from_segs.length() > 0 {
    from_segs.length() - 1
  } else {
    0
  }
  let to_dir_len = if to_segs.length() > 0 { to_segs.length() - 1 } else { 0 }
  let max_common = from_dir_len.min(to_dir_len)
  let mut common = 0
  while common < max_common && from_segs[common] == to_segs[common] {
    common += 1
  }
  let buf = StringBuilder()
  let mut first = true
  for _ in common..<from_dir_len {
    if !first {
      buf.write_char('/')
    }
    buf.write_string("..")
    first = false
  }
  for i in common..<to_segs.length() {
    if !first {
      buf.write_char('/')
    }
    buf.write_string(to_segs[i])
    first = false
  }
  buf.to_string()
}

///|
fn part_extension_lower(name : String) -> String {
  match name.rev_find(".") {
    Some(idx) => {
      let slash = name.rev_find("/").unwrap_or(-1)
      if idx > slash && idx + 1 < name.length() {
        name[idx + 1:].to_owned().to_lower()
      } else {
        ""
      }
    }
    None => ""
  }
}

///|
fn is_chart_auxiliary_rel_info(
  canonical_kind : String,
  target : String,
  external : Bool,
) -> Bool {
  if external {
    return false
  }
  let kind_l = canonical_kind.to_lower()
  canonical_kind == PACKAGE_REL ||
  canonical_kind == OLE_OBJECT_REL ||
  kind_l.has_suffix("/chartstyle") ||
  kind_l.has_suffix("/chartcolorstyle") ||
  is_xlsx_target(target)
}

///|
fn is_embedding_rel_info(
  canonical_kind : String,
  target : String,
  external : Bool,
) -> Bool {
  !external &&
  (
    canonical_kind == PACKAGE_REL ||
    canonical_kind == OLE_OBJECT_REL ||
    is_xlsx_target(target)
  )
}

///|
fn is_media_rel_info(
  canonical_kind : String,
  target : String,
  external : Bool,
) -> Bool {
  !external &&
  (
    canonical_kind == IMAGE_REL ||
    canonical_kind == MEDIA_REL ||
    target.to_lower().has_prefix("ppt/media/")
  )
}
