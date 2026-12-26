///|
fn expect_crdt_err(
  f : () -> Unit raise @crdt.CrdtError,
  expected : @protocol.CollabErrorCode,
) -> Unit raise {
  let mut got : @protocol.CollabErrorCode? = None
  f() catch {
    @crdt.CrdtError(code~, ..) => got = Some(code)
  }
  assert_eq(got, Some(expected))
}

///|
/// Simple deterministic xorshift64 PRNG for fixed-seed fuzz testing.
struct Rng {
  mut state : UInt64
}

///|
fn Rng::new(seed : UInt64) -> Rng {
  { state: seed, }
}

///|
fn Rng::next(self : Rng) -> UInt64 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  x
}

///|
fn Rng::next_int(self : Rng, bound : Int32) -> Int32 {
  (self.next() % bound.to_uint64()).to_int()
}

///|
test "unicode surrogate pair concurrent insert with out-of-order initial state converges to 甲🍎AB乙" {
  // JS/origin creates initial doc with "甲🍎乙" (UTF-16 offsets: 甲=0, 🍎=1..2, 乙=3)
  let seed_doc = @crdt.CollabDoc::new(1UL, guid="unicode-doc")
  let _ = seed_doc.insert_text("body", 0, "甲🍎乙")
  let init_update = seed_doc.encode_update_v1()

  // Replica A and B load initial state and concurrently insert at UTF-16 offset 3.
  // YATA orders smaller client_id first on concurrent insert at the same anchor (100 < 200 => AB).
  let replica_a = @crdt.CollabDoc::new(100UL, guid="unicode-doc")
  let replica_b = @crdt.CollabDoc::new(200UL, guid="unicode-doc")
  let _ = replica_a.apply_update_v1(init_update)
  let _ = replica_b.apply_update_v1(init_update)

  // Track sticky position at offset 3 (before 乙) before concurrent edits.
  let sticky_before_yi = replica_a
    .encode_sticky_index("body", 3, assoc=@yrs.Assoc::After)
    .unwrap()

  let upd_a = replica_a.insert_styled_text("body", 3, "A", [
    ("bold", @yrs.Any::Bool(true)),
  ])
  let upd_b = replica_b.insert_text("body", 3, "B")

  // Third replica receives deltas BEFORE initial state (out-of-order) and duplicates.
  let replica_c = @crdt.CollabDoc::new(300UL, guid="unicode-doc")
  let s_b = replica_c.apply_update_v1(upd_b)
  assert_true(s_b.has_pending_updates)
  let s_a = replica_c.apply_update_v1(upd_a)
  assert_true(s_a.has_pending_updates)
  // Duplicate delivery before init
  let _ = replica_c.apply_update_v1(upd_b)
  let _ = replica_c.apply_update_v1(upd_a)
  // Finally deliver initial state
  let s_init = replica_c.apply_update_v1(init_update)
  assert_false(s_init.has_pending_updates)

  // Sync A and B cross-updates too
  let _ = replica_a.apply_update_v1(upd_b)
  let _ = replica_b.apply_update_v1(upd_a)
  // Duplicate init replay on C
  let _ = replica_c.apply_update_v1(init_update)

  let text_a = replica_a.get_text("body")
  let text_b = replica_b.get_text("body")
  let text_c = replica_c.get_text("body")
  assert_eq(text_a, "甲🍎AB乙")
  assert_eq(text_b, "甲🍎AB乙")
  assert_eq(text_c, "甲🍎AB乙")

  // Sticky index anchored at 乙 follows it to UTF-16 offset 5 after A and B inserts.
  assert_eq(replica_c.resolve_sticky_index(sticky_before_yi), Some(5))
  // Rich text attribute survived merge on replica C.
  let deltas = replica_c.get_text_delta("body")
  let mut saw_bold_a = false
  for chunk in deltas {
    if chunk.insert.to_string() == "A" {
      for attr in chunk.attributes {
        if attr.0 == "bold" && attr.1 == @yrs.Any::Bool(true) {
          saw_bold_a = true
        }
      }
    }
  }
  assert_true(saw_bold_a)
}

///|
test "delete-set sync reconciles 123 vs 13 when state vectors match" {
  let origin = @crdt.CollabDoc::new(1UL, guid="del-doc")
  let _ = origin.insert_text("body", 0, "123")
  let init_update = origin.encode_update_v1()

  let doc_a = @crdt.CollabDoc::new(10UL, guid="del-doc")
  let doc_b = @crdt.CollabDoc::new(20UL, guid="del-doc")
  let _ = doc_a.apply_update_v1(init_update)
  let _ = doc_b.apply_update_v1(init_update)

  // Delete middle character '2' only on doc_a (does NOT advance state vector clocks).
  let _ = doc_a.delete_text("body", 1, 1)
  assert_eq(doc_a.get_text("body"), "13")
  assert_eq(doc_b.get_text("body"), "123")
  assert_true(doc_a.has_equal_state_vector(doc_b))

  // Detect delete-set divergence even though state vectors match.
  let diff = doc_a.diff_delete_sets(doc_b.encode_delete_set_v1())
  assert_eq(diff.local_deletions, 1)
  assert_eq(diff.remote_deletions, 0)
  assert_eq(diff.missing_from_remote, 1)

  // Exchange delete-bearing v1 diff update even with equal state vectors.
  let del_sync = doc_a.encode_delete_sync_v1()
  let _ = doc_b.apply_update_v1(del_sync)
  assert_eq(doc_b.get_text("body"), "13")
  let after_diff = doc_a.diff_delete_sets(doc_b.encode_delete_set_v1())
  assert_eq(after_diff.missing_from_remote, 0)
  assert_eq(after_diff.missing_from_local, 0)
}

///|
test "causal DAG ordering, lamport validation, late-arrival replay, and quarantine" {
  let dag = @crdt.CausalDag::new(replica_id_byte_len=4)
  let op_a1 : @crdt.CausalOp = {
    id: { replica_id: "repA", counter: 1UL, step: 0, },
    lamport: 1UL,
    preds: [],
    payload: b"a1",
    batch_id: "bA1",
    received_at_ms: 100L,
  }
  let op_b1 : @crdt.CausalOp = {
    id: { replica_id: "repB", counter: 1UL, step: 0, },
    lamport: 1UL,
    preds: [],
    payload: b"b1",
    batch_id: "bB1",
    received_at_ms: 100L,
  }
  let op_a2 : @crdt.CausalOp = {
    id: { replica_id: "repA", counter: 2UL, step: 0, },
    lamport: 2UL,
    preds: [op_a1.id],
    payload: b"a2",
    batch_id: "bA2",
    received_at_ms: 110L,
  }
  // Submit b1 first, then a2 (quarantined waiting on a1), then late-arriving a1.
  match dag.submit_op(op_b1) {
    Integrated(earliest_change_index~, order~, ..) => {
      assert_eq(earliest_change_index, Some(0))
      assert_eq(order, ["repB:1:0"])
    }
    _ => assert_true(false)
  }
  match dag.submit_op(op_a2) {
    Quarantined(missing_preds~, ..) => assert_eq(missing_preds, ["repA:1:0"])
    _ => assert_true(false)
  }
  assert_eq(dag.quarantined_count(), 1)
  match dag.submit_op(op_a1) {
    Integrated(earliest_change_index~, unblocked~, order~) => {
      // Late arrival a1 sorts BEFORE b1 -> earliest change index is 0!
      assert_eq(earliest_change_index, Some(0))
      assert_eq(unblocked, ["repA:2:0"])
      assert_eq(order, ["repA:1:0", "repB:1:0", "repA:2:0"])
    }
    _ => assert_true(false)
  }
  // Exact duplicate is ignored cleanly.
  match dag.submit_op(op_a1) {
    Duplicate(key~) => assert_eq(key, "repA:1:0")
    _ => assert_true(false)
  }
  // Conflicting duplicate rejected.
  let bad_dup : @crdt.CausalOp = { ..op_a1, payload: b"tampered", }
  expect_crdt_err(
    () => {
      let _ = dag.submit_op(bad_dup)
    },
    Conflict,
  )
  // Invalid lamport clock (expected 3, got 5) rejected and tracked.
  let bad_lamport : @crdt.CausalOp = {
    id: { replica_id: "repA", counter: 3UL, step: 0, },
    lamport: 5UL,
    preds: [op_a2.id],
    payload: b"bad",
    batch_id: "bBad",
    received_at_ms: 120L,
  }
  expect_crdt_err(
    () => {
      let _ = dag.submit_op(bad_lamport)
    },
    Conflict,
  )
  assert_true(dag.is_rejected("repA:3:0"))
  // Dependent on rejected op is automatically rejected.
  let dep_on_bad : @crdt.CausalOp = {
    id: { replica_id: "repB", counter: 2UL, step: 0, },
    lamport: 6UL,
    preds: [bad_lamport.id],
    payload: b"dep",
    batch_id: "bDep",
    received_at_ms: 130L,
  }
  match dag.submit_op(dep_on_bad) {
    RejectedDependency(rejected_pred~, ..) =>
      assert_eq(rejected_pred, "repA:3:0")
    _ => assert_true(false)
  }
  // Variable replica_id length rejected when fixed length configured.
  let bad_rep : @crdt.CausalOp = {
    id: { replica_id: "short", counter: 1UL, step: 0, },
    lamport: 1UL,
    preds: [],
    payload: b"x",
    batch_id: "bShort",
    received_at_ms: 130L,
  }
  expect_crdt_err(
    () => {
      let _ = dag.submit_op(bad_rep)
    },
    Unsupported,
  )
}

///|
test "quarantine enforces 128 batches, 8 MiB bytes, and 10_000 ms gap wait" {
  let dag = @crdt.CausalDag::new()
  let missing : @crdt.OpId = { replica_id: "r0", counter: 99UL, step: 0, }
  for i in 0..<@protocol.DefaultMaxPendingBatches {
    let op : @crdt.CausalOp = {
      id: { replica_id: "r1", counter: i.to_uint64() + 1UL, step: 0, },
      lamport: 2UL,
      preds: [missing],
      payload: b"x",
      batch_id: "batch-\{i}",
      received_at_ms: 1_000L,
    }
    match dag.submit_op(op) {
      Quarantined(..) => ()
      _ => assert_true(false)
    }
  }
  assert_eq(dag.quarantined_batch_count(), 128)
  // 129th batch rejected.
  let extra_batch : @crdt.CausalOp = {
    id: { replica_id: "r1", counter: 200UL, step: 0, },
    lamport: 2UL,
    preds: [missing],
    payload: b"x",
    batch_id: "batch-128",
    received_at_ms: 1_000L,
  }
  expect_crdt_err(
    () => {
      let _ = dag.submit_op(extra_batch)
    },
    LimitExceeded,
  )
  // Exactly 10_000 ms stays waiting; 10_001 ms expires.
  assert_eq(dag.expire_quarantine(11_000L).length(), 0)
  assert_eq(dag.expire_quarantine(11_001L).length(), 128)
  assert_eq(dag.quarantined_count(), 0)

  // Pending bytes exact 8 MiB (8 x 1 MiB frames) pass, +1 byte rejected.
  let chunk = Bytes::make(@protocol.DefaultMaxFrameBytes, b'\x01')
  for i in 0..<8 {
    let op : @crdt.CausalOp = {
      id: { replica_id: "r2", counter: i.to_uint64() + 1UL, step: 0, },
      lamport: 2UL,
      preds: [missing],
      payload: chunk,
      batch_id: "big-\{i}",
      received_at_ms: 2_000L,
    }
    let _ = dag.submit_op(op)
  }
  assert_eq(
    dag.quarantined_bytes(),
    @protocol.DefaultMaxPendingBytes.to_int64(),
  )
  let plus_one : @crdt.CausalOp = {
    id: { replica_id: "r2", counter: 9UL, step: 0, },
    lamport: 2UL,
    preds: [missing],
    payload: b"\x03",
    batch_id: "big-over",
    received_at_ms: 2_000L,
  }
  expect_crdt_err(
    () => {
      let _ = dag.submit_op(plus_one)
    },
    LimitExceeded,
  )
}

///|
test "idempotent tx dedup returns original receipt or rejects conflicting digest" {
  let dedup = @crdt.TxDedupLog::new()
  let (r1, dup1) = dedup.record("r1:1", "sha256:aaa", 10UL, 500L)
  assert_false(dup1)
  assert_eq(r1.server_seq, 10UL)

  let (r2, dup2) = dedup.record("r1:1", "sha256:aaa", 99UL, 600L)
  assert_true(dup2)
  assert_eq(r2.server_seq, 10UL)
  assert_eq(r2.accepted_at_ms, 500L)

  expect_crdt_err(
    () => {
      let _ = dedup.record("r1:1", "sha256:bbb", 100UL, 700L)
    },
    Conflict,
  )
}

///|
test "per-author undo/redo isolates remote edits and detects conflicts" {
  let mgr = @crdt.AuthorUndoManager::new("alice", tracked_origins=[
    b"local-alice",
  ])
  let b1 : @crdt.UndoBatch = {
    tx_id: "a:1",
    author_id: "alice",
    origin: b"local-alice",
    writes: [
      {
        target: "section-1",
        op_id: "a:1:0",
        author_id: "alice",
        version: 1UL,
        added_structure: true,
      },
    ],
    inverse_label: "Remove section-1",
    captured_at_ms: 100L,
  }
  assert_true(mgr.record_local_batch(b1))
  mgr.stop_capturing()

  // Untracked origin is ignored from undo stack.
  let untracked : @crdt.UndoBatch = {
    tx_id: "a:2",
    author_id: "alice",
    origin: b"agent-auto",
    writes: [
      {
        target: "cell-A1",
        op_id: "a:2:0",
        author_id: "alice",
        version: 1UL,
        added_structure: false,
      },
    ],
    inverse_label: "Revert A1",
    captured_at_ms: 101L,
  }
  assert_false(mgr.record_local_batch(untracked))
  assert_eq(mgr.undo_len(), 1)

  // Peer adds child structure inside section-1 -> remote edit does NOT clear undo stack.
  mgr.record_remote_write(
    {
      target: "para-peer",
      op_id: "bob:1:0",
      author_id: "bob",
      version: 1UL,
      added_structure: true,
    },
    parent_target="section-1",
  )
  assert_eq(mgr.undo_len(), 1)
  match mgr.undo() {
    Conflicted(conflict) => {
      assert_eq(conflict.target, "section-1")
      assert_eq(conflict.peer_author_id, "bob")
      assert_eq(conflict.location, "para-peer")
    }
    _ => assert_true(false)
  }

  // Second clean local batch can undo/redo safely until peer overwrites it.
  let b3 : @crdt.UndoBatch = {
    tx_id: "a:3",
    author_id: "alice",
    origin: b"local-alice",
    writes: [
      {
        target: "cell-B2",
        op_id: "a:3:0",
        author_id: "alice",
        version: 1UL,
        added_structure: false,
      },
    ],
    inverse_label: "Clear B2",
    captured_at_ms: 200L,
  }
  assert_true(mgr.record_local_batch(b3))
  match mgr.undo() {
    Applied(popped) => assert_eq(popped.tx_id, "a:3")
    _ => assert_true(false)
  }
  assert_true(mgr.can_redo())
  // Peer writes B2 while b3 is on redo stack -> redo reports conflict.
  mgr.record_remote_write({
    target: "cell-B2",
    op_id: "bob:2:0",
    author_id: "bob",
    version: 2UL,
    added_structure: false,
  })
  assert_true(mgr.can_redo())
  match mgr.redo() {
    Conflicted(conflict) => assert_eq(conflict.peer_author_id, "bob")
    _ => assert_true(false)
  }
}

///|
test "batch step cap (256 exact / 257 rejected) and cancel leaves no partial mutation" {
  let doc = @crdt.CollabDoc::new(1UL, guid="budget-doc")
  let batch = @crdt.StagedBatch::new()
  for i in 0..<@protocol.DefaultMaxBatchSteps {
    batch.push(Insert(root="body", index=i, text="x"))
  }
  assert_eq(batch.step_count(), 256)
  expect_crdt_err(
    () => batch.push(Insert(root="body", index=256, text="y")),
    LimitExceeded,
  )
  // Cancel leaves document completely untouched.
  batch.cancel()
  assert_true(batch.is_cancelled())
  expect_crdt_err(
    () => {
      let _ = doc.commit_batch(batch)
    },
    Conflict,
  )
  assert_eq(doc.get_text("body"), "")

  // Failed second step inside a batch leaves no partial first step applied.
  let failing = @crdt.StagedBatch::new()
  failing.push(Insert(root="body", index=0, text="hello"))
  failing.push(Delete(root="body", index=10, length=2))
  expect_crdt_err(
    () => {
      let _ = doc.commit_batch(failing)
    },
    Conflict,
  )
  assert_eq(doc.get_text("body"), "")

  // Fresh valid 256-step batch commits atomically.
  let ok_batch = @crdt.StagedBatch::new()
  for i in 0..<@protocol.DefaultMaxBatchSteps {
    ok_batch.push(Insert(root="body", index=i, text="a"))
  }
  let _ = doc.commit_batch(ok_batch)
  assert_eq(doc.get_text("body").length(), 256)
}

///|
test "3-human + 1-agent fixed-seed fuzz convergence across reorder, duplicate, delayed init, lost ACK, partition, restart, compaction" {
  let rng = Rng::new(0x5046_5F46_555A_5A31UL)
  let seed_doc = @crdt.CollabDoc::new(999UL, guid="fuzz-doc")
  let _ = seed_doc.insert_text("body", 0, "Start甲🍎End")
  let init_update = seed_doc.encode_update_v1()

  // 3 humans (clients 10, 20, 30) + 1 agent (client 40)
  let clients : Array[UInt64] = [10UL, 20UL, 30UL, 40UL]
  let replicas : Array[@crdt.CollabDoc] = [
    @crdt.CollabDoc::new(clients[0], guid="fuzz-doc"),
    @crdt.CollabDoc::new(clients[1], guid="fuzz-doc"),
    @crdt.CollabDoc::new(clients[2], guid="fuzz-doc"),
    @crdt.CollabDoc::new(clients[3], guid="fuzz-doc"),
  ]
  let dedups : Array[@crdt.TxDedupLog] = [
    @crdt.TxDedupLog::new(),
    @crdt.TxDedupLog::new(),
    @crdt.TxDedupLog::new(),
    @crdt.TxDedupLog::new(),
  ]
  // Replica 3 (agent) intentionally starts with delayed init.
  for i in 0..<3 {
    let _ = replicas[i].apply_update_v1(init_update)
  }

  let inboxes : Array[Array[(String, String, Bytes)]] = [[], [], [], []]
  let mut seq : UInt64 = 1UL
  let tokens = ["H1", "H2", "H3", "AG", "甲", "乙"]
  let mut partitioned = false

  for step in 0..<40 {
    // Toggle temporary partition between {0,1} and {2,3}.
    if step == 12 {
      partitioned = true
    } else if step == 24 {
      partitioned = false
    }
    // Deliver delayed init to agent partway through.
    if step == 10 {
      let _ = replicas[3].apply_update_v1(init_update)
    }
    let actor = rng.next_int(4)
    let doc = replicas[actor]
    // Skip local edits on agent before delayed init arrives.
    if actor == 3 && step < 10 {
      continue
    }
    let cur = doc.get_text("body")
    let cur_len = cur.length()
    let tx_id = "r\{actor}:\{seq}"
    let digest = "d:\{seq}"
    let upd = if cur_len > 2 && rng.next_int(4) == 0 {
      let del_pos = rng.next_int(cur_len - 1)
      // Avoid splitting surrogate pair in 🍎 (check simple ASCII/BMP safe delete of 1 unit if not surrogate).
      let cu = cur.code_unit_at(del_pos).to_int()
      if cu >= 0xD800 && cu <= 0xDFFF {
        doc.insert_text("body", cur_len, tokens[rng.next_int(tokens.length())])
      } else {
        doc.delete_text("body", del_pos, 1)
      }
    } else {
      let pos = if cur_len == 0 { 0 } else { rng.next_int(cur_len + 1) }
      let cu_before = if pos > 0 {
        cur.code_unit_at(pos - 1).to_int()
      } else {
        0
      }
      let safe_pos = if cu_before >= 0xD800 && cu_before <= 0xDBFF {
        pos + 1
      } else {
        pos
      }
      let tok = tokens[rng.next_int(tokens.length())]
      doc.insert_text("body", safe_pos, tok)
    }
    let _ = dedups[actor].record(tx_id, digest, seq, step.to_int64() * 10L)
    // Broadcast update with potential reordering, duplication, and simulated lost ACK.
    for target in 0..<4 {
      if target == actor {
        continue
      }
      if partitioned && (actor < 2) != (target < 2) {
        inboxes[target].push((tx_id, digest, upd))
        continue
      }
      inboxes[target].push((tx_id, digest, upd))
      // Duplicate ~30% of deliveries
      if rng.next_int(10) < 3 {
        inboxes[target].push((tx_id, digest, upd))
      }
    }
    // Randomly drain a reordered message from one non-partitioned inbox.
    let recv = rng.next_int(4)
    if !inboxes[recv].is_empty() && !(partitioned && step % 2 == 0) {
      let pick = rng.next_int(inboxes[recv].length())
      let msg = inboxes[recv].remove(pick)
      let (_, is_dup) = dedups[recv].record(
        msg.0,
        msg.1,
        seq,
        step.to_int64() * 10L,
      )
      if !is_dup {
        let _ = replicas[recv].apply_update_v1(msg.2)
      } else {
        // Re-applying duplicate update must be idempotent.
        let _ = replicas[recv].apply_update_v1(msg.2)
      }
    }
    // Simulate restart + compaction on replica 1 at step 28.
    if step == 28 {
      let compacted = replicas[1].encode_update_v1()
      let restarted = @crdt.CollabDoc::new(clients[1], guid="fuzz-doc")
      let _ = restarted.apply_update_v1(compacted)
      replicas[1] = restarted
    }
    seq = seq + 1UL
  }

  // Partition heals: flush all remaining inboxes in reverse order.
  for recv in 0..<4 {
    while !inboxes[recv].is_empty() {
      let msg = inboxes[recv].pop().unwrap()
      let _ = replicas[recv].apply_update_v1(msg.2)
    }
  }
  // Final anti-entropy sync (state + delete-set) across all 4 replicas.
  for i in 0..<4 {
    let snap = replicas[i].encode_update_v1()
    for j in 0..<4 {
      if i != j {
        let _ = replicas[j].apply_update_v1(snap)
      }
    }
  }

  let expected = replicas[0].get_text("body")
  assert_eq(replicas[1].get_text("body"), expected)
  assert_eq(replicas[2].get_text("body"), expected)
  assert_eq(replicas[3].get_text("body"), expected)
  // Verify delete sets also match across all 4 replicas.
  let ds0 = replicas[0].encode_delete_set_v1()
  for i in 1..<4 {
    let diff = replicas[i].diff_delete_sets(ds0)
    assert_eq(diff.missing_from_local, 0)
    assert_eq(diff.missing_from_remote, 0)
  }
  // Subsequent edit after convergence still stays consistent across all replicas.
  let tail_upd = replicas[3].insert_text(
    "body",
    replicas[3].get_text("body").length(),
    "!",
  )
  for i in 0..<3 {
    let _ = replicas[i].apply_update_v1(tail_upd)
    assert_eq(replicas[i].get_text("body"), expected + "!")
  }
}
