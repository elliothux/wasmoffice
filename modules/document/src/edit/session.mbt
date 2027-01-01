///|
/// Atomic DOCX editing session backed by a single authoritative
/// `wasmoffice/core/transaction.DomainSession`.

///|
fn default_budget() -> @base.Budget {
  try! @base.Budget::new(
    max_ops=1000000,
    max_nodes=1000000,
    max_bytes=268435456,
    max_resources=65536,
  )
}

///|
/// Immutable semantic change record emitted by `DocumentSession` commits.
#derive(Debug, Eq)
pub(all) enum DocumentChange {
  ReplaceText(
    paragraph_id~ : @base.NodeId,
    start_utf16~ : Int32,
    end_utf16~ : Int32,
    new_text~ : String,
  )
  AttachAnchor(paragraph_id~ : @base.NodeId, anchor_id~ : String)
}

///|
/// Stateful document editing session enforcing 4-tier extension safety and atomic undo/redo.
struct DocumentSession {
  tx : @transaction.DomainSession[@model.DocumentState, DocumentChange]
}

///|
/// Create a `DocumentSession` from parsed paragraphs and document metadata.
pub fn DocumentSession::new(
  doc_id~ : @base.DocumentId,
  origin_digest~ : String,
  paragraphs~ : Array[@model.Paragraph],
  resources~ : ReadOnlyArray[@base.LogicalResourceRef] = ReadOnlyArray::from_array([],
  ),
  protection~ : @model.ProtectionState = @model.ProtectionState::none(),
  extensions~ : @model.ExtensionSummary = @model.ExtensionSummary::empty(),
  layout_snapshot~ : @model.DocLayoutSnapshot? = None,
) -> DocumentSession raise @base.CoreError {
  let state = @model.DocumentState::new(
    paragraphs~,
    resources~,
    protection~,
    extensions~,
    content_rev=@base.ContentRevision::new(0UL),
    layout_snapshot~,
  )
  let initial_state_digest = compute_initial_state_digest(state)
  let tx : @transaction.DomainSession[@model.DocumentState, DocumentChange] = @transaction.DomainSession::new(
    doc_id~,
    origin_digest~,
    initial_state=state,
    initial_state_digest~,
  )
  { tx, }
}

///|
/// Convenience constructor for plain-text paragraph sessions (primarily for tests).
pub fn DocumentSession::from_texts(
  doc_id~ : @base.DocumentId,
  origin_digest~ : String,
  texts~ : Array[String],
  protection~ : @model.ProtectionState = @model.ProtectionState::none(),
) -> DocumentSession raise @base.CoreError {
  let paragraphs : Array[@model.Paragraph] = Array(capacity=texts.length())
  for i in 0..<texts.length() {
    paragraphs.push(
      @model.Paragraph::new(
        id=@base.NodeId::new((i + 1).to_uint64()),
        text=texts[i],
      ),
    )
  }
  DocumentSession::new(doc_id~, origin_digest~, paragraphs~, protection~)
}

///|
/// Return the current immutable `DocumentState`.
pub fn DocumentSession::state(
  self : DocumentSession,
) -> @model.DocumentState raise @base.CoreError {
  self.tx.state()
}

///|
/// Return the current authoritative transaction `DomainSnapshot`.
pub fn DocumentSession::snapshot(
  self : DocumentSession,
) -> @transaction.DomainSnapshot[@model.DocumentState] raise @base.CoreError {
  self.tx.snapshot()
}

///|
/// Return whether this session has been closed.
pub fn DocumentSession::is_closed(self : DocumentSession) -> Bool {
  self.tx.is_closed()
}

///|
/// Return whether an undo step is available.
pub fn DocumentSession::can_undo(self : DocumentSession) -> Bool {
  self.tx.can_undo()
}

///|
/// Return whether a redo step is available.
pub fn DocumentSession::can_redo(self : DocumentSession) -> Bool {
  self.tx.can_redo()
}

///|
fn check_document_mutable(
  state : @model.DocumentState,
) -> Unit raise @base.CoreError {
  let protection = state.protection()
  if protection.is_protected() {
    let reason = match protection.reason {
      Some(r) => r
      None =>
        if protection.signed {
          "document is digitally signed"
        } else {
          "document is protected against editing"
        }
    }
    raise @base.ResourceViolation(reason~, resource=None)
  }
}

///|
/// Atomically replace UTF-16 range `[start_utf16, end_utf16)` inside `paragraph_id`.
///
/// Rejects L4 protected/signed documents, read-only paragraphs, invalid UTF-16
/// boundaries, invalid XML 1.0 text, L3 `ProtectedSpan` overlaps, and edits
/// conflicting with non-migratable `InlineAnchor`s with zero mutation.
pub fn replace_text(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  start_utf16 : Int32,
  end_utf16 : Int32,
  new_text : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  cancel.check()
  let cur_state = session.tx.state()
  permissions.require(
    @base.Permission::EditContent,
    detail="replace_text requires EditContent permission",
  )
  check_document_mutable(cur_state)
  guard cur_state.paragraph_by_id(paragraph_id) is Some(paragraph) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  if paragraph.readonly_reason is Some(reason) {
    raise @base.ResourceViolation(
      reason="paragraph is read-only: \{reason}",
      resource=None,
    )
  }
  let text_len = paragraph.text.length()
  guard start_utf16 >= 0 && end_utf16 >= start_utf16 && end_utf16 <= text_len else {
    raise @base.OutOfBounds(index=end_utf16, len=text_len)
  }
  guard is_utf16_boundary(paragraph.text, start_utf16) &&
    is_utf16_boundary(paragraph.text, end_utf16) else {
    raise @base.InvalidTarget(
      reason="edit range [\{start_utf16}, \{end_utf16}) splits a UTF-16 surrogate pair",
    )
  }
  let normalized_text = normalize_line_endings(new_text)
  guard is_valid_xml_text(normalized_text) else {
    raise @base.InvalidTarget(
      reason="replacement text contains invalid XML 1.0 or UTF-16 characters",
    )
  }
  let edit = make_text_edit(
    paragraph_id, start_utf16, end_utf16, normalized_text,
  )
  check_edit_against_spans_and_anchors(paragraph, start_utf16, end_utf16, edit)
  let old_slice = if start_utf16 < end_utf16 {
    paragraph.text.unsafe_substring(start=start_utf16, end=end_utf16)
  } else {
    ""
  }
  if old_slice == normalized_text {
    return cur_state
  }
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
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
      let semantic_delta_digest = compute_replace_delta_digest(
        paragraph_id, start_utf16, end_utf16, normalized_text, next_anchors,
      )
      let bytes_delta = utf16_bytes_delta(normalized_text, budget)
      @transaction.DomainDraft::new(
        next_state~,
        change=ReplaceText(
          paragraph_id~,
          start_utf16~,
          end_utf16~,
          new_text=normalized_text,
        ),
        semantic_delta_digest~,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta~,
        resources_delta=0,
      )
    },
  )
  outcome.snapshot().state()
}

///|
/// Atomically replace the entire text content of `paragraph_id`.
pub fn replace_paragraph_text(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  new_text : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let state = session.tx.state()
  guard state.paragraph_by_id(paragraph_id) is Some(paragraph) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  replace_text(
    session,
    paragraph_id,
    0,
    paragraph.text.length(),
    new_text,
    permissions~,
    budget~,
    cancel~,
  )
}

///|
/// Attach a user `InlineAnchor` to `paragraph_id` without bumping `ContentRevision`.
pub fn attach_anchor(
  session : DocumentSession,
  paragraph_id : @base.NodeId,
  anchor : @model.InlineAnchor,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, _next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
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
      let semantic_delta_digest = compute_attach_anchor_digest(
        paragraph_id, anchor,
      )
      let bytes_delta = utf16_bytes_delta(anchor.id, budget)
      @transaction.DomainDraft::new(
        next_state~,
        change=AttachAnchor(paragraph_id~, anchor_id=anchor.id),
        semantic_delta_digest~,
        mutates_content=false,
        ops_used=1,
        nodes_delta=0,
        bytes_delta~,
        resources_delta=0,
      )
    },
  )
  outcome.snapshot().state()
}

///|
/// Undo the most recent atomic commit, restoring exact text, runs, anchors,
/// protected spans, and `dirty` flags.
pub fn undo(
  session : DocumentSession,
) -> @model.DocumentState? raise @base.CoreError {
  match session.tx.undo() {
    None => None
    Some(snap) => Some(snap.state())
  }
}

///|
/// Redo the most recently undone atomic commit.
pub fn redo(
  session : DocumentSession,
) -> @model.DocumentState? raise @base.CoreError {
  match session.tx.redo() {
    None => None
    Some(snap) => Some(snap.state())
  }
}

///|
/// Close the editing session and release undo/redo state. Idempotent.
pub fn close(session : DocumentSession) -> Unit {
  session.tx.close()
}
