///|
/// Atomic PPTX editing session backed by a single authoritative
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
/// Per-chart shape update staged inside a single atomic `CommitEmbeddedChartUpdates` commit.
#derive(Debug, Eq)
pub(all) struct EmbeddedChartTargetUpdate {
  slide_id : @base.NodeId
  shape_id : UInt32
  chart_part : String
  next_cache : @model.ChartCacheData
  chart_xml_bytes : Bytes
}

///|
/// Immutable semantic change record emitted by `PresentationSession` commits.
#derive(Debug, Eq)
pub(all) enum PresentationChange {
  SetShapeText(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    paragraphs~ : ReadOnlyArray[String],
  )
  SetThemeColor(slot~ : String, r~ : Byte, g~ : Byte, b~ : Byte)
  DeleteShape(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    other_media_ref_count~ : Int32?,
  )
  CommitEmbeddedChartUpdates(
    targets~ : ReadOnlyArray[EmbeddedChartTargetUpdate],
    embedded_xlsx_part~ : String,
    embedded_xlsx_bytes~ : Bytes,
  )
  AddSlide(
    insert_at~ : Int32,
    new_slot~ : @model.SlideSlot,
    part_overrides~ : ReadOnlyArray[(String, Bytes)],
    content_types~ : ReadOnlyArray[(String, String)],
  )
  DuplicateSlide(
    source_slide_id~ : @base.NodeId,
    insert_at~ : Int32,
    new_slot~ : @model.SlideSlot,
    part_overrides~ : ReadOnlyArray[(String, Bytes)],
    content_types~ : ReadOnlyArray[(String, String)],
  )
  MoveSlide(slide_id~ : @base.NodeId, to_index~ : Int32)
  DeleteSlide(
    slide_id~ : @base.NodeId,
    deleted_parts~ : ReadOnlyArray[String],
    media_external_refs~ : ReadOnlyArray[(String, Int32)],
    part_overrides~ : ReadOnlyArray[(String, Bytes)],
    removed_slide_rels~ : ReadOnlyArray[(@base.NodeId, ReadOnlyArray[String])],
  )
  SetShapeBounds(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    x_emu~ : Int64,
    y_emu~ : Int64,
    cx_emu~ : Int64,
    cy_emu~ : Int64,
  )
  SetPictureStyle(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    style~ : @model.PictureStyle,
  )
  SetTableCellText(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    row_index~ : Int32,
    col_index~ : Int32,
    paragraphs~ : ReadOnlyArray[String],
  )
  Batch(ops~ : ReadOnlyArray[PresentationBatchOp])
}

///|
/// Stateful presentation editing session with unified undo/redo (including embedded chart updates).
struct PresentationSession {
  tx : @transaction.DomainSession[@model.PresentationState, PresentationChange]
  mut baseline_state : @model.PresentationState
  baseline_id : @transaction.StateIdentity
  mut last_changed_slide_ids : ReadOnlyArray[@base.NodeId]
}

///|
/// Create a `PresentationSession` from an initial `PresentationState`.
pub fn PresentationSession::new(
  doc_id~ : @base.DocumentId,
  origin_digest~ : String,
  initial_state~ : @model.PresentationState,
) -> PresentationSession raise @base.CoreError {
  let initial_state_digest = compute_initial_state_digest(initial_state)
  let tx : @transaction.DomainSession[
    @model.PresentationState,
    PresentationChange,
  ] = @transaction.DomainSession::new(
    doc_id~,
    origin_digest~,
    initial_state~,
    initial_state_digest~,
  )
  let baseline_id = tx.snapshot().state_identity()
  {
    tx,
    baseline_state: initial_state,
    baseline_id,
    last_changed_slide_ids: ReadOnlyArray::from_array([]),
  }
}

///|
/// Return the hydrated baseline `PresentationState` suitable for `replay_and_verify`.
pub fn PresentationSession::baseline_state(
  self : PresentationSession,
) -> @model.PresentationState {
  self.baseline_state
}

///|
/// Return the baseline `StateIdentity` anchored to `baseline_state()`.
pub fn PresentationSession::baseline_identity(
  self : PresentationSession,
) -> @transaction.StateIdentity {
  self.baseline_id
}

///|
/// Return the current immutable `PresentationState`.
pub fn PresentationSession::state(
  self : PresentationSession,
) -> @model.PresentationState raise @base.CoreError {
  self.tx.state()
}

///|
/// Return the current authoritative transaction `DomainSnapshot`.
pub fn PresentationSession::snapshot(
  self : PresentationSession,
) -> @transaction.DomainSnapshot[@model.PresentationState] raise @base.CoreError {
  self.tx.snapshot()
}

///|
/// Return whether this session has been closed.
pub fn PresentationSession::is_closed(self : PresentationSession) -> Bool {
  self.tx.is_closed()
}

///|
/// Return whether an undo step is available.
pub fn PresentationSession::can_undo(self : PresentationSession) -> Bool {
  self.tx.can_undo()
}

///|
/// Return whether a redo step is available.
pub fn PresentationSession::can_redo(self : PresentationSession) -> Bool {
  self.tx.can_redo()
}

///|
/// Return the slide IDs touched by the most recent commit, undo, or redo.
pub fn PresentationSession::last_changed_slide_ids(
  self : PresentationSession,
) -> ReadOnlyArray[@base.NodeId] {
  self.last_changed_slide_ids
}

///|
fn slide_rels_path_for(part_path : String) -> String {
  let stripped = if part_path.has_prefix("/") {
    part_path[1:].to_owned()
  } else {
    part_path
  }
  if stripped.is_empty() {
    return "_rels/.rels"
  }
  let segments = stripped.split("/").map(s => s.to_owned()).collect()
  match segments.pop() {
    None => "_rels/.rels"
    Some(leaf) => {
      segments.push("_rels")
      segments.push(leaf + ".rels")
      segments.join("/")
    }
  }
}

///|
fn same_slide_source(
  a : @model.PresentationState,
  b : @model.PresentationState,
  part_path : String,
  rels_path : String,
) -> Bool {
  a.pending_part_override(part_path) == b.pending_part_override(part_path) &&
  a.pending_part_override(rels_path) == b.pending_part_override(rels_path)
}

///|
/// Lazily hydrate an unloaded slide across baseline, head, undo, and redo snapshots without
/// changing `VersionId`, `ContentRevision`, or pushing an undo entry.
pub fn PresentationSession::hydrate_slide(
  self : PresentationSession,
  slide_id : @base.NodeId,
  data : @model.SlideData,
  layout_part~ : String? = None,
  master_part~ : String? = None,
) -> Unit raise @base.CoreError {
  let cur = self.tx.state()
  guard cur.slide_by_id(slide_id) is Some(cur_slot) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  let cur_rels_path = slide_rels_path_for(cur_slot.part_path)
  let hydrate_matching_state = (s : @model.PresentationState) => match
    s.slide_by_id(slide_id) {
    None => s
    Some(hist_slot) =>
      if hist_slot.part_path == cur_slot.part_path &&
        same_slide_source(cur, s, cur_slot.part_path, cur_rels_path) {
        s.hydrate_slide_if_unloaded(
          slide_id,
          data,
          layout_part~,
          master_part~,
        )
      } else {
        s
      }
  }
  let next_baseline = hydrate_matching_state(self.baseline_state)
  self.tx.map_all_states(hydrate_matching_state)
  self.baseline_state = next_baseline
}

///|
fn check_presentation_mutable(
  state : @model.PresentationState,
) -> Unit raise @base.CoreError {
  if state.is_signed() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="OPC package is digitally signed",
    )
  }
}

///|
fn require_loaded_slide(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
) -> (@model.SlideSlot, @model.SlideData) raise @base.CoreError {
  guard state.slide_by_id(slide_id) is Some(slot) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  guard slot.loaded is Some(data) else {
    raise @base.InvalidTarget(
      reason="slide \{slide_id.value()} is not loaded yet",
    )
  }
  (slot, data)
}

///|
priv struct StepResult {
  next_state : @model.PresentationState
  delta_digest : String
  bytes_delta : Int32
  changed_slide_ids : ReadOnlyArray[@base.NodeId]
  mutates_content : Bool
}

///|
/// Atomically replace paragraphs of `(slide_id, shape_id)`.
/// Rejects SmartArt edits, signed packages, missing shapes/slides, and invalid XML 1.0 text
/// with zero mutation.
pub fn PresentationSession::set_shape_text(
  self : PresentationSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  paragraphs : ReadOnlyArray[String],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  let cur = self.tx.state()
  permissions.require(
    @base.Permission::EditContent,
    detail="set_shape_text requires EditContent permission",
  )
  check_presentation_mutable(cur)
  validate_paragraphs(paragraphs)
  let (_, data) = require_loaded_slide(cur, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "edit")
  if target.is_smart_art() {
    raise @base.UnsupportedConstruct(
      reason="cannot safely rebuild SmartArt preview without diagram solver",
    )
  }
  if target.paragraphs == paragraphs {
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return cur
  }
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_shape_text(
        state, slide_id, shape_id, paragraphs, next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetShapeText(slide_id~, shape_id~, paragraphs~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically update a theme color slot and bump `theme_rev`.
pub fn PresentationSession::set_theme_color(
  self : PresentationSession,
  slot : String,
  r : Byte,
  g : Byte,
  b : Byte,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  let cur = self.tx.state()
  permissions.require(
    @base.Permission::EditContent,
    detail="set_theme_color requires EditContent permission",
  )
  check_presentation_mutable(cur)
  let canonical = validate_theme_slot(slot)
  if cur.theme().color(canonical) == Some((r, g, b)) {
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return cur
  }
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_theme_color(
        state, canonical, r, g, b, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetThemeColor(slot=canonical, r~, g~, b~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([])
  outcome.snapshot().state()
}

///|
/// Atomically delete `(slide_id, shape_id)`.
/// When deleting a `Picture`, marks its media part for deletion ONLY when no other
/// shape on this slide or any other slide references it.
pub fn PresentationSession::delete_shape(
  self : PresentationSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  other_media_ref_count~ : Int32? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditStructure,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_delete_shape(
        state, slide_id, shape_id, other_media_ref_count, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=DeleteShape(slide_id~, shape_id~, other_media_ref_count~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically commit one or more chart updates sharing `embedded_xlsx_part` plus the
/// mutated `.xlsx` bytes in ONE `DomainSession` commit (single unified undo/redo history).
pub fn PresentationSession::commit_embedded_chart_updates(
  self : PresentationSession,
  targets : ReadOnlyArray[EmbeddedChartTargetUpdate],
  embedded_xlsx_part : String,
  embedded_xlsx_bytes : Bytes,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  let mut changed : ReadOnlyArray[@base.NodeId] = ReadOnlyArray::from_array([])
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_commit_embedded_chart_updates(
        state, targets, embedded_xlsx_part, embedded_xlsx_bytes, next_content_rev,
        budget,
      )
      changed = step.changed_slide_ids
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=CommitEmbeddedChartUpdates(
          targets~,
          embedded_xlsx_part~,
          embedded_xlsx_bytes~,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=targets.length(),
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = changed
  outcome.snapshot().state()
}

///|
/// Undo the most recent atomic commit (including chart updates, theme edits, and shape deletions).
pub fn PresentationSession::undo(
  self : PresentationSession,
) -> @model.PresentationState? raise @base.CoreError {
  let reverted = if self.can_undo() {
    self.tx.state().last_changed_slide_ids()
  } else {
    ReadOnlyArray::from_array([])
  }
  match self.tx.undo() {
    None => None
    Some(snap) => {
      self.last_changed_slide_ids = reverted
      Some(snap.state())
    }
  }
}

///|
/// Redo the most recently undone atomic commit.
pub fn PresentationSession::redo(
  self : PresentationSession,
) -> @model.PresentationState? raise @base.CoreError {
  match self.tx.redo() {
    None => None
    Some(snap) => {
      let state = snap.state()
      self.last_changed_slide_ids = state.last_changed_slide_ids()
      Some(state)
    }
  }
}

///|
/// Close the editing session and release undo/redo state. Idempotent.
pub fn PresentationSession::close(self : PresentationSession) -> Unit {
  self.last_changed_slide_ids = ReadOnlyArray::from_array([])
  self.tx.close()
}
