///|
/// Atomic local comments, bookmarks, and tracked revision accept/reject
/// operations for `DocumentSession`.

///|
fn max_u64(a : UInt64, b : UInt64) -> UInt64 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
fn revision_span_label(rev : @model.RevisionModel) -> String {
  match rev.kind {
    @model.Insertion => "w:ins:\{rev.id}"
    @model.Deletion => "w:del:\{rev.id}"
  }
}

///|

///|
fn prune_orphaned_comments(
  state : @model.DocumentState,
  next_seq : @sequence.PersistentSeq[@model.Paragraph],
  candidates : Map[String, Bool],
) -> (ReadOnlyArray[@model.CommentModel], ReadOnlyArray[String]) {
  if candidates.is_empty() {
    return (state.added_comments(), state.deleted_comment_ids())
  }
  let surviving : Map[String, Bool] = Map([])
  for entry in next_seq.to_array() {
    for a in entry.payload.anchors {
      collect_comment_id_from_anchor(a, surviving)
    }
  }
  let pruned : Map[String, Bool] = Map([])
  for cid, _ in candidates {
    if !surviving.contains(cid) {
      pruned[cid] = true
    }
  }
  if pruned.is_empty() {
    return (state.added_comments(), state.deleted_comment_ids())
  }
  let next_added : Array[@model.CommentModel] = []
  let was_added_only : Map[String, Bool] = Map([])
  for c in state.added_comments() {
    if pruned.contains(c.id) {
      was_added_only[c.id] = true
    } else {
      next_added.push(c)
    }
  }
  let next_deleted : Array[String] = []
  let seen_deleted : Map[String, Bool] = Map([])
  for d in state.deleted_comment_ids() {
    next_deleted.push(d)
    seen_deleted[d] = true
  }
  for cid, _ in pruned {
    if !was_added_only.contains(cid) && !seen_deleted.contains(cid) {
      next_deleted.push(cid)
      seen_deleted[cid] = true
    }
  }
  (
    ReadOnlyArray::from_array(next_added),
    ReadOnlyArray::from_array(next_deleted),
  )
}

///|
fn apply_add_comment_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  author : String,
  text : String,
  date : String,
  id_floor : UInt64,
  next_comment_seq : Ref[UInt64],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> (DocStepResult, String) raise @base.CoreError {
  check_document_mutable(state)
  guard state.paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  let len = p.text.length()
  guard start_offset >= 0 && end_offset >= start_offset && end_offset <= len else {
    raise @base.OutOfBounds(index=end_offset, len~)
  }
  guard is_utf16_boundary(p.text, start_offset) &&
    is_utf16_boundary(p.text, end_offset) else {
    raise @base.InvalidTarget(
      reason="comment range [\{start_offset}, \{end_offset}) splits a UTF-16 surrogate pair",
    )
  }
  guard !author.is_empty() && is_valid_xml_text(author) else {
    raise @base.InvalidTarget(reason="invalid comment author '\{author}'")
  }
  let normalized_text = normalize_line_endings(text)
  guard is_valid_xml_text(normalized_text) && is_valid_xml_text(date) else {
    raise @base.InvalidTarget(
      reason="comment text or date contains invalid XML 1.0 characters",
    )
  }
  let cid_num = max_u64(next_comment_seq.val, id_floor)
  next_comment_seq.val = cid_num + 1UL
  let comment_id = cid_num.to_string()
  let anchor = @model.InlineAnchor::new(
    id="comment:\{comment_id}",
    kind=@model.CommentRange,
    start=start_offset,
    end=end_offset,
    start_affinity=@model.After,
    end_affinity=@model.Before,
    migratable=true,
    xml_node_id=-1,
    end_xml_node_id=-1,
    xml_direct_child=true,
  )
  let next_anchors : Array[@model.InlineAnchor] = Array(
    capacity=p.anchors.length() + 1,
  )
  for existing in p.anchors {
    next_anchors.push(existing)
  }
  next_anchors.push(anchor)
  let updated_p = p.with_edit(
    content_rev=next_content_rev,
    text=p.text,
    runs=p.runs,
    anchors=ReadOnlyArray::from_array(next_anchors),
    protected_spans=p.protected_spans,
    dirty=true,
  )
  let existing_entry = state.paragraphs().get_by_id(paragraph_id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(paragraph_id, existing_entry.rev.next(), len, updated_p)
  let next_added : Array[@model.CommentModel] = Array(
    capacity=state.added_comments().length() + 1,
  )
  for c in state.added_comments() {
    next_added.push(c)
  }
  next_added.push({ id: comment_id, author, text: normalized_text, date, })
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, paragraph_id)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([paragraph_id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
    added_comments=ReadOnlyArray::from_array(next_added),
  )
  let h = DigestHasher::new()
  h.write_string("doc-add-comment-v1")
  h.write_string(comment_id)
  h.write_u64(paragraph_id.value())
  h.write_int(start_offset)
  h.write_int(end_offset)
  h.write_string(author)
  h.write_string(normalized_text)
  (
    {
      next_state,
      normalized_text,
      delta_digest: h.finish(),
      mutates_content: true,
      bytes_delta: utf16_bytes_delta(normalized_text, budget),
    },
    comment_id,
  )
}

///|
fn apply_delete_comment_to_state(
  state : @model.DocumentState,
  comment_id : String,
  known_comment_exists : Bool,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard !comment_id.is_empty() else {
    raise @base.InvalidTarget(reason="comment_id must not be empty")
  }
  let mut found = known_comment_exists
  let next_added : Array[@model.CommentModel] = []
  for c in state.added_comments() {
    if c.id == comment_id {
      found = true
    } else {
      next_added.push(c)
    }
  }
  let target_ids = [
    "comment:\{comment_id}",
    "comment-start:\{comment_id}",
    "comment-end:\{comment_id}",
  ]
  let mut next_seq = state.paragraphs()
  let (dp0, dc0) = state.dirty_state()
  let mut dp = dp0
  let mut dc = dc0
  let changed : Array[@base.NodeId] = []
  for p in state.to_array() {
    let kept_anchors : Array[@model.InlineAnchor] = []
    let mut touched = false
    for a in p.anchors {
      if a.id == target_ids[0] || a.id == target_ids[1] || a.id == target_ids[2] {
        touched = true
        found = true
      } else {
        kept_anchors.push(a)
      }
    }
    if touched {
      let updated_p = p.with_edit(
        content_rev=next_content_rev,
        text=p.text,
        runs=p.runs,
        anchors=ReadOnlyArray::from_array(kept_anchors),
        protected_spans=p.protected_spans,
        dirty=true,
      )
      let entry = next_seq.get_by_id(p.id).unwrap()
      next_seq = next_seq.update_by_id(
        p.id,
        entry.rev.next(),
        p.text.length(),
        updated_p,
      )
      let (ndp, ndc) = @model.mark_dirty_pair(dp, dc, p.id)
      dp = ndp
      dc = ndc
      changed.push(p.id)
    }
  }
  guard found else {
    raise @base.InvalidTarget(reason="comment not found: \{comment_id}")
  }
  let next_deleted : Array[String] = []
  let mut already_deleted = false
  for d in state.deleted_comment_ids() {
    next_deleted.push(d)
    if d == comment_id {
      already_deleted = true
    }
  }
  if !already_deleted {
    next_deleted.push(comment_id)
  }
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array(changed),
    dirty_paragraphs=dp,
    dirty_count=dc,
    added_comments=ReadOnlyArray::from_array(next_added),
    deleted_comment_ids=ReadOnlyArray::from_array(next_deleted),
  )
  let h = DigestHasher::new()
  h.write_string("doc-delete-comment-v1")
  h.write_string(comment_id)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
fn apply_add_bookmark_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  name : String,
  id_floor : UInt64,
  next_bookmark_seq : Ref[UInt64],
  next_content_rev : @base.ContentRevision,
) -> (DocStepResult, String) raise @base.CoreError {
  check_document_mutable(state)
  guard state.paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  let len = p.text.length()
  guard start_offset >= 0 && end_offset >= start_offset && end_offset <= len else {
    raise @base.OutOfBounds(index=end_offset, len~)
  }
  guard is_utf16_boundary(p.text, start_offset) &&
    is_utf16_boundary(p.text, end_offset) else {
    raise @base.InvalidTarget(
      reason="bookmark range [\{start_offset}, \{end_offset}) splits a UTF-16 surrogate pair",
    )
  }
  guard !name.is_empty() && is_valid_xml_text(name) else {
    raise @base.InvalidTarget(reason="invalid bookmark name '\{name}'")
  }
  let bid_num = max_u64(next_bookmark_seq.val, id_floor)
  next_bookmark_seq.val = bid_num + 1UL
  let bookmark_id = bid_num.to_string()
  let anchor = @model.InlineAnchor::new(
    id="bookmark:\{bookmark_id}",
    kind=@model.Bookmark,
    name=Some(name),
    start=start_offset,
    end=end_offset,
    start_affinity=@model.After,
    end_affinity=@model.Before,
    migratable=true,
    xml_node_id=-1,
    end_xml_node_id=-1,
    xml_direct_child=true,
  )
  let next_anchors : Array[@model.InlineAnchor] = Array(
    capacity=p.anchors.length() + 1,
  )
  for existing in p.anchors {
    next_anchors.push(existing)
  }
  next_anchors.push(anchor)
  let updated_p = p.with_edit(
    content_rev=next_content_rev,
    text=p.text,
    runs=p.runs,
    anchors=ReadOnlyArray::from_array(next_anchors),
    protected_spans=p.protected_spans,
    dirty=true,
  )
  let existing_entry = state.paragraphs().get_by_id(paragraph_id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(paragraph_id, existing_entry.rev.next(), len, updated_p)
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, paragraph_id)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([paragraph_id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
  )
  let h = DigestHasher::new()
  h.write_string("doc-add-bookmark-v1")
  h.write_string(bookmark_id)
  h.write_u64(paragraph_id.value())
  h.write_int(start_offset)
  h.write_int(end_offset)
  h.write_string(name)
  (
    {
      next_state,
      normalized_text: "",
      delta_digest: h.finish(),
      mutates_content: true,
      bytes_delta: 0,
    },
    bookmark_id,
  )
}

///|
fn find_revision_and_span(
  state : @model.DocumentState,
  rev_id : String,
) -> (@model.RevisionModel, @model.Paragraph, Int32) raise @base.CoreError {
  guard state.revision_by_id(rev_id) is Some(rev) else {
    raise @base.InvalidTarget(reason="revision not found: \{rev_id}")
  }
  guard state.paragraph_by_id(rev.paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph for revision '\{rev_id}' not found",
    )
  }
  if p.readonly_reason is Some(reason) {
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
  }
  let target_label = revision_span_label(rev)
  let mut span_idx = -1
  for i in 0..<p.protected_spans.length() {
    let sp = p.protected_spans[i]
    if sp.kind == @model.Revision &&
      (sp.label == target_label || sp.xml_node_id == rev.xml_node_id) {
      span_idx = i
      break
    }
  }
  guard span_idx >= 0 else {
    raise @base.InvalidTarget(
      reason="protected span missing for revision '\{rev_id}'",
    )
  }
  let rev_span = p.protected_spans[span_idx]
  for sp in p.protected_spans {
    if sp.kind == @model.PermissionRange &&
      edit_overlaps_range(rev_span.start, rev_span.end, sp.start, sp.end) {
      raise @base.UnsupportedConstruct(
        reason="revision '\{rev_id}' is inside protected w:permStart '\{sp.label}'",
      )
    }
  }
  (rev, p, span_idx)
}

///|
fn remove_revision_by_id(
  revisions : ReadOnlyArray[@model.RevisionModel],
  rev_id : String,
) -> ReadOnlyArray[@model.RevisionModel] {
  let out : Array[@model.RevisionModel] = []
  for r in revisions {
    if r.id != rev_id {
      out.push(r)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn apply_accept_revision_to_state(
  state : @model.DocumentState,
  rev_id : String,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  let (rev, p, span_idx) = find_revision_and_span(state, rev_id)
  let rev_span = p.protected_spans[span_idx]
  let next_spans : Array[@model.ProtectedSpan] = []
  for i in 0..<p.protected_spans.length() {
    if i != span_idx {
      next_spans.push(p.protected_spans[i])
    }
  }
  let next_runs : Array[@model.RunSlice] = Array(capacity=p.runs.length())
  for r in p.runs {
    if rev.kind == @model.Insertion &&
      !r.is_editable() &&
      r.start >= rev_span.start &&
      r.end <= rev_span.end {
      let origin = match r.origin {
        @model.NonEditable(xml_node_id~) =>
          @model.XmlText(xml_node_id~, has_xml_space_preserve=false)
        other => other
      }
      next_runs.push(
        @model.RunSlice::new(
          start=r.start,
          end=r.end,
          text=r.text,
          origin~,
          rpr_node_id=r.rpr_node_id,
          container_xml_id=-1,
          modified=r.modified,
          format=r.format,
          format_dirty=r.format_dirty,
        ),
      )
    } else {
      next_runs.push(r)
    }
  }
  let updated_p = p.with_revision_resolved(
    content_rev=next_content_rev,
    text=p.text,
    runs=ReadOnlyArray::from_array(next_runs),
    anchors=p.anchors,
    protected_spans=ReadOnlyArray::from_array(next_spans),
  )
  let entry = state.paragraphs().get_by_id(p.id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(p.id, entry.rev.next(), p.text.length(), updated_p)
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, p.id)
  let next_resolved = state.resolved_revisions().insert(rev.xml_node_id, true)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([p.id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
    revisions=remove_revision_by_id(state.revisions(), rev_id),
    resolved_revisions=next_resolved,
  )
  let h = DigestHasher::new()
  h.write_string("doc-accept-rev-v1")
  h.write_string(rev_id)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
fn apply_reject_revision_to_state(
  state : @model.DocumentState,
  rev_id : String,
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  let (rev, p, span_idx) = find_revision_and_span(state, rev_id)
  let rev_span = p.protected_spans[span_idx]
  let (new_text, edit, edit_start, next_runs) = match rev.kind {
    @model.Insertion => {
      let del_start = rev_span.start
      let del_end = rev_span.end
      let updated_text = splice_string(p.text, del_start, del_end, "")
      let delta = -(del_end - del_start)
      let runs : Array[@model.RunSlice] = []
      for r in p.runs {
        if r.end <= del_start {
          runs.push(r)
        } else if r.start >= del_end {
          runs.push(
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
        }
      }
      (
        updated_text,
        make_text_edit(p.id, del_start, del_end, ""),
        del_start,
        ReadOnlyArray::from_array(runs),
      )
    }
    @model.Deletion => {
      let ins_pos = rev_span.start
      let restored = normalize_line_endings(rev.text)
      let updated_text = splice_string(p.text, ins_pos, ins_pos, restored)
      let delta = restored.length()
      let runs : Array[@model.RunSlice] = []
      let mut emitted = false
      for r in p.runs {
        if !emitted && r.start >= ins_pos {
          if !restored.is_empty() {
            runs.push(
              @model.RunSlice::new(
                start=ins_pos,
                end=ins_pos + delta,
                text=restored,
                origin=@model.InsertedAt(offset=rev_span.before_xml_offset),
                modified=true,
              ),
            )
          }
          emitted = true
        }
        if r.end <= ins_pos {
          runs.push(r)
        } else if r.start >= ins_pos {
          runs.push(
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
        } else {
          let left_len = ins_pos - r.start
          runs.push(
            @model.RunSlice::new(
              start=r.start,
              end=ins_pos,
              text=r.text.unsafe_substring(start=0, end=left_len),
              origin=r.origin,
              rpr_node_id=r.rpr_node_id,
              container_xml_id=r.container_xml_id,
              modified=r.modified,
              format=r.format,
              format_dirty=r.format_dirty,
            ),
          )
          if !restored.is_empty() {
            runs.push(
              @model.RunSlice::new(
                start=ins_pos,
                end=ins_pos + delta,
                text=restored,
                origin=@model.InsertedAt(offset=rev_span.before_xml_offset),
                modified=true,
              ),
            )
          }
          emitted = true
          runs.push(
            @model.RunSlice::new(
              start=ins_pos + delta,
              end=r.end + delta,
              text=r.text.unsafe_substring(start=left_len, end=r.text.length()),
              origin=r.origin,
              rpr_node_id=r.rpr_node_id,
              container_xml_id=r.container_xml_id,
              modified=r.modified,
              format=r.format,
              format_dirty=r.format_dirty,
            ),
          )
        }
      }
      if !emitted && !restored.is_empty() {
        runs.push(
          @model.RunSlice::new(
            start=ins_pos,
            end=ins_pos + delta,
            text=restored,
            origin=@model.InsertedAt(offset=rev_span.before_xml_offset),
            modified=true,
          ),
        )
      }
      (
        updated_text,
        make_text_edit(p.id, ins_pos, ins_pos, restored),
        ins_pos,
        ReadOnlyArray::from_array(runs),
      )
    }
  }
  let next_anchors : Array[@model.InlineAnchor] = Array(
    capacity=p.anchors.length(),
  )
  for a in p.anchors {
    next_anchors.push(relocate_inline_anchor(p.id, a, edit, edit_start))
  }
  let next_spans : Array[@model.ProtectedSpan] = []
  for i in 0..<p.protected_spans.length() {
    if i != span_idx {
      next_spans.push(relocate_protected_span(p.id, p.protected_spans[i], edit))
    }
  }
  let updated_p = p.with_revision_resolved(
    content_rev=next_content_rev,
    text=new_text,
    runs=next_runs,
    anchors=ReadOnlyArray::from_array(next_anchors),
    protected_spans=ReadOnlyArray::from_array(next_spans),
  )
  let entry = state.paragraphs().get_by_id(p.id).unwrap()
  let next_seq = state
    .paragraphs()
    .update_by_id(p.id, entry.rev.next(), new_text.length(), updated_p)
  let (dp0, dc0) = state.dirty_state()
  let (dp, dc) = @model.mark_dirty_pair(dp0, dc0, p.id)
  let next_resolved = state.resolved_revisions().insert(rev.xml_node_id, false)
  let raw_next = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([p.id]),
    dirty_paragraphs=dp,
    dirty_count=dc,
    revisions=remove_revision_by_id(state.revisions(), rev_id),
    resolved_revisions=next_resolved,
  )
  let synced = sync_table_cell_text_in_state(raw_next, p.id, next_content_rev)
  let h = DigestHasher::new()
  h.write_string("doc-reject-rev-v1")
  h.write_string(rev_id)
  h.write_string(new_text)
  {
    next_state: synced,
    normalized_text: new_text,
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: utf16_bytes_delta(rev.text, budget),
  }
}

///|
/// Atomically add a local comment anchored to `[start_offset, end_offset)` in `paragraph_id`.
/// Returns `(next_state, allocated_comment_id)`.
pub fn add_comment(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  author : String,
  text : String,
  date~ : String = "2027-01-01T00:00:00Z",
  id_floor~ : UInt64 = 1UL,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (@model.DocumentState, String) raise @base.CoreError {
  let out_id = Ref("")
  let next_seq_ref = Ref(session.next_comment_seq)
  let effective_floor = max_u64(session.next_comment_seq, id_floor)
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let (step, cid) = apply_add_comment_to_state(
        state, paragraph_id, start_offset, end_offset, author, text, date, effective_floor,
        next_seq_ref, next_content_rev, budget,
      )
      out_id.val = cid
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=AddComment(
          paragraph_id~,
          start_offset~,
          end_offset~,
          author~,
          text=step.normalized_text,
          date~,
          id_floor=effective_floor,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  session.next_comment_seq = next_seq_ref.val
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = FullResync
  (outcome.snapshot().state(), out_id.val)
}

///|
/// Atomically delete comment `comment_id` and its range/reference anchors.
pub fn delete_comment(
  session : DocumentSession,
  comment_id : String,
  known_comment_exists~ : Bool = false,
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
      let step = apply_delete_comment_to_state(
        state, comment_id, known_comment_exists, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=DeleteComment(comment_id~, known_comment_exists~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = outcome
    .snapshot()
    .state()
    .last_changed_paragraph_ids()
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}

///|
/// Atomically add a bookmark spanning `[start_offset, end_offset)` in `paragraph_id`.
/// Returns `(next_state, allocated_bookmark_id)`.
pub fn add_bookmark(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  name : String,
  id_floor~ : UInt64 = 1UL,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (@model.DocumentState, String) raise @base.CoreError {
  let out_id = Ref("")
  let next_seq_ref = Ref(session.next_bookmark_seq)
  let effective_floor = max_u64(session.next_bookmark_seq, id_floor)
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let (step, bid) = apply_add_bookmark_to_state(
        state, paragraph_id, start_offset, end_offset, name, effective_floor, next_seq_ref,
        next_content_rev,
      )
      out_id.val = bid
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=AddBookmark(
          paragraph_id~,
          start_offset~,
          end_offset~,
          name~,
          id_floor=effective_floor,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.next_bookmark_seq = next_seq_ref.val
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = FullResync
  (outcome.snapshot().state(), out_id.val)
}

///|
/// Atomically accept tracked revision `rev_id`.
pub fn accept_revision(
  session : DocumentSession,
  rev_id : String,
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
      let step = apply_accept_revision_to_state(state, rev_id, next_content_rev)
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=AcceptRevision(rev_id~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = outcome
    .snapshot()
    .state()
    .last_changed_paragraph_ids()
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}

///|
/// Atomically reject tracked revision `rev_id`.
pub fn reject_revision(
  session : DocumentSession,
  rev_id : String,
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
      let step = apply_reject_revision_to_state(
        state, rev_id, next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=RejectRevision(rev_id~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = outcome
    .snapshot()
    .state()
    .last_changed_paragraph_ids()
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}
