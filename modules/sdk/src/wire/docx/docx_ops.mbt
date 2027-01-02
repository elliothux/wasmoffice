///|
/// P58.8A DOCX wire command handlers shared by WasmGC and native FFIs.

///|
fn vmerge_name(m : @doc_model.TableVMerge) -> String {
  match m {
    MergeNone => "none"
    MergeRestart => "restart"
    MergeContinue => "continue"
  }
}

///|
fn table_json(tbl : @doc_model.TableModel) -> Json {
  let widths : Array[Json] = []
  for w in tbl.grid_cols_twips {
    widths.push(@common.i32_json(w))
  }
  let rows : Array[Json] = []
  for r in tbl.rows {
    let cells : Array[Json] = []
    for c in r.cells {
      let pids : Array[Json] = []
      for pid in c.paragraph_ids {
        pids.push(@common.u64_json(pid.value()))
      }
      cells.push(
        Json::object({
          "gridSpan": @common.i32_json(c.grid_span),
          "vMerge": Json::string(vmerge_name(c.v_merge)),
          "paragraphIds": Json::array(pids),
          "text": Json::string(c.text),
        }),
      )
    }
    rows.push(
      Json::object({
        "isHeader": Json::boolean(r.is_header),
        "cells": Json::array(cells),
      }),
    )
  }
  Json::object({
    "tableId": @common.u64_json(tbl.id.value()),
    "rowCount": @common.i32_json(tbl.row_count()),
    "colCount": @common.i32_json(tbl.col_count()),
    "hasHeader": Json::boolean(tbl.has_header()),
    "gridColsTwips": Json::array(widths),
    "rows": Json::array(rows),
  })
}

///|
fn comment_json(c : @doc_model.CommentModel) -> Json {
  Json::object({
    "id": Json::string(c.id),
    "author": Json::string(c.author),
    "text": Json::string(c.text),
    "date": Json::string(c.date),
  })
}

///|
fn revision_kind_name(k : @doc_model.RevisionKind) -> String {
  match k {
    Insertion => "insertion"
    Deletion => "deletion"
  }
}

///|
fn revision_json(r : @doc_model.RevisionModel) -> Json {
  Json::object({
    "id": Json::string(r.id),
    "kind": Json::string(revision_kind_name(r.kind)),
    "paragraphId": @common.u64_json(r.paragraph_id.value()),
    "author": Json::string(r.author),
    "date": Json::string(r.date),
    "text": Json::string(r.text),
  })
}

///|
fn docx_mutation_json(
  session : @sdk_docx.DocxSession,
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
fn docx_edit_context(
  slot : DocxSlot,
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
fn dispatch_docx_ops(
  slot : DocxSlot,
  session : @sdk_docx.DocxSession,
  cmd : String,
  obj : Map[String, Json],
  cancels : @common.CancelRegistry,
) -> String? {
  if cmd == @common.CMD_DOCX_REPLACE_CROSS_PARAGRAPH_TEXT {
    let sp = match @common.require_uint64(obj, "startParagraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let so = match @common.require_int32(obj, "startOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let ep = match @common.require_uint64(obj, "endParagraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let eo = match @common.require_int32(obj, "endOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let replacement = match @common.require_string(obj, "replacement") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.replace_cross_paragraph_text(
      @base.NodeId::new(sp),
      so,
      @base.NodeId::new(ep),
      eo,
      replacement,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_SET_PARAGRAPH_STYLE {
    let pid = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let style_id = match @common.opt_string(obj, "styleId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.set_paragraph_style(
      @base.NodeId::new(pid),
      style_id,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_SET_PARAGRAPH_LIST {
    let pid = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let num_id = match @common.opt_int32(obj, "numId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let ilvl = match @common.opt_int32(obj, "ilvl") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.set_paragraph_list(
      @base.NodeId::new(pid),
      num_id,
      ilvl,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_SET_RUN_FORMAT {
    let pid = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let start_offset = match @common.require_int32(obj, "startOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let end_offset = match @common.require_int32(obj, "endOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let bold = match @common.opt_bool(obj, "bold") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let italic = match @common.opt_bool(obj, "italic") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let color_hex = match @common.opt_string(obj, "colorHex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.set_run_format(
      @base.NodeId::new(pid),
      start_offset,
      end_offset,
      bold~,
      italic~,
      color_hex~,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_TABLES {
    let list = session.tables() catch {
      err => return Some(@common.core_error_json(err))
    }
    let arr : Array[Json] = []
    for t in list {
      arr.push(table_json(t))
    }
    return Some(@common.ok_json(Json::object({ "tables": Json::array(arr) })))
  }
  if cmd == @common.CMD_DOCX_INSERT_TABLE_ROW {
    let tid = match @common.require_uint64(obj, "tableId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let row_index = match @common.require_int32(obj, "rowIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.insert_table_row(
      @base.NodeId::new(tid),
      row_index,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_DELETE_TABLE_ROW {
    let tid = match @common.require_uint64(obj, "tableId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let row_index = match @common.require_int32(obj, "rowIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.delete_table_row(
      @base.NodeId::new(tid),
      row_index,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_INSERT_TABLE_COL {
    let tid = match @common.require_uint64(obj, "tableId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let col_index = match @common.require_int32(obj, "colIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let width_twips = match @common.opt_int32(obj, "widthTwips") {
      Ok(Some(v)) => v
      Ok(None) => 1440
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.insert_table_col(
      @base.NodeId::new(tid),
      col_index,
      width_twips~,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_DELETE_TABLE_COL {
    let tid = match @common.require_uint64(obj, "tableId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let col_index = match @common.require_int32(obj, "colIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.delete_table_col(
      @base.NodeId::new(tid),
      col_index,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_COMMENTS {
    let list = session.comments() catch {
      err => return Some(@common.core_error_json(err))
    }
    let arr : Array[Json] = []
    for c in list {
      arr.push(comment_json(c))
    }
    return Some(@common.ok_json(Json::object({ "comments": Json::array(arr) })))
  }
  if cmd == @common.CMD_DOCX_ADD_COMMENT {
    let pid = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let start_offset = match @common.require_int32(obj, "startOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let end_offset = match @common.require_int32(obj, "endOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let author = match @common.require_string(obj, "author") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let text = match @common.require_string(obj, "text") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let date = match @common.opt_string(obj, "date") {
      Ok(Some(v)) => v
      Ok(None) => "2027-01-01T00:00:00Z"
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let (cid, ver) = session.add_comment(
      @base.NodeId::new(pid),
      start_offset,
      end_offset,
      author,
      text,
      date~,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "commentId": Json::string(cid),
          "versionId": @common.u64_json(ver.value()),
          "isDirty": Json::boolean(session.is_dirty()),
          "canUndo": Json::boolean(session.can_undo()),
          "canRedo": Json::boolean(session.can_redo()),
        }),
      ),
    )
  }
  if cmd == @common.CMD_DOCX_DELETE_COMMENT {
    let cid = match @common.require_string(obj, "commentId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.delete_comment(cid, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_ADD_BOOKMARK {
    let pid = match @common.require_uint64(obj, "paragraphId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let start_offset = match @common.require_int32(obj, "startOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let end_offset = match @common.require_int32(obj, "endOffset") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let name = match @common.require_string(obj, "name") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let (bid, ver) = session.add_bookmark(
      @base.NodeId::new(pid),
      start_offset,
      end_offset,
      name,
      permissions~,
      budget?,
      cancel~,
    ) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "bookmarkId": Json::string(bid),
          "versionId": @common.u64_json(ver.value()),
          "isDirty": Json::boolean(session.is_dirty()),
          "canUndo": Json::boolean(session.can_undo()),
          "canRedo": Json::boolean(session.can_redo()),
        }),
      ),
    )
  }
  if cmd == @common.CMD_DOCX_REVISIONS {
    let list = session.revisions() catch {
      err => return Some(@common.core_error_json(err))
    }
    let arr : Array[Json] = []
    for r in list {
      arr.push(revision_json(r))
    }
    return Some(
      @common.ok_json(Json::object({ "revisions": Json::array(arr) })),
    )
  }
  if cmd == @common.CMD_DOCX_ACCEPT_REVISION {
    let rev_id = match @common.require_string(obj, "revisionId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.accept_revision(rev_id, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  if cmd == @common.CMD_DOCX_REJECT_REVISION {
    let rev_id = match @common.require_string(obj, "revisionId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (permissions, budget, cancel) = match
      docx_edit_context(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.reject_revision(rev_id, permissions~, budget?, cancel~) catch {
      err => return Some(@common.core_error_json(err))
    }
    return Some(docx_mutation_json(session, ver))
  }
  None
}
