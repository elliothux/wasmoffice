///|
/// Permanent black-box regression tests covering all Codex audit findings
/// for P58.1B & P58.1C (`P0-01`, `P0-02`, `P0-03`, `P1-01`, `P1-02`, `P1-03`).

///|
fn rev_session() -> Session raise @base.CoreError {
  Session::new(doc_id=@base.DocumentId::new(42UL), origin_digest="audit", initial_texts=[
    "first", "second",
  ])
}

///|
fn rev_commit(
  s : Session,
  ops : Array[UserOp],
) -> CommitOutcome raise @base.CoreError {
  commit_batch(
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
  f : IdentityFloors,
  nid? : UInt64,
  rev? : UInt64,
) -> IdentityAllocator raise @base.CoreError {
  IdentityAllocator::from_floors(
    node_id=@base.NodeId::new(nid.unwrap_or(f.node_id().value())),
    node_rev=f.node_rev(),
    version_id=f.version_id(),
    revision=@base.Revision::new(rev.unwrap_or(f.revision().value())),
    content_revision=f.content_revision(),
    resource_id=f.resource_id(),
  )
}

///|
fn rev_text(s : Snapshot) -> String {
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
  let block = TextBlock::new("hello", resources=input_res)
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
  let c = capture_candidate(s, [DeleteBlock(node_id=a)])
  let ops_copy = c.resolved_ops()
  ops_copy[0] = ResolvedIdentityOp::RDeleteNodes(
    targets=NodeExpectList::from_array([
      NodeExpect::new(node_id=b.id, rev=b.rev),
    ]),
  )
  let pre_copy = c.read_preconditions()
  pre_copy[0] = NodeExpect::new(node_id=b.id, rev=b.rev)
  assert_eq(c.op_count(), 1)
  assert_eq(c.precondition_count(), 1)
  assert_eq(c.precondition_at(0).unwrap().node_id(), a)
  match c.op_at(0).unwrap() {
    RDeleteNodes(targets~) => {
      assert_eq(targets.length(), 1)
      assert_eq(targets[0].node_id(), a)
      let t_copy = targets.to_array()
      t_copy[0] = NodeExpect::new(node_id=b.id, rev=b.rev)
      assert_eq(targets[0].node_id(), a)
    }
    _ => fail("expected RDeleteNodes")
  }
  let res = submit_candidate(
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
  log_ops[0] = ResolvedIdentityOp::RDeleteNodes(
    targets=NodeExpectList::from_array([
      NodeExpect::new(node_id=b.id, rev=b.rev),
    ]),
  )
  let replay = replay_from_snapshot(
    start,
    expected_origin_digest="audit",
    change_sets=[log],
    expected_final_version=res.snapshot().version_id(),
  )
  assert_eq(rev_text(replay), rev_text(res.snapshot()))
  assert_eq(replay, res.snapshot())

  // NodeExpectList read-only construction and bounds.
  let list_src = [
    NodeExpect::new(node_id=a, rev=start.get_block(0).unwrap().rev),
  ]
  let list = NodeExpectList::from_array(list_src)
  list_src[0] = NodeExpect::new(node_id=b.id, rev=b.rev)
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
  let cross_cand = capture_candidate(src, [DeleteBlock(node_id=b)])
  close(src)
  let other = Session::reload_from_snapshot(start, allocator=alloc)
  ignore(rev_commit(other, [InsertText(node_id=b, offset=0, text="NEW")]))
  let budget = generous_budget()
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        submit_candidate(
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
  let create_cand = capture_candidate(s, [InsertBlockAt(rank=1, text="x")])
  let first = submit_candidate(
    s,
    create_cand,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  let created = first.snapshot().get_block(1).unwrap()
  let stale_del = capture_candidate(s, [DeleteBlock(node_id=created.id)])
  ignore(rev_commit(s, [DeleteBlock(node_id=created.id)]))
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        submit_candidate(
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
        submit_candidate(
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
  let empty_cand = capture_candidate(s, [])
  ignore(
    submit_candidate(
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
        submit_candidate(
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
  let caret = TextAnchor::new(
    node_id=first.id,
    offset=1,
    affinity=AnchorAffinity::After,
    captured_rev=first.rev,
  )
  let c = capture_candidate(s, [SetSelection(selection=Selection::caret(caret))])
  let after_ins = rev_commit(s, [
    InsertText(node_id=first.id, offset=0, text="xyz"),
  ])
  let r = submit_candidate(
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
  assert_eq(
    relocated.captured_rev(),
    after_ins.snapshot().get_block(0).unwrap().rev,
  )

  // Replay using emitted ChangeSet matches bit-for-bit.
  let replayed = replay_from_snapshot(
    after_ins.snapshot(),
    expected_origin_digest="audit",
    change_sets=[r.change_set().unwrap()],
    expected_final_version=r.snapshot().version_id(),
  )
  assert_eq(replayed, r.snapshot())

  // Relocating across Split (migrates After offset onto new right block) and AttachResource.
  let s_split = rev_session()
  let b0 = s_split.snapshot().get_block(0).unwrap()
  let split_caret = TextAnchor::new(
    node_id=b0.id,
    offset=3,
    affinity=AnchorAffinity::After,
    captured_rev=b0.rev,
  )
  let split_sel_cand = capture_candidate(s_split, [
    SetSelection(selection=Selection::caret(split_caret)),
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
  let split_res = submit_candidate(
    s_split,
    split_sel_cand,
    permissions=@base.PermissionSet::all(),
    budget=generous_budget(),
    cancel=@base.CancellationToken::new(),
  )
  let migrated = split_res.snapshot().selection().anchor().unwrap()
  assert_eq(migrated.node_id(), right.id)
  assert_eq(migrated.offset(), 1)
  assert_eq(
    migrated.captured_rev(),
    after_res.snapshot().get_block(1).unwrap().rev,
  )

  // Relocating across Merge migrates an anchor from dropped block onto kept block.
  let s_merge = rev_session()
  let m0 = s_merge.snapshot().get_block(0).unwrap()
  let m1 = s_merge.snapshot().get_block(1).unwrap()
  let merge_sel_cand = capture_candidate(s_merge, [
    SetSelection(
      selection=Selection::caret(
        TextAnchor::new(
          node_id=m1.id,
          offset=2,
          affinity=AnchorAffinity::Before,
          captured_rev=m1.rev,
        ),
      ),
    ),
  ])
  let after_merge = rev_commit(s_merge, [MergeWithNext(node_id=m0.id)])
  let merge_res = submit_candidate(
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
  let del_cand = capture_candidate(s_del, [
    SetSelection(
      selection=Selection::caret(
        TextAnchor::new(
          node_id=d0.id,
          offset=1,
          affinity=AnchorAffinity::After,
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
        submit_candidate(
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
  let trunc_cand = capture_candidate(s_trunc, [
    SetSelection(
      selection=Selection::caret(
        TextAnchor::new(
          node_id=t0.id,
          offset=1,
          affinity=AnchorAffinity::After,
          captured_rev=t0.rev,
        ),
      ),
    ),
  ])
  let v_after = rev_commit(s_trunc, [
    InsertText(node_id=t0.id, offset=0, text="xyz"),
  ])
  truncate_history(s_trunc, v_after.snapshot().version_id())
  ignore(
    assert_candidate_conflict(() => {
      ignore(
        submit_candidate(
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
            selection=Selection::caret(
              TextAnchor::new(
                node_id=t0.id,
                offset=1,
                affinity=AnchorAffinity::After,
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
  let s = Session::new(
    doc_id=@base.DocumentId::new(404UL),
    origin_digest="sha256:move-200",
    initial_texts=initial,
  )
  let target_ids : Array[@base.NodeId] = []
  for i in 0..<target_count {
    target_ids.push(s.snapshot().get_block(i).unwrap().id)
  }
  let move_cand = capture_candidate(s, [
    MoveRange(start_rank=0, count=target_count, dest_rank=1),
  ])
  // Interleave separator blocks after every target so all 200 become non-contiguous.
  let sep_ops : Array[UserOp] = []
  for i in 0..<target_count {
    sep_ops.push(
      InsertBlockAfter(after_node_id=Some(target_ids[i]), text="sep-\{i}"),
    )
  }
  ignore(rev_commit(s, sep_ops))
  assert_eq(s.snapshot().block_count(), target_count * 2 + 1)

  let moved = submit_candidate(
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
