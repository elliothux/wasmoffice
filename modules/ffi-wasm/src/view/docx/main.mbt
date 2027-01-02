///|
/// Isolated on-demand DOCX WOSC projection WasmGC foreign library.
/// Caches `PaginationOutput` across `project` calls so `DocxWindowProjector`'s
/// O(1) overlay-only fast path hits, and supports in-place range edit, undo, redo,
/// and layout-based hit testing.

///|
priv struct ViewDocxSlot {
  mut editor : @dedit.DocumentSession?
  mut layout_doc : @vdocx.DocxLayoutDoc?
  block_index_by_id : Map[@base.NodeId, Int32]
  undo_dirty : Array[ReadOnlyArray[@base.NodeId]]
  redo_dirty : Array[ReadOnlyArray[@base.NodeId]]
  mut paginator : @vdocx.DocxPaginator?
  mut cached_output : @vdocx.PaginationOutput?
  mut projector : @vdocx.DocxWindowProjector?
  mut font_env : @fonts.LayoutFontEnv?
  mut doc_version : UInt64
  outputs : @wire_common.OutputStore
}

///|
let sessions : Map[Int32, ViewDocxSlot] = Map([])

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
#export_name("view_docx_new")
pub fn view_docx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    editor: None,
    layout_doc: None,
    block_index_by_id: Map([]),
    undo_dirty: [],
    redo_dirty: [],
    paginator: None,
    cached_output: None,
    projector: None,
    font_env: None,
    doc_version: 1UL,
    outputs: @wire_common.OutputStore::new(),
  }
  id
}

///|
fn clear_slot(slot : ViewDocxSlot) -> Unit {
  if slot.projector is Some(p) {
    p.reset()
  }
  if slot.editor is Some(e) {
    @dedit.close(e)
  }
  slot.editor = None
  slot.layout_doc = None
  slot.block_index_by_id.clear()
  slot.undo_dirty.clear()
  slot.redo_dirty.clear()
  slot.paginator = None
  slot.cached_output = None
  slot.projector = None
  slot.font_env = None
  slot.outputs.clear()
}

///|
#export_name("view_docx_close")
pub fn view_docx_close(handle : Int32) -> Unit {
  match sessions.get(handle) {
    Some(slot) => {
      clear_slot(slot)
      sessions.remove(handle)
    }
    None => ()
  }
}

///|
fn ensure_paginated(
  slot : ViewDocxSlot,
  layout_doc : @vdocx.DocxLayoutDoc,
  paginator : @vdocx.DocxPaginator,
  font_env : @fonts.LayoutFontEnv,
) -> @vdocx.PaginationOutput raise @base.CoreError {
  match slot.cached_output {
    Some(existing) => existing
    None => {
      let output = paginator.paginate_cold(layout_doc, font_env)
      slot.cached_output = Some(output)
      output
    }
  }
}

///|
fn apply_dirty_layout_update(
  slot : ViewDocxSlot,
  editor : @dedit.DocumentSession,
  layout_doc : @vdocx.DocxLayoutDoc,
  paginator : @vdocx.DocxPaginator,
  font_env : @fonts.LayoutFontEnv,
  dirty_ids : ReadOnlyArray[@base.NodeId],
) -> Unit raise @base.CoreError {
  let state = editor.state()
  let next_ver = state.content_rev().value()
  let next_doc = layout_doc.apply_dirty_paragraphs(
    state,
    dirty_ids,
    slot.block_index_by_id,
    next_ver,
  )
  slot.layout_doc = Some(next_doc)
  slot.doc_version = next_ver
  match slot.cached_output {
    Some(_) => {
      let dirty_arr : Array[@base.NodeId] = []
      for id in dirty_ids {
        dirty_arr.push(id)
      }
      let next_out = paginator.paginate_incremental(next_doc, font_env, {
        dirty_block_ids: dirty_arr,
        env_changed: false,
        structural_change_from: None,
      })
      slot.cached_output = Some(next_out)
    }
    None => ()
  }
}

///|
fn dispatch_view_docx(
  slot : ViewDocxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_DOCX_OPEN {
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
    let (container, editor) = @docx_codec.open_docx_bytes(
      bytes,
      source_version~,
      doc_id=@base.DocumentId::new(doc_id),
      cancel~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let state = editor.state() catch {
      err => return @wire_common.core_error_json(err)
    }
    let snap = container.extract_full_layout_snapshot(state) catch {
      err => return @wire_common.core_error_json(err)
    }
    let default_style = @vcommon.default_text_style(font_env.primary_family)
    let layout_doc = @vdocx.DocxLayoutDoc::from_layout_snapshot(
      state,
      snap,
      default_style~,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    clear_slot(slot)
    let count = layout_doc.block_count()
    for i in 0..<count {
      if layout_doc.block_at(i) is Some(blk) {
        slot.block_index_by_id[blk.id()] = i
      }
    }
    slot.editor = Some(editor)
    slot.layout_doc = Some(layout_doc)
    slot.paginator = Some(@vdocx.DocxPaginator::new())
    slot.cached_output = None
    slot.projector = Some(
      @vdocx.DocxWindowProjector::new(
        spec=@vdocx.DocxPageViewSpec::from_section(layout_doc.initial_section),
      ),
    )
    slot.font_env = Some(font_env)
    slot.doc_version = state.content_rev().value()
    let ids_json : Array[Json] = []
    for id in state.paragraph_ids() {
      ids_json.push(@wire_common.u64_json(id.value()))
    }
    return @wire_common.ok_json(
      Json::object({
        "docVersion": @wire_common.u64_json(slot.doc_version),
        "blockCount": @wire_common.i32_json(count),
        "paragraphIds": Json::array(ids_json),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_CLOSE {
    clear_slot(slot)
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_RESET {
    if slot.projector is Some(p) {
      p.reset()
    }
    slot.cached_output = None
    slot.outputs.clear()
    return @wire_common.ok_empty_json()
  }
  guard slot.editor is Some(editor) &&
    slot.layout_doc is Some(layout_doc) &&
    slot.paginator is Some(paginator) &&
    slot.projector is Some(projector) &&
    slot.font_env is Some(font_env) else {
    return @wire_common.err_json(ClosedSession, "view-docx session is closed")
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_PROJECT {
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let overlays = match @vcommon.parse_overlays(obj) {
      Ok(ov) => ov
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let output = ensure_paginated(slot, layout_doc, paginator, font_env) catch {
      err => return @wire_common.core_error_json(err)
    }
    let frame = match
      projector.project_window(
        output,
        viewport,
        doc_version=slot.doc_version,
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
    let visited = projector.last_visited_pages()
    let built = projector.last_built_content_nodes()
    return @wire_common.ok_json(
      Json::object({
        "outputSlot": @wire_common.i32_json(out_slot),
        "byteLength": @wire_common.i32_json(byte_len),
        "generation": @wire_common.u64_json(frame.target_generation()),
        "docVersion": @wire_common.u64_json(frame.doc_version()),
        "visitedPages": @wire_common.i32_json(visited),
        "builtContentNodes": @wire_common.i32_json(built),
        "overlayOnly": Json::boolean(visited == 0 && built == 0),
        "isDelta": Json::boolean(frame is Delta(..)),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_REPLACE_TEXT {
    let pid_raw = match @wire_common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let start_utf16 = match @wire_common.require_int32(obj, "startUtf16") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let end_utf16 = match @wire_common.require_int32(obj, "endUtf16") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let new_text = match @wire_common.require_string(obj, "text") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let pid = @base.NodeId::new(pid_raw)
    ignore(
      @dedit.replace_text(
        editor,
        pid,
        start_utf16,
        end_utf16,
        new_text,
        cancel~,
      ) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let dirty = editor.last_changed_paragraph_ids()
    slot.undo_dirty.push(dirty)
    slot.redo_dirty.clear()
    apply_dirty_layout_update(
      slot, editor, layout_doc, paginator, font_env, dirty,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    let p_text = match snap.state().paragraph_by_id(pid) {
      Some(p) => p.text
      None => ""
    }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(slot.doc_version),
        "text": Json::string(p_text),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_REPLACE_PARAGRAPH_TEXT {
    let pid_raw = match @wire_common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let new_text = match @wire_common.require_string(obj, "text") {
      Ok(v) => v
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let cancel = match @wire_common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let pid = @base.NodeId::new(pid_raw)
    ignore(
      @dedit.replace_paragraph_text(editor, pid, new_text, cancel~) catch {
        err => return @wire_common.core_error_json(err)
      },
    )
    let dirty = editor.last_changed_paragraph_ids()
    slot.undo_dirty.push(dirty)
    slot.redo_dirty.clear()
    apply_dirty_layout_update(
      slot, editor, layout_doc, paginator, font_env, dirty,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(slot.doc_version),
        "text": Json::string(new_text),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_UNDO {
    let moved = @dedit.undo(editor) catch {
      err => return @wire_common.core_error_json(err)
    }
    let changed = moved is Some(_)
    if changed {
      let dirty = match slot.undo_dirty.pop() {
        Some(ids) => {
          slot.redo_dirty.push(ids)
          ids
        }
        None => ReadOnlyArray::from_array([])
      }
      apply_dirty_layout_update(
        slot, editor, layout_doc, paginator, font_env, dirty,
      ) catch {
        err => return @wire_common.core_error_json(err)
      }
    }
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(slot.doc_version),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_REDO {
    let moved = @dedit.redo(editor) catch {
      err => return @wire_common.core_error_json(err)
    }
    let changed = moved is Some(_)
    if changed {
      let dirty = match slot.redo_dirty.pop() {
        Some(ids) => {
          slot.undo_dirty.push(ids)
          ids
        }
        None => ReadOnlyArray::from_array([])
      }
      apply_dirty_layout_update(
        slot, editor, layout_doc, paginator, font_env, dirty,
      ) catch {
        err => return @wire_common.core_error_json(err)
      }
    }
    let snap = editor.snapshot() catch {
      err => return @wire_common.core_error_json(err)
    }
    return @wire_common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @wire_common.u64_json(snap.version_id().value()),
        "docVersion": @wire_common.u64_json(slot.doc_version),
        "canUndo": Json::boolean(editor.can_undo()),
        "canRedo": Json::boolean(editor.can_redo()),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_HIT_TEST {
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let output = ensure_paginated(slot, layout_doc, paginator, font_env) catch {
      err => return @wire_common.core_error_json(err)
    }
    let page_count = output.page_count()
    if page_count <= 0 {
      return @wire_common.err_json(InvalidTarget, "document has no pages")
    }
    let stride = projector.spec.page_height + projector.spec.page_gap
    let raw_idx = if stride > 0.0 { (doc_y / stride).to_int() } else { 0 }
    let page_idx = if raw_idx < 0 {
      0
    } else if raw_idx >= page_count {
      page_count - 1
    } else {
      raw_idx
    }
    let page = output.page_at(page_idx) catch {
      err => return @wire_common.core_error_json(err)
    }
    let local_y = doc_y - page_idx.to_double() * stride
    let mut best_line : @vdocx.PlacedLine? = None
    let mut best_dist = 1.0e30
    for pl in page.body_lines {
      let dist = if local_y < pl.y {
        pl.y - local_y
      } else if local_y > pl.y + pl.height {
        local_y - (pl.y + pl.height)
      } else {
        0.0
      }
      if dist < best_dist {
        best_dist = dist
        best_line = Some(pl)
      }
    }
    guard best_line is Some(line) else {
      return @wire_common.ok_json(Json::object({ "hit": Json::boolean(false) }))
    }
    let cursor = @text.hit_test_line(line.line, doc_x - line.x)
    let cx = line.x + @text.cursor_x(line.line, cursor)
    let cy = page_idx.to_double() * stride + line.y
    return @wire_common.ok_json(
      Json::object({
        "hit": Json::boolean(true),
        "paragraphId": @wire_common.u64_json(line.block_id.value()),
        "utf16Offset": @wire_common.i32_json(cursor.offset),
        "pageIndex": @wire_common.i32_json(page_idx),
        "x": Json::number(cx),
        "y": Json::number(cy),
        "height": Json::number(line.height),
      }),
    )
  }
  @wire_common.err_json(InvalidTarget, "unknown view-docx command: \{cmd}")
}

///|
#export_name("view_docx_call")
pub fn view_docx_call(
  handle : Int32,
  request_json : String,
  inputs : @wire_common.InputList,
) -> String {
  guard sessions.get(handle) is Some(slot) else {
    return @wire_common.err_json(
      ClosedSession,
      "unknown view-docx handle: \{handle}",
    )
  }
  let (cmd, obj) = match @wire_common.parse_command_request(request_json) {
    Ok(pair) => pair
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
  }
  dispatch_view_docx(slot, cmd, obj, inputs)
}
