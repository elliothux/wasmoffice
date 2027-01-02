///|
/// P58.8B XLSX wire command handlers shared by WasmGC and native FFIs.

///|
fn xlsx_edit_ctx(
  slot : XlsxSlot,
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
fn parse_xlsx_batch_ops(
  obj : Map[String, Json],
) -> Result[(Array[(@sp_store.CellCoord, @sp_edit.XlsxBatchOp)], Bool), String] {
  guard obj.get("ops") is Some(Array(items)) else {
    return Err("missing array field 'ops'")
  }
  let out : Array[(@sp_store.CellCoord, @sp_edit.XlsxBatchOp)] = Array(
    capacity=items.length(),
  )
  let mut has_formula = false
  for item in items {
    guard item is Object(entry) else {
      return Err("batch op entry must be an object")
    }
    let coord_raw = match @common.require_string(entry, "coord") {
      Ok(v) => v
      Err(msg) => return Err(msg)
    }
    let coord = @sp_store.CellCoord::parse_a1(coord_raw) catch {
      err => return Err(@common.core_error_message(err))
    }
    let kind = match @common.require_string(entry, "op") {
      Ok(v) => v
      Err(msg) => return Err(msg)
    }
    let batch_op : @sp_edit.XlsxBatchOp = match kind {
      "setNumber" => {
        let v = match @common.require_double(entry, "value") {
          Ok(val) => val
          Err(msg) => return Err(msg)
        }
        SetNumber(v)
      }
      "setString" => {
        let v = match @common.require_string(entry, "value") {
          Ok(val) => val
          Err(msg) => return Err(msg)
        }
        SetString(v)
      }
      "setBool" => {
        let v = match @common.require_bool(entry, "value") {
          Ok(val) => val
          Err(msg) => return Err(msg)
        }
        SetBool(v)
      }
      "clear" => ClearCell
      "setFormula" => {
        has_formula = true
        let expr = match @common.require_string(entry, "formula") {
          Ok(val) => val
          Err(msg) => return Err(msg)
        }
        SetFormula(expr~, cached_value=@sp_store.CellValue::Empty)
      }
      _ => return Err("unknown batch op: '\{kind}'")
    }
    out.push((coord, batch_op))
  }
  Ok((out, has_formula))
}

///|
fn dispatch_xlsx_ops(
  slot : XlsxSlot,
  session : @sdk_xlsx.XlsxSession,
  cmd : String,
  obj : Map[String, Json],
  cancels : @common.CancelRegistry,
) -> String? {
  if cmd == @common.CMD_XLSX_ADD_SHEET {
    let name = match @common.require_string(obj, "name") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.add_sheet(name, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_RENAME_SHEET {
    let old_name = match @common.require_string(obj, "oldName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let new_name = match @common.require_string(obj, "newName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.rename_sheet(old_name, new_name, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_COPY_SHEET {
    let source_name = match @common.require_string(obj, "sourceName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let new_name = match @common.require_string(obj, "newName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.copy_sheet(source_name, new_name, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_DELETE_SHEET {
    let name = match @common.require_string(obj, "name") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.delete_sheet(name, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_MOVE_SHEET {
    let from_index = match @common.require_int32(obj, "fromIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let to_index = match @common.require_int32(obj, "toIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.move_sheet(from_index, to_index, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_COPY_RANGE {
    let src_sheet = match @common.require_string(obj, "srcSheet") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let src_range = match @common.require_string(obj, "srcRange") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let dst_sheet = match @common.require_string(obj, "dstSheet") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let dst_top_left = match @common.require_string(obj, "dstTopLeft") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.copy_range(
      src_sheet,
      src_range,
      dst_sheet,
      dst_top_left,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_INSERT_ROWS {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let at = match @common.require_int32(obj, "at") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let count = match @common.require_int32(obj, "count") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.insert_rows(sheet, at, count, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_DELETE_ROWS {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let at = match @common.require_int32(obj, "at") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let count = match @common.require_int32(obj, "count") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.delete_rows(sheet, at, count, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_INSERT_COLS {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let at = match @common.require_int32(obj, "at") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let count = match @common.require_int32(obj, "count") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.insert_cols(sheet, at, count, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_DELETE_COLS {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let at = match @common.require_int32(obj, "at") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let count = match @common.require_int32(obj, "count") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    session.delete_cols(sheet, at, count, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  if cmd == @common.CMD_XLSX_SET_CALC_MODE {
    let mode_str = match @common.require_string(obj, "calcMode") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let mode : @sp_formula.CalcMode = if mode_str == "automatic" {
      Automatic
    } else if mode_str == "manual" {
      Manual
    } else {
      return Some(
        @common.err_json(InvalidTarget, "invalid calcMode: '\{mode_str}'"),
      )
    }
    session.set_calc_mode(mode) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(Json::object({ "calcMode": Json::string(mode_str) })),
    )
  }
  if cmd == @common.CMD_XLSX_COMPACT_STORAGE {
    let stats = session.compact_storage() catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "stripsBefore": @common.i32_json(stats.strips_before),
          "stripsAfter": @common.i32_json(stats.strips_after),
          "deadCellsRemoved": @common.i32_json(stats.dead_cells_removed),
          "reclaimedStrips": @common.i32_json(stats.reclaimed_strips),
          "denseToSparseDemotions": @common.i32_json(
            stats.dense_to_sparse_demotions,
          ),
        }),
      ),
    )
  }
  if cmd == @common.CMD_XLSX_APPLY_BATCH {
    let sheet = match @common.require_string(obj, "sheetName") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (ops, has_formula) = match parse_xlsx_batch_ops(obj) {
      Ok(pair) => pair
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      xlsx_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    if has_formula && session.calc_mode() is None {
      session.enable_calculation(mode=@sp_formula.CalcMode::Automatic) catch {
        err => return Some(@common.core_error_json(err))
      }
    }
    session.apply_atomic_batch(
      sheet,
      ReadOnlyArray::from_array(ops),
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(mutation_state_json(session))
  }
  None
}
