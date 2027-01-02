///|
/// Target-agnostic headless XLSX wire command dispatcher shared by WasmGC and native FFIs.

///|
pub struct XlsxSlot {
  mut session : @sdk_xlsx.XlsxSession?
  outputs : @common.OutputStore
  pending_meta : Map[UInt64, @common.PendingSaveMeta]
  default_copy_id : String
  mut doc_id : @base.DocumentId
  mut source_id : String
  mut permissions : @base.PermissionSet
  mut budget : @base.Budget?
  mut closed : Bool
}

///|
pub fn XlsxSlot::new(copy_target_id~ : String = "output") -> XlsxSlot {
  {
    session: None,
    outputs: @common.OutputStore::new(),
    pending_meta: Map([]),
    default_copy_id: copy_target_id,
    doc_id: @base.DocumentId::new(1UL),
    source_id: "memory",
    permissions: @base.PermissionSet::all(),
    budget: None,
    closed: false,
  }
}

///|
pub fn XlsxSlot::close(self : XlsxSlot) -> Unit {
  self.closed = true
  if self.session is Some(s) {
    s.close()
  }
  self.session = None
  self.outputs.clear()
  self.pending_meta.clear()
}

///|
pub fn XlsxSlot::take_output(self : XlsxSlot, slot : Int32) -> Bytes {
  self.outputs.take(slot)
}

///|
pub fn XlsxSlot::take_latest_output(self : XlsxSlot) -> Bytes? {
  self.outputs.take_latest()
}

///|
pub fn XlsxSlot::clear_outputs(self : XlsxSlot) -> Unit {
  self.outputs.clear()
}

///|
pub fn XlsxSlot::push_output(self : XlsxSlot, bytes : Bytes) -> Int32 {
  self.outputs.push(bytes)
}

///|
pub fn XlsxSlot::session(self : XlsxSlot) -> @sdk_xlsx.XlsxSession? {
  match self.session {
    Some(s) if !self.closed && !s.is_closed() => Some(s)
    _ => None
  }
}

///|
pub fn XlsxSlot::is_closed(self : XlsxSlot) -> Bool {
  match self.session {
    Some(s) => self.closed || s.is_closed()
    None => true
  }
}

///|
pub fn XlsxSlot::default_permissions(self : XlsxSlot) -> @base.PermissionSet {
  self.permissions
}

///|
pub fn XlsxSlot::default_budget(self : XlsxSlot) -> @base.Budget? {
  self.budget
}

///|
fn cell_value_json(value : @sp_store.CellValue) -> Json {
  match value {
    Empty => Json::object({ "kind": Json::string("empty") })
    Number(n) =>
      Json::object({ "kind": Json::string("number"), "value": Json::number(n) })
    Text(s) =>
      Json::object({ "kind": Json::string("string"), "value": Json::string(s) })
    Bool(b) =>
      Json::object({
        "kind": Json::string("boolean"),
        "value": Json::boolean(b),
      })
    Error(code) =>
      Json::object({
        "kind": Json::string("error"),
        "value": Json::string(code),
      })
  }
}

///|
fn opt_calc_mode(
  obj : Map[String, Json],
) -> Result[@sp_formula.CalcMode?, String] {
  match @common.opt_string(obj, "calcMode") {
    Err(msg) => Err(msg)
    Ok(None) => Ok(None)
    Ok(Some("automatic")) => Ok(Some(@sp_formula.CalcMode::Automatic))
    Ok(Some("manual")) => Ok(Some(@sp_formula.CalcMode::Manual))
    Ok(Some(other)) => Err("invalid calcMode: '\{other}'")
  }
}

///|
fn handle_xlsx_open(
  slot : XlsxSlot,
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
  let calc_mode = match opt_calc_mode(obj) {
    Ok(m) => m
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
      "opening XLSX requires Read permission",
    )
  }
  let doc_id = @base.DocumentId::new(doc_id_raw)
  let session = @sdk_xlsx.XlsxSession::open_bytes(
    bytes,
    source_id~,
    source_version~,
    doc_id~,
    calc_mode?,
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
  slot.doc_id = doc_id
  slot.source_id = source_id
  slot.permissions = permissions
  slot.budget = budget
  slot.closed = false
  let ver = session.version_id() catch {
    err => return @common.core_error_json(err)
  }
  let crev = session.content_revision() catch {
    err => return @common.core_error_json(err)
  }
  let names : Array[Json] = []
  for name in session.sheet_names() {
    names.push(Json::string(name))
  }
  @common.ok_json(
    Json::object({
      "sourceId": Json::string(source_id),
      "sourceVersion": @common.u64_json(source_version),
      "versionId": @common.u64_json(ver.value()),
      "docVersion": @common.u64_json(crev.value()),
      "sheetCount": @common.i32_json(session.sheet_count()),
      "sheetNames": Json::array(names),
    }),
  )
}

///|
fn mutation_state_json(session : @sdk_xlsx.XlsxSession) -> String {
  let ver = session.version_id() catch {
    err => return @common.core_error_json(err)
  }
  let crev = session.content_revision() catch {
    err => return @common.core_error_json(err)
  }
  @common.ok_json(
    Json::object({
      "versionId": @common.u64_json(ver.value()),
      "docVersion": @common.u64_json(crev.value()),
      "isDirty": Json::boolean(session.is_dirty()),
      "canUndo": Json::boolean(session.can_undo()),
      "canRedo": Json::boolean(session.can_redo()),
    }),
  )
}

///|
pub fn XlsxSlot::dispatch(
  self : XlsxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> String {
  if cmd == @common.CMD_XLSX_OPEN {
    return handle_xlsx_open(self, obj, inputs, cancels)
  }
  if cmd == @common.CMD_XLSX_CLOSE {
    self.close()
    return @common.ok_empty_json()
  }
  guard self.session is Some(session) && !self.closed else {
    return @common.err_json(ClosedSession, "XLSX session is closed")
  }
  if cmd == @common.CMD_XLSX_SHEET_COUNT {
    return @common.ok_json(
      Json::object({ "count": @common.i32_json(session.sheet_count()) }),
    )
  }
  if cmd == @common.CMD_XLSX_SHEET_NAMES {
    let names : Array[Json] = []
    for name in session.sheet_names() {
      names.push(Json::string(name))
    }
    return @common.ok_json(Json::object({ "names": Json::array(names) }))
  }
  if cmd == @common.CMD_XLSX_GET_CELL {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let coord = match @common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let snap = session.get_cell(sheet, coord) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "sheetName": Json::string(snap.sheet_name),
        "coord": Json::string(snap.coord.to_a1()),
        "value": cell_value_json(snap.value),
        "formula": @common.opt_str_json(snap.formula_expr),
        "locked": Json::boolean(snap.locked),
      }),
    )
  }
  if cmd == @common.CMD_XLSX_SET_CELL_NUMBER {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let coord = match @common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let value = match @common.require_double(obj, "value") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(self, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return @common.err_json(code, msg)
    }
    session.set_cell_number(sheet, coord, value, permissions~, budget?, cancel~) catch {
      err => return @common.core_error_json(err)
    }
    return mutation_state_json(session)
  }
  if cmd == @common.CMD_XLSX_SET_CELL_STRING {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let coord = match @common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let value = match @common.require_string(obj, "value") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(self, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return @common.err_json(code, msg)
    }
    session.set_cell_string(sheet, coord, value, permissions~, budget?, cancel~) catch {
      err => return @common.core_error_json(err)
    }
    return mutation_state_json(session)
  }
  if cmd == @common.CMD_XLSX_SET_CELL_FORMULA {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let coord = match @common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let formula = match @common.require_string(obj, "formula") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(self, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return @common.err_json(code, msg)
    }
    if session.calc_mode() is None {
      session.enable_calculation(mode=@sp_formula.CalcMode::Automatic) catch {
        err => return @common.core_error_json(err)
      }
    }
    session.set_cell_formula(
      sheet,
      coord,
      formula,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    return mutation_state_json(session)
  }
  if cmd == @common.CMD_XLSX_RECALCULATE {
    if session.calc_mode() is None {
      session.enable_calculation(mode=@sp_formula.CalcMode::Automatic) catch {
        err => return @common.core_error_json(err)
      }
    }
    let stats = session.recalculate() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "evaluatedCells": @common.i32_json(stats.evaluated_cells),
        "earlyCutoffs": @common.i32_json(stats.early_cutoffs),
        "touchedSubscriptions": @common.i32_json(stats.touched_subscriptions),
        "aggregateAllocations": @common.i32_json(stats.aggregate_allocations),
        "spillUpdates": @common.i32_json(stats.spill_updates),
        "dirtyCharts": @common.i32_json(stats.dirty_charts),
      }),
    )
  }
  if cmd == @common.CMD_XLSX_UNDO {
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
  if cmd == @common.CMD_XLSX_REDO {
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
  if cmd == @common.CMD_XLSX_SAVE {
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
  if cmd == @common.CMD_XLSX_CONFIRM_SAVE {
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
        self.doc_id,
        self.source_id,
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
  if cmd == @common.CMD_XLSX_CANCEL_SAVE {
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
  if cmd == @common.CMD_XLSX_SAVE_STATUS {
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
  if dispatch_xlsx_ops(self, session, cmd, obj, cancels) is Some(res) {
    return res
  }
  @common.err_json(InvalidTarget, "unknown XLSX command: \{cmd}")
}
