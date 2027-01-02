///|
/// Isolated on-demand DOCX WOSC projection WasmGC foreign library.
/// Delegates ALL document authority (open, permissions, budget, cancel, edits,
/// undo/redo, save, close) to `wasmoffice/sdk/wire/docx`, while maintaining
/// cached `PaginationOutput` for `DocxWindowProjector`'s O(1) overlay-only fast
/// path, hit testing, and layout-derived `selection_geometry`.

///|
priv struct ViewDocxSlot {
  wire : @wire_docx.DocxSlot
  mut layout_doc : @vdocx.DocxLayoutDoc?
  block_index_by_id : Map[@base.NodeId, Int32]
  pending_dirty_ids : Map[@base.NodeId, Bool]
  mut needs_full_rebuild : Bool
  mut full_rebuild_count : Int32
  mut cold_paginate_count : Int32
  mut synced_paragraph_count : Int32
  mut paginator : @vdocx.DocxPaginator?
  mut cached_output : @vdocx.PaginationOutput?
  mut projector : @vdocx.DocxWindowProjector?
  mut font_env : @fonts.LayoutFontEnv?
  mut synced_version_id : UInt64
  mut synced_content_rev : UInt64
  mut observed_version_id : UInt64
  mut observed_content_rev : UInt64
}

///|
priv struct SyncWorkStats {
  did_full_rebuild : Bool
  did_cold_paginate : Bool
  reshaped_paragraphs : Int32
  relaid_out_pages : Int32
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
#export_name("view_docx_new")
pub fn view_docx_new() -> Int32 {
  let id = @wire_common.alloc_handle(sessions, next_handle)
  if id <= 0 {
    return -1
  }
  sessions[id] = {
    wire: @wire_docx.DocxSlot::new(copy_target_id="view-docx-output"),
    layout_doc: None,
    block_index_by_id: Map([]),
    pending_dirty_ids: Map([]),
    needs_full_rebuild: false,
    full_rebuild_count: 0,
    cold_paginate_count: 0,
    synced_paragraph_count: 0,
    paginator: None,
    cached_output: None,
    projector: None,
    font_env: None,
    synced_version_id: 0UL,
    synced_content_rev: 0UL,
    observed_version_id: 0UL,
    observed_content_rev: 0UL,
  }
  id
}

///|
fn reset_view_state(slot : ViewDocxSlot) -> Unit {
  if slot.projector is Some(p) {
    p.reset()
  }
  slot.layout_doc = None
  slot.block_index_by_id.clear()
  slot.pending_dirty_ids.clear()
  slot.needs_full_rebuild = false
  slot.full_rebuild_count = 0
  slot.cold_paginate_count = 0
  slot.synced_paragraph_count = 0
  slot.paginator = None
  slot.cached_output = None
  slot.projector = None
  slot.font_env = None
  slot.synced_version_id = 0UL
  slot.synced_content_rev = 0UL
  slot.observed_version_id = 0UL
  slot.observed_content_rev = 0UL
}

///|
#export_name("view_docx_close")
pub fn view_docx_close(handle : Int32) -> Unit {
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
fn rebuild_layout_doc(
  slot : ViewDocxSlot,
  session : @sdk_docx.DocxSession,
  font_env : @fonts.LayoutFontEnv,
  reset_projector : Bool,
) -> Unit raise @base.CoreError {
  let state = session.document_state()
  let snap = session.extract_layout_snapshot()
  let default_style = @vcommon.default_text_style(font_env.primary_family)
  let layout_doc = @vdocx.DocxLayoutDoc::from_layout_snapshot(
    state,
    snap,
    default_style~,
  )
  slot.block_index_by_id.clear()
  let count = layout_doc.block_count()
  for i in 0..<count {
    if layout_doc.block_at(i) is Some(blk) {
      slot.block_index_by_id[blk.id()] = i
    }
  }
  slot.layout_doc = Some(layout_doc)
  slot.paginator = Some(@vdocx.DocxPaginator::new())
  slot.cached_output = None
  if reset_projector || slot.projector is None {
    slot.projector = Some(
      @vdocx.DocxWindowProjector::new(
        spec=@vdocx.DocxPageViewSpec::from_section(layout_doc.initial_section),
      ),
    )
  }
  let cur_ver = session.version_id().value()
  let cur_rev = session.content_revision().value()
  slot.synced_paragraph_count = state.paragraph_count()
  slot.synced_version_id = cur_ver
  slot.synced_content_rev = cur_rev
  slot.observed_version_id = cur_ver
  slot.observed_content_rev = cur_rev
  slot.pending_dirty_ids.clear()
  slot.needs_full_rebuild = false
  slot.full_rebuild_count += 1
}

///|
fn record_post_dispatch_mutation(slot : ViewDocxSlot) -> Unit {
  guard slot.wire.session() is Some(session) else {
    reset_view_state(slot)
    return
  }
  let cur_ver = session.version_id() catch { _ => return }
  let cur_rev = session.content_revision() catch { _ => return }
  let v = cur_ver.value()
  let r = cur_rev.value()
  if v == slot.observed_version_id && r == slot.observed_content_rev {
    return
  }
  slot.observed_version_id = v
  slot.observed_content_rev = r
  match session.last_layout_change() {
    @sdk_docx.PlainParagraphText(ids) =>
      if ids.is_empty() {
        slot.needs_full_rebuild = true
      } else {
        for pid in ids {
          if slot.block_index_by_id.contains(pid) {
            slot.pending_dirty_ids[pid] = true
          } else {
            slot.needs_full_rebuild = true
            return
          }
        }
      }
    @sdk_docx.FullResync => slot.needs_full_rebuild = true
    @sdk_docx.None => slot.needs_full_rebuild = true
  }
}

///|
fn ensure_synced_and_paginated(
  slot : ViewDocxSlot,
  session : @sdk_docx.DocxSession,
) -> (
  @vdocx.PaginationOutput,
  @vdocx.DocxWindowProjector,
  UInt64,
  SyncWorkStats,
) raise @base.CoreError {
  guard slot.font_env is Some(font_env) else {
    raise @base.ClosedSession(reason="view-docx font environment missing")
  }
  let cur_ver = session.version_id().value()
  let cur_rev = session.content_revision().value()
  let version_changed = cur_ver != slot.synced_version_id ||
    cur_rev != slot.synced_content_rev
  let mut did_full_rebuild = false
  let mut did_cold_paginate = false
  let mut reshaped_paragraphs = 0
  let mut relaid_out_pages = 0
  if slot.layout_doc is None || slot.paginator is None || slot.projector is None {
    rebuild_layout_doc(slot, session, font_env, false)
    did_full_rebuild = true
  } else if version_changed {
    if !slot.needs_full_rebuild &&
      !slot.pending_dirty_ids.is_empty() &&
      slot.layout_doc is Some(prev_doc) &&
      slot.paginator is Some(paginator) {
      let state = session.document_state()
      if state.paragraph_count() == slot.synced_paragraph_count {
        let dirty_arr : Array[@base.NodeId] = []
        slot.pending_dirty_ids.each((pid, _) => dirty_arr.push(pid))
        let next_doc = prev_doc.apply_dirty_paragraphs(
          state,
          ReadOnlyArray::from_array(dirty_arr),
          slot.block_index_by_id,
          cur_rev,
        )
        slot.layout_doc = Some(next_doc)
        if slot.cached_output is Some(_) {
          let next_out = paginator.paginate_incremental(next_doc, font_env, {
            dirty_block_ids: dirty_arr,
            env_changed: false,
            structural_change_from: None,
          })
          reshaped_paragraphs = next_out.stats.reshaped_paragraphs
          relaid_out_pages = next_out.stats.relayed_pages
          slot.cached_output = Some(next_out)
        }
        slot.synced_version_id = cur_ver
        slot.synced_content_rev = cur_rev
        slot.observed_version_id = cur_ver
        slot.observed_content_rev = cur_rev
        slot.pending_dirty_ids.clear()
      } else {
        rebuild_layout_doc(slot, session, font_env, false)
        did_full_rebuild = true
      }
    } else {
      rebuild_layout_doc(slot, session, font_env, false)
      did_full_rebuild = true
    }
  }
  guard slot.layout_doc is Some(layout_doc) &&
    slot.paginator is Some(paginator) &&
    slot.projector is Some(projector) else {
    raise @base.ClosedSession(reason="view-docx layout state unavailable")
  }
  let output = match slot.cached_output {
    Some(existing) => existing
    None => {
      let fresh = paginator.paginate_cold(layout_doc, font_env)
      slot.cold_paginate_count += 1
      did_cold_paginate = true
      reshaped_paragraphs = fresh.stats.reshaped_paragraphs
      relaid_out_pages = fresh.stats.relayed_pages
      slot.cached_output = Some(fresh)
      fresh
    }
  }
  (
    output,
    projector,
    cur_rev,
    {
      did_full_rebuild,
      did_cold_paginate,
      reshaped_paragraphs,
      relaid_out_pages,
    },
  )
}

///|
fn handle_view_docx_selection_geometry(
  slot : ViewDocxSlot,
  session : @sdk_docx.DocxSession,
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
  let pid = match @wire_common.opt_uint64(obj, "paragraphId") {
    Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    Ok(Some(v)) => @base.NodeId::new(v)
    Ok(None) => {
      let pids = session.paragraph_ids() catch {
        err => return @wire_common.core_error_json(err)
      }
      guard !pids.is_empty() else {
        return @wire_common.err_json(
          InvalidTarget,
          "document has no paragraphs",
        )
      }
      pids[0]
    }
  }
  let (output, projector, _, _) = ensure_synced_and_paginated(slot, session) catch {
    err => return @wire_common.core_error_json(err)
  }
  let stride = projector.spec.page_height + projector.spec.page_gap
  let lines : Array[@vcommon.PositionedShapedLine] = []
  let line_pages : Array[Int32] = []
  let page_count = output.page_count()
  if page_count > 0 && slot.block_index_by_id.get(pid) is Some(block_idx) {
    // O(log P) lower-bound search for the first page advancing past (block_idx, 0).
    let mut lo = 0
    let mut hi = page_count
    while lo < hi {
      let mid = lo + (hi - lo) / 2
      let page = output.page_at(mid) catch {
        err => return @wire_common.core_error_json(err)
      }
      let before_block = page.exit_state.block_index < block_idx ||
        (
          page.exit_state.block_index == block_idx &&
          page.exit_state.intra_offset == 0
        )
      if before_block {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    let mut pi = lo
    while pi < page_count {
      let page = output.page_at(pi) catch {
        err => return @wire_common.core_error_json(err)
      }
      if page.block_start_idx > block_idx {
        break
      }
      if page.block_end_idx >= block_idx {
        let page_y = pi.to_double() * stride
        for pl in page.body_lines {
          if pl.block_id == pid {
            lines.push({
              x: pl.x,
              y: page_y + pl.y,
              height: pl.height,
              line: pl.line,
            })
            line_pages.push(pi)
          }
        }
      }
      pi += 1
    }
  }
  let default_x = match slot.layout_doc {
    Some(doc) => doc.initial_section.margin_left(false)
    None => 72.0
  }
  let default_y = match slot.layout_doc {
    Some(doc) => doc.initial_section.margin_top
    None => 72.0
  }
  let (raw_caret, raw_highlights) = @vcommon.compute_text_selection_geometry(
    lines, start_utf16, end_utf16, default_x, default_y, 14.4,
  )
  let mut caret_page = 0
  if !lines.is_empty() {
    for i in 0..<lines.length() {
      if lines[i].y == raw_caret.y {
        caret_page = line_pages[i]
        break
      }
    }
  }
  let mapped_caret = @vcommon.map_rect_opt(raw_caret, viewport)
  let hl_json : Array[Json] = []
  for r in raw_highlights {
    hl_json.push(@vcommon.rect_to_json(@vcommon.map_rect_opt(r, viewport)))
  }
  @wire_common.ok_json(
    Json::object({
      "paragraphId": @wire_common.u64_json(pid.value()),
      "pageIndex": @wire_common.i32_json(caret_page),
      "caretRect": @vcommon.rect_to_json(mapped_caret),
      "highlightRects": Json::array(hl_json),
    }),
  )
}

///|
fn dispatch_view_docx(
  slot : ViewDocxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @wire_common.InputList,
) -> String {
  if cmd == @wire_common.CMD_VIEW_DOCX_OPEN {
    let font_env = match @vcommon.parse_font_env(obj, inputs) {
      Ok(env) => env
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let res = slot.wire.dispatch(cmd, obj, inputs, cancels)
    if !@wire_common.response_is_ok(res) {
      return res
    }
    guard slot.wire.session() is Some(session) else { return res }
    reset_view_state(slot)
    slot.font_env = Some(font_env)
    rebuild_layout_doc(slot, session, font_env, true) catch {
      err => return @wire_common.core_error_json(err)
    }
    return res
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_CLOSE {
    reset_view_state(slot)
    return slot.wire.dispatch(cmd, obj, inputs, cancels)
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_RESET {
    if slot.projector is Some(p) {
      p.reset()
    }
    slot.cached_output = None
    slot.wire.clear_outputs()
    return @wire_common.ok_empty_json()
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_PROJECT {
    guard slot.wire.session() is Some(session) else {
      return @wire_common.err_json(ClosedSession, "view-docx session is closed")
    }
    let viewport = match @vcommon.parse_viewport(obj) {
      Ok(vp) => vp
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let overlays = match @vcommon.parse_overlays(obj) {
      Ok(ov) => ov
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (output, projector, doc_ver, work) = ensure_synced_and_paginated(
      slot, session,
    ) catch {
      err => return @wire_common.core_error_json(err)
    }
    let frame = match
      projector.project_window(output, viewport, doc_version=doc_ver, overlays~) {
      Ok(f) => f
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let bytes = match @vcommon.encode_scene_frame_bytes(frame) {
      Ok(b) => b
      Err(msg) => return @wire_common.err_json(UnsupportedConstruct, msg)
    }
    let out_slot = slot.wire.push_output(bytes)
    let visited = projector.last_visited_pages()
    let built = projector.last_built_content_nodes()
    return @wire_common.ok_json(
      Json::object({
        "outputSlot": @wire_common.i32_json(out_slot),
        "byteLength": @wire_common.i32_json(bytes.length()),
        "generation": @wire_common.u64_json(frame.target_generation()),
        "docVersion": @wire_common.u64_json(frame.doc_version()),
        "visitedPages": @wire_common.i32_json(visited),
        "builtContentNodes": @wire_common.i32_json(built),
        "overlayOnly": Json::boolean(visited == 0 && built == 0),
        "isDelta": Json::boolean(frame is Delta(..)),
        "didFullRebuild": Json::boolean(work.did_full_rebuild),
        "didColdPaginate": Json::boolean(work.did_cold_paginate),
        "reshapedParagraphs": @wire_common.i32_json(work.reshaped_paragraphs),
        "relaidOutPages": @wire_common.i32_json(work.relaid_out_pages),
        "fullRebuildCount": @wire_common.i32_json(slot.full_rebuild_count),
        "coldPaginateCount": @wire_common.i32_json(slot.cold_paginate_count),
      }),
    )
  }
  if cmd == @wire_common.CMD_VIEW_DOCX_HIT_TEST {
    guard slot.wire.session() is Some(session) else {
      return @wire_common.err_json(ClosedSession, "view-docx session is closed")
    }
    let (doc_x, doc_y) = match @vcommon.parse_hit_test_point(obj) {
      Ok(pt) => pt
      Err(msg) => return @wire_common.err_json(InvalidTarget, msg)
    }
    let (output, projector, _, _) = ensure_synced_and_paginated(slot, session) catch {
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
  if cmd == @wire_common.CMD_VIEW_DOCX_SELECTION_GEOMETRY {
    guard slot.wire.session() is Some(session) else {
      return @wire_common.err_json(ClosedSession, "view-docx session is closed")
    }
    return handle_view_docx_selection_geometry(slot, session, obj)
  }
  let res = slot.wire.dispatch(cmd, obj, inputs, cancels)
  record_post_dispatch_mutation(slot)
  res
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
