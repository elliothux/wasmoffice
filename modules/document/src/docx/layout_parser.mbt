///|
/// On-demand OOXML layout metadata extractor for DOCX pagination.
///
/// During `open_docx_source`, only the already-parsed `word/document.xml` is
/// inspected so lazy open telemetry (`parsed_xml_parts`) stays unchanged.
/// `DocxContainer::extract_full_layout_snapshot` additionally resolves
/// `word/styles.xml`, `word/footnotes.xml`, and referenced header/footer parts
/// only when they are present and referenced.

///|
const SYNTH_TABLE_ID_BASE : UInt64 = 0x8000000000000000UL

///|
const SYNTH_SECTION_BREAK_ID_BASE : UInt64 = 0xC000000000000000UL

///|
const SYNTH_FLOAT_ID_BASE : UInt64 = 0xA000000000000000UL

///|
fn parse_paragraph_layout_meta(
  doc : @xml.XmlDocument,
  p_node : @xml.XmlNode,
  styles : StyleTable,
  next_float_id : Ref[UInt64],
  saw_footnote_ref : Ref[Bool],
) -> (@model.ParagraphLayoutMeta, RawSectionSpec?) {
  let mut style_id : String? = None
  let mut space_before_pt = 0.0
  let mut space_after_pt = 0.0
  let mut first_line_indent_pt = 0.0
  let mut keep_next = false
  let mut keep_lines = false
  let mut inline_font : String? = None
  let mut inline_size_pt : Double? = None
  let mut sect_break : RawSectionSpec? = None
  let footnote_ids : Array[String] = []
  let floats : Array[@model.InlineFloatMeta] = []
  for cid in p_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "pPr") {
      for gcid in child.children {
        let g = doc.nodes()[gcid]
        if is_w(g, "pStyle") {
          style_id = attr_ooxml_or_unqualified(g, "val", W_NS)
        } else if is_w(g, "keepNext") {
          keep_next = parse_w_bool(g)
        } else if is_w(g, "keepLines") {
          keep_lines = parse_w_bool(g)
        } else if is_w(g, "spacing") {
          if parse_twips_pt(attr_ooxml_or_unqualified(g, "before", W_NS))
            is Some(v) &&
            v >= 0.0 {
            space_before_pt = v
          }
          if parse_twips_pt(attr_ooxml_or_unqualified(g, "after", W_NS))
            is Some(v) &&
            v >= 0.0 {
            space_after_pt = v
          }
        } else if is_w(g, "ind") {
          if parse_twips_pt(attr_ooxml_or_unqualified(g, "firstLine", W_NS))
            is Some(v) {
            first_line_indent_pt = v
          }
        } else if is_w(g, "rPr") {
          let (ff, fs) = extract_rpr_font_and_size(doc, g)
          if inline_font is None {
            inline_font = ff
          }
          if inline_size_pt is None {
            inline_size_pt = fs
          }
        } else if is_w(g, "sectPr") {
          sect_break = Some(parse_sect_pr(doc, g))
        }
      }
    } else if is_w(child, "r") {
      if inline_font is None || inline_size_pt is None {
        for rcid in child.children {
          let rchild = doc.nodes()[rcid]
          if is_w(rchild, "rPr") {
            let (ff, fs) = extract_rpr_font_and_size(doc, rchild)
            if inline_font is None {
              inline_font = ff
            }
            if inline_size_pt is None {
              inline_size_pt = fs
            }
          }
        }
      }
      collect_footnote_refs(doc, child.id, footnote_ids)
      collect_anchor_floats(doc, child.id, next_float_id, floats)
    } else {
      collect_footnote_refs(doc, child.id, footnote_ids)
      collect_anchor_floats(doc, child.id, next_float_id, floats)
    }
  }
  if !footnote_ids.is_empty() {
    saw_footnote_ref.val = true
  }
  let (style_font, style_size) = styles.resolve(style_id)
  let meta : @model.ParagraphLayoutMeta = {
    font_family: match inline_font {
      Some(f) => Some(f)
      None => style_font
    },
    font_size_pt: match inline_size_pt {
      Some(s) => Some(s)
      None => style_size
    },
    space_before_pt,
    space_after_pt,
    first_line_indent_pt,
    keep_next,
    keep_lines,
    footnote_ids: ReadOnlyArray::from_array(footnote_ids),
    floats: ReadOnlyArray::from_array(floats),
  }
  (meta, sect_break)
}

///|
fn parse_table_col_widths_pt(
  doc : @xml.XmlDocument,
  tbl_node : @xml.XmlNode,
) -> ReadOnlyArray[Double] {
  let col_widths : Array[Double] = []
  for cid in tbl_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "tblGrid") {
      for gcid in child.children {
        let g = doc.nodes()[gcid]
        if is_w(g, "gridCol") {
          match parse_twips_pt(attr_ooxml_or_unqualified(g, "w", W_NS)) {
            Some(w) if w > 0.0 => col_widths.push(w)
            _ => col_widths.push(0.0)
          }
        }
      }
    }
  }
  ReadOnlyArray::from_array(col_widths)
}

///|
fn parse_table_meta(
  doc : @xml.XmlDocument,
  tbl_node : @xml.XmlNode,
  table_id : @base.NodeId,
) -> @model.DocTableMeta {
  let col_widths_pt = parse_table_col_widths_pt(doc, tbl_node)
  let rows : Array[@model.DocTableRowMeta] = []
  for cid in tbl_node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "tr") {
      let mut is_header = false
      let cells : Array[@model.DocTableCellMeta] = []
      for tcid in child.children {
        let tc = doc.nodes()[tcid]
        if is_w(tc, "trPr") {
          for pr_cid in tc.children {
            let pr_child = doc.nodes()[pr_cid]
            if is_w(pr_child, "tblHeader") && parse_w_bool(pr_child) {
              is_header = true
            }
          }
        } else if is_w(tc, "tc") {
          let mut grid_span = 1
          let mut v_merge = @model.MergeNone
          for p_cid in tc.children {
            let p_child = doc.nodes()[p_cid]
            if is_w(p_child, "tcPr") {
              for pr_id in p_child.children {
                let pr_node = doc.nodes()[pr_id]
                if is_w(pr_node, "gridSpan") {
                  if attr_ooxml_or_unqualified(pr_node, "val", W_NS)
                    is Some(raw_gs) {
                    if parse_i64_opt(raw_gs) is Some(gs) && gs >= 1L {
                      grid_span = gs.to_int()
                    }
                  }
                } else if is_w(pr_node, "vMerge") {
                  match attr_ooxml_or_unqualified(pr_node, "val", W_NS) {
                    Some(v) if v.trim().to_owned().to_lower() == "restart" =>
                      v_merge = @model.MergeRestart
                    _ => v_merge = @model.MergeContinue
                  }
                }
              }
            }
          }
          cells.push({
            text: parse_paragraphs_plain_text(doc, tc),
            grid_span,
            v_merge,
          })
        }
      }
      rows.push({ is_header, cells: ReadOnlyArray::from_array(cells), })
    }
  }
  {
    id: table_id,
    col_widths_pt,
    rows: ReadOnlyArray::from_array(rows),
    revision: 1UL,
  }
}

///|
fn resolve_table_meta(
  doc : @xml.XmlDocument,
  tbl_node : @xml.XmlNode,
  table_id : @base.NodeId,
  live_tables : Map[@base.NodeId, @model.TableModel],
) -> @model.DocTableMeta {
  match live_tables.get(table_id) {
    Some(live_tbl) => {
      let live_meta = live_tbl.to_layout_meta()
      if !live_tbl.struct_dirty {
        let parsed_col_widths = parse_table_col_widths_pt(doc, tbl_node)
        if parsed_col_widths.is_empty() ||
          parsed_col_widths.length() == live_meta.col_widths_pt.length() {
          return { ..live_meta, col_widths_pt: parsed_col_widths, }
        }
      }
      live_meta
    }
    None => parse_table_meta(doc, tbl_node, table_id)
  }
}

///|
priv struct LayoutExtractAcc {
  raw_items : Array[RawBodyItem]
  para_meta : Map[@base.NodeId, @model.ParagraphLayoutMeta]
  section_specs : Array[RawSectionSpec]
  break_positions : Array[Int32]
  next_table_ord : Ref[UInt64]
  next_float_id : Ref[UInt64]
  saw_footnote_ref : Ref[Bool]
}

///|
priv enum RawBodyItem {
  ItemParagraph(@base.NodeId)
  ItemTable(@model.DocTableMeta)
  ItemBreak(@base.NodeId, Int32)
}

///|
fn walk_body_layout(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  supported_uris : Array[String],
  para_id_by_xml_node : Map[Int32, @base.NodeId],
  live_tables : Map[@base.NodeId, @model.TableModel],
  styles : StyleTable,
  acc : LayoutExtractAcc,
) -> Unit raise @base.CoreError {
  let parent = doc.nodes()[parent_id]
  for cid in parent.children {
    let child = doc.nodes()[cid]
    if is_w(child, "p") {
      let pid = match para_id_by_xml_node.get(child.id) {
        Some(id) => id
        None => continue
      }
      let (meta, sect_break) = parse_paragraph_layout_meta(
        doc,
        child,
        styles,
        acc.next_float_id,
        acc.saw_footnote_ref,
      )
      acc.para_meta[pid] = meta
      acc.raw_items.push(ItemParagraph(pid))
      if sect_break is Some(spec) {
        let next_sec_idx = acc.section_specs.length() + 1
        acc.section_specs.push(spec)
        let break_id = @base.NodeId::new(
          SYNTH_SECTION_BREAK_ID_BASE + acc.break_positions.length().to_uint64(),
        )
        acc.break_positions.push(next_sec_idx)
        acc.raw_items.push(ItemBreak(break_id, next_sec_idx))
      }
    } else if is_w(child, "tbl") {
      let tbl_id = @base.NodeId::new(
        SYNTH_TABLE_ID_BASE + acc.next_table_ord.val,
      )
      acc.next_table_ord.val += 1UL
      acc.raw_items.push(
        ItemTable(resolve_table_meta(doc, child, tbl_id, live_tables)),
      )
    } else if is_w(child, "sdt") {
      for scid in child.children {
        let sub = doc.nodes()[scid]
        if is_w(sub, "sdtContent") {
          walk_body_layout(
            doc,
            sub.id,
            supported_uris,
            para_id_by_xml_node,
            live_tables,
            styles,
            acc,
          )
        }
      }
    } else if is_mce(child, "AlternateContent") {
      if @xml.select_alternate_content_branch(doc, child.id, supported_uris)
        is Some(branch_id) {
        walk_body_layout(
          doc, branch_id, supported_uris, para_id_by_xml_node, live_tables, styles,
          acc,
        )
      }
    } else if is_w(child, "sectPr") {
      acc.section_specs.push(parse_sect_pr(doc, child))
    }
  }
}

///|
fn extract_layout_from_document_xml(
  document_xml : @xml.XmlDocument,
  supported_uris : Array[String],
  para_id_by_xml_node : Map[Int32, @base.NodeId],
  live_tables : Map[@base.NodeId, @model.TableModel],
  styles : StyleTable,
) -> (
  Array[RawBodyItem],
  Map[@base.NodeId, @model.ParagraphLayoutMeta],
  Array[RawSectionSpec],
  Bool,
) raise @base.CoreError {
  let acc : LayoutExtractAcc = {
    raw_items: [],
    para_meta: Map([]),
    section_specs: [],
    break_positions: [],
    next_table_ord: Ref(1UL),
    next_float_id: Ref(SYNTH_FLOAT_ID_BASE + 1UL),
    saw_footnote_ref: Ref(false),
  }
  let root = document_xml.root()
  let body_children = @xml.effective_children(
    document_xml,
    root.id,
    supported_uris,
  )
  for cid in body_children {
    let node = document_xml.nodes()[cid]
    if is_w(node, "body") {
      walk_body_layout(
        document_xml,
        node.id,
        supported_uris,
        para_id_by_xml_node,
        live_tables,
        styles,
        acc,
      )
    }
  }
  if acc.section_specs.is_empty() {
    acc.section_specs.push({
      meta: @model.DocSectionMeta::default(),
      header_rid: None,
      footer_rid: None,
    })
  }
  (acc.raw_items, acc.para_meta, acc.section_specs, acc.saw_footnote_ref.val)
}

///|
fn finalize_layout_snapshot(
  raw_items : Array[RawBodyItem],
  para_meta : Map[@base.NodeId, @model.ParagraphLayoutMeta],
  resolved_sections : Array[@model.DocSectionMeta],
  footnotes : Map[String, @model.DocFootnoteMeta],
) -> @model.DocLayoutSnapshot {
  let body_blocks : Array[@model.DocBodyBlock] = []
  let initial_section = if resolved_sections.is_empty() {
    @model.DocSectionMeta::default()
  } else {
    resolved_sections[0]
  }
  for item in raw_items {
    match item {
      ItemParagraph(pid) => body_blocks.push(@model.ParagraphRef(pid))
      ItemTable(tbl) => body_blocks.push(@model.TableBlock(tbl))
      ItemBreak(break_id, sec_idx) => {
        let sec = if sec_idx >= 0 && sec_idx < resolved_sections.length() {
          resolved_sections[sec_idx]
        } else {
          initial_section
        }
        body_blocks.push(@model.SectionBreakBlock(break_id, sec))
      }
    }
  }
  {
    body_blocks: ReadOnlyArray::from_array(body_blocks),
    paragraph_meta: para_meta,
    footnotes,
    initial_section,
  }
}

///|
fn extract_document_only_layout_snapshot(
  document_xml : @xml.XmlDocument,
  supported_uris : Array[String],
  paragraphs : Array[@model.Paragraph],
) -> @model.DocLayoutSnapshot raise @base.CoreError {
  let id_map : Map[Int32, @base.NodeId] = Map([])
  for p in paragraphs {
    if p.xml_node_id >= 0 {
      id_map[p.xml_node_id] = p.id
    }
  }
  let (raw_items, para_meta, raw_sections, _) = extract_layout_from_document_xml(
    document_xml,
    supported_uris,
    id_map,
    Map([]),
    StyleTable::empty(),
  )
  let resolved : Array[@model.DocSectionMeta] = []
  for rs in raw_sections {
    resolved.push(rs.meta)
  }
  finalize_layout_snapshot(raw_items, para_meta, resolved, Map([]))
}

///|
fn find_part_by_rel_or_fallback(
  opc : @opc.OpcPackage,
  rels : ReadOnlyArray[@opc.Relationship],
  rel_kind : String,
  fallback_path : String,
) -> String? {
  for rel in rels {
    if !rel.external &&
      rel.canonical_kind == rel_kind &&
      opc.has_part(rel.target) {
      return Some(rel.target)
    }
  }
  if opc.has_part(fallback_path) {
    Some(fallback_path)
  } else {
    None
  }
}

///|
fn resolve_rel_target_by_id(
  opc : @opc.OpcPackage,
  rels : ReadOnlyArray[@opc.Relationship],
  rid : String?,
  expected_kind : String,
) -> String? {
  guard rid is Some(target_id) && !target_id.is_empty() else { return None }
  for rel in rels {
    if !rel.external &&
      rel.id == target_id &&
      rel.canonical_kind == expected_kind &&
      opc.has_part(rel.target) {
      return Some(rel.target)
    }
  }
  None
}

///|
/// Extract full layout metadata from `document.xml` plus lazily loaded
/// `styles.xml`, `footnotes.xml`, and referenced header/footer parts.
///
/// Leaves `open_metrics().parsed_xml_parts` from initial open untouched; only
/// reads `footnotes.xml` when footnote references exist and only reads
/// header/footer parts referenced by `<w:sectPr>`.
pub fn DocxContainer::extract_full_layout_snapshot(
  self : DocxContainer,
  state : @model.DocumentState,
) -> @model.DocLayoutSnapshot raise @base.CoreError {
  let supported_uris = supported_docx_namespaces()
  let doc_rels = self.opc.relationships_for(self.main_part)
  let styles = match
    find_part_by_rel_or_fallback(
      self.opc,
      doc_rels,
      STYLES_REL,
      "word/styles.xml",
    ) {
    Some(sp) => parse_styles_xml(self.opc.read_xml(sp))
    None => StyleTable::empty()
  }
  let id_map : Map[Int32, @base.NodeId] = Map([])
  for p in state.to_array() {
    if p.xml_node_id >= 0 {
      id_map[p.xml_node_id] = p.id
    }
  }
  let live_tables : Map[@base.NodeId, @model.TableModel] = Map([])
  for tbl in state.tables() {
    live_tables[tbl.id] = tbl
  }
  let (raw_items, para_meta, raw_sections, saw_footnote_ref) = extract_layout_from_document_xml(
    self.document_xml,
    supported_uris,
    id_map,
    live_tables,
    styles,
  )
  let footnotes : Map[String, @model.DocFootnoteMeta] = if saw_footnote_ref {
    match
      find_part_by_rel_or_fallback(
        self.opc,
        doc_rels,
        FOOTNOTES_REL,
        "word/footnotes.xml",
      ) {
      Some(fp) => parse_footnotes_xml(self.opc.read_xml(fp))
      None => Map([])
    }
  } else {
    Map([])
  }
  let hf_cache : Map[String, String] = Map([])
  let read_hf = (rid : String?, kind : String) => {
    match resolve_rel_target_by_id(self.opc, doc_rels, rid, kind) {
      Some(part_name) =>
        match hf_cache.get(part_name) {
          Some(cached) => cached
          None => {
            let tpl = parse_header_footer_template(self.opc.read_xml(part_name))
            hf_cache[part_name] = tpl
            tpl
          }
        }
      None => ""
    }
  }
  let resolved_sections : Array[@model.DocSectionMeta] = []
  for rs in raw_sections {
    let header_template = read_hf(rs.header_rid, HEADER_REL)
    let footer_template = read_hf(rs.footer_rid, FOOTER_REL)
    resolved_sections.push({ ..rs.meta, header_template, footer_template, })
  }
  finalize_layout_snapshot(raw_items, para_meta, resolved_sections, footnotes)
}
