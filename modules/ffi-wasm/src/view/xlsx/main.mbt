///|
/// Isolated on-demand XLSX WOSC projection WasmGC foreign library.
/// Delegates ALL workbook authority (open, permissions, budget, cancel, edits,
/// formulas, undo/redo, save, close) to `wasmoffice/sdk/wire/xlsx`, while
/// owning only `XlsxWindowProjector`, hit testing, and cell selection geometry.

///|
priv struct ViewXlsxSlot {
  wire : @wire_xlsx.XlsxSlot
  mut projector : @vxlsx.XlsxWindowProjector?
  mut font_env : @fonts.LayoutFontEnv?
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
#export_name("view_xlsx_new")
pub fn view_xlsx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    wire: @wire_xlsx.XlsxSlot::new(copy_target_id="view-xlsx-output"),
    projector: None,
    font_env: None,
  }
  id
}

///|
fn reset_view_state(slot : ViewXlsxSlot) -> Unit {
  if slot.projector is Some(p) {
    p.reset()
  }
  slot.projector = None
  slot.font_env = None
}

///|
#export_name("view_xlsx_close")
pub fn view_xlsx_close(handle : Int32) -> Unit {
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
fn resolve_sheet_name(
  session : @sdk_xlsx.XlsxSession,
  obj : Map[String, Json],
) -> Result[String, String] {
  match @wire_common.opt_string(obj, "sheetName") {
    Err(msg) => Err(msg)
    Ok(Some(name)) => Ok(name)
    Ok(None) =>
      match session.sheet_names().get(0) {
        Some(first) => Ok(first)
        None => Err("workbook has no sheets")
      }
  }
}

///|
fn format_cell_value(value : @sp_store.CellValue) -> String {
  match value {
    Empty => ""
    Number(v) => v.to_string()
    Text(s) => s
    Bool(true) => "TRUE"
    Bool(false) => "FALSE"
    Error(code) => code
  }
}

///|
fn resolve_cell_rect(
  spec : @vxlsx.SheetViewSpec,
  coord : @sp_store.CellCoord,
  merges : ReadOnlyArray[@sp_store.MergeRange],
) -> @scene.Rect {
  for mr in merges {
    if coord.row >= mr.start.row &&
      coord.row <= mr.end.row &&
      coord.col >= mr.start.col &&
      coord.col <= mr.end.col {
      return {
        x: (mr.start.col - 1).to_double() * spec.default_col_width,
        y: (mr.start.row - 1).to_double() * spec.default_row_height,
        w: (mr.end.col - mr.start.col + 1).to_double() * spec.default_col_width,
        h: (mr.end.row - mr.start.row + 1).to_double() * spec.default_row_height,
      }
    }
  }
  {
    x: (coord.col - 1).to_double() * spec.default_col_width,
    y: (coord.row - 1).to_double() * spec.default_row_height,
    w: spec.default_col_width,
    h: spec.default_row_height,
  }
}

///|
fn handle_view_xlsx_selection_geometry(
  session : @sdk_xlsx.XlsxSession,
  projector : @vxlsx.XlsxWindowProjector,
  font_env : @fonts.LayoutFontEnv,
  obj : Map[String, Json],
) -> String {
  let viewport = match @vcommon.parse_opt_viewport(obj) {
    Ok(vp) => vp
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let (start_utf16, end_utf16) = match @vcommon.parse_opt_selection_range(obj) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let sheet_name = match resolve_sheet_name(session, obj) {
    Ok(n) => n
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let coord_str = match @wire_common.opt_string(obj, "coord") {
    Ok(Some(s)) if !s.is_empty() => s
    Ok(_) => "A1"
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  let coord = @sp_store.CellCoord::parse_a1(coord_str) catch {
    err => return @wire_common.core_error_json(err)
  }
  let end_coord_opt = match @wire_common.opt_string(obj, "endCoord") {
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    Ok(None) => None
    Ok(Some(s)) => {
      let c = @sp_store.CellCoord::parse_a1(s) catch {
        err => return @wire_common.core_error_json(err)
      }
      Some(c)
    }
  }
  let view = session.effective_sheet_view(sheet_name) catch {
    err => return @wire_common.core_error_json(err)
  }
  let spec = projector.spec
  let cell_rect = resolve_cell_rect(spec, coord, view.merge_ranges())
  let (raw_caret, raw_highlights) = match end_coord_opt {
    Some(end_coord) => {
      let r1 = coord.row.min(end_coord.row).max(1)
      let r2 = coord.row.max(end_coord.row).min(spec.max_rows)
      let c1 = coord.col.min(end_coord.col).max(1)
      let c2 = coord.col.max(end_coord.col).min(spec.max_cols)
      let range_rect : @scene.Rect = {
        x: (c1 - 1).to_double() * spec.default_col_width,
        y: (r1 - 1).to_double() * spec.default_row_height,
        w: (c2 - c1 + 1).to_double() * spec.default_col_width,
        h: (r2 - r1 + 1).to_double() * spec.default_row_height,
      }
      (cell_rect, [range_rect])
    }
    None => {
      let snap = session.get_cell(sheet_name, coord.to_a1()) catch {
        err => return @wire_common.core_error_json(err)
      }
      let text = format_cell_value(snap.value)
      let text_x = cell_rect.x + 2.0
      let text_y = cell_rect.y + 2.0
      let fallback_h = (cell_rect.h - 4.0).max(1.0)
      if text.is_empty() {
        let caret : @scene.Rect = {
          x: text_x,
          y: text_y,
          w: 2.0,
          h: fallback_h,
        }
        let hls : Array[@scene.Rect] = if start_utf16 != end_utf16 {
          [cell_rect]
        } else {
          []
        }
        (caret, hls)
      } else {
        let shaped = @text.shape_and_break_paragraph(
          text,
          spec.text_style,
          (cell_rect.w - 4.0).max(12.0),
          font_env,
        ) catch {
          err => return @wire_common.core_error_json(err)
        }
        let pos_lines : Array[@vcommon.PositionedShapedLine] = []
        let mut cur_y = text_y
        for line in shaped.lines {
          pos_lines.push({ x: text_x, y: cur_y, height: line.height, line, })
          cur_y += line.height
        }
        @vcommon.compute_text_selection_geometry(
          pos_lines, start_utf16, end_utf16, text_x, text_y, fallback_h,
        )
      }
    }
  }
  let mapped_cell = @vcommon.map_rect_opt(cell_rect, viewport)
  let mapped_caret = @vcommon.map_rect_opt(raw_caret, viewport)
  let hl_json : Array[Json] = []
  for r in raw_highlights {
    hl_json.push(@vcommon.rect_to_json(@vcommon.map_rect_opt(r, viewport)))
  }
  @wire_common.ok_json(
    Json::object({
      "sheetName": Json::string(sheet_name),
      "row": @wire_common.i32_json(coord.row),
      "col": @wire_common.i32_json(coord.col),
      "coord": Json::string(coord.to_a1()),
      "cellRect": @vcommon.rect_to_json(mapped_cell),
      "caretRect": @vcommon.rect_to_json(mapped_caret),
      "highlightRects": Json::array(hl_json),
    }),
  )
}

///|
fn dispatch_view_xlsx(
  slot : ViewXlsxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_XLSX_OPEN {
    let font_env = match @vcommon.parse_font_env(obj, inputs) {
      Ok(env) => env
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let res = slot.wire.dispatch(cmd, obj, inputs, cancels)
    if !@wire_common.response_is_ok(res) {
      return res
    }
    reset_view_state(slot)
    slot.projector = Some(@vxlsx.XlsxWindowProjector::new())
    slot.font_env = Some(font_env)
    return res
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_CLOSE {
    reset_view_state(slot)
    return slot.wire.dispatch(cmd, obj, inputs, cancels)
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_RESET {
    if slot.projector is Some(p) {
      p.reset()
    }
    slot.wire.clear_outputs()
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_PROJECT {
    guard slot.wire.session() is Some(session) &&
      slot.projector is Some(projector) &&
      slot.font_env is Some(font_env) else {
      return @wire_common.err_json(ClosedSession, "view-xlsx session is closed")
    }
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let overlays = match @vcommon.parse_overlays(obj) {
      Ok(ov) => ov
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match resolve_sheet_name(session, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let view = session.effective_sheet_view(sheet_name) catch {
      err => return @wire_common.core_error_json(err)
    }
    let frame = match
      projector.project_effective_window(view, viewport, font_env, overlays~) {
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
  if cmd == @wire_common.CMD_VIEW_XLSX_HIT_TEST {
    guard slot.wire.session() is Some(session) &&
      slot.projector is Some(projector) else {
      return @wire_common.err_json(ClosedSession, "view-xlsx session is closed")
    }
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let sheet_name = match resolve_sheet_name(session, obj) {
      Ok(n) => n
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let spec = projector.spec
    let raw_row = (doc_y / spec.default_row_height).to_int()
    let raw_col = (doc_x / spec.default_col_width).to_int()
    if doc_x < 0.0 ||
      doc_y < 0.0 ||
      raw_row < 0 ||
      raw_row >= spec.max_rows ||
      raw_col < 0 ||
      raw_col >= spec.max_cols {
      return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
    }
    let coord = @sp_store.CellCoord::new(row=raw_row + 1, col=raw_col + 1) catch {
      err => return @wire_common.core_error_json(err)
    }
    let view = session.effective_sheet_view(sheet_name) catch {
      err => return @wire_common.core_error_json(err)
    }
    let cell_rect = resolve_cell_rect(spec, coord, view.merge_ranges())
    return @wire_common.ok_json(
      Json::object({
        "hit": Json::boolean(true),
        "sheetName": Json::string(sheet_name),
        "row": @wire_common.i32_json(coord.row),
        "col": @wire_common.i32_json(coord.col),
        "coord": Json::string(coord.to_a1()),
        "x": Json::number(cell_rect.x),
        "y": Json::number(cell_rect.y),
        "width": Json::number(cell_rect.w),
        "height": Json::number(cell_rect.h),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_XLSX_SELECTION_GEOMETRY {
    guard slot.wire.session() is Some(session) &&
      slot.projector is Some(projector) &&
      slot.font_env is Some(font_env) else {
      return @wire_common.err_json(ClosedSession, "view-xlsx session is closed")
    }
    return handle_view_xlsx_selection_geometry(
      session, projector, font_env, obj,
    )
  }
  slot.wire.dispatch(cmd, obj, inputs, cancels)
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
