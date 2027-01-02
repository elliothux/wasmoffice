///|
/// Pure validation and anchor/span/run relocation helpers for paragraph edits.

///|
fn is_high_surrogate(cu : UInt16) -> Bool {
  cu >= 0xd800 && cu <= 0xdbff
}

///|
fn is_low_surrogate(cu : UInt16) -> Bool {
  cu >= 0xdc00 && cu <= 0xdfff
}

///|
fn is_valid_xml_scalar(code : Int32) -> Bool {
  code == 0x09 ||
  code == 0x0a ||
  code == 0x0d ||
  (code >= 0x20 && code <= 0xd7ff) ||
  (code >= 0xe000 && code <= 0xfffd) ||
  (code >= 0x10000 && code <= 0x10ffff)
}

///|
/// Normalize CRLF (`\r\n`) and standalone CR (`\r`) line endings to canonical LF (`\n`).
///
/// Preserves `\t` and leaves strings without `\r` unchanged (including lone surrogates
/// so `is_valid_xml_text` still rejects them).
fn normalize_line_endings(text : String) -> String {
  let len = text.length()
  let mut has_cr = false
  for i in 0..<len {
    if text[i] == '\r' {
      has_cr = true
      break
    }
  }
  if !has_cr {
    return text
  }
  let buf = StringBuilder(capacity=len)
  let mut seg_start = 0
  let mut i = 0
  while i < len {
    if text[i] == '\r' {
      if i > seg_start {
        buf.write_view(text[seg_start:i])
      }
      buf.write_char('\n')
      if i + 1 < len && text[i + 1] == '\n' {
        i += 2
      } else {
        i += 1
      }
      seg_start = i
    } else {
      i += 1
    }
  }
  if seg_start < len {
    buf.write_view(text[seg_start:len])
  }
  buf.to_string()
}

///|
/// Return whether `text` contains only valid XML 1.0 scalars and well-formed UTF-16 pairs.
pub fn is_valid_xml_text(text : String) -> Bool {
  let len = text.length()
  let mut i = 0
  while i < len {
    let cu = text[i]
    if is_high_surrogate(cu) {
      if i + 1 >= len || !is_low_surrogate(text[i + 1]) {
        return false
      }
      let hi = cu.to_int() - 0xd800
      let lo = text[i + 1].to_int() - 0xdc00
      let scalar = 0x10000 + (hi << 10) + lo
      if !is_valid_xml_scalar(scalar) {
        return false
      }
      i += 2
    } else if is_low_surrogate(cu) {
      return false
    } else {
      if !is_valid_xml_scalar(cu.to_int()) {
        return false
      }
      i += 1
    }
  }
  true
}

///|
fn is_utf16_boundary(text : String, offset : Int32) -> Bool {
  if offset < 0 || offset > text.length() {
    return false
  }
  if offset == 0 || offset == text.length() {
    return true
  }
  !(is_high_surrogate(text[offset - 1]) && is_low_surrogate(text[offset]))
}

///|
fn to_tx_affinity(
  affinity : @model.AnchorAffinity,
) -> @transaction.AnchorAffinity {
  match affinity {
    @model.Before => @transaction.Before
    @model.After => @transaction.After
  }
}

///|
fn edit_overlaps_range(
  edit_start : Int32,
  edit_end : Int32,
  range_start : Int32,
  range_end : Int32,
) -> Bool {
  if edit_start == edit_end {
    // Pure insertion strictly inside a non-empty span overlaps it;
    // inserting at either outer boundary is allowed.
    range_start < edit_start && edit_start < range_end
  } else if range_start == range_end {
    // Deleting/replacing strictly across a zero-length point overlaps it;
    // editing text adjacent to it is allowed.
    edit_start < range_start && range_start < edit_end
  } else {
    edit_start < range_end && edit_end > range_start
  }
}

///|
fn make_text_edit(
  node_id : @base.NodeId,
  start : Int32,
  end : Int32,
  new_text : String,
) -> @transaction.TextEdit {
  if start == end {
    @transaction.Insert(node_id~, offset=start, length=new_text.length())
  } else if new_text.is_empty() {
    @transaction.Delete(node_id~, offset=start, length=end - start)
  } else {
    @transaction.Replace(
      node_id~,
      offset=start,
      deleted_len=end - start,
      inserted_len=new_text.length(),
    )
  }
}

///|
fn relocate_point_offset(
  node_id : @base.NodeId,
  offset : Int32,
  affinity : @model.AnchorAffinity,
  edit : @transaction.TextEdit,
) -> Int32 raise @base.CoreError {
  let anchor = @transaction.TextAnchor::new(
    node_id~,
    offset~,
    affinity=to_tx_affinity(affinity),
    captured_rev=@base.NodeRev::new(1UL),
  )
  @transaction.relocate_anchor(anchor, edit).offset()
}

///|
fn relocate_inline_anchor(
  node_id : @base.NodeId,
  anchor : @model.InlineAnchor,
  edit : @transaction.TextEdit,
  edit_start : Int32,
) -> @model.InlineAnchor raise @base.CoreError {
  let new_start = relocate_point_offset(
    node_id,
    anchor.start,
    anchor.start_affinity,
    edit,
  )
  if anchor.is_point() {
    return anchor.with_offsets(new_start, new_start)
  }
  let new_end = relocate_point_offset(
    node_id,
    anchor.end,
    anchor.end_affinity,
    edit,
  )
  if new_end < new_start {
    anchor.with_offsets(edit_start, edit_start)
  } else {
    anchor.with_offsets(new_start, new_end)
  }
}

///|
fn relocate_protected_span(
  node_id : @base.NodeId,
  span : @model.ProtectedSpan,
  edit : @transaction.TextEdit,
) -> @model.ProtectedSpan raise @base.CoreError {
  if span.is_point() {
    let next = relocate_point_offset(node_id, span.start, span.affinity, edit)
    return span.with_offsets(next, next)
  }
  let new_start = relocate_point_offset(node_id, span.start, @model.After, edit)
  let new_end = relocate_point_offset(node_id, span.end, @model.Before, edit)
  span.with_offsets(new_start, new_end)
}

///|
fn check_edit_against_spans_and_anchors(
  paragraph : @model.Paragraph,
  start : Int32,
  end : Int32,
  edit : @transaction.TextEdit,
) -> Unit raise @base.CoreError {
  for span in paragraph.protected_spans {
    if edit_overlaps_range(start, end, span.start, span.end) {
      raise @base.UnsupportedConstruct(
        reason="edit [\{start}, \{end}) overlaps protected L3 span '\{span.label}' [\{span.start}, \{span.end})",
      )
    }
  }
  for anchor in paragraph.anchors {
    if !anchor.migratable {
      if edit_overlaps_range(start, end, anchor.start, anchor.end) {
        raise @base.UnsupportedConstruct(
          reason="edit [\{start}, \{end}) overlaps non-migratable anchor '\{anchor.id}'",
        )
      }
      let relocated = relocate_inline_anchor(paragraph.id, anchor, edit, start)
      if relocated.start != anchor.start || relocated.end != anchor.end {
        raise @base.UnsupportedConstruct(
          reason="edit [\{start}, \{end}) cannot relocate non-migratable anchor '\{anchor.id}'",
        )
      }
    }
  }
  for slice in paragraph.runs {
    if !slice.is_editable() &&
      edit_overlaps_range(start, end, slice.start, slice.end) {
      raise @base.UnsupportedConstruct(
        reason="edit [\{start}, \{end}) overlaps non-editable run [\{slice.start}, \{slice.end})",
      )
    }
  }
}

///|
fn pick_insert_xml_offset(paragraph : @model.Paragraph, start : Int32) -> Int32 {
  let mut before_offset : Int32? = None
  for span in paragraph.protected_spans {
    if span.end == start && span.after_xml_offset >= 0 {
      return span.after_xml_offset
    }
    if span.start == start &&
      span.before_xml_offset >= 0 &&
      before_offset is None {
      before_offset = Some(span.before_xml_offset)
    }
  }
  match before_offset {
    Some(off) => off
    None =>
      if start == 0 && paragraph.insert_start_offset >= 0 {
        paragraph.insert_start_offset
      } else {
        paragraph.insert_end_offset
      }
  }
}

///|
fn pick_insert_origin(
  paragraph : @model.Paragraph,
  start : Int32,
  must_go_after_left : Bool,
  must_go_before_right : Bool,
) -> (@model.RunSliceOrigin, Int32) {
  let mut right_in_run : (@model.RunSliceOrigin, Int32)? = None
  for span in paragraph.protected_spans {
    if span.run_xml_id < 0 {
      continue
    }
    if !must_go_after_left && span.end == start && span.in_run_after_offset >= 0 {
      return (
        @model.InsertedInRun(
          run_xml_id=span.run_xml_id,
          offset=span.in_run_after_offset,
        ),
        span.container_xml_id,
      )
    }
    if !must_go_before_right &&
      span.start == start &&
      span.in_run_before_offset >= 0 &&
      right_in_run is None {
      right_in_run = Some(
        (
          @model.InsertedInRun(
            run_xml_id=span.run_xml_id,
            offset=span.in_run_before_offset,
          ),
          span.container_xml_id,
        ),
      )
    }
  }
  match right_in_run {
    Some(choice) => choice
    None =>
      (@model.InsertedAt(offset=pick_insert_xml_offset(paragraph, start)), -1)
  }
}

///|
fn splice_string(
  text : String,
  start : Int32,
  end : Int32,
  repl : String,
) -> String {
  let prefix = if start > 0 {
    text.unsafe_substring(start=0, end=start)
  } else {
    ""
  }
  let suffix = if end < text.length() {
    text.unsafe_substring(start=end, end=text.length())
  } else {
    ""
  }
  prefix + repl + suffix
}

///|
fn update_runs_for_replace(
  paragraph : @model.Paragraph,
  start : Int32,
  end : Int32,
  new_text : String,
) -> ReadOnlyArray[@model.RunSlice] raise @base.CoreError {
  let runs = paragraph.runs
  let delta = new_text.length() - (end - start)
  if runs.is_empty() {
    if new_text.is_empty() || paragraph.xml_node_id < 0 {
      return ReadOnlyArray::from_array([])
    }
    let off = pick_insert_xml_offset(paragraph, start)
    let inserted = @model.RunSlice::new(
      start=0,
      end=new_text.length(),
      text=new_text,
      origin=@model.InsertedAt(offset=off),
      modified=true,
    )
    return ReadOnlyArray::from_array([inserted])
  }
  if start == end {
    if new_text.is_empty() {
      return runs
    }
    let mut chosen = -1
    for i in 0..<runs.length() {
      let r = runs[i]
      if r.is_editable() && r.start < start && start < r.end {
        chosen = i
        break
      }
    }
    let mut must_go_after_left = false
    let mut must_go_before_right = false
    if chosen < 0 {
      for anchor in paragraph.anchors {
        if !anchor.xml_direct_child || anchor.xml_node_id < 0 {
          continue
        }
        if anchor.end == start && anchor.end_affinity == @model.Before {
          must_go_after_left = true
        }
        if anchor.start == start && anchor.start_affinity == @model.After {
          must_go_before_right = true
        }
      }
      let mut left_direct = -1
      let mut left_nested = -1
      let mut right_direct = -1
      let mut right_nested = -1
      for i in 0..<runs.length() {
        let r = runs[i]
        if !r.is_editable() {
          continue
        }
        let nested_blocked = r.container_xml_id >= 0 &&
          (
            (r.end == start && must_go_after_left) ||
            (r.start == start && must_go_before_right)
          )
        if nested_blocked {
          continue
        }
        if r.end == start {
          if r.container_xml_id < 0 {
            if left_direct < 0 {
              left_direct = i
            }
          } else if left_nested < 0 {
            left_nested = i
          }
        }
        if r.start == start {
          if r.container_xml_id < 0 {
            if right_direct < 0 {
              right_direct = i
            }
          } else if right_nested < 0 {
            right_nested = i
          }
        }
      }
      if left_direct >= 0 {
        chosen = left_direct
      } else if right_direct >= 0 {
        chosen = right_direct
      } else if left_nested >= 0 {
        chosen = left_nested
      } else if right_nested >= 0 {
        chosen = right_nested
      }
    }
    let out : Array[@model.RunSlice] = Array(capacity=runs.length() + 1)
    if chosen >= 0 {
      for i in 0..<runs.length() {
        let r = runs[i]
        if i == chosen {
          let local_pos = start - r.start
          let next_text = splice_string(r.text, local_pos, local_pos, new_text)
          out.push(
            @model.RunSlice::new(
              start=r.start,
              end=r.end + new_text.length(),
              text=next_text,
              origin=r.origin,
              rpr_node_id=r.rpr_node_id,
              container_xml_id=r.container_xml_id,
              modified=true,
              format=r.format,
              format_dirty=r.format_dirty,
            ),
          )
        } else if i > chosen {
          out.push(
            @model.RunSlice::new(
              start=r.start + new_text.length(),
              end=r.end + new_text.length(),
              text=r.text,
              origin=r.origin,
              rpr_node_id=r.rpr_node_id,
              container_xml_id=r.container_xml_id,
              modified=r.modified,
              format=r.format,
              format_dirty=r.format_dirty,
            ),
          )
        } else {
          out.push(r)
        }
      }
      return ReadOnlyArray::from_array(out)
    }
    let (origin, container_xml_id) = pick_insert_origin(
      paragraph, start, must_go_after_left, must_go_before_right,
    )
    let inserted = @model.RunSlice::new(
      start~,
      end=start + new_text.length(),
      text=new_text,
      origin~,
      container_xml_id~,
      modified=true,
    )
    let mut emitted = false
    for r in runs {
      if !emitted && r.start >= start {
        out.push(inserted)
        emitted = true
      }
      if emitted {
        out.push(
          @model.RunSlice::new(
            start=r.start + new_text.length(),
            end=r.end + new_text.length(),
            text=r.text,
            origin=r.origin,
            rpr_node_id=r.rpr_node_id,
            container_xml_id=r.container_xml_id,
            modified=r.modified,
            format=r.format,
            format_dirty=r.format_dirty,
          ),
        )
      } else {
        out.push(r)
      }
    }
    if !emitted {
      out.push(inserted)
    }
    return ReadOnlyArray::from_array(out)
  }
  let out : Array[@model.RunSlice] = Array(capacity=runs.length())
  let mut placed = false
  let mut cursor = start + new_text.length()
  for r in runs {
    if r.end <= start {
      out.push(r)
    } else if r.start >= end {
      out.push(
        @model.RunSlice::new(
          start=r.start + delta,
          end=r.end + delta,
          text=r.text,
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=r.modified,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
    } else if !r.is_editable() {
      raise @base.UnsupportedConstruct(
        reason="edit [\{start}, \{end}) overlaps non-editable run [\{r.start}, \{r.end})",
      )
    } else if !placed {
      let prefix_end = start - r.start
      let prefix = if prefix_end > 0 {
        r.text.unsafe_substring(start=0, end=prefix_end)
      } else {
        ""
      }
      let suffix = if r.end > end {
        r.text.unsafe_substring(start=end - r.start, end=r.text.length())
      } else {
        ""
      }
      let updated = prefix + new_text + suffix
      out.push(
        @model.RunSlice::new(
          start=r.start,
          end=r.start + updated.length(),
          text=updated,
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=true,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
      cursor = start + new_text.length() + suffix.length()
      placed = true
    } else {
      let suffix = if r.end > end {
        r.text.unsafe_substring(start=end - r.start, end=r.text.length())
      } else {
        ""
      }
      out.push(
        @model.RunSlice::new(
          start=cursor,
          end=cursor + suffix.length(),
          text=suffix,
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=true,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
      cursor = cursor + suffix.length()
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn check_anchor_serializability(
  updated_runs : ReadOnlyArray[@model.RunSlice],
  next_anchors : Array[@model.InlineAnchor],
  next_spans : Array[@model.ProtectedSpan],
) -> Unit raise @base.CoreError {
  let container_spans : Map[Int32, (Int32, Int32)] = Map([])
  for slice in updated_runs {
    if slice.container_xml_id >= 0 {
      match container_spans.get(slice.container_xml_id) {
        Some((c_start, c_end)) => {
          let next_start = if slice.start < c_start {
            slice.start
          } else {
            c_start
          }
          let next_end = if slice.end > c_end { slice.end } else { c_end }
          container_spans[slice.container_xml_id] = (next_start, next_end)
        }
        None =>
          container_spans[slice.container_xml_id] = (slice.start, slice.end)
      }
    }
  }
  let run_spans : Map[Int32, (Int32, Int32)] = Map([])
  for span in next_spans {
    if span.run_xml_id >= 0 {
      match run_spans.get(span.run_xml_id) {
        Some((r_start, r_end)) => {
          let next_start = if span.start < r_start {
            span.start
          } else {
            r_start
          }
          let next_end = if span.end > r_end { span.end } else { r_end }
          run_spans[span.run_xml_id] = (next_start, next_end)
        }
        None => run_spans[span.run_xml_id] = (span.start, span.end)
      }
    }
  }
  if container_spans.is_empty() && run_spans.is_empty() {
    return
  }
  if !container_spans.is_empty() {
    for anchor in next_anchors {
      if !anchor.xml_direct_child || anchor.xml_node_id < 0 {
        continue
      }
      for _, span in container_spans {
        let (c_start, c_end) = span
        if c_start < anchor.start && anchor.start < c_end {
          raise @base.UnsupportedConstruct(
            reason="anchor_boundary_in_nested_container: anchor '\{anchor.id}' cannot be serialized inside nested container at offset \{anchor.start}",
          )
        }
        if c_start < anchor.end && anchor.end < c_end {
          raise @base.UnsupportedConstruct(
            reason="anchor_boundary_in_nested_container: anchor '\{anchor.id}' cannot be serialized inside nested container at offset \{anchor.end}",
          )
        }
      }
    }
  }
  for slice in updated_runs {
    match slice.origin {
      @model.InsertedAt(..) if !slice.text.is_empty() => {
        for cid, span in container_spans {
          let (c_start, c_end) = span
          if (c_start < slice.start && slice.start < c_end) ||
            (c_start < slice.end && slice.end < c_end) {
            raise @base.UnsupportedConstruct(
              reason="inserted_run_in_nested_container: inserted text [\{slice.start}, \{slice.end}) cannot be serialized inside nested container \{cid} [\{c_start}, \{c_end})",
            )
          }
        }
        for rid, span in run_spans {
          let (r_start, r_end) = span
          if r_start < slice.start && slice.start < r_end {
            raise @base.UnsupportedConstruct(
              reason="inserted_run_in_existing_run: inserted text [\{slice.start}, \{slice.end}) cannot be serialized as paragraph-level InsertedAt inside run \{rid} [\{r_start}, \{r_end})",
            )
          }
        }
      }
      _ => ()
    }
  }
}

///|
priv struct DigestHasher {
  mut h1 : UInt64
  mut h2 : UInt64
}

///|
fn DigestHasher::new() -> DigestHasher {
  { h1: 0xcbf29ce484222325UL, h2: 0x100000001b3UL ^ 0x9e3779b97f4a7c15UL, }
}

///|
fn DigestHasher::write_byte(self : DigestHasher, b : UInt64) -> Unit {
  self.h1 = (self.h1 ^ b) * 0x100000001b3UL
  self.h2 = (self.h2 ^ (b + 0x51UL)) * 0x100000001f3UL
}

///|
fn DigestHasher::write_u64(self : DigestHasher, v : UInt64) -> Unit {
  for shift in [0, 8, 16, 24, 32, 40, 48, 56] {
    self.write_byte((v >> shift) & 0xffUL)
  }
}

///|
fn DigestHasher::write_int(self : DigestHasher, v : Int32) -> Unit {
  self.write_u64(v.reinterpret_as_uint().to_uint64())
}

///|
fn DigestHasher::write_bool(self : DigestHasher, v : Bool) -> Unit {
  self.write_byte(if v { 1UL } else { 0UL })
}

///|
fn DigestHasher::write_string(self : DigestHasher, s : String) -> Unit {
  self.write_int(s.length())
  for i in 0..<s.length() {
    let cu = s[i].to_uint64()
    self.write_byte(cu & 0xffUL)
    self.write_byte((cu >> 8) & 0xffUL)
  }
}

///|
fn DigestHasher::write_opt_string(self : DigestHasher, s : String?) -> Unit {
  match s {
    Some(v) => {
      self.write_bool(true)
      self.write_string(v)
    }
    None => self.write_bool(false)
  }
}

///|
fn hex_u64(v : UInt64) -> String {
  let buf = StringBuilder()
  let mut shift = 60
  while shift >= 0 {
    let n = ((v >> shift) & 0xfUL).to_int()
    let ch = if n < 10 {
      ('0'.to_int() + n).unsafe_to_char()
    } else {
      ('a'.to_int() + (n - 10)).unsafe_to_char()
    }
    buf.write_char(ch)
    shift -= 4
  }
  buf.to_string()
}

///|
fn DigestHasher::finish(self : DigestHasher) -> String {
  hex_u64(self.h1) + hex_u64(self.h2)
}

///|
fn anchor_kind_tag(kind : @model.InlineAnchorKind) -> Int32 {
  match kind {
    @model.Bookmark => 1
    @model.BookmarkStartOnly => 2
    @model.BookmarkEndOnly => 3
    @model.CommentRange => 4
    @model.CommentStartOnly => 5
    @model.CommentEndOnly => 6
    @model.TextAnchor => 7
  }
}

///|
fn span_kind_tag(kind : @model.ProtectedSpanKind) -> Int32 {
  match kind {
    @model.Field => 1
    @model.Citation => 2
    @model.Bibliography => 3
    @model.Toc => 4
    @model.PageNumber => 5
    @model.ContentControl => 6
    @model.Math => 7
    @model.Drawing => 8
    @model.AlternateContent => 9
    @model.Revision => 10
    @model.PermissionRange => 13
    @model.InlineObject => 11
    @model.UnknownExtension => 12
  }
}

///|
fn DigestHasher::write_anchor(
  self : DigestHasher,
  anchor : @model.InlineAnchor,
) -> Unit {
  self.write_string(anchor.id)
  self.write_int(anchor_kind_tag(anchor.kind))
  self.write_opt_string(anchor.name)
  self.write_int(anchor.start)
  self.write_int(anchor.end)
  self.write_bool(anchor.migratable)
  self.write_int(anchor.xml_node_id)
  self.write_int(anchor.end_xml_node_id)
  self.write_bool(anchor.xml_direct_child)
}

///|
fn compute_initial_state_digest(state : @model.DocumentState) -> String {
  let h = DigestHasher::new()
  h.write_string("doc-init-v1")
  let prot = state.protection()
  h.write_bool(prot.signed)
  h.write_bool(prot.document_protected)
  h.write_opt_string(prot.edit_restriction)
  h.write_opt_string(prot.reason)
  let resources = state.resources()
  h.write_int(resources.length())
  for r in resources {
    h.write_u64(r.id().value())
    h.write_string(r.content_digest())
    h.write_int(r.byte_length())
  }
  let paragraphs = state.to_array()
  h.write_int(paragraphs.length())
  for p in paragraphs {
    h.write_u64(p.id.value())
    h.write_int(p.xml_node_id)
    h.write_opt_string(p.style_id)
    h.write_opt_string(p.readonly_reason)
    h.write_string(p.text)
    h.write_int(p.anchors.length())
    for a in p.anchors {
      h.write_anchor(a)
    }
    h.write_int(p.protected_spans.length())
    for sp in p.protected_spans {
      h.write_int(span_kind_tag(sp.kind))
      h.write_string(sp.label)
      h.write_int(sp.start)
      h.write_int(sp.end)
      h.write_int(sp.xml_node_id)
    }
  }
  h.finish()
}

///|
fn compute_replace_delta_digest(
  paragraph_id : @base.NodeId,
  start_utf16 : Int32,
  end_utf16 : Int32,
  new_text : String,
  relocated_anchors : Array[@model.InlineAnchor],
) -> String {
  let h = DigestHasher::new()
  h.write_string("doc-replace-v1")
  h.write_u64(paragraph_id.value())
  h.write_int(start_utf16)
  h.write_int(end_utf16)
  h.write_string(new_text)
  h.write_int(relocated_anchors.length())
  for a in relocated_anchors {
    h.write_anchor(a)
  }
  h.finish()
}

///|
fn compute_attach_anchor_digest(
  paragraph_id : @base.NodeId,
  anchor : @model.InlineAnchor,
) -> String {
  let h = DigestHasher::new()
  h.write_string("doc-attach-anchor-v1")
  h.write_u64(paragraph_id.value())
  h.write_anchor(anchor)
  h.finish()
}

///|
fn utf16_bytes_delta(
  text : String,
  budget : @base.Budget,
) -> Int32 raise @base.CoreError {
  if text.length() > 0x3fffffff {
    raise @base.BudgetExceeded(
      kind="bytes",
      actual=0x7fffffff,
      limit=budget.max_bytes(),
    )
  }
  text.length() * 2
}
