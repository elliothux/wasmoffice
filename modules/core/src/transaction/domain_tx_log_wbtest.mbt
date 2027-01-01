///|
/// Whitebox tamper tests for `DomainSession::verify_and_replay` verifying that
/// digest-valid forged entries still fail monotonicity, stability, flag, and
/// `after_id` checks after undo-fork replay support.

///|
fn wb_tx_op_digest(op : Int32) -> UInt64 {
  op.to_uint64() * 0x9E37_79B9_7F4A_7C15UL + 31UL
}

///|
fn wb_tx_apply(
  state : Int32,
  op : Int32,
  _next_crev : @base.ContentRevision,
) -> (Int32, String, Bool) {
  if op < 0 {
    (state, "meta:\{op}", false)
  } else {
    (op, "val:\{op}", true)
  }
}

///|
fn wb_commit(
  session : DomainSession[Int32, Int32],
  op : Int32,
) -> DomainCommitOutcome[Int32, Int32] raise @base.CoreError {
  let budget = @base.Budget::new(
    max_ops=64,
    max_nodes=64,
    max_bytes=1024,
    max_resources=16,
  )
  session.commit(
    permissions=@base.PermissionSet::all(),
    budget~,
    cancel=@base.CancellationToken::new(),
    (state, crev, _usage, _tok) => {
      let (next_state, digest, mutates_content) = wb_tx_apply(state, op, crev)
      DomainDraft::new(
        next_state~,
        change=op,
        semantic_delta_digest=digest,
        mutates_content~,
      )
    },
  )
}

///|
fn wb_forge_entry(
  entry : DomainTxLogEntry[Int32],
  content_revision_after~ : @base.ContentRevision = entry.content_revision_after,
  mutates_content~ : Bool = entry.mutates_content,
  after_id~ : StateIdentity = entry.after_id,
) -> DomainTxLogEntry[Int32] {
  let entry_digest = compute_tx_entry_digest(
    entry.seq,
    entry.before_id,
    after_id,
    mutates_content,
    content_revision_after,
    entry.semantic_delta_digest,
    wb_tx_op_digest(entry.op),
  )
  { ..entry, content_revision_after, mutates_content, after_id, entry_digest, }
}

///|
fn wb_expect_replay_reason_prefix(
  baseline_id : StateIdentity,
  log : DomainTxLog[Int32],
  prefix : String,
) -> Unit raise {
  let got : Result[(Int32, StateIdentity), @base.CoreError] = Ok(
    DomainSession::verify_and_replay(
      0,
      baseline_id,
      log,
      (s, o, r) => wb_tx_apply(s, o, r),
      op_digest=wb_tx_op_digest,
    ),
  ) catch {
    e => Err(e)
  }
  match got {
    Err(@base.ReplayMismatch(reason~)) => assert_true(reason.has_prefix(prefix))
    _ => fail("expected ReplayMismatch starting with '\{prefix}'")
  }
}

///|
test "DomainSession verify_and_replay rejects digest-valid non-monotonic, non-mutating, flag, and after_id forgeries" {
  let session : DomainSession[Int32, Int32] = DomainSession::new(
    doc_id=@base.DocumentId::new(91UL),
    origin_digest="sha256:wb-tx-fork",
    initial_state=0,
    initial_state_digest="val:0",
  )
  let base_id = session.snapshot().state_identity()
  ignore(wb_commit(session, 10)) // seq=1 crev=1
  ignore(wb_commit(session, 20)) // seq=2 crev=2 (undone)
  ignore(session.undo().unwrap())
  ignore(wb_commit(session, 30)) // seq=2 crev=3
  ignore(wb_commit(session, -1)) // seq=3 crev=3 (non-mutating)
  let log = session.export_tx_log(op_digest=wb_tx_op_digest)
  let e0 = log.entries[0]
  let e1 = log.entries[1]
  let e2 = log.entries[2]

  // 1. Mutating entry with content_revision_after == cur (1 == 1), even with valid after_id & entry_digest.
  let eq_rev = @base.ContentRevision::new(1UL)
  let eq_after = derive_domain_next_state_identity(
    e1.before_id,
    eq_rev,
    true,
    e1.semantic_delta_digest,
  )
  wb_expect_replay_reason_prefix(
    base_id,
    {
      baseline_id: base_id,
      entries: ReadOnlyArray::from_array([
        e0,
        wb_forge_entry(e1, content_revision_after=eq_rev, after_id=eq_after),
      ]),
    },
    "content_revision_not_monotonic",
  )

  // 2. Mutating entry regressing content_revision_after (< cur) after jumping to crev=3.
  let e0_jump_rev = @base.ContentRevision::new(3UL)
  let e0_jump_after = derive_domain_next_state_identity(
    e0.before_id,
    e0_jump_rev,
    true,
    e0.semantic_delta_digest,
  )
  let e0_jump = wb_forge_entry(
    e0,
    content_revision_after=e0_jump_rev,
    after_id=e0_jump_after,
  )
  let lt_rev = @base.ContentRevision::new(2UL)
  let lt_after = derive_domain_next_state_identity(
    e0_jump_after,
    lt_rev,
    true,
    e1.semantic_delta_digest,
  )
  let e1_lt = compute_tx_entry_digest(
    e1.seq,
    e0_jump_after,
    lt_after,
    true,
    lt_rev,
    e1.semantic_delta_digest,
    wb_tx_op_digest(e1.op),
  )
  wb_expect_replay_reason_prefix(
    base_id,
    {
      baseline_id: base_id,
      entries: ReadOnlyArray::from_array([
        e0_jump,
        {
          ..e1,
          before_id: e0_jump_after,
          after_id: lt_after,
          content_revision_after: lt_rev,
          entry_digest: e1_lt,
        },
      ]),
    },
    "content_revision_not_monotonic",
  )

  // 3. Mutating entry with bumped content_revision_after (4) and valid entry_digest but stale after_id.
  wb_expect_replay_reason_prefix(
    base_id,
    {
      baseline_id: base_id,
      entries: ReadOnlyArray::from_array([
        e0,
        wb_forge_entry(
          e1,
          content_revision_after=@base.ContentRevision::new(4UL),
        ),
      ]),
    },
    "after_id_mismatch",
  )

  // 4. Non-mutating entry advancing content_revision_after (3 -> 4), even with valid after_id & entry_digest.
  let meta_rev = @base.ContentRevision::new(4UL)
  let meta_after = derive_domain_next_state_identity(
    e2.before_id,
    meta_rev,
    false,
    e2.semantic_delta_digest,
  )
  wb_expect_replay_reason_prefix(
    base_id,
    {
      baseline_id: base_id,
      entries: ReadOnlyArray::from_array([
        e0,
        e1,
        wb_forge_entry(e2, content_revision_after=meta_rev, after_id=meta_after),
      ]),
    },
    "content_revision_mismatch",
  )

  // 5. Non-mutating op forged as mutates_content=true with bumped content_revision_after.
  let spoof_after = derive_domain_next_state_identity(
    e2.before_id,
    meta_rev,
    true,
    e2.semantic_delta_digest,
  )
  wb_expect_replay_reason_prefix(
    base_id,
    {
      baseline_id: base_id,
      entries: ReadOnlyArray::from_array([
        e0,
        e1,
        wb_forge_entry(
          e2,
          content_revision_after=meta_rev,
          mutates_content=true,
          after_id=spoof_after,
        ),
      ]),
    },
    "mutates_content_mismatch",
  )
}
