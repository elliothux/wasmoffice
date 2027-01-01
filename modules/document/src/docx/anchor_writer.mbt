///|
/// Anchor-aware paragraph body rewriter guaranteeing that every committed
/// direct-child bookmark and comment-range marker lands at its exact relocated
/// UTF-16 offset after save and reopen.

///|
priv struct MarkerEvent {
  phase : Int32 // 1=paired end, 2=point (start then end), 3=paired start, 4=standalone
  order : Int32
  sub_order : Int32
  xml_node_id : Int32
}

///|
priv struct AnchorPlan {
  omitted_marker_ids : Map[Int32, Bool]
  markers_by_pos : Map[Int32, Array[MarkerEvent]]
  marker_positions : Array[Int32]
  total_events : Int32
}

///|
fn is_direct_xml_anchor_node(node : @xml.XmlNode) -> Bool {
  is_w(node, "bookmarkStart") ||
  is_w(node, "bookmarkEnd") ||
  is_w(node, "commentRangeStart") ||
  is_w(node, "commentRangeEnd")
}

///|
fn push_marker_event(
  markers_by_pos : Map[Int32, Array[MarkerEvent]],
  pos : Int32,
  ev : MarkerEvent,
) -> Unit {
  match markers_by_pos.get(pos) {
    Some(list) => list.push(ev)
    None => markers_by_pos[pos] = [ev]
  }
}

///|
fn build_anchor_plan(
  p_node : @xml.XmlNode,
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
) -> AnchorPlan? {
  let omitted_marker_ids : Map[Int32, Bool] = Map([])
  let markers_by_pos : Map[Int32, Array[MarkerEvent]] = Map([])
  let mut total_events = 0
  let nodes = doc.nodes()
  let direct_set : Map[Int32, Bool] = Map([])
  for cid in p_node.children {
    if is_direct_xml_anchor_node(nodes[cid]) {
      direct_set[cid] = true
    }
  }
  if direct_set.is_empty() {
    return None
  }
  for idx in 0..<p.anchors.length() {
    let anchor = p.anchors[idx]
    if !anchor.xml_direct_child || anchor.xml_node_id < 0 {
      continue
    }
    match anchor.kind {
      @model.Bookmark | @model.CommentRange =>
        if anchor.end_xml_node_id >= 0 &&
          direct_set.contains(anchor.xml_node_id) &&
          direct_set.contains(anchor.end_xml_node_id) {
          omitted_marker_ids[anchor.xml_node_id] = true
          omitted_marker_ids[anchor.end_xml_node_id] = true
          if anchor.start == anchor.end {
            push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
              phase: 2,
              order: idx,
              sub_order: 0,
              xml_node_id: anchor.xml_node_id,
            })
            push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
              phase: 2,
              order: idx,
              sub_order: 1,
              xml_node_id: anchor.end_xml_node_id,
            })
          } else {
            push_marker_event(markers_by_pos, anchor.end, MarkerEvent::{
              phase: 1,
              order: idx,
              sub_order: 1,
              xml_node_id: anchor.end_xml_node_id,
            })
            push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
              phase: 3,
              order: idx,
              sub_order: 0,
              xml_node_id: anchor.xml_node_id,
            })
          }
          total_events += 2
        }
      @model.BookmarkStartOnly
      | @model.BookmarkEndOnly
      | @model.CommentStartOnly
      | @model.CommentEndOnly =>
        if direct_set.contains(anchor.xml_node_id) {
          omitted_marker_ids[anchor.xml_node_id] = true
          push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
            phase: 4,
            order: idx,
            sub_order: 0,
            xml_node_id: anchor.xml_node_id,
          })
          total_events += 1
        }
      @model.TextAnchor => ()
    }
  }
  if omitted_marker_ids.is_empty() {
    return None
  }
  let positions : Array[Int32] = []
  for pos, list in markers_by_pos {
    list.sort_by((a, b) => {
      if a.phase != b.phase {
        a.phase - b.phase
      } else if a.order != b.order {
        a.order - b.order
      } else {
        a.sub_order - b.sub_order
      }
    })
    positions.push(pos)
  }
  positions.sort()
  Some(AnchorPlan::{
    omitted_marker_ids,
    markers_by_pos,
    marker_positions: positions,
    total_events,
  })
}

///|
fn is_copyable_run_attr(attr : @xml.XmlAttribute) -> Bool {
  @xml.normalize_ooxml_uri(attr.namespace_uri) == W_NS &&
  (
    attr.local_name == "rsidR" ||
    attr.local_name == "rsidRPr" ||
    attr.local_name == "rsidDel"
  )
}

///|
fn has_non_copyable_run_attr(r_node : @xml.XmlNode) -> Bool {
  for attr in r_node.attributes {
    if !is_copyable_run_attr(attr) {
      return true
    }
  }
  false
}

///|
fn run_opening_tag(
  doc : @xml.XmlDocument,
  r_node_id : Int32,
  is_first_piece : Bool,
) -> String raise @base.CoreError {
  if is_first_piece {
    doc.build_opening_tag(
      r_node_id,
      include_namespaces=true,
      include_attrs=true,
    )
  } else {
    doc.build_opening_tag(
      r_node_id,
      include_namespaces=true,
      include_attrs=true,
      attr_filter=is_copyable_run_attr,
    )
  }
}

///|
fn has_marker_strictly_inside(
  marker_positions : Array[Int32],
  start : Int32,
  end : Int32,
) -> Bool {
  for pos in marker_positions {
    if pos > start && pos < end {
      return true
    }
    if pos >= end {
      break
    }
  }
  false
}

///|
fn next_marker_strictly_inside(
  marker_positions : Array[Int32],
  cur_pos : Int32,
  end_pos : Int32,
) -> Int32 {
  for pos in marker_positions {
    if pos > cur_pos && pos < end_pos {
      return pos
    }
    if pos >= end_pos {
      break
    }
  }
  end_pos
}

///|
fn flush_markers_at(
  doc : @xml.XmlDocument,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  pos : Int32,
  buf : StringBuilder,
) -> Int32 raise @base.CoreError {
  if flushed.contains(pos) {
    return 0
  }
  match plan.markers_by_pos.get(pos) {
    None => 0
    Some(events) => {
      flushed[pos] = true
      let mut emitted = 0
      for ev in events {
        buf.write_view(doc.raw_slice(ev.xml_node_id))
        emitted += 1
      }
      emitted
    }
  }
}

///|
fn emit_split_inserted_run(
  doc : @xml.XmlDocument,
  p_node_id : Int32,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  prefix : String,
  xmlns_attr : String,
  text : String,
  start_pos : Int32,
  buf : StringBuilder,
) -> (Int32, Int32) raise @base.CoreError {
  let len = text.length()
  if len == 0 {
    return (start_pos, 0)
  }
  let end_pos = start_pos + len
  let mut cur_pos = start_pos
  let mut local_i = 0
  let mut emitted = 0
  while local_i < len {
    emitted += flush_markers_at(doc, plan, flushed, cur_pos, buf)
    let split_end = next_marker_strictly_inside(
      plan.marker_positions,
      cur_pos,
      end_pos,
    )
    let chunk_len = split_end - cur_pos
    let chunk = text.unsafe_substring(start=local_i, end=local_i + chunk_len)
    let run_xml = build_run_element_xml_with_context(
      doc, p_node_id, prefix, xmlns_attr, chunk,
    )
    buf.write_string(run_xml)
    local_i += chunk_len
    cur_pos = split_end
  }
  (cur_pos, emitted)
}

///|
fn emit_split_xml_text_run(
  doc : @xml.XmlDocument,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  r_node_id : Int32,
  run_closing_tag : String,
  rpr_xml : String,
  t_node_id : Int32,
  t_closing_tag : String,
  has_preserve_hint : Bool,
  text : String,
  start_pos : Int32,
  run_piece_emitted : Bool,
  buf : StringBuilder,
) -> (Int32, Int32, Bool) raise @base.CoreError {
  let len = text.length()
  if len == 0 {
    return (start_pos, 0, run_piece_emitted)
  }
  let (r_prefix, r_xmlns) = doc.resolve_tag_context(
    r_node_id,
    W_NS,
    preferred_ns_uri=doc.root().namespace_uri,
  )
  let t_node = doc.nodes()[t_node_id]
  let need_empty_t = !has_plain_text_segment(text) &&
    has_non_space_t_attr(t_node)
  let has_ctrl = has_inline_control_char(text)
  let end_pos = start_pos + len
  let mut cur_pos = start_pos
  let mut local_i = 0
  let mut emitted = 0
  let mut r_emitted = run_piece_emitted
  let t_emitted = Ref(false)
  while local_i < len {
    emitted += flush_markers_at(doc, plan, flushed, cur_pos, buf)
    let split_end = next_marker_strictly_inside(
      plan.marker_positions,
      cur_pos,
      end_pos,
    )
    let chunk_len = split_end - cur_pos
    let chunk = text.unsafe_substring(start=local_i, end=local_i + chunk_len)
    buf.write_string(run_opening_tag(doc, r_node_id, !r_emitted))
    r_emitted = true
    buf.write_string(rpr_xml)
    let inner_buf = StringBuilder()
    if need_empty_t && !t_emitted.val {
      inner_buf.write_string(
        t_opening_tag(
          doc,
          t_node_id,
          "",
          has_preserve_hint,
          true,
          per_segment_preserve=true,
        ),
      )
      inner_buf.write_string(t_closing_tag)
      t_emitted.val = true
    }
    append_inline_run_content(
      chunk,
      r_prefix,
      r_xmlns,
      seg => {
        inner_buf.write_string(
          t_opening_tag(
            doc,
            t_node_id,
            seg,
            has_preserve_hint,
            !t_emitted.val,
            per_segment_preserve=true,
          ),
        )
        t_emitted.val = true
        inner_buf.write_string(@xml.escape_xml_text(seg))
        inner_buf.write_string(t_closing_tag)
      },
      inner_buf,
    )
    let inner_xml = inner_buf.to_string()
    if has_ctrl {
      doc.verify_fragment_semantic(
        r_node_id,
        inner_xml,
        expected_canonical_ns=W_NS,
      )
    }
    buf.write_string(inner_xml)
    buf.write_string(run_closing_tag)
    local_i += chunk_len
    cur_pos = split_end
  }
  (cur_pos, emitted, r_emitted)
}

///|
fn emit_split_in_run_insert(
  doc : @xml.XmlDocument,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  r_node_id : Int32,
  run_closing_tag : String,
  rpr_xml : String,
  text : String,
  start_pos : Int32,
  run_piece_emitted : Bool,
  buf : StringBuilder,
) -> (Int32, Int32, Bool) raise @base.CoreError {
  let len = text.length()
  if len == 0 {
    return (start_pos, 0, run_piece_emitted)
  }
  let end_pos = start_pos + len
  let mut cur_pos = start_pos
  let mut local_i = 0
  let mut emitted = 0
  let mut r_emitted = run_piece_emitted
  while local_i < len {
    emitted += flush_markers_at(doc, plan, flushed, cur_pos, buf)
    let split_end = next_marker_strictly_inside(
      plan.marker_positions,
      cur_pos,
      end_pos,
    )
    let chunk_len = split_end - cur_pos
    let chunk = text.unsafe_substring(start=local_i, end=local_i + chunk_len)
    buf.write_string(run_opening_tag(doc, r_node_id, !r_emitted))
    r_emitted = true
    buf.write_string(rpr_xml)
    buf.write_string(build_run_inline_fragment(doc, r_node_id, chunk))
    buf.write_string(run_closing_tag)
    local_i += chunk_len
    cur_pos = split_end
  }
  (cur_pos, emitted, r_emitted)
}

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
  slice_by_xml_id : Map[Int32, @model.RunSlice],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
) -> Int32 raise @base.CoreError {
  let branch = doc.nodes()[branch_id]
  let mut total = 0
  for cid in branch.children {
    let child = doc.nodes()[cid]
    if is_w(child, "r") || is_w(child, "t") {
      total += element_new_utf16_len(
        doc, child, supported_uris, slice_by_xml_id, inserted_in_run_by_run_id, false,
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
  slice_by_xml_id : Map[Int32, @model.RunSlice],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
  in_deleted : Bool,
) -> Int32 raise @base.CoreError {
  if is_w(node, "t") {
    if in_deleted {
      return 0
    }
    return match slice_by_xml_id.get(node.id) {
      Some(slice) => slice.text.length()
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
            slice_by_xml_id,
            inserted_in_run_by_run_id,
            in_deleted,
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
            doc, branch_id, supported_uris, slice_by_xml_id, inserted_in_run_by_run_id,
          )
        } else {
          let mut total = 0
          for gcid in branch.children {
            total += element_new_utf16_len(
              doc,
              doc.nodes()[gcid],
              supported_uris,
              slice_by_xml_id,
              inserted_in_run_by_run_id,
              in_deleted,
            )
          }
          total
        }
      }
      None => 0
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
        slice_by_xml_id,
        inserted_in_run_by_run_id,
        child_deleted,
      )
    }
    return total
  }
  0
}

///|
fn collect_descendant_t_patches(
  doc : @xml.XmlDocument,
  node : @xml.XmlNode,
  slice_by_xml_id : Map[Int32, @model.RunSlice],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
  out : Array[@xml.XmlPatch],
) -> Int32 raise @base.CoreError {
  if is_w(node, "t") {
    match slice_by_xml_id.get(node.id) {
      Some(slice) =>
        if slice.modified {
          match slice.origin {
            @model.XmlText(xml_node_id~, has_xml_space_preserve~) =>
              append_t_node_patches(
                doc,
                xml_node_id,
                slice.text,
                has_xml_space_preserve,
                out,
              )
            _ => ()
          }
        }
      None => ()
    }
    return 0
  }
  let mut added_in_run = 0
  if is_w(node, "r") {
    if inserted_in_run_by_run_id.get(node.id) is Some(run_inserts) {
      added_in_run += append_in_run_patches_for_run(
        doc,
        node.id,
        run_inserts,
        out,
      )
    }
  }
  for cid in node.children {
    added_in_run += collect_descendant_t_patches(
      doc,
      doc.nodes()[cid],
      slice_by_xml_id,
      inserted_in_run_by_run_id,
      out,
    )
  }
  added_in_run
}

///|
fn render_node_with_descendant_patches(
  doc : @xml.XmlDocument,
  node : @xml.XmlNode,
  slice_by_xml_id : Map[Int32, @model.RunSlice],
  inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]],
) -> (String, Int32) raise @base.CoreError {
  let abs_patches : Array[@xml.XmlPatch] = []
  let added_in_run = collect_descendant_t_patches(
    doc, node, slice_by_xml_id, inserted_in_run_by_run_id, abs_patches,
  )
  let raw = doc.raw_slice(node.id).to_owned()
  if abs_patches.is_empty() {
    return (raw, added_in_run)
  }
  let rel_patches : Array[@xml.XmlPatch] = Array(capacity=abs_patches.length())
  for pt in abs_patches {
    rel_patches.push(
      @xml.XmlPatch::new(
        start=pt.start - node.raw_start,
        end=pt.end - node.raw_start,
        replacement=pt.replacement,
      ),
    )
  }
  (@xml.apply_text_patches(raw, rel_patches), added_in_run)
}

///|
fn append_anchor_rewrite_patch(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  p_node : @xml.XmlNode,
  plan : AnchorPlan,
  supported_uris : Array[String],
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  let slice_by_xml_id : Map[Int32, @model.RunSlice] = Map([])
  let inserted_runs : Array[@model.RunSlice] = []
  let inserted_in_run_by_run_id : Map[Int32, Array[@model.RunSlice]] = Map([])
  let mut total_in_run_slices = 0
  for slice in p.runs {
    match slice.origin {
      @model.XmlText(xml_node_id~, ..) => slice_by_xml_id[xml_node_id] = slice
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
          raise @base.ResourceViolation(
            reason="cannot serialize modified non-editable run",
            resource=None,
          )
        }
    }
  }
  let buf = StringBuilder()
  let flushed : Map[Int32, Bool] = Map([])
  let mut emitted_count = 0
  let mut emitted_in_run = 0
  let mut cur_pos = 0
  let mut ins_idx = 0
  let nodes = doc.nodes()
  let (p_prefix, p_xmlns_attr) = doc.resolve_tag_context(
    p_node.id,
    W_NS,
    preferred_ns_uri=doc.root().namespace_uri,
  )
  // Keep <w:pPr> strictly first per OOXML schema.
  for cid in p_node.children {
    let child = nodes[cid]
    if is_w(child, "pPr") {
      buf.write_view(doc.raw_slice(cid))
    }
  }
  let flush_pending = () => {
    emitted_count += flush_markers_at(doc, plan, flushed, cur_pos, buf)
    while ins_idx < inserted_runs.length() &&
          inserted_runs[ins_idx].start == cur_pos {
      emitted_count += flush_markers_at(doc, plan, flushed, cur_pos, buf)
      let ins = inserted_runs[ins_idx]
      ins_idx += 1
      let (next_pos, added) = emit_split_inserted_run(
        doc,
        p_node.id,
        plan,
        flushed,
        p_prefix,
        p_xmlns_attr,
        ins.text,
        cur_pos,
        buf,
      )
      cur_pos = next_pos
      emitted_count += added
    }
    emitted_count += flush_markers_at(doc, plan, flushed, cur_pos, buf)
  }
  for cid in p_node.children {
    let child = nodes[cid]
    if is_w(child, "pPr") || plan.omitted_marker_ids.contains(cid) {
      continue
    }
    flush_pending()
    if is_w(child, "r") {
      let run_len = element_new_utf16_len(
        doc, child, supported_uris, slice_by_xml_id, inserted_in_run_by_run_id, false,
      )
      let mut any_modified = false
      let rpr_buf = StringBuilder()
      for gcid in child.children {
        let gc = nodes[gcid]
        if is_w(gc, "rPr") {
          rpr_buf.write_view(doc.raw_slice(gcid))
        } else if is_w(gc, "t") {
          if slice_by_xml_id.get(gcid) is Some(sl) && sl.modified {
            any_modified = true
          }
        }
      }
      let has_intra_run_insert = inserted_in_run_by_run_id.contains(child.id)
      let split_needed = has_marker_strictly_inside(
        plan.marker_positions,
        cur_pos,
        cur_pos + run_len,
      )
      if !any_modified && !split_needed && !has_intra_run_insert {
        buf.write_view(doc.raw_slice(cid))
        cur_pos += run_len
      } else {
        let rpr_xml = rpr_buf.to_string()
        let run_closing_tag = doc.build_closing_tag(child.id)
        let mut run_piece_emitted = false
        let run_inserts = inserted_in_run_by_run_id.get(child.id).unwrap_or([])
        let mut in_run_idx = 0
        let flush_in_run = () => {
          while in_run_idx < run_inserts.length() &&
                run_inserts[in_run_idx].start == cur_pos {
            let ins = run_inserts[in_run_idx]
            in_run_idx += 1
            let (next_pos, added, did_emit) = emit_split_in_run_insert(
              doc,
              plan,
              flushed,
              child.id,
              run_closing_tag,
              rpr_xml,
              ins.text,
              cur_pos,
              run_piece_emitted,
              buf,
            )
            cur_pos = next_pos
            emitted_count += added
            run_piece_emitted = did_emit
            emitted_in_run += 1
          }
        }
        for gcid in child.children {
          let gc = nodes[gcid]
          if is_w(gc, "rPr") {
            continue
          }
          flush_in_run()
          if is_w(gc, "t") {
            match slice_by_xml_id.get(gcid) {
              Some(sl) => {
                let has_preserve_hint = match sl.origin {
                  @model.XmlText(has_xml_space_preserve~, ..) =>
                    has_xml_space_preserve
                  _ => false
                }
                let t_closing_tag = doc.build_closing_tag(gcid)
                let (next_pos, added, did_emit) = emit_split_xml_text_run(
                  doc,
                  plan,
                  flushed,
                  child.id,
                  run_closing_tag,
                  rpr_xml,
                  gcid,
                  t_closing_tag,
                  has_preserve_hint,
                  sl.text,
                  cur_pos,
                  run_piece_emitted,
                  buf,
                )
                cur_pos = next_pos
                emitted_count += added
                run_piece_emitted = did_emit
              }
              None => {
                emitted_count += flush_markers_at(
                  doc, plan, flushed, cur_pos, buf,
                )
                buf.write_string(
                  run_opening_tag(doc, child.id, !run_piece_emitted),
                )
                run_piece_emitted = true
                buf.write_string(rpr_xml)
                buf.write_view(doc.raw_slice(gcid))
                buf.write_string(run_closing_tag)
                cur_pos += gc.text.length()
              }
            }
          } else {
            emitted_count += flush_markers_at(doc, plan, flushed, cur_pos, buf)
            buf.write_string(run_opening_tag(doc, child.id, !run_piece_emitted))
            run_piece_emitted = true
            buf.write_string(rpr_xml)
            buf.write_view(doc.raw_slice(gcid))
            buf.write_string(run_closing_tag)
            cur_pos += element_new_utf16_len(
              doc, gc, supported_uris, slice_by_xml_id, inserted_in_run_by_run_id,
              false,
            )
          }
        }
        flush_in_run()
        if !run_piece_emitted && has_non_copyable_run_attr(child) {
          buf.write_string(run_opening_tag(doc, child.id, true))
          buf.write_string(rpr_xml)
          buf.write_string(run_closing_tag)
        }
      }
    } else {
      let elem_len = element_new_utf16_len(
        doc, child, supported_uris, slice_by_xml_id, inserted_in_run_by_run_id, false,
      )
      let (rendered, added_in_run) = render_node_with_descendant_patches(
        doc, child, slice_by_xml_id, inserted_in_run_by_run_id,
      )
      buf.write_string(rendered)
      emitted_in_run += added_in_run
      cur_pos += elem_len
    }
  }
  flush_pending()
  guard cur_pos == p.text.length() else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: emitted length \{cur_pos} != paragraph length \{p.text.length()}",
    )
  }
  guard ins_idx == inserted_runs.length() else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: unemitted inserted runs (\{ins_idx}/\{inserted_runs.length()})",
    )
  }
  guard emitted_in_run == total_in_run_slices else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: unemitted intra-run inserts (\{emitted_in_run}/\{total_in_run_slices})",
    )
  }
  guard emitted_count == plan.total_events else {
    raise @base.InvalidTarget(
      reason="anchor rewrite invariant failed: emitted \{emitted_count} markers != expected \{plan.total_events}",
    )
  }
  let rebuilt_inner = buf.to_string()
  doc.verify_fragment_well_formed(p_node.id, rebuilt_inner)
  patches.push(
    @xml.XmlPatch::new(
      start=p_node.opening_end,
      end=p_node.closing_start,
      replacement=rebuilt_inner,
    ),
  )
}
