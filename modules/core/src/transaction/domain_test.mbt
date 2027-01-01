///|
#derive(Eq, Debug)
priv struct FakeState {
  value : Int32
  hydrated : Bool
  note : String
}

///|
fn[T] capture_core_err(f : () -> T raise @base.CoreError) -> @base.CoreError? {
  try {
    ignore(f())
    None
  } catch {
    e => Some(e)
  }
}

///|
fn domain_test_budget(
  max_ops~ : Int32 = 64,
  max_nodes~ : Int32 = 64,
  max_bytes~ : Int32 = 1024,
  max_resources~ : Int32 = 16,
) -> @base.Budget raise @base.CoreError {
  @base.Budget::new(max_ops~, max_nodes~, max_bytes~, max_resources~)
}

///|
fn new_fake_session(
  doc_id~ : UInt64 = 1UL,
  origin_digest~ : String = "sha256:origin-v1",
  initial_value~ : Int32 = 10,
  initial_digest~ : String = "cell:A1=10",
) -> @transaction.DomainSession[FakeState, String] raise @base.CoreError {
  @transaction.DomainSession::new(
    doc_id=@base.DocumentId::new(doc_id),
    origin_digest~,
    initial_state={ value: initial_value, hydrated: false, note: "init", },
    initial_state_digest=initial_digest,
  )
}

///|
fn commit_value(
  session : @transaction.DomainSession[FakeState, String],
  new_value : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  required_permission~ : @base.Permission = @base.Permission::EditContent,
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
  mutates_content~ : Bool = true,
  ops_used~ : Int32 = 1,
  nodes_delta~ : Int32 = 0,
  bytes_delta~ : Int32 = 0,
  resources_delta~ : Int32 = 0,
  digest_override? : String,
) -> @transaction.DomainCommitOutcome[FakeState, String] raise @base.CoreError {
  let effective_budget = match budget {
    Some(b) => b
    None => domain_test_budget()
  }
  let digest = match digest_override {
    Some(d) => d
    None => "cell:A1=\{new_value}"
  }
  session.commit(
    required_permission~,
    permissions~,
    budget=effective_budget,
    cancel~,
    (state, _next_crev, _usage, _tok) => {
      @transaction.DomainDraft::new(
        next_state={ ..state, value: new_value, },
        change="set A1=\{new_value}",
        semantic_delta_digest=digest,
        mutates_content~,
        ops_used~,
        nodes_delta~,
        bytes_delta~,
        resources_delta~,
      )
    },
  )
}

///|
test "DomainSession rejects empty origin digest and negative draft deltas" {
  match capture_core_err(() => new_fake_session(origin_digest="")) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget for empty origin_digest")
  }
  let base_state : FakeState = { value: 1, hydrated: false, note: "a", }
  let neg_ops = capture_core_err(() => {
    @transaction.DomainDraft::new(
      next_state=base_state,
      change="x",
      semantic_delta_digest="d",
      ops_used=-1,
    )
  })
  let neg_nodes = capture_core_err(() => {
    @transaction.DomainDraft::new(
      next_state=base_state,
      change="x",
      semantic_delta_digest="d",
      nodes_delta=-1,
    )
  })
  let neg_bytes = capture_core_err(() => {
    @transaction.DomainDraft::new(
      next_state=base_state,
      change="x",
      semantic_delta_digest="d",
      bytes_delta=-1,
    )
  })
  let neg_res = capture_core_err(() => {
    @transaction.DomainDraft::new(
      next_state=base_state,
      change="x",
      semantic_delta_digest="d",
      resources_delta=-1,
    )
  })
  for res in [neg_ops, neg_nodes, neg_bytes, neg_res] {
    match res {
      Some(@base.InvalidTarget(..)) => ()
      _ => fail("expected InvalidTarget for negative delta")
    }
  }
}

///|
test "DomainSession StateIdentity diverges for distinct semantic values and matches for identical edits" {
  let s1 = new_fake_session()
  let s2 = new_fake_session()
  let s3 = new_fake_session()
  let s1_init_sid = s1.snapshot().state_identity()
  assert_eq(s1_init_sid, s2.snapshot().state_identity())
  assert_eq(s1_init_sid, s3.snapshot().state_identity())
  let o1 = commit_value(s1, 77)
  let o2 = commit_value(s2, 88)
  let o3 = commit_value(s3, 77)
  assert_true(o1.target_state_identity() != o2.target_state_identity())
  assert_eq(o1.target_state_identity(), o3.target_state_identity())
  assert_eq(o1.base_state_identity(), s1_init_sid)
  assert_eq(o1.snapshot().state_identity(), o1.target_state_identity())
  assert_eq(o1.content_changed(), true)
  assert_eq(o1.change(), "set A1=77")
  assert_eq(o1.snapshot().doc_id(), @base.DocumentId::new(1UL))
  assert_eq(o1.snapshot().origin_digest(), "sha256:origin-v1")
  assert_eq(o1.snapshot().content_revision(), @base.ContentRevision::new(1UL))
  let non_content = commit_value(
    s1,
    77,
    mutates_content=false,
    digest_override="view:zoom=125",
  )
  assert_eq(non_content.content_changed(), false)
  assert_eq(
    non_content.snapshot().content_revision(),
    @base.ContentRevision::new(1UL),
  )
  assert_true(non_content.target_state_identity() != o1.target_state_identity())
}

///|
test "DomainSession enforces 4D budget, permissions, cancellation, and reentrancy guard atomically" {
  let session = new_fake_session(initial_value=10)
  let before = session.snapshot()

  // Bytes budget exceeded: bytes_delta=160 under max_bytes=32.
  let bytes_budget = domain_test_budget(max_bytes=32)
  match
    capture_core_err(() => {
      commit_value(session, 20, budget=bytes_budget, bytes_delta=160)
    }) {
    Some(@base.BudgetExceeded(kind="bytes", actual=160, limit=32)) => ()
    _ => fail("expected BudgetExceeded(bytes, 160, 32)")
  }

  // Ops budget exceeded.
  let ops_budget = domain_test_budget(max_ops=2)
  match
    capture_core_err(() => {
      commit_value(session, 20, budget=ops_budget, ops_used=3)
    }) {
    Some(@base.BudgetExceeded(kind="ops", actual=3, limit=2)) => ()
    _ => fail("expected BudgetExceeded(ops, 3, 2)")
  }

  // Nodes budget exceeded.
  let nodes_budget = domain_test_budget(max_nodes=4)
  match
    capture_core_err(() => {
      commit_value(session, 20, budget=nodes_budget, nodes_delta=5)
    }) {
    Some(@base.BudgetExceeded(kind="nodes", actual=5, limit=4)) => ()
    _ => fail("expected BudgetExceeded(nodes, 5, 4)")
  }

  // Resources budget exceeded.
  let resources_budget = domain_test_budget(max_resources=1)
  match
    capture_core_err(() => {
      commit_value(session, 20, budget=resources_budget, resources_delta=2)
    }) {
    Some(@base.BudgetExceeded(kind="resources", actual=2, limit=1)) => ()
    _ => fail("expected BudgetExceeded(resources, 2, 1)")
  }

  // Permission denied (both default EditContent and explicit EditStructure).
  match
    capture_core_err(() => {
      commit_value(session, 20, permissions=@base.PermissionSet::read_only())
    }) {
    Some(@base.PermissionDenied(permission=@base.EditContent, ..)) => ()
    _ => fail("expected PermissionDenied(EditContent)")
  }
  match
    capture_core_err(() => {
      commit_value(
        session,
        20,
        permissions=@base.PermissionSet::from_array([@base.EditContent]),
        required_permission=@base.EditStructure,
      )
    }) {
    Some(@base.PermissionDenied(permission=@base.EditStructure, ..)) => ()
    _ => fail("expected PermissionDenied(EditStructure)")
  }

  // Pre-cancelled token.
  let cancelled = @base.CancellationToken::new()
  cancelled.cancel(reason="user aborted")
  match capture_core_err(() => commit_value(session, 20, cancel=cancelled)) {
    Some(@base.Cancelled(reason="user aborted")) => ()
    _ => fail("expected Cancelled before prepare")
  }

  // Cancelled during prepare.
  let mid_cancel = @base.CancellationToken::new()
  let default_budget = domain_test_budget()
  match
    capture_core_err(() => {
      session.commit(
        permissions=@base.PermissionSet::all(),
        budget=default_budget,
        cancel=mid_cancel,
        (state, _crev, _usage, tok) => {
          tok.cancel(reason="timeout")
          @transaction.DomainDraft::new(
            next_state={ ..state, value: 99, },
            change="mid",
            semantic_delta_digest="cell:A1=99",
          )
        },
      )
    }) {
    Some(@base.Cancelled(reason="timeout")) => ()
    _ => fail("expected Cancelled after prepare")
  }

  // Reentrancy guard rejects nested commit, undo, redo, map_all_states and resets cleanly.
  let reentrant_failures : Array[String] = []
  match
    capture_core_err(() => {
      session.commit(
        permissions=@base.PermissionSet::all(),
        budget=default_budget,
        cancel=@base.CancellationToken::new(),
        (_state, _crev, _usage, _tok) => {
          match capture_core_err(() => commit_value(session, 42)) {
            Some(@base.InvalidTarget(..)) => ()
            _ => reentrant_failures.push("expected reentrant commit rejection")
          }
          match capture_core_err(() => session.undo()) {
            Some(@base.InvalidTarget(..)) => ()
            _ => reentrant_failures.push("expected reentrant undo rejection")
          }
          match capture_core_err(() => session.redo()) {
            Some(@base.InvalidTarget(..)) => ()
            _ => reentrant_failures.push("expected reentrant redo rejection")
          }
          match capture_core_err(() => session.map_all_states(s => s)) {
            Some(@base.InvalidTarget(..)) => ()
            _ =>
              reentrant_failures.push(
                "expected reentrant map_all_states rejection",
              )
          }
          raise @base.InvalidTarget(
            reason="abort outer after reentrancy checks",
          )
        },
      )
    }) {
    Some(@base.InvalidTarget(reason="abort outer after reentrancy checks")) =>
      ()
    _ => fail("expected outer abort error")
  }
  assert_eq(reentrant_failures, [])

  // Zero mutation across all failed commits.
  let after = session.snapshot()
  assert_eq(after.version_id(), before.version_id())
  assert_eq(after.revision(), before.revision())
  assert_eq(after.content_revision(), before.content_revision())
  assert_eq(after.state_identity(), before.state_identity())
  assert_eq(after.state(), before.state())
  assert_eq(session.undo_depth(), 0)
  assert_eq(session.redo_depth(), 0)

  // Session remains writable after failed/reentrant attempts (lock was reset).
  let ok = commit_value(session, 55)
  assert_eq(ok.snapshot().state().value, 55)
  assert_eq(ok.snapshot().revision(), @base.Revision::new(1UL))
  assert_eq(ok.snapshot().content_revision(), @base.ContentRevision::new(1UL))
}

///|
test "DomainSession undo redo branching and lineage remain authoritative" {
  let session = new_fake_session(initial_value=10)
  let s0 = session.snapshot()
  assert_eq(session.parent_of(s0.version_id()), None)
  assert_true(session.is_verified_ancestor(s0.version_id(), s0.version_id()))
  assert_eq(session.can_undo(), false)
  assert_eq(session.can_redo(), false)
  assert_eq(session.undo() is None, true)
  assert_eq(session.redo() is None, true)

  let c1 = commit_value(session, 20)
  let s1 = c1.snapshot()
  let c2 = commit_value(session, 30)
  let s2 = c2.snapshot()
  assert_eq(session.undo_depth(), 2)
  assert_eq(session.redo_depth(), 0)
  assert_eq(session.parent_of(s1.version_id()), Some(s0.version_id()))
  assert_eq(session.parent_of(s2.version_id()), Some(s1.version_id()))
  assert_true(session.is_verified_ancestor(s0.version_id(), s2.version_id()))

  // Undo s2 -> restores s1 state/crev/state_identity, advances version_id & revision.
  let u1 = session.undo().unwrap()
  assert_eq(u1.state().value, 20)
  assert_eq(u1.content_revision(), s1.content_revision())
  assert_eq(u1.state_identity(), s1.state_identity())
  assert_true(u1.version_id() > s2.version_id())
  assert_true(u1.revision() > s2.revision())
  assert_eq(session.parent_of(u1.version_id()), Some(s2.version_id()))
  assert_true(session.is_verified_ancestor(s0.version_id(), u1.version_id()))
  assert_eq(session.can_undo(), true)
  assert_eq(session.can_redo(), true)
  assert_eq(session.undo_depth(), 1)
  assert_eq(session.redo_depth(), 1)

  // Redo -> restores s2 state/crev/state_identity, advances version_id & revision.
  let r1 = session.redo().unwrap()
  assert_eq(r1.state().value, 30)
  assert_eq(r1.content_revision(), s2.content_revision())
  assert_eq(r1.state_identity(), s2.state_identity())
  assert_true(r1.version_id() > u1.version_id())
  assert_true(r1.revision() > u1.revision())
  assert_eq(session.parent_of(r1.version_id()), Some(u1.version_id()))
  assert_eq(session.undo_depth(), 2)
  assert_eq(session.redo_depth(), 0)

  // Undo twice back to s0, then branch with a new commit clearing redo stack.
  let u2 = session.undo().unwrap()
  assert_eq(u2.state().value, 20)
  let u3 = session.undo().unwrap()
  assert_eq(u3.state().value, 10)
  assert_eq(u3.content_revision(), s0.content_revision())
  assert_eq(u3.state_identity(), s0.state_identity())
  assert_eq(session.undo_depth(), 0)
  assert_eq(session.redo_depth(), 2)

  let branch = commit_value(session, 99).snapshot()
  assert_eq(branch.state().value, 99)
  assert_eq(session.undo_depth(), 1)
  assert_eq(session.redo_depth(), 0)
  assert_eq(session.can_redo(), false)
  assert_eq(session.parent_of(branch.version_id()), Some(u3.version_id()))
  assert_true(
    session.is_verified_ancestor(s0.version_id(), branch.version_id()),
  )
  assert_true(
    session.is_verified_ancestor(u3.version_id(), branch.version_id()),
  )
  assert_eq(
    session.is_verified_ancestor(
      @base.VersionId::new(999UL),
      branch.version_id(),
    ),
    false,
  )
}

///|
test "DomainSession map_all_states hydrates head undo redo without changing identity and is atomic on error" {
  let session = new_fake_session(initial_value=10)
  ignore(commit_value(session, 20))
  ignore(commit_value(session, 30))
  ignore(session.undo()) // head=20, undo=[10], redo=[30]
  let before_head = session.snapshot()

  // Failing transform on the 2nd call leaves head, undo, and redo unchanged.
  let calls = Ref(0)
  match
    capture_core_err(() => {
      session.map_all_states(s => {
        calls.val += 1
        if calls.val == 2 {
          raise @base.InvalidTarget(reason="hydration failed")
        }
        { ..s, hydrated: true, note: "partial", }
      })
    }) {
    Some(@base.InvalidTarget(reason="hydration failed")) => ()
    _ => fail("expected hydration failure")
  }
  assert_eq(session.state().hydrated, false)
  assert_eq(session.state().note, "init")
  assert_eq(session.snapshot().version_id(), before_head.version_id())
  assert_eq(session.snapshot().state_identity(), before_head.state_identity())

  // Successful hydration updates head + undo + redo without touching identity/revisions.
  session.map_all_states(s => { ..s, hydrated: true, note: "loaded", })
  let after_head = session.snapshot()
  assert_eq(after_head.state().value, 20)
  assert_eq(after_head.state().hydrated, true)
  assert_eq(after_head.state().note, "loaded")
  assert_eq(after_head.version_id(), before_head.version_id())
  assert_eq(after_head.revision(), before_head.revision())
  assert_eq(after_head.content_revision(), before_head.content_revision())
  assert_eq(after_head.state_identity(), before_head.state_identity())
  // Previously captured snapshot stays immutable.
  assert_eq(before_head.state().hydrated, false)

  let undone = session.undo().unwrap()
  assert_eq(undone.state().value, 10)
  assert_eq(undone.state().hydrated, true)
  assert_eq(undone.state().note, "loaded")
  ignore(session.redo())
  let redone = session.redo().unwrap()
  assert_eq(redone.state().value, 30)
  assert_eq(redone.state().hydrated, true)
  assert_eq(redone.state().note, "loaded")
}

///|
test "DomainSession close is idempotent clears head and preserves prior snapshots" {
  let session = new_fake_session(initial_value=10)
  let c1 = commit_value(session, 25).snapshot()
  let c1_vid = c1.version_id()
  let c1_sid = c1.state_identity()
  session.close()
  session.close()
  assert_eq(session.is_closed(), true)
  assert_eq(session.try_snapshot() is None, true)
  assert_eq(session.can_undo(), false)
  assert_eq(session.can_redo(), false)
  assert_eq(session.undo_depth(), 0)
  assert_eq(session.redo_depth(), 0)
  assert_eq(session.parent_of(c1_vid), None)
  assert_eq(session.is_verified_ancestor(c1_vid, c1_vid), false)

  match capture_core_err(() => session.snapshot()) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on snapshot after close")
  }
  match capture_core_err(() => session.state()) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on state after close")
  }
  match capture_core_err(() => session.undo()) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on undo after close")
  }
  match capture_core_err(() => session.redo()) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on redo after close")
  }
  match capture_core_err(() => session.map_all_states(s => s)) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on map_all_states after close")
  }
  match capture_core_err(() => commit_value(session, 30)) {
    Some(@base.InvalidTarget(..)) => ()
    _ => fail("expected InvalidTarget on commit after close")
  }

  // Previously returned snapshot remains completely intact.
  assert_eq(c1.version_id(), c1_vid)
  assert_eq(c1.state_identity(), c1_sid)
  assert_eq(c1.state().value, 25)
}
