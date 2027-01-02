///|
/// Production candidate rebase, atomic batch execution, tamper-evident log
/// export, and deterministic replay verification for `DocumentSession`.

///|
/// Atomic operation executed inside `DocumentSession::apply_atomic_batch`.
#derive(Debug, Eq)
pub(all) enum DocxBatchOp {
  ReplaceParagraphText(paragraph_id~ : @base.NodeId, new_text~ : String)
  ReplaceText(
    paragraph_id~ : @base.NodeId,
    start_utf16~ : Int32,
    end_utf16~ : Int32,
    new_text~ : String,
  )
  AttachAnchor(paragraph_id~ : @base.NodeId, anchor~ : @model.InlineAnchor)
  ReplaceCrossParagraphText(
    start_para_id~ : @base.NodeId,
    start_offset~ : Int32,
    end_para_id~ : @base.NodeId,
    end_offset~ : Int32,
    replacement~ : String,
  )
  SetParagraphStyle(paragraph_id~ : @base.NodeId, style_id~ : String?)
  SetParagraphList(
    paragraph_id~ : @base.NodeId,
    num_id~ : Int32?,
    ilvl~ : Int32?,
  )
  SetRunFormat(
    paragraph_id~ : @base.NodeId,
    start_offset~ : Int32,
    end_offset~ : Int32,
    bold~ : Bool?,
    italic~ : Bool?,
    color_hex~ : String?,
  )
  InsertTableRow(table_id~ : @base.NodeId, row_index~ : Int32)
  DeleteTableRow(table_id~ : @base.NodeId, row_index~ : Int32)
  InsertTableCol(
    table_id~ : @base.NodeId,
    col_index~ : Int32,
    width_twips~ : Int32,
  )
  DeleteTableCol(table_id~ : @base.NodeId, col_index~ : Int32)
  AddComment(
    paragraph_id~ : @base.NodeId,
    start_offset~ : Int32,
    end_offset~ : Int32,
    author~ : String,
    text~ : String,
    date~ : String,
    id_floor~ : UInt64,
  )
  DeleteComment(comment_id~ : String, known_comment_exists~ : Bool)
  AddBookmark(
    paragraph_id~ : @base.NodeId,
    start_offset~ : Int32,
    end_offset~ : Int32,
    name~ : String,
    id_floor~ : UInt64,
  )
  AcceptRevision(rev_id~ : String)
  RejectRevision(rev_id~ : String)
}

///|
priv struct DocStepResult {
  next_state : @model.DocumentState
  normalized_text : String
  delta_digest : String
  mutates_content : Bool
  bytes_delta : Int32
}

///|
fn apply_replace_text_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  start_utf16 : Int32,
  end_utf16 : Int32,
  raw_new_text : String,
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  if p.readonly_reason is Some(reason) {
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
  }
  let len = p.text.length()
  guard start_utf16 >= 0 && end_utf16 >= start_utf16 && end_utf16 <= len else {
    raise @base.OutOfBounds(index=end_utf16, len~)
  }
  guard is_utf16_boundary(p.text, start_utf16) &&
    is_utf16_boundary(p.text, end_utf16) else {
    raise @base.InvalidTarget(
      reason="edit range [\{start_utf16}, \{end_utf16}) splits a UTF-16 surrogate pair",
    )
  }
  let normalized_text = normalize_line_endings(raw_new_text)
  guard is_valid_xml_text(normalized_text) else {
    raise @base.InvalidTarget(
      reason="replacement text contains invalid XML 1.0 or UTF-16 characters",
    )
  }
  let step_edit = make_text_edit(
    paragraph_id, start_utf16, end_utf16, normalized_text,
  )
  check_edit_against_spans_and_anchors(p, start_utf16, end_utf16, step_edit)
  let updated_text = splice_string(
    p.text,
    start_utf16,
    end_utf16,
    normalized_text,
  )
  let updated_runs = update_runs_for_replace(
    p, start_utf16, end_utf16, normalized_text,
  )
  let next_anchors : Array[@model.InlineAnchor] = Array(
    capacity=p.anchors.length(),
  )
  for anchor in p.anchors {
    next_anchors.push(
      relocate_inline_anchor(paragraph_id, anchor, step_edit, start_utf16),
    )
  }
  let next_spans : Array[@model.ProtectedSpan] = Array(
    capacity=p.protected_spans.length(),
  )
  for span in p.protected_spans {
    next_spans.push(relocate_protected_span(paragraph_id, span, step_edit))
  }
  check_anchor_serializability(updated_runs, next_anchors, next_spans)
  let updated_paragraph = p.with_edit(
    content_rev=next_content_rev,
    text=updated_text,
    runs=updated_runs,
    anchors=ReadOnlyArray::from_array(next_anchors),
    protected_spans=ReadOnlyArray::from_array(next_spans),
    dirty=true,
  )
  let next_state = state.replace_paragraph(
    updated_paragraph,
    content_rev=next_content_rev,
    is_plain_text=true,
  )
  let synced_state = sync_table_cell_text_in_state(
    next_state, paragraph_id, next_content_rev,
  )
  let delta_digest = compute_replace_delta_digest(
    paragraph_id, start_utf16, end_utf16, normalized_text, next_anchors,
  )
  let bytes_delta = utf16_bytes_delta(normalized_text, budget)
  {
    next_state: synced_state,
    normalized_text,
    delta_digest,
    mutates_content: true,
    bytes_delta,
  }
}

///|
fn apply_attach_anchor_to_state(
  state : @model.DocumentState,
  paragraph_id : @base.NodeId,
  anchor : @model.InlineAnchor,
  budget : @base.Budget,
) -> DocStepResult raise @base.CoreError {
  if state.protection().is_protected() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="cannot modify anchors on protected document",
    )
  }
  guard state.paragraph_by_id(paragraph_id) is Some(paragraph) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  guard anchor.end <= paragraph.text.length() else {
    raise @base.InvalidTarget(
      reason="anchor '\{anchor.id}' exceeds paragraph length \{paragraph.text.length()}",
    )
  }
  guard is_utf16_boundary(paragraph.text, anchor.start) &&
    is_utf16_boundary(paragraph.text, anchor.end) else {
    raise @base.InvalidTarget(
      reason="anchor '\{anchor.id}' range [\{anchor.start}, \{anchor.end}) splits a UTF-16 surrogate pair",
    )
  }
  let next_anchors : Array[@model.InlineAnchor] = Array(
    capacity=paragraph.anchors.length() + 1,
  )
  for existing in paragraph.anchors {
    next_anchors.push(existing)
  }
  next_anchors.push(anchor)
  let updated_p = paragraph.with_edit(
    content_rev=paragraph.content_rev,
    text=paragraph.text,
    runs=paragraph.runs,
    anchors=ReadOnlyArray::from_array(next_anchors),
    protected_spans=paragraph.protected_spans,
    dirty=paragraph.dirty,
  )
  let next_state = state.replace_paragraph(
    updated_p,
    content_rev=state.content_rev(),
  )
  let delta_digest = compute_attach_anchor_digest(paragraph_id, anchor)
  let bytes_delta = utf16_bytes_delta(anchor.id, budget)
  {
    next_state,
    normalized_text: "",
    delta_digest,
    mutates_content: false,
    bytes_delta,
  }
}

///|
fn checked_add_bytes(
  total : Int32,
  delta : Int32,
  budget : @base.Budget,
) -> Int32 raise @base.CoreError {
  if total > 0x7fffffff - delta {
    raise @base.BudgetExceeded(
      kind="bytes",
      actual=0x7fffffff,
      limit=budget.max_bytes(),
    )
  }
  total + delta
}

///|
fn record_changed_id(
  seen_ids : Map[UInt64, Bool],
  changed_ids : Array[@base.NodeId],
  pid : @base.NodeId,
) -> Unit {
  if !seen_ids.contains(pid.value()) {
    seen_ids[pid.value()] = true
    changed_ids.push(pid)
  }
}

///|
fn apply_batch_to_state(
  state : @model.DocumentState,
  ops : ReadOnlyArray[DocxBatchOp],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
  alloc : IdAlloc,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (@model.DocumentState, String, Bool, Int32, ReadOnlyArray[@base.NodeId]) raise @base.CoreError {
  let mut cur_state = state
  let mut mutates_content = false
  let mut all_plain_text = !ops.is_empty()
  let mut total_bytes = 0
  let changed_ids : Array[@base.NodeId] = []
  let seen_ids : Map[UInt64, Bool] = Map([])
  let h = DigestHasher::new()
  h.write_string("doc-batch-v1")
  h.write_int(ops.length())
  for op in ops {
    cancel.check()
    let step = match op {
      ReplaceParagraphText(paragraph_id~, new_text~) => {
        guard cur_state.paragraph_by_id(paragraph_id) is Some(p) else {
          raise @base.InvalidTarget(
            reason="paragraph not found: \{paragraph_id.value()}",
          )
        }
        let s = apply_replace_text_to_state(
          cur_state,
          paragraph_id,
          0,
          p.text.length(),
          new_text,
          next_content_rev,
          budget,
        )
        h.write_int(1)
        h.write_u64(paragraph_id.value())
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        if !s.next_state.last_commit_is_plain_text() {
          all_plain_text = false
        }
        s
      }
      ReplaceText(paragraph_id~, start_utf16~, end_utf16~, new_text~) => {
        let s = apply_replace_text_to_state(
          cur_state, paragraph_id, start_utf16, end_utf16, new_text, next_content_rev,
          budget,
        )
        h.write_int(2)
        h.write_u64(paragraph_id.value())
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        if !s.next_state.last_commit_is_plain_text() {
          all_plain_text = false
        }
        s
      }
      AttachAnchor(paragraph_id~, anchor~) => {
        all_plain_text = false
        let s = apply_attach_anchor_to_state(
          cur_state, paragraph_id, anchor, budget,
        )
        h.write_int(3)
        h.write_u64(paragraph_id.value())
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        s
      }
      ReplaceCrossParagraphText(
        start_para_id~,
        start_offset~,
        end_para_id~,
        end_offset~,
        replacement~,
      ) => {
        let s = apply_replace_cross_paragraph_to_state(
          cur_state, start_para_id, start_offset, end_para_id, end_offset, replacement,
          next_content_rev, budget,
        )
        h.write_int(4)
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, start_para_id)
        s
      }
      SetParagraphStyle(paragraph_id~, style_id~) => {
        let s = apply_set_paragraph_style_to_state(
          cur_state, paragraph_id, style_id, next_content_rev,
        )
        h.write_int(5)
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        s
      }
      SetParagraphList(paragraph_id~, num_id~, ilvl~) => {
        let s = apply_set_paragraph_list_to_state(
          cur_state, paragraph_id, num_id, ilvl, next_content_rev,
        )
        h.write_int(6)
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        s
      }
      SetRunFormat(
        paragraph_id~,
        start_offset~,
        end_offset~,
        bold~,
        italic~,
        color_hex~,
      ) => {
        let s = apply_set_run_format_to_state(
          cur_state, paragraph_id, start_offset, end_offset, bold, italic, color_hex,
          next_content_rev,
        )
        h.write_int(7)
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        s
      }
      InsertTableRow(table_id~, row_index~) => {
        let s = apply_insert_table_row_to_state(
          cur_state,
          table_id,
          row_index,
          next_content_rev,
          alloc.next_node_id,
        )
        h.write_int(8)
        h.write_string(s.delta_digest)
        for pid in s.next_state.last_changed_paragraph_ids() {
          record_changed_id(seen_ids, changed_ids, pid)
        }
        s
      }
      DeleteTableRow(table_id~, row_index~) => {
        let s = apply_delete_table_row_to_state(
          cur_state, table_id, row_index, next_content_rev,
        )
        h.write_int(9)
        h.write_string(s.delta_digest)
        s
      }
      InsertTableCol(table_id~, col_index~, width_twips~) => {
        let s = apply_insert_table_col_to_state(
          cur_state,
          table_id,
          col_index,
          width_twips,
          next_content_rev,
          alloc.next_node_id,
        )
        h.write_int(10)
        h.write_string(s.delta_digest)
        for pid in s.next_state.last_changed_paragraph_ids() {
          record_changed_id(seen_ids, changed_ids, pid)
        }
        s
      }
      DeleteTableCol(table_id~, col_index~) => {
        let s = apply_delete_table_col_to_state(
          cur_state, table_id, col_index, next_content_rev,
        )
        h.write_int(11)
        h.write_string(s.delta_digest)
        s
      }
      AddComment(
        paragraph_id~,
        start_offset~,
        end_offset~,
        author~,
        text~,
        date~,
        id_floor~,
      ) => {
        let (s, _) = apply_add_comment_to_state(
          cur_state,
          paragraph_id,
          start_offset,
          end_offset,
          author,
          text,
          date,
          id_floor,
          alloc.next_comment_seq,
          next_content_rev,
          budget,
        )
        h.write_int(12)
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        s
      }
      DeleteComment(comment_id~, known_comment_exists~) => {
        let s = apply_delete_comment_to_state(
          cur_state, comment_id, known_comment_exists, next_content_rev,
        )
        h.write_int(13)
        h.write_string(s.delta_digest)
        for pid in s.next_state.last_changed_paragraph_ids() {
          record_changed_id(seen_ids, changed_ids, pid)
        }
        s
      }
      AddBookmark(paragraph_id~, start_offset~, end_offset~, name~, id_floor~) => {
        let (s, _) = apply_add_bookmark_to_state(
          cur_state,
          paragraph_id,
          start_offset,
          end_offset,
          name,
          id_floor,
          alloc.next_bookmark_seq,
          next_content_rev,
        )
        h.write_int(14)
        h.write_string(s.delta_digest)
        record_changed_id(seen_ids, changed_ids, paragraph_id)
        s
      }
      AcceptRevision(rev_id~) => {
        let s = apply_accept_revision_to_state(
          cur_state, rev_id, next_content_rev,
        )
        h.write_int(15)
        h.write_string(s.delta_digest)
        for pid in s.next_state.last_changed_paragraph_ids() {
          record_changed_id(seen_ids, changed_ids, pid)
        }
        s
      }
      RejectRevision(rev_id~) => {
        let s = apply_reject_revision_to_state(
          cur_state, rev_id, next_content_rev, budget,
        )
        h.write_int(16)
        h.write_string(s.delta_digest)
        for pid in s.next_state.last_changed_paragraph_ids() {
          record_changed_id(seen_ids, changed_ids, pid)
        }
        s
      }
    }
    if !(op is ReplaceParagraphText(..)) && !(op is ReplaceText(..)) {
      all_plain_text = false
    }
    cur_state = step.next_state
    if step.mutates_content {
      mutates_content = true
    }
    total_bytes = checked_add_bytes(total_bytes, step.bytes_delta, budget)
  }
  let ro_changed = ReadOnlyArray::from_array(changed_ids)
  let final_state = cur_state.with_commit_layout_meta(
    last_changed_paragraph_ids=ro_changed,
    last_commit_is_plain_text=all_plain_text,
  )
  (final_state, h.finish(), mutates_content, total_bytes, ro_changed)
}

///|
fn apply_document_change_to_state(
  state : @model.DocumentState,
  change : DocumentChange,
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> (@model.DocumentState, String, Bool) raise @base.CoreError {
  match change {
    ReplaceText(paragraph_id~, start_utf16~, end_utf16~, new_text~) => {
      let step = apply_replace_text_to_state(
        state, paragraph_id, start_utf16, end_utf16, new_text, next_content_rev,
        budget,
      )
      (step.next_state, step.delta_digest, step.mutates_content)
    }
    AttachAnchor(paragraph_id~, anchor~) => {
      let step = apply_attach_anchor_to_state(
        state, paragraph_id, anchor, budget,
      )
      (step.next_state, step.delta_digest, step.mutates_content)
    }
    ReplaceCrossParagraphText(
      start_para_id~,
      start_offset~,
      end_para_id~,
      end_offset~,
      replacement~,
    ) => {
      let s = apply_replace_cross_paragraph_to_state(
        state, start_para_id, start_offset, end_para_id, end_offset, replacement,
        next_content_rev, budget,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    SetParagraphStyle(paragraph_id~, style_id~) => {
      let s = apply_set_paragraph_style_to_state(
        state, paragraph_id, style_id, next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    SetParagraphList(paragraph_id~, num_id~, ilvl~) => {
      let s = apply_set_paragraph_list_to_state(
        state, paragraph_id, num_id, ilvl, next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    SetRunFormat(
      paragraph_id~,
      start_offset~,
      end_offset~,
      bold~,
      italic~,
      color_hex~,
    ) => {
      let s = apply_set_run_format_to_state(
        state, paragraph_id, start_offset, end_offset, bold, italic, color_hex, next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    InsertTableRow(table_id~, row_index~, id_start~) => {
      let s = apply_insert_table_row_to_state(
        state,
        table_id,
        row_index,
        next_content_rev,
        Ref(id_start),
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    DeleteTableRow(table_id~, row_index~) => {
      let s = apply_delete_table_row_to_state(
        state, table_id, row_index, next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    InsertTableCol(table_id~, col_index~, width_twips~, id_start~) => {
      let s = apply_insert_table_col_to_state(
        state,
        table_id,
        col_index,
        width_twips,
        next_content_rev,
        Ref(id_start),
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    DeleteTableCol(table_id~, col_index~) => {
      let s = apply_delete_table_col_to_state(
        state, table_id, col_index, next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    AddComment(
      paragraph_id~,
      start_offset~,
      end_offset~,
      author~,
      text~,
      date~,
      id_floor~,
    ) => {
      let (s, _) = apply_add_comment_to_state(
        state,
        paragraph_id,
        start_offset,
        end_offset,
        author,
        text,
        date,
        id_floor,
        Ref(id_floor),
        next_content_rev,
        budget,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    DeleteComment(comment_id~, known_comment_exists~) => {
      let s = apply_delete_comment_to_state(
        state, comment_id, known_comment_exists, next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    AddBookmark(paragraph_id~, start_offset~, end_offset~, name~, id_floor~) => {
      let (s, _) = apply_add_bookmark_to_state(
        state,
        paragraph_id,
        start_offset,
        end_offset,
        name,
        id_floor,
        Ref(id_floor),
        next_content_rev,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    AcceptRevision(rev_id~) => {
      let s = apply_accept_revision_to_state(state, rev_id, next_content_rev)
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    RejectRevision(rev_id~) => {
      let s = apply_reject_revision_to_state(
        state, rev_id, next_content_rev, budget,
      )
      (s.next_state, s.delta_digest, s.mutates_content)
    }
    Batch(ops~, node_id_start~, comment_seq_start~, bookmark_seq_start~) => {
      let alloc = IdAlloc::{
        next_node_id: Ref(node_id_start),
        next_comment_seq: Ref(comment_seq_start),
        next_bookmark_seq: Ref(bookmark_seq_start),
      }
      let (next_state, digest, mutates_content, _, _) = apply_batch_to_state(
        state, ops, next_content_rev, budget, alloc,
      )
      (next_state, digest, mutates_content)
    }
  }
}

///|
/// Optimistically replace `target_para`'s full text relative to `expected_base`.
///
/// Rebases cleanly onto the current head only when `expected_base` lies on the
/// active linear undo history and no intervening commit touched `target_para`.
/// Returns `(new_state_identity, rebased)`.
pub fn DocumentSession::apply_candidate_paragraph_edit(
  self : DocumentSession,
  expected_base~ : @transaction.StateIdentity,
  target_para : @base.NodeId,
  new_text : String,
  expected_base_version? : @base.VersionId,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (@transaction.StateIdentity, Bool) raise @base.CoreError {
  let (outcome, rebased) = self.tx.commit_candidate(
    expected_base~,
    expected_base_version?,
    can_rebase=intervening => {
      for ch in intervening {
        if change_touches_paragraph(ch, target_para) {
          return false
        }
      }
      true
    },
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      guard state.paragraph_by_id(target_para) is Some(p) else {
        raise @base.InvalidTarget(
          reason="paragraph not found: \{target_para.value()}",
        )
      }
      let end_utf16 = p.text.length()
      let step = apply_replace_text_to_state(
        state, target_para, 0, end_utf16, new_text, next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=ReplaceText(
          paragraph_id=target_para,
          start_utf16=0,
          end_utf16~,
          new_text=step.normalized_text,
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
  self.last_changed_ids = ReadOnlyArray::from_array([target_para])
  self.last_layout_change = layout_change_from_state(outcome.snapshot().state())
  (outcome.target_state_identity(), rebased)
}

///|
/// Atomically validate and apply all `ops` in a single `DocumentSession` commit.
///
/// Any failing operation rolls back the entire batch with zero partial state
/// change and unchanged `StateIdentity`, `VersionId`, and undo/redo stacks.
pub fn DocumentSession::apply_atomic_batch(
  self : DocumentSession,
  ops : ReadOnlyArray[DocxBatchOp],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @transaction.StateIdentity raise @base.CoreError {
  if ops.is_empty() {
    cancel.check()
    let snap = self.tx.snapshot()
    self.last_changed_ids = ReadOnlyArray::from_array([])
    self.last_layout_change = None
    return snap.state_identity()
  }
  let alloc = self.clone_id_alloc()
  let node_id_start = alloc.next_node_id.val
  let comment_seq_start = alloc.next_comment_seq.val
  let bookmark_seq_start = alloc.next_bookmark_seq.val
  let mut changed_ids : ReadOnlyArray[@base.NodeId] = ReadOnlyArray::from_array([],
  )
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let (next_state, delta_digest, mutates_content, bytes_delta, touched) = apply_batch_to_state(
        state,
        ops,
        next_content_rev,
        budget,
        alloc,
        cancel=inner_cancel,
      )
      changed_ids = touched
      @transaction.DomainDraft::new(
        next_state~,
        change=Batch(
          ops~,
          node_id_start~,
          comment_seq_start~,
          bookmark_seq_start~,
        ),
        semantic_delta_digest=delta_digest,
        mutates_content~,
        ops_used=ops.length(),
        nodes_delta=0,
        bytes_delta~,
        resources_delta=0,
      )
    },
  )
  self.commit_id_alloc(alloc)
  self.last_changed_ids = changed_ids
  self.last_layout_change = layout_change_from_state(outcome.snapshot().state())
  outcome.target_state_identity()
}

///|
/// Export the active linear transaction log from baseline to head.
pub fn DocumentSession::export_tx_log(
  self : DocumentSession,
) -> @transaction.DomainTxLog[DocumentChange] raise @base.CoreError {
  self.tx.export_tx_log(op_digest=compute_change_op_digest)
}

///|
/// Deterministically replay `log` against `(baseline, baseline_id)` and verify
/// baseline, contiguous sequence numbers, digests, and chained `StateIdentity`.
pub fn DocumentSession::replay_and_verify(
  baseline : @model.DocumentState,
  baseline_id : @transaction.StateIdentity,
  log : @transaction.DomainTxLog[DocumentChange],
  expected_head_id? : @transaction.StateIdentity,
  budget~ : @base.Budget = default_budget(),
) -> (@model.DocumentState, @transaction.StateIdentity) raise @base.CoreError {
  @transaction.DomainSession::verify_and_replay(
    baseline,
    baseline_id,
    log,
    (state, change, next_content_rev) => {
      apply_document_change_to_state(state, change, next_content_rev, budget)
    },
    op_digest=compute_change_op_digest,
    baseline_content_revision=baseline.content_rev(),
    expected_head_id?,
  )
}
