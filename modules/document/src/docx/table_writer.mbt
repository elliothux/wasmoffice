///|
/// Single-pass OOXML `<w:tbl>` writer serializing directly from authoritative
/// `TableModel` and `DocumentState` with zero XML reparsing.

///|
fn build_tcpr_with_overrides(
  doc : @xml.XmlDocument,
  tc_node : @xml.XmlNode,
  w_prefix : String,
  next_grid_span : Int32,
  next_vmerge : @model.TableVMerge,
  width_delta_twips : Int32,
) -> String raise @base.CoreError {
  let mut tcpr_node : @xml.XmlNode? = None
  for cid in tc_node.children {
    if is_w(doc.nodes()[cid], "tcPr") {
      tcpr_node = Some(doc.nodes()[cid])
      break
    }
  }
  let buf = StringBuilder()
  buf.write_string("<\{w_prefix}tcPr>")
  let mut wrote_gs = false
  let mut wrote_vm = false
  if tcpr_node is Some(pr) {
    for cid in pr.children {
      let child = doc.nodes()[cid]
      if is_w(child, "gridSpan") {
        wrote_gs = true
        if next_grid_span > 1 {
          buf.write_string(
            "<\{w_prefix}gridSpan \{w_prefix}val=\"\{next_grid_span}\"/>",
          )
        }
      } else if is_w(child, "vMerge") {
        wrote_vm = true
        match next_vmerge {
          @model.MergeNone => ()
          @model.MergeRestart =>
            buf.write_string("<\{w_prefix}vMerge \{w_prefix}val=\"restart\"/>")
          @model.MergeContinue => buf.write_string("<\{w_prefix}vMerge/>")
        }
      } else if is_w(child, "tcW") && width_delta_twips != 0 {
        let t = attr_ooxml_or_unqualified(child, "type", W_NS).unwrap_or("dxa")
        if t.to_lower() == "dxa" {
          let cur_w = match attr_ooxml_or_unqualified(child, "w", W_NS) {
            Some(raw) => parse_i64_opt(raw).unwrap_or(0L).to_int()
            None => 0
          }
          let next_w = if cur_w + width_delta_twips > 0 {
            cur_w + width_delta_twips
          } else {
            0
          }
          buf.write_string(
            "<\{w_prefix}tcW \{w_prefix}w=\"\{next_w}\" \{w_prefix}type=\"dxa\"/>",
          )
        } else {
          buf.write_view(doc.raw_slice(cid))
        }
      } else {
        buf.write_view(doc.raw_slice(cid))
      }
    }
  }
  if !wrote_gs && next_grid_span > 1 {
    buf.write_string(
      "<\{w_prefix}gridSpan \{w_prefix}val=\"\{next_grid_span}\"/>",
    )
  }
  if !wrote_vm {
    match next_vmerge {
      @model.MergeNone => ()
      @model.MergeRestart =>
        buf.write_string("<\{w_prefix}vMerge \{w_prefix}val=\"restart\"/>")
      @model.MergeContinue => buf.write_string("<\{w_prefix}vMerge/>")
    }
  }
  buf.write_string("</\{w_prefix}tcPr>")
  buf.to_string()
}

///|
fn render_table_xml(
  doc : @xml.XmlDocument,
  tbl : @model.TableModel,
  state : @model.DocumentState,
  supported_uris : Array[String],
  deleted_comment_set : Map[String, Bool],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
) -> String raise @base.CoreError {
  let tbl_node = doc.nodes()[tbl.xml_node_id]
  let (w_prefix, _) = doc.resolve_tag_context(
    tbl.xml_node_id,
    W_NS,
    preferred_ns_uri=doc.root().namespace_uri,
  )
  let buf = StringBuilder()
  buf.write_string(
    doc.build_opening_tag(
      tbl.xml_node_id,
      include_namespaces=true,
      include_attrs=true,
    ),
  )
  let mut emitted_grid = false
  let write_grid = () => {
    buf.write_string("<\{w_prefix}tblGrid>")
    for w in tbl.grid_cols_twips {
      buf.write_string("<\{w_prefix}gridCol \{w_prefix}w=\"\{w}\"/>")
    }
    buf.write_string("</\{w_prefix}tblGrid>")
    emitted_grid = true
  }
  for cid in tbl_node.children {
    let ch = doc.nodes()[cid]
    if is_w(ch, "tblGrid") {
      write_grid()
    } else if is_w(ch, "tr") {
      if !emitted_grid {
        write_grid()
      }
    } else {
      buf.write_view(doc.raw_slice(cid))
    }
  }
  if !emitted_grid {
    write_grid()
  }
  for row in tbl.rows {
    if row.xml_node_id >= 0 {
      let tr_node = doc.nodes()[row.xml_node_id]
      buf.write_string(
        doc.build_opening_tag(
          row.xml_node_id,
          include_namespaces=true,
          include_attrs=true,
        ),
      )
      for cid in tr_node.children {
        let ch = doc.nodes()[cid]
        if is_w(ch, "trPr") {
          buf.write_view(doc.raw_slice(cid))
        }
      }
    } else {
      buf.write_string("<\{w_prefix}tr>")
      if row.is_header {
        buf.write_string(
          "<\{w_prefix}trPr><\{w_prefix}tblHeader/></\{w_prefix}trPr>",
        )
      }
    }
    for cell in row.cells {
      if cell.xml_node_id >= 0 {
        let tc_node = doc.nodes()[cell.xml_node_id]
        buf.write_string(
          doc.build_opening_tag(
            cell.xml_node_id,
            include_namespaces=true,
            include_attrs=true,
          ),
        )
        buf.write_string(
          build_tcpr_with_overrides(
            doc,
            tc_node,
            w_prefix,
            cell.grid_span,
            cell.v_merge,
            cell.width_delta_twips,
          ),
        )
      } else if cell.template_tc_xml_node_id >= 0 {
        let tmpl_node = doc.nodes()[cell.template_tc_xml_node_id]
        buf.write_string("<\{w_prefix}tc>")
        buf.write_string(
          build_tcpr_with_overrides(
            doc,
            tmpl_node,
            w_prefix,
            cell.grid_span,
            cell.v_merge,
            cell.width_delta_twips,
          ),
        )
      } else {
        buf.write_string(
          "<\{w_prefix}tc><\{w_prefix}tcPr><\{w_prefix}tcW \{w_prefix}w=\"\{cell.width_delta_twips}\" \{w_prefix}type=\"dxa\"/></\{w_prefix}tcPr>",
        )
      }
      if cell.paragraph_ids.is_empty() {
        buf.write_string("<\{w_prefix}p/>")
      } else {
        for pid in cell.paragraph_ids {
          match state.paragraph_by_id(pid) {
            Some(p) =>
              if p.xml_node_id >= 0 && !p.dirty {
                buf.write_view(doc.raw_slice(p.xml_node_id))
              } else {
                buf.write_string(
                  render_paragraph_element_xml(
                    doc, p, w_prefix, supported_uris, deleted_comment_set, resolved_revisions,
                  ),
                )
              }
            None => ()
          }
        }
      }
      buf.write_string("</\{w_prefix}tc>")
    }
    buf.write_string("</\{w_prefix}tr>")
  }
  buf.write_string("</\{tbl_node.qualified_name}>")
  buf.to_string()
}

///|
fn collect_covered_para_xml_ids(
  doc : @xml.XmlDocument,
  node_id : Int32,
  covered_xml_ids : Map[Int32, Bool],
) -> Unit {
  let node = doc.nodes()[node_id]
  if is_w(node, "p") {
    covered_xml_ids[node_id] = true
  }
  for cid in node.children {
    collect_covered_para_xml_ids(doc, cid, covered_xml_ids)
  }
}
