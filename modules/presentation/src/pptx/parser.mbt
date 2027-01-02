///|
/// Lazy PPTX container reader.
///
/// Opening parses ONLY `[Content_Types].xml`, `_rels/.rels`, `ppt/presentation.xml`,
/// `ppt/_rels/presentation.xml.rels`, and `ppt/theme/theme*.xml`.
/// Slide XML parts and media binaries are NEVER decoded during open.

///|
/// Lazy open/decode telemetry snapshot for a PPTX container.
#derive(Debug, Eq)
pub struct PptxOpenMetrics {
  first_readable_bytes : Int32
  editable_bytes : Int32
  parsed_xml_parts : ReadOnlyArray[String]
  decoded_slide_parts : Int32
  decoded_media_parts : Int32
}

///|
/// Opaque opened PPTX container holding lazy OPC package, theme XML, cached slide XMLs,
/// and a lazily built bidirectional OPC relationship index + incremental in-session overlay.
struct PptxContainer {
  opc : @opc.OpcPackage
  main_part : String
  pres_xml : @xml.XmlDocument
  theme_part : String?
  theme_xml : @xml.XmlDocument?
  slide_xml_cache : Map[String, @xml.XmlDocument]
  decoded_slide_set : Map[String, Bool]
  mut decoded_slide_parts : Int32
  decoded_media_set : Map[String, Bool]
  mut decoded_media_parts : Int32
  mut rel_index_ready : Bool
  mut rel_index_builds : Int32
  mut last_delete_inspected_owners : Int32
  initial_slide_parts : Map[String, Bool]
  mut pres_ref_index : PresRefIndex?
  mut pres_ref_index_builds : Int32
  inbound_refs_by_target : Map[String, Map[String, Array[(String, String)]]]
  outbound_rels_by_owner : Map[String, Array[(String, String, String)]]
  canonical_part_names : Map[String, String]
  overlay_rels_by_owner : Map[String, (Bytes, Array[(String, String, String)])]
  overlay_inbound_by_target : Map[String, Map[String, Array[(String, String)]]]
  overlay_canonical_owners : Map[String, String]
  // Monotonic G01 allocators owned by the container so `undo()` never reuses IDs or part paths.
  mut next_slide_id : UInt64
  mut next_slide_num : Int32
  mut next_pres_rel_num : Int32
  first_readable_bytes : Int32
  editable_bytes : Int32
  origin_digest : String
}

///|
/// Return the underlying lazy `OpcPackage`.
pub fn PptxContainer::opc(self : PptxContainer) -> @opc.OpcPackage {
  self.opc
}

///|
/// Return the resolved main presentation part path (e.g. `"ppt/presentation.xml"`).
pub fn PptxContainer::main_part(self : PptxContainer) -> String {
  self.main_part
}

///|
/// Return the resolved theme part path, if present.
pub fn PptxContainer::theme_part(self : PptxContainer) -> String? {
  self.theme_part
}

///|
/// Return the deterministic origin digest for this opened source.
pub fn PptxContainer::origin_digest(self : PptxContainer) -> String {
  self.origin_digest
}

///|
/// Return the bound source identifier.
pub fn PptxContainer::source_id(self : PptxContainer) -> String {
  self.opc.archive().source().source_id()
}

///|
/// Return the expected source version captured at open time.
pub fn PptxContainer::source_version(self : PptxContainer) -> UInt64 {
  self.opc.archive().source().expected_version()
}

///|
/// Return how many times the baseline bidirectional OPC relationship index was built (`<= 1`).
pub fn PptxContainer::rel_index_builds(self : PptxContainer) -> Int32 {
  self.rel_index_builds
}

///|
/// Return how many times the baseline `presentation.xml` relationship reference index was built (`<= 1`).
pub fn PptxContainer::pres_ref_index_builds(self : PptxContainer) -> Int32 {
  self.pres_ref_index_builds
}

///|
/// Return how many owner parts were inspected during the most recent `prepare_delete_slide`.
pub fn PptxContainer::last_delete_inspected_owners(
  self : PptxContainer,
) -> Int32 {
  self.last_delete_inspected_owners
}

///|
/// Return live decode telemetry (`decoded_slide_parts == 0` and `decoded_media_parts == 0` right after open).
pub fn PptxContainer::open_metrics(self : PptxContainer) -> PptxOpenMetrics {
  PptxOpenMetrics::{
    first_readable_bytes: self.first_readable_bytes,
    editable_bytes: self.editable_bytes,
    parsed_xml_parts: ReadOnlyArray::from_array(self.opc.parsed_parts()),
    decoded_slide_parts: self.decoded_slide_parts,
    decoded_media_parts: self.decoded_media_parts,
  }
}

///|
fn resolve_presentation_part(
  opc : @opc.OpcPackage,
) -> String raise @base.CoreError {
  for rel in opc.root_relationships() {
    if !rel.external && rel.canonical_kind == OFFICE_DOC_REL {
      guard opc.has_part(rel.target) else {
        raise @base.InvalidTarget(
          reason="main presentation part not found: \{rel.target}",
        )
      }
      return rel.target
    }
  }
  raise @base.InvalidTarget(
    reason="missing root officeDocument relationship in PPTX package",
  )
}

///|
fn parse_theme_model(
  theme_part : String,
  theme_doc : @xml.XmlDocument,
) -> @model.ThemeModel {
  let root = theme_doc.root()
  let nodes = theme_doc.nodes()
  let colors : Array[(String, Byte, Byte, Byte)] = []
  let mut major_font = ""
  let mut minor_font = ""
  if first_child(theme_doc, root.id, A_NS, "themeElements") is Some(elems_id) {
    if first_child(theme_doc, elems_id, A_NS, "clrScheme") is Some(clr_id) {
      for cid in nodes[clr_id].children {
        let slot_node = nodes[cid]
        if slot_node.canonical_namespace_uri() != A_NS {
          continue
        }
        let slot_name = slot_node.local_name
        for scid in slot_node.children {
          let clr = nodes[scid]
          if is_a(clr, "srgbClr") {
            if clr.attribute("val") is Some(hex) &&
              parse_hex_rgb(hex) is Some((r, g, b)) {
              colors.push((slot_name, r, g, b))
              break
            }
          } else if is_a(clr, "sysClr") {
            let hex_opt = match clr.attribute("lastClr") {
              Some(v) => Some(v)
              None => clr.attribute("val")
            }
            if hex_opt is Some(hex) && parse_hex_rgb(hex) is Some((r, g, b)) {
              colors.push((slot_name, r, g, b))
              break
            }
          }
        }
      }
    }
    if first_child(theme_doc, elems_id, A_NS, "fontScheme") is Some(fnt_id) {
      if first_child(theme_doc, fnt_id, A_NS, "majorFont") is Some(maj_id) {
        if first_child(theme_doc, maj_id, A_NS, "latin") is Some(latin_id) {
          major_font = nodes[latin_id].attribute("typeface").unwrap_or("")
        }
      }
      if first_child(theme_doc, fnt_id, A_NS, "minorFont") is Some(min_id) {
        if first_child(theme_doc, min_id, A_NS, "latin") is Some(latin_id) {
          minor_font = nodes[latin_id].attribute("typeface").unwrap_or("")
        }
      }
    }
  }
  @model.ThemeModel::new(
    part_path=theme_part,
    colors~,
    major_font~,
    minor_font~,
  )
}

///|
/// Lazily open a PPTX archive from a versioned `ByteSource`.
/// Parses ONLY presentation metadata, presentation rels, and theme XML.
/// Never parses slide XMLs or decodes media bytes.
pub fn PptxContainer::open_source(
  source : @archive.ByteSource,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> (PptxContainer, @edit.PresentationSession) raise @base.CoreError {
  let opc = @opc.OpcPackage::open_source(source, budget?, cancel?)
  let main_part = resolve_presentation_part(opc)
  let pres_xml = opc.read_xml(main_part)
  let supported = supported_pptx_namespaces()
  @xml.check_document_must_understand(pres_xml, supported)
  let root = pres_xml.root()
  guard is_p(root, "presentation") else {
    raise @base.InvalidTarget(
      reason="invalid PPTX main part root element <\{root.qualified_name}>",
    )
  }
  let mut slide_width_emu = 12192000L
  let mut slide_height_emu = 6858000L
  if first_child(pres_xml, root.id, P_NS, "sldSz") is Some(sz_id) {
    let sz_node = pres_xml.nodes()[sz_id]
    if sz_node.attribute("cx") is Some(vcx) &&
      parse_i64_str(vcx) is Some(cx) &&
      cx > 0L {
      slide_width_emu = cx
    }
    if sz_node.attribute("cy") is Some(vcy) &&
      parse_i64_str(vcy) is Some(cy) &&
      cy > 0L {
      slide_height_emu = cy
    }
  }
  let pres_rels = opc.relationships_for(main_part)
  let slides : Array[@model.SlideSlot] = []
  let seen_ids : Map[UInt64, Bool] = Map([])
  let seen_slide_parts : Map[String, Bool] = Map([])
  if first_child(pres_xml, root.id, P_NS, "sldIdLst") is Some(lst_id) {
    let nodes = pres_xml.nodes()
    for cid in nodes[lst_id].children {
      let sld_node = nodes[cid]
      if !is_p(sld_node, "sldId") {
        continue
      }
      guard attr_ooxml(sld_node, "id", R_NS) is Some(rel_id) else {
        raise @base.InvalidTarget(reason="missing r:id on p:sldId element")
      }
      guard find_rel_by_id(pres_rels, rel_id) is Some(rel) &&
        !rel.external &&
        rel.canonical_kind == SLIDE_REL else {
        raise @base.InvalidTarget(
          reason="unresolved slide relationship '\{rel_id}' in \{main_part}",
        )
      }
      guard opc.has_part(rel.target) else {
        raise @base.InvalidTarget(reason="slide part not found: \{rel.target}")
      }
      let slide_part_key = norm_part_key(rel.target)
      guard !seen_slide_parts.contains(slide_part_key) else {
        raise @base.CorruptFormat(
          part=main_part,
          reason="duplicate slide target part in presentation.xml sldIdLst: \{rel.target}",
        )
      }
      seen_slide_parts[slide_part_key] = true
      let numeric_id = match sld_node.attribute("id") {
        Some(raw) =>
          match parse_u32_str(raw) {
            Some(v) => v.to_uint64()
            None =>
              raise @base.InvalidTarget(reason="invalid p:sldId/@id: \{raw}")
          }
        None => (256 + slides.length()).to_uint64()
      }
      guard !seen_ids.contains(numeric_id) else {
        raise @base.InvalidTarget(reason="duplicate p:sldId/@id: \{numeric_id}")
      }
      seen_ids[numeric_id] = true
      slides.push(
        @model.SlideSlot::new(
          slide_id=@base.NodeId::new(numeric_id),
          part_path=rel.target,
          rel_id~,
        ),
      )
    }
  }
  let first_readable_bytes = opc.bytes_read()
  let mut theme_part : String? = None
  for rel in pres_rels {
    if !rel.external &&
      rel.canonical_kind == THEME_REL &&
      opc.has_part(rel.target) {
      theme_part = Some(rel.target)
      break
    }
  }
  if theme_part is None && opc.has_part("ppt/theme/theme1.xml") {
    theme_part = Some("ppt/theme/theme1.xml")
  }
  let (theme_xml, theme_model) = match theme_part {
    Some(tp) => {
      let doc = opc.read_xml(tp)
      (Some(doc), parse_theme_model(tp, doc))
    }
    None => (None, @model.ThemeModel::new(part_path="ppt/theme/theme1.xml"))
  }
  let cd_digest = opc.archive().central_directory_digest()
  let origin_digest = "pptx-origin:\{source.source_id()}:v\{source.expected_version()}:\{main_part}:len=\{source.length()}:cd=\{cd_digest}"
  let initial_state = @model.PresentationState::new(
    slides~,
    theme=theme_model,
    slide_width_emu~,
    slide_height_emu~,
    signed=opc.is_signed(),
  )
  let session = @edit.PresentationSession::new(
    doc_id~,
    origin_digest~,
    initial_state~,
  )
  let editable_bytes = opc.bytes_read()
  let mut init_next_slide_id = 256UL
  for slot in slides {
    if slot.slide_id.value() >= init_next_slide_id {
      init_next_slide_id = slot.slide_id.value() + 1UL
    }
  }
  let container : PptxContainer = {
    opc,
    main_part,
    pres_xml,
    theme_part,
    theme_xml,
    slide_xml_cache: Map([]),
    decoded_slide_set: Map([]),
    decoded_slide_parts: 0,
    decoded_media_set: Map([]),
    decoded_media_parts: 0,
    rel_index_ready: false,
    rel_index_builds: 0,
    last_delete_inspected_owners: 0,
    initial_slide_parts: seen_slide_parts,
    pres_ref_index: None,
    pres_ref_index_builds: 0,
    inbound_refs_by_target: Map([]),
    outbound_rels_by_owner: Map([]),
    canonical_part_names: Map([]),
    overlay_rels_by_owner: Map([]),
    overlay_inbound_by_target: Map([]),
    overlay_canonical_owners: Map([]),
    next_slide_id: init_next_slide_id,
    next_slide_num: 1,
    next_pres_rel_num: 1,
    first_readable_bytes,
    editable_bytes,
    origin_digest,
  }
  (container, session)
}

///|
/// Lazily open a PPTX archive from immutable in-memory bytes.
pub fn PptxContainer::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> (PptxContainer, @edit.PresentationSession) raise @base.CoreError {
  let source = @archive.ByteSource::from_bytes(
    bytes,
    source_id~,
    source_version~,
  )
  PptxContainer::open_source(source, doc_id~, budget?, cancel?)
}

///|
fn parse_cnvpr_id_name(
  doc : @xml.XmlDocument,
  nv_node_id : Int32,
) -> (UInt32, String)? {
  guard first_child(doc, nv_node_id, P_NS, "cNvPr") is Some(cnv_id) else {
    return None
  }
  let cnv = doc.nodes()[cnv_id]
  guard cnv.attribute("id") is Some(raw_id) &&
    parse_u32_str(raw_id) is Some(shape_id) else {
    return None
  }
  let name = cnv.attribute("name").unwrap_or("")
  Some((shape_id, name))
}

///|
fn parse_tx_body_paragraphs(
  doc : @xml.XmlDocument,
  tx_body_id : Int32,
) -> ReadOnlyArray[String] {
  let nodes = doc.nodes()
  let paras : Array[String] = []
  for cid in nodes[tx_body_id].children {
    if !is_a(nodes[cid], "p") {
      continue
    }
    let buf = StringBuilder()
    for pcid in nodes[cid].children {
      let child = nodes[pcid]
      if is_a(child, "r") || is_a(child, "fld") {
        if first_child(doc, pcid, A_NS, "t") is Some(t_id) {
          buf.write_string(collect_subtree_text(doc, t_id))
        }
      } else if is_a(child, "br") {
        buf.write_char('\n')
      }
    }
    paras.push(buf.to_string())
  }
  ReadOnlyArray::from_array(paras)
}

///|
fn parse_sp_shape(
  doc : @xml.XmlDocument,
  sp_id : Int32,
) -> @model.ShapeModel? raise @base.CoreError {
  guard first_child(doc, sp_id, P_NS, "nvSpPr") is Some(nv_id) else {
    return None
  }
  guard parse_cnvpr_id_name(doc, nv_id) is Some((shape_id, name)) else {
    return None
  }
  let mut is_tx_box = false
  if first_child(doc, nv_id, P_NS, "cNvSpPr") is Some(cnvsp_id) {
    match doc.nodes()[cnvsp_id].attribute("txBox") {
      Some("1") | Some("true") => is_tx_box = true
      _ => ()
    }
  }
  let mut bounds = @model.ShapeBoundsEmu::new(x=0L, y=0L, cx=0L, cy=0L)
  let mut fill : @model.ShapeColor? = None
  let mut stroke : @model.ShapeColor? = None
  let mut stroke_width_emu = 0L
  let mut has_prst_geom = false
  if first_child(doc, sp_id, P_NS, "spPr") is Some(sp_pr_id) {
    if first_child(doc, sp_pr_id, A_NS, "xfrm") is Some(xfrm_id) {
      bounds = parse_xfrm_bounds(doc, xfrm_id)
    }
    if first_child(doc, sp_pr_id, A_NS, "prstGeom") is Some(_) {
      has_prst_geom = true
    }
    fill = parse_solid_fill(doc, sp_pr_id)
    if first_child(doc, sp_pr_id, A_NS, "ln") is Some(ln_id) {
      let ln = doc.nodes()[ln_id]
      if ln.attribute("w") is Some(vw) && parse_i64_str(vw) is Some(w) {
        stroke_width_emu = w
      }
      stroke = parse_solid_fill(doc, ln_id)
    }
  }
  let paragraphs = match first_child(doc, sp_id, P_NS, "txBody") {
    Some(tx_id) => parse_tx_body_paragraphs(doc, tx_id)
    None => ReadOnlyArray::from_array([])
  }
  let kind : @model.ShapeKind = if is_tx_box || !has_prst_geom {
    @model.TextBox
  } else {
    @model.Rectangle
  }
  Some(
    @model.ShapeModel::new(
      shape_id~,
      name~,
      kind~,
      bounds_emu=bounds,
      paragraphs~,
      fill~,
      stroke~,
      stroke_width_emu~,
    ),
  )
}

///|
fn parse_pic_shape(
  doc : @xml.XmlDocument,
  pic_id : Int32,
  slide_rels : Array[RelInfo],
  media_targets : Array[String],
) -> @model.ShapeModel? raise @base.CoreError {
  guard first_child(doc, pic_id, P_NS, "nvPicPr") is Some(nv_id) else {
    return None
  }
  guard parse_cnvpr_id_name(doc, nv_id) is Some((shape_id, name)) else {
    return None
  }
  let mut rel_id = ""
  let mut picture_style : @model.PictureStyle? = None
  if first_child(doc, pic_id, P_NS, "blipFill") is Some(bf_id) {
    let blip_opt = first_child(doc, bf_id, A_NS, "blip")
    if blip_opt is Some(blip_id) {
      let blip = doc.nodes()[blip_id]
      rel_id = match attr_ooxml(blip, "embed", R_NS) {
        Some(v) => v
        None => attr_ooxml(blip, "link", R_NS).unwrap_or("")
      }
    }
    picture_style = Some(parse_picture_style(doc, bf_id, blip_opt))
  }
  let target_part = match find_rel_info_by_id(slide_rels, rel_id) {
    Some(rel) => {
      if !rel.external && !media_targets.contains(rel.target) {
        media_targets.push(rel.target)
      }
      rel.target
    }
    None => ""
  }
  let bounds = match first_child(doc, pic_id, P_NS, "spPr") {
    Some(sp_pr_id) =>
      match first_child(doc, sp_pr_id, A_NS, "xfrm") {
        Some(xfrm_id) => parse_xfrm_bounds(doc, xfrm_id)
        None => @model.ShapeBoundsEmu::new(x=0L, y=0L, cx=0L, cy=0L)
      }
    None => @model.ShapeBoundsEmu::new(x=0L, y=0L, cx=0L, cy=0L)
  }
  Some(
    @model.ShapeModel::new(
      shape_id~,
      name~,
      kind=@model.Picture(rel_id~, target_part~),
      bounds_emu=bounds,
      picture_style~,
    ),
  )
}

///|
fn parse_graphic_frame_shape(
  opc : @opc.OpcPackage,
  doc : @xml.XmlDocument,
  gf_id : Int32,
  slide_rels : Array[RelInfo],
) -> @model.ShapeModel? raise @base.CoreError {
  guard first_child(doc, gf_id, P_NS, "nvGraphicFramePr") is Some(nv_id) else {
    return None
  }
  guard parse_cnvpr_id_name(doc, nv_id) is Some((shape_id, name)) else {
    return None
  }
  let bounds = match first_child(doc, gf_id, P_NS, "xfrm") {
    Some(xfrm_id) => parse_xfrm_bounds(doc, xfrm_id)
    None => @model.ShapeBoundsEmu::new(x=0L, y=0L, cx=0L, cy=0L)
  }
  guard first_child(doc, gf_id, A_NS, "graphic") is Some(g_id) else {
    return None
  }
  guard first_child(doc, g_id, A_NS, "graphicData") is Some(gd_id) else {
    return None
  }
  let gd = doc.nodes()[gd_id]
  let c_child = first_child(doc, gd_id, C_NS, "chart")
  if c_child is Some(_) ||
    gd.attribute("uri").map(@xml.normalize_ooxml_uri) == Some(C_NS) {
    let rel_id = match c_child {
      Some(cid) => attr_ooxml(doc.nodes()[cid], "id", R_NS).unwrap_or("")
      None => ""
    }
    let (chart_part, embedded_xlsx_part, external_link, cache) = match
      find_rel_info_by_id(slide_rels, rel_id) {
      Some(rel) =>
        if rel.external {
          (rel.target, None, true, None)
        } else {
          let (xlsx, ext, c) = parse_chart_meta(opc, rel.target)
          (rel.target, xlsx, ext, c)
        }
      None => ("", None, false, None)
    }
    return Some(
      @model.ShapeModel::new(
        shape_id~,
        name~,
        kind=@model.Chart(
          rel_id~,
          chart_part~,
          embedded_xlsx_part~,
          external_link~,
          cache~,
        ),
        bounds_emu=bounds,
      ),
    )
  }
  let rel_ids_child = first_child(doc, gd_id, DGM_NS, "relIds")
  if rel_ids_child is Some(_) ||
    gd.attribute("uri").map(@xml.normalize_ooxml_uri) == Some(DGM_NS) {
    let mut data_part : String? = None
    let mut drawing_part : String? = None
    if rel_ids_child is Some(rid_id) {
      let rid_node = doc.nodes()[rid_id]
      if attr_ooxml(rid_node, "dm", R_NS) is Some(dm_rid) {
        if find_rel_info_by_id(slide_rels, dm_rid) is Some(rel) && !rel.external {
          data_part = Some(rel.target)
        }
      }
    }
    if data_part is None {
      for rel in slide_rels {
        if !rel.external && rel.canonical_kind == DIAGRAM_DATA_REL {
          data_part = Some(rel.target)
          break
        }
      }
    }
    for rel in slide_rels {
      if !rel.external &&
        (
          rel.canonical_kind == DIAGRAM_DRAWING_REL ||
          rel.canonical_kind.to_lower().has_suffix("/diagramdrawing")
        ) {
        drawing_part = Some(rel.target)
        break
      }
    }
    return Some(
      @model.ShapeModel::new(
        shape_id~,
        name~,
        kind=@model.SmartArt(data_part~, drawing_part~),
        bounds_emu=bounds,
      ),
    )
  }
  if first_child(doc, gd_id, A_NS, "tbl") is Some(tbl_id) {
    let table = parse_table_model(doc, tbl_id)
    return Some(
      @model.ShapeModel::new(
        shape_id~,
        name~,
        kind=@model.Rectangle,
        bounds_emu=bounds,
        table=Some(table),
      ),
    )
  }
  None
}

///|
priv struct GroupTransform {
  sx : Double
  sy : Double
  tx : Double
  ty : Double
}

///|
fn GroupTransform::identity() -> GroupTransform {
  { sx: 1.0, sy: 1.0, tx: 0.0, ty: 0.0, }
}

///|
fn GroupTransform::compose_child(
  self : GroupTransform,
  doc : @xml.XmlDocument,
  grp_id : Int32,
) -> GroupTransform {
  guard first_child(doc, grp_id, P_NS, "grpSpPr") is Some(grp_pr_id) &&
    first_child(doc, grp_pr_id, A_NS, "xfrm") is Some(xfrm_id) else {
    return self
  }
  let nodes = doc.nodes()
  let mut off_x = 0.0
  let mut off_y = 0.0
  let mut ext_cx = 0.0
  let mut ext_cy = 0.0
  let mut has_ext = false
  let mut ch_off_x = 0.0
  let mut ch_off_y = 0.0
  let mut ch_ext_cx = 0.0
  let mut ch_ext_cy = 0.0
  let mut has_ch_ext = false
  if first_child(doc, xfrm_id, A_NS, "off") is Some(off_id) {
    let off = nodes[off_id]
    if off.attribute("x") is Some(vx) && parse_i64_str(vx) is Some(px) {
      off_x = px.to_double()
    }
    if off.attribute("y") is Some(vy) && parse_i64_str(vy) is Some(py) {
      off_y = py.to_double()
    }
  }
  if first_child(doc, xfrm_id, A_NS, "ext") is Some(ext_id) {
    let ext = nodes[ext_id]
    if ext.attribute("cx") is Some(vcx) && parse_i64_str(vcx) is Some(pcx) {
      ext_cx = pcx.to_double()
      has_ext = true
    }
    if ext.attribute("cy") is Some(vcy) && parse_i64_str(vcy) is Some(pcy) {
      ext_cy = pcy.to_double()
      has_ext = true
    }
  }
  if first_child(doc, xfrm_id, A_NS, "chOff") is Some(choff_id) {
    let choff = nodes[choff_id]
    if choff.attribute("x") is Some(vx) && parse_i64_str(vx) is Some(px) {
      ch_off_x = px.to_double()
    }
    if choff.attribute("y") is Some(vy) && parse_i64_str(vy) is Some(py) {
      ch_off_y = py.to_double()
    }
  }
  if first_child(doc, xfrm_id, A_NS, "chExt") is Some(chext_id) {
    let chext = nodes[chext_id]
    if chext.attribute("cx") is Some(vcx) && parse_i64_str(vcx) is Some(pcx) {
      ch_ext_cx = pcx.to_double()
      has_ch_ext = true
    }
    if chext.attribute("cy") is Some(vcy) && parse_i64_str(vcy) is Some(pcy) {
      ch_ext_cy = pcy.to_double()
      has_ch_ext = true
    }
  }
  let lsx = if has_ext && has_ch_ext && ch_ext_cx > 0.0 && ext_cx >= 0.0 {
    ext_cx / ch_ext_cx
  } else {
    1.0
  }
  let lsy = if has_ext && has_ch_ext && ch_ext_cy > 0.0 && ext_cy >= 0.0 {
    ext_cy / ch_ext_cy
  } else {
    1.0
  }
  {
    sx: self.sx * lsx,
    sy: self.sy * lsy,
    tx: self.tx + self.sx * (off_x - ch_off_x * lsx),
    ty: self.ty + self.sy * (off_y - ch_off_y * lsy),
  }
}

///|
fn GroupTransform::apply(
  self : GroupTransform,
  bounds : @model.ShapeBoundsEmu,
) -> @model.ShapeBoundsEmu raise @base.CoreError {
  if self.sx == 1.0 && self.sy == 1.0 && self.tx == 0.0 && self.ty == 0.0 {
    return bounds
  }
  let nx = (self.tx + self.sx * bounds.x.to_double()).round().to_int64()
  let ny = (self.ty + self.sy * bounds.y.to_double()).round().to_int64()
  let ncx = (self.sx * bounds.cx.to_double()).round().to_int64().max(0L)
  let ncy = (self.sy * bounds.cy.to_double()).round().to_int64().max(0L)
  @model.ShapeBoundsEmu::new(x=nx, y=ny, cx=ncx, cy=ncy)
}

///|
fn is_inside_mce_choice_with_fallback(
  doc : @xml.XmlDocument,
  node_id : Int32,
) -> Bool {
  let nodes = doc.nodes()
  let mut cur = nodes[node_id].parent
  while cur >= 0 {
    let n = nodes[cur]
    if n.namespace_uri == @xml.MCE_NAMESPACE_URI && n.local_name == "Choice" {
      let alt_id = n.parent
      if alt_id >= 0 {
        let alt = nodes[alt_id]
        if alt.namespace_uri == @xml.MCE_NAMESPACE_URI &&
          alt.local_name == "AlternateContent" {
          for sib_id in alt.children {
            let sib = nodes[sib_id]
            if sib.namespace_uri == @xml.MCE_NAMESPACE_URI &&
              sib.local_name == "Fallback" {
              return true
            }
          }
        }
      }
    }
    cur = n.parent
  }
  false
}

///|
fn collect_non_pic_rel_ids(
  doc : @xml.XmlDocument,
  node_id : Int32,
  effective_pic_ids : Map[Int32, Bool],
  seen : Map[String, Bool],
  out : Array[String],
) -> Unit {
  if effective_pic_ids.contains(node_id) {
    return
  }
  let nodes = doc.nodes()
  let node = nodes[node_id]
  for attr in node.attributes {
    if @xml.normalize_ooxml_uri(attr.namespace_uri) == R_NS &&
      !attr.value.is_empty() &&
      !seen.contains(attr.value) {
      seen[attr.value] = true
      out.push(attr.value)
    }
  }
  for cid in node.children {
    collect_non_pic_rel_ids(doc, cid, effective_pic_ids, seen, out)
  }
}

///|
fn collect_sptree_shapes(
  opc : @opc.OpcPackage,
  doc : @xml.XmlDocument,
  container_id : Int32,
  parent_xfrm : GroupTransform,
  supported : Array[String],
  slide_rels : Array[RelInfo],
  shapes : Array[@model.ShapeModel],
  media_targets : Array[String],
  effective_pic_ids : Map[Int32, Bool],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  for cid in @xml.effective_children(doc, container_id, supported) {
    let child = nodes[cid]
    if is_p(child, "sp") {
      if parse_sp_shape(doc, cid) is Some(shape) {
        let bounds_emu = parent_xfrm.apply(shape.bounds_emu)
        let has_mce_fallback = is_inside_mce_choice_with_fallback(doc, cid)
        shapes.push(
          shape.with_bounds_and_mce_fallback(bounds_emu~, has_mce_fallback~),
        )
      }
    } else if is_p(child, "pic") {
      effective_pic_ids[cid] = true
      if parse_pic_shape(doc, cid, slide_rels, media_targets) is Some(shape) {
        let bounds_emu = parent_xfrm.apply(shape.bounds_emu)
        let has_mce_fallback = is_inside_mce_choice_with_fallback(doc, cid)
        shapes.push(
          shape.with_bounds_and_mce_fallback(bounds_emu~, has_mce_fallback~),
        )
      }
    } else if is_p(child, "graphicFrame") {
      if parse_graphic_frame_shape(opc, doc, cid, slide_rels) is Some(shape) {
        let bounds_emu = parent_xfrm.apply(shape.bounds_emu)
        let has_mce_fallback = is_inside_mce_choice_with_fallback(doc, cid)
        shapes.push(
          shape.with_bounds_and_mce_fallback(bounds_emu~, has_mce_fallback~),
        )
      }
    } else if is_p(child, "grpSp") {
      let next_xfrm = parent_xfrm.compose_child(doc, cid)
      collect_sptree_shapes(
        opc, doc, cid, next_xfrm, supported, slide_rels, shapes, media_targets, effective_pic_ids,
      )
    }
  }
}

///|
/// Lazily parse ONLY slide `slide_index` (`ppt/slides/slideN.xml` + its `.rels`).
/// Never decodes media bytes or other slides.
pub fn PptxContainer::load_slide(
  self : PptxContainer,
  state : @model.PresentationState,
  slide_index : Int32,
) -> (@model.SlideData, String?) raise @base.CoreError {
  guard state.slide_at(slide_index) is Some(slot) else {
    raise @base.OutOfBounds(index=slide_index, len=state.slide_count())
  }
  if slot.loaded is Some(existing) {
    return (existing, slot.layout_part)
  }
  let doc = match state.pending_part_override(slot.part_path) {
    Some(override_bytes) => {
      let parsed = @xml.XmlDocument::parse_bytes(override_bytes)
      if !self.decoded_slide_set.contains(slot.part_path) {
        self.decoded_slide_set[slot.part_path] = true
        self.decoded_slide_parts += 1
      }
      parsed
    }
    None =>
      match self.slide_xml_cache.get(slot.part_path) {
        Some(cached) => cached
        None => {
          let parsed = self.opc.read_xml(slot.part_path)
          self.slide_xml_cache[slot.part_path] = parsed
          if !self.decoded_slide_set.contains(slot.part_path) {
            self.decoded_slide_set[slot.part_path] = true
            self.decoded_slide_parts += 1
          }
          parsed
        }
      }
  }
  let supported = supported_pptx_namespaces()
  @xml.check_document_must_understand(doc, supported)
  let root = doc.root()
  guard is_p(root, "sld") else {
    raise @base.InvalidTarget(
      reason="invalid slide root element <\{root.qualified_name}> in \{slot.part_path}",
    )
  }
  let slide_rels = collect_part_rels(self.opc, state, slot.part_path)
  let rel_entries : Array[@model.SlideRelEntry] = Array(
    capacity=slide_rels.length(),
  )
  let mut layout_part : String? = None
  for rel in slide_rels {
    if !rel.external && rel.canonical_kind == SLIDE_LAYOUT_REL {
      layout_part = Some(rel.target)
    }
    rel_entries.push(@model.SlideRelEntry::{
      id: rel.id,
      rel_type: rel.canonical_kind,
      target_part: rel.target,
      external: rel.external,
    })
  }
  let shapes : Array[@model.ShapeModel] = []
  let media_targets : Array[String] = []
  let effective_pic_ids : Map[Int32, Bool] = Map([])
  if first_child(doc, root.id, P_NS, "cSld") is Some(csld_id) {
    if first_child(doc, csld_id, P_NS, "spTree") is Some(tree_id) {
      collect_sptree_shapes(
        self.opc,
        doc,
        tree_id,
        GroupTransform::identity(),
        supported,
        slide_rels,
        shapes,
        media_targets,
        effective_pic_ids,
      )
    }
  }
  let non_pic_seen : Map[String, Bool] = Map([])
  let non_pic_rel_ids : Array[String] = []
  collect_non_pic_rel_ids(
    doc,
    root.id,
    effective_pic_ids,
    non_pic_seen,
    non_pic_rel_ids,
  )
  let data = @model.SlideData::new(
    slide_id=slot.slide_id,
    part_path=slot.part_path,
    shapes=ReadOnlyArray::from_array(shapes),
    rels=ReadOnlyArray::from_array(rel_entries),
    media_targets=ReadOnlyArray::from_array(media_targets),
    non_pic_rel_ids=ReadOnlyArray::from_array(non_pic_rel_ids),
  )
  (data, layout_part)
}
