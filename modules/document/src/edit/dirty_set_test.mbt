///|
/// R06 verification tests: persistent HAMT dirty paragraph set with O(1) count,
/// O(log N) lookup, exact single-commit delta tracking, undo/branch isolation,
/// and deterministic sorted enumeration.

///|
fn make_r06_session(
  paragraph_count : Int32,
  doc_id : UInt64,
) -> @edit.DocumentSession raise @base.CoreError {
  let texts : Array[String] = Array(capacity=paragraph_count)
  for i in 0..<paragraph_count {
    texts.push("Paragraph \{i}")
  }
  @edit.DocumentSession::from_texts(
    doc_id=@base.DocumentId::new(doc_id),
    origin_digest="r06-origin-\{paragraph_count}",
    texts~,
  )
}

///|
test "r06_persistent_dirty_set_scales_across_20_200_2000_edits_with_history" {
  for count in [20, 200, 2000] {
    let session = make_r06_session(count, count.to_uint64())
    let pids = session.state().paragraph_ids()
    let history : Array[@model.DocumentState] = [session.state()]
    assert_eq(history[0].dirty_paragraph_count(), 0)
    assert_eq(history[0].has_dirty_paragraphs(), false)
    assert_eq(
      session.last_changed_paragraph_ids(),
      ReadOnlyArray::from_array([]),
    )
    // Edit in reverse order so dirty_paragraph_ids() sorting is exercised too.
    for step in 0..<count {
      let pid = pids[count - 1 - step]
      let next = @edit.replace_paragraph_text(session, pid, "Edit \{step}")
      let expected = step + 1
      assert_eq(next.dirty_paragraph_count(), expected)
      assert_eq(next.has_dirty_paragraphs(), true)
      assert_eq(next.is_paragraph_dirty(pid), true)
      assert_eq(
        next.last_changed_paragraph_ids(),
        ReadOnlyArray::from_array([pid]),
      )
      assert_eq(
        session.last_changed_paragraph_ids(),
        ReadOnlyArray::from_array([pid]),
      )
      if step + 1 < count {
        let untouched = pids[0]
        assert_eq(next.is_paragraph_dirty(untouched), false)
      }
      history.push(next)
    }
    // Repeated edit on an already-dirty paragraph must not increase count.
    let repeat_pid = pids[count / 2]
    let after_repeat = @edit.replace_paragraph_text(
      session, repeat_pid, "Repeat edit",
    )
    assert_eq(after_repeat.dirty_paragraph_count(), count)
    assert_eq(after_repeat.is_paragraph_dirty(repeat_pid), true)
    assert_eq(
      after_repeat.last_changed_paragraph_ids(),
      ReadOnlyArray::from_array([repeat_pid]),
    )
    assert_eq(
      session.last_changed_paragraph_ids(),
      ReadOnlyArray::from_array([repeat_pid]),
    )
    // Historical snapshots remain isolated and unchanged.
    assert_eq(history[0].dirty_paragraph_count(), 0)
    assert_eq(history[0].is_paragraph_dirty(pids[count - 1]), false)
    let mid_snap = history[count / 2]
    assert_eq(mid_snap.dirty_paragraph_count(), count / 2)
    assert_eq(mid_snap.is_paragraph_dirty(pids[count - 1]), true)
    assert_eq(mid_snap.is_paragraph_dirty(pids[0]), false)
    // Enumerated dirty_paragraph_ids() is sorted deterministically by NodeId.
    let dirty_sorted = after_repeat.dirty_paragraph_ids()
    assert_eq(dirty_sorted.length(), count)
    for i in 0..<count {
      assert_eq(dirty_sorted[i], pids[i])
    }
    // Undo the repeated edit: count stays K and changed delta is repeat_pid.
    let undone_repeat = @edit.undo(session).unwrap()
    assert_eq(undone_repeat.dirty_paragraph_count(), count)
    assert_eq(
      session.last_changed_paragraph_ids(),
      ReadOnlyArray::from_array([repeat_pid]),
    )
    // Undo all K distinct edits back to the clean saved baseline.
    for step in 0..<count {
      let expected_rev_pid = pids[step]
      let undone = @edit.undo(session).unwrap()
      assert_eq(undone.dirty_paragraph_count(), count - 1 - step)
      assert_eq(undone.is_paragraph_dirty(expected_rev_pid), false)
      assert_eq(
        session.last_changed_paragraph_ids(),
        ReadOnlyArray::from_array([expected_rev_pid]),
      )
    }
    assert_eq(session.state().has_dirty_paragraphs(), false)
    assert_eq(session.state().dirty_paragraph_count(), 0)
    assert_eq(
      session.state().dirty_paragraph_ids(),
      ReadOnlyArray::from_array([]),
    )
    assert_eq(session.can_undo(), false)
  }
}

///|
test "r06_fork_branch_after_undo_and_direct_clean_flag_toggle" {
  let session = make_r06_session(200, 999UL)
  let pids = session.state().paragraph_ids()
  for i in 0..<100 {
    ignore(@edit.replace_paragraph_text(session, pids[i], "BranchA \{i}"))
  }
  let branch_a_head = session.state()
  assert_eq(branch_a_head.dirty_paragraph_count(), 100)
  // Undo 50 steps -> 50 dirty paragraphs remain.
  for _ in 0..<50 {
    ignore(@edit.undo(session))
  }
  assert_eq(session.state().dirty_paragraph_count(), 50)
  assert_eq(session.can_redo(), true)
  // Fork onto a new branch by editing paragraph 150.
  let branch_b_head = @edit.replace_paragraph_text(
    session,
    pids[150],
    "BranchB 150",
  )
  assert_eq(session.can_redo(), false)
  assert_eq(branch_b_head.dirty_paragraph_count(), 51)
  assert_eq(branch_b_head.is_paragraph_dirty(pids[150]), true)
  assert_eq(branch_b_head.is_paragraph_dirty(pids[99]), false)
  // Earlier branch snapshot retains all 100 dirty paragraphs intact.
  assert_eq(branch_a_head.dirty_paragraph_count(), 100)
  assert_eq(branch_a_head.is_paragraph_dirty(pids[99]), true)
  assert_eq(branch_a_head.is_paragraph_dirty(pids[150]), false)
  // Redo after fork returns None, and clearing dirty directly works cleanly.
  assert_true(@edit.redo(session) is None)
  let p0 = branch_b_head.paragraph_by_id(pids[0]).unwrap()
  let cleaned = branch_b_head.replace_paragraph(
    p0.with_edit(
      content_rev=@base.ContentRevision::new(p0.content_rev.value() + 1UL),
      text=p0.text,
      runs=p0.runs,
      anchors=p0.anchors,
      protected_spans=p0.protected_spans,
      dirty=false,
    ),
    content_rev=@base.ContentRevision::new(
      branch_b_head.content_rev().value() + 1UL,
    ),
  )
  assert_eq(cleaned.dirty_paragraph_count(), 50)
  assert_eq(cleaned.is_paragraph_dirty(pids[0]), false)
  assert_eq(branch_b_head.dirty_paragraph_count(), 51)
  assert_eq(branch_b_head.is_paragraph_dirty(pids[0]), true)
  // No-op text replacement clears last_changed_paragraph_ids without changing state.
  let noop_state = @edit.replace_paragraph_text(
    session,
    pids[150],
    "BranchB 150",
  )
  assert_eq(noop_state.dirty_paragraph_count(), 51)
  assert_eq(session.last_changed_paragraph_ids(), ReadOnlyArray::from_array([]))
  @edit.close(session)
  assert_eq(session.is_closed(), true)
  assert_eq(session.last_changed_paragraph_ids(), ReadOnlyArray::from_array([]))
}
