///|
/// P58.8D PDF wire command handlers shared by WasmGC and native FFIs.
/// Strictly zero OOXML, Office, fonts, layout, or view imports.

///|
fn parse_pdf_rect(
  obj : Map[String, Json],
  key : String,
) -> Result[@pdf_model.PdfRect, String] {
  match obj.get(key) {
    Some(Object(r)) => {
      let llx = match @common.require_double(r, "llx") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let lly = match @common.require_double(r, "lly") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let urx = match @common.require_double(r, "urx") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      let ury = match @common.require_double(r, "ury") {
        Ok(v) => v
        Err(msg) => return Err(msg)
      }
      Ok({ llx, lly, urx, ury, })
    }
    Some(_) => Err("field '\{key}' must be a rect object")
    None => Err("missing required rect field '\{key}'")
  }
}

///|
fn parse_opt_pdf_rect(
  obj : Map[String, Json],
  key : String,
) -> Result[@pdf_model.PdfRect?, String] {
  match obj.get(key) {
    None | Some(Null) => Ok(None)
    Some(_) =>
      match parse_pdf_rect(obj, key) {
        Ok(r) => Ok(Some(r))
        Err(msg) => Err(msg)
      }
  }
}

///|
fn parse_opt_rgb(
  obj : Map[String, Json],
) -> Result[(Double, Double, Double)?, String] {
  match obj.get("colorRgb") {
    None | Some(Null) => Ok(None)
    Some(Array(items)) => {
      guard items.length() == 3 else {
        return Err("field 'colorRgb' must have 3 finite numbers")
      }
      guard items[0] is Number(r, ..) &&
        items[1] is Number(g, ..) &&
        items[2] is Number(b, ..) else {
        return Err("field 'colorRgb' must contain numbers")
      }
      Ok(Some((r, g, b)))
    }
    Some(_) => Err("field 'colorRgb' must be an array of 3 numbers")
  }
}

///|
fn annot_json(a : @pdf_model.PdfAnnotation) -> Json {
  let (r, g, b) = a.color_rgb
  Json::object({
    "id": @common.u32_json(a.id),
    "pageId": @common.u64_json(a.page_id.value()),
    "subtype": Json::string(a.subtype.to_pdf_name()),
    "rect": rect_json(a.rect),
    "visualRect": rect_json(a.visual_rect),
    "contents": Json::string(a.contents),
    "colorRgb": Json::array([Json::number(r), Json::number(g), Json::number(b)]),
  })
}

///|
fn form_field_json(f : @pdf_model.PdfFormFieldInfo) -> Json {
  let opts : Array[Json] = []
  for o in f.options {
    opts.push(Json::string(o))
  }
  let rect_val = match f.rect {
    Some(r) => rect_json(r)
    None => Json::null()
  }
  Json::object({
    "name": Json::string(f.name),
    "fieldType": Json::string(f.field_type.to_pdf_name()),
    "value": Json::string(f.value),
    "defaultValue": @common.opt_str_json(f.default_value),
    "options": Json::array(opts),
    "rect": rect_val,
    "pageIndex": @common.opt_i32_json(f.page_index),
    "onStateName": @common.opt_str_json(f.on_state_name),
    "readOnly": Json::boolean(f.read_only),
    "required": Json::boolean(f.required),
    "isRadio": Json::boolean(f.is_radio),
    "isPushbutton": Json::boolean(f.is_pushbutton),
  })
}

///|
fn parse_redaction_targets(
  obj : Map[String, Json],
) -> Result[Array[@pdf_model.RedactionTarget], String] {
  match obj.get("targets") {
    Some(Array(items)) => {
      let out : Array[@pdf_model.RedactionTarget] = []
      for item in items {
        guard item is Object(t) else {
          return Err("redaction target entry must be an object")
        }
        let kind = match @common.require_string(t, "kind") {
          Ok(s) => s
          Err(msg) => return Err(msg)
        }
        let page_index = match @common.require_int32(t, "pageIndex") {
          Ok(v) => v
          Err(msg) => return Err(msg)
        }
        let rect = match parse_opt_pdf_rect(t, "rect") {
          Ok(r) => r
          Err(msg) => return Err(msg)
        }
        if kind == "textMarker" {
          let secret_text = match @common.require_string(t, "secretText") {
            Ok(s) => s
            Err(msg) => return Err(msg)
          }
          out.push(TextMarker(page_index~, secret_text~, rect~))
        } else if kind == "imageRegion" {
          let image_name = match @common.require_string(t, "imageName") {
            Ok(s) => s
            Err(msg) => return Err(msg)
          }
          out.push(ImageRegion(page_index~, image_name~, rect~))
        } else {
          return Err("unknown redaction target kind: '\{kind}'")
        }
      }
      Ok(out)
    }
    Some(_) => Err("field 'targets' must be an array")
    None => Err("missing required array field 'targets'")
  }
}

///|
fn pdf_edit_ctx(
  slot : PdfSlot,
  obj : Map[String, Json],
  cancels : @common.CancelRegistry,
) -> Result[
  (
    @base.VersionId?,
    @base.PermissionSet,
    @base.Budget?,
    @base.CancellationToken,
  ),
  (@common.ErrorCode, String),
] {
  let expected = match @common.opt_uint64(obj, "expectedSourceVersion") {
    Ok(Some(v)) => Some(@base.VersionId::new(v))
    Ok(None) => None
    Err(msg) => return Err((InvalidTarget, msg))
  }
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
  Ok((expected, permissions, budget, cancel))
}

///|
fn pdf_mutation_json(
  session : @sdk_pdf.PdfSdkSession,
  ver : @base.VersionId,
) -> String {
  let crev = session.content_revision() catch {
    err => return pdf_error_json(err)
  }
  let doc_ver = session.source_version().value() + crev.value()
  @common.ok_json(
    Json::object({
      "versionId": @common.u64_json(ver.value()),
      "docVersion": @common.u64_json(doc_ver),
      "isDirty": Json::boolean(session.is_dirty()),
      "canUndo": Json::boolean(session.can_undo()),
      "canRedo": Json::boolean(session.can_redo()),
    }),
  )
}

///|
fn dispatch_pdf_ops(
  slot : PdfSlot,
  session : @sdk_pdf.PdfSdkSession,
  cmd : String,
  obj : Map[String, Json],
  cancels : @common.CancelRegistry,
) -> String? {
  if cmd == @common.CMD_PDF_REORDER_PAGES {
    let raw_ids = match @common.require_uint64_array(obj, "pageIds") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let page_ids : Array[@base.NodeId] = []
    for id in raw_ids {
      page_ids.push(@base.NodeId::new(id))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.reorder_pages(
      page_ids,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(pdf_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PDF_MOVE_PAGE {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let to_index = match @common.require_int32(obj, "toIndex") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.move_page(
      @base.NodeId::new(page_id),
      to_index,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(pdf_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PDF_DELETE_PAGE {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.delete_page(
      @base.NodeId::new(page_id),
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(pdf_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PDF_ANNOTATIONS {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let list = session.annotations(@base.NodeId::new(page_id)) catch {
      err => return Some(pdf_error_json(err))
    }
    let arr : Array[Json] = []
    for a in list {
      arr.push(annot_json(a))
    }
    return Some(
      @common.ok_json(Json::object({ "annotations": Json::array(arr) })),
    )
  }
  if cmd == @common.CMD_PDF_ADD_ANNOTATION {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let subtype_str = match @common.require_string(obj, "subtype") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    guard @pdf_model.PdfAnnotSubtype::from_pdf_name(subtype_str)
      is Some(subtype) else {
      return Some(
        @common.err_json(
          InvalidTarget,
          "unknown annotation subtype: '\{subtype_str}'",
        ),
      )
    }
    let rect = match parse_pdf_rect(obj, "rect") {
      Ok(r) => r
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let contents = match @common.require_string(obj, "contents") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let color_rgb = match parse_opt_rgb(obj) {
      Ok(c) => c
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let annot_id = session.add_annotation(
      @base.NodeId::new(page_id),
      subtype,
      rect,
      contents,
      color_rgb~,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    let ver = session.version_id() catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(
      @common.ok_json(
        Json::object({
          "annotId": @common.u32_json(annot_id),
          "versionId": @common.u64_json(ver.value()),
          "isDirty": Json::boolean(session.is_dirty()),
          "canUndo": Json::boolean(session.can_undo()),
          "canRedo": Json::boolean(session.can_redo()),
        }),
      ),
    )
  }
  if cmd == @common.CMD_PDF_MOVE_ANNOTATION {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let annot_id = match @common.require_uint32(obj, "annotId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let rect = match parse_pdf_rect(obj, "rect") {
      Ok(r) => r
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.move_annotation(
      @base.NodeId::new(page_id),
      annot_id,
      rect,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(pdf_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PDF_DELETE_ANNOTATION {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let annot_id = match @common.require_uint32(obj, "annotId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.delete_annotation(
      @base.NodeId::new(page_id),
      annot_id,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(pdf_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PDF_FORM_FIELDS {
    let fields = session.form_fields() catch {
      err => return Some(pdf_error_json(err))
    }
    let arr : Array[Json] = []
    for f in fields {
      arr.push(form_field_json(f))
    }
    return Some(@common.ok_json(Json::object({ "fields": Json::array(arr) })))
  }
  if cmd == @common.CMD_PDF_SET_FORM_FIELD {
    let name = match @common.require_string(obj, "name") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let value = match @common.require_string(obj, "value") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    let ver = session.set_form_field(
      name,
      value,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return Some(pdf_error_json(err))
    }
    return Some(pdf_mutation_json(session, ver))
  }
  if cmd == @common.CMD_PDF_APPLY_REDACTIONS {
    let targets = match parse_redaction_targets(obj) {
      Ok(t) => t
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let (expected, permissions, budget, cancel) = match
      pdf_edit_ctx(slot, obj, cancels) {
      Ok(ctx) => ctx
      Err((code, msg)) => return Some(@common.err_json(code, msg))
    }
    match
      session.apply_redactions(
        targets,
        permissions~,
        expected_source_version?=expected,
        budget?,
        cancel~,
      ) {
      Err(err) => return Some(pdf_error_json(err))
      Ok(receipt) => {
        let output_slot = slot.outputs.push(receipt.redacted_bytes)
        return Some(
          @common.ok_json(
            Json::object({
              "redactionId": @common.u64_json(receipt.redaction_id),
              "outputSlot": @common.i32_json(output_slot),
              "byteLength": @common.i32_json(receipt.redacted_bytes.length()),
              "verifiedZeroResidue": Json::boolean(
                receipt.verified_zero_residue,
              ),
              "targetCount": @common.i32_json(receipt.target_count),
            }),
          ),
        )
      }
    }
  }
  if cmd == @common.CMD_PDF_CANCEL_PENDING_REDACTION {
    let redaction_id = match @common.require_uint64(obj, "redactionId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    match session.cancel_pending_redaction(redaction_id) {
      Err(err) => return Some(pdf_error_json(err))
      Ok(_) =>
        return Some(
          @common.ok_json(
            Json::object({
              "cancelled": Json::boolean(true),
              "pendingRedactionId": @common.opt_u64_json(
                session.pending_redaction_id(),
              ),
            }),
          ),
        )
    }
  }
  if cmd == @common.CMD_PDF_CONFIRM_REDACTION_REPLACEMENT {
    let redaction_id = match @common.require_uint64(obj, "redactionId") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let host_replacement_ok = match
      @common.require_bool(obj, "hostReplacementOk") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let host_cleanup_ok = match @common.require_bool(obj, "hostCleanupOk") {
      Ok(v) => v
      Err(msg) => return Some(@common.err_json(InvalidTarget, msg))
    }
    let prev_source_version = session.source_version()
    let res = session.confirm_redaction_replacement(
      redaction_id, host_replacement_ok, host_cleanup_ok,
    )
    if session.source_version() != prev_source_version {
      slot.outputs.clear()
      slot.pending_meta.clear()
    }
    match res {
      Err(err) => return Some(pdf_error_json(err))
      Ok(_) => {
        slot.outputs.clear()
        slot.pending_meta.clear()
        let ver = session.version_id() catch {
          err => return Some(pdf_error_json(err))
        }
        let saved_json = match session.last_confirmed_version() {
          Some(v) => @common.u64_json(v.value())
          None => Json::null()
        }
        return Some(
          @common.ok_json(
            Json::object({
              "confirmed": Json::boolean(true),
              "sourceVersion": @common.u64_json(
                session.source_version().value(),
              ),
              "savedVersion": saved_json,
              "versionId": @common.u64_json(ver.value()),
              "isDirty": Json::boolean(session.is_dirty()),
              "canUndo": Json::boolean(session.can_undo()),
              "canRedo": Json::boolean(session.can_redo()),
              "pendingRedactionId": @common.opt_u64_json(
                session.pending_redaction_id(),
              ),
              "redactionCleanupFailed": Json::boolean(
                session.redaction_cleanup_failed(),
              ),
              "lastRedactionError": @common.opt_str_json(
                session.last_redaction_error(),
              ),
            }),
          ),
        )
      }
    }
  }
  if cmd == @common.CMD_PDF_REDACTION_STATUS {
    return Some(
      @common.ok_json(
        Json::object({
          "pendingRedactionId": @common.opt_u64_json(
            session.pending_redaction_id(),
          ),
          "redactionCleanupFailed": Json::boolean(
            session.redaction_cleanup_failed(),
          ),
          "lastRedactionError": @common.opt_str_json(
            session.last_redaction_error(),
          ),
          "sourceVersion": @common.u64_json(session.source_version().value()),
        }),
      ),
    )
  }
  None
}
