///|
/// Isolated on-demand PPTX WOSC projection WasmGC foreign library.
/// Strictly zero spreadsheet imports. Delegates ALL presentation authority
/// (open, permissions, budget, cancel, edits, undo/redo, save, close) to
/// `wasmoffice/sdk/wire/pptx`, while owning only `PptxSlideProjector`,
/// shape hit testing, and shaped-text selection geometry.

///|
const EMU_PER_PT : Double = 12700.0

///|
priv struct ViewPptxSlot {
  wire : @wire_pptx.PptxSlot
  mut projector : @vpptx.PptxSlideProjector?
  mut font_env : @fonts.LayoutFontEnv?
}

///|
let sessions : Map[Int32, ViewPptxSlot] = Map([])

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
#export_name("view_pptx_new")
pub fn view_pptx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    wire: @wire_pptx.PptxSlot::new(copy_target_id="view-pptx-output"),
    projector: None,
    font_env: None,
  }
  id
}

///|
fn reset_view_state(slot : ViewPptxSlot) -> Unit {
  if slot.projector is Some(p) {
    p.reset()
  }
  slot.projector = None
  slot.font_env = None
}

///|
#export_name("view_pptx_close")
pub fn view_pptx_close(handle : Int32) -> Unit {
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
fn shape_bounds_rect(bounds : @pmodel.ShapeBoundsEmu) -> @scene.Rect {
  {
    x: bounds.x.to_double() / EMU_PER_PT,
    y: bounds.y.to_double() / EMU_PER_PT,
    w: bounds.cx.to_double() / EMU_PER_PT,
    h: bounds.cy.to_double() / EMU_PER_PT,
  }
}

///|
fn handle_view_pptx_selection_geometry(
  session : @sdk_pptx.PptxSession,
  projector : @vpptx.PptxSlideProjector,
  font_env : @fonts.LayoutFontEnv,
  obj : Map[String, Json],
) -> String {
  let slide_index = match @wire_common.opt_int32(obj, "slideIndex") {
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
  let para_index = match @wire_common.opt_int32(obj, "paragraphIndex") {
    Ok(Some(i)) if i >= 0 => i
    Ok(None) => 0
    Ok(_) =>
      return @wire_common.err_json(
        InvalidTarget,
        "paragraphIndex must be non-negative",
      )
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let shapes = session.slide_shapes(slide_index) catch {
    err => return @wire_common.core_error_json(err)
  }
  let slide_id = session.slide_id_at(slide_index) catch {
    err => return @wire_common.core_error_json(err)
  }
  guard !shapes.is_empty() else {
    return @wire_common.err_json(InvalidTarget, "slide has no shapes")
  }
  let wanted_shape_id = match @wire_common.opt_uint32(obj, "shapeId") {
    Ok(v) => v
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let mut selected_shape = shapes[0]
  if wanted_shape_id is Some(sid) {
    let mut found = false
    for sh in shapes {
      if sh.shape_id == sid {
        selected_shape = sh
        found = true
        break
      }
    }
    if !found {
      return @wire_common.err_json(
        InvalidTarget,
        "shape \{sid} not found on slide \{slide_index}",
      )
    }
  }
  let shape_rect = shape_bounds_rect(selected_shape.bounds_emu)
  let spec = projector.spec
  let padding = spec.shape_padding_pt
  let style = match selected_shape.kind {
    @pmodel.Picture(..) => spec.label_style
    _ => spec.text_style
  }
  let origin_x = shape_rect.x + padding
  let origin_y = shape_rect.y + padding
  let max_w = (shape_rect.w - padding * 2.0).max(12.0)
  let empty_line_h = (style.font_size_pt * style.line_height_mult).max(1.0)
  let mut cur_y = origin_y
  let target_lines : Array[@vcommon.PositionedShapedLine] = []
  let mut fallback_y = origin_y
  let clamped_pidx = if selected_shape.paragraphs.is_empty() {
    0
  } else {
    para_index.min(selected_shape.paragraphs.length() - 1)
  }
  for pidx in 0..<selected_shape.paragraphs.length() {
    let text = selected_shape.paragraphs[pidx]
    if pidx == clamped_pidx {
      fallback_y = cur_y
    }
    if text.is_empty() {
      cur_y += empty_line_h
      continue
    }
    let shaped = @text.shape_and_break_paragraph(text, style, max_w, font_env) catch {
      err => return @wire_common.core_error_json(err)
    }
    for line in shaped.lines {
      if pidx == clamped_pidx {
        target_lines.push({ x: origin_x, y: cur_y, height: line.height, line, })
      }
      cur_y += line.height
    }
  }
  let (raw_caret, raw_highlights) = @vcommon.compute_text_selection_geometry(
    target_lines, start_utf16, end_utf16, origin_x, fallback_y, empty_line_h,
  )
  let mapped_shape = @vcommon.map_rect_opt(shape_rect, viewport)
  let mapped_caret = @vcommon.map_rect_opt(raw_caret, viewport)
  let hl_json : Array[Json] = []
  for r in raw_highlights {
    hl_json.push(@vcommon.rect_to_json(@vcommon.map_rect_opt(r, viewport)))
  }
  let sid_json = match slide_id {
    Some(id) => @wire_common.u64_json(id.value())
    None => Json::null()
  }
  @wire_common.ok_json(
    Json::object({
      "slideIndex": @wire_common.i32_json(slide_index),
      "slideId": sid_json,
      "shapeId": @wire_common.u32_json(selected_shape.shape_id),
      "paragraphIndex": @wire_common.i32_json(clamped_pidx),
      "shapeRect": @vcommon.rect_to_json(mapped_shape),
      "caretRect": @vcommon.rect_to_json(mapped_caret),
      "highlightRects": Json::array(hl_json),
    }),
  )
}

///|
fn dispatch_view_pptx(
  slot : ViewPptxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_PPTX_OPEN {
    let font_env = match @vcommon.parse_font_env(obj, inputs) {
      Ok(env) => env
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let res = slot.wire.dispatch(cmd, obj, inputs, cancels)
    if !@wire_common.response_is_ok(res) {
      return res
    }
    reset_view_state(slot)
    slot.projector = Some(@vpptx.PptxSlideProjector::new())
    slot.font_env = Some(font_env)
    return res
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_CLOSE {
    reset_view_state(slot)
    return slot.wire.dispatch(cmd, obj, inputs, cancels)
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_RESET {
    if slot.projector is Some(p) {
      p.reset()
    }
    slot.wire.clear_outputs()
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_PROJECT {
    guard slot.wire.session() is Some(session) &&
      slot.projector is Some(projector) &&
      slot.font_env is Some(font_env) else {
      return @wire_common.err_json(ClosedSession, "view-pptx session is closed")
    }
    let slide_index = match @wire_common.opt_int32(obj, "slideIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let overlays = match @vcommon.parse_overlays(obj) {
      Ok(ov) => ov
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ignore(
      session.slide_shapes(slide_index) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let snap = session.state_snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    let frame = match
      projector.project_slide_window(
        snap.state(),
        slide_index,
        font_env,
        viewport,
        doc_id=session.doc_id().value(),
        doc_version=snap.content_revision().value(),
        overlays~,
      ) {
      Ok(f) => f
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let bytes = match @vcommon.encode_scene_frame_bytes(frame) {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let out_slot = slot.wire.push_output(bytes)
    return @wire_common.ok_json(
      Json::object({
        "outputSlot": @wire_common.i32_json(out_slot),
        "byteLength": @wire_common.i32_json(bytes.length()),
        "generation": @wire_common.u64_json(frame.target_generation()),
        "docVersion": @wire_common.u64_json(frame.doc_version()),
        "isDelta": Json::boolean(frame is Delta(..)),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_HIT_TEST {
    guard slot.wire.session() is Some(session) else {
      return @wire_common.err_json(ClosedSession, "view-pptx session is closed")
    }
    let slide_index = match @wire_common.opt_int32(obj, "slideIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let shapes = session.slide_shapes(slide_index) catch {
      err => return @wire_common.core_error_json(err)
    }
    let slide_id = session.slide_id_at(slide_index) catch {
      err => return @wire_common.core_error_json(err)
    }
    guard slide_id is Some(sid) else {
      return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
    }
    let mut i = shapes.length() - 1
    while i >= 0 {
      let sh = shapes[i]
      let r = shape_bounds_rect(sh.bounds_emu)
      if doc_x >= r.x &&
        doc_x <= r.x + r.w &&
        doc_y >= r.y &&
        doc_y <= r.y + r.h {
        return @wire_common.ok_json(
          Json::object({
            "hit": Json::boolean(true),
            "slideIndex": @wire_common.i32_json(slide_index),
            "slideId": @wire_common.u64_json(sid.value()),
            "shapeId": @wire_common.u32_json(sh.shape_id),
            "x": Json::number(r.x),
            "y": Json::number(r.y),
            "width": Json::number(r.w),
            "height": Json::number(r.h),
          }),
        )
      }
      i -= 1
    }
    return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_SELECTION_GEOMETRY {
    guard slot.wire.session() is Some(session) &&
      slot.projector is Some(projector) &&
      slot.font_env is Some(font_env) else {
      return @wire_common.err_json(ClosedSession, "view-pptx session is closed")
    }
    return handle_view_pptx_selection_geometry(
      session, projector, font_env, obj,
    )
  }
  slot.wire.dispatch(cmd, obj, inputs, cancels)
}

///|
#export_name("view_pptx_call")
pub fn view_pptx_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown view-pptx handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  dispatch_view_pptx(slot, cmd, obj, inputs)
}
