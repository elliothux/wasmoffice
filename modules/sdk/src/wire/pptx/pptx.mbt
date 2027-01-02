///|
/// Target-agnostic headless PPTX wire command dispatcher shared by WasmGC and native FFIs.
/// Strictly zero spreadsheet imports.

///|
pub struct PptxSlot {
  mut session : @sdk_pptx.PptxSession?
  outputs : @common.OutputStore
  pending_meta : Map[UInt64, @common.PendingSaveMeta]
  default_copy_id : String
  mut permissions : @base.PermissionSet
  mut budget : @base.Budget?
}

///|
pub fn PptxSlot::new(copy_target_id~ : String = "output") -> PptxSlot {
  {
    session: None,
    outputs: @common.OutputStore::new(),
    pending_meta: Map([]),
    default_copy_id: copy_target_id,
    permissions: @base.PermissionSet::all(),
    budget: None,
  }
}

///|
pub fn PptxSlot::close(self : PptxSlot) -> Unit {
  if self.session is Some(s) {
    s.close()
  }
  self.session = None
  self.outputs.clear()
  self.pending_meta.clear()
}

///|
pub fn PptxSlot::take_output(self : PptxSlot, slot : Int32) -> Bytes {
  self.outputs.take(slot)
}

///|
pub fn PptxSlot::take_latest_output(self : PptxSlot) -> Bytes? {
  self.outputs.take_latest()
}

///|
pub fn PptxSlot::clear_outputs(self : PptxSlot) -> Unit {
  self.outputs.clear()
}

///|
fn shape_kind_name(kind : @pmodel.ShapeKind) -> String {
  match kind {
    TextBox => "textBox"
    Rectangle => "rectangle"
    Picture(..) => "picture"
    Chart(..) => "chart"
    SmartArt(..) => "smartArt"
  }
}

///|
fn shape_json(shape : @pmodel.ShapeModel) -> Json {
  let paras : Array[Json] = []
  for p in shape.paragraphs {
    paras.push(Json::string(p))
  }
  Json::object({
    "shapeId": @common.u32_json(shape.shape_id),
    "name": Json::string(shape.name),
    "kind": Json::string(shape_kind_name(shape.kind)),
    "paragraphs": Json::array(paras),
    "boundsEmu": Json::object({
      "x": Json::string(shape.bounds_emu.x.to_string()),
      "y": Json::string(shape.bounds_emu.y.to_string()),
      "cx": Json::string(shape.bounds_emu.cx.to_string()),
      "cy": Json::string(shape.bounds_emu.cy.to_string()),
    }),
    "isSmartArt": Json::boolean(shape.is_smart_art()),
    "hasMceFallback": Json::boolean(shape.has_mce_fallback),
    "pictureStyle": picture_style_json(shape.picture_style),
    "table": pptx_table_json(shape.table),
  })
}

///|
fn handle_pptx_open(
  slot : PptxSlot,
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
      "opening PPTX requires Read permission",
    )
  }
  let session = @sdk_pptx.PptxSession::open_bytes(
    bytes,
    source_id~,
    source_version~,
    doc_id=@base.DocumentId::new(doc_id_raw),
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
  slot.permissions = permissions
  slot.budget = budget
  let count = session.slide_count() catch {
    err => return @common.core_error_json(err)
  }
  let slide_ids = session.slide_ids() catch {
    err => return @common.core_error_json(err)
  }
  let ver = session.version_id() catch {
    err => return @common.core_error_json(err)
  }
  let ids_json : Array[Json] = []
  for sid in slide_ids {
    ids_json.push(@common.u64_json(sid.value()))
  }
  @common.ok_json(
    Json::object({
      "docId": @common.u64_json(session.doc_id().value()),
      "sourceId": Json::string(session.source_id()),
      "sourceVersion": @common.u64_json(session.source_version()),
      "versionId": @common.u64_json(ver.value()),
      "slideCount": @common.i32_json(count),
      "slideIds": Json::array(ids_json),
    }),
  )
}

///|
pub fn PptxSlot::dispatch(
  self : PptxSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> String {
  if cmd == @common.CMD_PPTX_OPEN {
    return handle_pptx_open(self, obj, inputs, cancels)
  }
  if cmd == @common.CMD_PPTX_CLOSE {
    self.close()
    return @common.ok_empty_json()
  }
  guard self.session is Some(session) && !session.is_closed() else {
    return @common.err_json(ClosedSession, "PPTX session is closed")
  }
  if cmd == @common.CMD_PPTX_SLIDE_COUNT {
    let count = session.slide_count() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(Json::object({ "count": @common.i32_json(count) }))
  }
  if cmd == @common.CMD_PPTX_SLIDE_SHAPES {
    let index = match @common.require_int32(obj, "slideIndex") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let slide_id = session.slide_id_at(index) catch {
      err => return @common.core_error_json(err)
    }
    let shapes = session.slide_shapes(index) catch {
      err => return @common.core_error_json(err)
    }
    let arr : Array[Json] = []
    for s in shapes {
      arr.push(shape_json(s))
    }
    let sid_json = match slide_id {
      Some(id) => @common.u64_json(id.value())
      None => Json::null()
    }
    return @common.ok_json(
      Json::object({ "slideId": sid_json, "shapes": Json::array(arr) }),
    )
  }
  if cmd == @common.CMD_PPTX_SET_SHAPE_TEXT {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let paragraphs = match @common.require_string_array(obj, "paragraphs") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let permissions = match @common.effective_perms(self.permissions, obj) {
      Ok(p) => p
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let budget = match @common.opt_budget(obj, "budget") {
      Ok(Some(b)) => Some(b)
      Ok(None) => self.budget
      Err(msg) => return @common.err_json(ResourceLimit, msg)
    }
    let cancel = match @common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let ver = session.set_shape_text(
      @base.NodeId::new(slide_id),
      shape_id,
      ReadOnlyArray::from_array(paragraphs),
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "versionId": @common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_PPTX_DELETE_SHAPE {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let shape_id = match @common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let permissions = match @common.effective_perms(self.permissions, obj) {
      Ok(p) => p
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let budget = match @common.opt_budget(obj, "budget") {
      Ok(Some(b)) => Some(b)
      Ok(None) => self.budget
      Err(msg) => return @common.err_json(ResourceLimit, msg)
    }
    let cancel = match @common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let ver = session.delete_shape(
      @base.NodeId::new(slide_id),
      shape_id,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "versionId": @common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_PPTX_SET_THEME_COLOR {
    let color_slot = match @common.require_string(obj, "slot") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let r = match @common.require_int32(obj, "r") {
      Ok(v) if v >= 0 && v <= 255 => v.to_byte()
      Ok(_) => return @common.err_json(InvalidTarget, "r must be in 0..255")
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let g = match @common.require_int32(obj, "g") {
      Ok(v) if v >= 0 && v <= 255 => v.to_byte()
      Ok(_) => return @common.err_json(InvalidTarget, "g must be in 0..255")
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let b = match @common.require_int32(obj, "b") {
      Ok(v) if v >= 0 && v <= 255 => v.to_byte()
      Ok(_) => return @common.err_json(InvalidTarget, "b must be in 0..255")
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let permissions = match @common.effective_perms(self.permissions, obj) {
      Ok(p) => p
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let budget = match @common.opt_budget(obj, "budget") {
      Ok(Some(v)) => Some(v)
      Ok(None) => self.budget
      Err(msg) => return @common.err_json(ResourceLimit, msg)
    }
    let cancel = match @common.opt_cancel(cancels, obj) {
      Ok(c) => c
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let ver = session.set_theme_color(
      color_slot,
      r,
      g,
      b,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "versionId": @common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_PPTX_UNDO {
    let changed = session.undo() catch {
      err => return @common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_PPTX_REDO {
    let changed = session.redo() catch {
      err => return @common.core_error_json(err)
    }
    let ver = session.version_id() catch {
      err => return @common.core_error_json(err)
    }
    return @common.ok_json(
      Json::object({
        "changed": Json::boolean(changed),
        "versionId": @common.u64_json(ver.value()),
        "isDirty": Json::boolean(session.is_dirty()),
        "canUndo": Json::boolean(session.can_undo()),
        "canRedo": Json::boolean(session.can_redo()),
      }),
    )
  }
  if cmd == @common.CMD_PPTX_SAVE {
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
    let req = session.begin_save(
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
  if cmd == @common.CMD_PPTX_CONFIRM_SAVE {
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
        session.doc_id(),
        session.source_id(),
      ) {
      Ok(r) => r
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let ack = session.confirm_save(receipt) catch {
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
  if cmd == @common.CMD_PPTX_CANCEL_SAVE {
    let seq = match @common.require_receipt_seq(obj) {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let cancelled = session.abort_save(seq)
    self.pending_meta.remove(seq)
    return @common.cancel_save_json(
      cancelled,
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
    )
  }
  if cmd == @common.CMD_PPTX_SAVE_STATUS {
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
  if dispatch_pptx_ops(self, session, cmd, obj, cancels) is Some(res) {
    return res
  }
  @common.err_json(InvalidTarget, "unknown PPTX command: \{cmd}")
}
