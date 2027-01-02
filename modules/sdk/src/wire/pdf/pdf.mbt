///|
/// Target-agnostic headless PDF wire command dispatcher shared by WasmGC and native FFIs.
/// Strictly zero OOXML, Office, fonts, layout, or view imports.

///|
pub struct PdfSlot {
  mut session : @sdk_pdf.PdfSdkSession?
  outputs : @common.OutputStore
  pending_meta : Map[UInt64, @common.PendingSaveMeta]
  default_copy_id : String
  mut permissions : @base.PermissionSet
  mut budget : @base.Budget?
}

///|
pub fn PdfSlot::new(copy_target_id~ : String = "output") -> PdfSlot {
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
pub fn PdfSlot::close(self : PdfSlot) -> Unit {
  if self.session is Some(s) {
    s.close()
  }
  self.session = None
  self.outputs.clear()
  self.pending_meta.clear()
}

///|
pub fn PdfSlot::take_output(self : PdfSlot, slot : Int32) -> Bytes {
  self.outputs.take(slot)
}

///|
pub fn PdfSlot::take_latest_output(self : PdfSlot) -> Bytes? {
  self.outputs.take_latest()
}

///|
pub fn PdfSlot::clear_outputs(self : PdfSlot) -> Unit {
  self.outputs.clear()
}

///|
fn pdf_error_json(err : @pdf_model.PdfError) -> String {
  let code : @common.ErrorCode = match err {
    @pdf_model.InvalidHeader(..)
    | @pdf_model.InvalidSyntax(..)
    | @pdf_model.InvalidXref(..)
    | @pdf_model.InvalidObject(..)
    | @pdf_model.RedactionResidueDetected(..) => Corruption
    @pdf_model.IoError(..) => IoError
    @pdf_model.UnsupportedFilter(..) | @pdf_model.UnsupportedConstruct(..) =>
      UnsupportedConstruct
    @pdf_model.PermissionDenied(..) => PermissionDenied
    @pdf_model.ClosedSession(..) => ClosedSession
    @pdf_model.InvalidTarget(..) => InvalidTarget
    @pdf_model.VersionMismatch(..) => VersionMismatch
    @pdf_model.StaleSnapshot(..) | @pdf_model.ReplayMismatch(..) =>
      StaleSnapshot
    @pdf_model.BudgetExceeded(..) => ResourceLimit
    @pdf_model.Cancelled(..) => Cancelled
  }
  @common.err_json(code, err.message())
}

///|
fn opt_pdf_limits(
  obj : Map[String, Json],
) -> Result[@pdf_model.PdfLimits, String] {
  let defaults = @pdf_model.PdfLimits::default()
  match obj.get("limits") {
    None | Some(Null) => Ok(defaults)
    Some(Object(lim)) => {
      let max_objects = match @common.opt_int32(lim, "maxObjects") {
        Ok(Some(v)) => v
        Ok(None) => defaults.max_objects
        Err(msg) => return Err(msg)
      }
      let max_tree_depth = match @common.opt_int32(lim, "maxTreeDepth") {
        Ok(Some(v)) => v
        Ok(None) => defaults.max_tree_depth
        Err(msg) => return Err(msg)
      }
      let max_stream_bytes = match @common.opt_int32(lim, "maxStreamBytes") {
        Ok(Some(v)) => v
        Ok(None) => defaults.max_stream_bytes
        Err(msg) => return Err(msg)
      }
      let max_header_scan = match @common.opt_int32(lim, "maxHeaderScan") {
        Ok(Some(v)) => v
        Ok(None) => defaults.max_header_scan
        Err(msg) => return Err(msg)
      }
      let max_xref_sections = match @common.opt_int32(lim, "maxXrefSections") {
        Ok(Some(v)) => v
        Ok(None) => defaults.max_xref_sections
        Err(msg) => return Err(msg)
      }
      let max_objstm_objects = match
        @common.opt_int32(lim, "maxObjstmObjects") {
        Ok(Some(v)) => v
        Ok(None) => defaults.max_objstm_objects
        Err(msg) => return Err(msg)
      }
      Ok({
        max_objects,
        max_tree_depth,
        max_stream_bytes,
        max_header_scan,
        max_xref_sections,
        max_objstm_objects,
      })
    }
    Some(_) => Err("field 'limits' must be an object")
  }
}

///|
fn security_json(sec : @pdf_model.PdfSecurityInfo) -> Json {
  Json::object({
    "isEncrypted": Json::boolean(sec.is_encrypted),
    "encryptionDetail": @common.opt_str_json(sec.encryption_detail),
    "hasSignatures": Json::boolean(sec.has_signatures),
    "signatureCount": @common.i32_json(sec.signature_count),
    "docMdpPerm": @common.opt_i32_json(sec.doc_mdp_perm),
    "canModifyPages": Json::boolean(sec.can_modify_pages),
  })
}

///|
fn rect_json(rect : @pdf_model.PdfRect) -> Json {
  Json::object({
    "llx": Json::number(rect.llx),
    "lly": Json::number(rect.lly),
    "urx": Json::number(rect.urx),
    "ury": Json::number(rect.ury),
  })
}

///|
fn page_meta_json(meta : @pdf_model.PdfPageMeta) -> Json {
  let crop_json = match meta.crop_box {
    Some(r) => rect_json(r)
    None => Json::null()
  }
  Json::object({
    "pageId": @common.u64_json(meta.page_id.value()),
    "pageIndex": @common.i32_json(meta.page_index),
    "objNum": @common.i32_json(meta.obj_ref.obj_num),
    "genNum": @common.i32_json(meta.obj_ref.gen_num),
    "mediaBox": rect_json(meta.media_box),
    "cropBox": crop_json,
    "inheritedRotate": @common.i32_json(meta.inherited_rotate),
    "explicitRotate": @common.opt_i32_json(meta.explicit_rotate),
    "effectiveRotate": @common.i32_json(meta.effective_rotate),
  })
}

///|
fn handle_pdf_open(
  slot : PdfSlot,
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
  let limits = match opt_pdf_limits(obj) {
    Ok(l) => l
    Err(msg) => return @common.err_json(ResourceLimit, msg)
  }
  let cancel = match @common.opt_cancel(cancels, obj) {
    Ok(c) => c
    Err(msg) => return @common.err_json(InvalidTarget, msg)
  }
  if !permissions.allows(@base.Permission::Read) {
    return @common.err_json(
      PermissionDenied,
      "opening PDF requires Read permission",
    )
  }
  let session = @sdk_pdf.PdfSdkSession::open_bytes(
    bytes,
    source_id~,
    source_version~,
    doc_id=@base.DocumentId::new(doc_id_raw),
    limits~,
    cancel~,
  ) catch {
    err => return pdf_error_json(err)
  }
  if slot.session is Some(prev) {
    prev.close()
  }
  slot.outputs.clear()
  slot.pending_meta.clear()
  slot.session = Some(session)
  slot.permissions = permissions
  slot.budget = budget
  let count = session.page_count() catch { err => return pdf_error_json(err) }
  let ver = session.version_id() catch { err => return pdf_error_json(err) }
  @common.ok_json(
    Json::object({
      "docId": @common.u64_json(session.doc_id().value()),
      "sourceId": Json::string(session.source_id()),
      "sourceVersion": @common.u64_json(session.source_version().value()),
      "versionId": @common.u64_json(ver.value()),
      "pageCount": @common.i32_json(count),
      "security": security_json(session.security()),
    }),
  )
}

///|
pub fn PdfSlot::dispatch(
  self : PdfSlot,
  cmd : String,
  obj : Map[String, Json],
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> String {
  if cmd == @common.CMD_PDF_OPEN {
    return handle_pdf_open(self, obj, inputs, cancels)
  }
  if cmd == @common.CMD_PDF_CLOSE {
    self.close()
    return @common.ok_empty_json()
  }
  guard self.session is Some(session) && !session.is_closed() else {
    return @common.err_json(ClosedSession, "PDF session is closed")
  }
  if cmd == @common.CMD_PDF_PAGE_COUNT {
    let count = session.page_count() catch { err => return pdf_error_json(err) }
    return @common.ok_json(Json::object({ "count": @common.i32_json(count) }))
  }
  if cmd == @common.CMD_PDF_PAGE_META {
    let index = match @common.require_int32(obj, "pageIndex") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let meta = session.page_at(index) catch {
      err => return pdf_error_json(err)
    }
    guard meta is Some(page) else {
      return @common.err_json(
        InvalidTarget,
        "page index out of bounds: \{index}",
      )
    }
    return @common.ok_json(page_meta_json(page))
  }
  if cmd == @common.CMD_PDF_SECURITY_INFO {
    return @common.ok_json(security_json(session.security()))
  }
  if cmd == @common.CMD_PDF_ROTATE_PAGE {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let degrees = match @common.require_int32(obj, "degrees") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let expected = match @common.opt_uint64(obj, "expectedSourceVersion") {
      Ok(Some(v)) => Some(@base.VersionId::new(v))
      Ok(None) => None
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
    let ver = session.rotate_page(
      @base.NodeId::new(page_id),
      degrees,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return pdf_error_json(err)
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
  if cmd == @common.CMD_PDF_ROTATE_PAGE_BY {
    let page_id = match @common.require_uint64(obj, "pageId") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let delta = match @common.require_int32(obj, "deltaDegrees") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let expected = match @common.opt_uint64(obj, "expectedSourceVersion") {
      Ok(Some(v)) => Some(@base.VersionId::new(v))
      Ok(None) => None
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
    let ver = session.rotate_page_by(
      @base.NodeId::new(page_id),
      delta,
      permissions~,
      expected_source_version?=expected,
      budget?,
      cancel~,
    ) catch {
      err => return pdf_error_json(err)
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
  if cmd == @common.CMD_PDF_UNDO {
    let changed = session.undo() catch { err => return pdf_error_json(err) }
    let ver = session.version_id() catch { err => return pdf_error_json(err) }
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
  if cmd == @common.CMD_PDF_REDO {
    let changed = session.redo() catch { err => return pdf_error_json(err) }
    let ver = session.version_id() catch { err => return pdf_error_json(err) }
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
  if cmd == @common.CMD_PDF_SAVE {
    let expected = match @common.opt_uint64(obj, "expectedSourceVersion") {
      Ok(v) => v
      Err(msg) => return @common.err_json(InvalidTarget, msg)
    }
    let suffix_only = match @common.opt_bool(obj, "suffixOnly") {
      Ok(Some(b)) => b
      Ok(None) => false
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
      suffix_only~,
      cancel~,
    ) catch {
      err => return pdf_error_json(err)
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
          err => return pdf_error_json(err)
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
      incremental_suffix=suffix_only,
    )
  }
  if cmd == @common.CMD_PDF_CONFIRM_SAVE {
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
      err => return pdf_error_json(err)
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
  if cmd == @common.CMD_PDF_CANCEL_SAVE {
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
  if cmd == @common.CMD_PDF_SAVE_STATUS {
    let ver = session.version_id() catch { err => return pdf_error_json(err) }
    return @common.save_status_json(
      session.is_dirty(),
      session.last_confirmed_version(),
      session.pending_save_count(),
      ver,
    )
  }
  if dispatch_pdf_ops(self, session, cmd, obj, cancels) is Some(res) {
    return res
  }
  @common.err_json(InvalidTarget, "unknown PDF command: \{cmd}")
}
