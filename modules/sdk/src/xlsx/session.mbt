///|
/// Single-format pure-memory XLSX SDK session combining lazy OOXML loading,
/// atomic workbook editing, and G02 external save confirmation.

///|
/// Immutable snapshot of one worksheet cell returned by `XlsxSession::get_cell`.
#derive(Debug, Eq)
pub struct CellSnapshot {
  sheet_name : String
  coord : @store.CellCoord
  value : @store.CellValue
  style_index : Int32?
  shared_string_index : Int32?
  formula_expr : String?
  locked : Bool
}

///|
/// Opaque single-writer XLSX memory session (zero DOCX, layout, font, storage, or FS dependencies).
struct XlsxSession {
  container : @spxlsx.XlsxContainer
  session : @edit.WorkbookSession
  coordinator : @common.SaveCoordinator
  default_budget : @base.Budget?
  mut calc_engine : @spxlsx.XlsxCalcEngine?
  mut editable_bytes : Int32
  mut pre_save_bytes : Int32
  mut last_save_metrics : @spxlsx.XlsxSaveMetrics?
  mut total_serialized_xml_parts : Int32
  mut derived_deps_hydrated : Bool
  mut output_epoch : UInt64
  mut next_sheet_node_id : UInt64
  mut closed : Bool
}

///|
fn open_from_container(
  container : @spxlsx.XlsxContainer,
  primary_target_id : String,
  doc_id : @base.DocumentId,
  calc_mode : @formula.CalcMode?,
  default_budget : @base.Budget?,
) -> XlsxSession raise @base.CoreError {
  let initial_state = container.initial_state()
  let origin_digest = container.origin_digest()
  let session = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest~,
    initial_state~,
  )
  let coordinator = @common.SaveCoordinator::new(
    doc_id~,
    source_id=container.source_id(),
    source_version=container.source_version(),
    primary_target_id~,
    initial_version=session.version_id(),
    initial_content_revision=session.content_revision(),
    initial_state_identity=session.state_identity(),
  )
  let xlsx_session = XlsxSession::{
    container,
    session,
    coordinator,
    default_budget,
    calc_engine: None,
    editable_bytes: 0,
    pre_save_bytes: 0,
    last_save_metrics: None,
    total_serialized_xml_parts: 0,
    derived_deps_hydrated: false,
    output_epoch: 0UL,
    next_sheet_node_id: initial_state.sheet_count().to_uint64() + 1UL,
    closed: false,
  }
  if calc_mode is Some(mode) {
    xlsx_session.enable_calculation(mode~)
  }
  xlsx_session
}

///|
/// Lazily open an XLSX session from immutable in-memory bytes.
/// When `calc_mode` is `None` (default), preserves P58.2 read/edit guard behavior.
pub fn XlsxSession::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  primary_target_id~ : String = "primary",
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  calc_mode? : @formula.CalcMode,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> XlsxSession raise @base.CoreError {
  let container = @spxlsx.XlsxContainer::open_bytes(
    bytes,
    source_id~,
    source_version~,
    budget?,
    cancel?,
  )
  open_from_container(container, primary_target_id, doc_id, calc_mode, budget)
}

///|
/// Lazily open an XLSX session from a versioned `ByteSource`.
/// When `calc_mode` is `None` (default), preserves P58.2 read/edit guard behavior.
pub fn XlsxSession::open_source(
  source : @archive.ByteSource,
  primary_target_id~ : String = "primary",
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  calc_mode? : @formula.CalcMode,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> XlsxSession raise @base.CoreError {
  let container = @spxlsx.XlsxContainer::open_source(source, budget?, cancel?)
  open_from_container(container, primary_target_id, doc_id, calc_mode, budget)
}

///|
fn XlsxSession::effective_budget(
  self : XlsxSession,
  budget : @base.Budget?,
) -> @base.Budget? {
  match budget {
    Some(b) => Some(b)
    None => self.default_budget
  }
}

///|
fn XlsxSession::ensure_open(self : XlsxSession) -> Unit raise @base.CoreError {
  if self.closed {
    raise @base.ClosedSession(reason="XLSX session is closed")
  }
}

///|
fn XlsxSession::ensure_sheet_loaded(
  self : XlsxSession,
  sheet_name : String,
) -> (Int32, @store.SheetState) raise @base.CoreError {
  let state = self.session.state()
  guard state.find_sheet(sheet_name) is Some((idx, sheet)) else {
    raise @base.InvalidTarget(reason="worksheet not found: \{sheet_name}")
  }
  if sheet.is_loaded() {
    return (idx, sheet)
  }
  let (loaded_sheet, newly_loaded_sst) = self.container.load_sheet(sheet)
  if newly_loaded_sst is Some(entries) {
    self.session.hydrate_loaded_shared_strings(entries)
  }
  self.session.hydrate_loaded_sheet(idx, loaded_sheet)
  (idx, loaded_sheet)
}

///|
fn XlsxSession::prepare_for_edit(
  self : XlsxSession,
  target_sheet_name : String,
) -> Unit raise @base.CoreError {
  ignore(self.ensure_sheet_loaded(target_sheet_name))
  if !self.derived_deps_hydrated {
    let state = self.session.state()
    let deps = self.container.ensure_derived_deps(state.sheets_array())
    self.session.hydrate_derived_deps(deps)
    self.derived_deps_hydrated = true
  }
  if self.editable_bytes == 0 {
    self.editable_bytes = self.container.bytes_read()
  }
}

///|
fn derive_save_state_identity(
  base_id : @transaction.StateIdentity,
  mode_tag : String,
  has_uncalculated_dirty : Bool,
  has_ext_recalc : Bool,
) -> @transaction.StateIdentity {
  base_id.derive_variant(
    "xlsx-save-id-v1",
    "mode=\{mode_tag}|dirty=\{has_uncalculated_dirty}|ext=\{has_ext_recalc}",
  )
}

///|
fn XlsxSession::effective_save_coords(
  self : XlsxSession,
) -> (@base.VersionId, @base.ContentRevision, @transaction.StateIdentity) raise @base.CoreError {
  let base_v = self.session.version_id()
  let base_rev = self.session.content_revision()
  let base_id = self.session.state_identity()
  let eff_v = @base.VersionId::new(base_v.value() + self.output_epoch)
  let eff_rev = @base.ContentRevision::new(base_rev.value() + self.output_epoch)
  let eff_id = match self.calc_engine {
    None => base_id
    Some(engine) => {
      let mode = engine.calc_mode()
      let has_dirty = engine.has_dirty_outputs()
      let has_ext = engine.has_external_recalc_needed()
      let manual_dirty = mode == @formula.CalcMode::Manual && has_dirty
      if !manual_dirty && !has_ext {
        base_id
      } else {
        derive_save_state_identity(
          base_id,
          if manual_dirty {
            "manual-dirty"
          } else {
            "auto"
          },
          manual_dirty,
          has_ext,
        )
      }
    }
  }
  (eff_v, eff_rev, eff_id)
}

///|
fn XlsxSession::sync_coordinator(
  self : XlsxSession,
) -> Unit raise @base.CoreError {
  let (eff_v, eff_rev, eff_id) = self.effective_save_coords()
  self.coordinator.on_document_changed(
    version_id=eff_v,
    content_revision=eff_rev,
    state_identity=eff_id,
  )
}

///|
/// Return whether this session has been closed.
pub fn XlsxSession::is_closed(self : XlsxSession) -> Bool {
  self.closed
}

///|
/// Return the expected source version captured at open time.
pub fn XlsxSession::source_version(self : XlsxSession) -> UInt64 {
  self.container.source_version()
}

///|
/// Return worksheet names in workbook order without loading worksheet XML.
pub fn XlsxSession::sheet_names(self : XlsxSession) -> Array[String] {
  match self.session.try_snapshot() {
    Some(snap) => snap.state().sheet_names()
    None => self.container.initial_state().sheet_names()
  }
}

///|
/// Return the number of worksheets without loading worksheet XML.
pub fn XlsxSession::sheet_count(self : XlsxSession) -> Int32 {
  match self.session.try_snapshot() {
    Some(snap) => snap.state().sheet_count()
    None => self.container.initial_state().sheet_count()
  }
}

///|
/// Return whether `sheet_name`'s worksheet DOM has been loaded into memory.
/// Does not trigger loading.
pub fn XlsxSession::is_sheet_loaded(
  self : XlsxSession,
  sheet_name : String,
) -> Bool raise @base.CoreError {
  self.ensure_open()
  let state = self.session.state()
  guard state.find_sheet(sheet_name) is Some((_, sheet)) else {
    raise @base.InvalidTarget(reason="worksheet not found: \{sheet_name}")
  }
  sheet.is_loaded()
}

///|
/// Return whether `sheet_name` carries `<sheetProtection sheet="1"/>`, loading that sheet on demand.
pub fn XlsxSession::is_sheet_protected(
  self : XlsxSession,
  sheet_name : String,
) -> Bool raise @base.CoreError {
  self.ensure_open()
  let (_, sheet) = self.ensure_sheet_loaded(sheet_name)
  sheet.is_protected()
}

///|
/// Return the authoritative `@formula.EffectiveSheetView` for `sheet_name`,
/// ensuring callers project/read from the exact same calculation state as save.
pub fn XlsxSession::effective_sheet_view(
  self : XlsxSession,
  sheet_name : String,
) -> @formula.EffectiveSheetView raise @base.CoreError {
  self.ensure_open()
  let (_, sheet) = self.ensure_sheet_loaded(sheet_name)
  let content_version = self.content_revision().value()
  match self.calc_engine {
    Some(engine) => engine.effective_sheet_view(sheet, content_version~)
    None =>
      @formula.EffectiveSheetView::from_sheet(
        sheet,
        calc=None,
        content_version~,
        calc_version=0UL,
      )
  }
}

///|
/// Read a cell snapshot from `sheet_name`, lazily loading only that sheet and required shared strings/styles.
pub fn XlsxSession::get_cell(
  self : XlsxSession,
  sheet_name : String,
  a1_ref : String,
) -> CellSnapshot raise @base.CoreError {
  self.ensure_open()
  let coord = @store.CellCoord::parse_a1(a1_ref)
  if self.calc_engine is Some(engine) {
    return self.calc_get_cell(engine, sheet_name, coord)
  }
  let (_, sheet) = self.ensure_sheet_loaded(sheet_name)
  match sheet.cell(coord) {
    Some(rec) => {
      let formula_expr = match rec.formula {
        Some(fc) => Some(fc.expr)
        None => None
      }
      CellSnapshot::{
        sheet_name: sheet.name,
        coord,
        value: rec.value,
        style_index: rec.style_index,
        shared_string_index: rec.shared_string_index,
        formula_expr,
        locked: rec.locked,
      }
    }
    None =>
      CellSnapshot::{
        sheet_name: sheet.name,
        coord,
        value: @store.CellValue::Empty,
        style_index: None,
        shared_string_index: None,
        formula_expr: None,
        locked: true,
      }
  }
}

///|
/// Set a finite numeric value on `sheet_name!a1_ref` atomically.
pub fn XlsxSession::set_cell_number(
  self : XlsxSession,
  sheet_name : String,
  a1_ref : String,
  value : Double,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let coord = @store.CellCoord::parse_a1(a1_ref)
  let eff_budget = self.effective_budget(budget)
  if self.calc_engine is Some(engine) {
    self.calc_set_value(
      engine,
      sheet_name,
      coord,
      @store.CellValue::Number(value),
      permissions,
      eff_budget,
      cancel,
    )
    return
  }
  self.prepare_for_edit(sheet_name)
  ignore(
    self.session.set_cell_number(
      sheet_name,
      coord,
      value,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  self.sync_coordinator()
}

///|
/// Set a valid XML 1.0 string value on `sheet_name!a1_ref` atomically without mutating shared strings in place.
pub fn XlsxSession::set_cell_string(
  self : XlsxSession,
  sheet_name : String,
  a1_ref : String,
  value : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let coord = @store.CellCoord::parse_a1(a1_ref)
  let eff_budget = self.effective_budget(budget)
  if self.calc_engine is Some(engine) {
    self.calc_set_value(
      engine,
      sheet_name,
      coord,
      @store.CellValue::Text(value),
      permissions,
      eff_budget,
      cancel,
    )
    return
  }
  self.prepare_for_edit(sheet_name)
  ignore(
    self.session.set_cell_string(
      sheet_name,
      coord,
      value,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  self.sync_coordinator()
}

///|
/// Set a boolean value on `sheet_name!a1_ref` atomically.
pub fn XlsxSession::set_cell_bool(
  self : XlsxSession,
  sheet_name : String,
  a1_ref : String,
  value : Bool,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let coord = @store.CellCoord::parse_a1(a1_ref)
  let eff_budget = self.effective_budget(budget)
  if self.calc_engine is Some(engine) {
    self.calc_set_value(
      engine,
      sheet_name,
      coord,
      @store.CellValue::Bool(value),
      permissions,
      eff_budget,
      cancel,
    )
    return
  }
  self.prepare_for_edit(sheet_name)
  ignore(
    self.session.set_cell_bool(
      sheet_name,
      coord,
      value,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  self.sync_coordinator()
}

///|
/// Clear the value of `sheet_name!a1_ref` atomically while preserving its style index.
pub fn XlsxSession::clear_cell(
  self : XlsxSession,
  sheet_name : String,
  a1_ref : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let coord = @store.CellCoord::parse_a1(a1_ref)
  let eff_budget = self.effective_budget(budget)
  if self.calc_engine is Some(engine) {
    self.calc_set_value(
      engine,
      sheet_name,
      coord,
      @store.CellValue::Empty,
      permissions,
      eff_budget,
      cancel,
    )
    return
  }
  self.prepare_for_edit(sheet_name)
  ignore(
    self.session.clear_cell(
      sheet_name,
      coord,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  self.sync_coordinator()
}

///|
/// Undo the most recent edit, returning whether history moved backward.
pub fn XlsxSession::undo(self : XlsxSession) -> Bool raise @base.CoreError {
  self.ensure_open()
  match self.session.undo_with_change() {
    Some((_, change)) => {
      if self.calc_engine is Some(engine) {
        self.calc_apply_undo(engine, change)
      }
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Redo the most recently undone edit, returning whether history moved forward.
pub fn XlsxSession::redo(self : XlsxSession) -> Bool raise @base.CoreError {
  self.ensure_open()
  match self.session.redo_with_change() {
    Some((_, change)) => {
      if self.calc_engine is Some(engine) {
        self.calc_apply_redo(engine, change)
      }
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Return whether undo history is available.
pub fn XlsxSession::can_undo(self : XlsxSession) -> Bool {
  self.session.can_undo()
}

///|
/// Return whether redo history is available.
pub fn XlsxSession::can_redo(self : XlsxSession) -> Bool {
  self.session.can_redo()
}

///|
/// Return whether unconfirmed edits differ from the confirmed primary (or initial) revision.
pub fn XlsxSession::is_dirty(self : XlsxSession) -> Bool {
  self.coordinator.is_dirty()
}

///|
/// Return the current transaction `VersionId`.
pub fn XlsxSession::version_id(
  self : XlsxSession,
) -> @base.VersionId raise @base.CoreError {
  @base.VersionId::new(self.session.version_id().value() + self.output_epoch)
}

///|
/// Return the current transaction `ContentRevision`.
pub fn XlsxSession::content_revision(
  self : XlsxSession,
) -> @base.ContentRevision raise @base.CoreError {
  @base.ContentRevision::new(
    self.session.content_revision().value() + self.output_epoch,
  )
}

///|
/// Return the bound primary save target identifier.
pub fn XlsxSession::primary_target_id(self : XlsxSession) -> String {
  self.coordinator.primary_target_id()
}

///|
/// Return the last host-confirmed primary `VersionId`, if any.
pub fn XlsxSession::last_confirmed_version(
  self : XlsxSession,
) -> @base.VersionId? {
  self.coordinator.last_confirmed_version()
}

///|
/// Return the number of active unacknowledged save requests.
pub fn XlsxSession::pending_save_count(self : XlsxSession) -> Int32 {
  self.coordinator.pending_request_count()
}

///|
/// Prepare an in-memory surgical save request without clearing dirty state.
pub fn XlsxSession::prepare_save(
  self : XlsxSession,
  target~ : @common.SaveTarget,
  current_source_version? : UInt64,
  cancel? : @base.CancellationToken,
) -> @common.SaveRequest raise @base.CoreError {
  self.ensure_open()
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  active_cancel.check()
  let ver = match current_source_version {
    Some(v) => v
    None => self.container.source_version()
  }
  if ver != self.container.source_version() {
    raise @base.VersionMismatch(
      expected=self.container.source_version(),
      actual=ver,
      reason="source version drift: expected \{self.container.source_version()}, got \{ver}",
    )
  }
  self.container.verify_source_version()
  let pre_save = self.container.bytes_read()
  let (bytes, metrics) = match self.calc_engine {
    Some(engine) => self.calc_save_bytes(engine, active_cancel)
    None => self.container.save(self.session.state(), cancel=active_cancel)
  }
  let req = self.coordinator.prepare_save(
    target~,
    output_bytes=bytes,
    current_source_version=ver,
    cancel=active_cancel,
  )
  self.pre_save_bytes = pre_save
  self.last_save_metrics = Some(metrics)
  self.total_serialized_xml_parts += metrics.serialized_xml_parts
  req
}

///|
/// Reconcile an external host `SaveReceipt` against pending in-flight requests.
pub fn XlsxSession::acknowledge_save(
  self : XlsxSession,
  receipt : @common.SaveReceipt,
) -> @common.AckResult raise @base.CoreError {
  self.ensure_open()
  self.coordinator.acknowledge_save(receipt)
}

///|
/// Cancel and drop a pending save request by sequence number.
pub fn XlsxSession::cancel_save(
  self : XlsxSession,
  request_seq : UInt64,
) -> Bool {
  self.coordinator.cancel_save(request_seq)
}

///|
/// Return pure-memory read/serialization telemetry (with zero storage, FS, or recovery calls).
pub fn XlsxSession::telemetry(
  self : XlsxSession,
) -> @common.ReadTelemetry raise @base.CoreError {
  let editable = if self.editable_bytes > 0 {
    self.editable_bytes
  } else {
    self.container.first_readable_bytes()
  }
  @common.ReadTelemetry::new(
    first_readable_bytes=self.container.first_readable_bytes(),
    editable_bytes=editable,
    pre_save_bytes=self.pre_save_bytes,
    parsed_xml_parts=self.container.parsed_xml_parts().length(),
    serialized_xml_parts=self.total_serialized_xml_parts,
    storage_api_calls=0,
    fs_api_calls=0,
    recovery_probe_calls=0,
  )
}

///|
/// Return all XML parts parsed so far on the underlying container.
pub fn XlsxSession::parsed_xml_parts(self : XlsxSession) -> Array[String] {
  self.container.parsed_xml_parts()
}

///|
/// Return cumulative serialized XML part count across `prepare_save` calls.
pub fn XlsxSession::serialized_xml_parts(self : XlsxSession) -> Int32 {
  self.total_serialized_xml_parts
}

///|
/// Return save metrics from the most recent `prepare_save`, if any.
pub fn XlsxSession::last_save_metrics(
  self : XlsxSession,
) -> @spxlsx.XlsxSaveMetrics? {
  self.last_save_metrics
}

///|
/// Close the session and drop pending requests and undo stacks. Idempotent.
pub fn XlsxSession::close(self : XlsxSession) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.calc_engine = None
  self.session.close()
  self.coordinator.close()
}
