///|
/// Single-pass authoritative paragraph serializer driven directly from
/// `DocumentState` (`p.runs`, `p.anchors`, `p.protected_spans`, `p.style_id`,
/// `p.num_id`, `p.ilvl`, and `resolved_revisions`) with zero XML reparsing.

///|
priv struct CollectedParaSlices {
  slices_by_xml_id : Map[Int32, Array[@model.RunSlice]]
  inserted_runs : Array[@model.RunSlice]
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]]
  total_in_run_slices : Int32
}

///|
fn collect_para_slices(
  p : @model.Paragraph,
) -> CollectedParaSlices raise @base.CoreError {
  let slices_by_xml_id : Map[Int32, Array[@model.RunSlice]] = Map([])
  let inserted_runs : Array[@model.RunSlice] = []
  let inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]] = Map([])
  let mut total_in_run_slices = 0
  for slice in p.runs {
    match slice.origin {
      @model.XmlText(xml_node_id~, ..) =>
        match slices_by_xml_id.get(xml_node_id) {
          Some(list) => list.push(slice)
          None => slices_by_xml_id[xml_node_id] = [slice]
        }
      @model.InsertedAt(..) =>
        if !slice.text.is_empty() {
          inserted_runs.push(slice)
        }
      @model.InsertedInRun(run_xml_id~, ..) =>
        if !slice.text.is_empty() {
          match inserted_in_run_by_run_id.get(run_xml_id) {
            Some(list) => list.push(slice)
            None => inserted_in_run_by_run_id[run_xml_id] = [slice]
          }
          total_in_run_slices += 1
        }
      @model.NonEditable(..) =>
        if slice.modified {
          raise @base.UnsupportedConstruct(
            reason="cannot serialize modified non-editable run",
          )
        }
    }
  }
  {
    slices_by_xml_id,
    inserted_runs,
    inserted_in_run_by_run_id,
    total_in_run_slices,
  }
}

///|
fn emit_p_run_children(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  child : @xml.XmlNode,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  collected : CollectedParaSlices,
  supported_uris : Array[String],
  w_prefix : String,
  existing_comment_refs : Map[String, Bool],
  deleted_comment_set : Map[String, Bool],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
  cur_pos_ref : Ref[Int32],
  emitted_count_ref : Ref[Int32],
  emitted_in_run_ref : Ref[Int32],
  buf : StringBuilder,
) -> Unit raise @base.CoreError {
  let nodes = doc.nodes()
  let mut has_deleted_ref = false
  let mut has_other_content = false
  let mut any_modified = false
  let mut any_format_or_split = false
  let mut orig_rpr_id = -1
  let rpr_buf = StringBuilder()
  for gcid in child.children {
    let gc = nodes[gcid]
    if is_w(gc, "rPr") {
      orig_rpr_id = gcid
      rpr_buf.write_view(doc.raw_slice(gcid))
      continue
    }
    if is_w(gc, "commentReference") {
      if attr_ooxml_or_unqualified(gc, "id", W_NS) is Some(cmid) &&
        deleted_comment_set.contains(cmid) {
        has_deleted_ref = true
        continue
      }
    }
    has_other_content = true
    if is_w(gc, "t") {
      if collected.slices_by_xml_id.get(gcid) is Some(list) {
        if list.length() > 1 {
          any_format_or_split = true
        }
        for sl in list {
          if sl.modified {
            any_modified = true
          }
          if sl.format_dirty {
            any_format_or_split = true
          }
        }
      }
    }
  }
  if has_deleted_ref && !has_other_content {
    return
  }
  let run_len = element_new_utf16_len(
    doc,
    child,
    supported_uris,
    collected.slices_by_xml_id,
    collected.inserted_in_run_by_run_id,
    false,
    resolved_revisions,
  )
  let has_intra_run_insert = collected.inserted_in_run_by_run_id.contains(
    child.id,
  )
  let split_needed = has_marker_strictly_inside(
    plan.marker_positions,
    cur_pos_ref.val,
    cur_pos_ref.val + run_len,
  )
  if !any_modified &&
    !any_format_or_split &&
    !split_needed &&
    !has_intra_run_insert &&
    !has_deleted_ref {
    buf.write_view(doc.raw_slice(child.id))
    cur_pos_ref.val += run_len
    return
  }
  let orig_rpr_xml = rpr_buf.to_string()
  let run_closing_tag = doc.build_closing_tag(child.id)
  let mut run_piece_emitted = false
  let run_inserts = collected.inserted_in_run_by_run_id
    .get(child.id)
    .unwrap_or([])
  let mut in_run_idx = 0
  let flush_in_run = () => {
    while in_run_idx < run_inserts.length() &&
          run_inserts[in_run_idx].start == cur_pos_ref.val {
      let ins = run_inserts[in_run_idx]
      in_run_idx += 1
      let ins_rpr = if ins.format_dirty {
        render_rpr_xml(doc, orig_rpr_id, ins.format, true, w_prefix)
      } else {
        orig_rpr_xml
      }
      let (next_pos, added, did_emit) = emit_split_in_run_insert(
        doc,
        p,
        plan,
        flushed,
        child.id,
        w_prefix,
        run_closing_tag,
        ins_rpr,
        ins.text,
        cur_pos_ref.val,
        run_piece_emitted,
        existing_comment_refs,
        deleted_comment_set,
        buf,
      )
      cur_pos_ref.val = next_pos
      emitted_count_ref.val += added
      run_piece_emitted = did_emit
      emitted_in_run_ref.val += 1
    }
  }
  for gcid in child.children {
    let gc = nodes[gcid]
    if is_w(gc, "rPr") {
      continue
    }
    if is_w(gc, "commentReference") {
      if attr_ooxml_or_unqualified(gc, "id", W_NS) is Some(cmid) &&
        deleted_comment_set.contains(cmid) {
        continue
      }
    }
    flush_in_run()
    if is_w(gc, "t") {
      match collected.slices_by_xml_id.get(gcid) {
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
                  orig_rpr_id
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
            if sl.text.is_empty() {
              emitted_count_ref.val += flush_markers_at(
                doc,
                p,
                plan,
                flushed,
                cur_pos_ref.val,
                w_prefix,
                existing_comment_refs,
                deleted_comment_set,
                buf,
              )
              buf.write_string(
                run_opening_tag(doc, child.id, !run_piece_emitted),
              )
              run_piece_emitted = true
              buf.write_string(sl_rpr)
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
              buf.write_string(run_closing_tag)
            } else {
              let (next_pos, added, did_emit) = emit_split_xml_text_run(
                doc,
                p,
                plan,
                flushed,
                child.id,
                run_closing_tag,
                sl_rpr,
                gcid,
                t_closing_tag,
                has_preserve_hint,
                sl.text,
                cur_pos_ref.val,
                run_piece_emitted,
                existing_comment_refs,
                deleted_comment_set,
                buf,
              )
              cur_pos_ref.val = next_pos
              emitted_count_ref.val += added
              run_piece_emitted = did_emit
            }
          }
        }
        None => {
          emitted_count_ref.val += flush_markers_at(
            doc,
            p,
            plan,
            flushed,
            cur_pos_ref.val,
            w_prefix,
            existing_comment_refs,
            deleted_comment_set,
            buf,
          )
          buf.write_string(run_opening_tag(doc, child.id, !run_piece_emitted))
          run_piece_emitted = true
          buf.write_string(orig_rpr_xml)
          buf.write_view(doc.raw_slice(gcid))
          buf.write_string(run_closing_tag)
          cur_pos_ref.val += gc.text.length()
        }
      }
    } else {
      emitted_count_ref.val += flush_markers_at(
        doc,
        p,
        plan,
        flushed,
        cur_pos_ref.val,
        w_prefix,
        existing_comment_refs,
        deleted_comment_set,
        buf,
      )
      buf.write_string(run_opening_tag(doc, child.id, !run_piece_emitted))
      run_piece_emitted = true
      buf.write_string(orig_rpr_xml)
      buf.write_view(doc.raw_slice(gcid))
      buf.write_string(run_closing_tag)
      cur_pos_ref.val += element_new_utf16_len(
        doc,
        gc,
        supported_uris,
        collected.slices_by_xml_id,
        collected.inserted_in_run_by_run_id,
        false,
        resolved_revisions,
      )
    }
  }
  flush_in_run()
  if !run_piece_emitted && has_non_copyable_run_attr(child) {
    buf.write_string(run_opening_tag(doc, child.id, true))
    buf.write_string(orig_rpr_xml)
    buf.write_string(run_closing_tag)
  }
}

///|
fn render_authoritative_paragraph_inner(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  p_node : @xml.XmlNode,
  plan_opt : AnchorPlan?,
  supported_uris : Array[String],
  deleted_comment_set : Map[String, Bool],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
) -> String raise @base.CoreError {
  let plan = match plan_opt {
    Some(pl) => pl
    None =>
      AnchorPlan::{
        omitted_marker_ids: Map([]),
        markers_by_pos: Map([]),
        marker_positions: [],
        total_events: 0,
      }
  }
  let collected = collect_para_slices(p)
  let buf = StringBuilder()
  let flushed : Map[Int32, Bool] = Map([])
  let existing_comment_refs : Map[String, Bool] = Map([])
  if !p_node.empty {
    collect_surviving_comment_refs(
      doc,
      p_node.id,
      deleted_comment_set,
      resolved_revisions,
      existing_comment_refs,
    )
  }
  let cur_pos_ref = Ref(0)
  let emitted_count_ref = Ref(0)
  let emitted_in_run_ref = Ref(0)
  let ins_idx_ref = Ref(0)
  let nodes = doc.nodes()
  let (p_prefix, p_xmlns_attr) = doc.resolve_tag_context(
    p_node.id,
    W_NS,
    preferred_ns_uri=doc.root().namespace_uri,
  )
  let ppr_xml = build_ppr_xml_from_state(doc, Some(p_node), p, p_prefix)
  if !ppr_xml.is_empty() {
    buf.write_string(ppr_xml)
  }
  let flush_pending = () => {
    emitted_count_ref.val += flush_markers_at(
      doc,
      p,
      plan,
      flushed,
      cur_pos_ref.val,
      p_prefix,
      existing_comment_refs,
      deleted_comment_set,
      buf,
    )
    while ins_idx_ref.val < collected.inserted_runs.length() &&
          collected.inserted_runs[ins_idx_ref.val].start == cur_pos_ref.val {
      emitted_count_ref.val += flush_markers_at(
        doc,
        p,
        plan,
        flushed,
        cur_pos_ref.val,
        p_prefix,
        existing_comment_refs,
        deleted_comment_set,
        buf,
      )
      let ins = collected.inserted_runs[ins_idx_ref.val]
      ins_idx_ref.val += 1
      let ins_rpr = render_rpr_xml(
        doc,
        ins.rpr_node_id,
        ins.format,
        ins.format_dirty,
        p_prefix,
      )
      let (next_pos, added) = emit_split_inserted_run(
        doc,
        p_node.id,
        p,
        plan,
        flushed,
        p_prefix,
        p_xmlns_attr,
        ins_rpr,
        ins.text,
        cur_pos_ref.val,
        existing_comment_refs,
        deleted_comment_set,
        buf,
      )
      cur_pos_ref.val = next_pos
      emitted_count_ref.val += added
    }
    emitted_count_ref.val += flush_markers_at(
      doc,
      p,
      plan,
      flushed,
      cur_pos_ref.val,
      p_prefix,
      existing_comment_refs,
      deleted_comment_set,
      buf,
    )
  }
  fn emit_container_children(
    parent_node : @xml.XmlNode,
  ) -> Unit raise @base.CoreError {
    if parent_node.empty {
      return
    }
    for cid in parent_node.children {
      let child = nodes[cid]
      if (parent_node.id == p_node.id && is_w(child, "pPr")) ||
        plan.omitted_marker_ids.contains(cid) {
        continue
      }
      if is_w(child, "commentRangeStart") || is_w(child, "commentRangeEnd") {
        if attr_ooxml_or_unqualified(child, "id", W_NS) is Some(cmid) &&
          deleted_comment_set.contains(cmid) {
          continue
        }
      }
      flush_pending()
      if is_w(child, "ins") || is_w(child, "del") {
        match resolved_revisions.get(child.id) {
          Some(false) => continue
          Some(true) if is_w(child, "del") => continue
          Some(true) => {
            // Unwrap accepted <w:ins> through the same run/marker splitter so
            // anchors or edits inside accepted insertions stay aligned.
            emit_container_children(child)
            continue
          }
          None => ()
        }
      }
      if is_w(child, "r") {
        emit_p_run_children(
          doc, p, child, plan, flushed, collected, supported_uris, p_prefix, existing_comment_refs,
          deleted_comment_set, resolved_revisions, cur_pos_ref, emitted_count_ref,
          emitted_in_run_ref, buf,
        )
      } else {
        let elem_len = element_new_utf16_len(
          doc,
          child,
          supported_uris,
          collected.slices_by_xml_id,
          collected.inserted_in_run_by_run_id,
          false,
          resolved_revisions,
        )
        let (rendered, added_in_run) = render_node_with_descendant_patches(
          doc,
          child,
          collected.slices_by_xml_id,
          collected.inserted_in_run_by_run_id,
          deleted_comment_set,
          resolved_revisions,
          p_prefix,
        )
        buf.write_string(rendered)
        emitted_in_run_ref.val += added_in_run
        cur_pos_ref.val += elem_len
      }
    }
  }
  emit_container_children(p_node)
  flush_pending()
  guard cur_pos_ref.val == p.text.length() else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: emitted length \{cur_pos_ref.val} != paragraph length \{p.text.length()}",
    )
  }
  guard ins_idx_ref.val == collected.inserted_runs.length() else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: unemitted inserted runs (\{ins_idx_ref.val}/\{collected.inserted_runs.length()})",
    )
  }
  guard emitted_in_run_ref.val == collected.total_in_run_slices else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: unemitted intra-run inserts (\{emitted_in_run_ref.val}/\{collected.total_in_run_slices})",
    )
  }
  guard emitted_count_ref.val == plan.total_events else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: emitted \{emitted_count_ref.val} markers != expected \{plan.total_events}",
    )
  }
  let inner = buf.to_string()
  doc.verify_fragment_well_formed(p_node.id, inner)
  inner
}

///|
fn is_run_wrapped_zero_len_span(node : @xml.XmlNode) -> Bool {
  is_w(node, "drawing") ||
  is_w(node, "pict") ||
  is_w(node, "object") ||
  is_w(node, "sym") ||
  is_w(node, "footnoteReference") ||
  is_w(node, "endnoteReference")
}

///|
fn is_run_wrapped_non_editable(node : @xml.XmlNode) -> Bool {
  is_w(node, "tab") ||
  is_w(node, "br") ||
  is_w(node, "cr") ||
  is_w(node, "t") ||
  is_run_wrapped_zero_len_span(node)
}

///|
fn find_covering_span(
  spans : ReadOnlyArray[@model.ProtectedSpan],
  start : Int32,
  end : Int32,
) -> @model.ProtectedSpan? {
  for sp in spans {
    if !sp.is_point() &&
      sp.xml_node_id >= 0 &&
      sp.start <= start &&
      end <= sp.end {
      return Some(sp)
    }
  }
  None
}

///|
fn render_merged_paragraph_inner(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  p_node_opt : @xml.XmlNode?,
  w_prefix : String,
  deleted_comment_set : Map[String, Bool],
) -> String raise @base.CoreError {
  let plan = match build_anchor_plan(None, doc, p, deleted_comment_set, true) {
    Some(pl) => pl
    None =>
      AnchorPlan::{
        omitted_marker_ids: Map([]),
        markers_by_pos: Map([]),
        marker_positions: [],
        total_events: 0,
      }
  }
  let buf = StringBuilder()
  let flushed : Map[Int32, Bool] = Map([])
  let existing_comment_refs : Map[String, Bool] = Map([])
  let ppr_xml = build_ppr_xml_from_state(doc, p_node_opt, p, w_prefix)
  if !ppr_xml.is_empty() {
    buf.write_string(ppr_xml)
  }
  let p_node_id = match p_node_opt {
    Some(pn) => pn.id
    None => -1
  }
  let xmlns_attr = if p_node_id >= 0 {
    doc.resolve_tag_context(
      p_node_id,
      W_NS,
      preferred_ns_uri=doc.root().namespace_uri,
    ).1
  } else {
    ""
  }
  let emitted_zero_spans : Map[Int32, Bool] = Map([])
  let open_container = Ref(-1)
  let close_container = () => {
    if open_container.val >= 0 {
      buf.write_string(doc.build_closing_tag(open_container.val))
      open_container.val = -1
    }
  }
  let flush_at = (pos : Int32) => {
    ignore(
      flush_markers_at(
        doc, p, plan, flushed, pos, w_prefix, existing_comment_refs, deleted_comment_set,
        buf,
      ),
    )
    for si in 0..<p.protected_spans.length() {
      let sp = p.protected_spans[si]
      if sp.is_point() &&
        sp.start == pos &&
        sp.xml_node_id >= 0 &&
        !emitted_zero_spans.contains(si) {
        if sp.label == "w:commentReference" {
          emitted_zero_spans[si] = true
          continue
        }
        let snode = doc.nodes()[sp.xml_node_id]
        if is_run_wrapped_zero_len_span(snode) {
          buf.write_string("<\{w_prefix}r>")
          buf.write_view(doc.raw_slice(sp.xml_node_id))
          buf.write_string("</\{w_prefix}r>")
        } else {
          buf.write_view(doc.raw_slice(sp.xml_node_id))
        }
        emitted_zero_spans[si] = true
      }
    }
  }
  let mut run_idx = 0
  let mut cur_pos = 0
  while run_idx < p.runs.length() {
    let sl = p.runs[run_idx]
    if sl.container_xml_id != open_container.val {
      close_container()
    }
    if open_container.val < 0 {
      flush_at(cur_pos)
      if sl.container_xml_id >= 0 {
        buf.write_string(
          doc.build_opening_tag(
            sl.container_xml_id,
            include_namespaces=true,
            include_attrs=true,
          ),
        )
        open_container.val = sl.container_xml_id
      }
    }
    match sl.origin {
      @model.NonEditable(xml_node_id~) =>
        match find_covering_span(p.protected_spans, sl.start, sl.end) {
          Some(sp) => {
            let sp_node = doc.nodes()[sp.xml_node_id]
            if is_run_wrapped_non_editable(sp_node) {
              let rpr_xml = render_rpr_xml(
                doc,
                sl.rpr_node_id,
                sl.format,
                sl.format_dirty,
                w_prefix,
              )
              buf.write_string("<\{w_prefix}r>\{rpr_xml}")
              buf.write_view(doc.raw_slice(sp.xml_node_id))
              buf.write_string("</\{w_prefix}r>")
            } else {
              buf.write_view(doc.raw_slice(sp.xml_node_id))
            }
            cur_pos = sp.end
            while run_idx < p.runs.length() && p.runs[run_idx].end <= sp.end {
              run_idx += 1
            }
            continue
          }
          None => {
            if xml_node_id >= 0 {
              let node = doc.nodes()[xml_node_id]
              if is_run_wrapped_non_editable(node) {
                let rpr_xml = render_rpr_xml(
                  doc,
                  sl.rpr_node_id,
                  sl.format,
                  sl.format_dirty,
                  w_prefix,
                )
                buf.write_string("<\{w_prefix}r>\{rpr_xml}")
                buf.write_view(doc.raw_slice(xml_node_id))
                buf.write_string("</\{w_prefix}r>")
              } else {
                buf.write_view(doc.raw_slice(xml_node_id))
              }
            } else {
              let rpr_xml = render_rpr_xml(
                doc,
                sl.rpr_node_id,
                sl.format,
                sl.format_dirty,
                w_prefix,
              )
              emit_run_chunk(w_prefix, rpr_xml, sl.text, buf)
            }
            cur_pos = sl.end
            run_idx += 1
          }
        }
      @model.XmlText(..) | @model.InsertedAt(..) | @model.InsertedInRun(..) => {
        let rpr_xml = render_rpr_xml(
          doc,
          sl.rpr_node_id,
          sl.format,
          sl.format_dirty,
          w_prefix,
        )
        if !sl.text.is_empty() {
          if open_container.val >= 0 {
            emit_run_chunk(w_prefix, rpr_xml, sl.text, buf)
            cur_pos = sl.end
          } else {
            let (next_pos, _) = emit_split_inserted_run(
              doc,
              p_node_id,
              p,
              plan,
              flushed,
              w_prefix,
              xmlns_attr,
              rpr_xml,
              sl.text,
              cur_pos,
              existing_comment_refs,
              deleted_comment_set,
              buf,
            )
            cur_pos = next_pos
          }
        }
        run_idx += 1
      }
    }
  }
  close_container()
  flush_at(cur_pos)
  // Flush any trailing markers at paragraph end.
  for pos in plan.marker_positions {
    if !flushed.contains(pos) {
      ignore(
        flush_markers_at(
          doc, p, plan, flushed, pos, w_prefix, existing_comment_refs, deleted_comment_set,
          buf,
        ),
      )
    }
  }
  let inner = buf.to_string()
  if p_node_id >= 0 {
    doc.verify_fragment_well_formed(p_node_id, inner)
  }
  inner
}

///|
fn render_paragraph_element_xml(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  w_prefix : String,
  supported_uris : Array[String],
  deleted_comment_set : Map[String, Bool],
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool],
) -> String raise @base.CoreError {
  if p.xml_node_id < 0 {
    let inner = render_merged_paragraph_inner(
      doc,
      p,
      None,
      w_prefix,
      deleted_comment_set,
    )
    if inner.is_empty() {
      return "<\{w_prefix}p/>"
    }
    return "<\{w_prefix}p>\{inner}</\{w_prefix}p>"
  }
  let p_node = doc.nodes()[p.xml_node_id]
  let open_tag = doc.build_opening_tag(
    p_node.id,
    include_namespaces=true,
    include_attrs=true,
  )
  let close_tag = "</\{p_node.qualified_name}>"
  let inner = if p.is_merged {
    render_merged_paragraph_inner(
      doc,
      p,
      Some(p_node),
      w_prefix,
      deleted_comment_set,
    )
  } else {
    let plan_opt = build_anchor_plan(
      Some(p_node),
      doc,
      p,
      deleted_comment_set,
      false,
    )
    render_authoritative_paragraph_inner(
      doc, p, p_node, plan_opt, supported_uris, deleted_comment_set, resolved_revisions,
    )
  }
  if inner.is_empty() {
    "<\{p_node.qualified_name}/>"
  } else {
    open_tag + inner + close_tag
  }
}

///|
fn make_paragraph_patch(
  doc : @xml.XmlDocument,
  p_node : @xml.XmlNode,
  inner : String,
) -> @xml.XmlPatch raise @base.CoreError {
  if p_node.empty {
    let open_tag = doc.build_opening_tag(
      p_node.id,
      include_namespaces=true,
      include_attrs=true,
    )
    @xml.XmlPatch::new(
      start=p_node.raw_start,
      end=p_node.raw_end,
      replacement=if inner.is_empty() {
        doc.raw_slice(p_node.id).to_owned()
      } else {
        "\{open_tag}\{inner}</\{p_node.qualified_name}>"
      },
    )
  } else {
    @xml.XmlPatch::new(
      start=p_node.opening_end,
      end=p_node.closing_start,
      replacement=inner,
    )
  }
}
