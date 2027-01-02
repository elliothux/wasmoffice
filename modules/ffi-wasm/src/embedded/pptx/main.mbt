///|
/// Optional isolated WasmGC foreign library for PPTX embedded chart workbook editing.

///|
priv struct EmbeddedPptxSlot {
  mut session : @sdk_pptx.PptxSession?
  editor : @emb_pptx.PptxEmbeddedChartEditor
  outputs : @wire_common.OutputStore
  pending_meta : Map[UInt64, @wire_common.PendingSaveMeta]
  mut permissions : @base.PermissionSet
  mut budget : @base.Budget?
}

///|
let sessions : Map[Int32, EmbeddedPptxSlot] = Map([])

///|
let cancels : @wire_common.CancelRegistry = @wire_common.CancelRegistry::new()

///|
let next_handle : Ref[Int32] = { val: 1, }

///|
#export_name("abi_version")
pub fn abi_version() -> Int32 {
  @wire_common.ABI_VERSION
}

///|
#export_name("abi_new_bytes")
pub fn abi_new_bytes(length : Int32) -> @common.StagingBytes {
  @common.transport_new_bytes(length)
}

///|
#export_name("abi_write_bytes")
pub fn abi_write_bytes(
  target : @common.StagingBytes,
  offset : Int32,
  count : Int32,
) -> Unit {
  @common.transport_write_bytes(target, offset, count)
}

///|
#export_name("abi_read_bytes")
pub fn abi_read_bytes(input : Bytes, offset : Int32, count : Int32) -> Unit {
  @common.transport_read_bytes(input, offset, count)
}

///|
#export_name("abi_byte_length")
pub fn abi_byte_length(input : Bytes) -> Int32 {
  @common.transport_byte_length(input)
}

///|
#export_name("abi_new_inputs")
pub fn abi_new_inputs() -> @wire_common.InputList {
  @common.transport_new_inputs()
}

///|
#export_name("abi_push_bytes")
pub fn abi_push_bytes(
  inputs : @wire_common.InputList,
  staged : @common.StagingBytes,
) -> Unit {
  @common.transport_push_bytes(inputs, staged)
}

///|
#export_name("abi_take_output")
pub fn abi_take_output(handle : Int32, slot : Int32) -> Bytes {
  match sessions.get(handle) {
    Some(s) => s.outputs.take(slot)
    None => Bytes::make(0, b'\x00')
  }
}

///|
#export_name("abi_clear_outputs")
pub fn abi_clear_outputs(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(s) => s.outputs.clear()
    None => ()
  }
}

///|
#export_name("abi_cancel_new")
pub fn abi_cancel_new() -> Int32 {
  cancels.create()
}

///|
#export_name("abi_cancel_trigger")
pub fn abi_cancel_trigger(id : Int32, reason : String) -> Int32 {
  cancels.trigger(id, reason)
}

///|
#export_name("abi_cancel_free")
pub fn abi_cancel_free(id : Int32) -> Int32 {
  cancels.free(id)
}

///|
#export_name("embedded_pptx_new")
pub fn embedded_pptx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    session: None,
    editor: @emb_pptx.PptxEmbeddedChartEditor::new(),
    outputs: @wire_common.OutputStore::new(),
    pending_meta: Map([]),
    permissions: @base.PermissionSet::all(),
    budget: None,
  }
  id
}

///|
#export_name("embedded_pptx_close")
pub fn embedded_pptx_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      if slot.session is Some(s) {
        s.close()
      }
      slot.session = None
      slot.outputs.clear()
      slot.pending_meta.clear()
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn cache_json(cache : @pmodel.ChartCacheData) -> Json {
  let cats : Array[Json] = []
  for c in cache.categories {
    cats.push(@wire_common.opt_str_json(c))
  }
  let series_arr : Array[Json] = []
  for s in cache.series {
    let vals : Array[Json] = []
    for v in s.values {
      match v {
        Some(n) => vals.push(Json::number(n))
        None => vals.push(Json::null())
      }
    }
    series_arr.push(
      Json::object({
        "name": Json::string(s.name),
        "formulaRef": Json::string(s.formula_ref),
        "plotType": Json::string(s.plot_type),
        "values": Json::array(vals),
      }),
    )
  }
  Json::object({
    "title": Json::string(cache.title),
    "chartType": Json::string(cache.chart_type),
    "categories": Json::array(cats),
    "series": Json::array(series_arr),
  })
}

///|
fn dispatch_embedded_pptx(
  slot : EmbeddedPptxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_OPEN {
    let bytes = match @wire_common.opt_input_bytes(inputs, obj, "bytesSlot") {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let source_id = match @wire_common.opt_string(obj, "sourceId") {
      Ok(Some(s)) => s
      Ok(None) => "memory"
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let source_version = match @wire_common.opt_uint64(obj, "sourceVersion") {
      Ok(Some(v)) => v
      Ok(None) => 1UL
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let doc_id = match @wire_common.opt_uint64(obj, "docId") {
      Ok(Some(v)) => v
      Ok(None) => 1UL
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let permissions = match @wire_common.opt_permissions(obj, "permissions") {
      Ok(p) => p
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let budget = match @wire_common.opt_budget(obj, "budget") {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(ResourceLimit, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    if !permissions.allows(@base.Permission::Read) {
      return @wire_common.err_json(
        PermissionDenied,
        "opening embedded PPTX requires Read permission",
      )
    }
    let session = @sdk_pptx.PptxSession::open_bytes(
      bytes,
      source_id~,
      source_version~,
      doc_id=@base.DocumentId::new(doc_id),
      budget?,
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    if slot.session is Some(prev) {
      prev.close()
    }
    slot.outputs.clear()
    slot.pending_meta.clear()
    slot.session = Some(session)
    slot.permissions = permissions
    slot.budget = budget
    let count = session.slide_count() catch {
      err => return @wire_common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "docId": @wire_common.u64_json(session.doc_id().value()),
        "sourceVersion": @wire_common.u64_json(session.source_version()),
        "versionId": @wire_common.u64_json(ver.value()),
        "slideCount": @wire_common.i32_json(count),
      }),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_CLOSE {
    if slot.session is Some(s) {
      s.close()
    }
    slot.session = None
    slot.outputs.clear()
    slot.pending_meta.clear()
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_EMBEDDED_WORKBOOK_OPENS {
    return @wire_common.ok_json(
      Json::object({
        "count": @wire_common.i32_json(slot.editor.embedded_workbook_opens()),
      }),
    )
  }
  guard slot.session is Some(session) && !session.is_closed() else {
    return @wire_common.err_json(
      ClosedSession,
      "embedded-pptx session is closed",
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_READ_CACHED_SERIES {
    let slide_id = match @wire_common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @wire_common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cache = slot.editor.read_cached_series(
      session,
      @base.NodeId::new(slide_id),
      shape_id,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(cache_json(cache))
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_EDIT_CHART_CELL_NUMBER {
    let slide_id = match @wire_common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @wire_common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match @wire_common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let coord = match @wire_common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let value = match @wire_common.require_double(obj, "value") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let permissions = match
      @wire_common.effective_perms(slot.permissions, obj) {
      Ok(p) => p
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let budget = match @wire_common.opt_budget(obj, "budget") {
      Ok(Some(b)) => Some(b)
      Ok(None) => slot.budget
      Err(msg) => return @wire_common.err_json(ResourceLimit, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      slot.editor.edit_chart_cell_number(
        session,
        @base.NodeId::new(slide_id),
        shape_id,
        sheet_name~,
        coord~,
        value~,
        permissions~,
        budget?,
        cancel~,
      ) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(ver.value()),
        "embeddedWorkbookOpens": @wire_common.i32_json(
          slot.editor.embedded_workbook_opens(),
        ),
        "isDirty": Json::boolean(session.is_dirty()),
      }),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_EDIT_CHART_CELL_STRING {
    let slide_id = match @wire_common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @wire_common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match @wire_common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let coord = match @wire_common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let value = match @wire_common.require_string(obj, "value") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let permissions = match
      @wire_common.effective_perms(slot.permissions, obj) {
      Ok(p) => p
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let budget = match @wire_common.opt_budget(obj, "budget") {
      Ok(Some(b)) => Some(b)
      Ok(None) => slot.budget
      Err(msg) => return @wire_common.err_json(ResourceLimit, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      slot.editor.edit_chart_cell_string(
        session,
        @base.NodeId::new(slide_id),
        shape_id,
        sheet_name~,
        coord~,
        value~,
        permissions~,
        budget?,
        cancel~,
      ) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(ver.value()),
        "embeddedWorkbookOpens": @wire_common.i32_json(
          slot.editor.embedded_workbook_opens(),
        ),
        "isDirty": Json::boolean(session.is_dirty()),
      }),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_EDIT_CHART_CELL_FORMULA {
    let slide_id = match @wire_common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @wire_common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match @wire_common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let coord = match @wire_common.require_string(obj, "coord") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let expr = match @wire_common.require_string(obj, "formula") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let permissions = match
      @wire_common.effective_perms(slot.permissions, obj) {
      Ok(p) => p
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let budget = match @wire_common.opt_budget(obj, "budget") {
      Ok(Some(b)) => Some(b)
      Ok(None) => slot.budget
      Err(msg) => return @wire_common.err_json(ResourceLimit, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      slot.editor.edit_chart_cell_formula(
        session,
        @base.NodeId::new(slide_id),
        shape_id,
        sheet_name~,
        coord~,
        expr~,
        permissions~,
        budget?,
        cancel~,
      ) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(ver.value()),
        "embeddedWorkbookOpens": @wire_common.i32_json(
          slot.editor.embedded_workbook_opens(),
        ),
        "isDirty": Json::boolean(session.is_dirty()),
      }),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_UNDO {
    let changed = session.undo() catch {
      err => return @wire_common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @wire_common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_REDO {
    let changed = session.redo() catch {
      err => return @wire_common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @wire_common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_SAVE {
    let expected = match @wire_common.opt_uint64(obj, "expectedSourceVersion") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (target, track_receipt, target_kind) = match
      @wire_common.parse_save_request_options(
        obj,
        "wasm-output",
        session.primary_target_id(),
      ) {
      Ok(opts) => opts
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let req = session.begin_save(
      target~,
      current_source_version?=expected,
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    if track_receipt {
      slot.pending_meta[req.request_seq()] = @wire_common.PendingSaveMeta::from_request(
        req,
      )
    } else {
      ignore(
        session.confirm_save(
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
          err => return @wire_common.core_error_json(err)
        },
      )
    }
    let bytes = req.output_bytes()
    let output_slot = slot.outputs.push(bytes)
    return @wire_common.build_save_response_json(
      req,
      output_slot,
      bytes.length(),
      target_kind,
      session.is_dirty(),
      session.last_confirmed_version(),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_CONFIRM_SAVE {
    let seq = match @wire_common.require_receipt_seq(obj) {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let receipt = match
      @wire_common.build_save_receipt(
        obj,
        seq,
        slot.pending_meta.get(seq),
        "wasm-output",
        session.primary_target_id(),
        session.doc_id(),
        session.source_id(),
      ) {
      Ok(r) => r
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let ack = session.confirm_save(receipt) catch {
      err => return @wire_common.core_error_json(err)
    }
    if !(ack is Ignored(..)) || session.pending_save_count() == 0 {
      slot.pending_meta.remove(seq)
    }
    return @wire_common.ack_result_json(
      ack,
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_CANCEL_SAVE {
    let seq = match @wire_common.require_receipt_seq(obj) {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancelled = session.abort_save(seq)
    slot.pending_meta.remove(seq)
    return @wire_common.cancel_save_json(
      cancelled,
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
    )
  }
  if cmd == @wire_common.CMD_EMBEDDED_PPTX_SAVE_STATUS {
    let ver = session.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.save_status_json(
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
      ver,
    )
  }
  @wire_common.err_json(InvalidTarget, "unknown embedded-pptx command: \{cmd}")
}

///|
#export_name("embedded_pptx_call")
pub fn embedded_pptx_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown embedded-pptx handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  dispatch_embedded_pptx(slot, cmd, obj, inputs)
}
