///|
/// White-box tests verifying every `ChangeSet` tampering vector is rejected
/// with `ReplayMismatch` during `replay_from_snapshot`.

///|
fn wb_assert_replay_mismatch(
  action : () -> Unit raise @base.CoreError,
) -> Unit raise {
  try action() catch {
    @base.ReplayMismatch(..) => ()
    err => fail("expected ReplayMismatch, got \{Repr(err)}")
  } noraise {
    _ => fail("expected ReplayMismatch, but succeeded")
  }
}

///|
test "P58.1C wb: tampered ChangeSet fields all raise ReplayMismatch" {
  let origin = "sha256:wb-tamper"
  let session = Session::new(
    doc_id=@base.DocumentId::new(700UL),
    origin_digest=origin,
    initial_texts=["one", "two"],
  )
  let initial = session.snapshot()
  let n0 = initial.get_block(0).unwrap().id
  let perms = @base.PermissionSet::all()
  let budget = @base.Budget::new(
    max_ops=16,
    max_nodes=16,
    max_bytes=4096,
    max_resources=8,
  )
  let cancel = @base.CancellationToken::new()
  let res = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(7UL),
    content_digest="sha256:wb-res",
    byte_length=16,
    origin=@base.ResourceOrigin::UserUpload("wb.bin"),
    export_policy=@base.ExportPolicy::Allowed,
    reconstructible=true,
  )
  let out = commit_batch(
    session,
    [
      UserOp::InsertText(node_id=n0, offset=3, text="!"),
      UserOp::AttachResource(node_id=n0, resource=res),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  let cs = out.change_set().unwrap()

  // Sanity: untampered replay succeeds.
  let ok = replay_from_snapshot(
    initial,
    expected_origin_digest=origin,
    change_sets=[cs],
    expected_final_version=out.snapshot().version_id(),
  )
  assert_eq(snapshot_fingerprint(ok), snapshot_fingerprint(out.snapshot()))

  // 1. doc_id mismatch
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, doc_id: @base.DocumentId::new(999UL) }],
      ),
    )
  })
  // 2. origin_digest mismatch inside ChangeSet
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, origin_digest: "sha256:spoof" }],
      ),
    )
  })
  // 3. target_version equals base_version
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, target_version: cs.base_version }],
      ),
    )
  })
  // 4. non-increasing commit_seq
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, commit_seq: initial.revision }],
      ),
    )
  })
  // 5. content_changed=true without advancing content_revision_after
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, content_revision_after: initial.content_revision }],
      ),
    )
  })
  // 6. content_changed flag spoofed to false
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, content_changed: false }],
      ),
    )
  })
  // 7. tampered attached_resources list
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, attached_resources: [] }],
      ),
    )
  })
  // 8. tampered selection_after
  let spoof_sel = Selection::caret(
    TextAnchor::new(
      node_id=n0,
      offset=0,
      affinity=AnchorAffinity::Before,
      captured_rev=out.snapshot().get_block(0).unwrap().rev,
    ),
  )
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[{ ..cs, selection_after: spoof_sel }],
      ),
    )
  })
  // 9. selection-only batch falsely claiming content_revision bump
  let sel_out = commit_batch(
    session,
    [UserOp::SetSelection(selection=spoof_sel)],
    permissions=@base.PermissionSet::read_only(),
    budget~,
    cancel~,
  )
  let sel_cs = sel_out.change_set().unwrap()
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        out.snapshot(),
        expected_origin_digest=origin,
        change_sets=[
          {
            ..sel_cs,
            content_revision_after: sel_cs.content_revision_after.next(),
          },
        ],
      ),
    )
  })
  // 10. corrupted op inside resolved_ops
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[
          {
            ..cs,
            resolved_ops: [
              ResolvedIdentityOp::RDeleteNodes(
                targets=NodeExpectList::from_array([
                  NodeExpect::new(
                    node_id=@base.NodeId::new(999UL),
                    rev=@base.NodeRev::new(1UL),
                  ),
                ]),
              ),
            ],
          },
        ],
      ),
    )
  })
  // 11. tampered base_state_identity
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[
          {
            ..cs,
            base_state_identity: {
              hi: cs.base_state_identity.hi ^ 1UL,
              lo: cs.base_state_identity.lo,
            },
          },
        ],
      ),
    )
  })
  // 12. tampered target_state_identity
  wb_assert_replay_mismatch(() => {
    ignore(
      replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[
          {
            ..cs,
            target_state_identity: {
              hi: cs.target_state_identity.hi,
              lo: cs.target_state_identity.lo ^ 1UL,
            },
          },
        ],
      ),
    )
  })
}

///|
test "P58.1B wb: VersionLineage rejects duplicate/unknown parents and cyclic chains" {
  let v1 = @base.VersionId::new(1UL)
  let v2 = @base.VersionId::new(2UL)
  let v3 = @base.VersionId::new(3UL)
  let lineage = VersionLineage::new(v1)
  // Duplicate version rejected.
  try ignore(lineage.prepare_record(v1, parent=None)) catch {
    @base.CandidateConflict(..) => ()
    err => fail("expected CandidateConflict, got \{Repr(err)}")
  } noraise {
    _ => fail("expected duplicate record to fail")
  }
  // Unknown parent rejected.
  try ignore(lineage.prepare_record(v2, parent=Some(v3))) catch {
    @base.CandidateConflict(..) => ()
    err => fail("expected CandidateConflict, got \{Repr(err)}")
  } noraise {
    _ => fail("expected unknown parent to fail")
  }
  // Unrelated branch node is never an ancestor.
  lineage.nodes = lineage.prepare_record(v2, parent=Some(v1))
  lineage.nodes = lineage.prepare_record(v3, parent=Some(v1))
  assert_true(lineage.is_verified_ancestor(v1, v2))
  assert_true(lineage.is_verified_ancestor(v1, v3))
  assert_false(lineage.is_verified_ancestor(v2, v3))
  assert_false(lineage.is_verified_ancestor(v3, v2))
  assert_eq(lineage.known_count(), 3)
  assert_eq(lineage.parent_of(v2), Some(v1))
  // Prune to v2: v1 and v3 both become unreachable/unknown.
  lineage.truncate_below(v2)
  assert_eq(lineage.known_count(), 1)
  assert_eq(lineage.parent_of(v2), None)
  assert_false(lineage.is_verified_ancestor(v1, v2))
  assert_false(lineage.contains(v3))
}

///|
fn wb_tx_session() -> Session raise @base.CoreError {
  Session::new(
    doc_id=@base.DocumentId::new(900UL),
    origin_digest="sha256:wb-lock",
    initial_texts=["first", "second"],
  )
}

///|
fn wb_budget() -> @base.Budget raise @base.CoreError {
  @base.Budget::new(
    max_ops=1000,
    max_nodes=1000,
    max_bytes=100000,
    max_resources=100,
  )
}

///|
fn wb_text(s : Snapshot) -> String {
  let parts : Array[String] = []
  for i in 0..<s.block_count() {
    parts.push(s.get_block(i).unwrap().payload.text())
  }
  parts.join("|")
}

///|
test "P58.1C wb: mid-batch cancellation via internal hook leaves session unchanged" {
  let s = wb_tx_session()
  let a = s.snapshot().get_block(0).unwrap()
  let r1 = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(1UL),
    content_digest="sha256:wb-cancel",
    byte_length=32,
    origin=@base.ResourceOrigin::UserUpload("c.bin"),
    export_policy=@base.ExportPolicy::Allowed,
    reconstructible=true,
  )
  let sel_a = Selection::caret(
    TextAnchor::new(
      node_id=a.id,
      offset=2,
      affinity=AnchorAffinity::After,
      captured_rev=a.rev,
    ),
  )
  let fp0 = snapshot_fingerprint(s.snapshot())
  let hwm0 = s.high_water_marks()
  let cancel = @base.CancellationToken::new()
  let mut steps_seen = 0
  try
    ignore(
      commit_batch_with_hook(
        s,
        [
          UserOp::SetSelection(selection=sel_a),
          UserOp::InsertText(node_id=a.id, offset=5, text="!"),
          UserOp::AttachResource(node_id=a.id, resource=r1),
          UserOp::InsertText(node_id=a.id, offset=0, text="never"),
        ],
        permissions=@base.PermissionSet::all(),
        budget=wb_budget(),
        cancel~,
        before_step=idx => {
          steps_seen += 1
          if idx == 3 {
            cancel.cancel(reason="aborted before step 4")
          }
        },
      ),
    )
  catch {
    @base.Cancelled(reason~) => assert_eq(reason, "aborted before step 4")
    err => fail("expected Cancelled, got \{Repr(err)}")
  } noraise {
    _ => fail("expected Cancelled")
  }
  assert_eq(steps_seen, 4)
  assert_eq(snapshot_fingerprint(s.snapshot()), fp0)
  assert_eq(s.high_water_marks(), hwm0)

  // Cancelling submit_candidate_with_hook mid-flight must not consume the candidate.
  let cand = capture_candidate(s, [
    UserOp::InsertBlockAt(rank=0, text="once"),
    UserOp::InsertText(node_id=a.id, offset=0, text="ok-"),
  ])
  let cancel2 = @base.CancellationToken::new()
  try
    ignore(
      submit_candidate_with_hook(
        s,
        cand,
        permissions=@base.PermissionSet::all(),
        budget=wb_budget(),
        cancel=cancel2,
        before_step=idx => if idx == 1 { cancel2.cancel(reason="mid-submit") },
      ),
    )
  catch {
    @base.Cancelled(reason~) => assert_eq(reason, "mid-submit")
    err => fail("expected Cancelled, got \{Repr(err)}")
  } noraise {
    _ => fail("expected Cancelled")
  }
  let ok = submit_candidate(
    s,
    cand,
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(wb_text(ok.snapshot()), "once|ok-first|second")
}

///|
test "P0-03 wb: re-entrant close and nested writes are rejected without late publish or allocator rewind" {
  // Case A: close() racing with commit_batch_with_hook must not publish "late-".
  let s1 = wb_tx_session()
  let saved_s1 = s1.snapshot()
  let a1 = saved_s1.get_block(0).unwrap().id
  let hwm1 = s1.high_water_marks()
  try
    ignore(
      commit_batch_with_hook(
        s1,
        [UserOp::InsertText(node_id=a1, offset=0, text="late-")],
        permissions=@base.PermissionSet::all(),
        budget=wb_budget(),
        cancel=@base.CancellationToken::new(),
        before_step=_ => close(s1),
      ),
    )
  catch {
    @base.InvalidTarget(reason~) =>
      assert_eq(reason, "session closed during transaction")
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed transaction to abort without publish")
  }
  assert_true(s1.is_closed())
  assert_false(s1.in_transaction)
  assert_eq(s1.try_snapshot(), None)
  assert_eq(wb_text(saved_s1), "first|second")
  try ignore(s1.snapshot()) catch {
    @base.InvalidTarget(reason~) => assert_eq(reason, "session is closed")
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed s1.snapshot() to raise")
  }
  assert_eq(s1.high_water_marks(), hwm1)

  // Case B: nested writes of every kind rejected while outer transaction holds lock.
  let s2 = wb_tx_session()
  let a2 = s2.snapshot().get_block(0).unwrap().id
  let pre_cand = capture_candidate(s2, [UserOp::InsertBlockAt(rank=0, text="x")])
  let mut nested_commit_rejected = false
  let mut nested_submit_rejected = false
  let mut nested_capture_rejected = false
  let mut nested_undo_rejected = false
  let mut nested_redo_rejected = false
  let mut nested_trunc_rejected = false
  let v0 = s2.snapshot().version_id()
  let outer = commit_batch_with_hook(
    s2,
    [UserOp::InsertText(node_id=a2, offset=0, text="outer-")],
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
    before_step=_ => {
      try
        ignore(
          commit_batch(
            s2,
            [UserOp::InsertBlockAt(rank=0, text="inner")],
            permissions=@base.PermissionSet::all(),
            budget=wb_budget(),
            cancel=@base.CancellationToken::new(),
          ),
        )
      catch {
        @base.InvalidTarget(..) => nested_commit_rejected = true
        _ => ()
      }
      try
        ignore(
          submit_candidate(
            s2,
            pre_cand,
            permissions=@base.PermissionSet::all(),
            budget=wb_budget(),
            cancel=@base.CancellationToken::new(),
          ),
        )
      catch {
        @base.InvalidTarget(..) => nested_submit_rejected = true
        _ => ()
      }
      try
        ignore(capture_candidate(s2, [UserOp::InsertBlockAt(rank=0, text="y")]))
      catch {
        @base.InvalidTarget(..) => nested_capture_rejected = true
        _ => ()
      }
      try ignore(undo(s2)) catch {
        @base.InvalidTarget(..) => nested_undo_rejected = true
        _ => ()
      }
      try ignore(redo(s2)) catch {
        @base.InvalidTarget(..) => nested_redo_rejected = true
        _ => ()
      }
      try truncate_history(s2, v0) catch {
        @base.InvalidTarget(..) => nested_trunc_rejected = true
        _ => ()
      }
    },
  )
  assert_true(nested_commit_rejected)
  assert_true(nested_submit_rejected)
  assert_true(nested_capture_rejected)
  assert_true(nested_undo_rejected)
  assert_true(nested_redo_rejected)
  assert_true(nested_trunc_rejected)
  assert_false(s2.in_transaction)
  assert_eq(wb_text(outer.snapshot()), "outer-first|second")
  // Lock is released and allocator never rewound behind any live node.
  let after = commit_batch(
    s2,
    [UserOp::InsertBlockAt(rank=0, text="later")],
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(wb_text(after.snapshot()), "later|outer-first|second")
  for i in 0..<after.snapshot().block_count() {
    assert_true(
      s2.high_water_marks().node_id() >= after.snapshot().get_block(i).unwrap().id,
    )
  }

  // Case C: nested commit inside submit_candidate_with_hook rejected too.
  let s3 = wb_tx_session()
  let cand3 = capture_candidate(s3, [UserOp::InsertBlockAt(rank=0, text="ok")])
  let mut inner_rejected3 = false
  let res3 = submit_candidate_with_hook(
    s3,
    cand3,
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
    before_step=_ => {
      try
        ignore(
          commit_batch(
            s3,
            [UserOp::InsertBlockAt(rank=0, text="bad")],
            permissions=@base.PermissionSet::all(),
            budget=wb_budget(),
            cancel=@base.CancellationToken::new(),
          ),
        )
      catch {
        @base.InvalidTarget(..) => inner_rejected3 = true
        _ => ()
      }
    },
  )
  assert_true(inner_rejected3)
  assert_eq(wb_text(res3.snapshot()), "ok|first|second")
}

///|
test "P1-01 wb: missing commit_edits edge rejects stale selection candidate" {
  let s = wb_tx_session()
  let first = s.snapshot().get_block(0).unwrap()
  let caret = TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=AnchorAffinity::After,
    captured_rev=first.rev,
  )
  let c = capture_candidate(s, [
    UserOp::SetSelection(selection=Selection::caret(caret)),
  ])
  let next = commit_batch(
    s,
    [UserOp::InsertText(node_id=first.id, offset=0, text="xyz")],
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
  )
  s.commit_edits = s.commit_edits.remove(next.snapshot().version_id().value())
  try
    ignore(
      submit_candidate(
        s,
        c,
        permissions=@base.PermissionSet::all(),
        budget=wb_budget(),
        cancel=@base.CancellationToken::new(),
      ),
    )
  catch {
    @base.CandidateConflict(..) => ()
    err => fail("expected CandidateConflict, got \{Repr(err)}")
  } noraise {
    _ => fail("expected stale selection without edit history to fail")
  }
}

///|
test "P0-03 wb: reload_from_snapshot rejects corrupted snapshot resource tables" {
  let s = wb_tx_session()
  let a = s.snapshot().get_block(0).unwrap().id
  let res = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(10UL),
    content_digest="sha256:wb-integrity",
    byte_length=32,
    origin=@base.ResourceOrigin::EmbeddedOriginal("img.png"),
    export_policy=@base.ExportPolicy::Allowed,
    reconstructible=true,
  )
  let valid = commit_batch(
    s,
    [UserOp::AttachResource(node_id=a, resource=res)],
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
  ).snapshot()

  // 1. Dangling resource reference (empty table while block still references id 10).
  let dangling : Snapshot = { ..valid, resources: ResourceTable::empty() }
  try
    ignore(
      Session::reload_from_snapshot(
        dangling,
        allocator=IdentityAllocator::new(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation for dangling ref, got \{Repr(err)}")
  } noraise {
    _ => fail("expected dangling snapshot reload to fail")
  }

  // 2. Dangling resource reference even when total_block_resource_refs is forged to 0.
  let forged_dangling : Snapshot = {
    ..valid,
    resources: ResourceTable::empty(),
    total_block_resource_refs: 0,
  }
  try
    ignore(
      Session::reload_from_snapshot(
        forged_dangling,
        allocator=IdentityAllocator::new(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err =>
      fail("expected ResourceViolation for forged dangling ref, got \{Repr(err)}")
  } noraise {
    _ => fail("expected forged dangling snapshot reload to fail")
  }

  // 3. Mismatched ref_count (table claims 2, block has 1).
  let bad_count_table = valid.resources.retain(res)
  let bad_count : Snapshot = {
    ..valid,
    resources: bad_count_table,
    total_block_resource_refs: 2,
  }
  try
    ignore(
      Session::reload_from_snapshot(
        bad_count,
        allocator=IdentityAllocator::new(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err =>
      fail("expected ResourceViolation for ref_count mismatch, got \{Repr(err)}")
  } noraise {
    _ => fail("expected mismatched ref_count snapshot reload to fail")
  }

  // 4. Zero-ref orphan entry in resource table.
  let orphan_res = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(99UL),
    content_digest="sha256:orphan",
    byte_length=16,
    origin=@base.ResourceOrigin::DerivedCache("orphan"),
    export_policy=@base.ExportPolicy::Allowed,
    reconstructible=true,
  )
  let zero_ref_entries = valid.resources.entries.set(99UL, {
    resource: orphan_res,
    ref_count: 0,
  })
  let zero_orphan : Snapshot = {
    ..valid,
    resources: {
      entries: zero_ref_entries,
      total_bytes: valid.resources.total_bytes + 16,
      total_refs: valid.resources.total_refs,
    },
  }
  try
    ignore(
      Session::reload_from_snapshot(
        zero_orphan,
        allocator=IdentityAllocator::new(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err =>
      fail("expected ResourceViolation for zero-ref orphan, got \{Repr(err)}")
  } noraise {
    _ => fail("expected zero-ref orphan snapshot reload to fail")
  }

  // 5. Unreferenced orphan entry with ref_count = 1.
  let unref_table = valid.resources.retain(orphan_res)
  let unref_orphan : Snapshot = {
    ..valid,
    resources: unref_table,
    total_block_resource_refs: unref_table.total_refs,
  }
  try
    ignore(
      Session::reload_from_snapshot(
        unref_orphan,
        allocator=IdentityAllocator::new(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err =>
      fail("expected ResourceViolation for unreferenced orphan, got \{Repr(err)}")
  } noraise {
    _ => fail("expected unreferenced orphan snapshot reload to fail")
  }
}

///|
test "P58.1C wb: replay_from_snapshot rejects corrupted initial snapshot resources" {
  let origin = "sha256:wb-lock"
  let s = wb_tx_session()
  let a = s.snapshot().get_block(0).unwrap().id
  let res = @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(11UL),
    content_digest="sha256:wb-replay-res",
    byte_length=24,
    origin=@base.ResourceOrigin::EmbeddedOriginal("r.png"),
    export_policy=@base.ExportPolicy::Allowed,
    reconstructible=true,
  )
  let valid = commit_batch(
    s,
    [UserOp::AttachResource(node_id=a, resource=res)],
    permissions=@base.PermissionSet::all(),
    budget=wb_budget(),
    cancel=@base.CancellationToken::new(),
  ).snapshot()
  let dangling : Snapshot = { ..valid, resources: ResourceTable::empty() }
  try
    ignore(
      replay_from_snapshot(
        dangling,
        expected_origin_digest=origin,
        change_sets=[],
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err =>
      fail(
        "expected ResourceViolation for corrupted replay snapshot, got \{Repr(err)}",
      )
  } noraise {
    _ => fail("expected corrupted initial snapshot replay to fail")
  }
}
