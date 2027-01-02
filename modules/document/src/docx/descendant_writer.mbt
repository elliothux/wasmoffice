///|
/// UTF-16 length computation and recursive descendant rendering for nested
/// WordprocessingML containers (e.g. `<w:hyperlink>`, `<w:ins>`, `<w:del>`).

///|
fn math_new_utf16_len(doc : @xml.XmlDocument, node_id : Int32) -> Int32 {
  let node = doc.nodes()[node_id]
  if is_m(node, "t") {
    return node.text.length()
  }
  let mut total = 0
  for cid in node.children {
    total += math_new_utf16_len(doc, cid)
  }
  total
}

///|
fn branch_inline_new_utf16_len(
  doc : @xml.XmlDocument,
  branch_id : Int32,
  supported_uris : Array[String],
  slices_by_xml_id : Map[Int32, Array[@model.RunSlice]],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
) -> Int32 raise @base.CoreError {
  let branch = doc.nodes()[branch_id]
  let mut total = 0
  for cid in branch.children {
    let child = doc.nodes()[cid]
    if is_w(child, "r") || is_w(child, "t") {
      total += element_new_utf16_len(
        doc, child, supported_uris, slices_by_xml_id, inserted_in_run_by_run_id,
        false, resolved_revisions,
      )
    } else if is_m(child, "oMath") || is_m(child, "oMathPara") {
      total += math_new_utf16_len(doc, child.id)
    }
  }
  total
}

///|
fn element_new_utf16_len(
  doc : @xml.XmlDocument,
  node : @xml.XmlNode,
  supported_uris : Array[String],
  slices_by_xml_id : Map[Int32, Array[@model.RunSlice]],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
  in_deleted : Bool,
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
) -> Int32 raise @base.CoreError {
  if is_w(node, "t") {
    if in_deleted {
      return 0
    }
    return match slices_by_xml_id.get(node.id) {
      Some(list) => {
        let mut sum = 0
        for sl in list {
          sum += sl.text.length()
        }
        sum
      }
      None => node.text.length()
    }
  }
  if is_w(node, "tab") || is_w(node, "br") || is_w(node, "cr") {
    return if in_deleted { 0 } else { 1 }
  }
  if is_m(node, "oMath") || is_m(node, "oMathPara") {
    return math_new_utf16_len(doc, node.id)
  }
  if is_w(node, "sdt") {
    let mut total = 0
    for scid in node.children {
      let sub = doc.nodes()[scid]
      if is_w(sub, "sdtContent") {
        for gcid in sub.children {
          total += element_new_utf16_len(
            doc,
            doc.nodes()[gcid],
            supported_uris,
            slices_by_xml_id,
            inserted_in_run_by_run_id,
            in_deleted,
            resolved_revisions,
          )
        }
      }
    }
    return total
  }
  if is_mce(node, "AlternateContent") {
    return match
      @xml.select_alternate_content_branch(doc, node.id, supported_uris) {
      Some(branch_id) => {
        let branch = doc.nodes()[branch_id]
        if node.parent >= 0 && is_w(doc.nodes()[node.parent], "r") {
          branch_inline_new_utf16_len(
            doc, branch_id, supported_uris, slices_by_xml_id, inserted_in_run_by_run_id,
            resolved_revisions,
          )
        } else {
          let mut total = 0
          for gcid in branch.children {
            total += element_new_utf16_len(
              doc,
              doc.nodes()[gcid],
              supported_uris,
              slices_by_xml_id,
              inserted_in_run_by_run_id,
              in_deleted,
              resolved_revisions,
            )
          }
          total
        }
      }
      None => 0
    }
  }
  if is_w(node, "ins") || is_w(node, "del") {
    match resolved_revisions.get(node.id) {
      Some(false) => return 0
      Some(true) if is_w(node, "del") => return 0
      Some(true) => {
        let mut total = 0
        for cid in node.children {
          total += element_new_utf16_len(
            doc,
            doc.nodes()[cid],
            supported_uris,
            slices_by_xml_id,
            inserted_in_run_by_run_id,
            in_deleted,
            resolved_revisions,
          )
        }
        return total
      }
      None => ()
    }
  }
  if is_w(node, "r") ||
    is_w(node, "hyperlink") ||
    is_w(node, "fldSimple") ||
    is_w(node, "ins") ||
    is_w(node, "del") ||
    is_w(node, "moveFrom") ||
    is_w(node, "moveTo") {
    let child_deleted = in_deleted ||
      is_w(node, "del") ||
      is_w(node, "moveFrom")
    let mut total = 0
    if is_w(node, "r") && !child_deleted {
      if inserted_in_run_by_run_id.get(node.id) is Some(run_inserts) {
        for sl in run_inserts {
          total += sl.text.length()
        }
      }
    }
    for cid in node.children {
      total += element_new_utf16_len(
        doc,
        doc.nodes()[cid],
        supported_uris,
        slices_by_xml_id,
        inserted_in_run_by_run_id,
        child_deleted,
        resolved_revisions,
      )
    }
    return total
  }
  0
}

///|
fn render_run_with_slices(
  doc : @xml.XmlDocument,
  r_node : @xml.XmlNode,
  slices_by_xml_id : Map[Int32, Array[@model.RunSlice]],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
  deleted_comment_set : Map[String, Bool],
  w_prefix : String,
  buf : StringBuilder,
) -> Int32 raise @base.CoreError {
  let nodes = doc.nodes()
  let mut rpr_node_id = -1
  let rpr_buf = StringBuilder()
  for gcid in r_node.children {
    let gc = nodes[gcid]
    if is_w(gc, "rPr") {
      rpr_node_id = gcid
      rpr_buf.write_view(doc.raw_slice(gcid))
    }
  }
  let orig_rpr_xml = rpr_buf.to_string()
  let run_closing_tag = doc.build_closing_tag(r_node.id)
  let mut emitted_in_run = 0
  let mut r_emitted = false
  let run_inserts = inserted_in_run_by_run_id.get(r_node.id).unwrap_or([])
  let mut in_run_idx = 0
  for gcid in r_node.children {
    let gc = nodes[gcid]
    if is_w(gc, "rPr") {
      continue
    }
    if is_w(gc, "commentReference") {
      if attr_ooxml_or_unqualified(gc, "id", W_NS) is Some(cid) &&
        deleted_comment_set.contains(cid) {
        continue
      }
    }
    while in_run_idx < run_inserts.length() {
      let ins = run_inserts[in_run_idx]
      let ins_off = match ins.origin {
        @model.InsertedInRun(offset~, ..) => offset
        _ => -1
      }
      if ins_off == gc.raw_start {
        in_run_idx += 1
        let ins_rpr = if ins.format_dirty {
          render_rpr_xml(doc, rpr_node_id, ins.format, true, w_prefix)
        } else {
          orig_rpr_xml
        }
        buf.write_string(run_opening_tag(doc, r_node.id, !r_emitted))
        r_emitted = true
        buf.write_string(ins_rpr)
        buf.write_string(build_run_inline_fragment(doc, r_node.id, ins.text))
        buf.write_string(run_closing_tag)
        emitted_in_run += 1
      } else {
        break
      }
    }
    if is_w(gc, "t") {
      match slices_by_xml_id.get(gcid) {
        Some(list) => {
          let t_closing_tag = doc.build_closing_tag(gcid)
          for sl in list {
            if sl.text.is_empty() && list.length() > 1 {
              continue
            }
            let sl_rpr = if sl.format_dirty {
              render_rpr_xml(
                doc,
                if sl.rpr_node_id >= 0 {
                  sl.rpr_node_id
                } else {
                  rpr_node_id
                },
                sl.format,
                true,
                w_prefix,
              )
            } else {
              orig_rpr_xml
            }
            let has_preserve_hint = match sl.origin {
              @model.XmlText(has_xml_space_preserve~, ..) =>
                has_xml_space_preserve
              _ => false
            }
            let (r_prefix, r_xmlns) = doc.resolve_tag_context(
              r_node.id,
              W_NS,
              preferred_ns_uri=doc.root().namespace_uri,
            )
            buf.write_string(run_opening_tag(doc, r_node.id, !r_emitted))
            r_emitted = true
            buf.write_string(sl_rpr)
            if sl.text.is_empty() {
              buf.write_string(
                t_opening_tag(
                  doc,
                  gcid,
                  "",
                  has_preserve_hint,
                  true,
                  per_segment_preserve=true,
                ),
              )
              buf.write_string(t_closing_tag)
            } else {
              let t_emitted = Ref(false)
              append_inline_run_content(
                sl.text,
                r_prefix,
                r_xmlns,
                seg => {
                  buf.write_string(
                    t_opening_tag(
                      doc,
                      gcid,
                      seg,
                      has_preserve_hint,
                      !t_emitted.val,
                      per_segment_preserve=true,
                    ),
                  )
                  t_emitted.val = true
                  buf.write_string(@xml.escape_xml_text(seg))
                  buf.write_string(t_closing_tag)
                },
                buf,
              )
            }
            buf.write_string(run_closing_tag)
          }
        }
        None => {
          buf.write_string(run_opening_tag(doc, r_node.id, !r_emitted))
          r_emitted = true
          buf.write_string(orig_rpr_xml)
          buf.write_view(doc.raw_slice(gcid))
          buf.write_string(run_closing_tag)
        }
      }
    } else {
      buf.write_string(run_opening_tag(doc, r_node.id, !r_emitted))
      r_emitted = true
      buf.write_string(orig_rpr_xml)
      buf.write_view(doc.raw_slice(gcid))
      buf.write_string(run_closing_tag)
    }
  }
  while in_run_idx < run_inserts.length() {
    let ins = run_inserts[in_run_idx]
    in_run_idx += 1
    let ins_rpr = if ins.format_dirty {
      render_rpr_xml(doc, rpr_node_id, ins.format, true, w_prefix)
    } else {
      orig_rpr_xml
    }
    buf.write_string(run_opening_tag(doc, r_node.id, !r_emitted))
    r_emitted = true
    buf.write_string(ins_rpr)
    buf.write_string(build_run_inline_fragment(doc, r_node.id, ins.text))
    buf.write_string(run_closing_tag)
    emitted_in_run += 1
  }
  emitted_in_run
}

///|
fn render_node_with_descendant_patches(
  doc : @xml.XmlDocument,
  node : @xml.XmlNode,
  slices_by_xml_id : Map[Int32, Array[@model.RunSlice]],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
  deleted_comment_set : Map[String, Bool],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
  w_prefix : String,
) -> (String, Int32) raise @base.CoreError {
  if is_w(node, "commentRangeStart") || is_w(node, "commentRangeEnd") {
    if attr_ooxml_or_unqualified(node, "id", W_NS) is Some(cid) &&
      deleted_comment_set.contains(cid) {
      return ("", 0)
    }
  }
  if is_w(node, "ins") || is_w(node, "del") {
    match resolved_revisions.get(node.id) {
      Some(false) => return ("", 0)
      Some(true) if is_w(node, "del") => return ("", 0)
      Some(true) => {
        let buf = StringBuilder()
        let mut added = 0
        for cid in node.children {
          let (sub, a) = render_node_with_descendant_patches(
            doc,
            doc.nodes()[cid],
            slices_by_xml_id,
            inserted_in_run_by_run_id,
            deleted_comment_set,
            resolved_revisions,
            w_prefix,
          )
          buf.write_string(sub)
          added += a
        }
        return (buf.to_string(), added)
      }
      None => ()
    }
  }
  if is_w(node, "r") {
    let mut needs_split = false
    for gcid in node.children {
      let gc = doc.nodes()[gcid]
      if is_w(gc, "t") {
        if slices_by_xml_id.get(gcid) is Some(list) {
          if list.length() > 1 {
            needs_split = true
            break
          }
          for sl in list {
            if sl.format_dirty {
              needs_split = true
              break
            }
          }
          if needs_split {
            break
          }
        }
      } else if is_w(gc, "commentReference") {
        if attr_ooxml_or_unqualified(gc, "id", W_NS) is Some(cid) &&
          deleted_comment_set.contains(cid) {
          needs_split = true
          break
        }
      }
    }
    if needs_split {
      let buf = StringBuilder()
      let added = render_run_with_slices(
        doc, node, slices_by_xml_id, inserted_in_run_by_run_id, deleted_comment_set,
        w_prefix, buf,
      )
      return (buf.to_string(), added)
    }
    // Single-run in-place patch preserving exact <w:r> element boundaries when
    // both <w:t> text edits and intra-run inserts occur without run splitting.
    let rel_patches : Array[@xml.XmlPatch] = []
    for cid in node.children {
      let child = doc.nodes()[cid]
      if is_w(child, "t") {
        if slices_by_xml_id.get(cid) is Some(list) &&
          list.length() == 1 &&
          list[0].modified {
          match list[0].origin {
            @model.XmlText(xml_node_id~, has_xml_space_preserve~) => {
              let tmp : Array[@xml.XmlPatch] = []
              append_t_node_patches(
                doc,
                xml_node_id,
                list[0].text,
                has_xml_space_preserve,
                tmp,
              )
              for pt in tmp {
                rel_patches.push(
                  @xml.XmlPatch::new(
                    start=pt.start - node.raw_start,
                    end=pt.end - node.raw_start,
                    replacement=pt.replacement,
                  ),
                )
              }
            }
            _ => ()
          }
        }
      }
    }
    let mut added_in_run = 0
    if inserted_in_run_by_run_id.get(node.id) is Some(run_inserts) {
      let tmp : Array[@xml.XmlPatch] = []
      added_in_run = append_in_run_patches_for_run(
        doc,
        node.id,
        run_inserts,
        tmp,
      )
      for pt in tmp {
        rel_patches.push(
          @xml.XmlPatch::new(
            start=pt.start - node.raw_start,
            end=pt.end - node.raw_start,
            replacement=pt.replacement,
          ),
        )
      }
    }
    if rel_patches.is_empty() {
      return (doc.raw_slice(node.id).to_owned(), 0)
    }
    return (
      @xml.apply_text_patches(doc.raw_slice(node.id).to_owned(), rel_patches),
      added_in_run,
    )
  }
  if node.empty {
    return (doc.raw_slice(node.id).to_owned(), 0)
  }
  let mut added_in_run = 0
  let buf = StringBuilder()
  let mut changed = false
  for cid in node.children {
    let child = doc.nodes()[cid]
    if is_w(child, "t") {
      match slices_by_xml_id.get(cid) {
        Some(list) if list.length() == 1 && list[0].modified => {
          let sl = list[0]
          match sl.origin {
            @model.XmlText(xml_node_id~, has_xml_space_preserve~) => {
              let tmp : Array[@xml.XmlPatch] = []
              append_t_node_patches(
                doc,
                xml_node_id,
                sl.text,
                has_xml_space_preserve,
                tmp,
              )
              if !tmp.is_empty() {
                let rel : Array[@xml.XmlPatch] = []
                for pt in tmp {
                  rel.push(
                    @xml.XmlPatch::new(
                      start=pt.start - child.raw_start,
                      end=pt.end - child.raw_start,
                      replacement=pt.replacement,
                    ),
                  )
                }
                buf.write_string(
                  @xml.apply_text_patches(doc.raw_slice(cid).to_owned(), rel),
                )
                changed = true
                continue
              }
            }
            _ => ()
          }
        }
        _ => ()
      }
      buf.write_view(doc.raw_slice(cid))
      continue
    }
    let (rendered, added) = render_node_with_descendant_patches(
      doc, child, slices_by_xml_id, inserted_in_run_by_run_id, deleted_comment_set,
      resolved_revisions, w_prefix,
    )
    if added > 0 || rendered != doc.raw_slice(cid).to_owned() {
      changed = true
    }
    buf.write_string(rendered)
    added_in_run += added
  }
  if is_w(node, "r") {
    if inserted_in_run_by_run_id.get(node.id) is Some(run_inserts) {
      let tmp : Array[@xml.XmlPatch] = []
      let added = append_in_run_patches_for_run(doc, node.id, run_inserts, tmp)
      if added > 0 {
        let raw = doc.raw_slice(node.id).to_owned()
        let rel : Array[@xml.XmlPatch] = []
        for pt in tmp {
          rel.push(
            @xml.XmlPatch::new(
              start=pt.start - node.raw_start,
              end=pt.end - node.raw_start,
              replacement=pt.replacement,
            ),
          )
        }
        return (@xml.apply_text_patches(raw, rel), added)
      }
    }
  }
  if !changed {
    return (doc.raw_slice(node.id).to_owned(), added_in_run)
  }
  let open_tag = doc
    .source()
    .unsafe_substring(start=node.raw_start, end=node.opening_end)
  let close_tag = doc
    .source()
    .unsafe_substring(start=node.closing_start, end=node.raw_end)
  (open_tag + buf.to_string() + close_tag, added_in_run)
}
