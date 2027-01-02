///|
/// Target-agnostic headless DOCX wire command dispatcher shared by WasmGC and native FFIs.

///|
pub struct DocxSlot {
  mut session : @sdk_docx.DocxSession?
  outputs : @common.OutputStore
  pending_meta : Map[UInt64, @common.PendingSaveMeta]
  default_copy_id : String
  mut permissions : @base.PermissionSet
  mut budget : @base.Budget?
}

///|
pub fn DocxSlot::new(copy_target_id~ : String = "output") -> DocxSlot {
  {
    session: None,
    outputs: @common.OutputStore::new(),
    pending_meta: Map([]),
    default_copy_id: copy_target_id,
    permissions: @base.PermissionSet::all(),
    budget: None,
  }
}

///|
pub fn DocxSlot::close(self : DocxSlot) -> Unit {
  if self.session is Some(s) {
    s.close()
  }
  self.session = None
  self.outputs.clear()
  self.pending_meta.clear()
}

///|
pub fn DocxSlot::take_output(self : DocxSlot, slot : Int32) -> Bytes {
  self.outputs.take(slot)
}

///|
pub fn DocxSlot::take_latest_output(self : DocxSlot) -> Bytes? {
  self.outputs.take_latest()
}

///|
pub fn DocxSlot::clear_outputs(self : DocxSlot) -> Unit {
  self.outputs.clear()
}

///|
pub fn DocxSlot::push_output(self : DocxSlot, bytes : Bytes) -> Int32 {
  self.outputs.push(bytes)
}

///|
pub fn DocxSlot::session(self : DocxSlot) -> @sdk_docx.DocxSession? {
  match self.session {
    Some(s) if !s.is_closed() => Some(s)
    _ => None
  }
}

///|
pub fn DocxSlot::is_closed(self : DocxSlot) -> Bool {
  match self.session {
    Some(s) => s.is_closed()
    None => true
  }
}

///|
pub fn DocxSlot::default_permissions(self : DocxSlot) -> @base.PermissionSet {
  self.permissions
}

///|
pub fn DocxSlot::default_budget(self : DocxSlot) -> @base.Budget? {
  self.budget
}

///|
fn protection_json(prot : @doc_model.ProtectionState) -> Json {
  Json::object({
    "signed": Json::boolean(prot.signed),
    "documentProtected": Json::boolean(prot.document_protected),
    "isProtected": Json::boolean(prot.is_protected()),
    "editRestriction": @common.opt_str_json(prot.edit_restriction),
    "reason": @common.opt_str_json(prot.reason),
  })
}

///|
fn handle_docx_open(
  slot : DocxSlot,
  obj : Map[String, Json],
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> String {
  let bytes = match @common.opt_input_bytes(inputs, obj, "bytesSlot") {
    Ok(b) => b
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  let source_id = match @common.opt_string(obj, "sourceId") {
    Ok(Some(s)) => s
    Ok(None) => "memory"
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  let source_version = match @common.opt_uint64(obj, "sourceVersion") {
    Ok(Some(v)) => v
    Ok(None) => 1UL
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  let doc_id_raw = match @common.opt_uint64(obj, "docId") {
    Ok(Some(v)) => v
    Ok(None) => 1UL
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  let permissions = match @common.opt_permissions(obj, "permissions") {
    Ok(p) => p
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  let budget = match @common.opt_budget(obj, "budget") {
    Ok(b) => b
    Err(msg) => return @common.err_json(ResourceLimit, msg)
  }
  let cancel = match @common.opt_cancel(cancels, obj) {
    Ok(c) => c
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  if !permissions.allows(@base.Permission::Read) {
    return @common.err_json(
      PermissionDenied,
      "opening DOCX requires Read permission",
    )
  }
  let session = @sdk_docx.DocxSession::open_bytes(
    bytes,
    source_id~,
    source_version~,
    doc_id=@base.DocumentId::new(doc_id_raw),
    budget?,
    cancel~,
  ) catch {
    err => return @common.core_error_json(err)
  }
  if slot.session is Some(prev) {
    prev.close()
  }
  slot.outputs.clear()
  slot.pending_meta.clear()
  slot.session = Some(session)
  slot.permissions = permissions
  slot.budget = budget
  let count = session.paragraph_count() catch {
    err => return @common.core_error_json(err)
  }
  let pids = session.paragraph_ids() catch {
    err => return @common.core_error_json(err)
  }
  let ver = session.version_id() catch {
    err => return @common.core_error_json(err)
  }
  let crev = session.content_revision() catch {
    err => return @common.core_error_json(err)
  }
  let prot = session.protection() catch {
    err => return @common.core_error_json(err)
  }
  let ids_json : Array[Json] = []
  for id in pids {
    ids_json.push(@common.u64_json(id.value()))
  }
  @common.ok_json(
    Json::object({
      "docId": @common.u64_json(session.doc_id().value()),
      "sourceId": Json::string(session.source_id()),
      "sourceVersion": @common.u64_json(session.source_version()),
      "versionId": @common.u64_json(ver.value()),
      "docVersion": @common.u64_json(crev.value()),
      "mainPart": Json::string(session.main_part()),
      "paragraphCount": @common.i32_json(count),
      "paragraphIds": Json::array(ids_json),
      "protection": protection_json(prot),
    }),
  )
}

///|
pub fn DocxSlot::dispatch(
  self : DocxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> String {
  if cmd == @common.CMD_DOCX_OPEN {
    return handle_docx_open(self, obj, inputs, cancels)
  }
  if cmd == @common.CMD_DOCX_CLOSE {
    self.close()
    return @common.ok_empty_json()
  }
  guard self.session is Some(session) && !session.is_closed() else {
    return @common.err_json(ClosedSession, "DOCX session is closed")
  }
  if cmd == @common.CMD_DOCX_PARAGRAPH_COUNT {
    let count = session.paragraph_count() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(Json::object({ "count": @common.i32_json(count) }))
  }
  if cmd == @common.CMD_DOCX_PARAGRAPH_IDS {
    let ids = session.paragraph_ids() catch {
      err => return @common.core_error_json(err)
    }
    let arr : Array[Json] = []
    for id in ids {
      arr.push(@common.u64_json(id.value()))
    }
    return @common.ok_json(Json::object({ "ids": Json::array(arr) }))
  }
  if cmd == @common.CMD_DOCX_PARAGRAPH_TEXT {
    let id = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let text = session.paragraph_text(@base.NodeId::new(id)) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(Json::object({ "text": Json::string(text) }))
  }
  if cmd == @common.CMD_DOCX_REPLACE_TEXT {
    let id = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let start_utf16 = match @common.require_int32(obj, "startUtf16") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let end_utf16 = match @common.require_int32(obj, "endUtf16") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let text = match @common.require_string(obj, "text") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(self, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return @common.err_json(code, msg)
    }
    let pid = @base.NodeId::new(id)
    let ver = session.replace_text(
      pid,
      start_utf16,
      end_utf16,
      text,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    let crev = session.content_revision() catch {
      err => return @common.core_error_json(err)
    }
    let p_text = session.paragraph_text(pid) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "versionId": @common.u64_json(ver.value()),
        "docVersion": @common.u64_json(crev.value()),
        "text": Json::string(p_text),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_DOCX_REPLACE_PARAGRAPH_TEXT {
    let id = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let text = match @common.require_string(obj, "text") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(self, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return @common.err_json(code, msg)
    }
    let pid = @base.NodeId::new(id)
    let ver = session.replace_paragraph_text(
      pid,
      text,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    let crev = session.content_revision() catch {
      err => return @common.core_error_json(err)
    }
    let p_text = session.paragraph_text(pid) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "versionId": @common.u64_json(ver.value()),
        "docVersion": @common.u64_json(crev.value()),
        "text": Json::string(p_text),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_DOCX_UNDO {
    let changed = session.undo() catch {
      err => return @common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @common.core_error_json(err)
    }
    let crev = session.content_revision() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @common.u64_json(ver.value()),
        "docVersion": @common.u64_json(crev.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_DOCX_REDO {
    let changed = session.redo() catch {
      err => return @common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @common.core_error_json(err)
    }
    let crev = session.content_revision() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @common.u64_json(ver.value()),
        "docVersion": @common.u64_json(crev.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_DOCX_SAVE {
    let expected = match @common.opt_uint64(obj, "expectedSourceVersion") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let cancel = match @common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let (target, track_receipt, target_kind) = match
      @common.parse_save_request_options(
        obj,
        self.default_copy_id,
        session.primary_target_id(),
      ) {
      Ok(opts) => opts
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let req = session.prepare_save(
      target~,
      current_source_version?=expected,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    if track_receipt {
      self.pending_meta[req.request_seq()] = @common.PendingSaveMeta::from_request(
        req,
      )
    } else {
      ignore(
        session.acknowledge_save(
          @sdk_common.SaveReceipt::new(
            request_seq=req.request_seq(),
            doc_id=req.doc_id(),
            source_id=req.source_id(),
            target=req.target(),
            version_id=req.version_id(),
            content_hash=req.content_hash(),
            outcome=@sdk_common.SaveOutcome::Confirmed,
          ),
        ) catch {
          err => return @common.core_error_json(err)
        },
      )
    }
    let bytes = req.output_bytes()
    let output_slot = self.outputs.push(bytes)
    return @common.build_save_response_json(
      req,
      output_slot,
      bytes.length(),
      target_kind,
      session.is_dirty(),
      session.last_confirmed_version(),
    )
  }
  if cmd == @common.CMD_DOCX_CONFIRM_SAVE {
    let seq = match @common.require_receipt_seq(obj) {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let receipt = match
      @common.build_save_receipt(
        obj,
        seq,
        self.pending_meta.get(seq),
        self.default_copy_id,
        session.primary_target_id(),
        session.doc_id(),
        session.source_id(),
      ) {
      Ok(r) => r
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let ack = session.acknowledge_save(receipt) catch {
      err => return @common.core_error_json(err)
    }
    if !(ack is Ignored(..)) || session.pending_save_count() == 0 {
      self.pending_meta.remove(seq)
    }
    return @common.ack_result_json(
      ack,
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
    )
  }
  if cmd == @common.CMD_DOCX_CANCEL_SAVE {
    let seq = match @common.require_receipt_seq(obj) {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let cancelled = session.cancel_save(seq)
    self.pending_meta.remove(seq)
    return @common.cancel_save_json(
      cancelled,
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
    )
  }
  if cmd == @common.CMD_DOCX_SAVE_STATUS {
    let ver = session.version_id() catch {
      err => return @common.core_error_json(err)
    }
    return @common.save_status_json(
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
      ver,
    )
  }
  if dispatch_docx_ops(self, session, cmd, obj, cancels) is Some(res) {
    return res
  }
  @common.err_json(InvalidTarget, "unknown DOCX command: \{cmd}")
}
