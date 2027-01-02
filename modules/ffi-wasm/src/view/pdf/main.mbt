///|
/// Isolated on-demand PDF WOSC projection WasmGC foreign library.
/// Zero OOXML, Office, document, spreadsheet, or presentation imports.
/// Delegates ALL PDF authority (open, permissions, limits, budget, cancel,
/// rotation, annotations, AcroForm, redaction, undo/redo, save, close) to
/// `wasmoffice/sdk/wire/pdf`, while owning only `PdfPageProjector`, page hit
/// testing, and rotated page viewport selection geometry.

///|
priv struct ViewPdfSlot {
  wire : @wire_pdf.PdfSlot
  mut projector : @vpdf.PdfPageProjector?
  mut font_env : @fonts.LayoutFontEnv?
  mut last_source_version : UInt64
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
    Some(s) => s.wire.take_output(slot)
    None => Bytes::make(0, b'\x00')
  }
}

///|
#export_name("abi_clear_outputs")
pub fn abi_clear_outputs(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(s) => s.wire.clear_outputs()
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
    wire: @wire_pdf.PdfSlot::new(copy_target_id="view-pdf-output"),
    projector: None,
    font_env: None,
    last_source_version: 0UL,
  }
  id
}

///|
fn reset_view_state(slot : ViewPdfSlot) -> Unit {
  if slot.projector is Some(p) {
    p.close()
  }
  slot.projector = None
  slot.font_env = None
  slot.last_source_version = 0UL
}

///|
#export_name("view_pdf_close")
pub fn view_pdf_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      reset_view_state(slot)
      slot.wire.close()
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
fn sync_projector_for_source_version(
  slot : ViewPdfSlot,
  session : @sdk_pdf.PdfSdkSession,
) -> @vpdf.PdfPageProjector {
  let src_ver = session.source_version().value()
  if slot.last_source_version != src_ver {
    if slot.projector is Some(prev) {
      prev.close()
    }
    let fresh = @vpdf.PdfPageProjector::new()
    slot.projector = Some(fresh)
    slot.last_source_version = src_ver
    return fresh
  }
  match slot.projector {
    Some(p) => p
    None => {
      let fresh = @vpdf.PdfPageProjector::new()
      slot.projector = Some(fresh)
      fresh
    }
  }
}

///|
fn handle_view_pdf_selection_geometry(
  session : @sdk_pdf.PdfSdkSession,
  obj : Map[String, Json],
) -> String {
  let page_index = match @wire_common.opt_int32(obj, "pageIndex") {
    Ok(Some(i)) => i
    Ok(None) => 0
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let viewport = match @vcommon.parse_opt_viewport(obj) {
    Ok(vp) => vp
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let (start_utf16, end_utf16) = match @vcommon.parse_opt_selection_range(obj) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let page_opt = session.page_at(page_index) catch {
    err => return pdf_error_json(err)
  }
  guard page_opt is Some(meta) else {
    return @wire_common.err_json(
      InvalidTarget,
      "page index out of bounds: \{page_index}",
    )
  }
  let box_rect = match meta.crop_box {
    Some(r) => r
    None => meta.media_box
  }
  let (page_w, page_h, _) = @vpdf.page_viewport_transform(
    box_rect,
    meta.effective_rotate,
  )
  let page_rect : @scene.Rect = { x: 0.0, y: 0.0, w: page_w, h: page_h, }
  let caret_rect : @scene.Rect = {
    x: 0.0,
    y: 0.0,
    w: 2.0,
    h: 20.0.min(page_h).max(1.0),
  }
  let mapped_page = @vcommon.map_rect_opt(page_rect, viewport)
  let mapped_caret = @vcommon.map_rect_opt(caret_rect, viewport)
  let hl_json : Array[Json] = if start_utf16 != end_utf16 {
    [@vcommon.rect_to_json(mapped_page)]
  } else {
    []
  }
  @wire_common.ok_json(
    Json::object({
      "pageIndex": @wire_common.i32_json(page_index),
      "pageId": @wire_common.u64_json(meta.page_id.value()),
      "rotation": @wire_common.i32_json(meta.effective_rotate),
      "pageWidth": Json::number(page_w),
      "pageHeight": Json::number(page_h),
      "pageRect": @vcommon.rect_to_json(mapped_page),
      "caretRect": @vcommon.rect_to_json(mapped_caret),
      "highlightRects": Json::array(hl_json),
    }),
  )
}

///|
fn dispatch_view_pdf(
  slot : ViewPdfSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_PDF_OPEN {
    let font_env = match @vcommon.parse_font_env(obj, inputs) {
      Ok(env) => env
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let res = slot.wire.dispatch(cmd, obj, inputs, cancels)
    if !@wire_common.response_is_ok(res) {
      return res
    }
    reset_view_state(slot)
    slot.projector = Some(@vpdf.PdfPageProjector::new())
    slot.font_env = Some(font_env)
    if slot.wire.session() is Some(session) {
      slot.last_source_version = session.source_version().value()
    }
    return res
  }
  if cmd == @wire_common.CMD_VIEW_PDF_CLOSE {
    reset_view_state(slot)
    return slot.wire.dispatch(cmd, obj, inputs, cancels)
  }
  if cmd == @wire_common.CMD_VIEW_PDF_RESET {
    if slot.projector is Some(p) {
      p.close()
    }
    slot.projector = Some(@vpdf.PdfPageProjector::new())
    slot.wire.clear_outputs()
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_PDF_PROJECT {
    guard slot.wire.session() is Some(session) &&
      slot.font_env is Some(font_env) else {
      return @wire_common.err_json(ClosedSession, "view-pdf session is closed")
    }
    let page_index = match @wire_common.opt_int32(obj, "pageIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let projector = sync_projector_for_source_version(slot, session)
    let container = session.container() catch {
      err => return pdf_error_json(err)
    }
    let snap = session.state_snapshot() catch {
      err => return pdf_error_json(err)
    }
    let doc_ver = session.source_version().value() +
      snap.content_revision().value()
    let preview = match
      projector.project_page(
        container,
        snap.state(),
        page_index,
        font_env,
        doc_version=doc_ver,
        state_identity=snap.state_identity(),
        viewport~,
      ) {
      Ok(r) => r
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let bytes = match @vcommon.encode_scene_frame_bytes(preview.scene_delta) {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let out_slot = slot.wire.push_output(bytes)
    let images_json : Array[Json] = []
    for img in preview.images {
      let img_slot = slot.wire.push_output(img.rgba)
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
        "byteLength": @wire_common.i32_json(bytes.length()),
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
  if cmd == @wire_common.CMD_VIEW_PDF_HIT_TEST {
    guard slot.wire.session() is Some(session) else {
      return @wire_common.err_json(ClosedSession, "view-pdf session is closed")
    }
    let page_index = match @wire_common.opt_int32(obj, "pageIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let page_opt = session.page_at(page_index) catch {
      err => return pdf_error_json(err)
    }
    guard page_opt is Some(meta) else {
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
  if cmd == @wire_common.CMD_VIEW_PDF_SELECTION_GEOMETRY {
    guard slot.wire.session() is Some(session) else {
      return @wire_common.err_json(ClosedSession, "view-pdf session is closed")
    }
    return handle_view_pdf_selection_geometry(session, obj)
  }
  let res = slot.wire.dispatch(cmd, obj, inputs, cancels)
  if slot.wire.session() is Some(session) {
    let src_ver = session.source_version().value()
    if src_ver != slot.last_source_version {
      ignore(sync_projector_for_source_version(slot, session))
    }
  }
  res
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
