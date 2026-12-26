///|
/// Story tree, paragraph split/merge with alias retention, atomic table/embed
/// slots, sticky anchors (`StoryPoint` / `StoryRange`), budget & protection
/// guards, and `@crdt.CollabDoc`-backed UTF-16 streams.

///|
/// Stream segment produced by projecting a story's Yrs text/embed sequence.
#derive(Eq, Debug)
pub(all) enum StreamSegment {
  TextRun(
    para_id~ : String,
    raw_start~ : Int32,
    raw_end~ : Int32,
    text~ : String,
  )
  ParaMarker(para_id~ : String, raw_offset~ : Int32)
  SlotMarker(slot_id~ : String, kind~ : String, raw_offset~ : Int32)
}

///|
/// Per-story state. Each story owns its own Yrs text root so local edits never
/// scan unrelated stories.
pub struct StoryState {
  story_id : String
  kind : StoryKind
  opened : Bool
  original_payload : Bytes?
  crdt_root : String
  mut protection : DocxProtectionMode
  initial_para_id : String
  para_order : Array[String]
  para_props : Map[String, ParagraphProps]
  deleted_paras : Map[String, Bool]
  slots : Map[String, SlotMeta]
  locked_controls : Array[LockedControl]
  field_ranges : Array[FieldBoundaryRange]
  active_input_style : Map[String, AttrValue]
  active_opaque_style : Map[String, String]
  format_ops : Map[String, FormatOp]
  // Maps item_id -> (key -> list of op_ids) for targeted formatting without scanning whole doc.
  item_formats : Map[String, Map[String, Array[String]]]
  // Tracks which item_ids were inserted with an active input style.
  item_initial_style : Map[String, Array[(String, AttrValue)]]
  item_initial_opaque : Map[String, Array[(String, String)]]
  deleted_container_peer_writes : Map[String, Array[String]]
}

///|
/// Immutable replica operation carried in `DocxReplicaDelta`.
#derive(Eq, Debug)
pub(all) enum DocxReplicaOp {
  SplitParaOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    story_id~ : String,
    parent_para_id~ : String,
    new_para_id~ : String,
    props~ : ParagraphProps,
  )
  MergeParaOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    story_id~ : String,
    left_para_id~ : String,
    right_para_id~ : String,
    keep_left_props~ : Bool,
  )
  RegisterTableOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    story_id~ : String,
    table_id~ : String,
    rows~ : Array[TableRowMeta],
  )
  RegisterEmbedOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    story_id~ : String,
    slot_id~ : String,
    embed_kind~ : String,
    payload_ref~ : String,
    locked~ : Bool,
  )
  DeleteContainerOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    story_id~ : String,
    container_id~ : String,
  )
  ContainerPeerWriteOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    story_id~ : String,
    container_id~ : String,
    content~ : String,
  )
  FormatAttrOp(op~ : FormatOp)
  CreateCommentOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    thread_id~ : String,
    author_id~ : String,
    body~ : String,
    range~ : StoryRange,
    observed_items~ : Array[String],
    context_snippet~ : String,
    last_para_id~ : String,
  )
  ReplyCommentOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    thread_id~ : String,
    reply_id~ : String,
    author_id~ : String,
    text~ : String,
  )
  ResolveCommentOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    thread_id~ : String,
    resolved~ : Bool,
  )
  CreateRevisionOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    revision_id~ : String,
    kind~ : ReviewKind,
    author_id~ : String,
    range~ : StoryRange,
    observed_items~ : Array[String],
    original_text~ : String,
  )
  DecideRevisionOp(
    op_id~ : @crdt.OpId,
    lamport~ : UInt64,
    preds~ : Array[@crdt.OpId],
    revision_id~ : String,
    author_id~ : String,
    decision~ : ReviewDecision,
  )
}

///|
/// Collaborative DOCX engine wrapping `@crdt.CollabDoc` and story/review state.
pub struct DocxCollabDoc {
  generation : String
  actor_id : String
  replica_id : String
  mut role : DocxRole
  mut protection : DocxProtectionMode
  budget : DocxBudget
  collab : @crdt.CollabDoc
  stories : Map[String, StoryState]
  para_aliases : Map[String, ParaMergeAlias]
  para_to_story : Map[String, String]
  slot_to_story : Map[String, String]
  comments : Map[String, CommentThread]
  revisions : Map[String, ReviewMark]
  conflicts : Array[DocxConflict]
  undo : @crdt.AuthorUndoManager
  mut lamport : UInt64
  mut counter : UInt64
  mut frontier : Array[@crdt.OpId]
  applied_ops : Map[String, DocxReplicaOp]
  op_log : Array[DocxReplicaOp]
  ime_drafts : Map[String, ImeDraft]
  mut emitted_revisions : Int32
  emitted_presence : Int32
  mut last_edit_stories_scanned : Int32
  mut cached_ds : @yrs.IdSet?
  mut ds_dirty : Bool
}

///|
pub let origin_text : Bytes = b"docx:text"

///|
pub let origin_comment : Bytes = b"docx:comment"

///|
pub let origin_review_decision : Bytes = b"docx:review-decision"

///|
pub let origin_remote : Bytes = b"docx:remote"

///|
pub fn DocxCollabDoc::new(
  generation~ : String,
  actor_id~ : String,
  replica_id~ : String,
  client_id~ : UInt64,
  role~ : DocxRole = Editor,
  protection~ : DocxProtectionMode = Unprotected,
  budget~ : DocxBudget = DocxBudget::default(),
  main_story_id~ : String = "main",
  initial_para_id~ : String = "p0",
) -> DocxCollabDoc {
  let collab = @crdt.CollabDoc::new(
    client_id,
    guid=generation,
    budget=budget.crdt_budget,
  )
  let undo = @crdt.AuthorUndoManager::new(actor_id, tracked_origins=[
    origin_text, origin_comment,
  ])
  let doc : DocxCollabDoc = {
    generation,
    actor_id,
    replica_id,
    role,
    protection,
    budget,
    collab,
    stories: Map([]),
    para_aliases: Map([]),
    para_to_story: Map([]),
    slot_to_story: Map([]),
    comments: Map([]),
    revisions: Map([]),
    conflicts: [],
    undo,
    lamport: 0UL,
    counter: 0UL,
    frontier: [],
    applied_ops: Map([]),
    op_log: [],
    ime_drafts: Map([]),
    emitted_revisions: 0,
    emitted_presence: 0,
    last_edit_stories_scanned: 0,
    cached_ds: None,
    ds_dirty: true,
  }
  doc.register_story_internal(
    main_story_id,
    MainBody,
    initial_para_id,
    ParagraphProps::default(),
    opened=true,
    original_payload=None,
  )
  doc
}

///|
fn DocxCollabDoc::register_story_internal(
  self : DocxCollabDoc,
  story_id : String,
  kind : StoryKind,
  initial_para_id : String,
  props : ParagraphProps,
  opened~ : Bool,
  original_payload~ : Bytes?,
) -> Unit {
  if self.stories.contains(story_id) {
    return
  }
  let para_props : Map[String, ParagraphProps] = Map([])
  para_props[initial_para_id] = props
  let state : StoryState = {
    story_id,
    kind,
    opened,
    original_payload,
    crdt_root: story_crdt_root(story_id),
    protection: Unprotected,
    initial_para_id,
    para_order: [initial_para_id],
    para_props,
    deleted_paras: Map([]),
    slots: Map([]),
    locked_controls: [],
    field_ranges: [],
    active_input_style: Map([]),
    active_opaque_style: Map([]),
    format_ops: Map([]),
    item_formats: Map([]),
    item_initial_style: Map([]),
    item_initial_opaque: Map([]),
    deleted_container_peer_writes: Map([]),
  }
  self.stories[story_id] = state
  self.para_to_story[initial_para_id] = story_id
  if opened {
    let _ = self.collab.raw().get_or_insert_text(state.crdt_root)
  }
}

///|
/// Registers an opened editable story (e.g. a table cell sub-story or opened header).
pub fn DocxCollabDoc::register_story(
  self : DocxCollabDoc,
  story_id : String,
  kind : StoryKind,
  initial_para_id : String,
  props~ : ParagraphProps = ParagraphProps::default(),
) -> Unit {
  self.register_story_internal(
    story_id,
    kind,
    initial_para_id,
    props,
    opened=true,
    original_payload=None,
  )
}

///|
/// Registers an unopened story (e.g. header/footer/footnote) whose original
/// XML/binary payload is preserved verbatim and writes are rejected.
pub fn DocxCollabDoc::register_unopened_story(
  self : DocxCollabDoc,
  story_id : String,
  kind : StoryKind,
  original_payload : Bytes,
) -> Unit {
  self.register_story_internal(
    story_id,
    kind,
    "__unopened__:\{story_id}",
    ParagraphProps::default(),
    opened=false,
    original_payload=Some(original_payload),
  )
}

///|
/// Returns the preserved raw payload of an unopened story.
pub fn DocxCollabDoc::unopened_payload(
  self : DocxCollabDoc,
  story_id : String,
) -> Bytes? {
  match self.stories.get(story_id) {
    Some(s) if !s.opened => s.original_payload
    _ => None
  }
}

///|
/// Updates the session role (e.g. for testing permission revocation during IME).
pub fn DocxCollabDoc::set_role(self : DocxCollabDoc, role : DocxRole) -> Unit {
  self.role = role
}

///|
/// Updates document-level protection mode.
pub fn DocxCollabDoc::set_protection(
  self : DocxCollabDoc,
  mode : DocxProtectionMode,
) -> Unit {
  self.protection = mode
}

///|
/// Updates story-level protection mode.
pub fn DocxCollabDoc::set_story_protection(
  self : DocxCollabDoc,
  story_id : String,
  mode : DocxProtectionMode,
) -> Unit raise DocxError {
  let s = self.require_story(story_id)
  s.protection = mode
}

///|
/// Registers a locked content control range in `story_id`.
pub fn DocxCollabDoc::add_locked_control(
  self : DocxCollabDoc,
  story_id : String,
  control : LockedControl,
) -> Unit raise DocxError {
  let s = self.require_opened_story(story_id)
  s.locked_controls.push(control)
}

///|
/// Registers a field boundary range in `story_id`.
pub fn DocxCollabDoc::add_field_boundary(
  self : DocxCollabDoc,
  story_id : String,
  field : FieldBoundaryRange,
) -> Unit raise DocxError {
  let s = self.require_opened_story(story_id)
  s.field_ranges.push(field)
}

///|
fn DocxCollabDoc::next_op(
  self : DocxCollabDoc,
) -> (@crdt.OpId, UInt64, Array[@crdt.OpId]) {
  self.counter = self.counter + 1UL
  self.lamport = self.lamport + 1UL
  let id : @crdt.OpId = {
    replica_id: self.replica_id,
    counter: self.counter,
    step: 0,
  }
  let preds = self.frontier.copy()
  (id, self.lamport, preds)
}

///|
fn DocxCollabDoc::record_local_op(
  self : DocxCollabDoc,
  op : DocxReplicaOp,
) -> Unit {
  let id = replica_op_id(op)
  let lam = replica_op_lamport(op)
  if lam > self.lamport {
    self.lamport = lam
  }
  let key = id.key()
  if !self.applied_ops.contains(key) {
    self.applied_ops[key] = op
    self.op_log.push(op)
    self.frontier = [id]
  }
}

///|
fn DocxCollabDoc::invalidate_ds_cache(self : DocxCollabDoc) -> Unit {
  self.ds_dirty = true
}

///|
fn DocxCollabDoc::current_delete_set(self : DocxCollabDoc) -> @yrs.IdSet {
  if self.ds_dirty || self.cached_ds is None {
    let ds = self.collab.delete_set()
    self.cached_ds = Some(ds)
    self.ds_dirty = false
    ds
  } else {
    self.cached_ds.unwrap()
  }
}

///|
fn DocxCollabDoc::push_conflict(
  self : DocxCollabDoc,
  kind : DocxConflictKind,
  story_id : String,
  target_id : String,
  reason : String,
  preserved_peer_content~ : String? = None,
  blocking_save~ : Bool = false,
) -> DocxConflict {
  let conflict_id = "c:\{self.replica_id}:\{self.conflicts.length() + 1}"
  let c : DocxConflict = {
    conflict_id,
    kind,
    story_id,
    target_id,
    reason,
    preserved_peer_content,
    blocking_save,
  }
  self.conflicts.push(c)
  c
}

///|
/// Returns true when there are no blocking conflicts preventing safe save.
pub fn DocxCollabDoc::can_save(self : DocxCollabDoc) -> Bool {
  for c in self.conflicts {
    if c.blocking_save {
      return false
    }
  }
  true
}

///|
/// Validates save preconditions; raises `Conflict` if any blocking conflict exists.
pub fn DocxCollabDoc::validate_save(
  self : DocxCollabDoc,
) -> Unit raise DocxError {
  for c in self.conflicts {
    if c.blocking_save {
      raise DocxError(
        code=Conflict,
        message="Save blocked by conflict '\{c.conflict_id}': \{c.reason}",
      )
    }
  }
}

///|
fn DocxCollabDoc::require_story(
  self : DocxCollabDoc,
  story_id : String,
) -> StoryState raise DocxError {
  match self.stories.get(story_id) {
    Some(s) => s
    None =>
      raise DocxError(
        code=Unsupported,
        message="Unknown DOCX story '\{story_id}'",
      )
  }
}

///|
fn DocxCollabDoc::require_opened_story(
  self : DocxCollabDoc,
  story_id : String,
) -> StoryState raise DocxError {
  let s = self.require_story(story_id)
  if !s.opened {
    let _ = self.push_conflict(
      UnopenedStoryWrite,
      story_id,
      story_id,
      "Write rejected on unopened story '\{story_id}'",
    )
    raise DocxError(
      code=Forbidden,
      message="Story '\{story_id}' is unopened; original payload preserved",
    )
  }
  s
}

///|
fn DocxCollabDoc::validate_write_access(
  self : DocxCollabDoc,
  story : StoryState,
  start_offset : Int32,
  end_offset : Int32,
  is_comment~ : Bool = false,
) -> Unit raise DocxError {
  if is_comment {
    match self.role {
      ReadOnly =>
        raise DocxError(
          code=Forbidden,
          message="Read-only role cannot create or modify comments",
        )
      _ => ()
    }
    if self.protection == ReadOnly || story.protection == ReadOnly {
      raise DocxError(
        code=Forbidden,
        message="Read-only protection forbids comment mutation",
      )
    }
    return
  }
  match self.role {
    ReadOnly | Commenter =>
      raise DocxError(
        code=Forbidden,
        message="Role does not permit body content edits",
      )
    Editor | Reviewer => ()
  }
  match self.protection {
    ReadOnly | CommentsOnly =>
      raise DocxError(
        code=Forbidden,
        message="Document protection forbids body edits",
      )
    _ => ()
  }
  match story.protection {
    ReadOnly | CommentsOnly =>
      raise DocxError(
        code=Forbidden,
        message="Story protection forbids body edits",
      )
    _ => ()
  }
  for ctrl in story.locked_controls {
    if ctrl.locked &&
      start_offset < ctrl.end_utf16 &&
      end_offset > ctrl.start_utf16 {
      let _ = self.push_conflict(
        ProtectedTarget,
        story.story_id,
        ctrl.control_id,
        "Edit overlaps locked control '\{ctrl.control_id}'",
      )
      raise DocxError(
        code=Forbidden,
        message="Target overlaps locked control '\{ctrl.control_id}'",
      )
    }
  }
  for fld in story.field_ranges {
    if fld.locked &&
      start_offset < fld.end_utf16 &&
      end_offset > fld.start_utf16 {
      let _ = self.push_conflict(
        FieldBoundary,
        story.story_id,
        fld.field_id,
        "Edit crosses locked field boundary '\{fld.field_id}'",
      )
      raise DocxError(
        code=Forbidden,
        message="Target crosses locked field boundary '\{fld.field_id}'",
      )
    }
    // Partial overlap with any field boundary is rejected to keep field pairs intact.
    let crosses_start = start_offset < fld.start_utf16 &&
      end_offset > fld.start_utf16 &&
      end_offset < fld.end_utf16
    let crosses_end = start_offset > fld.start_utf16 &&
      start_offset < fld.end_utf16 &&
      end_offset > fld.end_utf16
    if crosses_start || crosses_end {
      let _ = self.push_conflict(
        FieldBoundary,
        story.story_id,
        fld.field_id,
        "Partial edit crosses field boundary '\{fld.field_id}'",
      )
      raise DocxError(
        code=Conflict,
        message="Edit partially crosses field boundary '\{fld.field_id}'",
      )
    }
  }
}

///|
fn DocxCollabDoc::validate_insert_point_protection(
  self : DocxCollabDoc,
  story : StoryState,
  offset : Int32,
) -> Unit raise DocxError {
  self.validate_write_access(story, offset, offset + 1)
  for ctrl in story.locked_controls {
    if ctrl.locked && offset >= ctrl.start_utf16 && offset < ctrl.end_utf16 {
      let _ = self.push_conflict(
        ProtectedTarget,
        story.story_id,
        ctrl.control_id,
        "Insert inside locked control '\{ctrl.control_id}'",
      )
      raise DocxError(
        code=Forbidden,
        message="Cannot insert inside locked control '\{ctrl.control_id}'",
      )
    }
  }
}

///|
/// Runs a Yrs transaction mapping any engine error to `DocxError`.
fn run_yrs_tx(
  doc : @yrs.Doc,
  origin : Bytes,
  f : (@yrs.Transaction) -> Unit raise,
) -> Unit raise DocxError {
  doc.transact(f, origin~) catch {
    _ => raise DocxError(code=Conflict, message="Yrs transaction failed")
  }
}
