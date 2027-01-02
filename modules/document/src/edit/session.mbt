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
  InsertTableRow(
    table_id~ : @base.NodeId,
    row_index~ : Int32,
    id_start~ : UInt64,
  )
  DeleteTableRow(table_id~ : @base.NodeId, row_index~ : Int32)
  InsertTableCol(
    table_id~ : @base.NodeId,
    col_index~ : Int32,
    width_twips~ : Int32,
    id_start~ : UInt64,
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
  Batch(
    ops~ : ReadOnlyArray[DocxBatchOp],
    node_id_start~ : UInt64,
    comment_seq_start~ : UInt64,
    bookmark_seq_start~ : UInt64,
  )
}

///|
/// Per-transaction layout change classification for incremental view updates.
#derive(Debug, Eq)
pub(all) enum LayoutChangeKind {
  None
  PlainParagraphText(ReadOnlyArray[@base.NodeId])
  FullResync
}

///|
/// Monotonic non-undoable ID allocator held by `DocumentSession` (G01).
priv struct IdAlloc {
  next_node_id : Ref[UInt64]
  next_comment_seq : Ref[UInt64]
  next_bookmark_seq : Ref[UInt64]
}

///|
/// Stateful document editing session enforcing 4-tier extension safety and atomic undo/redo.
struct DocumentSession {
  tx : @transaction.DomainSession[@model.DocumentState, DocumentChange]
  mut last_changed_ids : ReadOnlyArray[@base.NodeId]
  mut last_layout_change : LayoutChangeKind
  mut next_node_id : UInt64
  mut next_comment_seq : UInt64
  mut next_bookmark_seq : UInt64
}

///|
fn layout_change_from_state(state : @model.DocumentState) -> LayoutChangeKind {
  if state.last_commit_is_plain_text() {
    let ids = state.last_changed_paragraph_ids()
    if ids.is_empty() {
      FullResync
    } else {
      PlainParagraphText(ids)
    }
  } else {
    FullResync
  }
}

///|
fn compute_initial_next_node_id(paragraphs : Array[@model.Paragraph]) -> UInt64 {
  let mut max_id = 0UL
  for p in paragraphs {
    let key = p.id.value()
    if key > max_id && key < 0x8000000000000000UL {
      max_id = key
    }
  }
  max_id + 1UL
}

///|
fn DocumentSession::clone_id_alloc(self : DocumentSession) -> IdAlloc {
  {
    next_node_id: Ref(self.next_node_id),
    next_comment_seq: Ref(self.next_comment_seq),
    next_bookmark_seq: Ref(self.next_bookmark_seq),
  }
}

///|
fn DocumentSession::commit_id_alloc(
  self : DocumentSession,
  alloc : IdAlloc,
) -> Unit {
  if alloc.next_node_id.val > self.next_node_id {
    self.next_node_id = alloc.next_node_id.val
  }
  if alloc.next_comment_seq.val > self.next_comment_seq {
    self.next_comment_seq = alloc.next_comment_seq.val
  }
  if alloc.next_bookmark_seq.val > self.next_bookmark_seq {
    self.next_bookmark_seq = alloc.next_bookmark_seq.val
  }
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
  tables~ : ReadOnlyArray[@model.TableModel] = ReadOnlyArray::from_array([]),
  revisions~ : ReadOnlyArray[@model.RevisionModel] = ReadOnlyArray::from_array([]),
  next_comment_seq~ : UInt64 = 1UL,
  next_bookmark_seq~ : UInt64 = 1UL,
) -> DocumentSession raise @base.CoreError {
  let state = @model.DocumentState::new(
    paragraphs~,
    resources~,
    protection~,
    extensions~,
    content_rev=@base.ContentRevision::new(0UL),
    layout_snapshot~,
    tables~,
    revisions~,
  )
  let initial_state_digest = compute_initial_state_digest(state)
  let tx : @transaction.DomainSession[@model.DocumentState, DocumentChange] = @transaction.DomainSession::new(
    doc_id~,
    origin_digest~,
    initial_state=state,
    initial_state_digest~,
  )
  {
    tx,
    last_changed_ids: ReadOnlyArray::from_array([]),
    last_layout_change: None,
    next_node_id: compute_initial_next_node_id(paragraphs),
    next_comment_seq,
    next_bookmark_seq,
  }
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
/// Return the paragraph `NodeId` values modified by the most recent commit, undo, or redo.
pub fn DocumentSession::last_changed_paragraph_ids(
  self : DocumentSession,
) -> ReadOnlyArray[@base.NodeId] {
  self.last_changed_ids
}

///|
/// Return the layout invalidation classification of the most recent commit, undo, or redo.
pub fn DocumentSession::last_layout_change(
  self : DocumentSession,
) -> LayoutChangeKind {
  self.last_layout_change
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
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail=reason,
    )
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
    raise @base.UnsupportedConstruct(reason="paragraph is read-only: \{reason}")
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
    session.last_changed_ids = ReadOnlyArray::from_array([])
    session.last_layout_change = None
    return cur_state
  }
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_replace_text_to_state(
        state, paragraph_id, start_utf16, end_utf16, normalized_text, next_content_rev,
        budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=ReplaceText(
          paragraph_id~,
          start_utf16~,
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
  let next_state = outcome.snapshot().state()
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = layout_change_from_state(next_state)
  next_state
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
      let step = apply_attach_anchor_to_state(
        state, paragraph_id, anchor, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=AttachAnchor(paragraph_id~, anchor~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=false,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = ReadOnlyArray::from_array([paragraph_id])
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}

///|
/// Undo the most recent atomic commit, restoring exact text, runs, anchors,
/// protected spans, and `dirty` flags.
pub fn undo(
  session : DocumentSession,
) -> @model.DocumentState? raise @base.CoreError {
  let before_state = if session.can_undo() {
    Some(session.tx.state())
  } else {
    None
  }
  match session.tx.undo() {
    None => {
      session.last_layout_change = None
      None
    }
    Some(snap) => {
      match before_state {
        Some(prev) => {
          session.last_changed_ids = prev.last_changed_paragraph_ids()
          session.last_layout_change = layout_change_from_state(prev)
        }
        None => {
          session.last_changed_ids = ReadOnlyArray::from_array([])
          session.last_layout_change = FullResync
        }
      }
      Some(snap.state())
    }
  }
}

///|
/// Redo the most recently undone atomic commit.
pub fn redo(
  session : DocumentSession,
) -> @model.DocumentState? raise @base.CoreError {
  match session.tx.redo() {
    None => {
      session.last_layout_change = None
      None
    }
    Some(snap) => {
      let state = snap.state()
      session.last_changed_ids = state.last_changed_paragraph_ids()
      session.last_layout_change = layout_change_from_state(state)
      Some(state)
    }
  }
}

///|
/// Close the editing session and release undo/redo state. Idempotent.
pub fn close(session : DocumentSession) -> Unit {
  session.last_changed_ids = ReadOnlyArray::from_array([])
  session.last_layout_change = None
  session.tx.close()
}
