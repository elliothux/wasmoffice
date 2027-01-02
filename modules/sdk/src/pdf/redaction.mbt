///|
/// Irreversible physical redaction lifecycle, independent residue verification,
/// and safe host-cleanup / history-cut contract (`OP-PDF-004`).

///|
/// Return whether the most recent redaction replacement/cleanup reported failure.
pub fn PdfSdkSession::redaction_cleanup_failed(self : PdfSdkSession) -> Bool {
  match self.redaction_phase {
    ReplacedAwaitingCleanup(..) | ReplacementFailed(..) => true
    Idle | Pending(_) => false
  }
}

///|
/// Return the last redaction cleanup error message, if any.
pub fn PdfSdkSession::last_redaction_error(self : PdfSdkSession) -> String? {
  match self.redaction_phase {
    ReplacedAwaitingCleanup(reason~, ..) | ReplacementFailed(reason~) =>
      Some(reason)
    Idle | Pending(_) => None
  }
}

///|
/// Return the pending unconfirmed `redaction_id`, if any.
pub fn PdfSdkSession::pending_redaction_id(self : PdfSdkSession) -> UInt64? {
  match self.redaction_phase {
    Pending(p) => Some(p.redaction_id)
    ReplacedAwaitingCleanup(redaction_id~, ..) => Some(redaction_id)
    Idle | ReplacementFailed(..) => None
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
  expected_source_version? : @base.VersionId,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> Result[@model.PdfRedactionReceipt, @model.PdfError] {
  try {
    self.ensure_open()
    self.ensure_redaction_ready()
    @model.check_pdf_cancel(cancel)
    if !permissions.allows(@base.Permission::EditContent) ||
      !permissions.allows(@base.Permission::EditStructure) {
      raise @model.PermissionDenied(
        detail="PDF redaction requires EditContent and EditStructure permissions",
      )
    }
    let cur_source_ver = self.source_version()
    if expected_source_version is Some(expected) && expected != cur_source_ver {
      raise @model.VersionMismatch(
        expected=expected.value(),
        actual=cur_source_ver.value(),
      )
    }
    if budget is Some(b) {
      let usage = @base.BudgetUsage::new(b)
      usage.check_ops(1) catch {
        err => raise @model.core_error_to_pdf(err)
      }
      usage.check_nodes(targets.length()) catch {
        err => raise @model.core_error_to_pdf(err)
      }
      usage.check_bytes(self.container.source_bytes().length()) catch {
        err => raise @model.core_error_to_pdf(err)
      }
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
    let cur_snap = self.editor.snapshot()
    let cur_state = cur_snap.state()
    let captured_identity = cur_snap.state_identity()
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
    self.redaction_phase = Pending({
      redaction_id,
      redacted_bytes,
      verified_zero_residue: true,
      expected_source_version: cur_source_ver,
      expected_state_identity: captured_identity,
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
/// Explicitly cancel a pending unconfirmed redaction receipt and unfreeze
/// editing without mutating document state or undo/redo history.
#warnings("-result_error_return")
pub fn PdfSdkSession::cancel_pending_redaction(
  self : PdfSdkSession,
  redaction_id : UInt64,
) -> Result[Unit, @model.PdfError] {
  try {
    self.ensure_open()
    match self.redaction_phase {
      Pending(pending) if pending.redaction_id == redaction_id => {
        self.redaction_phase = Idle
        Ok(())
      }
      ReplacedAwaitingCleanup(reason~, ..) => Err(@model.IoError(reason~))
      _ =>
        Err(
          @model.InvalidTarget(
            reason="unknown or no matching pending redaction_id: \{redaction_id}",
          ),
        )
    }
  } catch {
    err => Err(err)
  }
}

///|
/// Finalize a pending redaction receipt after the host persists the rewritten file
/// and cleans up host-controlled caches/copies/temp files.
///
/// - Re-verifies that `source_version` and `state_identity` have not drifted since
///   `apply_redactions` ran.
/// - Branch A (`!host_replacement_ok`): original file was not replaced; keeps live
///   container and history intact, transitions to `ReplacementFailed` to block silent
///   replay of the dropped receipt, and returns `Err(IoError)`.
/// - Branch B (`host_replacement_ok && !host_cleanup_ok`): original file was already
///   replaced; immediately and irreversibly swaps in the redacted container, cuts
///   prior history/tx log, resets the save coordinator, freezes writes/saves in
///   `ReplacedAwaitingCleanup`, and returns `Err(IoError)` until host retries
///   `confirm_redaction_replacement(id, true, true)`.
/// - Branch C (`host_replacement_ok && host_cleanup_ok`): same irreversible replacement
///   and history cut, transitioning cleanly to `Idle`.
#warnings("-result_error_return")
pub fn PdfSdkSession::confirm_redaction_replacement(
  self : PdfSdkSession,
  redaction_id : UInt64,
  host_replacement_ok : Bool,
  host_cleanup_ok : Bool,
) -> Result[Unit, @model.PdfError] {
  try {
    self.ensure_open()
    match self.redaction_phase {
      ReplacedAwaitingCleanup(redaction_id=rid, reason~) =>
        if redaction_id != rid {
          return Err(
            @model.InvalidTarget(
              reason="unknown or mismatched redaction_id awaiting cleanup: \{redaction_id} (expected \{rid})",
            ),
          )
        } else if host_replacement_ok && host_cleanup_ok {
          self.redaction_phase = Idle
          return Ok(())
        } else {
          return Err(@model.IoError(reason~))
        }
      ReplacementFailed(reason~) => return Err(@model.IoError(reason~))
      Idle =>
        return Err(
          @model.InvalidTarget(
            reason="unknown or already finalized redaction_id: \{redaction_id}",
          ),
        )
      Pending(pending) => {
        if pending.redaction_id != redaction_id {
          return Err(
            @model.InvalidTarget(
              reason="unknown or already finalized redaction_id: \{redaction_id}",
            ),
          )
        }
        let cur_source_ver = self.source_version()
        if pending.expected_source_version != cur_source_ver {
          self.redaction_phase = Idle
          return Err(
            @model.VersionMismatch(
              expected=pending.expected_source_version.value(),
              actual=cur_source_ver.value(),
            ),
          )
        }
        let cur_identity = self.editor.snapshot().state_identity()
        if pending.expected_state_identity != cur_identity {
          self.redaction_phase = Idle
          return Err(
            @model.StaleSnapshot(
              reason="pending redaction state identity mismatch: expected \{pending.expected_state_identity.to_string()}, current is \{cur_identity.to_string()}",
            ),
          )
        }
        if !pending.verified_zero_residue {
          self.redaction_phase = ReplacementFailed(
            reason="redaction_residue_unverified",
          )
          return Err(
            @model.RedactionResidueDetected(
              reason="cannot finalize unverified redaction receipt",
            ),
          )
        }
        // Branch A: host failed to replace original file -> keep container & history intact.
        if !host_replacement_ok {
          let reason = "redaction_host_replacement_failed"
          self.redaction_phase = ReplacementFailed(reason~)
          return Err(@model.IoError(reason~))
        }
        // Branch B & C: original file WAS replaced -> irreversibly swap container & cut history.
        let next_src_ver = @base.VersionId::new(cur_source_ver.value() + 1UL)
        let clean_container = @reader.PdfContainer::open_bytes(
          pending.redacted_bytes,
          limits=self.container.limits(),
          source_version=next_src_ver,
          doc_id=self.doc_id().value(),
        )
        let clean_state = clean_container.to_initial_state()
        self.container.clear_caches()
        self.container = clean_container
        self.editor.clear_history(clean_state, origin_digest=self.source_id)
        let snap = self.editor.snapshot()
        // Reset save coordinator in place without resetting its monotonic request_seq high-water mark.
        self.coordinator.reset_for_replacement(
          source_version=next_src_ver.value(),
          version_id=snap.version_id(),
          content_revision=snap.content_revision(),
          state_identity=snap.state_identity(),
        )
        self.last_save_metrics = None
        if !host_cleanup_ok {
          let reason = "redaction_host_cleanup_failed"
          self.redaction_phase = ReplacedAwaitingCleanup(
            redaction_id=pending.redaction_id,
            reason~,
          )
          return Err(@model.IoError(reason~))
        }
        self.redaction_phase = Idle
        Ok(())
      }
    }
  } catch {
    err => Err(err)
  }
}
