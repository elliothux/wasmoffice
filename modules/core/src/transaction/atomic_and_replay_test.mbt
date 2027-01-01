///|
priv struct TxRng {
  mut state : UInt
}

///|
fn TxRng::new(seed : UInt) -> TxRng {
  { state: if seed == 0U { 0x581C_2026U } else { seed } }
}

///|
fn TxRng::next_u32(self : TxRng) -> UInt {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  self.state = x
  x
}

///|
fn TxRng::next_int(self : TxRng, bound : Int) -> Int {
  if bound <= 1 {
    0
  } else {
    (self.next_u32() % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
}

///|
fn test_budget(
  max_ops? : Int = 1024,
  max_nodes? : Int = 4096,
  max_bytes? : Int = 1048576,
  max_resources? : Int = 256,
) -> @base.Budget raise {
  @base.Budget::new(max_ops~, max_nodes~, max_bytes~, max_resources~)
}

///|
fn test_res(
  id : UInt64,
  digest : String,
  bytes : Int,
  origin : @base.ResourceOrigin,
  policy : @base.ExportPolicy,
) -> @base.LogicalResourceRef raise {
  @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(id),
    content_digest=digest,
    byte_length=bytes,
    origin~,
    export_policy=policy,
    reconstructible=true,
  )
}

///|
fn assert_session_unchanged(
  session : @transaction.Session,
  expected_fp : String,
  expected_undo : Int,
  expected_redo : Int,
  expected_res_count : Int,
  expected_res_bytes : Int,
  expected_floors : @transaction.IdentityFloors,
) -> Unit raise {
  assert_eq(@transaction.snapshot_fingerprint(session.snapshot()), expected_fp)
  assert_eq(session.undo_depth(), expected_undo)
  assert_eq(session.redo_depth(), expected_redo)
  assert_eq(session.active_resource_count(), expected_res_count)
  assert_eq(session.active_resource_bytes(), expected_res_bytes)
  assert_eq(session.high_water_marks(), expected_floors)
}

///|
fn assert_resource_refcounts_exact(snap : @transaction.Snapshot) -> Unit raise {
  let counts : Map[UInt64, Int] = Map([])
  let entries = snap.blocks().to_array()
  for entry in entries {
    for rid in entry.payload.resources() {
      let key = rid.value()
      let prev = match counts.get(key) {
        Some(c) => c
        None => 0
      }
      counts[key] = prev + 1
    }
  }
  let table_entries = snap.resources().to_sorted_entries()
  assert_eq(table_entries.length(), counts.length())
  for entry in table_entries {
    let key = entry.resource().id().value()
    assert_eq(counts.get(key), Some(entry.ref_count()))
  }
}

///|
fn assert_replay_mismatch(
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
test "P58.1C step 1: mid-batch fault injection leaves session 100% unchanged" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(100UL),
    origin_digest="sha256:atomic",
    initial_texts=["alpha", "beta"],
  )
  let a_id = session.snapshot().get_block(0).unwrap().id
  let a_rev = session.snapshot().get_block(0).unwrap().rev
  let b_entry = session.snapshot().get_block(1).unwrap()
  let r1 = test_res(
    1UL,
    "sha256:asset",
    100,
    @base.ResourceOrigin::EmbeddedOriginal("media/1.png"),
    @base.ExportPolicy::Allowed,
  )
  let r1_conflict = test_res(
    1UL,
    "sha256:asset",
    100,
    @base.ResourceOrigin::UserUpload("spoof.png"),
    @base.ExportPolicy::Restricted(reason="nda"),
  )
  let sel_a = @transaction.Selection::caret(
    @transaction.TextAnchor::new(
      node_id=a_id,
      offset=2,
      affinity=@transaction.AnchorAffinity::After,
      captured_rev=a_rev,
    ),
  )
  let fp0 = @transaction.snapshot_fingerprint(session.snapshot())
  let floors0 = session.high_water_marks()
  let all_perms = @base.PermissionSet::all()
  let ok_budget = test_budget()

  // (a) PermissionDenied at step 4 (missing EditStructure for InsertBlockAt).
  try
    ignore(
      @transaction.commit_batch(
        session,
        [
          @transaction.UserOp::SetSelection(selection=sel_a),
          @transaction.UserOp::InsertText(node_id=a_id, offset=5, text="!"),
          @transaction.UserOp::AttachResource(node_id=a_id, resource=r1),
          @transaction.UserOp::InsertBlockAt(rank=0, text="denied"),
        ],
        permissions=@base.PermissionSet::from_array([
          @base.Permission::Read,
          @base.Permission::EditContent,
          @base.Permission::ManageResources,
        ]),
        budget=ok_budget,
        cancel=@base.CancellationToken::new(),
      ),
    )
  catch {
    @base.PermissionDenied(permission=@base.Permission::EditStructure, ..) => ()
    err => fail("expected PermissionDenied(EditStructure), got \{Repr(err)}")
  } noraise {
    _ => fail("expected PermissionDenied")
  }
  assert_session_unchanged(session, fp0, 0, 0, 0, 0, floors0)

  // (b) BudgetExceeded across all 4 dimensions at step 4.
  let b_ops = test_budget(max_ops=3)
  let b_nodes = test_budget(max_nodes=2)
  // Initial texts "alpha" (5) + "beta" (4) = 9 UTF-16 code units = 18 bytes.
  // Step 1 adds "!" (+2 bytes), step 2 adds r1 (+100 bytes) => 120 bytes fits in 120,
  // step 4 adds "X" (+2 bytes) => 122 > 120.
  let b_bytes = test_budget(max_bytes=120)
  let b_res = test_budget(max_resources=1)
  let r2 = test_res(
    2UL,
    "sha256:asset-2",
    10,
    @base.ResourceOrigin::UserUpload("2.png"),
    @base.ExportPolicy::Allowed,
  )
  let budget_cases : Array[(String, @base.Budget, @transaction.UserOp)] = [
    ("ops", b_ops, @transaction.UserOp::InsertText(node_id=a_id, offset=0, text="z")),
    ("nodes", b_nodes, @transaction.UserOp::InsertBlockAt(rank=0, text="z")),
    ("bytes", b_bytes, @transaction.UserOp::InsertText(node_id=a_id, offset=0, text="X")),
    ("resources", b_res, @transaction.UserOp::AttachResource(node_id=a_id, resource=r2)),
  ]
  for case_item in budget_cases {
    let (expected_kind, bud, step4) = case_item
    try
      ignore(
        @transaction.commit_batch(
          session,
          [
            @transaction.UserOp::SetSelection(selection=sel_a),
            @transaction.UserOp::InsertText(node_id=a_id, offset=5, text="!"),
            @transaction.UserOp::AttachResource(node_id=a_id, resource=r1),
            step4,
          ],
          permissions=all_perms,
          budget=bud,
          cancel=@base.CancellationToken::new(),
        ),
      )
    catch {
      @base.BudgetExceeded(kind~, ..) => assert_eq(kind, expected_kind)
      err => fail("expected BudgetExceeded(\{expected_kind}), got \{Repr(err)}")
    } noraise {
      _ => fail("expected BudgetExceeded(\{expected_kind})")
    }
    assert_session_unchanged(session, fp0, 0, 0, 0, 0, floors0)
  }

  // (c) Pre-cancelled token leaves session unchanged (mid-batch hook test lives in wbtest).
  let cancel_pre = @base.CancellationToken::new()
  cancel_pre.cancel(reason="aborted before batch")
  try
    ignore(
      @transaction.commit_batch(
        session,
        [
          @transaction.UserOp::SetSelection(selection=sel_a),
          @transaction.UserOp::InsertText(node_id=a_id, offset=5, text="!"),
          @transaction.UserOp::AttachResource(node_id=a_id, resource=r1),
          @transaction.UserOp::InsertText(node_id=a_id, offset=0, text="never"),
        ],
        permissions=all_perms,
        budget=ok_budget,
        cancel=cancel_pre,
      ),
    )
  catch {
    @base.Cancelled(reason~) => assert_eq(reason, "aborted before batch")
    err => fail("expected Cancelled, got \{Repr(err)}")
  } noraise {
    _ => fail("expected Cancelled")
  }
  assert_session_unchanged(session, fp0, 0, 0, 0, 0, floors0)

  // (d) InvalidTarget and InvalidAnchor at step 4.
  try
    ignore(
      @transaction.commit_batch(
        session,
        [
          @transaction.UserOp::SetSelection(selection=sel_a),
          @transaction.UserOp::InsertText(node_id=a_id, offset=5, text="!"),
          @transaction.UserOp::AttachResource(node_id=a_id, resource=r1),
          @transaction.UserOp::DeleteBlock(node_id=@base.NodeId::new(999UL)),
        ],
        permissions=all_perms,
        budget=ok_budget,
        cancel=@base.CancellationToken::new(),
      ),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidTarget")
  }
  assert_session_unchanged(session, fp0, 0, 0, 0, 0, floors0)

  let bad_sel = @transaction.Selection::caret(
    @transaction.TextAnchor::new(
      node_id=b_entry.id,
      offset=500,
      affinity=@transaction.AnchorAffinity::Before,
      captured_rev=b_entry.rev,
    ),
  )
  try
    ignore(
      @transaction.commit_batch(
        session,
        [
          @transaction.UserOp::SetSelection(selection=sel_a),
          @transaction.UserOp::InsertText(node_id=a_id, offset=5, text="!"),
          @transaction.UserOp::AttachResource(node_id=a_id, resource=r1),
          @transaction.UserOp::SetSelection(selection=bad_sel),
        ],
        permissions=all_perms,
        budget=ok_budget,
        cancel=@base.CancellationToken::new(),
      ),
    )
  catch {
    @base.InvalidAnchor(..) => ()
    err => fail("expected InvalidAnchor, got \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidAnchor")
  }
  assert_session_unchanged(session, fp0, 0, 0, 0, 0, floors0)

  // (e) ResourceViolation on ID collision across isolation domains at step 4.
  try
    ignore(
      @transaction.commit_batch(
        session,
        [
          @transaction.UserOp::SetSelection(selection=sel_a),
          @transaction.UserOp::InsertText(node_id=a_id, offset=5, text="!"),
          @transaction.UserOp::AttachResource(node_id=a_id, resource=r1),
          @transaction.UserOp::AttachResource(node_id=a_id, resource=r1_conflict),
        ],
        permissions=all_perms,
        budget=ok_budget,
        cancel=@base.CancellationToken::new(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation, got \{Repr(err)}")
  } noraise {
    _ => fail("expected ResourceViolation")
  }
  assert_session_unchanged(session, fp0, 0, 0, 0, 0, floors0)
}

///|
test "P58.1C step 1b: resource isolation across identical digests and export policy" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(101UL),
    origin_digest="sha256:res-isolation",
    initial_texts=["block"],
  )
  let b0 = session.snapshot().get_block(0).unwrap().id
  let same_digest = "sha256:identical-bytes"
  let r_pub = test_res(
    10UL,
    same_digest,
    32,
    @base.ResourceOrigin::EmbeddedOriginal("img/pub.png"),
    @base.ExportPolicy::Allowed,
  )
  let r_priv = test_res(
    11UL,
    same_digest,
    32,
    @base.ResourceOrigin::UserUpload("secret.png"),
    @base.ExportPolicy::Restricted(reason="confidential"),
  )
  let out = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::AttachResource(node_id=b0, resource=r_pub),
      @transaction.UserOp::AttachResource(node_id=b0, resource=r_priv),
    ],
    permissions=@base.PermissionSet::all(),
    budget=test_budget(),
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(out.snapshot().active_resource_count(), 2)
  assert_eq(out.snapshot().active_resource_bytes(), 64)
  assert_false(
    out.snapshot().resources().same_isolation_domain(r_pub.id(), r_priv.id()),
  )
  assert_eq(
    @transaction.require_exportable_resource(
      out.snapshot(),
      r_pub.id(),
      permissions=@base.PermissionSet::from_array([
        @base.Permission::ExportResources,
      ]),
    ),
    r_pub,
  )
  try
    ignore(
      @transaction.require_exportable_resource(
        out.snapshot(),
        r_priv.id(),
        permissions=@base.PermissionSet::all(),
      ),
    )
  catch {
    @base.ResourceViolation(..) => ()
    err => fail("expected ResourceViolation, got \{Repr(err)}")
  } noraise {
    _ => fail("expected restricted resource export to fail")
  }
}

///|
test "P58.1C step 2: full undo, full redo, deterministic replay, and negative controls" {
  let origin = "sha256:replay-origin"
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(200UL),
    origin_digest=origin,
    initial_texts=["Hello world", "Second line", "Third line"],
  )
  let initial = session.snapshot()
  let initial_sem = @transaction.semantic_fingerprint(initial)
  let b0 = initial.get_block(0).unwrap().id
  let b1 = initial.get_block(1).unwrap().id
  let b2 = initial.get_block(2).unwrap().id
  let perms = @base.PermissionSet::all()
  let budget = test_budget()
  let cancel = @base.CancellationToken::new()
  let r1 = test_res(
    1UL,
    "sha256:res-a",
    48,
    @base.ResourceOrigin::EmbeddedOriginal("a.bin"),
    @base.ExportPolicy::Allowed,
  )
  let r2 = test_res(
    2UL,
    "sha256:res-b",
    96,
    @base.ResourceOrigin::UserUpload("b.bin"),
    @base.ExportPolicy::Allowed,
  )

  let changes : Array[@transaction.ChangeSet] = []
  let o1 = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::ReplaceText(node_id=b0, offset=6, length=5, text="MoonBit"),
      @transaction.UserOp::AttachResource(node_id=b0, resource=r1),
      @transaction.UserOp::SplitBlock(node_id=b0, offset=5),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  changes.push(o1.change_set().unwrap())

  let o2 = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::CopyBlock(node_id=b0, after_node_id=Some(b2)),
      @transaction.UserOp::AttachResource(node_id=b1, resource=r2),
      @transaction.UserOp::MoveRange(start_rank=2, count=1, dest_rank=0),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  changes.push(o2.change_set().unwrap())

  let b0_now = session.snapshot().get_block_by_id(b0).unwrap()
  let o3 = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::SetSelection(
        selection=@transaction.Selection::caret(
          @transaction.TextAnchor::new(
            node_id=b0_now.id,
            offset=2,
            affinity=@transaction.AnchorAffinity::After,
            captured_rev=b0_now.rev,
          ),
        ),
      ),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  changes.push(o3.change_set().unwrap())

  let o4 = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::DetachResource(node_id=b1, resource_id=r2.id()),
      @transaction.UserOp::MergeWithNext(node_id=b0),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  changes.push(o4.change_set().unwrap())

  let final_snap = session.snapshot()
  let final_fp = @transaction.snapshot_fingerprint(final_snap)
  let final_sem = @transaction.semantic_fingerprint(final_snap)
  assert_resource_refcounts_exact(final_snap)
  final_snap.blocks().verify_invariants()

  // Full undo restores exact initial semantics and zero active resources.
  let mut undone_count = 0
  while @transaction.undo(session) is Some(_) {
    undone_count += 1
  }
  assert_eq(undone_count, 4)
  assert_eq(@transaction.semantic_fingerprint(session.snapshot()), initial_sem)
  assert_eq(session.snapshot().active_resource_count(), 0)
  assert_eq(
    session.snapshot().content_revision(),
    initial.content_revision(),
  )
  assert_true(session.snapshot().revision() > final_snap.revision())

  // Full redo restores exact final semantics and resources.
  let mut redone_count = 0
  while @transaction.redo(session) is Some(_) {
    redone_count += 1
  }
  assert_eq(redone_count, 4)
  assert_eq(@transaction.semantic_fingerprint(session.snapshot()), final_sem)
  assert_eq(
    session.snapshot().content_revision(),
    final_snap.content_revision(),
  )
  assert_resource_refcounts_exact(session.snapshot())

  // Pure caller-owned replay matches final snapshot fingerprint bit-for-bit.
  let replayed = @transaction.replay_from_snapshot(
    initial,
    expected_origin_digest=origin,
    change_sets=changes,
    expected_final_version=final_snap.version_id(),
  )
  assert_eq(@transaction.snapshot_fingerprint(replayed), final_fp)
  assert_eq(replayed, final_snap)

  // Negative replay controls:
  // (a) Replaced origin digest.
  assert_replay_mismatch(() => {
    ignore(
      @transaction.replay_from_snapshot(
        initial,
        expected_origin_digest="sha256:wrong-origin",
        change_sets=changes,
        expected_final_version=final_snap.version_id(),
      ),
    )
  })
  // (b) Skipped middle batch.
  assert_replay_mismatch(() => {
    ignore(
      @transaction.replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[changes[0], changes[2], changes[3]],
        expected_final_version=final_snap.version_id(),
      ),
    )
  })
  // (c) Out-of-order batches.
  assert_replay_mismatch(() => {
    ignore(
      @transaction.replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[changes[1], changes[0], changes[2], changes[3]],
        expected_final_version=final_snap.version_id(),
      ),
    )
  })
  // (d) Truncated input vs expected_final_version.
  assert_replay_mismatch(() => {
    ignore(
      @transaction.replay_from_snapshot(
        initial,
        expected_origin_digest=origin,
        change_sets=[changes[0], changes[1]],
        expected_final_version=final_snap.version_id(),
      ),
    )
  })
}

///|
test "P58.1C step 3: selection-only keeps ContentRevision stable and close drops resources to zero" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(300UL),
    origin_digest="sha256:sel-close",
    initial_texts=["paragraph"],
  )
  let p0 = session.snapshot().get_block(0).unwrap()
  let r1 = test_res(
    1UL,
    "sha256:font-1",
    2048,
    @base.ResourceOrigin::EmbeddedOriginal("font.ttf"),
    @base.ExportPolicy::Allowed,
  )
  let perms = @base.PermissionSet::all()
  let budget = test_budget()
  let cancel = @base.CancellationToken::new()

  let after_res = @transaction.commit_batch(
    session,
    [@transaction.UserOp::AttachResource(node_id=p0.id, resource=r1)],
    permissions=perms,
    budget~,
    cancel~,
  )
  let crev1 = after_res.snapshot().content_revision()
  let rev1 = after_res.snapshot().revision()
  assert_eq(session.active_resource_count(), 1)
  assert_eq(session.active_resource_bytes(), 2048)

  let after_sel = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::SetSelection(
        selection=@transaction.Selection::caret(
          @transaction.TextAnchor::new(
            node_id=p0.id,
            offset=4,
            affinity=@transaction.AnchorAffinity::Before,
            captured_rev=after_res.snapshot().get_block(0).unwrap().rev,
          ),
        ),
      ),
    ],
    permissions=@base.PermissionSet::read_only(),
    budget~,
    cancel~,
  )
  assert_eq(after_sel.snapshot().content_revision(), crev1)
  assert_true(after_sel.snapshot().revision() > rev1)
  assert_false(after_sel.change_set().unwrap().content_changed())

  let pre_close_snap = session.snapshot()
  @transaction.close(session)
  assert_true(session.is_closed())
  assert_eq(session.active_resource_count(), 0)
  assert_eq(session.active_resource_bytes(), 0)
  assert_eq(session.undo_depth(), 0)
  assert_eq(session.redo_depth(), 0)
  assert_eq(session.history_depth(), 0)
  assert_true(session.is_history_truncated())
  assert_eq(session.try_snapshot(), None)
  try ignore(session.snapshot()) catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget from closed snapshot(), got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed session.snapshot() to raise")
  }
  // Previously obtained immutable snapshot stays intact.
  assert_eq(pre_close_snap.active_resource_count(), 1)

  // Calling close again is idempotent.
  @transaction.close(session)
  // All mutations after close fail cleanly.
  try
    ignore(
      @transaction.commit_batch(
        session,
        [@transaction.UserOp::InsertText(node_id=p0.id, offset=0, text="x")],
        permissions=perms,
        budget~,
        cancel~,
      ),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget after close, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed session to reject commit_batch")
  }
  try ignore(@transaction.undo(session)) catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget after close, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed session to reject undo")
  }
}

///|
test "P58.1C step 3b: fixed-seed 0x581C2026 property fuzz and deterministic cross-backend digest" {
  let rng = TxRng::new(0x581C_2026U)
  let origin = "sha256:fuzz-581c2026"
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(0x581C_2026UL),
    origin_digest=origin,
    initial_texts=["seed-0", "seed-1", "seed-2", "seed-3"],
  )
  let initial = session.snapshot()
  let initial_sem = @transaction.semantic_fingerprint(initial)
  let perms = @base.PermissionSet::all()
  let budget = test_budget(max_ops=16, max_nodes=64, max_bytes=16384, max_resources=16)
  let changes : Array[@transaction.ChangeSet] = []
  let mut fault_rollbacks = 0
  let mut next_res_id = 1UL

  for step in 0..<80 {
    let snap = session.snapshot()
    let len = snap.block_count()
    let choice = rng.next_int(10)
    if choice == 0 && len > 0 {
      // Inject a mid-batch fault and verify 100% rollback.
      let target = snap.get_block(rng.next_int(len)).unwrap()
      let res = test_res(
        next_res_id,
        "sha256:fault-\{step}",
        16,
        @base.ResourceOrigin::DerivedCache("tmp-\{step}"),
        @base.ExportPolicy::Allowed,
      )
      next_res_id += 1UL
      let fp_before = @transaction.snapshot_fingerprint(snap)
      let floors_before = session.high_water_marks()
      let u_before = session.undo_depth()
      let r_before = session.redo_depth()
      let cancel = @base.CancellationToken::new()
      let fault_kind = rng.next_int(3)
      let failed = try {
        match fault_kind {
          0 =>
            ignore(
              @transaction.commit_batch(
                session,
                [
                  @transaction.UserOp::InsertText(node_id=target.id, offset=0, text="tmp"),
                  @transaction.UserOp::AttachResource(node_id=target.id, resource=res),
                  @transaction.UserOp::InsertBlockAt(rank=0, text="bad"),
                ],
                permissions=@base.PermissionSet::from_array([
                  @base.Permission::EditContent,
                  @base.Permission::ManageResources,
                ]),
                budget~,
                cancel~,
              ),
            )
          1 => {
            cancel.cancel(reason="fuzz")
            ignore(
              @transaction.commit_batch(
                session,
                [
                  @transaction.UserOp::InsertText(node_id=target.id, offset=0, text="tmp"),
                  @transaction.UserOp::AttachResource(node_id=target.id, resource=res),
                  @transaction.UserOp::InsertText(node_id=target.id, offset=0, text="cut"),
                ],
                permissions=perms,
                budget~,
                cancel~,
              ),
            )
          }
          _ =>
            ignore(
              @transaction.commit_batch(
                session,
                [
                  @transaction.UserOp::InsertText(node_id=target.id, offset=0, text="tmp"),
                  @transaction.UserOp::AttachResource(node_id=target.id, resource=res),
                  @transaction.UserOp::DeleteBlock(node_id=@base.NodeId::new(99999UL)),
                ],
                permissions=perms,
                budget~,
                cancel~,
              ),
            )
        }
        false
      } catch {
        _ => true
      }
      assert_true(failed)
      assert_session_unchanged(
        session,
        fp_before,
        u_before,
        r_before,
        snap.active_resource_count(),
        snap.active_resource_bytes(),
        floors_before,
      )
      fault_rollbacks += 1
      continue
    }

    let ops : Array[@transaction.UserOp] = []
    if len == 0 || choice == 1 {
      let at = rng.next_int(len + 1)
      ops.push(@transaction.UserOp::InsertBlockAt(rank=at, text="blk-\{step}"))
    } else if choice == 2 {
      let target = snap.get_block(rng.next_int(len)).unwrap()
      let off = rng.next_int(target.payload.length() + 1)
      ops.push(@transaction.UserOp::InsertText(node_id=target.id, offset=off, text="+\{step}"))
    } else if choice == 3 {
      let target = snap.get_block(rng.next_int(len)).unwrap()
      let tlen = target.payload.length()
      let off = if tlen == 0 { 0 } else { rng.next_int(tlen) }
      let dlen = if tlen - off == 0 { 0 } else { 1 + rng.next_int(tlen - off) }
      ops.push(@transaction.UserOp::DeleteText(node_id=target.id, offset=off, length=dlen))
    } else if choice == 4 && len < 24 {
      let target = snap.get_block(rng.next_int(len)).unwrap()
      let off = rng.next_int(target.payload.length() + 1)
      ops.push(@transaction.UserOp::SplitBlock(node_id=target.id, offset=off))
    } else if choice == 5 && len >= 2 {
      let idx = rng.next_int(len - 1)
      let target = snap.get_block(idx).unwrap()
      ops.push(@transaction.UserOp::MergeWithNext(node_id=target.id))
    } else if choice == 6 && len >= 2 {
      let start = rng.next_int(len)
      let max_cnt = len - start
      let cnt = 1 + rng.next_int(if max_cnt > 3 { 3 } else { max_cnt })
      let dest = rng.next_int(len - cnt + 1)
      ops.push(@transaction.UserOp::MoveRange(start_rank=start, count=cnt, dest_rank=dest))
    } else if choice == 7 && len < 24 {
      let src = snap.get_block(rng.next_int(len)).unwrap()
      let after = if rng.next_int(2) == 0 {
        None
      } else {
        Some(snap.get_block(rng.next_int(len)).unwrap().id)
      }
      ops.push(@transaction.UserOp::CopyBlock(node_id=src.id, after_node_id=after))
    } else if choice == 8 && snap.active_resource_count() < 12 {
      let target = snap.get_block(rng.next_int(len)).unwrap()
      let r = test_res(
        next_res_id,
        "sha256:fuzz-\{step}",
        8 + rng.next_int(64),
        @base.ResourceOrigin::UserUpload("u-\{step}.bin"),
        @base.ExportPolicy::Allowed,
      )
      next_res_id += 1UL
      ops.push(@transaction.UserOp::AttachResource(node_id=target.id, resource=r))
    } else {
      let target = snap.get_block(rng.next_int(len)).unwrap()
      let off = rng.next_int(target.payload.length() + 1)
      ops.push(
        @transaction.UserOp::SetSelection(
          selection=@transaction.Selection::caret(
            @transaction.TextAnchor::new(
              node_id=target.id,
              offset=off,
              affinity=if step % 2 == 0 {
                @transaction.AnchorAffinity::Before
              } else {
                @transaction.AnchorAffinity::After
              },
              captured_rev=target.rev,
            ),
          ),
        ),
      )
    }

    let out = @transaction.commit_batch(
      session,
      ops,
      permissions=perms,
      budget~,
      cancel=@base.CancellationToken::new(),
    )
    match out.change_set() {
      Some(cs) => changes.push(cs)
      None => ()
    }
    assert_resource_refcounts_exact(out.snapshot())
    out.snapshot().blocks().verify_invariants()
  }

  assert_true(fault_rollbacks > 0)
  let final_snap = session.snapshot()
  let final_fp = @transaction.snapshot_fingerprint(final_snap)
  let final_sem = @transaction.semantic_fingerprint(final_snap)

  // Full undo -> semantic equality with initial snapshot.
  let mut undos = 0
  while @transaction.undo(session) is Some(_) {
    undos += 1
  }
  assert_eq(undos, changes.length())
  assert_eq(@transaction.semantic_fingerprint(session.snapshot()), initial_sem)
  assert_eq(session.active_resource_count(), 0)

  // Full redo -> semantic equality with final snapshot.
  let mut redos = 0
  while @transaction.redo(session) is Some(_) {
    redos += 1
  }
  assert_eq(redos, changes.length())
  assert_eq(@transaction.semantic_fingerprint(session.snapshot()), final_sem)

  // Pure replay -> exact snapshot_fingerprint equality including version/rev/crev.
  let replayed = @transaction.replay_from_snapshot(
    initial,
    expected_origin_digest=origin,
    change_sets=changes,
    expected_final_version=final_snap.version_id(),
  )
  assert_eq(@transaction.snapshot_fingerprint(replayed), final_fp)
  assert_eq(replayed, final_snap)

  // Cross-backend deterministic digest check (verified identical on Native and WasmGC).
  inspect(final_fp, content="fnv128:671ef6d84ddd0bbcbe2215e53a4f3471")
  @transaction.close(session)
  assert_eq(session.active_resource_count(), 0)
}
