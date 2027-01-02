///|
/// White-box verification of P0-01 defense-in-depth source_version and
/// state_identity re-verification inside `confirm_redaction_replacement`.

///|
fn wb_minimal_redaction_pdf() -> Bytes {
  let content = "BT /F1 12 Tf 72 720 Td (KEEP_WB) Tj 0 -20 Td (SECRET_WB) Tj ET"
  let objs : Array[(Int32, String)] = [
    (1, "<< /Type /Catalog /Pages 2 0 R >>"),
    (
      2, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>",
    ),
    (3, "<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>"),
    (4, "<< /Length \{content.length()} >>\nstream\n\{content}\nendstream"),
  ]
  let buf : Array[Byte] = []
  let push_s = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s.code_unit_at(i).to_int().to_byte())
    }
  }
  push_s("%PDF-1.7\n")
  let offsets : Array[Int32] = []
  for pair in objs {
    offsets.push(buf.length())
    push_s("\{pair.0} 0 obj\n\{pair.1}\nendobj\n")
  }
  let xref_off = buf.length()
  push_s("xref\n0 \{objs.length() + 1}\n0000000000 65535 f \n")
  for off in offsets {
    let s = off.to_string()
    let pad = "0".repeat(10 - s.length())
    push_s("\{pad}\{s} 00000 n \n")
  }
  push_s(
    "trailer\n<< /Size \{objs.length() + 1} /Root 1 0 R >>\nstartxref\n\{xref_off}\n%%EOF\n",
  )
  Bytes::from_array(buf[:])
}

///|
test "P0-01 wb: confirm_redaction_replacement detects source_version and state_identity drift" {
  let pdf = wb_minimal_redaction_pdf()
  let targets = [
    @model.TextMarker(page_index=0, secret_text="SECRET_WB", rect=None),
  ]

  // 1. State identity drift -> StaleSnapshot without cutting history.
  let s1 = PdfSdkSession::open_bytes(pdf, source_version=7UL)
  let p0 = s1.page_at(0).unwrap().page_id
  ignore(s1.rotate_page(p0, 90))
  let r1 = match s1.apply_redactions(targets) {
    Ok(r) => r
    Err(e) => fail("apply_redactions failed: \{e.message()}")
  }
  // Bypass public freeze via internal editor to verify defense-in-depth re-check.
  ignore(s1.editor.rotate_page(p0, 180))
  guard s1.confirm_redaction_replacement(r1.redaction_id, true, true)
    is Err(@model.StaleSnapshot(..)) else {
    fail("expected StaleSnapshot on state identity drift")
  }
  assert_true(s1.can_undo())
  assert_eq(s1.source_version().value(), 7UL)
  assert_eq(s1.pending_redaction_id(), None)

  // 2. Source version drift -> VersionMismatch without cutting history.
  let s2 = PdfSdkSession::open_bytes(pdf, source_version=7UL)
  let p0_2 = s2.page_at(0).unwrap().page_id
  ignore(s2.rotate_page(p0_2, 90))
  let r2 = match s2.apply_redactions(targets) {
    Ok(r) => r
    Err(e) => fail("apply_redactions failed: \{e.message()}")
  }
  guard s2.redaction_phase is Pending(p) else {
    fail("expected Pending redaction phase")
  }
  s2.redaction_phase = Pending({
    ..p,
    expected_source_version: @base.VersionId::new(99UL),
  })
  guard s2.confirm_redaction_replacement(r2.redaction_id, true, true)
    is Err(@model.VersionMismatch(expected=99UL, actual=7UL)) else {
    fail("expected VersionMismatch on source version drift")
  }
  assert_true(s2.can_undo())
  assert_eq(s2.source_version().value(), 7UL)
  assert_eq(s2.pending_redaction_id(), None)
}

///|
fn wb_assert_cleanup_frozen(
  action : () -> Unit raise @model.PdfError,
  label : String,
) -> Unit raise {
  let res : Result[Unit, @model.PdfError] = try {
    action()
    Ok(())
  } catch {
    e => Err(e)
  }
  guard res is Err(@model.IoError(reason="redaction_host_cleanup_failed")) else {
    fail("expected IoError(redaction_host_cleanup_failed) for \{label}")
  }
}

///|
test "P0-09 wb: RedactionPhase state machine Branch A, Branch B freeze/recovery, and zero-residue post-save" {
  let pdf = wb_minimal_redaction_pdf()
  let targets = [
    @model.TextMarker(page_index=0, secret_text="SECRET_WB", rect=None),
  ]
  let s = PdfSdkSession::open_bytes(
    pdf,
    source_id="p09-wb.pdf",
    source_version=42UL,
  )
  let p0 = s.page_at(0).unwrap().page_id
  ignore(s.rotate_page(p0, 90))
  assert_true(s.can_undo())
  let r1 = s.apply_redactions(targets).unwrap()

  // Branch A: host_replacement_ok=false -> original preserved, silent replay blocked, fresh apply works.
  assert_eq(
    s.confirm_redaction_replacement(r1.redaction_id, false, true),
    Err(@model.IoError(reason="redaction_host_replacement_failed")),
  )
  assert_eq(s.redaction_cleanup_failed(), true)
  assert_eq(s.last_redaction_error(), Some("redaction_host_replacement_failed"))
  assert_eq(s.pending_redaction_id(), None)
  assert_eq(s.source_version().value(), 42UL)
  assert_true(s.can_undo())
  assert_eq(
    s.confirm_redaction_replacement(r1.redaction_id, true, true),
    Err(@model.IoError(reason="redaction_host_replacement_failed")),
  )

  // Fresh apply_redactions allowed from ReplacementFailed.
  let r2 = s.apply_redactions(targets).unwrap()
  assert_eq(s.pending_redaction_id(), Some(r2.redaction_id))
  assert_eq(s.redaction_cleanup_failed(), false)

  // Branch B: host_replacement_ok=true, host_cleanup_ok=false -> IMMEDIATE irreversible replacement + freeze!
  assert_eq(
    s.confirm_redaction_replacement(r2.redaction_id, true, false),
    Err(@model.IoError(reason="redaction_host_cleanup_failed")),
  )
  assert_eq(s.redaction_cleanup_failed(), true)
  assert_eq(s.last_redaction_error(), Some("redaction_host_cleanup_failed"))
  assert_eq(s.pending_redaction_id(), Some(r2.redaction_id))
  assert_eq(s.source_version().value(), 43UL)
  assert_eq(s.can_undo(), false)
  assert_eq(s.can_redo(), false)
  assert_eq(s.is_dirty(), false)
  assert_eq(s.export_tx_log().entries.length(), 0)
  // Even live container bytes have ZERO SECRET_WB immediately!
  let live_bytes = s.container.source_bytes()
  let mut has_secret = false
  let needle = b"SECRET_WB"
  for i in 0..<=(live_bytes.length() - needle.length()) {
    let mut m = true
    for j in 0..<needle.length() {
      if live_bytes[i + j] != needle[j] {
        m = false
        break
      }
    }
    if m {
      has_secret = true
      break
    }
  }
  assert_false(has_secret)

  // All mutating, history, cancel, redaction, and save operations are frozen with IoError.
  let p0_clean = s.page_at(0).unwrap().page_id
  let box : @model.PdfRect = { llx: 10.0, lly: 10.0, urx: 40.0, ury: 40.0, }
  wb_assert_cleanup_frozen(() => ignore(s.rotate_page(p0_clean, 180)), "rotate")
  wb_assert_cleanup_frozen(
    () => ignore(s.rotate_page_by(p0_clean, 90)),
    "rotate_by",
  )
  wb_assert_cleanup_frozen(() => ignore(s.reorder_pages([p0_clean])), "reorder")
  wb_assert_cleanup_frozen(() => ignore(s.move_page(p0_clean, 0)), "move")
  wb_assert_cleanup_frozen(
    () => ignore(s.add_annotation(p0_clean, @model.Text, box, "X")),
    "add_annot",
  )
  wb_assert_cleanup_frozen(
    () => {
      ignore(
        s.apply_batch([@edit.SetPageRotation(page_id=p0_clean, rotation=180)]),
      )
    },
    "apply_batch",
  )
  wb_assert_cleanup_frozen(() => ignore(s.undo()), "undo")
  wb_assert_cleanup_frozen(() => ignore(s.redo()), "redo")
  wb_assert_cleanup_frozen(
    () => ignore(s.begin_save(target=@common.Primary(s.primary_target_id()))),
    "begin_save",
  )
  wb_assert_cleanup_frozen(
    () => ignore(s.save_incremental_suffix()),
    "save_suffix",
  )
  wb_assert_cleanup_frozen(
    () => ignore(s.save_incremental_bytes()),
    "save_bytes",
  )
  assert_eq(
    s.apply_redactions(targets),
    Err(@model.IoError(reason="redaction_host_cleanup_failed")),
  )
  assert_eq(
    s.cancel_pending_redaction(r2.redaction_id),
    Err(@model.IoError(reason="redaction_host_cleanup_failed")),
  )
  assert_eq(
    s.confirm_redaction_replacement(r2.redaction_id, true, false),
    Err(@model.IoError(reason="redaction_host_cleanup_failed")),
  )
  assert_eq(
    s.confirm_redaction_replacement(r2.redaction_id, false, true),
    Err(@model.IoError(reason="redaction_host_cleanup_failed")),
  )
  guard s.confirm_redaction_replacement(r2.redaction_id + 1UL, true, true)
    is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for mismatched redaction_id awaiting cleanup")
  }

  // Host completes cleanup -> confirm(r2, true, true) transitions to Idle without re-bumping source_version!
  assert_eq(
    s.confirm_redaction_replacement(r2.redaction_id, true, true),
    Ok(()),
  )
  assert_eq(s.source_version().value(), 43UL)
  assert_eq(s.redaction_cleanup_failed(), false)
  assert_eq(s.last_redaction_error(), None)
  assert_eq(s.pending_redaction_id(), None)

  // Post-cleanup rotate + primary save succeeds and contains ZERO SECRET_WB!
  ignore(s.rotate_page(p0_clean, 180))
  let req = s.begin_save(target=@common.Primary(s.primary_target_id()))
  let saved = req.output_bytes()
  let mut saved_has_secret = false
  for i in 0..<=(saved.length() - needle.length()) {
    let mut m = true
    for j in 0..<needle.length() {
      if saved[i + j] != needle[j] {
        m = false
        break
      }
    }
    if m {
      saved_has_secret = true
      break
    }
  }
  assert_false(saved_has_secret)
}
