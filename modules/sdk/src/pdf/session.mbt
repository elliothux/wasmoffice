///|
/// Thin pure-memory headless PDF SDK session combining lazy parsing, atomic page
/// rotation and organization, rotated-page annotations with appearance streams,
/// interactive AcroForm filling, undo/redo, transaction replay verification,
/// G02 save coordination, byte-preserving incremental writeback, and irreversible
/// physical redaction with history cutting.
///
/// Zero Office, OOXML, fonts, layout, view, canvas, or color manager dependencies.

///|
priv struct PendingRedaction {
  redaction_id : UInt64
  redacted_bytes : Bytes
  verified_zero_residue : Bool
  expected_source_version : @base.VersionId
  expected_state_identity : @transaction.StateIdentity
}

///|
priv enum RedactionPhase {
  Idle
  Pending(PendingRedaction)
  ReplacedAwaitingCleanup(redaction_id~ : UInt64, reason~ : String)
  ReplacementFailed(reason~ : String)
}

///|
/// Opaque single-writer headless PDF session.
struct PdfSdkSession {
  mut container : @reader.PdfContainer
  editor : @edit.PdfEditor
  coordinator : @common.SaveCoordinator
  source_id : String
  mut last_save_metrics : @model.PdfSaveMetrics?
  mut redaction_phase : RedactionPhase
  mut next_redaction_id : UInt64
  mut closed : Bool
}

///|
fn default_primary_target_id(source_id : String) -> String {
  "primary:" + source_id
}

///|
/// Lazily open a PDF session from immutable in-memory bytes without decoding
/// any `/Contents` streams or `/XObject` image streams.
pub fn PdfSdkSession::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  primary_target_id? : String,
  limits~ : @model.PdfLimits = @model.PdfLimits::default(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> PdfSdkSession raise @model.PdfError {
  let ver = @base.VersionId::new(source_version)
  let container = @reader.PdfContainer::open_bytes(
    bytes,
    limits~,
    cancel~,
    source_version=ver,
    doc_id=doc_id.value(),
  )
  let initial_state = container.to_initial_state()
  let editor = @edit.PdfEditor::new(initial_state, origin_digest=source_id)
  let snap = editor.snapshot()
  let target_id = match primary_target_id {
    Some(id) => id
    None => default_primary_target_id(source_id)
  }
  let coordinator = @common.SaveCoordinator::new(
    doc_id~,
    source_id~,
    source_version~,
    primary_target_id=target_id,
    initial_version=snap.version_id(),
    initial_content_revision=snap.content_revision(),
    initial_state_identity=snap.state_identity(),
  ) catch {
    err => raise @model.core_error_to_pdf(err)
  }
  {
    container,
    editor,
    coordinator,
    source_id,
    last_save_metrics: None,
    redaction_phase: Idle,
    next_redaction_id: 1UL,
    closed: false,
  }
}

///|
fn PdfSdkSession::ensure_open(
  self : PdfSdkSession,
) -> Unit raise @model.PdfError {
  if self.closed || self.editor.is_closed() || self.coordinator.is_closed() {
    raise @model.ClosedSession(reason="PDF session is closed")
  }
}

///|
fn PdfSdkSession::ensure_redaction_ready(
  self : PdfSdkSession,
) -> Unit raise @model.PdfError {
  match self.redaction_phase {
    Idle | ReplacementFailed(..) => ()
    Pending(_) =>
      raise @model.InvalidTarget(
        reason="pending_redaction_active: confirm or cancel pending redaction before editing",
      )
    ReplacedAwaitingCleanup(reason~, ..) => raise @model.IoError(reason~)
  }
}

///|
fn PdfSdkSession::sync_coordinator(
  self : PdfSdkSession,
) -> Unit raise @model.PdfError {
  let snap = self.editor.snapshot()
  self.coordinator.on_document_changed(
    version_id=snap.version_id(),
    content_revision=snap.content_revision(),
    state_identity=snap.state_identity(),
  )
}

///|
/// Return the document identifier.
pub fn PdfSdkSession::doc_id(self : PdfSdkSession) -> @base.DocumentId {
  self.coordinator.doc_id()
}

///|
/// Return the source identifier bound on open.
pub fn PdfSdkSession::source_id(self : PdfSdkSession) -> String {
  self.source_id
}

///|
/// Return the source version bound on open (updated after confirmed redaction replacement).
pub fn PdfSdkSession::source_version(self : PdfSdkSession) -> @base.VersionId {
  self.container.source_version()
}

///|
/// Return whether this session has been closed.
pub fn PdfSdkSession::is_closed(self : PdfSdkSession) -> Bool {
  self.closed
}

///|
/// Return the live `PdfContainer` backing this session for read-only rendering.
pub fn PdfSdkSession::container(
  self : PdfSdkSession,
) -> @reader.PdfContainer raise @model.PdfError {
  self.ensure_open()
  self.container
}

///|
/// Return whether unconfirmed edits exist relative to the primary target.
pub fn PdfSdkSession::is_dirty(self : PdfSdkSession) -> Bool {
  !self.closed && self.coordinator.is_dirty()
}

///|
/// Return whether an undo step is currently available.
pub fn PdfSdkSession::can_undo(self : PdfSdkSession) -> Bool {
  !self.closed && self.editor.can_undo()
}

///|
/// Return whether a redo step is currently available.
pub fn PdfSdkSession::can_redo(self : PdfSdkSession) -> Bool {
  !self.closed && self.editor.can_redo()
}

///|
/// Return the bound primary save target identifier.
pub fn PdfSdkSession::primary_target_id(self : PdfSdkSession) -> String {
  self.coordinator.primary_target_id()
}

///|
/// Return the last host-confirmed primary `VersionId`, if any.
pub fn PdfSdkSession::last_confirmed_version(
  self : PdfSdkSession,
) -> @base.VersionId? {
  self.coordinator.last_confirmed_version()
}

///|
/// Return the number of active unacknowledged save requests.
pub fn PdfSdkSession::pending_save_count(self : PdfSdkSession) -> Int32 {
  self.coordinator.pending_request_count()
}

///|
/// Return the current transaction `VersionId`.
pub fn PdfSdkSession::version_id(
  self : PdfSdkSession,
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.coordinator.current_version()
}

///|
/// Return the current `ContentRevision`.
pub fn PdfSdkSession::content_revision(
  self : PdfSdkSession,
) -> @base.ContentRevision raise @model.PdfError {
  self.ensure_open()
  self.coordinator.current_content_revision()
}

///|
/// Return the current authoritative `DomainSnapshot`.
pub fn PdfSdkSession::state_snapshot(
  self : PdfSdkSession,
) -> @transaction.DomainSnapshot[@model.PdfState] raise @model.PdfError {
  self.ensure_open()
  self.editor.snapshot()
}

///|
/// Return the current authoritative transaction `StateIdentity`.
pub fn PdfSdkSession::state_identity(
  self : PdfSdkSession,
) -> @transaction.StateIdentity raise @model.PdfError {
  self.ensure_open()
  self.editor.snapshot().state_identity()
}

///|
/// Return total page count in O(1).
pub fn PdfSdkSession::page_count(
  self : PdfSdkSession,
) -> Int32 raise @model.PdfError {
  self.ensure_open()
  self.editor.state().page_count()
}

///|
/// Return page metadata at 0-based `index` in O(log P).
pub fn PdfSdkSession::page_at(
  self : PdfSdkSession,
  index : Int32,
) -> @model.PdfPageMeta? raise @model.PdfError {
  self.ensure_open()
  self.editor.state().page_at(index)
}

///|
/// Return page metadata by stable `page_id` in O(log P).
pub fn PdfSdkSession::page_by_id(
  self : PdfSdkSession,
  page_id : @base.NodeId,
) -> @model.PdfPageMeta? raise @model.PdfError {
  self.ensure_open()
  self.editor.state().page_by_id(page_id)
}

///|
/// Return 0-based page index for `page_id` in O(log P).
pub fn PdfSdkSession::page_index_by_id(
  self : PdfSdkSession,
  page_id : @base.NodeId,
) -> Int32? raise @model.PdfError {
  self.ensure_open()
  self.editor.state().page_index_by_id(page_id)
}

///|
/// Return security and digital-signature metadata detected on open.
pub fn PdfSdkSession::security(self : PdfSdkSession) -> @model.PdfSecurityInfo {
  self.container.security()
}

///|
/// Return parsed trailer metadata.
pub fn PdfSdkSession::trailer(self : PdfSdkSession) -> @model.PdfTrailerMeta {
  self.container.trailer()
}

///|
/// Return a snapshot of live open/decode metrics.
pub fn PdfSdkSession::open_metrics(
  self : PdfSdkSession,
) -> @model.PdfOpenMetrics {
  self.container.metrics()
}

///|
/// Return metrics from the most recent successful incremental writeback, if any.
pub fn PdfSdkSession::save_metrics(
  self : PdfSdkSession,
) -> @model.PdfSaveMetrics? {
  self.last_save_metrics
}

///|
/// Resolve an indirect object on demand.
pub fn PdfSdkSession::resolve_object(
  self : PdfSdkSession,
  obj_ref : @model.PdfObjRef,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PdfValue raise @model.PdfError {
  self.ensure_open()
  self.container.resolve_object(obj_ref, cancel~)
}

///|
/// Decode a stream value on demand with explicit budget and telemetry flags.
pub fn PdfSdkSession::decode_stream(
  self : PdfSdkSession,
  stream_val : @model.PdfValue,
  max_bytes? : Int32,
  is_content~ : Bool = false,
  is_image~ : Bool = false,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Bytes raise @model.PdfError {
  self.ensure_open()
  match max_bytes {
    Some(limit) =>
      self.container.decode_stream(
        stream_val,
        max_bytes=limit,
        is_content~,
        is_image~,
        cancel~,
      )
    None =>
      self.container.decode_stream(stream_val, is_content~, is_image~, cancel~)
  }
}

///|
/// Set `page_id` to an explicit rotation angle (multiple of 90).
pub fn PdfSdkSession::rotate_page(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  rotation : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.rotate_page(
          page_id,
          rotation,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.rotate_page(
          page_id,
          rotation,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Rotate `page_id` relative to its current effective rotation by `delta_degrees` (multiple of 90).
pub fn PdfSdkSession::rotate_page_by(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  delta_degrees : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.rotate_page_by(
          page_id,
          delta_degrees,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.rotate_page_by(
          page_id,
          delta_degrees,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Reorder all live pages according to `new_order`.
pub fn PdfSdkSession::reorder_pages(
  self : PdfSdkSession,
  new_order : Array[@base.NodeId],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.reorder_pages(
          new_order,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.reorder_pages(
          new_order,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Move `page_id` to 0-based `to_index`.
pub fn PdfSdkSession::move_page(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  to_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.move_page(
          page_id,
          to_index,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.move_page(
          page_id,
          to_index,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Delete `page_id` (cleanly rejects deleting the last remaining page).
pub fn PdfSdkSession::delete_page(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.delete_page(
          page_id,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.delete_page(
          page_id,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return live supported annotations on `page_id`.
pub fn PdfSdkSession::annotations(
  self : PdfSdkSession,
  page_id : @base.NodeId,
) -> Array[@model.PdfAnnotation] raise @model.PdfError {
  self.ensure_open()
  self.editor.state().annotations_for_page(page_id)
}

///|
/// Add an annotation on `page_id` using visual viewport coordinates (y-down, transformed
/// cleanly to PDF user-space `/Rect` accounting for `/Rotate` and `/CropBox`).
/// Returns the unique allocated annotation ID.
pub fn PdfSdkSession::add_annotation(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  subtype : @model.PdfAnnotSubtype,
  rect : @model.PdfRect,
  contents : String,
  color_rgb~ : (Double, Double, Double)? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> UInt32 raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  let (_, annot_id) = match budget {
    Some(b) =>
      self.editor.add_annotation(
        page_id,
        subtype,
        rect,
        contents,
        color_rgb~,
        permissions~,
        expected_source_version?,
        expected_state_identity?,
        budget=b,
        cancel~,
      )
    None =>
      self.editor.add_annotation(
        page_id,
        subtype,
        rect,
        contents,
        color_rgb~,
        permissions~,
        expected_source_version?,
        expected_state_identity?,
        cancel~,
      )
  }
  self.sync_coordinator()
  annot_id
}

///|
/// Move an annotation on `page_id` to `new_rect` (visual viewport coordinates, y-down).
pub fn PdfSdkSession::move_annotation(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  annot_id : UInt32,
  new_rect : @model.PdfRect,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.move_annotation(
          page_id,
          annot_id,
          new_rect,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.move_annotation(
          page_id,
          annot_id,
          new_rect,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Delete an annotation from `page_id`.
pub fn PdfSdkSession::delete_annotation(
  self : PdfSdkSession,
  page_id : @base.NodeId,
  annot_id : UInt32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.delete_annotation(
          page_id,
          annot_id,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.delete_annotation(
          page_id,
          annot_id,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return all interactive AcroForm fields (`/Tx`, `/Btn`, `/Ch`) with live values.
pub fn PdfSdkSession::form_fields(
  self : PdfSdkSession,
) -> Array[@model.PdfFormFieldInfo] raise @model.PdfError {
  self.ensure_open()
  self.editor.state().form_fields()
}

///|
/// Set an interactive AcroForm field value by its qualified field name.
pub fn PdfSdkSession::set_form_field(
  self : PdfSdkSession,
  field_name : String,
  value : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.set_form_field(
          field_name,
          value,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.set_form_field(
          field_name,
          value,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Apply a batch of PDF operations atomically as one undo/redo step.
pub fn PdfSdkSession::apply_batch(
  self : PdfSdkSession,
  ops : ReadOnlyArray[@edit.PdfOp],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  ignore(
    match budget {
      Some(b) =>
        self.editor.apply_batch(
          ops,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.apply_batch(
          ops,
          permissions~,
          expected_source_version?,
          expected_state_identity?,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Undo the most recent atomic commit. Returns `true` if a step was undone.
pub fn PdfSdkSession::undo(self : PdfSdkSession) -> Bool raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  match self.editor.undo() {
    Some(_) => {
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Redo the most recently undone atomic commit. Returns `true` if a step was redone.
pub fn PdfSdkSession::redo(self : PdfSdkSession) -> Bool raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  match self.editor.redo() {
    Some(_) => {
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Return the baseline state for deterministic replay verification.
pub fn PdfSdkSession::baseline_state(
  self : PdfSdkSession,
) -> @model.PdfState raise @model.PdfError {
  self.ensure_open()
  self.editor.baseline_state()
}

///|
/// Return the baseline state identity anchored to `baseline_state()`.
pub fn PdfSdkSession::baseline_identity(
  self : PdfSdkSession,
) -> @transaction.StateIdentity raise @model.PdfError {
  self.ensure_open()
  self.editor.baseline_identity()
}

///|
/// Export the active linear transaction log from baseline to head.
pub fn PdfSdkSession::export_tx_log(
  self : PdfSdkSession,
) -> @transaction.DomainTxLog[@edit.PdfOp] raise @model.PdfError {
  self.ensure_open()
  self.editor.export_tx_log()
}

///|
/// Build only the incremental update suffix without modifying original bytes.
pub fn PdfSdkSession::save_incremental_suffix(
  self : PdfSdkSession,
  expected_source_version? : @base.VersionId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Bytes raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  let src = self.container.to_incremental_source_ext()
  let (suffix, metrics) = @writer.write_incremental_edits_suffix(
    src,
    self.editor.state(),
    expected_source_version?,
    cancel~,
  )
  self.last_save_metrics = Some(metrics)
  suffix
}

///|
/// Build the full byte-preserving incremental PDF output WITHOUT clearing dirty state.
pub fn PdfSdkSession::save_incremental_bytes(
  self : PdfSdkSession,
  expected_source_version? : @base.VersionId,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Bytes raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  let src = self.container.to_incremental_source_ext()
  let (out_bytes, metrics) = @writer.write_incremental_edits_pdf(
    src,
    self.editor.state(),
    expected_source_version?,
    cancel~,
  )
  self.last_save_metrics = Some(metrics)
  out_bytes
}

///|
/// Prepare an immutable in-memory save request under the G02 `SaveCoordinator`.
pub fn PdfSdkSession::begin_save(
  self : PdfSdkSession,
  target~ : @common.SaveTarget,
  current_source_version? : UInt64,
  suffix_only~ : Bool = false,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @common.SaveRequest raise @model.PdfError {
  self.ensure_open()
  self.ensure_redaction_ready()
  let exp_ver = match current_source_version {
    Some(v) => Some(@base.VersionId::new(v))
    None => None
  }
  let src = self.container.to_incremental_source_ext()
  let (out_bytes, metrics) = if suffix_only {
    @writer.write_incremental_edits_suffix(
      src,
      self.editor.state(),
      expected_source_version?=exp_ver,
      cancel~,
    )
  } else {
    @writer.write_incremental_edits_pdf(
      src,
      self.editor.state(),
      expected_source_version?=exp_ver,
      cancel~,
    )
  }
  let reported_ver = match current_source_version {
    Some(v) => v
    None => self.container.source_version().value()
  }
  let req = self.coordinator.prepare_save(
    target~,
    output_bytes=out_bytes,
    current_source_version=reported_ver,
    cancel~,
  ) catch {
    err => raise @model.core_error_to_pdf(err)
  }
  self.last_save_metrics = Some(metrics)
  req
}

///|
/// Reconcile an external host `SaveReceipt` against an active save request.
pub fn PdfSdkSession::confirm_save(
  self : PdfSdkSession,
  receipt : @common.SaveReceipt,
) -> @common.AckResult raise @model.PdfError {
  self.ensure_open()
  self.coordinator.acknowledge_save(receipt) catch {
    err => raise @model.core_error_to_pdf(err)
  }
}

///|
/// Abort and drop an active in-flight save request.
pub fn PdfSdkSession::abort_save(
  self : PdfSdkSession,
  request_seq : UInt64,
) -> Bool {
  if self.closed {
    return false
  }
  self.coordinator.cancel_save(request_seq)
}

///|
/// Close the PDF session and save coordinator. Idempotent.
pub fn PdfSdkSession::close(self : PdfSdkSession) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.redaction_phase = Idle
  self.container.clear_caches()
  self.editor.close()
  self.coordinator.close()
}
