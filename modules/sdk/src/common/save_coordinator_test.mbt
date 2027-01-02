///|
/// Black-box G02 / P58.2C contract tests for `wasmoffice/sdk/common`.

///|
fn make_bytes(s : String) -> Bytes {
  Bytes::makei(s.length(), i => s.code_unit_at(i).to_int().to_byte())
}

///|
fn open_test_session() -> (
  @base.DocumentId,
  @transaction.DomainSession[String, String],
) raise @base.CoreError {
  let doc_id = @base.DocumentId::new(42UL)
  let session : @transaction.DomainSession[String, String] = @transaction.DomainSession::new(
    doc_id~,
    origin_digest="sha256:fixture-origin",
    initial_state="alpha",
    initial_state_digest="text:alpha",
  )
  (doc_id, session)
}

///|
fn test_budget() -> @base.Budget raise @base.CoreError {
  @base.Budget::new(
    max_ops=16,
    max_nodes=128,
    max_bytes=1024 * 1024,
    max_resources=32,
  )
}

///|
fn edit_first_block(
  session : @transaction.DomainSession[String, String],
  text : String,
) -> @transaction.DomainSnapshot[String] raise @base.CoreError {
  let cancel = @base.CancellationToken::new()
  let outcome = session.commit(
    permissions=@base.PermissionSet::all(),
    budget=test_budget(),
    cancel~,
    (_state, _crev, _usage, _tok) => {
      @transaction.DomainDraft::new(
        next_state=text,
        change=text,
        semantic_delta_digest="content:\{text}",
        mutates_content=true,
      )
    },
  )
  outcome.snapshot()
}

///|
fn set_caret(
  session : @transaction.DomainSession[String, String],
  offset : Int32,
) -> @transaction.DomainSnapshot[String] raise @base.CoreError {
  let cancel = @base.CancellationToken::new()
  let outcome = session.commit(
    permissions=@base.PermissionSet::all(),
    budget=test_budget(),
    cancel~,
    (state, _crev, _usage, _tok) => {
      @transaction.DomainDraft::new(
        next_state=state,
        change="sel:\{offset}",
        semantic_delta_digest="selection:\{offset}",
        mutates_content=false,
      )
    },
  )
  outcome.snapshot()
}

///|
fn receipt_for(
  req : @common.SaveRequest,
  outcome : @common.SaveOutcome,
  doc_id? : @base.DocumentId,
  source_id? : String,
  target? : @common.SaveTarget,
  version_id? : @base.VersionId,
  content_hash? : String,
) -> @common.SaveReceipt {
  @common.SaveReceipt::new(
    request_seq=req.request_seq(),
    doc_id=match doc_id {
      Some(v) => v
      None => req.doc_id()
    },
    source_id=match source_id {
      Some(v) => v
      None => req.source_id()
    },
    target=match target {
      Some(v) => v
      None => req.target()
    },
    version_id=match version_id {
      Some(v) => v
      None => req.version_id()
    },
    content_hash=match content_hash {
      Some(v) => v
      None => req.content_hash()
    },
    outcome~,
  )
}

///|
test "P58.2C G02 rejects late V1, wrong target, copy, failures, and spoofs until V2 confirmed" {
  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  let coord = @common.SaveCoordinator::new(
    doc_id~,
    source_id="src-docx-1",
    source_version=7UL,
    primary_target_id="main.docx",
    initial_version=v0.version_id(),
    initial_content_revision=v0.content_revision(),
    initial_state_identity=v0.state_identity(),
  )
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)
  assert_eq(coord.pending_request_count(), 0)
  assert_false(coord.is_closed())
  assert_eq(coord.doc_id(), doc_id)
  assert_eq(coord.source_id(), "src-docx-1")
  assert_eq(coord.source_version(), 7UL)
  assert_eq(coord.primary_target_id(), "main.docx")

  // Edit V1 and prepare save; output bytes alone must not clear dirty state.
  let v1 = edit_first_block(session, "v1-text")
  coord.on_document_changed(
    version_id=v1.version_id(),
    content_revision=v1.content_revision(),
    state_identity=v1.state_identity(),
  )
  assert_true(coord.is_dirty())
  let cancel = @base.CancellationToken::new()
  let v1_bytes = make_bytes("PK-v1-document")
  let req_v1 = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=v1_bytes,
    current_source_version=7UL,
    cancel~,
  )
  assert_eq(req_v1.request_seq(), 1UL)
  assert_eq(req_v1.doc_id(), doc_id)
  assert_eq(req_v1.source_id(), "src-docx-1")
  assert_eq(req_v1.source_version(), 7UL)
  assert_eq(req_v1.target(), @common.Primary("main.docx"))
  assert_eq(req_v1.version_id(), v1.version_id())
  assert_eq(req_v1.content_revision(), v1.content_revision())
  assert_eq(req_v1.state_identity(), v1.state_identity())
  assert_eq(req_v1.output_bytes(), v1_bytes)
  assert_eq(req_v1.byte_length(), v1_bytes.length())
  assert_true(req_v1.content_hash().has_prefix("sha256:"))
  assert_true(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)
  assert_eq(coord.pending_request_count(), 1)

  // Save-as copy while V1 is edited must never clear dirty or update primary version.
  let req_copy = coord.prepare_save(
    target=@common.Copy("copy.docx"),
    output_bytes=v1_bytes,
    current_source_version=7UL,
    cancel~,
  )
  assert_eq(req_copy.request_seq(), 2UL)
  assert_eq(req_copy.target().target_id(), "copy.docx")
  assert_eq(coord.pending_request_count(), 2)

  // Edit V2 while V1 save and copy save are still in flight.
  let v2 = edit_first_block(session, "v2-text")
  coord.on_document_changed(
    version_id=v2.version_id(),
    content_revision=v2.content_revision(),
    state_identity=v2.state_identity(),
  )
  assert_true(coord.is_dirty())

  // 1. Late V1 Confirmed receipt advances last_confirmed_version to V1, keeps dirty true.
  let late_v1 = coord.acknowledge_save(receipt_for(req_v1, @common.Confirmed))
  assert_eq(
    late_v1,
    @common.StillDirty(reason="newer edits remain unconfirmed"),
  )
  assert_eq(coord.last_confirmed_version(), Some(v1.version_id()))
  assert_eq(
    coord.last_confirmed_content_revision(),
    Some(v1.content_revision()),
  )
  assert_eq(coord.last_confirmed_state_identity(), Some(v1.state_identity()))
  assert_eq(coord.highest_confirmed_seq(), 1UL)
  assert_true(coord.is_dirty())
  assert_eq(coord.pending_request_count(), 1)

  // 2. Save-as copy Confirmed leaves primary last_confirmed_version at V1 and dirty true.
  let copy_ack = coord.acknowledge_save(
    receipt_for(req_copy, @common.Confirmed),
  )
  assert_eq(
    copy_ack,
    @common.StillDirty(reason="copy save does not confirm primary target"),
  )
  assert_eq(coord.last_confirmed_version(), Some(v1.version_id()))
  assert_eq(coord.highest_confirmed_seq(), 1UL)
  assert_true(coord.is_dirty())
  assert_eq(coord.pending_request_count(), 0)

  // 3. Failed("disk full") on V2 cleans pending and keeps dirty true.
  let v2_bytes = make_bytes("PK-v2-document-payload")
  let req_v2_fail = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=v2_bytes,
    current_source_version=7UL,
    cancel~,
  )
  assert_not_eq(req_v2_fail.content_hash(), req_v1.content_hash())
  let fail_ack = coord.acknowledge_save(
    receipt_for(req_v2_fail, @common.Failed(reason="disk full")),
  )
  assert_eq(fail_ack, @common.StillDirty(reason="save failed: disk full"))
  assert_eq(coord.last_confirmed_version(), Some(v1.version_id()))
  assert_true(coord.is_dirty())
  assert_eq(coord.pending_request_count(), 0)

  // 4. Cancelled("user aborted") on V2 cleans pending and keeps dirty true.
  let req_v2_cancel = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=v2_bytes,
    current_source_version=7UL,
    cancel~,
  )
  let cancel_ack = coord.acknowledge_save(
    receipt_for(req_v2_cancel, @common.Cancelled(reason="user aborted")),
  )
  assert_eq(
    cancel_ack,
    @common.StillDirty(reason="save cancelled: user aborted"),
  )
  assert_eq(coord.last_confirmed_version(), Some(v1.version_id()))
  assert_true(coord.is_dirty())
  assert_eq(coord.pending_request_count(), 0)

  // 5. StreamIncomplete(100, 500) on V2 cleans pending and keeps dirty true.
  let req_v2_partial = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=v2_bytes,
    current_source_version=7UL,
    cancel~,
  )
  let partial_ack = coord.acknowledge_save(
    receipt_for(
      req_v2_partial,
      @common.StreamIncomplete(bytes_written=100, total_bytes=500),
    ),
  )
  assert_eq(
    partial_ack,
    @common.StillDirty(reason="save stream incomplete: 100/500 bytes"),
  )
  assert_eq(coord.last_confirmed_version(), Some(v1.version_id()))
  assert_true(coord.is_dirty())
  assert_eq(coord.pending_request_count(), 0)

  // 6. Prepare final V2 save, then inject wrong target and spoofed receipts.
  let req_v2 = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=v2_bytes,
    current_source_version=7UL,
    cancel~,
  )
  assert_eq(coord.pending_request_count(), 1)
  let wrong_target = coord.acknowledge_save(
    receipt_for(req_v2, @common.Confirmed, target=@common.Primary("other.docx")),
  )
  assert_eq(wrong_target, @common.Ignored(reason="receipt target mismatch"))
  let wrong_hash = coord.acknowledge_save(
    receipt_for(req_v2, @common.Confirmed, content_hash="sha256:0000"),
  )
  assert_eq(wrong_hash, @common.Ignored(reason="receipt content_hash mismatch"))
  let wrong_doc = coord.acknowledge_save(
    receipt_for(req_v2, @common.Confirmed, doc_id=@base.DocumentId::new(999UL)),
  )
  assert_eq(wrong_doc, @common.Ignored(reason="receipt doc_id mismatch"))
  let wrong_src = coord.acknowledge_save(
    receipt_for(req_v2, @common.Confirmed, source_id="src-other"),
  )
  assert_eq(wrong_src, @common.Ignored(reason="receipt source_id mismatch"))
  let wrong_ver = coord.acknowledge_save(
    receipt_for(req_v2, @common.Confirmed, version_id=v1.version_id()),
  )
  assert_eq(wrong_ver, @common.Ignored(reason="receipt version_id mismatch"))
  let spoofed_fail = coord.acknowledge_save(
    receipt_for(
      req_v2,
      @common.Failed(reason="spoof"),
      content_hash="sha256:dead",
    ),
  )
  assert_eq(
    spoofed_fail,
    @common.Ignored(reason="receipt content_hash mismatch"),
  )
  // None of the spoofed receipts consumed req_v2 or altered dirty/confirmed state.
  assert_eq(coord.pending_request_count(), 1)
  assert_true(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), Some(v1.version_id()))

  // 7. Source version drift rejects prepare_save with VersionMismatch.
  try
    ignore(
      coord.prepare_save(
        target=@common.Primary("main.docx"),
        output_bytes=v2_bytes,
        current_source_version=8UL,
        cancel~,
      ),
    )
  catch {
    @base.VersionMismatch(..) => ()
    err => fail("expected VersionMismatch, got \{Repr(err)}")
  } noraise {
    _ => fail("expected VersionMismatch on source version drift")
  }
  assert_eq(coord.pending_request_count(), 1)

  // 8. Selection-only commit after preparing V2 preserves dirty clearing on V2 confirm.
  let v2_sel = set_caret(session, 2)
  assert_eq(v2_sel.content_revision(), v2.content_revision())
  coord.on_document_changed(
    version_id=v2_sel.version_id(),
    content_revision=v2_sel.content_revision(),
    state_identity=v2_sel.state_identity(),
  )
  assert_true(coord.is_dirty())

  // Finally confirm primary target V2.
  let final_ack = coord.acknowledge_save(receipt_for(req_v2, @common.Confirmed))
  assert_eq(final_ack, @common.DirtyCleared)
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), Some(v2.version_id()))
  assert_eq(coord.highest_confirmed_seq(), req_v2.request_seq())
  assert_eq(coord.pending_request_count(), 0)

  // Duplicate replay of settled receipt is ignored without changing state.
  let dup_ack = coord.acknowledge_save(receipt_for(req_v2, @common.Confirmed))
  assert_eq(
    dup_ack,
    @common.Ignored(reason="unknown or already settled save request"),
  )
  assert_false(coord.is_dirty())
}

///|
test "selection-only change and undo accurately drive dirty state" {
  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  let coord = @common.SaveCoordinator::new(
    doc_id~,
    source_id="src-xlsx-1",
    source_version=1UL,
    primary_target_id="book.xlsx",
    initial_version=v0.version_id(),
    initial_content_revision=v0.content_revision(),
    initial_state_identity=v0.state_identity(),
  )
  assert_false(coord.is_dirty())

  // Selection change on clean doc keeps is_dirty() == false.
  let sel0 = set_caret(session, 1)
  coord.on_document_changed(
    version_id=sel0.version_id(),
    content_revision=sel0.content_revision(),
    state_identity=sel0.state_identity(),
  )
  assert_false(coord.is_dirty())

  // Content edit marks dirty; undo back to sel0 clears dirty; redo marks dirty.
  let v1 = edit_first_block(session, "edited")
  coord.on_document_changed(
    version_id=v1.version_id(),
    content_revision=v1.content_revision(),
    state_identity=v1.state_identity(),
  )
  assert_true(coord.is_dirty())
  let sel1 = set_caret(session, 3)
  coord.on_document_changed(
    version_id=sel1.version_id(),
    content_revision=sel1.content_revision(),
    state_identity=sel1.state_identity(),
  )
  assert_true(coord.is_dirty())
  let back_to_v1 = session.undo().unwrap()
  let back_to_sel0 = session.undo().unwrap()
  assert_eq(back_to_v1.content_revision(), v1.content_revision())
  coord.on_document_changed(
    version_id=back_to_sel0.version_id(),
    content_revision=back_to_sel0.content_revision(),
    state_identity=back_to_sel0.state_identity(),
  )
  assert_false(coord.is_dirty())

  // Confirm V1; then undoing back to V0 makes doc dirty relative to confirmed V1.
  let redone_v1 = session.redo().unwrap()
  coord.on_document_changed(
    version_id=redone_v1.version_id(),
    content_revision=redone_v1.content_revision(),
    state_identity=redone_v1.state_identity(),
  )
  let cancel = @base.CancellationToken::new()
  let req_v1 = coord.prepare_save(
    target=@common.Primary("book.xlsx"),
    output_bytes=make_bytes("xlsx-v1"),
    current_source_version=1UL,
    cancel~,
  )
  assert_eq(
    coord.acknowledge_save(receipt_for(req_v1, @common.Confirmed)),
    @common.DirtyCleared,
  )
  assert_false(coord.is_dirty())
  let undone_v0 = session.undo().unwrap()
  coord.on_document_changed(
    version_id=undone_v0.version_id(),
    content_revision=undone_v0.content_revision(),
    state_identity=undone_v0.state_identity(),
  )
  assert_true(coord.is_dirty())
}

///|
test "out-of-order confirmation, cancel_save, budget, cancellation, and close cleanup" {
  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  let coord = @common.SaveCoordinator::new(
    doc_id~,
    source_id="src-order",
    source_version=3UL,
    primary_target_id="doc.docx",
    initial_version=v0.version_id(),
    initial_content_revision=v0.content_revision(),
    initial_state_identity=v0.state_identity(),
    max_pending_requests=2,
  )
  let cancel = @base.CancellationToken::new()
  let v1 = edit_first_block(session, "one")
  coord.on_document_changed(
    version_id=v1.version_id(),
    content_revision=v1.content_revision(),
    state_identity=v1.state_identity(),
  )
  let req1 = coord.prepare_save(
    target=@common.Primary("doc.docx"),
    output_bytes=make_bytes("one"),
    current_source_version=3UL,
    cancel~,
  )
  let v2 = edit_first_block(session, "two")
  coord.on_document_changed(
    version_id=v2.version_id(),
    content_revision=v2.content_revision(),
    state_identity=v2.state_identity(),
  )
  let req2 = coord.prepare_save(
    target=@common.Primary("doc.docx"),
    output_bytes=make_bytes("two"),
    current_source_version=3UL,
    cancel~,
  )

  // Pending budget of 2 blocks a 3rd concurrent request.
  try
    ignore(
      coord.prepare_save(
        target=@common.Copy("extra.docx"),
        output_bytes=make_bytes("two"),
        current_source_version=3UL,
        cancel~,
      ),
    )
  catch {
    @base.BudgetExceeded(kind~, actual~, limit~) => {
      assert_eq(kind, "pending_save_requests")
      assert_eq(actual, 3)
      assert_eq(limit, 2)
    }
    err => fail("expected BudgetExceeded, got \{Repr(err)}")
  } noraise {
    _ => fail("expected budget rejection")
  }

  // Confirm seq 2 BEFORE seq 1; delayed seq 1 must not rewind last_confirmed_version.
  assert_eq(
    coord.acknowledge_save(receipt_for(req2, @common.Confirmed)),
    @common.DirtyCleared,
  )
  assert_eq(
    coord.acknowledge_save(receipt_for(req1, @common.Confirmed)),
    @common.Ignored(reason="superseded by newer confirmed save"),
  )
  assert_eq(coord.last_confirmed_version(), Some(v2.version_id()))
  assert_eq(coord.highest_confirmed_seq(), req2.request_seq())
  assert_false(coord.is_dirty())

  // Pre-cancelled token and mismatched primary target reject without leaking pending slots.
  let cancelled = @base.CancellationToken::new()
  cancelled.cancel(reason="aborted before write")
  try
    ignore(
      coord.prepare_save(
        target=@common.Primary("doc.docx"),
        output_bytes=make_bytes("two"),
        current_source_version=3UL,
        cancel=cancelled,
      ),
    )
  catch {
    @base.Cancelled(reason~) => assert_eq(reason, "aborted before write")
    err => fail("expected Cancelled, got \{Repr(err)}")
  } noraise {
    _ => fail("expected Cancelled error")
  }
  try
    ignore(
      coord.prepare_save(
        target=@common.Primary("wrong.docx"),
        output_bytes=make_bytes("two"),
        current_source_version=3UL,
        cancel~,
      ),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidTarget for mismatched primary target")
  }
  assert_eq(coord.pending_request_count(), 0)

  // cancel_save cleans up pending request cleanly.
  let req3 = coord.prepare_save(
    target=@common.Primary("doc.docx"),
    output_bytes=make_bytes("two"),
    current_source_version=3UL,
    cancel~,
  )
  assert_eq(coord.pending_request_count(), 1)
  assert_true(coord.cancel_save(req3.request_seq()))
  assert_false(coord.cancel_save(req3.request_seq()))
  assert_eq(coord.pending_request_count(), 0)

  // close() drops all remaining pending requests and rejects subsequent calls.
  let req4 = coord.prepare_save(
    target=@common.Primary("doc.docx"),
    output_bytes=make_bytes("two"),
    current_source_version=3UL,
    cancel~,
  )
  assert_eq(coord.pending_request_count(), 1)
  coord.close()
  coord.close()
  assert_true(coord.is_closed())
  assert_eq(coord.pending_request_count(), 0)
  assert_false(coord.cancel_save(req4.request_seq()))
  try
    ignore(
      coord.prepare_save(
        target=@common.Primary("doc.docx"),
        output_bytes=make_bytes("two"),
        current_source_version=3UL,
        cancel~,
      ),
    )
  catch {
    @base.ClosedSession(..) => ()
    err => fail("expected ClosedSession, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed error on prepare_save")
  }
  try
    ignore(coord.acknowledge_save(receipt_for(req4, @common.Confirmed)))
  catch {
    @base.ClosedSession(..) => ()
    err => fail("expected ClosedSession, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed error on acknowledge_save")
  }
}

///|
test "ReadTelemetry and SaveCoordinator constructor validation enforce invariants" {
  let zero = @common.ReadTelemetry::zero()
  assert_eq(zero.first_readable_bytes(), 0)
  assert_eq(zero.editable_bytes(), 0)
  assert_eq(zero.pre_save_bytes(), 0)
  assert_eq(zero.parsed_xml_parts(), 0)
  assert_eq(zero.serialized_xml_parts(), 0)
  assert_eq(zero.storage_api_calls(), 0)
  assert_eq(zero.fs_api_calls(), 0)
  assert_eq(zero.recovery_probe_calls(), 0)

  let ok = @common.ReadTelemetry::new(
    first_readable_bytes=120,
    editable_bytes=240,
    pre_save_bytes=360,
    parsed_xml_parts=2,
    serialized_xml_parts=1,
  )
  assert_eq(ok.first_readable_bytes(), 120)
  assert_eq(ok.editable_bytes(), 240)
  assert_eq(ok.pre_save_bytes(), 360)
  assert_eq(ok.parsed_xml_parts(), 2)
  assert_eq(ok.serialized_xml_parts(), 1)
  assert_eq(ok.storage_api_calls(), 0)
  assert_eq(ok.fs_api_calls(), 0)
  assert_eq(ok.recovery_probe_calls(), 0)

  try
    ignore(
      @common.ReadTelemetry::new(
        first_readable_bytes=1,
        editable_bytes=1,
        pre_save_bytes=1,
        parsed_xml_parts=1,
        serialized_xml_parts=1,
        storage_api_calls=1,
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation, got \{Repr(err)}")
  } noraise {
    _ => fail("expected non-zero storage_api_calls rejection")
  }
  try
    ignore(
      @common.ReadTelemetry::new(
        first_readable_bytes=1,
        editable_bytes=1,
        pre_save_bytes=1,
        parsed_xml_parts=1,
        serialized_xml_parts=1,
        fs_api_calls=1,
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation, got \{Repr(err)}")
  } noraise {
    _ => fail("expected non-zero fs_api_calls rejection")
  }
  try
    ignore(
      @common.ReadTelemetry::new(
        first_readable_bytes=1,
        editable_bytes=1,
        pre_save_bytes=1,
        parsed_xml_parts=1,
        serialized_xml_parts=1,
        recovery_probe_calls=1,
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation, got \{Repr(err)}")
  } noraise {
    _ => fail("expected non-zero recovery_probe_calls rejection")
  }
  try
    ignore(
      @common.ReadTelemetry::new(
        first_readable_bytes=-1,
        editable_bytes=0,
        pre_save_bytes=0,
        parsed_xml_parts=0,
        serialized_xml_parts=0,
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation, got \{Repr(err)}")
  } noraise {
    _ => fail("expected negative metric rejection")
  }

  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  try
    ignore(
      @common.SaveCoordinator::new(
        doc_id~,
        source_id="",
        source_version=1UL,
        primary_target_id="main.docx",
        initial_version=v0.version_id(),
        initial_content_revision=v0.content_revision(),
        initial_state_identity=v0.state_identity(),
      ),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected empty source_id rejection")
  }
  try
    ignore(
      @common.SaveCoordinator::new(
        doc_id~,
        source_id="src",
        source_version=1UL,
        primary_target_id="",
        initial_version=v0.version_id(),
        initial_content_revision=v0.content_revision(),
        initial_state_identity=v0.state_identity(),
      ),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected empty primary_target_id rejection")
  }
  try
    ignore(
      @common.SaveCoordinator::new(
        doc_id~,
        source_id="src",
        source_version=1UL,
        primary_target_id="main.docx",
        initial_version=v0.version_id(),
        initial_content_revision=v0.content_revision(),
        initial_state_identity=v0.state_identity(),
        max_pending_requests=0,
      ),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected non-positive max_pending_requests rejection")
  }
}

///|
test "superseded primary non-confirmed receipts are ignored regardless of outcome" {
  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  let coord = @common.SaveCoordinator::new(
    doc_id~,
    source_id="src-superseded",
    source_version=5UL,
    primary_target_id="main.docx",
    initial_version=v0.version_id(),
    initial_content_revision=v0.content_revision(),
    initial_state_identity=v0.state_identity(),
    max_pending_requests=4,
  )
  let cancel = @base.CancellationToken::new()
  let v1 = edit_first_block(session, "v1")
  coord.on_document_changed(
    version_id=v1.version_id(),
    content_revision=v1.content_revision(),
    state_identity=v1.state_identity(),
  )
  let req_v1_fail = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=make_bytes("v1"),
    current_source_version=5UL,
    cancel~,
  )
  let req_v1_cancel = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=make_bytes("v1"),
    current_source_version=5UL,
    cancel~,
  )
  let req_v1_partial = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=make_bytes("v1"),
    current_source_version=5UL,
    cancel~,
  )
  let v2 = edit_first_block(session, "v2")
  coord.on_document_changed(
    version_id=v2.version_id(),
    content_revision=v2.content_revision(),
    state_identity=v2.state_identity(),
  )
  let req_v2 = coord.prepare_save(
    target=@common.Primary("main.docx"),
    output_bytes=make_bytes("v2"),
    current_source_version=5UL,
    cancel~,
  )
  assert_eq(coord.pending_request_count(), 4)
  assert_eq(
    coord.acknowledge_save(receipt_for(req_v2, @common.Confirmed)),
    @common.DirtyCleared,
  )
  assert_false(coord.is_dirty())
  assert_eq(coord.highest_confirmed_seq(), req_v2.request_seq())

  assert_eq(
    coord.acknowledge_save(
      receipt_for(req_v1_fail, @common.Failed(reason="disk full")),
    ),
    @common.Ignored(reason="superseded by newer confirmed save"),
  )
  assert_eq(
    coord.acknowledge_save(
      receipt_for(req_v1_cancel, @common.Cancelled(reason="user aborted")),
    ),
    @common.Ignored(reason="superseded by newer confirmed save"),
  )
  assert_eq(
    coord.acknowledge_save(
      receipt_for(
        req_v1_partial,
        @common.StreamIncomplete(bytes_written=1, total_bytes=2),
      ),
    ),
    @common.Ignored(reason="superseded by newer confirmed save"),
  )
  assert_eq(coord.pending_request_count(), 0)
  assert_eq(coord.last_confirmed_version(), Some(v2.version_id()))
  assert_false(coord.is_dirty())
}

///|
test "clean document copy and non-confirmed receipts return RemainsClean" {
  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  let coord = @common.SaveCoordinator::new(
    doc_id~,
    source_id="src-clean",
    source_version=2UL,
    primary_target_id="clean.docx",
    initial_version=v0.version_id(),
    initial_content_revision=v0.content_revision(),
    initial_state_identity=v0.state_identity(),
  )
  let cancel = @base.CancellationToken::new()
  let bytes = make_bytes("clean-bytes")
  assert_false(coord.is_dirty())

  let req_copy = coord.prepare_save(
    target=@common.Copy("clean-copy.docx"),
    output_bytes=bytes,
    current_source_version=2UL,
    cancel~,
  )
  assert_eq(
    coord.acknowledge_save(receipt_for(req_copy, @common.Confirmed)),
    @common.RemainsClean(reason="copy save does not confirm primary target"),
  )
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)

  let req_fail = coord.prepare_save(
    target=@common.Primary("clean.docx"),
    output_bytes=bytes,
    current_source_version=2UL,
    cancel~,
  )
  assert_eq(
    coord.acknowledge_save(
      receipt_for(req_fail, @common.Failed(reason="disk full")),
    ),
    @common.RemainsClean(reason="save failed: disk full"),
  )
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)

  let req_cancel = coord.prepare_save(
    target=@common.Primary("clean.docx"),
    output_bytes=bytes,
    current_source_version=2UL,
    cancel~,
  )
  assert_eq(
    coord.acknowledge_save(
      receipt_for(req_cancel, @common.Cancelled(reason="aborted")),
    ),
    @common.RemainsClean(reason="save cancelled: aborted"),
  )
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)

  let req_partial = coord.prepare_save(
    target=@common.Primary("clean.docx"),
    output_bytes=bytes,
    current_source_version=2UL,
    cancel~,
  )
  assert_eq(
    coord.acknowledge_save(
      receipt_for(
        req_partial,
        @common.StreamIncomplete(bytes_written=5, total_bytes=10),
      ),
    ),
    @common.RemainsClean(reason="save stream incomplete: 5/10 bytes"),
  )
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)
  assert_eq(coord.pending_request_count(), 0)
}

///|
test "P0-02 reset_for_replacement invalidates old receipts and preserves monotonic request_seq" {
  let (doc_id, session) = open_test_session()
  let v0 = session.snapshot()
  let coord = @common.SaveCoordinator::new(
    doc_id~,
    source_id="src-pdf-replace",
    source_version=42UL,
    primary_target_id="main.pdf",
    initial_version=v0.version_id(),
    initial_content_revision=v0.content_revision(),
    initial_state_identity=v0.state_identity(),
  )
  let cancel = @base.CancellationToken::new()
  let v1 = edit_first_block(session, "before-redaction")
  coord.on_document_changed(
    version_id=v1.version_id(),
    content_revision=v1.content_revision(),
    state_identity=v1.state_identity(),
  )
  let req1 = coord.prepare_save(
    target=@common.Primary("main.pdf"),
    output_bytes=make_bytes("pre-redaction"),
    current_source_version=42UL,
    cancel~,
  )
  assert_eq(req1.request_seq(), 1UL)
  assert_eq(coord.pending_request_count(), 1)
  assert_true(coord.is_dirty())

  // Simulate confirmed redaction replacement with a fresh DomainSession baseline.
  let (_, fresh_session) = open_test_session()
  let fresh_v0 = fresh_session.snapshot()
  coord.reset_for_replacement(
    source_version=43UL,
    version_id=fresh_v0.version_id(),
    content_revision=fresh_v0.content_revision(),
    state_identity=fresh_v0.state_identity(),
  )
  assert_eq(coord.source_version(), 43UL)
  assert_eq(coord.pending_request_count(), 0)
  assert_false(coord.is_dirty())
  assert_eq(coord.last_confirmed_version(), None)

  // Post-replacement edit + save MUST get request_seq == 2UL (never reused 1UL).
  let fresh_v1 = edit_first_block(fresh_session, "after-redaction")
  coord.on_document_changed(
    version_id=fresh_v1.version_id(),
    content_revision=fresh_v1.content_revision(),
    state_identity=fresh_v1.state_identity(),
  )
  assert_true(coord.is_dirty())
  let req2 = coord.prepare_save(
    target=@common.Primary("main.pdf"),
    output_bytes=make_bytes("post-redaction"),
    current_source_version=43UL,
    cancel~,
  )
  assert_eq(req2.request_seq(), 2UL)
  assert_eq(coord.pending_request_count(), 1)

  // Old receipt 1 MUST be Ignored and MUST NOT clear pending request 2 or dirty state.
  let old_ack = coord.acknowledge_save(receipt_for(req1, @common.Confirmed))
  assert_eq(
    old_ack,
    @common.Ignored(reason="unknown or already settled save request"),
  )
  assert_eq(coord.pending_request_count(), 1)
  assert_true(coord.is_dirty())

  // Confirming request 2 clears dirty state cleanly.
  assert_eq(
    coord.acknowledge_save(receipt_for(req2, @common.Confirmed)),
    @common.DirtyCleared,
  )
  assert_eq(coord.pending_request_count(), 0)
  assert_false(coord.is_dirty())
  assert_eq(coord.highest_confirmed_seq(), 2UL)
}
