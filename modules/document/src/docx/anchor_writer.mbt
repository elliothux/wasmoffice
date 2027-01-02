///|
/// Anchor-aware paragraph planning and inline run splitting guaranteeing that
/// every committed direct-child bookmark and comment-range marker (existing or
/// newly created) lands at its exact UTF-16 offset in a single pass.

///|
priv struct MarkerEvent {
  phase : Int32 // 1=paired end, 2=point (start then end), 3=paired start, 4=standalone
  order : Int32
  sub_order : Int32
  xml_node_id : Int32 // >= 0 for existing XML node, -1 for newly added anchor
  anchor_idx : Int32
  is_start : Bool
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
fn is_deleted_comment_anchor(
  anchor : @model.InlineAnchor,
  deleted_comment_set : Map[String, Bool],
) -> Bool {
  if deleted_comment_set.is_empty() {
    return false
  }
  match comment_id_from_anchor_id(anchor.id) {
    Some(cid) => deleted_comment_set.contains(cid)
    None => false
  }
}

///|
fn build_anchor_plan(
  p_node_opt : @xml.XmlNode?,
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  deleted_comment_set : Map[String, Bool],
  include_all_direct : Bool,
) -> AnchorPlan? {
  let omitted_marker_ids : Map[Int32, Bool] = Map([])
  let markers_by_pos : Map[Int32, Array[MarkerEvent]] = Map([])
  let mut total_events = 0
  let nodes = doc.nodes()
  let direct_set : Map[Int32, Bool] = Map([])
  if p_node_opt is Some(p_node) && !p_node.empty {
    for cid in p_node.children {
      let ch = nodes[cid]
      if is_direct_xml_anchor_node(ch) {
        direct_set[cid] = true
        if !deleted_comment_set.is_empty() &&
          (is_w(ch, "commentRangeStart") || is_w(ch, "commentRangeEnd")) {
          if attr_ooxml_or_unqualified(ch, "id", W_NS) is Some(cmid) &&
            deleted_comment_set.contains(cmid) {
            omitted_marker_ids[cid] = true
          }
        }
      }
    }
  }
  for idx in 0..<p.anchors.length() {
    let anchor = p.anchors[idx]
    if !anchor.xml_direct_child {
      continue
    }
    if is_deleted_comment_anchor(anchor, deleted_comment_set) {
      if anchor.xml_node_id >= 0 && direct_set.contains(anchor.xml_node_id) {
        omitted_marker_ids[anchor.xml_node_id] = true
      }
      if anchor.end_xml_node_id >= 0 &&
        direct_set.contains(anchor.end_xml_node_id) {
        omitted_marker_ids[anchor.end_xml_node_id] = true
      }
      continue
    }
    match anchor.kind {
      @model.Bookmark | @model.CommentRange => {
        let is_new = anchor.xml_node_id < 0 || anchor.end_xml_node_id < 0
        let can_include = if is_new {
          true
        } else if include_all_direct {
          true
        } else {
          direct_set.contains(anchor.xml_node_id) &&
          direct_set.contains(anchor.end_xml_node_id)
        }
        if can_include {
          let st_nid = if is_new { -1 } else { anchor.xml_node_id }
          let end_nid = if is_new { -1 } else { anchor.end_xml_node_id }
          if !is_new && direct_set.contains(st_nid) {
            omitted_marker_ids[st_nid] = true
          }
          if !is_new && direct_set.contains(end_nid) {
            omitted_marker_ids[end_nid] = true
          }
          if anchor.start == anchor.end {
            push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
              phase: 2,
              order: idx,
              sub_order: 0,
              xml_node_id: st_nid,
              anchor_idx: idx,
              is_start: true,
            })
            push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
              phase: 2,
              order: idx,
              sub_order: 1,
              xml_node_id: end_nid,
              anchor_idx: idx,
              is_start: false,
            })
          } else {
            push_marker_event(markers_by_pos, anchor.end, MarkerEvent::{
              phase: 1,
              order: idx,
              sub_order: 1,
              xml_node_id: end_nid,
              anchor_idx: idx,
              is_start: false,
            })
            push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
              phase: 3,
              order: idx,
              sub_order: 0,
              xml_node_id: st_nid,
              anchor_idx: idx,
              is_start: true,
            })
          }
          total_events += 2
        }
      }
      @model.BookmarkStartOnly
      | @model.BookmarkEndOnly
      | @model.CommentStartOnly
      | @model.CommentEndOnly =>
        if anchor.xml_node_id >= 0 &&
          (include_all_direct || direct_set.contains(anchor.xml_node_id)) {
          if direct_set.contains(anchor.xml_node_id) {
            omitted_marker_ids[anchor.xml_node_id] = true
          }
          let is_st = anchor.kind == @model.BookmarkStartOnly ||
            anchor.kind == @model.CommentStartOnly
          push_marker_event(markers_by_pos, anchor.start, MarkerEvent::{
            phase: 4,
            order: idx,
            sub_order: 0,
            xml_node_id: anchor.xml_node_id,
            anchor_idx: idx,
            is_start: is_st,
          })
          total_events += 1
        }
      @model.TextAnchor => ()
    }
  }
  if omitted_marker_ids.is_empty() && total_events == 0 {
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
fn write_marker_event(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  ev : MarkerEvent,
  w_prefix : String,
  existing_comment_refs : Map[String, Bool],
  deleted_comment_set : Map[String, Bool],
  buf : StringBuilder,
) -> Unit raise @base.CoreError {
  let anchor = p.anchors[ev.anchor_idx]
  if ev.xml_node_id >= 0 {
    let node = doc.nodes()[ev.xml_node_id]
    if is_w(node, "commentRangeStart") || is_w(node, "commentRangeEnd") {
      if attr_ooxml_or_unqualified(node, "id", W_NS) is Some(cid) {
        if deleted_comment_set.contains(cid) {
          return
        }
        buf.write_view(doc.raw_slice(ev.xml_node_id))
        if is_w(node, "commentRangeEnd") && !existing_comment_refs.contains(cid) {
          buf.write_string(
            "<\{w_prefix}r><\{w_prefix}commentReference \{w_prefix}id=\"\{cid}\"/></\{w_prefix}r>",
          )
          existing_comment_refs[cid] = true
        }
        return
      }
    }
    buf.write_view(doc.raw_slice(ev.xml_node_id))
    return
  }
  match anchor.kind {
    @model.Bookmark => {
      let bid = bookmark_id_from_anchor_id(anchor.id).unwrap_or("1")
      if ev.is_start {
        let esc_name = @xml.escape_xml_attr(anchor.name.unwrap_or("bm_\{bid}"))
        buf.write_string(
          "<\{w_prefix}bookmarkStart \{w_prefix}id=\"\{bid}\" \{w_prefix}name=\"\{esc_name}\"/>",
        )
      } else {
        buf.write_string("<\{w_prefix}bookmarkEnd \{w_prefix}id=\"\{bid}\"/>")
      }
    }
    @model.CommentRange => {
      let cid = comment_id_from_anchor_id(anchor.id).unwrap_or("1")
      if deleted_comment_set.contains(cid) {
        return
      }
      if ev.is_start {
        buf.write_string(
          "<\{w_prefix}commentRangeStart \{w_prefix}id=\"\{cid}\"/>",
        )
      } else {
        buf.write_string(
          "<\{w_prefix}commentRangeEnd \{w_prefix}id=\"\{cid}\"/>",
        )
        if !existing_comment_refs.contains(cid) {
          buf.write_string(
            "<\{w_prefix}r><\{w_prefix}commentReference \{w_prefix}id=\"\{cid}\"/></\{w_prefix}r>",
          )
          existing_comment_refs[cid] = true
        }
      }
    }
    _ => ()
  }
}

///|
fn flush_markers_at(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  pos : Int32,
  w_prefix : String,
  existing_comment_refs : Map[String, Bool],
  deleted_comment_set : Map[String, Bool],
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
        write_marker_event(
          doc, p, ev, w_prefix, existing_comment_refs, deleted_comment_set, buf,
        )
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
  p : @model.Paragraph,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  prefix : String,
  xmlns_attr : String,
  rpr_xml : String,
  text : String,
  start_pos : Int32,
  existing_comment_refs : Map[String, Bool],
  deleted_comment_set : Map[String, Bool],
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
    emitted += flush_markers_at(
      doc, p, plan, flushed, cur_pos, prefix, existing_comment_refs, deleted_comment_set,
      buf,
    )
    let split_end = next_marker_strictly_inside(
      plan.marker_positions,
      cur_pos,
      end_pos,
    )
    let chunk_len = split_end - cur_pos
    let chunk = text.unsafe_substring(start=local_i, end=local_i + chunk_len)
    if rpr_xml.is_empty() && p_node_id >= 0 {
      buf.write_string(
        build_run_element_xml_with_context(
          doc, p_node_id, prefix, xmlns_attr, chunk,
        ),
      )
    } else {
      buf.write_string("<\{prefix}r\{xmlns_attr}>\{rpr_xml}")
      append_inline_run_content(
        chunk,
        prefix,
        "",
        seg => {
          let preserve = if needs_xml_space_preserve(seg) {
            " xml:space=\"preserve\""
          } else {
            ""
          }
          let esc = @xml.escape_xml_text(seg)
          buf.write_string("<\{prefix}t\{preserve}>\{esc}</\{prefix}t>")
        },
        buf,
      )
      buf.write_string("</\{prefix}r>")
    }
    local_i += chunk_len
    cur_pos = split_end
  }
  (cur_pos, emitted)
}

///|
fn emit_split_xml_text_run(
  doc : @xml.XmlDocument,
  p : @model.Paragraph,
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
  existing_comment_refs : Map[String, Bool],
  deleted_comment_set : Map[String, Bool],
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
    emitted += flush_markers_at(
      doc, p, plan, flushed, cur_pos, r_prefix, existing_comment_refs, deleted_comment_set,
      buf,
    )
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
  p : @model.Paragraph,
  plan : AnchorPlan,
  flushed : Map[Int32, Bool],
  r_node_id : Int32,
  w_prefix : String,
  run_closing_tag : String,
  rpr_xml : String,
  text : String,
  start_pos : Int32,
  run_piece_emitted : Bool,
  existing_comment_refs : Map[String, Bool],
  deleted_comment_set : Map[String, Bool],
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
    emitted += flush_markers_at(
      doc, p, plan, flushed, cur_pos, w_prefix, existing_comment_refs, deleted_comment_set,
      buf,
    )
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
