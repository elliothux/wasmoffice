///|
/// P58.8C PPTX wire command handlers shared by WasmGC and native FFIs.
/// Strictly zero spreadsheet imports.

///|
fn pptx_edit_ctx(
  slot : PptxSlot,
  obj : Map[String, Json],
  cancels : @common.CancelRegistry,
) -> Result[
  (@base.PermissionSet, @base.Budget?, @base.CancellationToken),
  (@common.ErrorCode, String),
] {
  let permissions = match @common.effective_perms(slot.permissions, obj) {
    Ok(p) => p
    Err(msg) => return Err((InvalidTarget, msg))
  }
  let budget = match @common.effective_budget(slot.budget, obj) {
    Ok(b) => b
    Err(msg) => return Err((ResourceLimit, msg))
  }
  let cancel = match @common.opt_cancel(cancels, obj) {
    Ok(c) => c
    Err(msg) => return Err((InvalidTarget, msg))
  }
  Ok((permissions, budget, cancel))
}

///|
fn pptx_mutation_json(
  session : @sdk_pptx.PptxSession,
  ver : @base.VersionId,
) -> String {
  let crev = session.content_revision() catch {
    err => return @common.core_error_json(err)
  }
  @common.ok_json(
    Json::object({
      "versionId": @common.u64_json(ver.value()),
      "docVersion": @common.u64_json(crev.value()),
      "isDirty": Json::boolean(session.is_dirty()),
      "canUndo": Json::boolean(session.can_undo()),
      "canRedo": Json::boolean(session.can_redo()),
    }),
  )
}

///|
fn picture_style_json(style : @pmodel.PictureStyle?) -> Json {
  match style {
    None => Json::null()
    Some(ps) =>
      Json::object({
        "cropL": @common.i32_json(ps.crop_l),
        "cropT": @common.i32_json(ps.crop_t),
        "cropR": @common.i32_json(ps.crop_r),
        "cropB": @common.i32_json(ps.crop_b),
        "opacityPct": @common.i32_json(ps.opacity_pct),
      })
  }
}

///|
fn pptx_table_json(table : @pmodel.TableModel?) -> Json {
  match table {
    None => Json::null()
    Some(tbl) => {
      let rows : Array[Json] = []
      for r in tbl.rows {
        let cells : Array[Json] = []
        for c in r.cells {
          let paras : Array[Json] = []
          for p in c.paragraphs {
            paras.push(Json::string(p))
          }
          cells.push(Json::array(paras))
        }
        rows.push(Json::array(cells))
      }
      Json::object({
        "rowCount": @common.i32_json(tbl.row_count()),
        "colCount": @common.i32_json(tbl.col_count()),
        "rows": Json::array(rows),
      })
    }
  }
}

///|
fn dispatch_pptx_ops(
  slot : PptxSlot,
  session : @sdk_pptx.PptxSession,
  cmd : String,
  obj : Map[String, Json],
  cancels : @common.CancelRegistry,
) -> String? {
  if cmd == @common.CMD_PPTX_AVAILABLE_LAYOUTS {
    let layouts = session.available_layouts() catch {
      err => return Some(@common.core_error_json(err))
    }
    let arr : Array[Json] = []
    for l in layouts {
      arr.push(Json::string(l))
    }
    return Some(@common.ok_json(Json::object({ "layouts": Json::array(arr) })))
  }
  if cmd == @common.CMD_PPTX_ADD_SLIDE {
    let layout_part = match @common.opt_string(obj, "layoutPart") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let insert_at = match @common.opt_int32(obj, "insertAt") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let slide_id = session.add_slide(
      layout_part~,
      insert_at~,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    let ver = session.version_id() catch {
      err => return Some(@common.core_error_json(err))
    }
    let count = session.slide_count() catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "slideId": @common.u64_json(slide_id.value()),
          "slideCount": @common.i32_json(count),
          "versionId": @common.u64_json(ver.value()),
          "isDirty": Json::boolean(session.is_dirty()),
          "canUndo": Json::boolean(session.can_undo()),
          "canRedo": Json::boolean(session.can_redo()),
        }),
      ),
    )
  }
  if cmd == @common.CMD_PPTX_DUPLICATE_SLIDE {
    let source_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let insert_at = match @common.opt_int32(obj, "insertAt") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let slide_id = session.duplicate_slide(
      @base.NodeId::new(source_id),
      insert_at~,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    let ver = session.version_id() catch {
      err => return Some(@common.core_error_json(err))
    }
    let count = session.slide_count() catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "slideId": @common.u64_json(slide_id.value()),
          "slideCount": @common.i32_json(count),
          "versionId": @common.u64_json(ver.value()),
          "isDirty": Json::boolean(session.is_dirty()),
          "canUndo": Json::boolean(session.can_undo()),
          "canRedo": Json::boolean(session.can_redo()),
        }),
      ),
    )
  }
  if cmd == @common.CMD_PPTX_MOVE_SLIDE {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let to_index = match @common.require_int32(obj, "toIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.move_slide(
      @base.NodeId::new(slide_id),
      to_index,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(pptx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PPTX_DELETE_SLIDE {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.delete_slide(
      @base.NodeId::new(slide_id),
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    let count = session.slide_count() catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "slideCount": @common.i32_json(count),
          "versionId": @common.u64_json(ver.value()),
          "isDirty": Json::boolean(session.is_dirty()),
          "canUndo": Json::boolean(session.can_undo()),
          "canRedo": Json::boolean(session.can_redo()),
        }),
      ),
    )
  }
  if cmd == @common.CMD_PPTX_EDIT_SHAPE_BOUNDS {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let shape_id = match @common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let x = match @common.require_int64(obj, "x") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let y = match @common.require_int64(obj, "y") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let cx = match @common.require_int64(obj, "cx") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let cy = match @common.require_int64(obj, "cy") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.edit_shape_bounds(
      @base.NodeId::new(slide_id),
      shape_id,
      x,
      y,
      cx,
      cy,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(pptx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PPTX_EDIT_PICTURE_STYLE {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let shape_id = match @common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let crop_l = match @common.opt_int32(obj, "cropL") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let crop_t = match @common.opt_int32(obj, "cropT") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let crop_r = match @common.opt_int32(obj, "cropR") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let crop_b = match @common.opt_int32(obj, "cropB") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let opacity_pct = match @common.opt_int32(obj, "opacityPct") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.edit_picture_style(
      @base.NodeId::new(slide_id),
      shape_id,
      crop_l~,
      crop_t~,
      crop_r~,
      crop_b~,
      opacity_pct~,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(pptx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PPTX_EDIT_TABLE_CELL_TEXT {
    let slide_id = match @common.require_uint64(obj, "slideId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let shape_id = match @common.require_uint32(obj, "shapeId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let row_index = match @common.require_int32(obj, "rowIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let col_index = match @common.require_int32(obj, "colIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let paragraphs = match @common.require_string_array(obj, "paragraphs") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      pptx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.edit_table_cell_text(
      @base.NodeId::new(slide_id),
      shape_id,
      row_index,
      col_index,
      ReadOnlyArray::from_array(paragraphs),
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(pptx_mutation_json(session, ver))
  }
  None
}
