///|
/// Permanent black-box regression tests covering all Codex audit findings
/// for P58.1B & P58.1C (`P0-01`, `P0-02`, `P0-03`, `P1-01`, `P1-02`, `P1-03`).

///|
fn rev_session() -> @transaction.Session raise @base.CoreError {
  @transaction.Session::new(
    doc_id=@base.DocumentId::new(42UL),
    origin_digest="audit",
    initial_texts=["first", "second"],
  )
}

///|
fn rev_commit(
  s : @transaction.Session,
  ops : Array[@transaction.UserOp],
) -> @transaction.CommitOutcome raise @base.CoreError {
  @transaction.commit_batch(
    s,
    ops,
    permissions=@base.PermissionSet::all(),
    budget=@base.Budget::new(
      max_ops=1000,
      max_nodes=1000,
      max_bytes=100000,
      max_resources=100,
    ),
    cancel=@base.CancellationToken::new(),
  )
}

///|
fn rev_alloc(
  f : @transaction.IdentityFloors,
  nid? : UInt64,
  rev? : UInt64,
) -> @transaction.IdentityAllocator raise @base.CoreError {
  @transaction.IdentityAllocator::from_floors(
    node_id=@base.NodeId::new(nid.unwrap_or(f.node_id().value())),
    node_rev=f.node_rev(),
    version_id=f.version_id(),
    revision=@base.Revision::new(rev.unwrap_or(f.revision().value())),
    content_revision=f.content_revision(),
    resource_id=f.resource_id(),
  )
}

///|
fn rev_text(s : @transaction.Snapshot) -> String {
  let parts : Array[String] = []
  for j in 0..<s.block_count() {
    parts.push(s.get_block(j).unwrap().payload.text())
  }
  parts.join("|")
}

///|
test "P0-01: TextBlock, Candidate, ChangeSet, and NodeExpectList preserve immutable boundaries" {
  // Mutating the array passed to TextBlock::new or returned by resources() cannot leak.
  let rid1 = @base.ResourceId::new(10UL)
  let rid2 = @base.ResourceId::new(20UL)
  let input_res = [rid1]
  let block = @transaction.TextBlock::new("hello", resources=input_res)
  input_res.push(rid2)
  assert_eq(block.resource_count(), 1)
  assert_eq(block.resource_at(0), Some(rid1))
  assert_eq(block.resource_at(1), None)
  assert_true(block.has_resource(rid1))
  assert_false(block.has_resource(rid2))
  let read_res = block.resources()
  read_res.push(@base.ResourceId::new(999UL))
  assert_eq(block.resource_count(), 1)
  assert_eq(block.resources(), [rid1])

  // Mutating arrays returned by Candidate getters cannot redirect a captured delete.
  let s = rev_session()
  let start = s.snapshot()
  let a = start.get_block(0).unwrap().id
  let b = start.get_block(1).unwrap()
  let c = @transaction.capture_candidate(s, [DeleteBlock(node_id=a)])
  let ops_copy = c.resolved_ops()
  ops_copy[0] = @transaction.ResolvedIdentityOp::RDeleteNodes(
    targets=@transaction.NodeExpectList::from_array([
      @transaction.NodeExpect::new(node_id=b.id, rev=b.rev),
    ]),
  )
  let pre_copy = c.read_preconditions()
  pre_copy[0] = @transaction.NodeExpect::new(node_id=b.id, rev=b.rev)
  assert_eq(c.op_count(), 1)
  assert_eq(c.precondition_count(), 1)
  assert_eq(c.precondition_at(0).unwrap().node_id(), a)
  match c.op_at(0).unwrap() {
    RDeleteNodes(targets~) => {
      assert_eq(targets.length(), 1)
      assert_eq(targets[0].node_id(), a)
      let t_copy = targets.to_array()
      t_copy[0] = @transaction.NodeExpect::new(node_id=b.id, rev=b.rev)
      assert_eq(targets[0].node_id(), a)
    }
    _ => fail("expected RDeleteNodes")
  }
  let res = @transaction.submit_candidate(
    s,
    c,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  assert_eq(rev_text(res.snapshot()), "second")

  // Mutating arrays returned by ChangeSet getters cannot alter deterministic replay.
  let log = res.change_set().unwrap()
  assert_eq(log.op_count(), 1)
  assert_eq(log.attached_resource_count(), 0)
  let log_ops = log.resolved_ops()
  log_ops[0] = @transaction.ResolvedIdentityOp::RDeleteNodes(
    targets=@transaction.NodeExpectList::from_array([
      @transaction.NodeExpect::new(node_id=b.id, rev=b.rev),
    ]),
  )
  let replay = @transaction.replay_from_snapshot(
    start,
    expected_origin_digest="audit",
    change_sets=[log],
    expected_final_version=res.snapshot().version_id(),
  )
  assert_eq(rev_text(replay), rev_text(res.snapshot()))
  assert_eq(replay, res.snapshot())

  // NodeExpectList read-only construction and bounds.
  let list_src = [@transaction.NodeExpect::new(node_id=a, rev=start.get_block(0).unwrap().rev)]
  let list = @transaction.NodeExpectList::from_array(list_src)
  list_src[0] = @transaction.NodeExpect::new(node_id=b.id, rev=b.rev)
  assert_eq(list.get(0).unwrap().node_id(), a)
  assert_eq(list.get(1), None)
  assert_eq(list.get(-1), None)
  assert_eq(s.snapshot().total_weight(), 6L)
}

///|
test "P0-02: cross-session reload candidate and duplicate creation candidate are rejected" {
  // Counterexample B: two sessions opened from the same saved snapshot + floors.
  let src = rev_session()
  let start = src.snapshot()
  let b = start.get_block(1).unwrap().id
  let alloc = rev_alloc(src.high_water_marks())
  ignore(rev_commit(src, [InsertText(node_id=b, offset=0, text="OLD")]))
  let cross_cand = @transaction.capture_candidate(src, [DeleteBlock(node_id=b)])
  @transaction.close(src)
  let other = @transaction.Session::reload_from_snapshot(start, allocator=alloc)
  ignore(rev_commit(other, [InsertText(node_id=b, offset=0, text="NEW")]))
  let budget = generous_budget()
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          other,
          cross_cand,
          permissions=@base.PermissionSet::all(),
          budget~,
          cancel=@base.CancellationToken::new(),
        ),
      )
    }),
  )
  assert_eq(rev_text(other.snapshot()), "first|NEWsecond")

  // Counterexample A: re-submitting a creation candidate cannot resurrect deleted ID+rev.
  let s = rev_session()
  let create_cand = @transaction.capture_candidate(s, [
    InsertBlockAt(rank=1, text="x"),
  ])
  let first = @transaction.submit_candidate(
    s,
    create_cand,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  let created = first.snapshot().get_block(1).unwrap()
  let stale_del = @transaction.capture_candidate(s, [
    DeleteBlock(node_id=created.id),
  ])
  ignore(rev_commit(s, [DeleteBlock(node_id=created.id)]))
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          s,
          create_cand,
          permissions=@base.PermissionSet::all(),
          budget~,
          cancel=@base.CancellationToken::new(),
        ),
      )
    }),
  )
  // Stale delete still cannot hit anything after rejected resurrection.
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          s,
          stale_del,
          permissions=@base.PermissionSet::all(),
          budget~,
          cancel=@base.CancellationToken::new(),
        ),
      )
    }),
  )
  assert_eq(rev_text(s.snapshot()), "first|second")

  // Empty candidate is also single-use once submitted.
  let empty_cand = @transaction.capture_candidate(s, [])
  ignore(
    @transaction.submit_candidate(
      s,
      empty_cand,
      permissions=@base.PermissionSet::all(),
      budget=generous_budget(),
      cancel=@base.CancellationToken::new(),
    ),
  )
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          s,
          empty_cand,
          permissions=@base.PermissionSet::all(),
          budget~,
          cancel=@base.CancellationToken::new(),
        ),
      )
    }),
  )
}

///|
test "P1-01: stale selection candidates relocate along lineage or reject cleanly" {
  // Exact Codex case: "first", caret at offset 1 (After), insert "xyz" at 0 -> offset 4.
  let s = rev_session()
  let first = s.snapshot().get_block(0).unwrap()
  let caret = @transaction.TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=@transaction.AnchorAffinity::After,
    captured_rev=first.rev,
  )
  let c = @transaction.capture_candidate(s, [
    SetSelection(selection=@transaction.Selection::caret(caret)),
  ])
  let after_ins = rev_commit(s, [
    InsertText(node_id=first.id, offset=0, text="xyz"),
  ])
  let r = @transaction.submit_candidate(
    s,
    c,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  assert_true(r.rebased())
  let relocated = r.snapshot().selection().anchor().unwrap()
  assert_eq(relocated.node_id(), first.id)
  assert_eq(relocated.offset(), 4)
  assert_eq(relocated.captured_rev(), after_ins.snapshot().get_block(0).unwrap().rev)

  // Replay using emitted ChangeSet matches bit-for-bit.
  let replayed = @transaction.replay_from_snapshot(
    after_ins.snapshot(),
    expected_origin_digest="audit",
    change_sets=[r.change_set().unwrap()],
    expected_final_version=r.snapshot().version_id(),
  )
  assert_eq(replayed, r.snapshot())

  // Relocating across Split (migrates After offset onto new right block) and AttachResource.
  let s_split = rev_session()
  let b0 = s_split.snapshot().get_block(0).unwrap()
  let split_caret = @transaction.TextAnchor::new(
    node_id=b0.id,
    offset=3,
    affinity=@transaction.AnchorAffinity::After,
    captured_rev=b0.rev,
  )
  let split_sel_cand = @transaction.capture_candidate(s_split, [
    SetSelection(selection=@transaction.Selection::caret(split_caret)),
  ])
  let after_split = rev_commit(s_split, [SplitBlock(node_id=b0.id, offset=2)])
  let right = after_split.snapshot().get_block(1).unwrap()
  let res_ref = make_res(
    1UL,
    "sha256:sel-res",
    16,
    @base.ResourceOrigin::UserUpload("r.bin"),
    @base.ExportPolicy::Allowed,
  )
  let after_res = rev_commit(s_split, [
    AttachResource(node_id=right.id, resource=res_ref),
  ])
  let split_res = @transaction.submit_candidate(
    s_split,
    split_sel_cand,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  let migrated = split_res.snapshot().selection().anchor().unwrap()
  assert_eq(migrated.node_id(), right.id)
  assert_eq(migrated.offset(), 1)
  assert_eq(migrated.captured_rev(), after_res.snapshot().get_block(1).unwrap().rev)

  // Relocating across Merge migrates an anchor from dropped block onto kept block.
  let s_merge = rev_session()
  let m0 = s_merge.snapshot().get_block(0).unwrap()
  let m1 = s_merge.snapshot().get_block(1).unwrap()
  let merge_sel_cand = @transaction.capture_candidate(s_merge, [
    SetSelection(
      selection=@transaction.Selection::caret(
        @transaction.TextAnchor::new(
          node_id=m1.id,
          offset=2,
          affinity=@transaction.AnchorAffinity::Before,
          captured_rev=m1.rev,
        ),
      ),
    ),
  ])
  let after_merge = rev_commit(s_merge, [MergeWithNext(node_id=m0.id)])
  let merge_res = @transaction.submit_candidate(
    s_merge,
    merge_sel_cand,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  let merged_anchor = merge_res.snapshot().selection().anchor().unwrap()
  assert_eq(merged_anchor.node_id(), m0.id)
  assert_eq(merged_anchor.offset(), 7)
  assert_eq(
    merged_anchor.captured_rev(),
    after_merge.snapshot().get_block(0).unwrap().rev,
  )

  // Deleted-node caret raises InvalidAnchor.
  let s_del = rev_session()
  let d0 = s_del.snapshot().get_block(0).unwrap()
  let del_cand = @transaction.capture_candidate(s_del, [
    SetSelection(
      selection=@transaction.Selection::caret(
        @transaction.TextAnchor::new(
          node_id=d0.id,
          offset=1,
          affinity=@transaction.AnchorAffinity::After,
          captured_rev=d0.rev,
        ),
      ),
    ),
  ])
  ignore(rev_commit(s_del, [DeleteBlock(node_id=d0.id)]))
  let budget = generous_budget()
  ignore(
    assert_invalid_anchor(() => {
      ignore(
        @transaction.submit_candidate(
          s_del,
          del_cand,
          permissions=@base.PermissionSet::all(),
          budget~,
          cancel=@base.CancellationToken::new(),
        ),
      )
    }),
  )

  // Truncated-history stale caret raises CandidateConflict.
  let s_trunc = rev_session()
  let t0 = s_trunc.snapshot().get_block(0).unwrap()
  let trunc_cand = @transaction.capture_candidate(s_trunc, [
    SetSelection(
      selection=@transaction.Selection::caret(
        @transaction.TextAnchor::new(
          node_id=t0.id,
          offset=1,
          affinity=@transaction.AnchorAffinity::After,
          captured_rev=t0.rev,
        ),
      ),
    ),
  ])
  let v_after = rev_commit(s_trunc, [
    InsertText(node_id=t0.id, offset=0, text="xyz"),
  ])
  @transaction.truncate_history(s_trunc, v_after.snapshot().version_id())
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        @transaction.submit_candidate(
          s_trunc,
          trunc_cand,
          permissions=@base.PermissionSet::all(),
          budget~,
          cancel=@base.CancellationToken::new(),
        ),
      )
    }),
  )

  // Direct commit_batch rejects stale captured_rev with CandidateConflict.
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        rev_commit(s_trunc, [
          SetSelection(
            selection=@transaction.Selection::caret(
              @transaction.TextAnchor::new(
                node_id=t0.id,
                offset=1,
                affinity=@transaction.AnchorAffinity::After,
                captured_rev=t0.rev,
              ),
            ),
          ),
        ]),
      )
    }),
  )
}

///|
test "P1-03: non-contiguous RMoveNodes moves 200 interleaved targets in exact order" {
  let target_count = 200
  let initial : Array[String] = []
  for i in 0..<target_count {
    initial.push("t-\{i}")
  }
  initial.push("tail")
  let s = @transaction.Session::new(
    doc_id=@base.DocumentId::new(404UL),
    origin_digest="sha256:move-200",
    initial_texts=initial,
  )
  let target_ids : Array[@base.NodeId] = []
  for i in 0..<target_count {
    target_ids.push(s.snapshot().get_block(i).unwrap().id)
  }
  let move_cand = @transaction.capture_candidate(s, [
    MoveRange(start_rank=0, count=target_count, dest_rank=1),
  ])
  // Interleave separator blocks after every target so all 200 become non-contiguous.
  let sep_ops : Array[@transaction.UserOp] = []
  for i in 0..<target_count {
    sep_ops.push(
      InsertBlockAfter(after_node_id=Some(target_ids[i]), text="sep-\{i}"),
    )
  }
  ignore(rev_commit(s, sep_ops))
  assert_eq(s.snapshot().block_count(), target_count * 2 + 1)

  let moved = @transaction.submit_candidate(
    s,
    move_cand,
    permissions=@base.PermissionSet::all(),
    budget=@base.Budget::new(
      max_ops=1000,
      max_nodes=1000,
      max_bytes=100000,
      max_resources=100,
    ),
    cancel=@base.CancellationToken::new(),
  )
  assert_true(moved.rebased())
  let snap = moved.snapshot()
  snap.blocks().verify_invariants()
  assert_eq(snap.block_count(), target_count * 2 + 1)
  for i in 0..<target_count {
    assert_eq(snap.get_block(i).unwrap().payload.text(), "sep-\{i}")
  }
  assert_eq(snap.get_block(target_count).unwrap().payload.text(), "tail")
  for i in 0..<target_count {
    assert_eq(
      snap.get_block(target_count + 1 + i).unwrap().payload.text(),
      "t-\{i}",
    )
  }
}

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
      @transaction.replay_from_snapshot(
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
  let r1 = @transaction.Session::reload_from_snapshot(
    saved,
    allocator=shared_alloc,
  )
  let r2 = @transaction.Session::reload_from_snapshot(
    saved,
    allocator=shared_alloc,
  )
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
  let caret = @transaction.TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=@transaction.AnchorAffinity::After,
    captured_rev=first.rev,
  )
  ignore(rev_commit(s, [InsertText(node_id=first.id, offset=0, text="xyz")]))
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        rev_commit(s, [
          SetSelection(selection=@transaction.Selection::caret(caret)),
        ]),
      )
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
  @transaction.close(s)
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
  let reopened = @transaction.Session::reload_from_snapshot(
    saved,
    allocator=@transaction.IdentityAllocator::new(),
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
  let t_undo = @transaction.Session::reload_from_snapshot(
    s.snapshot(),
    allocator=a_undo,
  )
  ignore(rev_commit(t_undo, [InsertBlockAt(rank=0, text="more")]))
  let undo_depth = t_undo.undo_depth()
  let redo_depth = t_undo.redo_depth()
  let undo_snap = t_undo.snapshot()
  let undo_hwm = t_undo.high_water_marks()
  try ignore(@transaction.undo(t_undo)) catch {
    @base.BudgetExceeded(kind="revision", ..) => ()
    err => fail("expected BudgetExceeded(revision) on undo overflow, got \{Repr(err)}")
  } noraise {
    _ => fail("expected undo overflow to fail")
  }
  assert_eq(t_undo.undo_depth(), undo_depth)
  assert_eq(t_undo.redo_depth(), redo_depth)
  assert_eq(t_undo.snapshot(), undo_snap)
  assert_eq(t_undo.high_water_marks(), undo_hwm)

  // Symmetric redo overflow test: commit (MAX - 2), undo (MAX - 1), redo overflows at MAX.
  let a_redo = rev_alloc(f, rev=18446744073709551612UL)
  let t_redo = @transaction.Session::reload_from_snapshot(
    s.snapshot(),
    allocator=a_redo,
  )
  ignore(rev_commit(t_redo, [InsertBlockAt(rank=0, text="more")]))
  ignore(@transaction.undo(t_redo).unwrap())
  let r_undo_depth = t_redo.undo_depth()
  let r_redo_depth = t_redo.redo_depth()
  let r_snap = t_redo.snapshot()
  let r_hwm = t_redo.high_water_marks()
  try ignore(@transaction.redo(t_redo)) catch {
    @base.BudgetExceeded(kind="revision", ..) => ()
    err => fail("expected BudgetExceeded(revision) on redo overflow, got \{Repr(err)}")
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
  let s = @transaction.Session::new(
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
  for i in 1..=total_commits {
    let out = @transaction.commit_batch(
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
  @transaction.truncate_history(s, keep_version)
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
  let stale_caret = @transaction.TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=@transaction.AnchorAffinity::After,
    captured_rev=first.rev,
  )
  assert_eq(@transaction.resolve_anchor(s.snapshot(), stale_caret), (0, 1))
  let after_edit = rev_commit(s, [
    InsertText(node_id=first.id, offset=0, text="xyz"),
  ]).snapshot()
  let new_rev = after_edit.get_block(0).unwrap().rev
  try ignore(@transaction.resolve_anchor(after_edit, stale_caret)) catch {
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
  let caret = @transaction.TextAnchor::new(
    node_id=a.id,
    offset=1,
    affinity=After,
    captured_rev=a.rev,
  )
  ignore(rev_commit(s, [SetSelection(selection=@transaction.Selection::caret(caret))]))
  let next = rev_commit(s, [InsertText(node_id=a.id, offset=0, text="xyz")]).snapshot()
  let c = next.selection().anchor().unwrap()
  assert_eq(@transaction.resolve_anchor(next, c), (0, 4))
  assert_eq(c.captured_rev(), next.get_block(0).unwrap().rev)

  // Exact Codex probe 2: AttachResource (and DetachResource) updates captured_rev.
  let s2 = rev_session()
  let a2 = s2.snapshot().get_block(0).unwrap()
  let c2 = @transaction.TextAnchor::new(
    node_id=a2.id,
    offset=1,
    affinity=After,
    captured_rev=a2.rev,
  )
  ignore(rev_commit(s2, [SetSelection(selection=@transaction.Selection::caret(c2))]))
  let img = make_res(10UL, "image", 32, EmbeddedOriginal("a.png"), Allowed)
  let attached = rev_commit(s2, [AttachResource(node_id=a2.id, resource=img)]).snapshot()
  assert_eq(@transaction.resolve_anchor(attached, attached.selection().anchor().unwrap()), (0, 1))
  let detached = rev_commit(s2, [DetachResource(node_id=a2.id, resource_id=img.id())]).snapshot()
  assert_eq(@transaction.resolve_anchor(detached, detached.selection().anchor().unwrap()), (0, 1))

  // SplitBlock and MergeWithNext relocate live selection with updated captured_rev.
  let split = rev_commit(s2, [SplitBlock(node_id=a2.id, offset=1)]).snapshot()
  let split_c = split.selection().anchor().unwrap()
  assert_eq(@transaction.resolve_anchor(split, split_c), (1, 0))
  let merged = rev_commit(s2, [MergeWithNext(node_id=a2.id)]).snapshot()
  let merged_c = merged.selection().anchor().unwrap()
  assert_eq(@transaction.resolve_anchor(merged, merged_c), (0, 1))
}

///|
test "review v3 P0-01: deleting range endpoints leaves a complete selection" {
  // Exact Codex probe 4: deleting one endpoint collapses Range to surviving Caret.
  let s = rev_session()
  let a = s.snapshot().get_block(0).unwrap()
  let b = s.snapshot().get_block(1).unwrap()
  let anchor = @transaction.TextAnchor::new(
    node_id=a.id,
    offset=1,
    affinity=After,
    captured_rev=a.rev,
  )
  let focus = @transaction.TextAnchor::new(
    node_id=b.id,
    offset=1,
    affinity=After,
    captured_rev=b.rev,
  )
  ignore(
    rev_commit(s, [
      SetSelection(selection=@transaction.Selection::range(anchor~, focus~)),
    ]),
  )
  let after_del_a = rev_commit(s, [DeleteBlock(node_id=a.id)]).snapshot()
  let sel = after_del_a.selection()
  assert_false(sel.is_empty())
  assert_eq(sel.anchor() is Some(_), sel.focus() is Some(_))
  assert_eq(sel.anchor(), sel.focus())
  assert_eq(@transaction.resolve_anchor(after_del_a, sel.anchor().unwrap()), (0, 1))

  // Deleting focus side also collapses cleanly; deleting the final endpoint yields Empty.
  let after_del_b = rev_commit(s, [DeleteBlock(node_id=b.id)]).snapshot()
  assert_true(after_del_b.selection().is_empty())
  assert_eq(after_del_b.selection().anchor(), None)
  assert_eq(after_del_b.selection().focus(), None)

  // Deleting a block containing both Range endpoints yields Empty in one step.
  let s2 = rev_session()
  let x = s2.snapshot().get_block(0).unwrap()
  let r_a = @transaction.TextAnchor::new(node_id=x.id, offset=0, affinity=Before, captured_rev=x.rev)
  let r_f = @transaction.TextAnchor::new(node_id=x.id, offset=3, affinity=After, captured_rev=x.rev)
  ignore(rev_commit(s2, [SetSelection(selection=@transaction.Selection::range(anchor=r_a, focus=r_f))]))
  let after_both = rev_commit(s2, [DeleteBlock(node_id=x.id)]).snapshot()
  assert_true(after_both.selection().is_empty())
}

///|
test "review v3 P0-02: UTF-16 surrogate-pair edits and lone surrogates are rejected" {
  // Exact Codex probe 3: "A😀B" DeleteText(offset=1, length=1) fails cleanly.
  let s = @transaction.Session::new(
    doc_id=@base.DocumentId::new(42UL),
    origin_digest="audit",
    initial_texts=["A😀B"],
  )
  let a = s.snapshot().get_block(0).unwrap()
  let lone_high = "A😀B".unsafe_substring(start=1, end=2)
  let lone_low = "A😀B".unsafe_substring(start=2, end=3)
  let expect_invalid_target = (op : @transaction.UserOp) => {
    let fp = @transaction.snapshot_fingerprint(s.snapshot())
    let hwm = s.high_water_marks()
    try ignore(rev_commit(s, [op])) catch {
      @base.InvalidTarget(..) => ()
      err => fail("expected InvalidTarget, got \{Repr(err)}")
    } noraise {
      _ => fail("expected UTF-16 invalid op to fail")
    }
    assert_eq(@transaction.snapshot_fingerprint(s.snapshot()), fp)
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
  let mid_anchor = @transaction.TextAnchor::new(
    node_id=a.id,
    offset=2,
    affinity=After,
    captured_rev=a.rev,
  )
  ignore(assert_invalid_anchor(() => ignore(@transaction.resolve_anchor(s.snapshot(), mid_anchor))))
  ignore(
    assert_invalid_anchor(() => {
      ignore(rev_commit(s, [SetSelection(selection=@transaction.Selection::caret(mid_anchor))]))
    }),
  )

  // Session::new rejects lone surrogate initial_texts.
  for bad in [lone_high, lone_low] {
    try
      ignore(
        @transaction.Session::new(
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
  let replaced = rev_commit(s, [ReplaceText(node_id=a.id, offset=1, length=2, text="🚀")]).snapshot()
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
  let t = @transaction.Session::reload_from_snapshot(s.snapshot(), allocator=node_alloc)
  let fp0 = @transaction.snapshot_fingerprint(t.snapshot())
  assert_budget_exhausted("node_id", () => ignore(rev_commit(t, [InsertBlockAt(rank=0, text="new")])))
  assert_eq(t.undo_depth(), 0)
  assert_eq(@transaction.snapshot_fingerprint(t.snapshot()), fp0)

  // Exhaustion checks for all 6 identity allocators at MAX_U64 - 1 and floors at MAX_U64.
  let mk = (
    nid : UInt64, nrev : UInt64, vid : UInt64,
    rev : UInt64, crev : UInt64, rid : UInt64,
  ) => @transaction.IdentityAllocator::from_floors(
    node_id=@base.NodeId::new(nid), node_rev=@base.NodeRev::new(nrev),
    version_id=@base.VersionId::new(vid), revision=@base.Revision::new(rev),
    content_revision=@base.ContentRevision::new(crev),
    resource_id=@base.ResourceId::new(rid),
  )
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
  for i in 1..=4 {
    let vals : Array[UInt64] = [
      f.node_id().value(),
      f.node_rev().value(),
      f.version_id().value(),
      f.revision().value(),
      f.content_revision().value(),
      f.resource_id().value(),
    ]
    vals[i] = near_max
    let sess = @transaction.Session::reload_from_snapshot(
      s.snapshot(),
      allocator=mk(vals[0], vals[1], vals[2], vals[3], vals[4], vals[5]),
    )
    let snap0 = @transaction.snapshot_fingerprint(sess.snapshot())
    assert_budget_exhausted(kinds[i], () => {
      ignore(rev_commit(sess, [InsertText(node_id=b0, offset=0, text="x")]))
    })
    assert_eq(sess.undo_depth(), 0)
    assert_eq(@transaction.snapshot_fingerprint(sess.snapshot()), snap0)
  }
  let max_res = make_res(max_u64, "max-res", 8, UserUpload("max.bin"), Allowed)
  let s_res = rev_session()
  let res_fp0 = @transaction.snapshot_fingerprint(s_res.snapshot())
  assert_budget_exhausted("resource_id", () => ignore(rev_commit(s_res, [AttachResource(node_id=s_res.snapshot().get_block(0).unwrap().id, resource=max_res)])))
  assert_eq(s_res.undo_depth(), 0)
  assert_eq(@transaction.snapshot_fingerprint(s_res.snapshot()), res_fp0)
}
