///|
/// Review v2/v3 white-box regression tests (split from `review_regressions_wbtest.mbt`).

///|
test "review v2 P0-01: mixed histories with same doc_id and origin must not replay" {
  let s = rev_session()
  let t = rev_session()
  let first = s.snapshot().get_block(0).unwrap().id
  let old = rev_commit(s, [InsertText(node_id=first, offset=0, text="OLD")])
  let second = t.snapshot().get_block(0).unwrap().id
  ignore(rev_commit(t, [InsertText(node_id=second, offset=0, text="NEW")]))
  let edit = rev_commit(t, [InsertText(node_id=second, offset=1, text="!")])
  let cs = edit.change_set().unwrap()
  assert_true(old.snapshot().state_identity() != cs.base_state_identity())
  assert_true(cs.base_state_identity() != cs.target_state_identity())
  try
    ignore(
      replay_from_snapshot(
        old.snapshot(),
        expected_origin_digest="audit",
        change_sets=[cs],
        expected_final_version=edit.snapshot().version_id(),
      ),
    )
  catch {
    @base.ReplayMismatch(..) => ()
    err => fail("expected ReplayMismatch, got \{Repr(err)}")
  } noraise {
    _ => fail("expected mixed histories replay to fail")
  }
}

///|
test "review v2 P0-02: reload_from_snapshot clones allocator and exposes read-only lineage queries" {
  let s = rev_session()
  let v0 = s.snapshot().version_id()
  let first = s.snapshot().get_block(0).unwrap().id
  let c1 = rev_commit(s, [InsertText(node_id=first, offset=0, text="A")])
  let v1 = c1.snapshot().version_id()
  assert_eq(s.history_depth(), 2)
  assert_false(s.is_history_truncated())
  assert_true(s.contains_version(v0))
  assert_true(s.contains_version(v1))
  assert_eq(s.parent_of(v0), None)
  assert_eq(s.parent_of(v1), Some(v0))
  assert_true(s.is_verified_ancestor(v0, v1))
  assert_false(s.is_verified_ancestor(v1, v0))

  let saved = s.snapshot()
  let shared_alloc = rev_alloc(s.high_water_marks())
  let r1 = Session::reload_from_snapshot(saved, allocator=shared_alloc)
  let r2 = Session::reload_from_snapshot(saved, allocator=shared_alloc)
  let hwm1_before = r1.high_water_marks()
  let hwm2_before = r2.high_water_marks()
  // Mutating caller's allocator must not affect either reloaded session.
  ignore(shared_alloc.alloc_node_id())
  ignore(shared_alloc.alloc_node_rev())
  ignore(shared_alloc.alloc_version_id())
  ignore(shared_alloc.alloc_revision())
  ignore(shared_alloc.alloc_content_revision())
  ignore(shared_alloc.alloc_resource_id())
  assert_eq(r1.high_water_marks(), hwm1_before)
  assert_eq(r2.high_water_marks(), hwm2_before)

  let caller_floors_before_commit = shared_alloc.floors()
  ignore(rev_commit(r1, [InsertBlockAt(rank=0, text="only-r1")]))
  // Committing inside r1 must not mutate caller's allocator or r2's allocator.
  assert_eq(shared_alloc.floors(), caller_floors_before_commit)
  assert_eq(r2.high_water_marks(), hwm2_before)
  assert_true(r1.is_history_truncated())
  assert_eq(r1.history_depth(), 2)
  assert_false(r1.contains_version(v0))
}

///|
test "review v2 P0-03: direct SetSelection rejects stale coordinates" {
  let s = rev_session()
  let first = s.snapshot().get_block(0).unwrap()
  let caret = TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=AnchorAffinity::After,
    captured_rev=first.rev,
  )
  ignore(rev_commit(s, [InsertText(node_id=first.id, offset=0, text="xyz")]))
  ignore(
    assert_candidate_conflict(() => {
      ignore(rev_commit(s, [SetSelection(selection=Selection::caret(caret))]))
    }),
  )
}

///|
test "review v2 P0-03: closing invalidates session.snapshot while preserving saved snapshot" {
  let s = rev_session()
  let first = s.snapshot().get_block(0).unwrap().id
  let img = make_res(
    10UL,
    "image",
    32,
    @base.ResourceOrigin::EmbeddedOriginal("a.png"),
    @base.ExportPolicy::Allowed,
  )
  let saved = rev_commit(s, [AttachResource(node_id=first, resource=img)]).snapshot()
  close(s)
  assert_eq(s.try_snapshot(), None)
  assert_eq(s.active_resource_count(), 0)
  assert_eq(s.active_resource_bytes(), 0)
  assert_eq(s.history_depth(), 0)
  try ignore(s.snapshot()) catch {
    @base.InvalidTarget(..) => ()
    err => fail("expected InvalidTarget after close, got \{Repr(err)}")
  } noraise {
    _ => fail("expected closed session.snapshot() to raise")
  }
  // Previously saved snapshot stays 100% intact and reloads with exact ref counts.
  let reopened = Session::reload_from_snapshot(
    saved,
    allocator=IdentityAllocator::new(),
  )
  let refs = reopened.snapshot().get_block(0).unwrap().payload.resource_count()
  assert_eq(refs, 1)
  assert_eq(reopened.active_resource_count(), 1)
  assert_eq(reopened.active_resource_bytes(), 32)
}

///|
test "review v2 P1-01: failed undo and redo preserve history and allocator state" {
  // Exact Codex Revision::MAX - 2 undo overflow test.
  let s = rev_session()
  let f = s.high_water_marks()
  let a_undo = rev_alloc(f, rev=18446744073709551613UL)
  let t_undo = Session::reload_from_snapshot(s.snapshot(), allocator=a_undo)
  ignore(rev_commit(t_undo, [InsertBlockAt(rank=0, text="more")]))
  let undo_depth = t_undo.undo_depth()
  let redo_depth = t_undo.redo_depth()
  let undo_snap = t_undo.snapshot()
  let undo_hwm = t_undo.high_water_marks()
  try ignore(undo(t_undo)) catch {
    @base.BudgetExceeded(kind="revision", ..) => ()
    err =>
      fail(
        "expected BudgetExceeded(revision) on undo overflow, got \{Repr(err)}",
      )
  } noraise {
    _ => fail("expected undo overflow to fail")
  }
  assert_eq(t_undo.undo_depth(), undo_depth)
  assert_eq(t_undo.redo_depth(), redo_depth)
  assert_eq(t_undo.snapshot(), undo_snap)
  assert_eq(t_undo.high_water_marks(), undo_hwm)

  // Symmetric redo overflow test: commit (MAX - 2), undo (MAX - 1), redo overflows at MAX.
  let a_redo = rev_alloc(f, rev=18446744073709551612UL)
  let t_redo = Session::reload_from_snapshot(s.snapshot(), allocator=a_redo)
  ignore(rev_commit(t_redo, [InsertBlockAt(rank=0, text="more")]))
  ignore(undo(t_redo).unwrap())
  let r_undo_depth = t_redo.undo_depth()
  let r_redo_depth = t_redo.redo_depth()
  let r_snap = t_redo.snapshot()
  let r_hwm = t_redo.high_water_marks()
  try ignore(redo(t_redo)) catch {
    @base.BudgetExceeded(kind="revision", ..) => ()
    err =>
      fail(
        "expected BudgetExceeded(revision) on redo overflow, got \{Repr(err)}",
      )
  } noraise {
    _ => fail("expected redo overflow to fail")
  }
  assert_eq(t_redo.undo_depth(), r_undo_depth)
  assert_eq(t_redo.redo_depth(), r_redo_depth)
  assert_eq(t_redo.snapshot(), r_snap)
  assert_eq(t_redo.high_water_marks(), r_hwm)
}

///|
test "review v2 P1-04: truncate_history prunes 10000-commit linear history cleanly" {
  let total_commits = 10000
  let keep_idx = 5000
  let s = Session::new(
    doc_id=@base.DocumentId::new(10000UL),
    origin_digest="sha256:trunc-10k",
    initial_texts=[""],
  )
  let node_id = s.snapshot().get_block(0).unwrap().id
  let v0 = s.snapshot().version_id()
  let mut keep_version = v0
  let perms = @base.PermissionSet::all()
  let budget = @base.Budget::new(
    max_ops=16,
    max_nodes=16,
    max_bytes=100000,
    max_resources=8,
  )
  let cancel = @base.CancellationToken::new()
  for i in 1..<=total_commits {
    let out = commit_batch(
      s,
      [InsertText(node_id~, offset=i - 1, text="a")],
      permissions=perms,
      budget~,
      cancel~,
    )
    if i == keep_idx {
      keep_version = out.snapshot().version_id()
    }
  }
  let head_v = s.snapshot().version_id()
  assert_eq(s.history_depth(), total_commits + 1)
  assert_eq(s.undo_depth(), total_commits)
  truncate_history(s, keep_version)
  assert_true(s.is_history_truncated())
  assert_eq(s.history_depth(), total_commits - keep_idx + 1)
  assert_eq(s.undo_depth(), total_commits - keep_idx)
  assert_eq(s.parent_of(keep_version), None)
  assert_false(s.contains_version(v0))
  assert_false(s.is_verified_ancestor(v0, head_v))
  assert_true(s.is_verified_ancestor(keep_version, head_v))
}

///|
test "review v2 self-reflect: resolve_anchor rejects stale captured_rev" {
  let s = rev_session()
  let first = s.snapshot().get_block(0).unwrap()
  let stale_caret = TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=AnchorAffinity::After,
    captured_rev=first.rev,
  )
  assert_eq(resolve_anchor(s.snapshot(), stale_caret), (0, 1))
  let after_edit = rev_commit(s, [
    InsertText(node_id=first.id, offset=0, text="xyz"),
  ]).snapshot()
  let new_rev = after_edit.get_block(0).unwrap().rev
  try ignore(resolve_anchor(after_edit, stale_caret)) catch {
    @base.CandidateConflict(target~, expected_rev~, actual_rev~, ..) => {
      assert_eq(target, Some(first.id))
      assert_eq(expected_rev, Some(first.rev))
      assert_eq(actual_rev, Some(new_rev))
    }
    err => fail("expected CandidateConflict, got \{Repr(err)}")
  } noraise {
    _ => fail("expected resolve_anchor to reject stale captured_rev")
  }
}

///|
fn assert_budget_exhausted(
  expected_kind : String,
  action : () -> Unit raise @base.CoreError,
) -> Unit raise {
  try action() catch {
    @base.BudgetExceeded(kind~, ..) => assert_eq(kind, expected_kind)
    err => fail("expected BudgetExceeded(\{expected_kind}), got \{Repr(err)}")
  } noraise {
    _ => fail("expected BudgetExceeded(\{expected_kind}), but succeeded")
  }
}

///|
test "review v3 P0-01: resulting snapshot selection stays usable across edits" {
  // Exact Codex probe 1: InsertText updates caret offset AND captured_rev.
  let s = rev_session()
  let a = s.snapshot().get_block(0).unwrap()
  let caret = TextAnchor::new(
    node_id=a.id,
    offset=1,
    affinity=After,
    captured_rev=a.rev,
  )
  ignore(rev_commit(s, [SetSelection(selection=Selection::caret(caret))]))
  let next = rev_commit(s, [InsertText(node_id=a.id, offset=0, text="xyz")]).snapshot()
  let c = next.selection().anchor().unwrap()
  assert_eq(resolve_anchor(next, c), (0, 4))
  assert_eq(c.captured_rev(), next.get_block(0).unwrap().rev)

  // Exact Codex probe 2: AttachResource (and DetachResource) updates captured_rev.
  let s2 = rev_session()
  let a2 = s2.snapshot().get_block(0).unwrap()
  let c2 = TextAnchor::new(
    node_id=a2.id,
    offset=1,
    affinity=After,
    captured_rev=a2.rev,
  )
  ignore(rev_commit(s2, [SetSelection(selection=Selection::caret(c2))]))
  let img = make_res(10UL, "image", 32, EmbeddedOriginal("a.png"), Allowed)
  let attached = rev_commit(s2, [AttachResource(node_id=a2.id, resource=img)]).snapshot()
  assert_eq(
    resolve_anchor(attached, attached.selection().anchor().unwrap()),
    (0, 1),
  )
  let detached = rev_commit(s2, [
    DetachResource(node_id=a2.id, resource_id=img.id()),
  ]).snapshot()
  assert_eq(
    resolve_anchor(detached, detached.selection().anchor().unwrap()),
    (0, 1),
  )

  // SplitBlock and MergeWithNext relocate live selection with updated captured_rev.
  let split = rev_commit(s2, [SplitBlock(node_id=a2.id, offset=1)]).snapshot()
  let split_c = split.selection().anchor().unwrap()
  assert_eq(resolve_anchor(split, split_c), (1, 0))
  let merged = rev_commit(s2, [MergeWithNext(node_id=a2.id)]).snapshot()
  let merged_c = merged.selection().anchor().unwrap()
  assert_eq(resolve_anchor(merged, merged_c), (0, 1))
}

///|
test "review v3 P0-01: deleting range endpoints leaves a complete selection" {
  // Exact Codex probe 4: deleting one endpoint collapses Range to surviving Caret.
  let s = rev_session()
  let a = s.snapshot().get_block(0).unwrap()
  let b = s.snapshot().get_block(1).unwrap()
  let anchor = TextAnchor::new(
    node_id=a.id,
    offset=1,
    affinity=After,
    captured_rev=a.rev,
  )
  let focus = TextAnchor::new(
    node_id=b.id,
    offset=1,
    affinity=After,
    captured_rev=b.rev,
  )
  ignore(
    rev_commit(s, [SetSelection(selection=Selection::range(anchor~, focus~))]),
  )
  let after_del_a = rev_commit(s, [DeleteBlock(node_id=a.id)]).snapshot()
  let sel = after_del_a.selection()
  assert_false(sel.is_empty())
  assert_eq(sel.anchor() is Some(_), sel.focus() is Some(_))
  assert_eq(sel.anchor(), sel.focus())
  assert_eq(resolve_anchor(after_del_a, sel.anchor().unwrap()), (0, 1))

  // Deleting focus side also collapses cleanly; deleting the final endpoint yields Empty.
  let after_del_b = rev_commit(s, [DeleteBlock(node_id=b.id)]).snapshot()
  assert_true(after_del_b.selection().is_empty())
  assert_eq(after_del_b.selection().anchor(), None)
  assert_eq(after_del_b.selection().focus(), None)

  // Deleting a block containing both Range endpoints yields Empty in one step.
  let s2 = rev_session()
  let x = s2.snapshot().get_block(0).unwrap()
  let r_a = TextAnchor::new(
    node_id=x.id,
    offset=0,
    affinity=Before,
    captured_rev=x.rev,
  )
  let r_f = TextAnchor::new(
    node_id=x.id,
    offset=3,
    affinity=After,
    captured_rev=x.rev,
  )
  ignore(
    rev_commit(s2, [
      SetSelection(selection=Selection::range(anchor=r_a, focus=r_f)),
    ]),
  )
  let after_both = rev_commit(s2, [DeleteBlock(node_id=x.id)]).snapshot()
  assert_true(after_both.selection().is_empty())
}

///|
test "review v3 P0-02: UTF-16 surrogate-pair edits and lone surrogates are rejected" {
  // Exact Codex probe 3: "A😀B" DeleteText(offset=1, length=1) fails cleanly.
  let s = Session::new(
    doc_id=@base.DocumentId::new(42UL),
    origin_digest="audit",
    initial_texts=["A😀B"],
  )
  let a = s.snapshot().get_block(0).unwrap()
  let lone_high = "A😀B".unsafe_substring(start=1, end=2)
  let lone_low = "A😀B".unsafe_substring(start=2, end=3)
  let expect_invalid_target = (op : UserOp) => {
    let fp = snapshot_fingerprint(s.snapshot())
    let hwm = s.high_water_marks()
    try ignore(rev_commit(s, [op])) catch {
      @base.InvalidTarget(..) => ()
      err => fail("expected InvalidTarget, got \{Repr(err)}")
    } noraise {
      _ => fail("expected UTF-16 invalid op to fail")
    }
    assert_eq(snapshot_fingerprint(s.snapshot()), fp)
    assert_eq(s.high_water_marks(), hwm)
  }
  expect_invalid_target(DeleteText(node_id=a.id, offset=1, length=1))
  expect_invalid_target(DeleteText(node_id=a.id, offset=2, length=1))
  expect_invalid_target(InsertText(node_id=a.id, offset=2, text="x"))
  expect_invalid_target(InsertText(node_id=a.id, offset=2, text=""))
  expect_invalid_target(ReplaceText(node_id=a.id, offset=1, length=1, text="x"))
  expect_invalid_target(SplitBlock(node_id=a.id, offset=2))
  expect_invalid_target(InsertText(node_id=a.id, offset=0, text=lone_high))
  expect_invalid_target(InsertText(node_id=a.id, offset=0, text=lone_low))
  expect_invalid_target(InsertBlockAt(rank=0, text=lone_high))
  expect_invalid_target(InsertBlockAt(rank=0, text=lone_low))

  // Mid-surrogate anchor is rejected by both resolve_anchor and SetSelection.
  let mid_anchor = TextAnchor::new(
    node_id=a.id,
    offset=2,
    affinity=After,
    captured_rev=a.rev,
  )
  ignore(
    assert_invalid_anchor(() => ignore(resolve_anchor(s.snapshot(), mid_anchor))),
  )
  ignore(
    assert_invalid_anchor(() => {
      ignore(
        rev_commit(s, [SetSelection(selection=Selection::caret(mid_anchor))]),
      )
    }),
  )

  // Session::new rejects lone surrogate initial_texts.
  for bad in [lone_high, lone_low] {
    try
      ignore(
        Session::new(
          doc_id=@base.DocumentId::new(43UL),
          origin_digest="audit",
          initial_texts=[bad],
        ),
      )
    catch {
      @base.InvalidTarget(..) => ()
      err => fail("expected InvalidTarget in Session::new, got \{Repr(err)}")
    } noraise {
      _ => fail("expected Session::new to reject lone surrogate")
    }
  }

  // Valid full-pair delete produces "AB"; valid replace produces "A🚀B".
  let replaced = rev_commit(s, [
    ReplaceText(node_id=a.id, offset=1, length=2, text="🚀"),
  ]).snapshot()
  assert_eq(replaced.get_block(0).unwrap().payload.text(), "A🚀B")
  let r0 = replaced.get_block(0).unwrap()
  let deleted = rev_commit(s, [DeleteText(node_id=r0.id, offset=1, length=2)]).snapshot()
  assert_eq(deleted.get_block(0).unwrap().payload.text(), "AB")
}

///|
test "review v3 P1-01: all six identity types handle exhaustion without panic" {
  // Exact Codex floor_test.mbt counterexample for NodeId exhaustion.
  let s = rev_session()
  let f = s.high_water_marks()
  let max_u64 = 0xFFFF_FFFF_FFFF_FFFFUL
  let near_max = 0xFFFF_FFFF_FFFF_FFFEUL
  let node_alloc = rev_alloc(f, nid=near_max)
  let t = Session::reload_from_snapshot(s.snapshot(), allocator=node_alloc)
  let fp0 = snapshot_fingerprint(t.snapshot())
  assert_budget_exhausted("node_id", () => {
    ignore(rev_commit(t, [InsertBlockAt(rank=0, text="new")]))
  })
  assert_eq(t.undo_depth(), 0)
  assert_eq(snapshot_fingerprint(t.snapshot()), fp0)

  // Exhaustion checks for all 6 identity allocators at MAX_U64 - 1 and floors at MAX_U64.
  let mk = (
    nid : UInt64,
    nrev : UInt64,
    vid : UInt64,
    rev : UInt64,
    crev : UInt64,
    rid : UInt64,
  ) => {
    IdentityAllocator::from_floors(
      node_id=@base.NodeId::new(nid),
      node_rev=@base.NodeRev::new(nrev),
      version_id=@base.VersionId::new(vid),
      revision=@base.Revision::new(rev),
      content_revision=@base.ContentRevision::new(crev),
      resource_id=@base.ResourceId::new(rid),
    )
  }
  let kinds = [
    "node_id", "node_rev", "version_id", "revision", "content_revision", "resource_id",
  ]
  for i in 0..<6 {
    let vals : Array[UInt64] = [0UL, 0UL, 0UL, 0UL, 0UL, 0UL]
    vals[i] = near_max
    let a = mk(vals[0], vals[1], vals[2], vals[3], vals[4], vals[5])
    assert_budget_exhausted(kinds[i], () => {
      match i {
        0 => ignore(a.alloc_node_id())
        1 => ignore(a.alloc_node_rev())
        2 => ignore(a.alloc_version_id())
        3 => ignore(a.alloc_revision())
        4 => ignore(a.alloc_content_revision())
        _ => ignore(a.alloc_resource_id())
      }
    })
    vals[i] = max_u64
    assert_budget_exhausted(kinds[i], () => {
      ignore(mk(vals[0], vals[1], vals[2], vals[3], vals[4], vals[5]))
    })
  }
  let b0 = s.snapshot().get_block(0).unwrap().id
  for i in 1..<=4 {
    let vals : Array[UInt64] = [
      f.node_id().value(),
      f.node_rev().value(),
      f.version_id().value(),
      f.revision().value(),
      f.content_revision().value(),
      f.resource_id().value(),
    ]
    vals[i] = near_max
    let sess = Session::reload_from_snapshot(
      s.snapshot(),
      allocator=mk(vals[0], vals[1], vals[2], vals[3], vals[4], vals[5]),
    )
    let snap0 = snapshot_fingerprint(sess.snapshot())
    assert_budget_exhausted(kinds[i], () => {
      ignore(rev_commit(sess, [InsertText(node_id=b0, offset=0, text="x")]))
    })
    assert_eq(sess.undo_depth(), 0)
    assert_eq(snapshot_fingerprint(sess.snapshot()), snap0)
  }
  let max_res = make_res(max_u64, "max-res", 8, UserUpload("max.bin"), Allowed)
  let s_res = rev_session()
  let res_fp0 = snapshot_fingerprint(s_res.snapshot())
  assert_budget_exhausted("resource_id", () => {
    ignore(
      rev_commit(s_res, [
        AttachResource(
          node_id=s_res.snapshot().get_block(0).unwrap().id,
          resource=max_res,
        ),
      ]),
    )
  })
  assert_eq(s_res.undo_depth(), 0)
  assert_eq(snapshot_fingerprint(s_res.snapshot()), res_fp0)
}
