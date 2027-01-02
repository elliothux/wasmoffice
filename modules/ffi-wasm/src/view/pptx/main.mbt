///|
/// Isolated on-demand PPTX WOSC projection WasmGC foreign library.
/// Supports in-place shape text edits, undo/redo, and shape hit testing.

///|
const EMU_PER_PT : Double = 12700.0

///|
priv struct ViewPptxSlot {
  mut container : @pptx_codec.PptxContainer?
  mut editor : @pedit.PresentationSession?
  mut projector : @vpptx.PptxSlideProjector?
  mut font_env : @fonts.LayoutFontEnv?
  mut doc_id : UInt64
  outputs : @wire_common.OutputStore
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
#export_name("view_pptx_new")
pub fn view_pptx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    container: None,
    editor: None,
    projector: None,
    font_env: None,
    doc_id: 1UL,
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : ViewPptxSlot) -> Unit {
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
#export_name("view_pptx_close")
pub fn view_pptx_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn ensure_slide_loaded(
  container : @pptx_codec.PptxContainer,
  editor : @pedit.PresentationSession,
  slide_index : Int32,
) -> Unit raise @base.CoreError {
  let state0 = editor.state()
  guard state0.slide_at(slide_index) is Some(slide_slot) else {
    raise @base.InvalidTarget(
      reason="slide index out of bounds: \{slide_index}",
    )
  }
  if slide_slot.loaded is None {
    let (data, layout_part) = container.load_slide(state0, slide_index)
    editor.hydrate_slide(slide_slot.slide_id, data, layout_part~)
  }
}

///|
fn dispatch_view_pptx(
  slot : ViewPptxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_PPTX_OPEN {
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
    let (container, editor) = @pptx_codec.PptxContainer::open_bytes(
      bytes,
      source_version~,
      doc_id=@base.DocumentId::new(doc_id),
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    clear_slot(slot)
    slot.container = Some(container)
    slot.editor = Some(editor)
    slot.projector = Some(@vpptx.PptxSlideProjector::new())
    slot.font_env = Some(font_env)
    slot.doc_id = doc_id
    let init_state = editor.state() catch {
      err => return @wire_common.core_error_json(err)
    }
    let ids_json : Array[Json] = []
    for sid in init_state.slide_ids() {
      ids_json.push(@wire_common.u64_json(sid.value()))
    }
    return @wire_common.ok_json(
      Json::object({
        "docVersion": @wire_common.u64_json(init_state.content_rev().value()),
        "slideCount": @wire_common.i32_json(init_state.slide_count()),
        "slideIds": Json::array(ids_json),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_RESET {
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
    return @wire_common.err_json(ClosedSession, "view-pptx session is closed")
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_PROJECT {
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
    ensure_slide_loaded(container, editor, slide_index) catch {
      err => return @wire_common.core_error_json(err)
    }
    let state = editor.state() catch {
      err => return @wire_common.core_error_json(err)
    }
    let doc_version = state.content_rev().value()
    let frame = match
      projector.project_slide_window(
        state,
        slide_index,
        font_env,
        viewport,
        doc_id=slot.doc_id,
        doc_version~,
        overlays~,
      ) {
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
  if cmd == @wire_common.CMD_VIEW_PPTX_SET_SHAPE_TEXT {
    let slide_id_raw = match @wire_common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @wire_common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let paragraphs = match
      @wire_common.require_string_array(obj, "paragraphs") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let slide_id = @base.NodeId::new(slide_id_raw)
    let state0 = editor.state() catch {
      err => return @wire_common.core_error_json(err)
    }
    if state0.locate_slide(slide_id) is Some(idx) {
      ensure_slide_loaded(container, editor, idx) catch {
        err => return @wire_common.core_error_json(err)
      }
    }
    ignore(
      editor.set_shape_text(
        slide_id,
        shape_id,
        ReadOnlyArray::from_array(paragraphs),
        cancel~,
      ) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(snap.content_revision().value()),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_UNDO {
    let moved = editor.undo() catch {
      err => return @wire_common.core_error_json(err)
    }
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(moved is Some(_)),
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(snap.content_revision().value()),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_REDO {
    let moved = editor.redo() catch {
      err => return @wire_common.core_error_json(err)
    }
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(moved is Some(_)),
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(snap.content_revision().value()),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_PPTX_HIT_TEST {
    let slide_index = match @wire_common.opt_int32(obj, "slideIndex") {
      Ok(Some(i)) => i
      Ok(None) => 0
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    ensure_slide_loaded(container, editor, slide_index) catch {
      err => return @wire_common.core_error_json(err)
    }
    let state = editor.state() catch {
      err => return @wire_common.core_error_json(err)
    }
    guard state.slide_at(slide_index) is Some(slide_slot) &&
      slide_slot.loaded is Some(data) else {
      return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
    }
    let mut i = data.shapes.length() - 1
    while i >= 0 {
      let sh = data.shapes[i]
      let sx = sh.bounds_emu.x.to_double() / EMU_PER_PT
      let sy = sh.bounds_emu.y.to_double() / EMU_PER_PT
      let sw = sh.bounds_emu.cx.to_double() / EMU_PER_PT
      let shh = sh.bounds_emu.cy.to_double() / EMU_PER_PT
      if doc_x >= sx && doc_x <= sx + sw && doc_y >= sy && doc_y <= sy + shh {
        return @wire_common.ok_json(
          Json::object({
            "hit": Json::boolean(true),
            "slideIndex": @wire_common.i32_json(slide_index),
            "slideId": @wire_common.u64_json(slide_slot.slide_id.value()),
            "shapeId": @wire_common.u32_json(sh.shape_id),
            "x": Json::number(sx),
            "y": Json::number(sy),
            "width": Json::number(sw),
            "height": Json::number(shh),
          }),
        )
      }
      i -= 1
    }
    return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
  }
  @wire_common.err_json(InvalidTarget, "unknown view-pptx command: \{cmd}")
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
