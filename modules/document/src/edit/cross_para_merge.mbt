///|
/// Atomic cross-paragraph replacement, paragraph style, list numbering, and
/// run formatting operations for `DocumentSession`.

///|
fn is_hex_digit(cu : UInt16) -> Bool {
  (cu >= '0' && cu <= '9') ||
  (cu >= 'a' && cu <= 'f') ||
  (cu >= 'A' && cu <= 'F')
}

///|
fn normalize_color_hex(raw : String) -> String raise @base.CoreError {
  let trimmed = raw.trim().to_owned()
  if trimmed.to_lower() == "auto" {
    return "auto"
  }
  let body = if trimmed.has_prefix("#") {
    trimmed.unsafe_substring(start=1, end=trimmed.length())
  } else {
    trimmed
  }
  guard body.length() == 6 else {
    raise @base.InvalidTarget(
      reason="color_hex must be 'auto' or 6 hex digits, got '\{raw}'",
    )
  }
  for i in 0..<6 {
    guard is_hex_digit(body[i]) else {
      raise @base.InvalidTarget(
        reason="invalid hex digit in color_hex '\{raw}'",
      )
    }
  }
  body.to_upper()
}

///|
fn paragraph_has_full_permission_lock(p : @model.Paragraph) -> Bool {
  for span in p.protected_spans {
    if span.kind == @model.PermissionRange {
      if p.text.is_empty() || (span.start <= 0 && span.end >= p.text.length()) {
        return true
      }
    }
  }
  false
}

///|
fn paragraph_container_key(
  state : @model.DocumentState,
  pid : @base.NodeId,
) -> (UInt64, Int32, Int32)? {
  for tbl in state.tables() {
    for ri in 0..<tbl.rows.length() {
      let row = tbl.rows[ri]
      for ci in 0..<row.cells.length() {
        for cpid in row.cells[ci].paragraph_ids {
          if cpid == pid {
            return Some((tbl.id.value(), ri, ci))
          }
        }
      }
    }
  }
  None
}

///|
fn check_cross_para_protected(
  p : @model.Paragraph,
  del_start : Int32,
  del_end : Int32,
) -> Unit raise @base.CoreError {
  if p.readonly_reason is Some(reason) {
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
  }
  for span in p.protected_spans {
    if span.kind == @model.InlineObject && span.label == "w:commentReference" {
      continue
    }
    if edit_overlaps_range(del_start, del_end, span.start, span.end) {
      raise @base.UnsupportedConstruct(
        reason="cross-paragraph edit overlaps protected span '\{span.label}'",
      )
    }
  }
  for slice in p.runs {
    if !slice.is_editable() &&
      edit_overlaps_range(del_start, del_end, slice.start, slice.end) {
      raise @base.UnsupportedConstruct(
        reason="cross-paragraph edit overlaps non-editable run",
      )
    }
  }
  for anchor in p.anchors {
    if !anchor.migratable &&
      edit_overlaps_range(del_start, del_end, anchor.start, anchor.end) {
      raise @base.UnsupportedConstruct(
        reason="cross-paragraph edit overlaps non-migratable anchor '\{anchor.id}'",
      )
    }
  }
}

///|
fn anchor_numeric_suffix(id : String, prefix : String) -> String? {
  if id.has_prefix(prefix) {
    let tail = id.unsafe_substring(start=prefix.length(), end=id.length())
    if !tail.is_empty() {
      return Some(tail)
    }
  }
  None
}

///|
fn split_prefix_runs(
  runs : ReadOnlyArray[@model.RunSlice],
  cutoff : Int32,
) -> Array[@model.RunSlice] raise @base.CoreError {
  let out : Array[@model.RunSlice] = []
  for r in runs {
    if r.end <= cutoff {
      out.push(r)
    } else if r.start < cutoff {
      let keep_len = cutoff - r.start
      out.push(
        @model.RunSlice::new(
          start=r.start,
          end=cutoff,
          text=r.text.unsafe_substring(start=0, end=keep_len),
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=true,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
    }
  }
  out
}

///|
fn split_suffix_runs(
  runs : ReadOnlyArray[@model.RunSlice],
  start_cut : Int32,
  shift : Int32,
) -> Array[@model.RunSlice] raise @base.CoreError {
  let out : Array[@model.RunSlice] = []
  for r in runs {
    if r.end <= start_cut {
      continue
    }
    if r.start >= start_cut {
      out.push(
        @model.RunSlice::new(
          start=r.start + shift,
          end=r.end + shift,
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
      let local_start = start_cut - r.start
      let kept = r.text.unsafe_substring(start=local_start, end=r.text.length())
      out.push(
        @model.RunSlice::new(
          start=start_cut + shift,
          end=r.end + shift,
          text=kept,
          origin=r.origin,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=r.container_xml_id,
          modified=true,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
    }
  }
  out
}

///|
fn collect_comment_id_from_anchor(
  anchor : @model.InlineAnchor,
  out : Map[String, Bool],
) -> Unit {
  if anchor_numeric_suffix(anchor.id, "comment:") is Some(cid) {
    out[cid] = true
  } else if anchor_numeric_suffix(anchor.id, "comment-start:") is Some(cid) {
    out[cid] = true
  } else if anchor_numeric_suffix(anchor.id, "comment-end:") is Some(cid) {
    out[cid] = true
  }
}

///|
fn merge_cross_para_anchors(
  start_para : @model.Paragraph,
  start_offset : Int32,
  middle_paras : Array[@model.Paragraph],
  end_para : @model.Paragraph,
  end_offset : Int32,
  repl_len : Int32,
  removed_comment_ids : Map[String, Bool],
) -> ReadOnlyArray[@model.InlineAnchor] raise @base.CoreError {
  let shift = start_offset + repl_len - end_offset
  let surviving_prefix : Array[@model.InlineAnchor] = []
  let open_bm_starts : Map[String, Int32] = Map([])
  let open_cm_starts : Map[String, Int32] = Map([])
  let deleted_bm_starts : Map[String, Bool] = Map([])
  let deleted_bm_ends : Map[String, Bool] = Map([])
  let deleted_cm_starts : Map[String, Bool] = Map([])
  let deleted_cm_ends : Map[String, Bool] = Map([])
  for a in start_para.anchors {
    match a.kind {
      @model.Bookmark | @model.CommentRange =>
        if a.end <= start_offset {
          surviving_prefix.push(a)
        } else if a.start < start_offset {
          surviving_prefix.push(a.with_offsets(a.start, start_offset))
        } else {
          collect_comment_id_from_anchor(a, removed_comment_ids)
        }
      @model.BookmarkStartOnly =>
        if a.start <= start_offset {
          if anchor_numeric_suffix(a.id, "bookmark-start:") is Some(num) {
            open_bm_starts[num] = surviving_prefix.length()
          }
          surviving_prefix.push(a)
        } else if anchor_numeric_suffix(a.id, "bookmark-start:") is Some(num) {
          deleted_bm_starts[num] = true
        }
      @model.CommentStartOnly =>
        if a.start <= start_offset {
          if anchor_numeric_suffix(a.id, "comment-start:") is Some(num) {
            open_cm_starts[num] = surviving_prefix.length()
          }
          surviving_prefix.push(a)
        } else if anchor_numeric_suffix(a.id, "comment-start:") is Some(num) {
          deleted_cm_starts[num] = true
          removed_comment_ids[num] = true
        }
      @model.BookmarkEndOnly =>
        if a.end <= start_offset {
          surviving_prefix.push(a)
        } else if anchor_numeric_suffix(a.id, "bookmark-end:") is Some(num) {
          deleted_bm_ends[num] = true
        }
      @model.CommentEndOnly =>
        if a.end <= start_offset {
          surviving_prefix.push(a)
        } else if anchor_numeric_suffix(a.id, "comment-end:") is Some(num) {
          deleted_cm_ends[num] = true
          removed_comment_ids[num] = true
        }
      @model.TextAnchor =>
        if a.end <= start_offset {
          surviving_prefix.push(a)
        } else if a.start < start_offset {
          surviving_prefix.push(a.with_offsets(a.start, start_offset))
        }
    }
  }
  for mid in middle_paras {
    for a in mid.anchors {
      collect_comment_id_from_anchor(a, removed_comment_ids)
      match a.kind {
        @model.BookmarkStartOnly =>
          if anchor_numeric_suffix(a.id, "bookmark-start:") is Some(num) {
            deleted_bm_starts[num] = true
          }
        @model.BookmarkEndOnly =>
          if anchor_numeric_suffix(a.id, "bookmark-end:") is Some(num) {
            deleted_bm_ends[num] = true
          }
        @model.CommentStartOnly =>
          if anchor_numeric_suffix(a.id, "comment-start:") is Some(num) {
            deleted_cm_starts[num] = true
          }
        @model.CommentEndOnly =>
          if anchor_numeric_suffix(a.id, "comment-end:") is Some(num) {
            deleted_cm_ends[num] = true
          }
        _ => ()
      }
    }
  }
  let suffix_out : Array[@model.InlineAnchor] = []
  for a in end_para.anchors {
    match a.kind {
      @model.Bookmark | @model.CommentRange =>
        if a.start >= end_offset {
          suffix_out.push(a.with_offsets(a.start + shift, a.end + shift))
        } else if a.end > end_offset {
          suffix_out.push(
            a.with_offsets(start_offset + repl_len, a.end + shift),
          )
        } else {
          collect_comment_id_from_anchor(a, removed_comment_ids)
        }
      @model.BookmarkEndOnly =>
        if a.start >= end_offset {
          let new_end = a.end + shift
          match anchor_numeric_suffix(a.id, "bookmark-end:") {
            Some(num) =>
              match open_bm_starts.get(num) {
                Some(idx) => {
                  let st = surviving_prefix[idx]
                  surviving_prefix[idx] = @model.InlineAnchor::new(
                    id="bookmark:\{num}",
                    kind=@model.Bookmark,
                    name=st.name,
                    start=st.start,
                    end=new_end,
                    start_affinity=@model.After,
                    end_affinity=@model.Before,
                    migratable=st.migratable && a.migratable,
                    xml_node_id=st.xml_node_id,
                    end_xml_node_id=a.xml_node_id,
                    xml_direct_child=st.xml_direct_child && a.xml_direct_child,
                  )
                  open_bm_starts.remove(num)
                }
                None =>
                  if !deleted_bm_starts.contains(num) {
                    suffix_out.push(a.with_offsets(new_end, new_end))
                  }
              }
            None => suffix_out.push(a.with_offsets(new_end, new_end))
          }
        } else if anchor_numeric_suffix(a.id, "bookmark-end:") is Some(num) {
          deleted_bm_ends[num] = true
        }
      @model.CommentEndOnly =>
        if a.start >= end_offset {
          let new_end = a.end + shift
          match anchor_numeric_suffix(a.id, "comment-end:") {
            Some(num) =>
              match open_cm_starts.get(num) {
                Some(idx) => {
                  let st = surviving_prefix[idx]
                  surviving_prefix[idx] = @model.InlineAnchor::new(
                    id="comment:\{num}",
                    kind=@model.CommentRange,
                    start=st.start,
                    end=new_end,
                    start_affinity=@model.After,
                    end_affinity=@model.Before,
                    migratable=st.migratable && a.migratable,
                    xml_node_id=st.xml_node_id,
                    end_xml_node_id=a.xml_node_id,
                    xml_direct_child=st.xml_direct_child && a.xml_direct_child,
                  )
                  open_cm_starts.remove(num)
                }
                None =>
                  if deleted_cm_starts.contains(num) {
                    removed_comment_ids[num] = true
                  } else {
                    suffix_out.push(a.with_offsets(new_end, new_end))
                  }
              }
            None => suffix_out.push(a.with_offsets(new_end, new_end))
          }
        } else if anchor_numeric_suffix(a.id, "comment-end:") is Some(num) {
          deleted_cm_ends[num] = true
          removed_comment_ids[num] = true
        }
      @model.BookmarkStartOnly =>
        if a.start >= end_offset {
          suffix_out.push(a.with_offsets(a.start + shift, a.end + shift))
        } else if anchor_numeric_suffix(a.id, "bookmark-start:") is Some(num) {
          deleted_bm_starts[num] = true
        }
      @model.CommentStartOnly =>
        if a.start >= end_offset {
          suffix_out.push(a.with_offsets(a.start + shift, a.end + shift))
        } else if anchor_numeric_suffix(a.id, "comment-start:") is Some(num) {
          deleted_cm_starts[num] = true
          removed_comment_ids[num] = true
        }
      @model.TextAnchor =>
        if a.start >= end_offset {
          suffix_out.push(a.with_offsets(a.start + shift, a.end + shift))
        } else if a.end > end_offset {
          suffix_out.push(
            a.with_offsets(start_offset + repl_len, a.end + shift),
          )
        }
    }
  }
  let drop_prefix : Map[Int32, Bool] = Map([])
  for num, idx in open_bm_starts {
    if deleted_bm_ends.contains(num) {
      drop_prefix[idx] = true
    }
  }
  for num, idx in open_cm_starts {
    if deleted_cm_ends.contains(num) {
      drop_prefix[idx] = true
      removed_comment_ids[num] = true
    }
  }
  let final_anchors : Array[@model.InlineAnchor] = []
  for i in 0..<surviving_prefix.length() {
    if !drop_prefix.contains(i) {
      final_anchors.push(surviving_prefix[i])
    }
  }
  for a in suffix_out {
    final_anchors.push(a)
  }
  ReadOnlyArray::from_array(final_anchors)
}

///|
fn merge_cross_para_spans(
  start_para : @model.Paragraph,
  start_offset : Int32,
  end_para : @model.Paragraph,
  end_offset : Int32,
  repl_len : Int32,
) -> ReadOnlyArray[@model.ProtectedSpan] raise @base.CoreError {
  let shift = start_offset + repl_len - end_offset
  let out : Array[@model.ProtectedSpan] = []
  for sp in start_para.protected_spans {
    if sp.end < start_offset ||
      (sp.end == start_offset && !sp.is_point()) ||
      (sp.is_point() && sp.start < start_offset) {
      out.push(sp)
    } else if sp.is_point() && sp.start == start_offset {
      out.push(sp)
    }
  }
  for sp in end_para.protected_spans {
    if sp.start > end_offset ||
      (sp.start == end_offset && !sp.is_point()) ||
      (sp.is_point() && sp.start >= end_offset) {
      out.push(sp.with_offsets(sp.start + shift, sp.end + shift))
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn remove_paras_from_snapshot(
  snap : @model.DocLayoutSnapshot?,
  removed : Map[UInt64, Bool],
) -> @model.DocLayoutSnapshot? {
  match snap {
    None => None
    Some(s) => {
      let next_blocks : Array[@model.DocBodyBlock] = []
      for blk in s.body_blocks {
        match blk {
          @model.ParagraphRef(pid) =>
            if !removed.contains(pid.value()) {
              next_blocks.push(blk)
            }
          _ => next_blocks.push(blk)
        }
      }
      Some({ ..s, body_blocks: ReadOnlyArray::from_array(next_blocks), })
    }
  }
}

///|
fn apply_replace_cross_paragraph_to_state(
  state : @model.DocumentState,
  start_para_id : @base.NodeId,
  start_offset : Int32,
  end_para_id : @base.NodeId,
  end_offset : Int32,
  raw_replacement : String,
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.locate_paragraph(start_para_id) is Some(start_rank) else {
    raise @base.InvalidTarget(
      reason="start paragraph not found: \{start_para_id.value()}",
    )
  }
  guard state.locate_paragraph(end_para_id) is Some(end_rank) else {
    raise @base.InvalidTarget(
      reason="end paragraph not found: \{end_para_id.value()}",
    )
  }
  guard end_rank >= start_rank else {
    raise @base.InvalidTarget(reason="end paragraph precedes start paragraph")
  }
  if start_para_id == end_para_id {
    return apply_replace_text_to_state(
      state, start_para_id, start_offset, end_offset, raw_replacement, next_content_rev,
      budget,
    )
  }
  guard paragraph_container_key(state, start_para_id) ==
    paragraph_container_key(state, end_para_id) else {
    raise @base.UnsupportedConstruct(
      reason="cannot merge paragraphs across table cell or body boundaries",
    )
  }
  let start_para = state.paragraph_at(start_rank).unwrap()
  let end_para = state.paragraph_at(end_rank).unwrap()
  guard start_offset >= 0 && start_offset <= start_para.text.length() else {
    raise @base.OutOfBounds(index=start_offset, len=start_para.text.length())
  }
  guard end_offset >= 0 && end_offset <= end_para.text.length() else {
    raise @base.OutOfBounds(index=end_offset, len=end_para.text.length())
  }
  guard is_utf16_boundary(start_para.text, start_offset) &&
    is_utf16_boundary(end_para.text, end_offset) else {
    raise @base.InvalidTarget(
      reason="cross-paragraph edit splits a UTF-16 surrogate pair",
    )
  }
  let normalized = normalize_line_endings(raw_replacement)
  guard is_valid_xml_text(normalized) else {
    raise @base.InvalidTarget(
      reason="replacement text contains invalid XML 1.0 or UTF-16 characters",
    )
  }
  check_cross_para_protected(start_para, start_offset, start_para.text.length())
  let removed_ids : Map[UInt64, Bool] = Map([])
  let middle_paras : Array[@model.Paragraph] = []
  let mut deleted_xml_ids = state.deleted_para_xml_ids()
  for r in (start_rank + 1)..<end_rank {
    let mid = state.paragraph_at(r).unwrap()
    check_cross_para_protected(mid, 0, mid.text.length())
    removed_ids[mid.id.value()] = true
    middle_paras.push(mid)
    if mid.xml_node_id >= 0 {
      deleted_xml_ids = deleted_xml_ids.insert(mid.xml_node_id, true)
    }
  }
  check_cross_para_protected(end_para, 0, end_offset)
  removed_ids[end_para.id.value()] = true
  if end_para.xml_node_id >= 0 {
    deleted_xml_ids = deleted_xml_ids.insert(end_para.xml_node_id, true)
  }
  let prefix = start_para.text.unsafe_substring(start=0, end=start_offset)
  let suffix = end_para.text.unsafe_substring(
    start=end_offset,
    end=end_para.text.length(),
  )
  let merged_text = prefix + normalized + suffix
  let start_source_runs : ReadOnlyArray[@model.RunSlice] = if start_para.runs.is_empty() &&
    !start_para.text.is_empty() {
    ReadOnlyArray::from_array([
      @model.RunSlice::new(
        start=0,
        end=start_para.text.length(),
        text=start_para.text,
        origin=@model.InsertedAt(offset=start_para.insert_end_offset),
        modified=true,
      ),
    ])
  } else {
    start_para.runs
  }
  let end_source_runs : ReadOnlyArray[@model.RunSlice] = if end_para.runs.is_empty() &&
    !end_para.text.is_empty() {
    ReadOnlyArray::from_array([
      @model.RunSlice::new(
        start=0,
        end=end_para.text.length(),
        text=end_para.text,
        origin=@model.InsertedAt(offset=end_para.insert_end_offset),
        modified=true,
      ),
    ])
  } else {
    end_para.runs
  }
  let merged_runs : Array[@model.RunSlice] = split_prefix_runs(
    start_source_runs, start_offset,
  )
  if !normalized.is_empty() {
    merged_runs.push(
      @model.RunSlice::new(
        start=start_offset,
        end=start_offset + normalized.length(),
        text=normalized,
        origin=@model.InsertedAt(offset=start_para.insert_end_offset),
        modified=true,
      ),
    )
  }
  let shift = start_offset + normalized.length() - end_offset
  for sr in split_suffix_runs(end_source_runs, end_offset, shift) {
    merged_runs.push(sr)
  }
  let removed_comment_ids : Map[String, Bool] = Map([])
  let merged_anchors = merge_cross_para_anchors(
    start_para,
    start_offset,
    middle_paras,
    end_para,
    end_offset,
    normalized.length(),
    removed_comment_ids,
  )
  let merged_spans = merge_cross_para_spans(
    start_para,
    start_offset,
    end_para,
    end_offset,
    normalized.length(),
  )
  let updated_start = start_para.with_merge(
    content_rev=next_content_rev,
    text=merged_text,
    runs=ReadOnlyArray::from_array(merged_runs),
    anchors=merged_anchors,
    protected_spans=merged_spans,
  )
  let existing_entry = state.paragraphs().get_by_id(start_para_id).unwrap()
  let mut next_seq = state
    .paragraphs()
    .update_by_id(
      start_para_id,
      existing_entry.rev.next(),
      merged_text.length(),
      updated_start,
    )
  let delete_count = end_rank - start_rank
  let (after_del, _) = next_seq.delete_range(start_rank + 1, delete_count)
  next_seq = after_del
  let (dp0, dc0) = state.dirty_state()
  let (dp1, dc1) = @model.mark_dirty_pair(dp0, dc0, start_para_id)
  let mut dp = dp1
  let mut dc = dc1
  for r in (start_rank + 1)..<=end_rank {
    let rid = state.paragraph_at(r).unwrap().id
    let (ndp, ndc) = @model.unmark_dirty_pair(dp, dc, rid)
    dp = ndp
    dc = ndc
  }
  let next_revs : Array[@model.RevisionModel] = []
  for rev in state.revisions() {
    if !removed_ids.contains(rev.paragraph_id.value()) {
      next_revs.push(rev)
    }
  }
  let (next_added_comments, next_deleted_comment_ids) = prune_orphaned_comments(
    state, next_seq, removed_comment_ids,
  )
  let next_snap = remove_paras_from_snapshot(
    state.layout_snapshot(),
    removed_ids,
  )
  let raw_next = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([start_para_id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
    layout_snapshot=next_snap,
    revisions=ReadOnlyArray::from_array(next_revs),
    added_comments=next_added_comments,
    deleted_comment_ids=next_deleted_comment_ids,
    deleted_para_xml_ids=deleted_xml_ids,
    has_structural_edits=true,
  )
  let synced = sync_table_after_para_merge(
    raw_next, start_para_id, removed_ids, next_content_rev,
  )
  let h = DigestHasher::new()
  h.write_string("doc-cross-replace-v1")
  h.write_u64(start_para_id.value())
  h.write_int(start_offset)
  h.write_u64(end_para_id.value())
  h.write_int(end_offset)
  h.write_string(normalized)
  h.write_string(merged_text)
  {
    next_state: synced,
    normalized_text: normalized,
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: utf16_bytes_delta(normalized, budget),
  }
}

///|
/// Atomically replace text across `[start_para_id:start_offset, end_para_id:end_offset)`,
/// merging surviving paragraphs and relocating surviving bookmark/comment anchors.
pub fn replace_cross_paragraph_text(
  session : DocumentSession,
  start_para_id : @base.NodeId,
  start_offset : Int32,
  end_para_id : @base.NodeId,
  end_offset : Int32,
  replacement : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_replace_cross_paragraph_to_state(
        state, start_para_id, start_offset, end_para_id, end_offset, replacement,
        next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=ReplaceCrossParagraphText(
          start_para_id~,
          start_offset~,
          end_para_id~,
          end_offset~,
          replacement=step.normalized_text,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  let next_state = outcome.snapshot().state()
  session.last_changed_ids = ReadOnlyArray::from_array([start_para_id])
  session.last_layout_change = layout_change_from_state(next_state)
  next_state
}

///|
