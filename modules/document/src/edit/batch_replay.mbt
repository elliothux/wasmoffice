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
    raise @base.ResourceViolation(
      reason="paragraph is read-only: \{reason}",
      resource=None,
    )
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
  )
  let delta_digest = compute_replace_delta_digest(
    paragraph_id, start_utf16, end_utf16, normalized_text, next_anchors,
  )
  let bytes_delta = utf16_bytes_delta(normalized_text, budget)
  {
    next_state,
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
    raise @base.ResourceViolation(
      reason="cannot modify anchors on protected document",
      resource=None,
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
fn apply_batch_to_state(
  state : @model.DocumentState,
  ops : ReadOnlyArray[DocxBatchOp],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> (@model.DocumentState, String, Bool, Int32, ReadOnlyArray[@base.NodeId]) raise @base.CoreError {
  let mut cur_state = state
  let mut mutates_content = false
  let mut total_bytes = 0
  let changed_ids : Array[@base.NodeId] = []
  let seen_ids : Map[UInt64, Bool] = Map([])
  let h = DigestHasher::new()
  h.write_string("doc-batch-v1")
  h.write_int(ops.length())
  for op in ops {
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
        if !seen_ids.contains(paragraph_id.value()) {
          seen_ids[paragraph_id.value()] = true
          changed_ids.push(paragraph_id)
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
        if !seen_ids.contains(paragraph_id.value()) {
          seen_ids[paragraph_id.value()] = true
          changed_ids.push(paragraph_id)
        }
        s
      }
      AttachAnchor(paragraph_id~, anchor~) => {
        let s = apply_attach_anchor_to_state(
          cur_state, paragraph_id, anchor, budget,
        )
        h.write_int(3)
        h.write_u64(paragraph_id.value())
        h.write_string(s.delta_digest)
        if !seen_ids.contains(paragraph_id.value()) {
          seen_ids[paragraph_id.value()] = true
          changed_ids.push(paragraph_id)
        }
        s
      }
    }
    cur_state = step.next_state
    if step.mutates_content {
      mutates_content = true
    }
    total_bytes = checked_add_bytes(total_bytes, step.bytes_delta, budget)
  }
  (
    cur_state,
    h.finish(),
    mutates_content,
    total_bytes,
    ReadOnlyArray::from_array(changed_ids),
  )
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
    Batch(ops~) => {
      let (next_state, digest, mutates_content, _, _) = apply_batch_to_state(
        state, ops, next_content_rev, budget,
      )
      (next_state, digest, mutates_content)
    }
  }
}

///|
fn compute_change_op_digest(change : DocumentChange) -> UInt64 {
  let h = DigestHasher::new()
  match change {
    ReplaceText(paragraph_id~, start_utf16~, end_utf16~, new_text~) => {
      h.write_int(1)
      h.write_u64(paragraph_id.value())
      h.write_int(start_utf16)
      h.write_int(end_utf16)
      h.write_string(new_text)
    }
    AttachAnchor(paragraph_id~, anchor~) => {
      h.write_int(2)
      h.write_u64(paragraph_id.value())
      h.write_anchor(anchor)
    }
    Batch(ops~) => {
      h.write_int(3)
      h.write_int(ops.length())
      for op in ops {
        match op {
          ReplaceParagraphText(paragraph_id~, new_text~) => {
            h.write_int(1)
            h.write_u64(paragraph_id.value())
            h.write_string(new_text)
          }
          ReplaceText(paragraph_id~, start_utf16~, end_utf16~, new_text~) => {
            h.write_int(2)
            h.write_u64(paragraph_id.value())
            h.write_int(start_utf16)
            h.write_int(end_utf16)
            h.write_string(new_text)
          }
          AttachAnchor(paragraph_id~, anchor~) => {
            h.write_int(3)
            h.write_u64(paragraph_id.value())
            h.write_anchor(anchor)
          }
        }
      }
    }
  }
  h.h1
}

///|
fn change_touches_paragraph(
  change : DocumentChange,
  target_para : @base.NodeId,
) -> Bool {
  match change {
    ReplaceText(paragraph_id~, ..) => paragraph_id == target_para
    AttachAnchor(paragraph_id~, ..) => paragraph_id == target_para
    Batch(ops~) => {
      for op in ops {
        match op {
          ReplaceParagraphText(paragraph_id~, ..)
          | ReplaceText(paragraph_id~, ..)
          | AttachAnchor(paragraph_id~, ..) =>
            if paragraph_id == target_para {
              return true
            }
        }
      }
      false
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
    return snap.state_identity()
  }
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
        state, ops, next_content_rev, budget,
      )
      changed_ids = touched
      @transaction.DomainDraft::new(
        next_state~,
        change=Batch(ops~),
        semantic_delta_digest=delta_digest,
        mutates_content~,
        ops_used=ops.length(),
        nodes_delta=0,
        bytes_delta~,
        resources_delta=0,
      )
    },
  )
  self.last_changed_ids = changed_ids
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
