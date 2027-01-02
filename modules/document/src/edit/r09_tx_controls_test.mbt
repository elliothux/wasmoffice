///|
/// R09 P58.1 negative-control tests on the real `DocumentSession` /
/// `DomainSession` production transaction path.

///|
fn[T] capture_doc_err(f : () -> T raise @base.CoreError) -> @base.CoreError? {
  try {
    ignore(f())
    None
  } catch {
    e => Some(e)
  }
}

///|
fn assert_snapshot_unchanged(
  session : @edit.DocumentSession,
  before : @transaction.DomainSnapshot[@model.DocumentState],
  before_can_undo : Bool,
  before_can_redo : Bool,
  before_changed : ReadOnlyArray[@base.NodeId],
) -> Unit raise {
  let after = session.snapshot()
  assert_eq(after.doc_id(), before.doc_id())
  assert_eq(after.origin_digest(), before.origin_digest())
  assert_eq(after.version_id(), before.version_id())
  assert_eq(after.revision(), before.revision())
  assert_eq(after.content_revision(), before.content_revision())
  assert_eq(after.state_identity(), before.state_identity())
  assert_eq(
    after.state().dirty_paragraph_count(),
    before.state().dirty_paragraph_count(),
  )
  assert_eq(
    after.state().dirty_paragraph_ids(),
    before.state().dirty_paragraph_ids(),
  )
  assert_eq(session.can_undo(), before_can_undo)
  assert_eq(session.can_redo(), before_can_redo)
  assert_eq(session.last_changed_paragraph_ids(), before_changed)
  let ids = before.state().paragraph_ids()
  assert_eq(after.state().paragraph_ids(), ids)
  for pid in ids {
    let pb = before.state().paragraph_by_id(pid).unwrap()
    let pa = after.state().paragraph_by_id(pid).unwrap()
    assert_eq(pa.text, pb.text)
    assert_eq(pa.dirty, pb.dirty)
    assert_eq(pa.anchors, pb.anchors)
    assert_eq(pa.protected_spans, pb.protected_spans)
  }
}

///|
test "r09 DocumentSession undo-then-branch fork preserves monotonic watermarks and snapshot isolation" {
  let session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(101UL),
    origin_digest="sha256:r09-branch",
    texts=["one", "two", "three"],
  )
  let pids = session.state().paragraph_ids()
  let s0 = session.snapshot()
  ignore(@edit.replace_paragraph_text(session, pids[0], "ONE"))
  let s1 = session.snapshot()
  ignore(@edit.replace_paragraph_text(session, pids[1], "TWO"))
  let s2 = session.snapshot()

  assert_true(s1.version_id() > s0.version_id())
  assert_true(s2.version_id() > s1.version_id())
  assert_true(s2.revision() > s1.revision())
  assert_true(s2.content_revision() > s1.content_revision())
  assert_eq(s2.state().dirty_paragraph_count(), 2)

  // Undo both edits back to the original clean text; version_id and revision keep rising.
  ignore(@edit.undo(session).unwrap())
  let u1 = session.snapshot()
  assert_eq(u1.state().paragraph_by_id(pids[1]).unwrap().text, "two")
  assert_eq(u1.state_identity(), s1.state_identity())
  assert_eq(u1.content_revision(), s1.content_revision())
  assert_true(u1.version_id() > s2.version_id())
  assert_true(u1.revision() > s2.revision())

  ignore(@edit.undo(session).unwrap())
  let u2 = session.snapshot()
  assert_eq(u2.state().paragraph_by_id(pids[0]).unwrap().text, "one")
  assert_eq(u2.state().dirty_paragraph_count(), 0)
  assert_eq(u2.state_identity(), s0.state_identity())
  assert_eq(u2.content_revision(), s0.content_revision())
  assert_true(u2.version_id() > u1.version_id())
  assert_true(u2.revision() > u1.revision())
  assert_eq(session.can_undo(), false)
  assert_eq(session.can_redo(), true)

  // Fork onto a new branch: clears redo stack and never reuses any prior version/revision.
  ignore(@edit.replace_paragraph_text(session, pids[2], "THREE-BRANCH"))
  let b1 = session.snapshot()
  assert_eq(session.can_redo(), false)
  assert_true(@edit.redo(session) is None)
  assert_true(b1.version_id() > u2.version_id())
  assert_true(b1.revision() > u2.revision())
  assert_true(b1.content_revision() > s2.content_revision())
  assert_not_eq(b1.state_identity(), s1.state_identity())
  assert_not_eq(b1.state_identity(), s2.state_identity())
  assert_eq(b1.state().dirty_paragraph_count(), 1)
  assert_eq(b1.state().is_paragraph_dirty(pids[0]), false)
  assert_eq(b1.state().is_paragraph_dirty(pids[2]), true)
  assert_eq(
    session.last_changed_paragraph_ids(),
    ReadOnlyArray::from_array([pids[2]]),
  )

  // Earlier branch snapshot s2 remains completely untouched.
  assert_eq(s2.state().paragraph_by_id(pids[0]).unwrap().text, "ONE")
  assert_eq(s2.state().paragraph_by_id(pids[1]).unwrap().text, "TWO")
  assert_eq(s2.state().paragraph_by_id(pids[2]).unwrap().text, "three")
  assert_eq(s2.state().dirty_paragraph_count(), 2)
}

///|
test "r09 DocumentSession mid-tx cancellation and invalid edits roll back with zero state corruption" {
  let locked_anchor = @model.InlineAnchor::new(
    id="locked-1",
    kind=@model.TextAnchor,
    start=4,
    end=6,
    migratable=false,
  )
  let p0 = @model.Paragraph::new(
    id=@base.NodeId::new(1UL),
    text="a😀bcde",
    anchors=ReadOnlyArray::from_array([locked_anchor]),
  )
  let p_ro = @model.Paragraph::new(
    id=@base.NodeId::new(2UL),
    text="readonly",
    readonly_reason=Some("protected block"),
  )
  let session = @edit.DocumentSession::new(
    doc_id=@base.DocumentId::new(102UL),
    origin_digest="sha256:r09-rollback",
    paragraphs=[p0, p_ro],
  )
  // Establish one valid edit so we verify undo history and dirty set survive failures.
  ignore(@edit.replace_text(session, @base.NodeId::new(1UL), 6, 7, "E"))
  let before = session.snapshot()
  let before_can_undo = session.can_undo()
  let before_can_redo = session.can_redo()
  let before_changed = session.last_changed_paragraph_ids()
  assert_eq(before_can_undo, true)
  assert_eq(before.state().dirty_paragraph_count(), 1)

  // 1. Pre-cancelled token on replace_text, replace_paragraph_text, and attach_anchor.
  let cancelled = @base.CancellationToken::new()
  cancelled.cancel(reason="user cancelled")
  match
    capture_doc_err(() => {
      @edit.replace_text(
        session,
        @base.NodeId::new(1UL),
        6,
        7,
        "Z",
        cancel=cancelled,
      )
    }) {
    Some(@base.Cancelled(reason="user cancelled")) => ()
    _ => fail("expected Cancelled on replace_text")
  }
  match
    capture_doc_err(() => {
      @edit.replace_paragraph_text(
        session,
        @base.NodeId::new(1UL),
        "nope",
        cancel=cancelled,
      )
    }) {
    Some(@base.Cancelled(reason="user cancelled")) => ()
    _ => fail("expected Cancelled on replace_paragraph_text")
  }
  match
    capture_doc_err(() => {
      @edit.attach_anchor(
        session,
        @base.NodeId::new(1UL),
        @model.InlineAnchor::new(
          id="cancelled-anchor",
          kind=@model.TextAnchor,
          start=0,
          end=1,
        ),
        cancel=cancelled,
      )
    }) {
    Some(@base.Cancelled(reason="user cancelled")) => ()
    _ => fail("expected Cancelled on attach_anchor")
  }
  assert_snapshot_unchanged(
    session, before, before_can_undo, before_can_redo, before_changed,
  )

  // 2. Missing paragraph ID, out-of-bounds range, inverted range, surrogate split, bad XML.
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(999UL), 0, 0, "x")
    }) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget for missing paragraph")
  }
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(1UL), 0, 99, "x")
    }) {
    Some(@base.OutOfBounds(..)) => ()
    _ => fail("expected OutOfBounds for oversized range")
  }
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(1UL), 3, 2, "x")
    }) {
    Some(@base.OutOfBounds(..)) => ()
    _ => fail("expected OutOfBounds for inverted range")
  }
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(1UL), 1, 2, "x")
    }) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget for surrogate split")
  }
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(1UL), 6, 7, "bad\u{0000}")
    }) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget for invalid XML control char")
  }

  // 3. Read-only paragraph, non-migratable anchor overlap, permission denied, over-budget.
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(2UL), 0, 1, "R")
    }) {
    Some(@base.UnsupportedConstruct(..)) => ()
    _ => fail("expected UnsupportedConstruct for read-only paragraph")
  }
  match
    capture_doc_err(() => {
      @edit.replace_text(session, @base.NodeId::new(1UL), 4, 5, "X")
    }) {
    Some(@base.UnsupportedConstruct(..)) => ()
    _ => fail("expected UnsupportedConstruct for non-migratable anchor")
  }
  match
    capture_doc_err(() => {
      @edit.replace_text(
        session,
        @base.NodeId::new(1UL),
        6,
        7,
        "P",
        permissions=@base.PermissionSet::read_only(),
      )
    }) {
    Some(@base.PermissionDenied(..)) => ()
    _ => fail("expected PermissionDenied for read-only permissions")
  }
  let tiny_budget = @base.Budget::new(
    max_ops=1,
    max_nodes=1,
    max_bytes=2,
    max_resources=1,
  )
  match
    capture_doc_err(() => {
      @edit.replace_text(
        session,
        @base.NodeId::new(1UL),
        6,
        7,
        "WAY_TOO_LONG",
        budget=tiny_budget,
      )
    }) {
    Some(@base.BudgetExceeded(kind="bytes", ..)) => ()
    _ => fail("expected BudgetExceeded for tiny byte budget")
  }
  assert_snapshot_unchanged(
    session, before, before_can_undo, before_can_redo, before_changed,
  )

  // 4. L4 signed document rejects all edits and anchor attachments with zero mutation.
  let signed = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(103UL),
    origin_digest="sha256:r09-signed",
    texts=["signed text"],
    protection=@model.ProtectionState::new(signed=true),
  )
  let s_before = signed.snapshot()
  match
    capture_doc_err(() => {
      @edit.replace_text(signed, @base.NodeId::new(1UL), 0, 1, "S")
    }) {
    Some(@base.PermissionDenied(..)) => ()
    _ => fail("expected PermissionDenied on signed doc edit")
  }
  match
    capture_doc_err(() => {
      @edit.attach_anchor(
        signed,
        @base.NodeId::new(1UL),
        @model.InlineAnchor::new(id="a", kind=@model.TextAnchor, start=0, end=1),
      )
    }) {
    Some(@base.PermissionDenied(..)) => ()
    _ => fail("expected PermissionDenied on signed doc anchor")
  }
  assert_snapshot_unchanged(
    signed,
    s_before,
    false,
    false,
    ReadOnlyArray::from_array([]),
  )
}

///|
test "r09 DocumentSession P58.1B candidate rebase, conflict, and undo-fork rejection" {
  let session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(201UL),
    origin_digest="sha256:r09-p58-1b",
    texts=["p0", "p1", "p2"],
  )
  let pids = session.state().paragraph_ids()
  let base_snap = session.snapshot()
  let base_sid = base_snap.state_identity()
  let base_vid = base_snap.version_id()

  // Concurrent edit on unrelated paragraph p1.
  ignore(@edit.replace_paragraph_text(session, pids[1], "P1-head"))
  let head1 = session.snapshot()

  // 1. Disjoint candidate on p0 based on base_sid rebases cleanly and preserves both edits.
  let (rebased_sid, rebased) = session.apply_candidate_paragraph_edit(
    expected_base=base_sid,
    pids[0],
    "P0-candidate",
    expected_base_version=base_vid,
  )
  assert_eq(rebased, true)
  assert_eq(session.snapshot().state_identity(), rebased_sid)
  assert_eq(
    session.state().paragraph_by_id(pids[0]).unwrap().text,
    "P0-candidate",
  )
  assert_eq(session.state().paragraph_by_id(pids[1]).unwrap().text, "P1-head")
  assert_eq(session.state().paragraph_by_id(pids[2]).unwrap().text, "p2")
  assert_not_eq(rebased_sid, head1.state_identity())

  // Exact head edit commits without rebasing.
  let (direct_sid, direct_rebased) = session.apply_candidate_paragraph_edit(
    expected_base=rebased_sid,
    pids[2],
    "P2-direct",
  )
  assert_eq(direct_rebased, false)
  assert_eq(session.snapshot().state_identity(), direct_sid)
  assert_eq(session.state().paragraph_by_id(pids[2]).unwrap().text, "P2-direct")

  // 2. Conflicting candidate targeting p1 (touched by intervening op) is rejected with zero mutation.
  let before_conflict = session.snapshot()
  let before_changed = session.last_changed_paragraph_ids()
  match
    capture_doc_err(() => {
      session.apply_candidate_paragraph_edit(
        expected_base=base_sid,
        pids[1],
        "P1-stale-conflict",
      )
    }) {
    Some(@base.CandidateConflict(..)) => ()
    _ => fail("expected CandidateConflict on overlapping paragraph rebase")
  }
  assert_snapshot_unchanged(
    session,
    before_conflict,
    session.can_undo(),
    session.can_redo(),
    before_changed,
  )

  // Intervening AttachAnchor on target paragraph also blocks rebase.
  let base2 = session.snapshot()
  ignore(
    @edit.attach_anchor(
      session,
      pids[2],
      @model.InlineAnchor::new(
        id="guard-anchor",
        kind=@model.Bookmark,
        start=0,
        end=2,
      ),
    ),
  )
  let before_anchor_conflict = session.snapshot()
  let before_anchor_changed = session.last_changed_paragraph_ids()
  match
    capture_doc_err(() => {
      session.apply_candidate_paragraph_edit(
        expected_base=base2.state_identity(),
        pids[2],
        "P2-blocked-by-anchor",
      )
    }) {
    Some(@base.CandidateConflict(..)) => ()
    _ => fail("expected CandidateConflict when intervening op attached anchor")
  }
  assert_snapshot_unchanged(
    session,
    before_anchor_conflict,
    session.can_undo(),
    session.can_redo(),
    before_anchor_changed,
  )

  // 3. Undo + fork: candidate built on the undone/abandoned branch is rejected with zero mutation.
  let branch_session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(202UL),
    origin_digest="sha256:r09-undo-fork",
    texts=["a", "b"],
  )
  let bpids = branch_session.state().paragraph_ids()
  ignore(@edit.replace_paragraph_text(branch_session, bpids[0], "A-abandoned"))
  let abandoned = branch_session.snapshot()
  ignore(@edit.undo(branch_session).unwrap())
  ignore(@edit.replace_paragraph_text(branch_session, bpids[1], "B-forked"))
  let forked_head = branch_session.snapshot()
  let forked_changed = branch_session.last_changed_paragraph_ids()
  match
    capture_doc_err(() => {
      branch_session.apply_candidate_paragraph_edit(
        expected_base=abandoned.state_identity(),
        bpids[1],
        "B-from-abandoned-branch",
      )
    }) {
    Some(@base.CandidateConflict(..)) => ()
    _ => fail("expected CandidateConflict for undone/forked branch candidate")
  }
  assert_snapshot_unchanged(
    branch_session,
    forked_head,
    branch_session.can_undo(),
    branch_session.can_redo(),
    forked_changed,
  )

  // Diverged document candidate (different doc_id) is also rejected.
  let other_doc = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(999UL),
    origin_digest="sha256:other-doc",
    texts=["a", "b"],
  )
  match
    capture_doc_err(() => {
      branch_session.apply_candidate_paragraph_edit(
        expected_base=other_doc.snapshot().state_identity(),
        bpids[0],
        "cross-doc",
      )
    }) {
    Some(@base.CandidateConflict(..)) => ()
    _ => fail("expected CandidateConflict for diverged document candidate")
  }
  assert_snapshot_unchanged(
    branch_session,
    forked_head,
    branch_session.can_undo(),
    branch_session.can_redo(),
    forked_changed,
  )

  // Even identical-op re-apply after undo is rejected when expected_base_version is supplied.
  ignore(@edit.undo(branch_session).unwrap())
  ignore(@edit.replace_paragraph_text(branch_session, bpids[0], "A-abandoned"))
  let reapplied = branch_session.snapshot()
  let reapplied_changed = branch_session.last_changed_paragraph_ids()
  match
    capture_doc_err(() => {
      branch_session.apply_candidate_paragraph_edit(
        expected_base=abandoned.state_identity(),
        bpids[1],
        "stale-version-match",
        expected_base_version=abandoned.version_id(),
      )
    }) {
    Some(@base.CandidateConflict(..)) => ()
    _ => fail("expected CandidateConflict for stale expected_base_version")
  }
  assert_snapshot_unchanged(
    branch_session,
    reapplied,
    branch_session.can_undo(),
    branch_session.can_redo(),
    reapplied_changed,
  )
}

///|
test "r09 DocumentSession P58.1C atomic batch rollback and deterministic tamper-evident replay" {
  let baseline_session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(203UL),
    origin_digest="sha256:r09-p58-1c",
    texts=["first", "second", "third"],
  )
  let baseline_snap = baseline_session.snapshot()
  let baseline_state = baseline_snap.state()
  let baseline_id = baseline_snap.state_identity()
  let pids = baseline_state.paragraph_ids()

  // 4. Atomic batch with failing 2nd op rolls back completely (zero partial mutation).
  let failing_batch : ReadOnlyArray[@edit.DocxBatchOp] = ReadOnlyArray::from_array([
      @edit.ReplaceParagraphText(
        paragraph_id=pids[0],
        new_text="MUST-NOT-PERSIST",
      ),
      @edit.ReplaceParagraphText(
        paragraph_id=@base.NodeId::new(9999UL),
        new_text="boom",
      ),
    ],
  )
  match
    capture_doc_err(() => baseline_session.apply_atomic_batch(failing_batch)) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on failing 2nd batch op")
  }
  assert_snapshot_unchanged(
    baseline_session,
    baseline_snap,
    false,
    false,
    ReadOnlyArray::from_array([]),
  )

  // Valid multi-op history covering ReplaceText, AttachAnchor, and atomic Batch.
  ignore(@edit.replace_text(baseline_session, pids[0], 0, 5, "FIRST"))
  ignore(
    @edit.attach_anchor(
      baseline_session,
      pids[0],
      @model.InlineAnchor::new(id="bm-1", kind=@model.Bookmark, start=0, end=5),
    ),
  )
  let batch_sid = baseline_session.apply_atomic_batch(
    ReadOnlyArray::from_array([
      @edit.ReplaceParagraphText(paragraph_id=pids[1], new_text="SECOND"),
      @edit.DocxBatchOp::ReplaceText(
        paragraph_id=pids[2],
        start_utf16=0,
        end_utf16=5,
        new_text="THIRD",
      ),
      @edit.DocxBatchOp::AttachAnchor(
        paragraph_id=pids[1],
        anchor=@model.InlineAnchor::new(
          id="bm-2",
          kind=@model.Bookmark,
          start=0,
          end=6,
        ),
      ),
    ]),
  )
  let final_snap = baseline_session.snapshot()
  assert_eq(final_snap.state_identity(), batch_sid)
  assert_eq(baseline_session.last_changed_paragraph_ids().length(), 2)

  // 5a. Deterministic replay from baseline reproduces exact StateIdentity and state.
  let log = baseline_session.export_tx_log()
  assert_eq(log.entries.length(), 3)
  let (replayed_state, replayed_id) = @edit.DocumentSession::replay_and_verify(
    baseline_state,
    baseline_id,
    log,
    expected_head_id=batch_sid,
  )
  assert_eq(replayed_id, batch_sid)
  assert_eq(replayed_state.paragraph_by_id(pids[0]).unwrap().text, "FIRST")
  assert_eq(replayed_state.paragraph_by_id(pids[1]).unwrap().text, "SECOND")
  assert_eq(replayed_state.paragraph_by_id(pids[2]).unwrap().text, "THIRD")
  assert_eq(
    replayed_state.paragraph_by_id(pids[0]).unwrap().anchors.length(),
    1,
  )
  assert_eq(
    replayed_state.paragraph_by_id(pids[1]).unwrap().anchors.length(),
    1,
  )
  assert_eq(replayed_state.content_rev(), final_snap.content_revision())

  // 5b. Wrong baseline rejected.
  let wrong_session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(204UL),
    origin_digest="sha256:r09-wrong-base",
    texts=["first", "second", "third"],
  )
  let wrong_snap = wrong_session.snapshot()
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        wrong_snap.state(),
        wrong_snap.state_identity(),
        log,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch for wrong baseline")
  }

  // 5c. Dropped middle batch entry rejected.
  let dropped_mid : @transaction.DomainTxLog[@edit.DocumentChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([log.entries[0], log.entries[2]]),
  }
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        baseline_state, baseline_id, dropped_mid,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch for dropped middle entry")
  }

  // 5d. Dropped tail entry rejected when expected_head_id is supplied.
  let dropped_tail : @transaction.DomainTxLog[@edit.DocumentChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([log.entries[0], log.entries[1]]),
  }
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        baseline_state,
        baseline_id,
        dropped_tail,
        expected_head_id=batch_sid,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch for dropped tail entry")
  }

  // 5e. Tampered entry_digest rejected.
  let e0 = log.entries[0]
  let bad_digest_entry : @transaction.DomainTxLogEntry[@edit.DocumentChange] = {
    ..e0,
    entry_digest: e0.entry_digest ^ 1UL,
  }
  let bad_digest_log : @transaction.DomainTxLog[@edit.DocumentChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([
      bad_digest_entry,
      log.entries[1],
      log.entries[2],
    ]),
  }
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        baseline_state, baseline_id, bad_digest_log,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch for tampered entry_digest")
  }

  // 5f. Tampered op payload rejected.
  let bad_op_entry : @transaction.DomainTxLogEntry[@edit.DocumentChange] = {
    ..e0,
    op: @edit.DocumentChange::ReplaceText(
      paragraph_id=pids[0],
      start_utf16=0,
      end_utf16=5,
      new_text="TAMPR",
    ),
  }
  let bad_op_log : @transaction.DomainTxLog[@edit.DocumentChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([
      bad_op_entry,
      log.entries[1],
      log.entries[2],
    ]),
  }
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        baseline_state, baseline_id, bad_op_log,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch for tampered op payload")
  }

  // 5g. Tampered after_id rejected.
  let bad_after_entry : @transaction.DomainTxLogEntry[@edit.DocumentChange] = {
    ..e0,
    after_id: e0.after_id.derive_variant("tamper", "x"),
  }
  let bad_after_log : @transaction.DomainTxLog[@edit.DocumentChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([
      bad_after_entry,
      log.entries[1],
      log.entries[2],
    ]),
  }
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        baseline_state, baseline_id, bad_after_log,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch for tampered after_id")
  }
}

///|
test "r09 DocumentSession post-close rejects every read and write operation idempotently" {
  let session = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(104UL),
    origin_digest="sha256:r09-close",
    texts=["alpha", "beta"],
  )
  let pid = session.state().paragraph_ids()[0]
  ignore(@edit.replace_paragraph_text(session, pid, "ALPHA"))
  let saved = session.snapshot()
  let saved_vid = saved.version_id()
  let saved_sid = saved.state_identity()

  @edit.close(session)
  @edit.close(session) // idempotent
  assert_eq(session.is_closed(), true)
  assert_eq(session.can_undo(), false)
  assert_eq(session.can_redo(), false)
  assert_eq(session.last_changed_paragraph_ids(), ReadOnlyArray::from_array([]))

  match capture_doc_err(() => session.state()) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on state() after close")
  }
  match capture_doc_err(() => session.snapshot()) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on snapshot() after close")
  }
  match capture_doc_err(() => @edit.replace_text(session, pid, 0, 1, "x")) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on replace_text after close")
  }
  match capture_doc_err(() => @edit.replace_paragraph_text(session, pid, "x")) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on replace_paragraph_text after close")
  }
  match
    capture_doc_err(() => {
      @edit.attach_anchor(
        session,
        pid,
        @model.InlineAnchor::new(
          id="post-close",
          kind=@model.TextAnchor,
          start=0,
          end=1,
        ),
      )
    }) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on attach_anchor after close")
  }
  match capture_doc_err(() => @edit.undo(session)) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on undo after close")
  }
  match capture_doc_err(() => @edit.redo(session)) {
    Some(@base.ClosedSession(..)) => ()
    _ => fail("expected ClosedSession on redo after close")
  }

  // Previously captured snapshot remains intact after session close.
  assert_eq(saved.version_id(), saved_vid)
  assert_eq(saved.state_identity(), saved_sid)
  assert_eq(saved.state().paragraph_by_id(pid).unwrap().text, "ALPHA")
}

///|
fn new_doc_fork_session(
  doc_id : UInt64,
  origin : String,
  texts : Array[String],
) -> (
  @edit.DocumentSession,
  @transaction.DomainSnapshot[@model.DocumentState],
  ReadOnlyArray[@base.NodeId],
) raise @base.CoreError {
  let s = @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(doc_id),
    origin_digest=origin,
    texts~,
  )
  let base = s.snapshot()
  (s, base, base.state().paragraph_ids())
}

///|
fn assert_doc_fork_replay(
  session : @edit.DocumentSession,
  base : @transaction.DomainSnapshot[@model.DocumentState],
  expected_crevs : Array[UInt64],
  expected_texts : Array[String],
) -> @transaction.DomainTxLog[@edit.DocumentChange] raise {
  let log = session.export_tx_log()
  let seqs : Array[Int32] = []
  let crevs : Array[UInt64] = []
  let want_seqs : Array[Int32] = []
  for i in 0..<log.entries.length() {
    seqs.push(log.entries[i].seq)
    crevs.push(log.entries[i].content_revision_after.value())
    want_seqs.push(i + 1)
  }
  assert_eq(seqs, want_seqs)
  assert_eq(crevs, expected_crevs)
  let head = session.snapshot()
  let (replayed, replayed_id) = @edit.DocumentSession::replay_and_verify(
    base.state(),
    base.state_identity(),
    log,
    expected_head_id=head.state_identity(),
  )
  assert_eq(replayed_id, head.state_identity())
  assert_eq(replayed.content_rev(), head.content_revision())
  let pids = base.state().paragraph_ids()
  for i in 0..<expected_texts.length() {
    assert_eq(
      replayed.paragraph_by_id(pids[i]).unwrap().text,
      expected_texts[i],
    )
  }
  log
}

///|
fn assert_doc_replay_rejected(
  base : @transaction.DomainSnapshot[@model.DocumentState],
  log : @transaction.DomainTxLog[@edit.DocumentChange],
) -> Unit raise {
  match
    capture_doc_err(() => {
      @edit.DocumentSession::replay_and_verify(
        base.state(),
        base.state_identity(),
        log,
      )
    }) {
    Some(@base.ReplayMismatch(..)) => ()
    _ => fail("expected ReplayMismatch on tampered DOCX forked log")
  }
}

///|
test "r09 DocumentSession undo-forked tx log replay across all 7 P0-01 scenarios" {
  // 1. Single undo + fork: init(0) -> A(1) -> B(2) -> undo B -> C(3) => [1, 3].
  let (s1, b1, p1) = new_doc_fork_session(301UL, "r09-fork-1", ["a", "b", "c"])
  ignore(@edit.replace_paragraph_text(s1, p1[0], "A"))
  ignore(@edit.replace_paragraph_text(s1, p1[1], "B-undone"))
  ignore(@edit.undo(s1).unwrap())
  ignore(@edit.replace_paragraph_text(s1, p1[2], "C-fork"))
  let log1 = assert_doc_fork_replay(s1, b1, [1UL, 3UL], ["A", "b", "C-fork"])

  // 2. Multi-undo + multi-fork: A(1)->B(2)->C(3)->undo C->undo B->D(4)->E(5)->undo E->F(6).
  let (s2, b2, p2) = new_doc_fork_session(302UL, "r09-fork-2", [
    "p0", "p1", "p2",
  ])
  ignore(@edit.replace_paragraph_text(s2, p2[0], "A"))
  ignore(@edit.replace_paragraph_text(s2, p2[1], "B"))
  ignore(@edit.replace_paragraph_text(s2, p2[2], "C"))
  ignore(@edit.undo(s2).unwrap())
  ignore(@edit.undo(s2).unwrap())
  ignore(@edit.replace_paragraph_text(s2, p2[1], "D"))
  ignore(@edit.replace_paragraph_text(s2, p2[2], "E"))
  ignore(@edit.undo(s2).unwrap())
  ignore(@edit.replace_paragraph_text(s2, p2[2], "F"))
  ignore(assert_doc_fork_replay(s2, b2, [1UL, 4UL, 6UL], ["A", "D", "F"]))

  // 3. Undo ALL the way to baseline + fork: init(0) -> A(1) -> undo A -> B(2).
  let (s3, b3, p3) = new_doc_fork_session(303UL, "r09-fork-3", ["x", "y"])
  ignore(@edit.replace_paragraph_text(s3, p3[0], "A-undone"))
  ignore(@edit.undo(s3).unwrap())
  ignore(@edit.replace_paragraph_text(s3, p3[1], "B-from-base"))
  ignore(assert_doc_fork_replay(s3, b3, [2UL], ["x", "B-from-base"]))

  // 4. Atomic batch fork: A(1) -> batch[B1,B2](2) -> undo batch -> batch[C1,C2](3) + non-mutating anchor.
  let (s4, b4, p4) = new_doc_fork_session(304UL, "r09-fork-4", ["a", "b", "c"])
  ignore(@edit.replace_paragraph_text(s4, p4[0], "A"))
  ignore(
    s4.apply_atomic_batch(
      ReadOnlyArray::from_array([
        @edit.ReplaceParagraphText(paragraph_id=p4[1], new_text="B1"),
        @edit.ReplaceParagraphText(paragraph_id=p4[2], new_text="B2"),
      ]),
    ),
  )
  ignore(@edit.undo(s4).unwrap())
  ignore(
    s4.apply_atomic_batch(
      ReadOnlyArray::from_array([
        @edit.ReplaceParagraphText(paragraph_id=p4[1], new_text="C1"),
        @edit.ReplaceParagraphText(paragraph_id=p4[2], new_text="C2"),
      ]),
    ),
  )
  ignore(assert_doc_fork_replay(s4, b4, [1UL, 3UL], ["A", "C1", "C2"]))
  ignore(
    @edit.attach_anchor(
      s4,
      p4[1],
      @model.InlineAnchor::new(id="bm-f", kind=@model.Bookmark, start=0, end=2),
    ),
  )
  let log4_meta = assert_doc_fork_replay(s4, b4, [1UL, 3UL, 3UL], [
    "A", "C1", "C2",
  ])

  // 5. Undo -> Redo -> Undo -> Fork -> Replay: [1, 3].
  let (s5, b5, p5) = new_doc_fork_session(305UL, "r09-fork-5", ["a", "b", "c"])
  ignore(@edit.replace_paragraph_text(s5, p5[0], "A"))
  ignore(@edit.replace_paragraph_text(s5, p5[1], "B"))
  ignore(@edit.undo(s5).unwrap())
  ignore(@edit.redo(s5).unwrap())
  ignore(@edit.undo(s5).unwrap())
  ignore(@edit.replace_paragraph_text(s5, p5[2], "C"))
  ignore(assert_doc_fork_replay(s5, b5, [1UL, 3UL], ["A", "b", "C"]))

  // 6. Undo -> Redo (no fork) -> Replay: [1, 2].
  let (s6, b6, p6) = new_doc_fork_session(306UL, "r09-fork-6", ["a", "b"])
  ignore(@edit.replace_paragraph_text(s6, p6[0], "A"))
  ignore(@edit.replace_paragraph_text(s6, p6[1], "B"))
  ignore(@edit.undo(s6).unwrap())
  ignore(@edit.redo(s6).unwrap())
  ignore(assert_doc_fork_replay(s6, b6, [1UL, 2UL], ["A", "B"]))

  // 7. Tamper controls: non-monotonic rev, mutated rev w/ old after_id, digest, dropped, non-mutating rev bump, wrong base.
  let e1 = log1.entries[1]
  let meta_e2 = log4_meta.entries[2]
  let bad_logs : Array[@transaction.DomainTxLog[@edit.DocumentChange]] = [
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, content_revision_after: @base.ContentRevision::new(1UL), },
      ]),
    },
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, content_revision_after: @base.ContentRevision::new(4UL), },
      ]),
    },
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, entry_digest: e1.entry_digest ^ 1UL, },
      ]),
    },
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([log1.entries[1]]),
    },
  ]
  for bad_log in bad_logs {
    assert_doc_replay_rejected(b1, bad_log)
  }
  assert_doc_replay_rejected(b4, {
    baseline_id: log4_meta.baseline_id,
    entries: ReadOnlyArray::from_array([
      log4_meta.entries[0],
      log4_meta.entries[1],
      { ..meta_e2, content_revision_after: @base.ContentRevision::new(4UL), },
    ]),
  })
  assert_doc_replay_rejected(b2, log1)
}
