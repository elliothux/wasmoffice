///|
/// Surgical PPTX writer rewriting ONLY dirty slide XML parts, dirty theme XML,
/// dirty slide `.rels` (when picture rels were removed), pending chart/xlsx overrides,
/// and unreferenced deleted media parts. All untouched parts pass through byte-for-byte.

///|
/// Telemetry describing how a PPTX archive save executed.
#derive(Debug, Eq)
pub struct PptxSaveMetrics {
  rewritten_parts : Int32
  passthrough_parts : Int32
  deleted_parts : Int32
  bytes_read : Int32
  serialized_xml_parts : ReadOnlyArray[String]
}

///|
fn record_shape_node_id(
  out : Map[UInt32, Array[Int32]],
  sid : UInt32,
  node_id : Int32,
) -> Unit {
  match out.get(sid) {
    Some(list) => list.push(node_id)
    None => out[sid] = [node_id]
  }
}

///|
fn find_shape_nodes_in_tree(
  doc : @xml.XmlDocument,
  container_id : Int32,
  supported : Array[String],
  out : Map[UInt32, Array[Int32]],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  for cid in @xml.effective_children(doc, container_id, supported) {
    let child = nodes[cid]
    if is_p(child, "sp") {
      if first_child(doc, cid, P_NS, "nvSpPr") is Some(nv_id) &&
        parse_cnvpr_id_name(doc, nv_id) is Some((sid, _)) {
        record_shape_node_id(out, sid, cid)
      }
    } else if is_p(child, "pic") {
      if first_child(doc, cid, P_NS, "nvPicPr") is Some(nv_id) &&
        parse_cnvpr_id_name(doc, nv_id) is Some((sid, _)) {
        record_shape_node_id(out, sid, cid)
      }
    } else if is_p(child, "graphicFrame") {
      if first_child(doc, cid, P_NS, "nvGraphicFramePr") is Some(nv_id) &&
        parse_cnvpr_id_name(doc, nv_id) is Some((sid, _)) {
        record_shape_node_id(out, sid, cid)
      }
    } else if is_p(child, "grpSp") {
      find_shape_nodes_in_tree(doc, cid, supported, out)
    }
  }
}

///|
fn extract_paragraph_style_raw(
  doc : @xml.XmlDocument,
  p_node_id : Int32,
) -> (String, String, String) raise @base.CoreError {
  let nodes = doc.nodes()
  let mut ppr_raw = ""
  let mut rpr_raw = ""
  let mut end_rpr_raw = ""
  let mut saw_run = false
  for cid in nodes[p_node_id].children {
    let child = nodes[cid]
    if is_a(child, "pPr") {
      ppr_raw = doc.raw_slice(cid).to_owned()
    } else if is_a(child, "endParaRPr") {
      end_rpr_raw = doc.raw_slice(cid).to_owned()
    } else if is_a(child, "r") && !saw_run {
      saw_run = true
      if first_child(doc, cid, A_NS, "rPr") is Some(rpr_id) {
        rpr_raw = doc.raw_slice(rpr_id).to_owned()
      }
    }
  }
  (ppr_raw, rpr_raw, end_rpr_raw)
}

///|
fn build_a_run_xml(
  a_prefix : String,
  a_xmlns : String,
  rpr_raw : String,
  text : String,
) -> String raise @base.CoreError {
  let buf = StringBuilder()
  let len = text.length()
  let mut seg_start = 0
  let mut i = 0
  while i < len {
    let cu = text[i]
    if cu == '\n' {
      if i > seg_start {
        let seg = text.unsafe_substring(start=seg_start, end=i)
        let preserve = if needs_xml_space_preserve(seg) {
          " xml:space=\"preserve\""
        } else {
          ""
        }
        buf.write_string(
          "<\{a_prefix}r\{a_xmlns}>\{rpr_raw}<\{a_prefix}t\{preserve}>\{@xml.escape_xml_text(seg)}</\{a_prefix}t></\{a_prefix}r>",
        )
      }
      buf.write_string("<\{a_prefix}br\{a_xmlns}/>")
      seg_start = i + 1
    }
    i += 1
  }
  if seg_start < len || len == 0 {
    let seg = if seg_start < len {
      text.unsafe_substring(start=seg_start, end=len)
    } else {
      ""
    }
    let preserve = if needs_xml_space_preserve(seg) {
      " xml:space=\"preserve\""
    } else {
      ""
    }
    buf.write_string(
      "<\{a_prefix}r\{a_xmlns}>\{rpr_raw}<\{a_prefix}t\{preserve}>\{@xml.escape_xml_text(seg)}</\{a_prefix}t></\{a_prefix}r>",
    )
  }
  buf.to_string()
}

///|
fn append_single_paragraph_patch(
  doc : @xml.XmlDocument,
  p_node_id : Int32,
  new_text : String,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  let p_node = nodes[p_node_id]
  let (a_prefix, a_xmlns) = doc.resolve_tag_context(p_node_id, A_NS)
  let mut ppr_raw = ""
  let mut end_rpr_raw = ""
  let mut first_rpr_raw = ""
  let mut run_count = 0
  let mut single_t_id : Int32? = None
  let mut has_br_or_fld = false
  for cid in p_node.children {
    let child = nodes[cid]
    if is_a(child, "pPr") {
      ppr_raw = doc.raw_slice(cid).to_owned()
    } else if is_a(child, "endParaRPr") {
      end_rpr_raw = doc.raw_slice(cid).to_owned()
    } else if is_a(child, "r") {
      if run_count == 0 {
        if first_child(doc, cid, A_NS, "rPr") is Some(rpr_id) {
          first_rpr_raw = doc.raw_slice(rpr_id).to_owned()
        }
        single_t_id = first_child(doc, cid, A_NS, "t")
      }
      run_count += 1
    } else if is_a(child, "br") || is_a(child, "fld") {
      has_br_or_fld = true
    }
  }
  // Fast surgical path: single run, single <a:t>, no line breaks -> patch ONLY <a:t>!
  if !has_br_or_fld &&
    run_count == 1 &&
    !new_text.contains("\n") &&
    single_t_id is Some(t_id) {
    let t_node = nodes[t_id]
    let escaped = @xml.escape_xml_text(new_text)
    doc.verify_fragment_well_formed(t_id, escaped)
    let want_preserve = needs_xml_space_preserve(new_text)
    let existing_space = t_node.find_attribute("space", uri=XML_NS)
    if t_node.empty {
      let space_attr = if want_preserve {
        " xml:space=\"preserve\""
      } else {
        ""
      }
      patches.push(
        @xml.XmlPatch::new(
          start=t_node.raw_end - 2,
          end=t_node.raw_end,
          replacement="\{space_attr}>\{escaped}</\{t_node.qualified_name}>",
        ),
      )
      return
    }
    match existing_space {
      Some(attr) =>
        if want_preserve && attr.value != "preserve" {
          patches.push(
            @xml.XmlPatch::new(
              start=attr.value_start,
              end=attr.value_end,
              replacement="preserve",
            ),
          )
          patches.push(
            @xml.XmlPatch::new(
              start=t_node.opening_end,
              end=t_node.closing_start,
              replacement=escaped,
            ),
          )
        } else {
          patches.push(
            @xml.XmlPatch::new(
              start=t_node.opening_end,
              end=t_node.closing_start,
              replacement=escaped,
            ),
          )
        }
      None =>
        if want_preserve {
          patches.push(
            @xml.XmlPatch::new(
              start=t_node.opening_end - 1,
              end=t_node.closing_start,
              replacement=" xml:space=\"preserve\">\{escaped}",
            ),
          )
        } else {
          patches.push(
            @xml.XmlPatch::new(
              start=t_node.opening_end,
              end=t_node.closing_start,
              replacement=escaped,
            ),
          )
        }
    }
    return
  }
  let inner = ppr_raw +
    build_a_run_xml(a_prefix, a_xmlns, first_rpr_raw, new_text) +
    end_rpr_raw
  doc.verify_fragment_semantic(p_node_id, inner, expected_canonical_ns=A_NS)
  if p_node.empty {
    patches.push(
      @xml.XmlPatch::new(
        start=p_node.raw_end - 2,
        end=p_node.raw_end,
        replacement=">\{inner}</\{p_node.qualified_name}>",
      ),
    )
  } else {
    patches.push(
      @xml.XmlPatch::new(
        start=p_node.opening_end,
        end=p_node.closing_start,
        replacement=inner,
      ),
    )
  }
}

///|
fn append_tx_body_paragraphs_patches(
  doc : @xml.XmlDocument,
  tx_id : Int32,
  paragraphs : ReadOnlyArray[String],
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  let tx_node = nodes[tx_id]
  let (a_prefix, a_xmlns) = doc.resolve_tag_context(tx_id, A_NS)
  let existing_ps : Array[Int32] = []
  for cid in tx_node.children {
    if is_a(nodes[cid], "p") {
      existing_ps.push(cid)
    }
  }
  // ECMA-376 CT_TextBody requires at least one <a:p> child (p+, minOccurs="1").
  if paragraphs.is_empty() {
    if existing_ps.is_empty() {
      let empty_p = "<\{a_prefix}p\{a_xmlns}/>"
      doc.verify_fragment_semantic(tx_id, empty_p, expected_canonical_ns=A_NS)
      if tx_node.empty {
        patches.push(
          @xml.XmlPatch::new(
            start=tx_node.raw_end - 2,
            end=tx_node.raw_end,
            replacement=">\{empty_p}</\{tx_node.qualified_name}>",
          ),
        )
      } else {
        patches.push(
          @xml.XmlPatch::new(
            start=tx_node.closing_start,
            end=tx_node.closing_start,
            replacement=empty_p,
          ),
        )
      }
      return
    }
    let first_p = nodes[existing_ps[0]]
    let (ppr_raw, _, end_rpr_raw) = extract_paragraph_style_raw(
      doc,
      existing_ps[0],
    )
    let inner = ppr_raw + end_rpr_raw
    if !inner.is_empty() {
      doc.verify_fragment_semantic(
        existing_ps[0],
        inner,
        expected_canonical_ns=A_NS,
      )
    }
    if !first_p.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=first_p.opening_end,
          end=first_p.closing_start,
          replacement=inner,
        ),
      )
    }
    for i in 1..<existing_ps.length() {
      let p_node = nodes[existing_ps[i]]
      patches.push(
        @xml.XmlPatch::new(
          start=p_node.raw_start,
          end=p_node.raw_end,
          replacement="",
        ),
      )
    }
    return
  }
  let shared = if existing_ps.length() < paragraphs.length() {
    existing_ps.length()
  } else {
    paragraphs.length()
  }
  for i in 0..<shared {
    append_single_paragraph_patch(doc, existing_ps[i], paragraphs[i], patches)
  }
  if paragraphs.length() > existing_ps.length() {
    let (tpl_ppr, tpl_rpr, tpl_end_rpr) = if existing_ps.is_empty() {
      ("", "", "")
    } else {
      extract_paragraph_style_raw(doc, existing_ps[existing_ps.length() - 1])
    }
    let buf = StringBuilder()
    for i in existing_ps.length()..<paragraphs.length() {
      buf.write_string("<\{a_prefix}p\{a_xmlns}>")
      buf.write_string(tpl_ppr)
      buf.write_string(
        build_a_run_xml(a_prefix, a_xmlns, tpl_rpr, paragraphs[i]),
      )
      buf.write_string(tpl_end_rpr)
      buf.write_string("</\{a_prefix}p>")
    }
    let frag = buf.to_string()
    doc.verify_fragment_semantic(tx_id, frag, expected_canonical_ns=A_NS)
    if tx_node.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=tx_node.raw_end - 2,
          end=tx_node.raw_end,
          replacement=">\{frag}</\{tx_node.qualified_name}>",
        ),
      )
    } else {
      patches.push(
        @xml.XmlPatch::new(
          start=tx_node.closing_start,
          end=tx_node.closing_start,
          replacement=frag,
        ),
      )
    }
  } else if existing_ps.length() > paragraphs.length() {
    for i in paragraphs.length()..<existing_ps.length() {
      let p_node = nodes[existing_ps[i]]
      patches.push(
        @xml.XmlPatch::new(
          start=p_node.raw_start,
          end=p_node.raw_end,
          replacement="",
        ),
      )
    }
  }
}

///|
fn append_shape_text_patches(
  doc : @xml.XmlDocument,
  sp_node_id : Int32,
  paragraphs : ReadOnlyArray[String],
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  let sp_node = nodes[sp_node_id]
  match first_child(doc, sp_node_id, P_NS, "txBody") {
    None => {
      if paragraphs.is_empty() {
        return
      }
      let (p_prefix, p_xmlns) = doc.resolve_tag_context(sp_node_id, P_NS)
      let (a_prefix, a_xmlns) = doc.resolve_tag_context(sp_node_id, A_NS)
      let buf = StringBuilder()
      buf.write_string(
        "<\{p_prefix}txBody\{p_xmlns}><\{a_prefix}bodyPr\{a_xmlns}/><\{a_prefix}lstStyle\{a_xmlns}/>",
      )
      for para in paragraphs {
        buf.write_string("<\{a_prefix}p\{a_xmlns}>")
        buf.write_string(build_a_run_xml(a_prefix, a_xmlns, "", para))
        buf.write_string("</\{a_prefix}p>")
      }
      buf.write_string("</\{p_prefix}txBody>")
      let frag = buf.to_string()
      doc.verify_fragment_semantic(sp_node_id, frag, expected_canonical_ns=P_NS)
      let insert_pos = match first_child(doc, sp_node_id, P_NS, "extLst") {
        Some(ext_id) => nodes[ext_id].raw_start
        None => sp_node.closing_start
      }
      patches.push(
        @xml.XmlPatch::new(start=insert_pos, end=insert_pos, replacement=frag),
      )
    }
    Some(tx_id) =>
      append_tx_body_paragraphs_patches(doc, tx_id, paragraphs, patches)
  }
}

///|
/// Surgically mutate only edited shape text nodes and removed shape elements inside a slide XML.
/// Preserves all untouched shapes, same-name objects, attributes, unknown extensions, and namespaces.
pub fn serialize_slide_xml_surgical(
  doc : @xml.XmlDocument,
  slide_data : @model.SlideData,
) -> Bytes raise @base.CoreError {
  let root = doc.root()
  guard first_child(doc, root.id, P_NS, "cSld") is Some(csld_id) &&
    first_child(doc, csld_id, P_NS, "spTree") is Some(tree_id) else {
    return @utf8.encode(doc.source())
  }
  let xml_shapes : Map[UInt32, Array[Int32]] = Map([])
  find_shape_nodes_in_tree(
    doc,
    tree_id,
    supported_pptx_namespaces(),
    xml_shapes,
  )
  let current_shapes : Map[UInt32, @model.ShapeModel] = Map([])
  let duplicate_current : Map[UInt32, Bool] = Map([])
  for shape in slide_data.shapes {
    if current_shapes.contains(shape.shape_id) {
      duplicate_current[shape.shape_id] = true
    } else {
      current_shapes[shape.shape_id] = shape
    }
  }
  let patches : Array[@xml.XmlPatch] = []
  let nodes = doc.nodes()
  for sid, node_ids in xml_shapes {
    match current_shapes.get(sid) {
      None => {
        if node_ids.length() > 1 {
          raise @base.InvalidTarget(
            reason="ambiguous duplicate shape id \{sid} on slide \{slide_data.part_path}",
          )
        }
        let node_id = node_ids[0]
        if is_inside_mce_choice_with_fallback(doc, node_id) {
          raise @base.UnsupportedConstruct(
            reason="cannot delete shape \{sid} inside mc:Choice with mc:Fallback sibling",
          )
        }
        let node = nodes[node_id]
        patches.push(
          @xml.XmlPatch::new(
            start=node.raw_start,
            end=node.raw_end,
            replacement="",
          ),
        )
      }
      Some(shape) =>
        if shape.dirty {
          if node_ids.length() > 1 || duplicate_current.contains(sid) {
            raise @base.InvalidTarget(
              reason="ambiguous duplicate shape id \{sid} on slide \{slide_data.part_path}",
            )
          }
          let node_id = node_ids[0]
          let node = nodes[node_id]
          let any_specific = shape.dirty_text ||
            shape.dirty_bounds ||
            shape.dirty_picture_style ||
            shape.dirty_table
          let patch_text = shape.dirty_text || !any_specific
          let needs_patch = shape.dirty_bounds ||
            (shape.dirty_picture_style && is_p(node, "pic")) ||
            (shape.dirty_table && is_p(node, "graphicFrame")) ||
            (patch_text && is_p(node, "sp"))
          if needs_patch {
            if shape.has_mce_fallback ||
              is_inside_mce_choice_with_fallback(doc, node_id) {
              raise @base.UnsupportedConstruct(
                reason="cannot edit shape \{sid} inside mc:Choice with mc:Fallback sibling",
              )
            }
            if shape.is_smart_art() && patch_text {
              raise @base.UnsupportedConstruct(
                reason="cannot safely rebuild SmartArt preview without diagram solver",
              )
            }
            if shape.dirty_bounds {
              append_shape_bounds_patches(
                doc,
                node_id,
                shape.bounds_emu,
                patches,
              )
            }
            if shape.dirty_picture_style && is_p(node, "pic") {
              if shape.picture_style is Some(pstyle) {
                append_picture_style_patches(doc, node_id, pstyle, patches)
              }
            }
            if shape.dirty_table && is_p(node, "graphicFrame") {
              if shape.table is Some(tbl) {
                append_table_text_patches(doc, node_id, tbl, patches)
              }
            }
            if patch_text && is_p(node, "sp") {
              append_shape_text_patches(doc, node_id, shape.paragraphs, patches)
            }
          }
        }
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}

///|
fn serialize_slide_rels_surgical(
  opc : @opc.OpcPackage,
  state : @model.PresentationState,
  slide_part : String,
  slide_data : @model.SlideData,
) -> (String, Bytes)? raise @base.CoreError {
  let rels_path = @opc.rels_path_for_part(slide_part)
  let raw_bytes : Bytes = match state.pending_part_override(rels_path) {
    Some(b) => b
    None =>
      if opc.has_part(rels_path) {
        opc.read_part(rels_path)
      } else {
        return None
      }
  }
  let (orig_rels, rels_doc) = parse_rels_bytes(slide_part, raw_bytes)
  if orig_rels.is_empty() || slide_data.rels.length() >= orig_rels.length() {
    return None
  }
  let kept : Map[String, Bool] = Map([])
  for rel in slide_data.rels {
    kept[rel.id] = true
  }
  let mut any_removed = false
  for rel in orig_rels {
    if !kept.contains(rel.id) {
      any_removed = true
      break
    }
  }
  if !any_removed {
    return None
  }
  let patches : Array[@xml.XmlPatch] = []
  let nodes = rels_doc.nodes()
  for cid in rels_doc.root().children {
    let child = nodes[cid]
    if child.local_name == "Relationship" {
      if child.attribute("Id") is Some(id) && !kept.contains(id) {
        patches.push(
          @xml.XmlPatch::new(
            start=child.raw_start,
            end=child.raw_end,
            replacement="",
          ),
        )
      }
    }
  }
  if patches.is_empty() {
    return None
  }
  let patched = @xml.apply_text_patches(rels_doc.source(), patches)
  Some((rels_path, @utf8.encode(patched)))
}

///|
fn is_theme_color_child(node : @xml.XmlNode) -> Bool {
  if node.canonical_namespace_uri() != A_NS {
    return false
  }
  match node.local_name {
    "srgbClr" | "sysClr" | "prstClr" | "hslClr" | "scrgbClr" | "schemeClr" =>
      true
    _ => false
  }
}

///|
fn serialize_theme_xml_surgical(
  doc : @xml.XmlDocument,
  theme : @model.ThemeModel,
) -> Bytes raise @base.CoreError {
  let root = doc.root()
  guard first_child(doc, root.id, A_NS, "themeElements") is Some(elems_id) &&
    first_child(doc, elems_id, A_NS, "clrScheme") is Some(clr_id) else {
    return @utf8.encode(doc.source())
  }
  let nodes = doc.nodes()
  let patches : Array[@xml.XmlPatch] = []
  let present_slots : Map[String, Bool] = Map([])
  for cid in nodes[clr_id].children {
    let slot_node = nodes[cid]
    if slot_node.canonical_namespace_uri() != A_NS {
      continue
    }
    let slot_name = slot_node.local_name
    let canonical = @model.canonical_theme_slot(slot_name)
    present_slots[canonical] = true
    if !theme.is_slot_dirty(canonical) {
      continue
    }
    guard theme.color(canonical) is Some((r, g, b)) else { continue }
    let hex = format_hex_rgb(r, g, b)
    let (a_prefix, a_xmlns) = doc.resolve_tag_context(cid, A_NS)
    let replacement = "<\{a_prefix}srgbClr\{a_xmlns} val=\"\{hex}\"/>"
    doc.verify_fragment_semantic(cid, replacement, expected_canonical_ns=A_NS)
    let mut color_child_id : Int32? = None
    for scid in slot_node.children {
      if is_theme_color_child(nodes[scid]) {
        color_child_id = Some(scid)
        break
      }
    }
    match color_child_id {
      Some(ccid) => {
        let cc = nodes[ccid]
        if is_a(cc, "srgbClr") &&
          cc.children.is_empty() &&
          cc.find_attribute("val") is Some(attr) &&
          attr.value.to_upper() == hex {
          continue
        }
        patches.push(
          @xml.XmlPatch::new(start=cc.raw_start, end=cc.raw_end, replacement~),
        )
      }
      None =>
        if slot_node.empty {
          patches.push(
            @xml.XmlPatch::new(
              start=slot_node.raw_end - 2,
              end=slot_node.raw_end,
              replacement=">\{replacement}</\{slot_node.qualified_name}>",
            ),
          )
        } else {
          patches.push(
            @xml.XmlPatch::new(
              start=slot_node.closing_start,
              end=slot_node.closing_start,
              replacement~,
            ),
          )
        }
    }
  }
  let (a_prefix, a_xmlns) = doc.resolve_tag_context(clr_id, A_NS)
  let missing_buf = StringBuilder()
  for entry in theme.colors {
    if theme.is_slot_dirty(entry.0) && !present_slots.contains(entry.0) {
      let hex = format_hex_rgb(entry.1, entry.2, entry.3)
      missing_buf.write_string(
        "<\{a_prefix}\{entry.0}\{a_xmlns}><\{a_prefix}srgbClr\{a_xmlns} val=\"\{hex}\"/></\{a_prefix}\{entry.0}>",
      )
    }
  }
  let missing = missing_buf.to_string()
  if !missing.is_empty() {
    doc.verify_fragment_semantic(clr_id, missing, expected_canonical_ns=A_NS)
    let clr_node = nodes[clr_id]
    if clr_node.empty {
      patches.push(
        @xml.XmlPatch::new(
          start=clr_node.raw_end - 2,
          end=clr_node.raw_end,
          replacement=">\{missing}</\{clr_node.qualified_name}>",
        ),
      )
    } else {
      patches.push(
        @xml.XmlPatch::new(
          start=clr_node.closing_start,
          end=clr_node.closing_start,
          replacement=missing,
        ),
      )
    }
  }
  let patched = @xml.apply_text_patches(doc.source(), patches)
  @utf8.encode(patched)
}

///|
/// Surgically save `state` over `container`, rewriting ONLY dirty slide XML parts,
/// dirty theme XML, dirty slide `.rels` (only when picture rels were removed),
/// staged chart/xlsx overrides, and unreferenced deleted media.
pub fn PptxContainer::save(
  self : PptxContainer,
  state : @model.PresentationState,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (Bytes, PptxSaveMetrics) raise @base.CoreError {
  cancel.check()
  if state.is_signed() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="signed PPTX package cannot be saved",
    )
  }
  if !state.has_pending_changes() {
    let (out, metrics) = self.opc.save_with_updates([], cancel~)
    return (
      out,
      PptxSaveMetrics::{
        rewritten_parts: metrics.rewritten_parts,
        passthrough_parts: metrics.passthrough_parts,
        deleted_parts: metrics.deleted_parts,
        bytes_read: metrics.bytes_read,
        serialized_xml_parts: ReadOnlyArray::from_array([]),
      },
    )
  }
  let staged : Map[String, (String, Bytes, String?)] = Map([])
  let staged_order : Array[String] = []
  let stage = (name : String, bytes : Bytes, ct : String?) => {
    let key = name.to_lower()
    match staged.get(key) {
      Some((existing_name, _, existing_ct)) => {
        let merged_ct = match ct {
          Some(c) => Some(c)
          None => existing_ct
        }
        staged[key] = (existing_name, bytes, merged_ct)
      }
      None => {
        staged_order.push(key)
        staged[key] = (name, bytes, ct)
      }
    }
  }
  for pair in state.pending_part_overrides() {
    let ct = if self.opc.has_part(pair.0) {
      None
    } else {
      state.pending_part_content_type(pair.0)
    }
    stage(pair.0, pair.1, ct)
  }
  for slide_id in state.dirty_slide_ids() {
    guard state.slide_by_id(slide_id) is Some(slot) else { continue }
    guard slot.dirty && slot.loaded is Some(slide_data) else { continue }
    let skey = slot.part_path.to_lower()
    let slide_doc = match staged.get(skey) {
      Some((_, bytes, _)) => @xml.XmlDocument::parse_bytes(bytes)
      None =>
        match self.slide_xml_cache.get(slot.part_path) {
          Some(doc) => doc
          None => {
            let doc = self.opc.read_xml(slot.part_path)
            self.slide_xml_cache[slot.part_path] = doc
            doc
          }
        }
    }
    let slide_bytes = serialize_slide_xml_surgical(slide_doc, slide_data)
    let slide_ct = if self.opc.has_part(slot.part_path) {
      None
    } else {
      state.pending_part_content_type(slot.part_path)
    }
    stage(slot.part_path, slide_bytes, slide_ct)
    if serialize_slide_rels_surgical(
        self.opc,
        state,
        slot.part_path,
        slide_data,
      )
      is Some((rels_path, rels_bytes)) {
      stage(rels_path, rels_bytes, None)
    }
  }
  if state.theme().dirty {
    if self.theme_part is Some(tp) && self.theme_xml is Some(tdoc) {
      let theme_bytes = serialize_theme_xml_surgical(tdoc, state.theme())
      stage(tp, theme_bytes, None)
    }
  }
  if state.is_presentation_dirty() {
    let live_slide_rids = collect_live_slide_rids(
      self.opc,
      self.main_part,
      state,
    )
    let pres_bytes = serialize_presentation_xml_surgical(
      self.pres_xml,
      state,
      extra_live_rids=live_slide_rids,
    )
    stage(self.main_part, pres_bytes, None)
    let (pres_rels_path, pres_rels_bytes) = serialize_presentation_rels_surgical(
      self.opc,
      self.main_part,
      state,
    )
    stage(pres_rels_path, pres_rels_bytes, None)
  }
  let updates : Array[@opc.PartUpdate] = []
  let serialized : Array[String] = []
  for key in staged_order {
    let (name, bytes, content_type) = staged[key]
    updates.push(@opc.SetPart(name~, bytes~, content_type~))
    if key.has_suffix(".xml") || key.has_suffix(".rels") {
      serialized.push(name)
    }
  }
  let emitted_deletes : Map[String, Bool] = Map([])
  for part_path in state.pending_deleted_parts() {
    let key = part_path.to_lower()
    if !staged.contains(key) &&
      !emitted_deletes.contains(key) &&
      self.opc.has_part(part_path) {
      emitted_deletes[key] = true
      updates.push(@opc.DeletePart(name=part_path))
    }
  }
  for media_path in state.pending_deleted_media() {
    let key = media_path.to_lower()
    if !staged.contains(key) &&
      !emitted_deletes.contains(key) &&
      self.opc.has_part(media_path) {
      emitted_deletes[key] = true
      updates.push(@opc.DeletePart(name=media_path))
    }
  }
  verify_staged_xml_rels_integrity(
    self.opc,
    staged,
    staged_order,
    emitted_deletes,
  )
  let (out, metrics) = self.opc.save_with_updates(updates, cancel~)
  (
    out,
    PptxSaveMetrics::{
      rewritten_parts: metrics.rewritten_parts,
      passthrough_parts: metrics.passthrough_parts,
      deleted_parts: metrics.deleted_parts,
      bytes_read: metrics.bytes_read,
      serialized_xml_parts: ReadOnlyArray::from_array(serialized),
    },
  )
}
