///|
/// Single-format pure-memory PPTX SDK session combining lazy container opening,
/// atomic editing, SmartArt preservation/rejection, shared-media reference checks,
/// unified chart commit hooks, and the G02 external save coordinator.
///
/// Zero spreadsheet, layout, font, view, storage, filesystem, or recovery dependencies.

///|
/// Opaque single-writer PPTX session.
struct PptxSession {
  container : @pptx_codec.PptxContainer
  editor : @edit.PresentationSession
  coordinator : @common.SaveCoordinator
  mut last_save_metrics : @pptx_codec.PptxSaveMetrics?
  mut closed : Bool
}

///|
fn default_primary_target_id(source_id : String) -> String {
  "primary:" + source_id
}

///|
/// Lazily open a PPTX session from a versioned `ByteSource`.
/// Does NOT decode any slide XML parts or media binaries during open.
pub fn PptxSession::open_source(
  source : @archive.ByteSource,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  primary_target_id? : String,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> PptxSession raise @base.CoreError {
  let (container, editor) = @pptx_codec.PptxContainer::open_source(
    source,
    doc_id~,
    budget?,
    cancel?,
  )
  let snap = editor.snapshot()
  let target_id = match primary_target_id {
    Some(id) => id
    None => default_primary_target_id(container.source_id())
  }
  let coordinator = @common.SaveCoordinator::new(
    doc_id~,
    source_id=container.source_id(),
    source_version=container.source_version(),
    primary_target_id=target_id,
    initial_version=snap.version_id(),
    initial_content_revision=snap.content_revision(),
    initial_state_identity=snap.state_identity(),
  )
  { container, editor, coordinator, last_save_metrics: None, closed: false, }
}

///|
/// Lazily open a PPTX session from immutable in-memory bytes.
pub fn PptxSession::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  primary_target_id? : String,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> PptxSession raise @base.CoreError {
  let source = @archive.ByteSource::from_bytes(
    bytes,
    source_id~,
    source_version~,
  )
  PptxSession::open_source(
    source,
    doc_id~,
    primary_target_id?,
    budget?,
    cancel?,
  )
}

///|
fn PptxSession::ensure_open(self : PptxSession) -> Unit raise @base.CoreError {
  if self.closed || self.editor.is_closed() || self.coordinator.is_closed() {
    raise @base.ClosedSession(reason="PPTX session is closed")
  }
}

///|
fn PptxSession::sync_coordinator(
  self : PptxSession,
) -> Unit raise @base.CoreError {
  let snap = self.editor.snapshot()
  self.coordinator.on_document_changed(
    version_id=snap.version_id(),
    content_revision=snap.content_revision(),
    state_identity=snap.state_identity(),
  )
}

///|
fn PptxSession::ensure_slide_loaded_at(
  self : PptxSession,
  slide_index : Int32,
) -> @model.SlideData raise @base.CoreError {
  let state = self.editor.state()
  guard state.slide_at(slide_index) is Some(slot) else {
    raise @base.OutOfBounds(index=slide_index, len=state.slide_count())
  }
  if slot.loaded is Some(existing) {
    return existing
  }
  let (data, layout_part) = self.container.load_slide(state, slide_index)
  let master_part = match layout_part {
    Some(lp) => self.container.master_part_for_layout(lp)
    None => slot.master_part
  }
  self.editor.hydrate_slide(slot.slide_id, data, layout_part~, master_part~)
  data
}

///|
fn PptxSession::ensure_slide_loaded_by_id(
  self : PptxSession,
  slide_id : @base.NodeId,
) -> @model.SlideData raise @base.CoreError {
  let state = self.editor.state()
  guard state.locate_slide(slide_id) is Some(index) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  self.ensure_slide_loaded_at(index)
}

///|
fn PptxSession::verify_source_version(
  self : PptxSession,
  current_source_version : UInt64?,
) -> UInt64 raise @base.CoreError {
  let live_version = self.container.opc().archive().source().current_version()
  let reported = match current_source_version {
    Some(v) => v
    None => live_version
  }
  if live_version != self.container.source_version() {
    raise @base.VersionMismatch(
      expected=self.container.source_version(),
      actual=live_version,
      reason="source version drift: expected \{self.container.source_version()}, got \{live_version}",
    )
  }
  if reported != self.container.source_version() {
    raise @base.VersionMismatch(
      expected=self.container.source_version(),
      actual=reported,
      reason="source version drift: expected \{self.container.source_version()}, got \{reported}",
    )
  }
  reported
}

///|
/// Return the document session identity.
pub fn PptxSession::doc_id(self : PptxSession) -> @base.DocumentId {
  self.coordinator.doc_id()
}

///|
/// Return the bound source identifier.
pub fn PptxSession::source_id(self : PptxSession) -> String {
  self.container.source_id()
}

///|
/// Return the expected source version captured at open time.
pub fn PptxSession::source_version(self : PptxSession) -> UInt64 {
  self.container.source_version()
}

///|
/// Return whether this session has been closed.
pub fn PptxSession::is_closed(self : PptxSession) -> Bool {
  self.closed
}

///|
/// Return whether unconfirmed content edits exist relative to the primary target.
pub fn PptxSession::is_dirty(self : PptxSession) -> Bool {
  !self.closed && self.coordinator.is_dirty()
}

///|
/// Return whether an undo step is currently available.
pub fn PptxSession::can_undo(self : PptxSession) -> Bool {
  !self.closed && self.editor.can_undo()
}

///|
/// Return whether a redo step is currently available.
pub fn PptxSession::can_redo(self : PptxSession) -> Bool {
  !self.closed && self.editor.can_redo()
}

///|
/// Return the current transaction `VersionId`.
pub fn PptxSession::version_id(
  self : PptxSession,
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  self.coordinator.current_version()
}

///|
/// Return the current `ContentRevision`.
pub fn PptxSession::content_revision(
  self : PptxSession,
) -> @base.ContentRevision raise @base.CoreError {
  self.ensure_open()
  self.coordinator.current_content_revision()
}

///|
/// Return the monotonic theme revision counter.
pub fn PptxSession::theme_rev(
  self : PptxSession,
) -> UInt64 raise @base.CoreError {
  self.ensure_open()
  self.editor.state().theme_rev()
}

///|
/// Look up the RGB color tuple of theme `slot` (resolving standard aliases such as `bg1`/`tx1`).
pub fn PptxSession::theme_color(
  self : PptxSession,
  slot : String,
) -> (Byte, Byte, Byte)? raise @base.CoreError {
  self.ensure_open()
  self.editor.state().theme().color(slot)
}

///|
/// Return the last host-confirmed primary `VersionId`, if any.
pub fn PptxSession::last_confirmed_version(
  self : PptxSession,
) -> @base.VersionId? {
  self.coordinator.last_confirmed_version()
}

///|
/// Return the bound primary save target identifier.
pub fn PptxSession::primary_target_id(self : PptxSession) -> String {
  self.coordinator.primary_target_id()
}

///|
/// Return the number of active unacknowledged save requests.
pub fn PptxSession::pending_save_count(self : PptxSession) -> Int32 {
  self.coordinator.pending_request_count()
}

///|
/// Return the total slide count without loading any slide XML parts.
pub fn PptxSession::slide_count(
  self : PptxSession,
) -> Int32 raise @base.CoreError {
  self.ensure_open()
  self.editor.state().slide_count()
}

///|
/// Return the slide `NodeId` at 0-based `index` in O(log S) without loading any slide XML.
pub fn PptxSession::slide_id_at(
  self : PptxSession,
  index : Int32,
) -> @base.NodeId? raise @base.CoreError {
  self.ensure_open()
  match self.editor.state().slide_at(index) {
    Some(slot) => Some(slot.slide_id)
    None => None
  }
}

///|
/// Return all slide `NodeId` values in presentation order without loading slide XMLs.
pub fn PptxSession::slide_ids(
  self : PptxSession,
) -> ReadOnlyArray[@base.NodeId] raise @base.CoreError {
  self.ensure_open()
  self.editor.state().slide_ids()
}

///|
/// Lazily load (if needed) and return all shapes on 0-based `slide_index`.
pub fn PptxSession::slide_shapes(
  self : PptxSession,
  slide_index : Int32,
) -> ReadOnlyArray[@model.ShapeModel] raise @base.CoreError {
  self.ensure_open()
  self.ensure_slide_loaded_at(slide_index).shapes
}

///|
/// Lazily load the slide containing `slide_id` and return the paragraph texts of `shape_id`.
pub fn PptxSession::shape_text(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> ReadOnlyArray[String] raise @base.CoreError {
  self.ensure_open()
  let data = self.ensure_slide_loaded_by_id(slide_id)
  guard data.shape_by_id(shape_id) is Some(shape) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} not found on slide \{slide_id.value()}",
    )
  }
  shape.paragraphs
}

///|
/// Atomically replace paragraphs of `(slide_id, shape_id)`.
/// Rejects SmartArt direct edits cleanly with zero state or version change.
pub fn PptxSession::set_shape_text(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  paragraphs : ReadOnlyArray[String],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  ignore(self.ensure_slide_loaded_by_id(slide_id))
  ignore(
    match budget {
      Some(b) =>
        self.editor.set_shape_text(
          slide_id,
          shape_id,
          paragraphs,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.set_shape_text(
          slide_id,
          shape_id,
          paragraphs,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically update a theme color slot and bump `theme_rev`.
pub fn PptxSession::set_theme_color(
  self : PptxSession,
  slot : String,
  r : Byte,
  g : Byte,
  b : Byte,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(bdg) =>
        self.editor.set_theme_color(
          slot,
          r,
          g,
          b,
          permissions~,
          budget=bdg,
          cancel~,
        )
      None => self.editor.set_theme_color(slot, r, g, b, permissions~, cancel~)
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically delete `(slide_id, shape_id)`.
/// For pictures, checks non-slide OPC `.rels` and unloaded slide `.rels` via the lazy
/// container index (plus live loaded slides inside the transaction reducer) so shared
/// media is never deleted while still referenced.
pub fn PptxSession::delete_shape(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  let data = self.ensure_slide_loaded_by_id(slide_id)
  let other_media_ref_count : Int32? = match data.shape_by_id(shape_id) {
    Some({ kind: @model.Picture(target_part~, ..), .. }) =>
      Some(
        self.container.external_media_references(
          self.editor.state(),
          target_part,
        ),
      )
    _ => None
  }
  ignore(
    match budget {
      Some(b) =>
        self.editor.delete_shape(
          slide_id,
          shape_id,
          other_media_ref_count~,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.delete_shape(
          slide_id,
          shape_id,
          other_media_ref_count~,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return the cached chart data for `(slide_id, shape_id)` without instantiating any workbook.
pub fn PptxSession::chart_cache(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> @model.ChartCacheData? raise @base.CoreError {
  self.ensure_open()
  let data = self.ensure_slide_loaded_by_id(slide_id)
  guard data.shape_by_id(shape_id) is Some(shape) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} not found on slide \{slide_id.value()}",
    )
  }
  match shape.kind {
    @model.Chart(cache~, ..) => cache
    _ =>
      raise @base.InvalidTarget(
        reason="shape \{shape_id} on slide \{slide_id.value()} is not a chart",
      )
  }
}

///|
/// Read raw chart XML bytes `(chart_part, bytes)` for `sdk/embedded/pptx`.
/// Rejects unauthorized external chart links.
pub fn PptxSession::read_chart_bytes(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> (String, Bytes) raise @base.CoreError {
  self.ensure_open()
  let data = self.ensure_slide_loaded_by_id(slide_id)
  guard data.shape_by_id(shape_id) is Some(shape) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} not found on slide \{slide_id.value()}",
    )
  }
  match shape.kind {
    @model.Chart(chart_part~, external_link~, ..) => {
      if external_link {
        raise @base.PermissionDenied(
          permission=@base.Permission::EditContent,
          detail="external chart workbook link is not authorized",
        )
      }
      (
        chart_part,
        self.container.read_chart_bytes(self.editor.state(), chart_part),
      )
    }
    _ =>
      raise @base.InvalidTarget(
        reason="shape \{shape_id} on slide \{slide_id.value()} is not a chart",
      )
  }
}

///|
/// Read raw embedded workbook bytes `(embedded_xlsx_part, bytes)` for `sdk/embedded/pptx`.
/// Rejects external links (`TargetMode="External"`) cleanly without fetching.
pub fn PptxSession::read_embedded_xlsx_bytes(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
) -> (String, Bytes) raise @base.CoreError {
  self.ensure_open()
  let data = self.ensure_slide_loaded_by_id(slide_id)
  guard data.shape_by_id(shape_id) is Some(shape) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} not found on slide \{slide_id.value()}",
    )
  }
  match shape.kind {
    @model.Chart(embedded_xlsx_part~, external_link~, ..) => {
      if external_link {
        raise @base.PermissionDenied(
          permission=@base.Permission::EditContent,
          detail="external chart workbook link is not authorized",
        )
      }
      guard embedded_xlsx_part is Some(part) else {
        raise @base.InvalidTarget(
          reason="chart shape \{shape_id} has no embedded workbook",
        )
      }
      (part, self.container.read_embedded_xlsx_bytes(self.editor.state(), part))
    }
    _ =>
      raise @base.InvalidTarget(
        reason="shape \{shape_id} on slide \{slide_id.value()} is not a chart",
      )
  }
}

///|
/// Return raw media part bytes (recording `decoded_media_parts` telemetry).
pub fn PptxSession::read_media_part(
  self : PptxSession,
  part_path : String,
) -> Bytes raise @base.CoreError {
  self.ensure_open()
  self.container.read_media_part(part_path)
}

///|
/// Return all chart part paths bound to `embedded_xlsx_part` (case-insensitive),
/// scanning only `*/charts/_rels/*.rels`.
pub fn PptxSession::chart_parts_for_embedded_xlsx(
  self : PptxSession,
  embedded_xlsx_part : String,
) -> ReadOnlyArray[String] raise @base.CoreError {
  self.ensure_open()
  self.container.chart_parts_for_embedded_xlsx_in_state(
    self.editor.state(),
    embedded_xlsx_part,
  )
}

///|
/// Lazily hydrate slides referencing any chart in `chart_parts` and return all
/// matching `(slide_id, shape_id, chart_part)` chart shapes.
pub fn PptxSession::find_chart_targets_for_parts(
  self : PptxSession,
  chart_parts : ReadOnlyArray[String],
) -> ReadOnlyArray[(@base.NodeId, UInt32, String)] raise @base.CoreError {
  self.ensure_open()
  let wanted : Map[String, Bool] = Map([])
  for p in chart_parts {
    wanted[p.to_lower()] = true
  }
  if wanted.is_empty() {
    return ReadOnlyArray::from_array([])
  }
  let slide_indices = self.container.find_slides_referencing_parts(
    self.editor.state(),
    chart_parts,
  )
  let out : Array[(@base.NodeId, UInt32, String)] = []
  for idx in slide_indices {
    let data = self.ensure_slide_loaded_at(idx)
    for shape in data.shapes {
      if shape.kind is @model.Chart(chart_part~, ..) &&
        wanted.contains(chart_part.to_lower()) {
        if data.count_shape_id(shape.shape_id) > 1 {
          raise @base.InvalidTarget(
            reason="ambiguous duplicate shape id \{shape.shape_id} on slide \{data.slide_id.value()}",
          )
        }
        if shape.has_mce_fallback {
          raise @base.UnsupportedConstruct(
            reason="cannot edit chart shape \{shape.shape_id} inside mc:Choice with mc:Fallback sibling",
          )
        }
        out.push((data.slide_id, shape.shape_id, chart_part))
      }
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Read raw chart XML bytes by `chart_part` (preferring staged `pending_part_overrides`).
pub fn PptxSession::read_chart_part_bytes(
  self : PptxSession,
  chart_part : String,
) -> Bytes raise @base.CoreError {
  self.ensure_open()
  self.container.read_chart_bytes(self.editor.state(), chart_part)
}

///|
/// Atomically commit one or more embedded chart updates sharing `embedded_xlsx_part`
/// inside ONE unified `DomainSession` commit (single unified undo/redo history).
pub fn PptxSession::commit_embedded_chart_updates(
  self : PptxSession,
  targets : ReadOnlyArray[@edit.EmbeddedChartTargetUpdate],
  embedded_xlsx_part : String,
  embedded_xlsx_bytes : Bytes,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  for entry in targets {
    ignore(self.ensure_slide_loaded_by_id(entry.slide_id))
  }
  ignore(
    match budget {
      Some(b) =>
        self.editor.commit_embedded_chart_updates(
          targets,
          embedded_xlsx_part,
          embedded_xlsx_bytes,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.commit_embedded_chart_updates(
          targets,
          embedded_xlsx_part,
          embedded_xlsx_bytes,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return the hydrated baseline `PresentationState` for `PresentationSession::replay_and_verify`.
pub fn PptxSession::baseline_state(
  self : PptxSession,
) -> @model.PresentationState raise @base.CoreError {
  self.ensure_open()
  self.editor.baseline_state()
}

///|
/// Return the baseline `StateIdentity` anchored to `baseline_state()`.
pub fn PptxSession::baseline_identity(
  self : PptxSession,
) -> @transaction.StateIdentity raise @base.CoreError {
  self.ensure_open()
  self.editor.baseline_identity()
}

///|
/// Export the active linear transaction log from baseline to head.
pub fn PptxSession::export_tx_log(
  self : PptxSession,
) -> @transaction.DomainTxLog[@edit.PresentationChange] raise @base.CoreError {
  self.ensure_open()
  self.editor.export_tx_log()
}

///|
/// Undo the most recent atomic commit. Returns `true` if a step was undone.
pub fn PptxSession::undo(self : PptxSession) -> Bool raise @base.CoreError {
  self.ensure_open()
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
pub fn PptxSession::redo(self : PptxSession) -> Bool raise @base.CoreError {
  self.ensure_open()
  match self.editor.redo() {
    Some(_) => {
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Produce surgical PPTX output bytes WITHOUT clearing dirty state (G02 contract).
pub fn PptxSession::save_bytes(
  self : PptxSession,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Bytes raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  ignore(self.verify_source_version(None))
  let (out_bytes, metrics) = self.container.save(self.editor.state(), cancel~)
  self.last_save_metrics = Some(metrics)
  out_bytes
}

///|
/// Prepare an immutable in-memory save request under the G02 `SaveCoordinator`
/// without clearing dirty state.
pub fn PptxSession::begin_save(
  self : PptxSession,
  target~ : @common.SaveTarget,
  current_source_version? : UInt64,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @common.SaveRequest raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  let reported_version = self.verify_source_version(current_source_version)
  let (out_bytes, metrics) = self.container.save(self.editor.state(), cancel~)
  let req = self.coordinator.prepare_save(
    target~,
    output_bytes=out_bytes,
    current_source_version=reported_version,
    cancel~,
  )
  self.last_save_metrics = Some(metrics)
  req
}

///|
/// Reconcile an external host `SaveReceipt` against an active save request.
pub fn PptxSession::confirm_save(
  self : PptxSession,
  receipt : @common.SaveReceipt,
) -> @common.AckResult raise @base.CoreError {
  self.ensure_open()
  self.coordinator.acknowledge_save(receipt)
}

///|
/// Abort and drop an active in-flight save request.
pub fn PptxSession::abort_save(
  self : PptxSession,
  request_seq : UInt64,
) -> Bool {
  if self.closed {
    return false
  }
  self.coordinator.cancel_save(request_seq)
}

///|
/// Return live open/decode telemetry (`decoded_slide_parts`, `decoded_media_parts`, etc.).
pub fn PptxSession::open_metrics(
  self : PptxSession,
) -> @pptx_codec.PptxOpenMetrics {
  self.container.open_metrics()
}

///|
/// Return metrics from the most recent successful `save_bytes` or `begin_save`, if any.
pub fn PptxSession::save_metrics(
  self : PptxSession,
) -> @pptx_codec.PptxSaveMetrics? {
  self.last_save_metrics
}

///|
/// Return the list of XML parts parsed so far on the underlying OPC package.
pub fn PptxSession::parsed_xml_parts(self : PptxSession) -> Array[String] {
  self.container.opc().parsed_parts()
}

///|
/// Return the current authoritative immutable `DomainSnapshot`.
pub fn PptxSession::state_snapshot(
  self : PptxSession,
) -> @transaction.DomainSnapshot[@model.PresentationState] raise @base.CoreError {
  self.ensure_open()
  self.editor.snapshot()
}

///|
/// Close the presentation session and save coordinator. Idempotent.
pub fn PptxSession::close(self : PptxSession) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.editor.close()
  self.coordinator.close()
}
