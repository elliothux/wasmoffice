///|
/// Irreversible physical redaction lifecycle, independent residue verification,
/// and safe host-cleanup / history-cut contract (`OP-PDF-004`).

///|
/// Return whether the most recent redaction replacement/cleanup reported failure.
pub fn PdfSdkSession::redaction_cleanup_failed(self : PdfSdkSession) -> Bool {
  self.redaction_cleanup_failed
}

///|
/// Return the last redaction cleanup error message, if any.
pub fn PdfSdkSession::last_redaction_error(self : PdfSdkSession) -> String? {
  self.last_redaction_error
}

///|
/// Return the pending unconfirmed `redaction_id`, if any.
pub fn PdfSdkSession::pending_redaction_id(self : PdfSdkSession) -> UInt64? {
  match self.pending_redaction {
    Some(p) => Some(p.redaction_id)
    None => None
  }
}

///|
/// Execute irreversible physical redaction via full from-scratch `%PDF-1.7` rewrite
/// and independent kernel residue verification.
///
/// Does NOT cut history or replace the live session container until the host calls
/// `confirm_redaction_replacement(receipt.redaction_id, true, true)`.
#warnings("-result_error_return")
pub fn PdfSdkSession::apply_redactions(
  self : PdfSdkSession,
  targets : Array[@model.RedactionTarget],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Result[@model.PdfRedactionReceipt, @model.PdfError] {
  try {
    self.ensure_open()
    @model.check_pdf_cancel(cancel)
    if !permissions.allows(@base.Permission::EditStructure) {
      raise @model.PermissionDenied(
        detail="PDF redaction requires EditStructure permission",
      )
    }
    let sec = self.container.security()
    if sec.is_encrypted {
      raise @model.UnsupportedConstruct(
        reason="encrypted PDF cannot be redacted",
      )
    }
    if sec.has_signatures {
      raise @model.PermissionDenied(detail="signed PDF forbids redaction")
    }
    if !sec.can_modify_pages {
      raise @model.PermissionDenied(
        detail="PDF security permissions forbid redaction",
      )
    }
    let cur_state = self.editor.state()
    // If unsaved annotation or AcroForm edits exist, materialize them into a temporary
    // working container so the full rewrite carries non-redacted edits accurately.
    let (work_container, work_state) = if !cur_state
      .dirty_annotation_entries()
      .is_empty() ||
      !cur_state.form_override_entries().is_empty() {
      let ext = self.container.to_incremental_source_ext()
      let (tmp_bytes, _) = @writer.write_incremental_edits_pdf(
        ext,
        cur_state,
        cancel~,
      )
      let tmp_c = @reader.PdfContainer::open_bytes(
        tmp_bytes,
        limits=self.container.limits(),
        cancel~,
        source_version=self.container.source_version(),
        doc_id=self.doc_id().value(),
      )
      let tmp_s = tmp_c.to_initial_state()
      (tmp_c, tmp_s)
    } else {
      (self.container, cur_state)
    }
    let full_src = work_container.to_full_source()
    let (redacted_bytes, scrubbed_sigs) = @writer.rewrite_redacted_pdf(
      full_src,
      work_state,
      targets,
      cancel~,
    )
    // Independently verify ZERO residue before issuing any receipt.
    @reader.verify_redacted_pdf_bytes(
      redacted_bytes,
      targets,
      scrubbed_sigs,
      limits=self.container.limits(),
      cancel~,
    )
    let redaction_id = self.next_redaction_id
    self.next_redaction_id += 1UL
    let target_count = targets.length()
    self.pending_redaction = Some({
      redaction_id,
      redacted_bytes,
      verified_zero_residue: true,
    })
    Ok({
      redaction_id,
      redacted_bytes,
      verified_zero_residue: true,
      target_count,
    })
  } catch {
    err => Err(err)
  }
}

///|
/// Finalize a pending redaction receipt after the host persists the rewritten file
/// and cleans up host-controlled caches/copies/temp files.
///
/// - If `!host_replacement_ok || !host_cleanup_ok`: marks `redaction_cleanup_failed = true`,
///   drops the pending receipt to block silent auto-replay, leaves history intact, and
///   returns `Err(IoError(reason="redaction_host_cleanup_failed"))`.
/// - Only when BOTH flags are `true`: replaces the live container and irreversibly cuts
///   all prior undo/redo history and transaction logs so prior secret snapshots are unreachable.
#warnings("-result_error_return")
pub fn PdfSdkSession::confirm_redaction_replacement(
  self : PdfSdkSession,
  redaction_id : UInt64,
  host_replacement_ok : Bool,
  host_cleanup_ok : Bool,
) -> Result[Unit, @model.PdfError] {
  try {
    self.ensure_open()
    guard self.pending_redaction is Some(pending) &&
      pending.redaction_id == redaction_id else {
      if self.redaction_cleanup_failed {
        return Err(@model.IoError(reason="redaction_host_cleanup_failed"))
      }
      return Err(
        @model.InvalidTarget(
          reason="unknown or already finalized redaction_id: \{redaction_id}",
        ),
      )
    }
    if !pending.verified_zero_residue {
      self.pending_redaction = None
      self.redaction_cleanup_failed = true
      self.last_redaction_error = Some("redaction_residue_unverified")
      return Err(
        @model.RedactionResidueDetected(
          reason="cannot finalize unverified redaction receipt",
        ),
      )
    }
    if !host_replacement_ok || !host_cleanup_ok {
      self.pending_redaction = None
      self.redaction_cleanup_failed = true
      self.last_redaction_error = Some("redaction_host_cleanup_failed")
      return Err(@model.IoError(reason="redaction_host_cleanup_failed"))
    }
    let next_src_ver = self.container.source_version().next()
    let clean_container = @reader.PdfContainer::open_bytes(
      pending.redacted_bytes,
      limits=self.container.limits(),
      source_version=next_src_ver,
      doc_id=self.doc_id().value(),
    )
    let clean_state = clean_container.to_initial_state()
    // Irreversibly replace live container and cut all prior history & tx log.
    self.container.clear_caches()
    self.container = clean_container
    self.editor.clear_history(clean_state, origin_digest=self.source_id)
    let snap = self.editor.snapshot()
    let next_coord = @common.SaveCoordinator::new(
      doc_id=self.doc_id(),
      source_id=self.source_id,
      source_version=next_src_ver.value(),
      primary_target_id=self.primary_target_id_val,
      initial_version=snap.version_id(),
      initial_content_revision=snap.content_revision(),
      initial_state_identity=snap.state_identity(),
    ) catch {
      err => raise @model.core_error_to_pdf(err)
    }
    self.coordinator.close()
    self.coordinator = next_coord
    self.pending_redaction = None
    self.last_save_metrics = None
    self.redaction_cleanup_failed = false
    self.last_redaction_error = None
    Ok(())
  } catch {
    err => Err(err)
  }
}
