///|
/// Isolated on-demand XLSX WOSC projection WasmGC foreign library.
/// Supports in-place cell edits, undo/redo, and coordinate-to-cell hit testing.

///|
priv struct ViewXlsxSlot {
  mut container : @spxlsx.XlsxContainer?
  mut editor : @sp_edit.WorkbookSession?
  mut projector : @vxlsx.XlsxWindowProjector?
  mut font_env : @fonts.LayoutFontEnv?
  mut source_version : UInt64
  outputs : @wire_common.OutputStore
}

///|
let sessions : Map[Int32, ViewXlsxSlot] = Map([])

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
#export_name("view_xlsx_new")
pub fn view_xlsx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    container: None,
    editor: None,
    projector: None,
    font_env: None,
    source_version: 1UL,
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : ViewXlsxSlot) -> Unit {
  if slot.projector is Some(p) {
    p.reset()
  }
  if slot.editor is Some(e) {
    e.close()
  }
  slot.container = None
  slot.editor = None
  slot.projector = None
  slot.font_env = None
  slot.outputs.clear()
}

///|
#export_name("view_xlsx_close")
pub fn view_xlsx_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn ensure_sheet_loaded(
  container : @spxlsx.XlsxContainer,
  editor : @sp_edit.WorkbookSession,
  sheet_name : String,
) -> @sp_store.SheetState raise @base.CoreError {
  let wb = editor.state()
  guard wb.find_sheet(sheet_name) is Some((sheet_idx, sheet)) else {
    raise @base.InvalidTarget(reason="sheet not found: \{sheet_name}")
  }
  if sheet.is_loaded() {
    return sheet
  }
  let (loaded_sheet, sst) = container.load_sheet(sheet)
  if sst is Some(entries) {
    editor.hydrate_loaded_shared_strings(entries)
  }
  editor.hydrate_loaded_sheet(sheet_idx, loaded_sheet)
  loaded_sheet
}

///|
fn effective_doc_version(
  slot : ViewXlsxSlot,
  editor : @sp_edit.WorkbookSession,
) -> UInt64 raise @base.CoreError {
  slot.source_version + editor.content_revision().value()
}

///|
fn mutation_response(
  slot : ViewXlsxSlot,
  editor : @sp_edit.WorkbookSession,
) -> String {
  let ver = editor.version_id() catch {
    err => return @wire_common.core_error_json(err)
  }
  let doc_ver = effective_doc_version(slot, editor) catch {
    err => return @wire_common.core_error_json(err)
  }
  @wire_common.ok_json(
    Json::object({
      "versionId": @wire_common.u64_json(ver.value()),
      "docVersion": @wire_common.u64_json(doc_ver),
      "canUndo": Json::boolean(editor.can_undo()),
      "canRedo": Json::boolean(editor.can_redo()),
    }),
  )
}

///|
fn resolve_sheet_name(
  editor : @sp_edit.WorkbookSession,
  obj : Map[String, Json],
) -> Result[String, String] {
  match @wire_common.opt_string(obj, "sheetName") {
    Err(msg) => Err(msg)
    Ok(Some(name)) => Ok(name)
    Ok(None) => {
      let wb = editor.state() catch {
        err => return Err(@wire_common.core_error_message(err))
      }
      match wb.sheet_names().get(0) {
        Some(first) => Ok(first)
        None => Err("workbook has no sheets")
      }
    }
  }
}

///|
fn dispatch_view_xlsx(
  slot : ViewXlsxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_XLSX_OPEN {
    let bytes = match @wire_common.opt_input_bytes(inputs, obj, "bytesSlot") {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let doc_id = match @wire_common.opt_uint64(obj, "docId") {
      Ok(Some(v)) => v
      Ok(None) => 1UL
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let source_version = match @wire_common.opt_uint64(obj, "sourceVersion") {
      Ok(Some(v)) => v
      Ok(None) => 1UL
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let font_env = match @vcommon.parse_font_env(obj, inputs) {
      Ok(env) => env
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let container = @spxlsx.XlsxContainer::open_bytes(
      bytes,
      source_version~,
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let workbook = container.initial_state()
    let editor = @sp_edit.WorkbookSession::new(
      doc_id=@base.DocumentId::new(doc_id),
      origin_digest=container.origin_digest(),
      initial_state=workbook,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    clear_slot(slot)
    slot.container = Some(container)
    slot.editor = Some(editor)
    slot.projector = Some(@vxlsx.XlsxWindowProjector::new())
    slot.font_env = Some(font_env)
    slot.source_version = source_version
    let names : Array[Json] = []
    for n in workbook.sheet_names() {
      names.push(Json::string(n))
    }
    return @wire_common.ok_json(
      Json::object({
        "docVersion": @wire_common.u64_json(source_version),
        "sheetNames": Json::array(names),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_RESET {
    if slot.projector is Some(p) {
      p.reset()
    }
    slot.outputs.clear()
    return @wire_common.ok_empty_json()
  }
  guard slot.container is Some(container) &&
    slot.editor is Some(editor) &&
    slot.projector is Some(projector) &&
    slot.font_env is Some(font_env) else {
    return @wire_common.err_json(ClosedSession, "view-xlsx session is closed")
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_PROJECT {
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let overlays = match @vcommon.parse_overlays(obj) {
      Ok(ov) => ov
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match resolve_sheet_name(editor, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let loaded = ensure_sheet_loaded(container, editor, sheet_name) catch {
      err => return @wire_common.core_error_json(err)
    }
    let doc_ver = effective_doc_version(slot, editor) catch {
      err => return @wire_common.core_error_json(err)
    }
    let view = @sp_formula.EffectiveSheetView::from_sheet(
      loaded,
      calc=None,
      content_version=doc_ver,
      calc_version=doc_ver,
    )
    let frame = match
      projector.project_effective_window(view, viewport, font_env, overlays~) {
      Ok(f) => f
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let (out_slot, byte_len) = match
      @vcommon.encode_scene_output(slot.outputs, frame) {
      Ok(pair) => pair
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    return @wire_common.ok_json(
      Json::object({
        "outputSlot": @wire_common.i32_json(out_slot),
        "byteLength": @wire_common.i32_json(byte_len),
        "generation": @wire_common.u64_json(frame.target_generation()),
        "docVersion": @wire_common.u64_json(frame.doc_version()),
        "isDelta": Json::boolean(frame is Delta(..)),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_SET_CELL_NUMBER {
    let sheet_name = match resolve_sheet_name(editor, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let coord_str = match @wire_common.require_string(obj, "coord") {
      Ok(s) => s
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let value = match @wire_common.require_double(obj, "value") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      ensure_sheet_loaded(container, editor, sheet_name) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let coord = @sp_store.CellCoord::parse_a1(coord_str) catch {
      err => return @wire_common.core_error_json(err)
    }
    ignore(
      editor.set_cell_number(sheet_name, coord, value, cancel~) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    return mutation_response(slot, editor)
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_SET_CELL_STRING {
    let sheet_name = match resolve_sheet_name(editor, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let coord_str = match @wire_common.require_string(obj, "coord") {
      Ok(s) => s
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let value = match @wire_common.require_string(obj, "value") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      ensure_sheet_loaded(container, editor, sheet_name) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let coord = @sp_store.CellCoord::parse_a1(coord_str) catch {
      err => return @wire_common.core_error_json(err)
    }
    ignore(
      editor.set_cell_string(sheet_name, coord, value, cancel~) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    return mutation_response(slot, editor)
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_SET_CELL_FORMULA {
    let sheet_name = match resolve_sheet_name(editor, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let coord_str = match @wire_common.require_string(obj, "coord") {
      Ok(s) => s
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let formula = match @wire_common.require_string(obj, "formula") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      ensure_sheet_loaded(container, editor, sheet_name) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let coord = @sp_store.CellCoord::parse_a1(coord_str) catch {
      err => return @wire_common.core_error_json(err)
    }
    ignore(
      editor.set_cell_formula(sheet_name, coord, formula, cancel~) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    return mutation_response(slot, editor)
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_UNDO {
    let moved = editor.undo() catch {
      err => return @wire_common.core_error_json(err)
    }
    let ver = editor.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    let doc_ver = effective_doc_version(slot, editor) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(moved is Some(_)),
        "versionId": @wire_common.u64_json(ver.value()),
        "docVersion": @wire_common.u64_json(doc_ver),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_REDO {
    let moved = editor.redo() catch {
      err => return @wire_common.core_error_json(err)
    }
    let ver = editor.version_id() catch {
      err => return @wire_common.core_error_json(err)
    }
    let doc_ver = effective_doc_version(slot, editor) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(moved is Some(_)),
        "versionId": @wire_common.u64_json(ver.value()),
        "docVersion": @wire_common.u64_json(doc_ver),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_HIT_TEST {
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match resolve_sheet_name(editor, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let spec = projector.spec
    let raw_row = (doc_y / spec.default_row_height).to_int()
    let raw_col = (doc_x / spec.default_col_width).to_int()
    if raw_row < 0 ||
      raw_row >= spec.max_rows ||
      raw_col < 0 ||
      raw_col >= spec.max_cols {
      return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
    }
    let coord = @sp_store.CellCoord::new(row=raw_row + 1, col=raw_col + 1) catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "hit": Json::boolean(true),
        "sheetName": Json::string(sheet_name),
        "row": @wire_common.i32_json(raw_row + 1),
        "col": @wire_common.i32_json(raw_col + 1),
        "coord": Json::string(coord.to_a1()),
        "x": Json::number(raw_col.to_double() * spec.default_col_width),
        "y": Json::number(raw_row.to_double() * spec.default_row_height),
        "width": Json::number(spec.default_col_width),
        "height": Json::number(spec.default_row_height),
      }),
    )
  }
  @wire_common.err_json(InvalidTarget, "unknown view-xlsx command: \{cmd}")
}

///|
#export_name("view_xlsx_call")
pub fn view_xlsx_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown view-xlsx handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  dispatch_view_xlsx(slot, cmd, obj, inputs)
}
