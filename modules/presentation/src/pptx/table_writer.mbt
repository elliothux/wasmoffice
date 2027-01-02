///|
/// Surgical XML patch writer for PPTX `<p:graphicFrame>...<a:tbl>` cell text.
/// Touches ONLY `<a:tc><a:txBody>` for cells whose paragraphs changed, leaving
/// borders, `<a:tcPr>`, `<a:tblPr>`, `<a:tblGrid>`, `<a:trPr>`, and untouched cells intact.

///|
fn append_table_text_patches(
  doc : @xml.XmlDocument,
  gf_node_id : Int32,
  table : @model.TableModel,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  guard first_child(doc, gf_node_id, A_NS, "graphic") is Some(g_id) &&
    first_child(doc, g_id, A_NS, "graphicData") is Some(gd_id) &&
    first_child(doc, gd_id, A_NS, "tbl") is Some(tbl_id) else {
    return
  }
  let nodes = doc.nodes()
  let mut row_idx = 0
  for cid in nodes[tbl_id].children {
    let tr_node = nodes[cid]
    if !is_a(tr_node, "tr") {
      continue
    }
    if row_idx >= table.rows.length() {
      break
    }
    let model_row = table.rows[row_idx]
    let mut col_idx = 0
    for tcid in tr_node.children {
      let tc_node = nodes[tcid]
      if !is_a(tc_node, "tc") {
        continue
      }
      if col_idx >= model_row.cells.length() {
        break
      }
      let model_cell = model_row.cells[col_idx]
      match first_child(doc, tcid, A_NS, "txBody") {
        Some(tx_id) => {
          let existing_paras = parse_tx_body_paragraphs(doc, tx_id)
          if existing_paras != model_cell.paragraphs {
            append_tx_body_paragraphs_patches(
              doc,
              tx_id,
              model_cell.paragraphs,
              patches,
            )
          }
        }
        None =>
          if !model_cell.paragraphs.is_empty() {
            let (a_prefix, a_xmlns) = doc.resolve_tag_context(tcid, A_NS)
            let buf = StringBuilder()
            buf.write_string(
              "<\{a_prefix}txBody\{a_xmlns}><\{a_prefix}bodyPr\{a_xmlns}/><\{a_prefix}lstStyle\{a_xmlns}/>",
            )
            for para in model_cell.paragraphs {
              buf.write_string("<\{a_prefix}p\{a_xmlns}>")
              buf.write_string(build_a_run_xml(a_prefix, a_xmlns, "", para))
              buf.write_string("</\{a_prefix}p>")
            }
            buf.write_string("</\{a_prefix}txBody>")
            let frag = buf.to_string()
            doc.verify_fragment_semantic(tcid, frag, expected_canonical_ns=A_NS)
            if tc_node.empty {
              patches.push(
                @xml.XmlPatch::new(
                  start=tc_node.raw_end - 2,
                  end=tc_node.raw_end,
                  replacement=">\{frag}</\{tc_node.qualified_name}>",
                ),
              )
            } else {
              let insert_pos = match first_child(doc, tcid, A_NS, "tcPr") {
                Some(pr_id) => nodes[pr_id].raw_start
                None =>
                  match first_child(doc, tcid, A_NS, "extLst") {
                    Some(ext_id) => nodes[ext_id].raw_start
                    None => tc_node.closing_start
                  }
              }
              patches.push(
                @xml.XmlPatch::new(
                  start=insert_pos,
                  end=insert_pos,
                  replacement=frag,
                ),
              )
            }
          }
      }
      col_idx += 1
    }
    row_idx += 1
  }
}
