///|
/// Single-format pure-memory DOCX SDK session combining lazy container opening,
/// atomic editing, 4-tier extension safety, and the G02 external save coordinator.
///
/// Zero spreadsheet, layout, font, view, storage, filesystem, or recovery dependencies.

///|
/// Per-transaction layout invalidation classification exposed by `DocxSession`.
#derive(Debug, Eq)
pub(all) enum LayoutChangeKind {
  None
  PlainParagraphText(ReadOnlyArray[@base.NodeId])
  FullResync
}

///|
/// Opaque single-writer DOCX session.
struct DocxSession {
  container : @docx_codec.DocxContainer
  editor : @edit.DocumentSession
  coordinator : @common.SaveCoordinator
  mut pre_save_bytes : Int32
  mut serialized_xml_parts : ReadOnlyArray[String]
  mut last_save_metrics : @docx_codec.DocxSaveMetrics?
  mut closed : Bool
}

///|
fn default_primary_target_id(source_id : String) -> String {
  "primary:" + source_id
}

///|
/// Lazily open a DOCX session from a versioned `ByteSource`.
pub fn DocxSession::open_source(
  source : @archive.ByteSource,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  primary_target_id? : String,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> DocxSession raise @base.CoreError {
  let (container, editor) = @docx_codec.open_docx_source(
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
  {
    container,
    editor,
    coordinator,
    pre_save_bytes: container.open_metrics().editable_bytes,
    serialized_xml_parts: ReadOnlyArray::from_array([]),
    last_save_metrics: None,
    closed: false,
  }
}

///|
/// Lazily open a DOCX session from immutable in-memory bytes.
pub fn DocxSession::open_bytes(
  bytes : Bytes,
  source_id~ : String = "memory",
  source_version~ : UInt64 = 1UL,
  doc_id~ : @base.DocumentId = @base.DocumentId::new(1UL),
  primary_target_id? : String,
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> DocxSession raise @base.CoreError {
  let source = @archive.ByteSource::from_bytes(
    bytes,
    source_id~,
    source_version~,
  )
  DocxSession::open_source(
    source,
    doc_id~,
    primary_target_id?,
    budget?,
    cancel?,
  )
}

///|
fn DocxSession::ensure_open(self : DocxSession) -> Unit raise @base.CoreError {
  if self.closed || self.editor.is_closed() || self.coordinator.is_closed() {
    raise @base.ClosedSession(reason="DOCX session is closed")
  }
}

///|
fn DocxSession::sync_coordinator(
  self : DocxSession,
) -> Unit raise @base.CoreError {
  let snap = self.editor.snapshot()
  self.coordinator.on_document_changed(
    version_id=snap.version_id(),
    content_revision=snap.content_revision(),
    state_identity=snap.state_identity(),
  )
}

///|
/// Return the document session identity.
pub fn DocxSession::doc_id(self : DocxSession) -> @base.DocumentId {
  self.coordinator.doc_id()
}

///|
/// Return the bound source identifier.
pub fn DocxSession::source_id(self : DocxSession) -> String {
  self.container.source_id()
}

///|
/// Return the expected source version captured at open time.
pub fn DocxSession::source_version(self : DocxSession) -> UInt64 {
  self.container.source_version()
}

///|
/// Return the resolved main document part name (e.g. `"word/document.xml"`).
pub fn DocxSession::main_part(self : DocxSession) -> String {
  self.container.main_part()
}

///|
/// Return whether this session has been closed.
pub fn DocxSession::is_closed(self : DocxSession) -> Bool {
  self.closed
}

///|
/// Return paragraph `NodeId` values modified by the most recent commit, undo, or redo.
pub fn DocxSession::last_changed_paragraph_ids(
  self : DocxSession,
) -> ReadOnlyArray[@base.NodeId] {
  if self.closed {
    ReadOnlyArray::from_array([])
  } else {
    self.editor.last_changed_paragraph_ids()
  }
}

///|
/// Return the per-transaction layout change classification for the most recent
/// commit, undo, or redo (`None`, `PlainParagraphText(ids)`, or `FullResync`).
pub fn DocxSession::last_layout_change(self : DocxSession) -> LayoutChangeKind {
  if self.closed {
    None
  } else {
    match self.editor.last_layout_change() {
      @edit.None => None
      @edit.PlainParagraphText(ids) => PlainParagraphText(ids)
      @edit.FullResync => FullResync
    }
  }
}

///|
/// Return the number of paragraphs in document order.
pub fn DocxSession::paragraph_count(
  self : DocxSession,
) -> Int32 raise @base.CoreError {
  self.ensure_open()
  self.editor.state().paragraph_count()
}

///|
/// Return all paragraph `NodeId` values in document order.
pub fn DocxSession::paragraph_ids(
  self : DocxSession,
) -> ReadOnlyArray[@base.NodeId] raise @base.CoreError {
  self.ensure_open()
  self.editor.state().paragraph_ids()
}

///|
/// Return the current UTF-16 text of paragraph `paragraph_id`.
pub fn DocxSession::paragraph_text(
  self : DocxSession,
  paragraph_id : @base.NodeId,
) -> String raise @base.CoreError {
  self.ensure_open()
  guard self.editor.state().paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  p.text
}

///|
/// Return the immutable `Paragraph` record for `paragraph_id`.
pub fn DocxSession::paragraph_info(
  self : DocxSession,
  paragraph_id : @base.NodeId,
) -> @model.Paragraph raise @base.CoreError {
  self.ensure_open()
  guard self.editor.state().paragraph_by_id(paragraph_id) is Some(p) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{paragraph_id.value()}",
    )
  }
  p
}

///|
/// Return all L2 `InlineAnchor`s attached to `paragraph_id`.
pub fn DocxSession::anchors(
  self : DocxSession,
  paragraph_id : @base.NodeId,
) -> ReadOnlyArray[@model.InlineAnchor] raise @base.CoreError {
  self.paragraph_info(paragraph_id).anchors
}

///|
/// Return all L3 `ProtectedSpan`s inside `paragraph_id`.
pub fn DocxSession::protected_spans(
  self : DocxSession,
  paragraph_id : @base.NodeId,
) -> ReadOnlyArray[@model.ProtectedSpan] raise @base.CoreError {
  self.paragraph_info(paragraph_id).protected_spans
}

///|
/// Return the logical resource references discovered without decoding media bytes.
pub fn DocxSession::resources(
  self : DocxSession,
) -> ReadOnlyArray[@base.LogicalResourceRef] raise @base.CoreError {
  self.ensure_open()
  self.editor.state().resources()
}

///|
/// Return the aggregate 4-tier extension summary.
pub fn DocxSession::extension_summary(
  self : DocxSession,
) -> @model.ExtensionSummary raise @base.CoreError {
  self.ensure_open()
  self.editor.state().extensions()
}

///|
/// Return the document protection and digital signature state.
pub fn DocxSession::protection(
  self : DocxSession,
) -> @model.ProtectionState raise @base.CoreError {
  self.ensure_open()
  self.editor.state().protection()
}

///|
/// Return whether L4 protection or a digital signature prevents editing and saving.
pub fn DocxSession::is_protected(
  self : DocxSession,
) -> Bool raise @base.CoreError {
  self.ensure_open()
  self.editor.state().protection().is_protected()
}

///|
/// Attach a user `InlineAnchor` to `paragraph_id`.
pub fn DocxSession::attach_anchor(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  anchor : @model.InlineAnchor,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  ignore(@edit.attach_anchor(self.editor, paragraph_id, anchor))
  self.sync_coordinator()
}

///|
/// Atomically replace UTF-16 range `[start_utf16, end_utf16)` inside `paragraph_id`.
pub fn DocxSession::replace_text(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  start_utf16 : Int32,
  end_utf16 : Int32,
  new_text : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.replace_text(
          self.editor,
          paragraph_id,
          start_utf16,
          end_utf16,
          new_text,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.replace_text(
          self.editor,
          paragraph_id,
          start_utf16,
          end_utf16,
          new_text,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically replace the entire text content of `paragraph_id`.
pub fn DocxSession::replace_paragraph_text(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  new_text : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  let len = self.paragraph_text(paragraph_id).length()
  self.replace_text(
    paragraph_id,
    0,
    len,
    new_text,
    permissions~,
    budget?,
    cancel~,
  )
}

///|
/// Undo the most recent atomic text edit. Returns `true` if a step was undone.
pub fn DocxSession::undo(self : DocxSession) -> Bool raise @base.CoreError {
  self.ensure_open()
  match @edit.undo(self.editor) {
    Some(_) => {
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Redo the most recently undone atomic text edit. Returns `true` if a step was redone.
pub fn DocxSession::redo(self : DocxSession) -> Bool raise @base.CoreError {
  self.ensure_open()
  match @edit.redo(self.editor) {
    Some(_) => {
      self.sync_coordinator()
      true
    }
    None => false
  }
}

///|
/// Return whether an undo step is currently available.
pub fn DocxSession::can_undo(self : DocxSession) -> Bool {
  !self.closed && self.editor.can_undo()
}

///|
/// Return whether a redo step is currently available.
pub fn DocxSession::can_redo(self : DocxSession) -> Bool {
  !self.closed && self.editor.can_redo()
}

///|
/// Return whether unconfirmed edits exist relative to the confirmed primary target.
pub fn DocxSession::is_dirty(self : DocxSession) -> Bool {
  !self.closed && self.coordinator.is_dirty()
}

///|
/// Return the current transaction `VersionId`.
pub fn DocxSession::version_id(
  self : DocxSession,
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  self.coordinator.current_version()
}

///|
/// Return the current `ContentRevision`.
pub fn DocxSession::content_revision(
  self : DocxSession,
) -> @base.ContentRevision raise @base.CoreError {
  self.ensure_open()
  self.coordinator.current_content_revision()
}

///|
/// Return the last host-confirmed primary `VersionId`, if any.
pub fn DocxSession::last_confirmed_version(
  self : DocxSession,
) -> @base.VersionId? {
  self.coordinator.last_confirmed_version()
}

///|
/// Return the bound primary save target identifier.
pub fn DocxSession::primary_target_id(self : DocxSession) -> String {
  self.coordinator.primary_target_id()
}

///|
/// Return the number of active unacknowledged save requests.
pub fn DocxSession::pending_save_count(self : DocxSession) -> Int32 {
  self.coordinator.pending_request_count()
}

///|
/// Prepare an immutable in-memory save request without clearing dirty state.
///
/// Rejects closed sessions, cancelled tokens, L4 protected/signed documents,
/// source-version drift, and invalid targets without mutating metrics or coordinator state.
pub fn DocxSession::prepare_save(
  self : DocxSession,
  target~ : @common.SaveTarget,
  current_source_version? : UInt64,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @common.SaveRequest raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  let live_source_version = self.container
    .opc()
    .archive()
    .source()
    .current_version()
  let reported_version = match current_source_version {
    Some(v) => v
    None => live_source_version
  }
  if live_source_version != self.container.source_version() {
    raise @base.VersionMismatch(
      expected=self.container.source_version(),
      actual=live_source_version,
      reason="source version drift: expected \{self.container.source_version()}, got \{live_source_version}",
    )
  }
  if reported_version != self.container.source_version() {
    raise @base.VersionMismatch(
      expected=self.container.source_version(),
      actual=reported_version,
      reason="source version drift: expected \{self.container.source_version()}, got \{reported_version}",
    )
  }
  let (out_bytes, metrics) = @docx_codec.save_docx(
    self.container,
    self.editor.state(),
    cancel~,
  )
  let req = self.coordinator.prepare_save(
    target~,
    output_bytes=out_bytes,
    current_source_version=reported_version,
    cancel~,
  )
  self.pre_save_bytes = self.container.opc().bytes_read()
  self.serialized_xml_parts = metrics.serialized_xml_parts
  self.last_save_metrics = Some(metrics)
  req
}

///|
/// Reconcile an external host `SaveReceipt` against an active save request.
pub fn DocxSession::acknowledge_save(
  self : DocxSession,
  receipt : @common.SaveReceipt,
) -> @common.AckResult raise @base.CoreError {
  self.ensure_open()
  self.coordinator.acknowledge_save(receipt)
}

///|
/// Cancel and drop an active in-flight save request.
pub fn DocxSession::cancel_save(
  self : DocxSession,
  request_seq : UInt64,
) -> Bool {
  if self.closed {
    return false
  }
  self.coordinator.cancel_save(request_seq)
}

///|
/// Return the list of XML parts parsed during lazy open (and on demand).
pub fn DocxSession::parsed_xml_parts(self : DocxSession) -> Array[String] {
  self.container.opc().parsed_parts()
}

///|
/// Return the list of XML parts serialized by the most recent successful `prepare_save`.
pub fn DocxSession::serialized_xml_parts(self : DocxSession) -> Array[String] {
  let out : Array[String] = Array(capacity=self.serialized_xml_parts.length())
  for part in self.serialized_xml_parts {
    out.push(part)
  }
  out
}

///|
/// Return metrics from the most recent successful `prepare_save`, if any.
pub fn DocxSession::last_save_metrics(
  self : DocxSession,
) -> @docx_codec.DocxSaveMetrics? {
  self.last_save_metrics
}

///|
/// Return pure-memory read/write telemetry (zero storage, filesystem, and recovery calls).
pub fn DocxSession::telemetry(
  self : DocxSession,
) -> @common.ReadTelemetry raise @base.CoreError {
  let open_metrics = self.container.open_metrics()
  @common.ReadTelemetry::new(
    first_readable_bytes=open_metrics.first_readable_bytes,
    editable_bytes=open_metrics.editable_bytes,
    pre_save_bytes=self.pre_save_bytes,
    parsed_xml_parts=open_metrics.parsed_xml_parts.length(),
    serialized_xml_parts=self.serialized_xml_parts.length(),
  )
}

///|
/// Close the editing session and save coordinator, rejecting subsequent operations. Idempotent.
pub fn DocxSession::close(self : DocxSession) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  @edit.close(self.editor)
  self.coordinator.close()
}
