///|
fn generous_budget() -> @base.Budget raise {
  @base.Budget::new(
    max_ops=1024,
    max_nodes=4096,
    max_bytes=1048576,
    max_resources=256,
  )
}

///|
fn make_res(
  id : UInt64,
  digest : String,
  bytes : Int,
  origin : @base.ResourceOrigin,
  policy : @base.ExportPolicy,
  reconstructible? : Bool = true,
) -> @base.LogicalResourceRef raise {
  @base.LogicalResourceRef::new(
    id=@base.ResourceId::new(id),
    content_digest=digest,
    byte_length=bytes,
    origin~,
    export_policy=policy,
    reconstructible~,
  )
}

///|
fn assert_candidate_conflict(
  action : () -> Unit raise @base.CoreError,
) -> String raise {
  try action() catch {
    @base.CandidateConflict(reason~, ..) => reason
    err => fail("expected CandidateConflict, got \{Repr(err)}")
  } noraise {
    _ => fail("expected CandidateConflict, but succeeded")
  }
}

///|
fn assert_invalid_anchor(
  action : () -> Unit raise @base.CoreError,
) -> String raise {
  try action() catch {
    @base.InvalidAnchor(reason~, ..) => reason
    err => fail("expected InvalidAnchor, got \{Repr(err)}")
  } noraise {
    _ => fail("expected InvalidAnchor, but succeeded")
  }
}

///|
test "P58.1B step 1: G01 undo-fork ABA candidate rejected and new block intact" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(1UL),
    origin_digest="sha256:g01-aba",
    initial_texts=["root"],
  )
  let root_id = session.snapshot().get_block(0).unwrap().id
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()

  let old_commit = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertBlockAfter(after_node_id=Some(root_id), text="old")],
    permissions=perms,
    budget~,
    cancel~,
  )
  let old_entry = old_commit.snapshot().get_block(1).unwrap()
  assert_eq(old_entry.payload.text(), "old")

  let stale_delete = @transaction.capture_candidate(session, [
    @transaction.UserOp::DeleteBlock(node_id=old_entry.id),
  ])
  let _ = @transaction.undo(session).unwrap()
  assert_eq(session.snapshot().block_texts(), ["root"])

  let new_commit = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertBlockAfter(after_node_id=Some(root_id), text="new")],
    permissions=perms,
    budget~,
    cancel~,
  )
  let new_entry = new_commit.snapshot().get_block(1).unwrap()
  assert_eq(new_entry.payload.text(), "new")
  assert_true(new_entry.id != old_entry.id)
  assert_true(new_entry.rev != old_entry.rev)
  assert_false(
    session.is_verified_ancestor(
      stale_delete.base_version(),
      session.snapshot().version_id(),
    ),
  )

  let before_fp = @transaction.snapshot_fingerprint(session.snapshot())
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          session,
          stale_delete,
          permissions=perms,
          budget~,
          cancel~,
        ),
      )
    }),
  )
  assert_eq(@transaction.snapshot_fingerprint(session.snapshot()), before_fp)
  assert_eq(session.snapshot().block_texts(), ["root", "new"])
  assert_eq(session.snapshot().get_block(1).unwrap().id, new_entry.id)
  assert_eq(session.snapshot().get_block(1).unwrap().rev, new_entry.rev)
}

///|
test "P58.1B step 2: G01 divergent branch offset edit never creates N!EWbase" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(2UL),
    origin_digest="sha256:g01-newbase",
    initial_texts=["base"],
  )
  let base_id = session.snapshot().get_block(0).unwrap().id
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()

  let branch_a = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertText(node_id=base_id, offset=0, text="OLD")],
    permissions=perms,
    budget~,
    cancel~,
  )
  assert_eq(branch_a.snapshot().block_texts(), ["OLDbase"])
  let old_rev = branch_a.snapshot().get_block(0).unwrap().rev

  let cand_bang = @transaction.capture_candidate(session, [
    @transaction.UserOp::InsertText(node_id=base_id, offset=1, text="!"),
  ])
  let _ = @transaction.undo(session).unwrap()
  assert_eq(session.snapshot().block_texts(), ["base"])

  let branch_b = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertText(node_id=base_id, offset=0, text="NEW")],
    permissions=perms,
    budget~,
    cancel~,
  )
  assert_eq(branch_b.snapshot().block_texts(), ["NEWbase"])
  let new_rev = branch_b.snapshot().get_block(0).unwrap().rev
  assert_true(new_rev != old_rev)

  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          session,
          cand_bang,
          permissions=perms,
          budget~,
          cancel~,
        ),
      )
    }),
  )
  assert_eq(session.snapshot().block_texts(), ["NEWbase"])
  assert_eq(session.snapshot().get_block(0).unwrap().rev, new_rev)
}

///|
test "P58.1B step 2b: truncation and snapshot reload reject pre-boundary candidates and never collide" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(3UL),
    origin_digest="sha256:g01-trunc-reload",
    initial_texts=["alpha", "beta"],
  )
  let beta_id = session.snapshot().get_block(1).unwrap().id
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()

  let pre_cand = @transaction.capture_candidate(session, [
    @transaction.UserOp::InsertText(node_id=beta_id, offset=4, text="!"),
  ])
  let pre_version = session.snapshot().version_id()
  let alpha_id = session.snapshot().get_block(0).unwrap().id
  let c1 = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertText(node_id=alpha_id, offset=5, text="1")],
    permissions=perms,
    budget~,
    cancel~,
  )
  let c2 = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertText(node_id=alpha_id, offset=6, text="2")],
    permissions=perms,
    budget~,
    cancel~,
  )
  assert_true(
    session.is_verified_ancestor(pre_version, c2.snapshot().version_id()),
  )

  // Save snapshot and high-water marks before truncation for reload check.
  let saved_snap = session.snapshot()
  let saved_floors = session.high_water_marks()

  @transaction.truncate_history(session, c1.snapshot().version_id())
  assert_true(session.is_history_truncated())
  assert_false(
    session.is_verified_ancestor(pre_version, c2.snapshot().version_id()),
  )
  assert_true(
    session.is_verified_ancestor(
      c1.snapshot().version_id(),
      c2.snapshot().version_id(),
    ),
  )
  assert_eq(session.undo_depth(), 1)
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          session,
          pre_cand,
          permissions=perms,
          budget~,
          cancel~,
        ),
      )
    }),
  )
  assert_eq(session.snapshot().block_texts(), ["alpha12", "beta"])

  // Reload from snapshot using monotonic floors; pre-reload ancestors must be rejected.
  let reloaded_alloc = @transaction.IdentityAllocator::from_floors(
    node_id=saved_floors.node_id(),
    node_rev=saved_floors.node_rev(),
    version_id=saved_floors.version_id(),
    revision=saved_floors.revision(),
    content_revision=saved_floors.content_revision(),
    resource_id=saved_floors.resource_id(),
  )
  let reloaded = @transaction.Session::reload_from_snapshot(
    saved_snap,
    allocator=reloaded_alloc,
  )
  assert_true(reloaded.is_history_truncated())
  assert_false(
    reloaded.is_verified_ancestor(
      c1.snapshot().version_id(),
      reloaded.snapshot().version_id(),
    ),
  )
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          reloaded,
          pre_cand,
          permissions=perms,
          budget~,
          cancel~,
        ),
      )
    }),
  )
  let post_commit = @transaction.commit_batch(
    reloaded,
    [@transaction.UserOp::InsertBlockAfter(after_node_id=Some(beta_id), text="gamma")],
    permissions=perms,
    budget~,
    cancel~,
  )
  let gamma = post_commit.snapshot().get_block(2).unwrap()
  assert_true(gamma.id > saved_floors.node_id())
  assert_true(gamma.rev > saved_floors.node_rev())
  assert_true(post_commit.snapshot().version_id() > saved_floors.version_id())
  assert_true(post_commit.snapshot().revision() > saved_floors.revision())
  assert_true(
    post_commit.snapshot().content_revision() > saved_floors.content_revision(),
  )
}

///|
test "P58.1B step 3: unforked unrelated rebase, zero positional drift, and merge adjacency" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(4UL),
    origin_digest="sha256:g01-rebase",
    initial_texts=["AB", "C", "D"],
  )
  let id_ab = session.snapshot().get_block(0).unwrap().id
  let id_c = session.snapshot().get_block(1).unwrap().id
  let id_d = session.snapshot().get_block(2).unwrap().id
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()

  // Positional DeleteRange(2, 1) resolves strictly to NodeId(D) with zero block index.
  let del_d = @transaction.capture_candidate(session, [
    @transaction.UserOp::DeleteRange(start_rank=2, count=1),
  ])
  match del_d.resolved_ops()[0] {
    @transaction.ResolvedIdentityOp::RDeleteNodes(targets~) => {
      assert_eq(targets.length(), 1)
      assert_eq(targets[0].node_id(), id_d)
    }
    other => fail("expected RDeleteNodes, got \{Repr(other)}")
  }

  // Concurrent edit splits paragraph AB (shifting C and D down by 1 rank) and edits C.
  let _ = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::SplitBlock(node_id=id_ab, offset=1),
      @transaction.UserOp::InsertText(node_id=id_c, offset=1, text="!"),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  assert_eq(session.snapshot().block_texts(), ["A", "B", "C!", "D"])

  let rebased = @transaction.submit_candidate(
    session,
    del_d,
    permissions=perms,
    budget~,
    cancel~,
  )
  assert_true(rebased.rebased())
  assert_eq(rebased.snapshot().block_texts(), ["A", "B", "C!"])
  rebased.snapshot().blocks().verify_invariants()

  // Verify MergePair rejects non-adjacent pair after an insert lands between them.
  let merge_cand = @transaction.capture_candidate(session, [
    @transaction.UserOp::MergeWithNext(node_id=id_ab),
  ])
  let _ = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertBlockAfter(after_node_id=Some(id_ab), text="MID")],
    permissions=perms,
    budget~,
    cancel~,
  )
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          session,
          merge_cand,
          permissions=perms,
          budget~,
          cancel~,
        ),
      )
    }),
  )
  assert_eq(session.snapshot().block_texts(), ["A", "MID", "B", "C!"])
}

///|
test "P58.1B step 3b: cross-doc and cross-origin candidate rejection" {
  let s1 = @transaction.Session::new(
    doc_id=@base.DocumentId::new(10UL),
    origin_digest="sha256:doc-a",
    initial_texts=["hello"],
  )
  let s2 = @transaction.Session::new(
    doc_id=@base.DocumentId::new(11UL),
    origin_digest="sha256:doc-a",
    initial_texts=["hello"],
  )
  let s3 = @transaction.Session::new(
    doc_id=@base.DocumentId::new(10UL),
    origin_digest="sha256:doc-b",
    initial_texts=["hello"],
  )
  let n1 = s1.snapshot().get_block(0).unwrap().id
  let cand = @transaction.capture_candidate(s1, [
    @transaction.UserOp::InsertText(node_id=n1, offset=5, text="!"),
  ])
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()
  ignore(
    assert_candidate_conflict(() => {
      ignore(@transaction.submit_candidate(s2, cand, permissions=perms, budget~, cancel~))
    }),
  )
  ignore(
    assert_candidate_conflict(() => {
      ignore(@transaction.submit_candidate(s3, cand, permissions=perms, budget~, cancel~))
    }),
  )
}

///|
test "P58.1B step 3c: TextAnchor relocation across edits and deleted anchor rejection" {
  let n1 = @base.NodeId::new(1UL)
  let n2 = @base.NodeId::new(2UL)
  let r1 = @base.NodeRev::new(1UL)
  let before = @transaction.TextAnchor::new(
    node_id=n1,
    offset=3,
    affinity=@transaction.AnchorAffinity::Before,
    captured_rev=r1,
  )
  let after = @transaction.TextAnchor::new(
    node_id=n1,
    offset=3,
    affinity=@transaction.AnchorAffinity::After,
    captured_rev=r1,
  )

  // Insert at exact offset: Before sticks left, After shifts right.
  assert_eq(
    @transaction.relocate_anchor(before, @transaction.TextEdit::Insert(node_id=n1, offset=3, length=4)).offset(),
    3,
  )
  assert_eq(
    @transaction.relocate_anchor(after, @transaction.TextEdit::Insert(node_id=n1, offset=3, length=4)).offset(),
    7,
  )
  // Insert earlier shifts both; insert later leaves both unchanged.
  assert_eq(
    @transaction.relocate_anchor(before, @transaction.TextEdit::Insert(node_id=n1, offset=1, length=2)).offset(),
    5,
  )
  assert_eq(
    @transaction.relocate_anchor(after, @transaction.TextEdit::Insert(node_id=n1, offset=6, length=2)).offset(),
    3,
  )
  // Delete overlapping and before.
  assert_eq(
    @transaction.relocate_anchor(before, @transaction.TextEdit::Delete(node_id=n1, offset=0, length=2)).offset(),
    1,
  )
  assert_eq(
    @transaction.relocate_anchor(before, @transaction.TextEdit::Delete(node_id=n1, offset=2, length=5)).offset(),
    2,
  )
  // Replace spanning offset.
  assert_eq(
    @transaction.relocate_anchor(before, @transaction.TextEdit::Replace(node_id=n1, offset=1, deleted_len=4, inserted_len=9)).offset(),
    1,
  )
  assert_eq(
    @transaction.relocate_anchor(after, @transaction.TextEdit::Replace(node_id=n1, offset=1, deleted_len=4, inserted_len=9)).offset(),
    10,
  )
  // Split at exact offset: Before stays on n1, After migrates to n2 at offset 0.
  let split_b = @transaction.relocate_anchor(
    before,
    @transaction.TextEdit::Split(node_id=n1, offset=3, new_node_id=n2),
  )
  let split_a = @transaction.relocate_anchor(
    after,
    @transaction.TextEdit::Split(node_id=n1, offset=3, new_node_id=n2),
  )
  assert_eq((split_b.node_id(), split_b.offset()), (n1, 3))
  assert_eq((split_a.node_id(), split_a.offset()), (n2, 0))
  // Merge moves drop_id anchors onto keep_id shifted by join_offset.
  let merged = @transaction.relocate_anchor(
    @transaction.TextAnchor::new(
      node_id=n2,
      offset=2,
      affinity=@transaction.AnchorAffinity::Before,
      captured_rev=r1,
    ),
    @transaction.TextEdit::Merge(keep_id=n1, drop_id=n2, join_offset=5),
  )
  assert_eq((merged.node_id(), merged.offset()), (n1, 7))
  // DeleteNode raises InvalidAnchor.
  ignore(
    assert_invalid_anchor(() => {
      ignore(@transaction.relocate_anchor(before, @transaction.TextEdit::DeleteNode(node_id=n1)))
    }),
  )

  // resolve_anchor on live, deleted, and out-of-range offsets.
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(12UL),
    origin_digest="sha256:anchors",
    initial_texts=["abcdef"],
  )
  let blk = session.snapshot().get_block(0).unwrap()
  let live_anchor = @transaction.TextAnchor::new(
    node_id=blk.id,
    offset=4,
    affinity=@transaction.AnchorAffinity::After,
    captured_rev=blk.rev,
  )
  assert_eq(@transaction.resolve_anchor(session.snapshot(), live_anchor), (0, 4))
  let bad_offset = @transaction.TextAnchor::new(
    node_id=blk.id,
    offset=99,
    affinity=@transaction.AnchorAffinity::Before,
    captured_rev=blk.rev,
  )
  ignore(
    assert_invalid_anchor(() => {
      ignore(@transaction.resolve_anchor(session.snapshot(), bad_offset))
    }),
  )
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()
  let _ = @transaction.commit_batch(
    session,
    [@transaction.UserOp::DeleteBlock(node_id=blk.id)],
    permissions=perms,
    budget~,
    cancel~,
  )
  ignore(
    assert_invalid_anchor(() => {
      ignore(@transaction.resolve_anchor(session.snapshot(), live_anchor))
    }),
  )
}

///|
test "P58.1B step 3d: undo restores identity, CopyBlock mints new identity, Revision always increases" {
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(13UL),
    origin_digest="sha256:undo-copy-rev",
    initial_texts=["first", "second"],
  )
  let orig_first = session.snapshot().get_block(0).unwrap()
  let orig_second = session.snapshot().get_block(1).unwrap()
  let r0 = session.snapshot().revision()
  let perms = @base.PermissionSet::all()
  let budget = generous_budget()
  let cancel = @base.CancellationToken::new()

  let res1 = make_res(
    1UL,
    "sha256:img-1",
    64,
    @base.ResourceOrigin::UserUpload("a.png"),
    @base.ExportPolicy::Allowed,
  )
  let c1 = @transaction.commit_batch(
    session,
    [
      @transaction.UserOp::AttachResource(node_id=orig_first.id, resource=res1),
      @transaction.UserOp::CopyBlock(
        node_id=orig_first.id,
        after_node_id=Some(orig_second.id),
      ),
    ],
    permissions=perms,
    budget~,
    cancel~,
  )
  let r1 = c1.snapshot().revision()
  let copied = c1.snapshot().get_block(2).unwrap()
  assert_true(copied.id != orig_first.id)
  assert_true(copied.rev != orig_first.rev)
  assert_eq(copied.payload.text(), "first")
  assert_eq(c1.snapshot().resources().ref_count(res1.id()), 2)

  let u1 = @transaction.undo(session).unwrap()
  let r2 = u1.revision()
  assert_eq(u1.get_block(0).unwrap().id, orig_first.id)
  assert_eq(u1.get_block(0).unwrap().rev, orig_first.rev)
  assert_eq(u1.active_resource_count(), 0)

  let redone = @transaction.redo(session).unwrap()
  let r3 = redone.revision()
  assert_eq(redone.get_block(2).unwrap().id, copied.id)
  assert_eq(redone.resources().ref_count(res1.id()), 2)

  let c2 = @transaction.commit_batch(
    session,
    [@transaction.UserOp::InsertText(node_id=copied.id, offset=5, text=" copy")],
    permissions=perms,
    budget~,
    cancel~,
  )
  let r4 = c2.snapshot().revision()
  assert_true(r0 < r1 && r1 < r2 && r2 < r3 && r3 < r4)

  // Failed capture_candidate must leave high_water_marks and snapshot untouched.
  let hwm_before_fail = session.high_water_marks()
  let fp_before_fail = @transaction.snapshot_fingerprint(session.snapshot())
  try
    ignore(
      @transaction.capture_candidate(session, [
        @transaction.UserOp::InsertBlockAt(rank=0, text="allocated-then-aborted"),
        @transaction.UserOp::DeleteBlock(node_id=@base.NodeId::new(99999UL)),
      ]),
    )
  catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget, got \{Repr(err)}")
  } noraise {
    _ => fail("expected failed capture_candidate to raise")
  }
  assert_eq(session.high_water_marks(), hwm_before_fail)
  assert_eq(@transaction.snapshot_fingerprint(session.snapshot()), fp_before_fail)
  // Standalone resolve_ops handles multi-step ops targeting blocks inserted in same call.
  // Construct allocator strictly above u1's existing identities so new IDs never collide.
  let hwm = session.high_water_marks()
  let alloc = @transaction.IdentityAllocator::from_floors(
    node_id=hwm.node_id(),
    node_rev=hwm.node_rev(),
    version_id=hwm.version_id(),
    revision=hwm.revision(),
    content_revision=hwm.content_revision(),
    resource_id=hwm.resource_id(),
  )
  let resolved = @transaction.resolve_ops(
    u1,
    [
      @transaction.UserOp::InsertBlockAt(rank=0, text="hi"),
      @transaction.UserOp::MoveRange(start_rank=1, count=2, dest_rank=0),
    ],
    allocator=alloc,
  )
  assert_eq(resolved.length(), 2)
  match resolved[1] {
    @transaction.ResolvedIdentityOp::RMoveNodes(targets~, dest~) => {
      assert_eq(targets.length(), 2)
      assert_eq(targets[0].node_id(), orig_first.id)
      assert_eq(targets[1].node_id(), orig_second.id)
      assert_eq(dest, @transaction.BoundaryAnchor::DocStart)
    }
    other => fail("expected RMoveNodes, got \{Repr(other)}")
  }
  // A fresh allocator starting at NodeId(1) must be rejected instead of colliding.
  let colliding_alloc = @transaction.IdentityAllocator::new()
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.resolve_ops(
          u1,
          [@transaction.UserOp::InsertBlockAt(rank=0, text="collision")],
          allocator=colliding_alloc,
        ),
      )
    }),
  )
}
