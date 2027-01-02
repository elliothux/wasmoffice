///|
/// Isolated on-demand PDF WOSC projection WasmGC foreign library.
/// Zero OOXML, Office, document, spreadsheet, or presentation imports.
/// Supports in-place page rotation edits, undo/redo, and page hit testing.

///|
priv struct ViewPdfSlot {
  mut container : @pdf_reader.PdfContainer?
  mut editor : @pdf_edit.PdfEditor?
  mut projector : @vpdf.PdfPageProjector?
  mut font_env : @fonts.LayoutFontEnv?
  outputs : @wire_common.OutputStore
}

///|
let sessions : Map[Int32, ViewPdfSlot] = Map([])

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
#export_name("view_pdf_new")
pub fn view_pdf_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    container: None,
    editor: None,
    projector: None,
    font_env: None,
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : ViewPdfSlot) -> Unit {
  if slot.projector is Some(p) {
    p.close()
  }
  if slot.container is Some(c) {
    c.clear_caches()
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
#export_name("view_pdf_close")
pub fn view_pdf_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn pdf_error_json(err : @pdf_model.PdfError) -> String {
  let code : @wire_common.ErrorCode = match err {
    @pdf_model.InvalidHeader(..)
    | @pdf_model.InvalidSyntax(..)
    | @pdf_model.InvalidXref(..)
    | @pdf_model.InvalidObject(..)
    | @pdf_model.RedactionResidueDetected(..) => Corruption
    @pdf_model.IoError(..) => IoError
    @pdf_model.UnsupportedFilter(..) | @pdf_model.UnsupportedConstruct(..) =>
      UnsupportedConstruct
    @pdf_model.PermissionDenied(..) => PermissionDenied
    @pdf_model.ClosedSession(..) => ClosedSession
    @pdf_model.InvalidTarget(..) => InvalidTarget
    @pdf_model.VersionMismatch(..) => VersionMismatch
    @pdf_model.StaleSnapshot(..) | @pdf_model.ReplayMismatch(..) =>
      StaleSnapshot
    @pdf_model.BudgetExceeded(..) => ResourceLimit
    @pdf_model.Cancelled(..) => Cancelled
  }
  @wire_common.err_json(code, err.message())
}

///|
fn effective_doc_version(
  state : @pdf_model.PdfState,
  editor : @pdf_edit.PdfEditor,
) -> UInt64 raise @pdf_model.PdfError {
  state.source_version().value() + editor.snapshot().content_revision().value()
}

///|
fn dispatch_view_pdf(
  slot : ViewPdfSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_PDF_OPEN {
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
    let container = @pdf_reader.PdfContainer::open_bytes(
      bytes,
      cancel~,
      source_version=@base.VersionId::new(source_version),
      doc_id~,
    ) catch {
      err => return pdf_error_json(err)
    }
    let state = container.to_initial_state() catch {
      err => return pdf_error_json(err)
    }
    let editor = @pdf_edit.PdfEditor::new(state, origin_digest="view-pdf") catch {
      err => return pdf_error_json(err)
    }
    clear_slot(slot)
    slot.container = Some(container)
    slot.editor = Some(editor)
    slot.projector = Some(@vpdf.PdfPageProjector::new())
    slot.font_env = Some(font_env)
    return @wire_common.ok_json(
      Json::object({
        "docVersion": @wire_common.u64_json(source_version),
        "pageCount": @wire_common.i32_json(state.page_count()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PDF_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_PDF_RESET {
    if slot.projector is Some(p) {
      p.close()
    }
    slot.projector = Some(@vpdf.PdfPageProjector::new())
    slot.outputs.clear()
    return @wire_common.ok_empty_json()
  }
  guard slot.container is Some(container) &&
    slot.editor is Some(editor) &&
    slot.projector is Some(projector) &&
    slot.font_env is Some(font_env) else {
    return @wire_common.err_json(ClosedSession, "view-pdf session is closed")
  }
  if cmd == @wire_common.CMD_VIEW_PDF_PROJECT {
    let page_index = match @wire_common.opt_int32(obj, "pageIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let state = editor.state() catch { err => return pdf_error_json(err) }
    let doc_ver = effective_doc_version(state, editor) catch {
      err => return pdf_error_json(err)
    }
    let snap = editor.snapshot() catch { err => return pdf_error_json(err) }
    let preview = match
      projector.project_page(
        container,
        state,
        page_index,
        font_env,
        doc_version=doc_ver,
        state_identity=snap.state_identity(),
        viewport~,
      ) {
      Ok(r) => r
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let (out_slot, byte_len) = match
      @vcommon.encode_scene_output(slot.outputs, preview.scene_delta) {
      Ok(pair) => pair
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let images_json : Array[Json] = []
    for img in preview.images {
      let img_slot = slot.outputs.push(img.rgba)
      images_json.push(
        Json::object({
          "imgId": @wire_common.u64_json(img.img_id),
          "imgVer": @wire_common.u64_json(img.img_ver),
          "width": @wire_common.i32_json(img.width),
          "height": @wire_common.i32_json(img.height),
          "outputSlot": @wire_common.i32_json(img_slot),
          "byteLength": @wire_common.i32_json(img.rgba.length()),
        }),
      )
    }
    return @wire_common.ok_json(
      Json::object({
        "outputSlot": @wire_common.i32_json(out_slot),
        "byteLength": @wire_common.i32_json(byte_len),
        "generation": @wire_common.u64_json(
          preview.scene_delta.target_generation(),
        ),
        "docVersion": @wire_common.u64_json(preview.scene_delta.doc_version()),
        "pageWidth": Json::number(preview.page_width),
        "pageHeight": Json::number(preview.page_height),
        "rotation": @wire_common.i32_json(preview.rotation),
        "images": Json::array(images_json),
        "isDelta": Json::boolean(preview.scene_delta is Delta(..)),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PDF_ROTATE_PAGE {
    let page_id = match @wire_common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let degrees = match @wire_common.require_int32(obj, "degrees") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let state = editor.rotate_page(@base.NodeId::new(page_id), degrees, cancel~) catch {
      err => return pdf_error_json(err)
    }
    let doc_ver = effective_doc_version(state, editor) catch {
      err => return pdf_error_json(err)
    }
    let snap = editor.snapshot() catch { err => return pdf_error_json(err) }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(doc_ver),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PDF_ROTATE_PAGE_BY {
    let page_id = match @wire_common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let delta = match @wire_common.require_int32(obj, "deltaDegrees") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let state = editor.rotate_page_by(
      @base.NodeId::new(page_id),
      delta,
      cancel~,
    ) catch {
      err => return pdf_error_json(err)
    }
    let doc_ver = effective_doc_version(state, editor) catch {
      err => return pdf_error_json(err)
    }
    let snap = editor.snapshot() catch { err => return pdf_error_json(err) }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(doc_ver),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PDF_UNDO {
    let moved = editor.undo() catch { err => return pdf_error_json(err) }
    let state = editor.state() catch { err => return pdf_error_json(err) }
    let doc_ver = effective_doc_version(state, editor) catch {
      err => return pdf_error_json(err)
    }
    let snap = editor.snapshot() catch { err => return pdf_error_json(err) }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(moved is Some(_)),
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(doc_ver),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PDF_REDO {
    let moved = editor.redo() catch { err => return pdf_error_json(err) }
    let state = editor.state() catch { err => return pdf_error_json(err) }
    let doc_ver = effective_doc_version(state, editor) catch {
      err => return pdf_error_json(err)
    }
    let snap = editor.snapshot() catch { err => return pdf_error_json(err) }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(moved is Some(_)),
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(doc_ver),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PDF_HIT_TEST {
    let page_index = match @wire_common.opt_int32(obj, "pageIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let state = editor.state() catch { err => return pdf_error_json(err) }
    guard state.page_at(page_index) is Some(meta) else {
      return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
    }
    let box_rect = match meta.crop_box {
      Some(r) => r
      None => meta.media_box
    }
    let (page_w, page_h, _) = @vpdf.page_viewport_transform(
      box_rect,
      meta.effective_rotate,
    )
    let inside = doc_x >= 0.0 &&
      doc_x <= page_w &&
      doc_y >= 0.0 &&
      doc_y <= page_h
    return @wire_common.ok_json(
      Json::object({
        "hit": Json::boolean(inside),
        "pageIndex": @wire_common.i32_json(page_index),
        "pageId": @wire_common.u64_json(meta.page_id.value()),
        "pageWidth": Json::number(page_w),
        "pageHeight": Json::number(page_h),
        "rotation": @wire_common.i32_json(meta.effective_rotate),
      }),
    )
  }
  @wire_common.err_json(InvalidTarget, "unknown view-pdf command: \{cmd}")
}

///|
#export_name("view_pdf_call")
pub fn view_pdf_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown view-pdf handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  dispatch_view_pdf(slot, cmd, obj, inputs)
}
