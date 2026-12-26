///|
/// Comment threads (`docx.comments`), tracked changes / `ReviewMark`
/// (`docx.revisions`), personal undo isolation, and IME composition draft
/// staging for P49 DOCX collaboration.

///|
/// Creates a comment thread anchored with start affinity `After` (sticks right)
/// and end affinity `Before` (sticks left) so outer typing never expands the
/// commented range while inner typing stays inside.
pub fn DocxCollabDoc::create_comment(
  self : DocxCollabDoc,
  thread_id : String,
  story_id : String,
  start_utf16 : Int32,
  end_utf16 : Int32,
  body : String,
) -> CommentThread raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  self.validate_write_access(s, start_utf16, end_utf16, is_comment=true)
  guard !self.comments.contains(thread_id) else {
    raise DocxError(
      code=Conflict,
      message="Comment thread '\{thread_id}' already exists",
    )
  }
  let range = self.create_range(story_id, start_utf16, end_utf16)
  let observed_items = self.capture_observed_items(
    story_id, start_utf16, end_utf16,
  )
  let context_snippet = self.slice_stream_text(s, start_utf16, end_utf16)
  let last_para_id = range.start.anchor_para_id
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = CreateCommentOp(
    op_id~,
    lamport~,
    preds~,
    thread_id~,
    author_id=self.actor_id,
    body~,
    range~,
    observed_items~,
    context_snippet~,
    last_para_id~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  let _ = self.undo.record_local_batch({
    tx_id: op_id.key(),
    author_id: self.actor_id,
    origin: origin_comment,
    writes: [
      {
        target: "comment:\{thread_id}",
        op_id: op_id.key(),
        author_id: self.actor_id,
        version: lamport,
        added_structure: true,
      },
    ],
    inverse_label: "create-comment",
    captured_at_ms: lamport.reinterpret_as_int64(),
  })
  self.comments.get(thread_id).unwrap()
}

///|
/// Appends a reply to an existing comment thread.
/// Concurrent resolve + reply keeps the reply and marks `needs_review = true`.
pub fn DocxCollabDoc::reply_comment(
  self : DocxCollabDoc,
  thread_id : String,
  reply_id : String,
  text : String,
) -> CommentReply raise DocxError {
  let thread = match self.comments.get(thread_id) {
    Some(t) => t
    None =>
      raise DocxError(
        code=Unsupported,
        message="Comment thread '\{thread_id}' not found",
      )
  }
  let s = self.require_opened_story(thread.range.start.story_id)
  self.validate_write_access(s, 0, 0, is_comment=true)
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = ReplyCommentOp(
    op_id~,
    lamport~,
    preds~,
    thread_id~,
    reply_id~,
    author_id=self.actor_id,
    text~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  let updated = self.comments.get(thread_id).unwrap()
  updated.replies[updated.replies.length() - 1]
}

///|
/// Resolves or re-opens a comment thread. Concurrent reply + resolve preserves
/// all replies and sets `needs_review = true`.
pub fn DocxCollabDoc::resolve_comment(
  self : DocxCollabDoc,
  thread_id : String,
  resolved : Bool,
) -> CommentThread raise DocxError {
  let thread = match self.comments.get(thread_id) {
    Some(t) => t
    None =>
      raise DocxError(
        code=Unsupported,
        message="Comment thread '\{thread_id}' not found",
      )
  }
  let s = self.require_opened_story(thread.range.start.story_id)
  self.validate_write_access(s, 0, 0, is_comment=true)
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = ResolveCommentOp(
    op_id~,
    lamport~,
    preds~,
    thread_id~,
    resolved~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  self.comments.get(thread_id).unwrap()
}

///|
/// Attempts to undo the creator's comment creation.
/// Strictly preserves peer replies: if any peer replied, returns `Conflicted`
/// without deleting the thread or any peer reply.
pub fn DocxCollabDoc::undo_comment(
  self : DocxCollabDoc,
  thread_id : String,
) -> @crdt.UndoOutcome raise DocxError {
  let thread = match self.comments.get(thread_id) {
    Some(t) => t
    None =>
      raise DocxError(
        code=Unsupported,
        message="Comment thread '\{thread_id}' not found",
      )
  }
  let outcome = self.undo.undo()
  match outcome {
    Conflicted(_) => outcome
    Empty => outcome
    Applied(batch) => {
      // Double-check peer replies invariant directly on the thread state.
      let mut has_peer_reply = false
      for reply in thread.replies {
        if reply.author_id != self.actor_id && !reply.deleted {
          has_peer_reply = true
          break
        }
      }
      if has_peer_reply {
        return Conflicted({
          tx_id: batch.tx_id,
          target: "comment:\{thread_id}",
          location: thread_id,
          peer_author_id: thread.replies[0].author_id,
          reason: "Undoing comment would remove peer replies; replies preserved",
        })
      }
      thread.deleted = true
      Applied(batch)
    }
  }
}

///|
/// Resolves a comment thread's live range. If all observed target items were
/// deleted, marks `thread.orphaned = true` while preserving `context_snippet`
/// and `last_para_id` (never re-anchors to an adjacent paragraph).
pub fn DocxCollabDoc::resolve_comment_range(
  self : DocxCollabDoc,
  thread_id : String,
) -> RangeStatus raise DocxError {
  let thread = match self.comments.get(thread_id) {
    Some(t) => t
    None =>
      raise DocxError(
        code=Unsupported,
        message="Comment thread '\{thread_id}' not found",
      )
  }
  let s = match self.stories.get(thread.range.start.story_id) {
    Some(st) if st.opened => st
    _ => {
      thread.orphaned = true
      return OrphanedRange(
        story_id=thread.range.start.story_id,
        last_para_id=thread.last_para_id,
        context_snippet=thread.context_snippet,
        reason="Owning story unavailable",
      )
    }
  }
  let ds = self.current_delete_set()
  if !thread.observed_items.is_empty() {
    let mut alive_count = 0
    for key in thread.observed_items {
      match parse_yrs_id_key(key) {
        Some(id) => if !ds.contains(id) { alive_count = alive_count + 1 }
        None => ()
      }
    }
    if alive_count == 0 {
      thread.orphaned = true
      return OrphanedRange(
        story_id=thread.range.start.story_id,
        last_para_id=self.resolve_para_alias(thread.last_para_id),
        context_snippet=thread.context_snippet,
        reason="All commented target items deleted",
      )
    }
  }
  let status = self.resolve_range(
    thread.range,
    context_snippet=thread.context_snippet,
  )
  match status {
    OrphanedRange(..) => thread.orphaned = true
    ResolvedRange(..) => {
      thread.orphaned = false
      let _ = s
    }
    InvalidRange(..) => thread.orphaned = true
  }
  status
}

///|
/// Proposes a tracked insertion (`w:ins`) with server-bound `author_id`.
pub fn DocxCollabDoc::propose_insert(
  self : DocxCollabDoc,
  revision_id : String,
  story_id : String,
  utf16_offset : Int32,
  content : String,
) -> ReviewMark raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  guard !self.revisions.contains(revision_id) else {
    raise DocxError(
      code=Conflict,
      message="Revision '\{revision_id}' already exists",
    )
  }
  guard content.length() <= self.budget.max_text_units else {
    raise DocxError(
      code=LimitExceeded,
      message="Revision insert exceeds max text units (\{self.budget.max_text_units})",
    )
  }
  assert_well_formed_utf16(content)
  self.validate_insert_point_protection(s, utf16_offset)
  let text = self.story_text(s)
  assert_fast_utf16_boundary(text, utf16_offset)
  run_yrs_tx(self.collab.raw(), origin_text, _tx => {
    text.insert(utf16_offset, content)
  })
  self.invalidate_ds_cache()
  let end_off = utf16_offset + content.length()
  let range = self.create_range(story_id, utf16_offset, end_off)
  let observed_items = self.capture_observed_items(
    story_id, utf16_offset, end_off,
  )
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = CreateRevisionOp(
    op_id~,
    lamport~,
    preds~,
    revision_id~,
    kind=Insert,
    author_id=self.actor_id,
    range~,
    observed_items~,
    original_text=content,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  self.emitted_revisions = self.emitted_revisions + 1
  self.revisions.get(revision_id).unwrap()
}

///|
/// Proposes a tracked deletion (`w:del`) with server-bound `author_id`.
/// Keeps the original text visible in the stream alongside the delete mark!
pub fn DocxCollabDoc::propose_delete(
  self : DocxCollabDoc,
  revision_id : String,
  story_id : String,
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> ReviewMark raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  guard !self.revisions.contains(revision_id) else {
    raise DocxError(
      code=Conflict,
      message="Revision '\{revision_id}' already exists",
    )
  }
  self.validate_write_access(s, start_utf16, end_utf16)
  let text = self.story_text(s)
  assert_fast_utf16_boundary(text, start_utf16)
  assert_fast_utf16_boundary(text, end_utf16)
  let range = self.create_range(story_id, start_utf16, end_utf16)
  let observed_items = self.capture_observed_items(
    story_id, start_utf16, end_utf16,
  )
  let original_text = self.slice_stream_text(s, start_utf16, end_utf16)
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = CreateRevisionOp(
    op_id~,
    lamport~,
    preds~,
    revision_id~,
    kind=Delete,
    author_id=self.actor_id,
    range~,
    observed_items~,
    original_text~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  self.emitted_revisions = self.emitted_revisions + 1
  self.revisions.get(revision_id).unwrap()
}

///|
/// Applies an Accept/Reject review decision to a `ReviewMark`.
/// Strictly separated from personal undo (uses `origin_review_decision`).
/// Opposite concurrent decisions preserve both decisions, flag conflict, and
/// block ambiguous save.
pub fn DocxCollabDoc::decide_revision(
  self : DocxCollabDoc,
  revision_id : String,
  decision : ReviewDecision,
) -> ReviewMark raise DocxError {
  let _ = match self.revisions.get(revision_id) {
    Some(m) => m
    None =>
      raise DocxError(
        code=Unsupported,
        message="Revision '\{revision_id}' not found",
      )
  }
  match self.role {
    ReadOnly | Commenter =>
      raise DocxError(
        code=Forbidden,
        message="Role cannot accept or reject tracked revisions",
      )
    Editor | Reviewer => ()
  }
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = DecideRevisionOp(
    op_id~,
    lamport~,
    preds~,
    revision_id~,
    author_id=self.actor_id,
    decision~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  self.revisions.get(revision_id).unwrap()
}

///|
/// Returns the rendered plain text for `story_id`.
/// - When `include_pending_deletes = true` (original/review view), items marked
///   with an unsettled `Delete` revision remain visible.
/// - Note: accepting a `Delete` or rejecting an `Insert` physically removes
///   only its `observed_items` from the CRDT stream.
pub fn DocxCollabDoc::view_text(
  self : DocxCollabDoc,
  story_id : String,
  include_pending_deletes~ : Bool = true,
) -> String raise DocxError {
  let s = self.require_opened_story(story_id)
  if include_pending_deletes {
    return self.story_text(s).get_string()
  }
  // Hide items belonging to unsettled Delete marks (clean preview without mutating stream).
  let hidden_ids : Map[String, Bool] = Map([])
  for _, mark in self.revisions {
    if mark.kind == Delete &&
      mark.range.start.story_id == story_id &&
      mark.settled is None &&
      !mark.conflict {
      for item_id in mark.observed_items {
        hidden_ids[item_id] = true
      }
    }
  }
  if hidden_ids.is_empty() {
    return self.story_text(s).get_string()
  }
  let text = self.story_text(s)
  let sb = StringBuilder()
  let total = text.length()
  let mut i = 0
  while i < total {
    match text.sticky_index(i, assoc=@yrs.Assoc::After) {
      Some(si) =>
        match si.id() {
          Some(id) =>
            if !hidden_ids.contains(yrs_id_key(id)) {
              let ch = self.slice_stream_text(s, i, i + 1)
              sb.write_string(ch)
            }
          None => ()
        }
      None => ()
    }
    i = i + 1
  }
  sb.to_string()
}

///|
/// Starts a local-only IME composition draft anchored via `StoryPoint`.
/// Never emits a revision, CRDT write, or presence event during composition.
pub fn DocxCollabDoc::begin_ime_draft(
  self : DocxCollabDoc,
  draft_id : String,
  story_id : String,
  utf16_offset : Int32,
) -> ImeDraft raise DocxError {
  let _ = self.require_opened_story(story_id)
  let anchor = self.create_point(story_id, utf16_offset, After)
  let draft : ImeDraft = {
    draft_id,
    story_id,
    anchor,
    text: "",
    status: Active,
  }
  self.ime_drafts[draft_id] = draft
  draft
}

///|
/// Updates pre-edit IME composition text locally without emitting any CRDT op,
/// revision, or presence update.
pub fn DocxCollabDoc::update_ime_draft(
  self : DocxCollabDoc,
  draft_id : String,
  preedit_text : String,
) -> ImeDraft raise DocxError {
  let draft = match self.ime_drafts.get(draft_id) {
    Some(d) => d
    None =>
      raise DocxError(
        code=Unsupported,
        message="IME draft '\{draft_id}' not found",
      )
  }
  guard draft.status == Active else {
    raise DocxError(
      code=Conflict,
      message="IME draft '\{draft_id}' is no longer active",
    )
  }
  draft.text = preedit_text
  draft
}

///|
/// Commits a finished IME composition draft ONCE at its resolved sticky offset.
/// If the target anchor was deleted or permission was revoked while composing,
/// returns `NeedsExportOrReselect` preserving the draft text without mutating.
pub fn DocxCollabDoc::commit_ime_draft(
  self : DocxCollabDoc,
  draft_id : String,
) -> ImeDraftStatus raise DocxError {
  let draft = match self.ime_drafts.get(draft_id) {
    Some(d) => d
    None =>
      raise DocxError(
        code=Unsupported,
        message="IME draft '\{draft_id}' not found",
      )
  }
  guard draft.status == Active else { return draft.status }
  let s = match self.stories.get(draft.story_id) {
    Some(st) if st.opened => st
    _ => {
      let st : ImeDraftStatus = NeedsExportOrReselect(
        reason="Target story unavailable or unopened",
        draft_text=draft.text,
      )
      draft.status = st
      return st
    }
  }
  // Check if anchor was invalidated/orphaned or if target item was deleted.
  let ds = self.current_delete_set()
  let mut target_deleted = false
  match draft.anchor.right {
    Some(tok) =>
      match decode_sticky_token(tok) {
        Some(si) =>
          match si.id() {
            Some(id) => if ds.contains(id) { target_deleted = true }
            None => ()
          }
        None => target_deleted = true
      }
    None => ()
  }
  let resolved_offset = match self.resolve_point(draft.anchor) {
    Resolved(utf16_offset~, approx_boundary~, ..) =>
      if target_deleted && approx_boundary {
        let st : ImeDraftStatus = NeedsExportOrReselect(
          reason="IME target anchor was deleted during composition",
          draft_text=draft.text,
        )
        draft.status = st
        return st
      } else {
        utf16_offset
      }
    Orphaned(reason~, ..) => {
      let st : ImeDraftStatus = NeedsExportOrReselect(
        reason~,
        draft_text=draft.text,
      )
      draft.status = st
      return st
    }
    Invalid(reason~, ..) => {
      let st : ImeDraftStatus = NeedsExportOrReselect(
        reason~,
        draft_text=draft.text,
      )
      draft.status = st
      return st
    }
  }
  // Re-validate permission/protection/locks right at commit time.
  let access_ok = try {
    self.validate_insert_point_protection(s, resolved_offset)
    true
  } catch {
    _ => false
  }
  if !access_ok {
    let st : ImeDraftStatus = NeedsExportOrReselect(
      reason="Permission revoked or target protected during IME composition",
      draft_text=draft.text,
    )
    draft.status = st
    return st
  }
  let _ = self.insert_text(draft.story_id, resolved_offset, draft.text)
  let st : ImeDraftStatus = Committed(utf16_offset=resolved_offset)
  draft.status = st
  st
}

///|
/// Cancels an active IME draft with zero CRDT or revision trace.
pub fn DocxCollabDoc::cancel_ime_draft(
  self : DocxCollabDoc,
  draft_id : String,
) -> Unit {
  match self.ime_drafts.get(draft_id) {
    Some(d) => {
      d.text = ""
      d.status = Cancelled
    }
    None => ()
  }
}
