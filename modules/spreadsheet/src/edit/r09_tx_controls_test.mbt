///|
/// R09 P58.1B/1C transaction contract tests on `WorkbookSession`:
/// disjoint candidate rebase, same-cell & structural conflict rejection,
/// undo+fork divergence rejection, atomic batch rollback, and tamper-evident
/// deterministic replay verification.

///|
fn r09_wb_cc(row : Int32, col : Int32) -> @store.CellCoord {
  @store.CellCoord::new(row~, col~) catch {
    _ => abort("invalid R09 workbook test coord")
  }
}

///|
fn make_r09_workbook() -> @store.WorkbookState {
  let a1 = r09_wb_cc(1, 1)
  let b1 = r09_wb_cc(1, 2)
  let mut cells = @immut_hashmap.HashMap::empty()
  cells = cells.insert(
    a1,
    @store.CellRecord::new(coord=a1, value=@store.CellValue::Number(1.0)),
  )
  cells = cells.insert(
    b1,
    @store.CellRecord::new(coord=b1, value=@store.CellValue::Text("init")),
  )
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(cells, is_protected=false)
  @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([s1]))
}

///|
test "R09 WorkbookSession candidate rebase, same-cell/structural conflict, and undo+fork rejection" {
  let a1 = r09_wb_cc(1, 1)
  let b1 = r09_wb_cc(1, 2)
  let c1 = r09_wb_cc(1, 3)
  let wb = make_r09_workbook()
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(901UL),
    origin_digest="r09-wb-rebase",
    initial_state=wb,
  )
  let base_id = session.state_identity()
  let base_ver = session.version_id()

  // Intervening edit on A1; candidate edits disjoint B1 -> rebase succeeds!
  ignore(session.set_cell_number("Sheet1", a1, 10.0))
  let (rebased_id, rebased) = session.apply_candidate_cell_edit(
    expected_base=base_id,
    expected_base_version=base_ver,
    sheet_name="Sheet1",
    coord=b1,
    @edit.XlsxBatchOp::SetString("ok"),
  )
  assert_true(rebased)
  assert_eq(session.state_identity(), rebased_id)
  assert_eq(
    session.state().sheet_at(0).cell_value(a1),
    @store.CellValue::Number(10.0),
  )
  assert_eq(
    session.state().sheet_at(0).cell_value(b1),
    @store.CellValue::Text("ok"),
  )

  // Candidate against base_id targeting A1 (modified since base_id) -> CandidateConflict, zero mutation!
  let head_before_conflict = session.state_identity()
  let ver_before_conflict = session.version_id()
  let same_cell_res : Result[
    (@transaction.StateIdentity, Bool),
    @base.CoreError,
  ] = Ok(
    session.apply_candidate_cell_edit(
      expected_base=base_id,
      sheet_name="Sheet1",
      coord=a1,
      @edit.XlsxBatchOp::SetNumber(99.0),
    ),
  ) catch {
    err => Err(err)
  }
  assert_true(same_cell_res is Err(@base.CandidateConflict(..)))
  assert_eq(session.state_identity(), head_before_conflict)
  assert_eq(session.version_id(), ver_before_conflict)
  assert_eq(
    session.state().sheet_at(0).cell_value(a1),
    @store.CellValue::Number(10.0),
  )

  // Intervening structural edit on Sheet1 blocks rebase on C1.
  let pre_struct_id = session.state_identity()
  ignore(session.insert_rows("Sheet1", 1, 1))
  let head_after_struct = session.state_identity()
  let struct_res : Result[(@transaction.StateIdentity, Bool), @base.CoreError] = Ok(
    session.apply_candidate_cell_edit(
      expected_base=pre_struct_id,
      sheet_name="Sheet1",
      coord=c1,
      @edit.XlsxBatchOp::SetBool(true),
    ),
  ) catch {
    err => Err(err)
  }
  assert_true(struct_res is Err(@base.CandidateConflict(..)))
  assert_eq(session.state_identity(), head_after_struct)

  // Undo + fork: undone branch identity is rejected cleanly!
  let undone_branch_id = session.state_identity()
  assert_true(session.undo() is Some(_))
  ignore(session.set_cell_bool("Sheet1", c1, false))
  let head_fork = session.state_identity()
  let fork_res : Result[(@transaction.StateIdentity, Bool), @base.CoreError] = Ok(
    session.apply_candidate_cell_edit(
      expected_base=undone_branch_id,
      sheet_name="Sheet1",
      coord=b1,
      @edit.XlsxBatchOp::SetString("fork-stale"),
    ),
  ) catch {
    err => Err(err)
  }
  assert_true(fork_res is Err(@base.CandidateConflict(..)))
  assert_eq(session.state_identity(), head_fork)
  assert_eq(
    session.state().sheet_at(0).cell_value(b1),
    @store.CellValue::Text("ok"),
  )
}

///|
test "R09 WorkbookSession atomic batch rollback on failing 2nd op" {
  let a1 = r09_wb_cc(1, 1)
  let b1 = r09_wb_cc(1, 2)
  let wb = make_r09_workbook()
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(902UL),
    origin_digest="r09-wb-batch",
    initial_state=wb,
  )
  let id_before = session.state_identity()
  let ver_before = session.version_id()
  let bad_batch : ReadOnlyArray[(@store.CellCoord, @edit.XlsxBatchOp)] = [
    (a1, @edit.XlsxBatchOp::SetNumber(42.0)),
    // NaN fails validation on op 2 -> entire batch must roll back!
    (b1, @edit.XlsxBatchOp::SetNumber(0.0 / 0.0)),
  ]
  let res : Result[@transaction.StateIdentity, @base.CoreError] = Ok(
    session.apply_atomic_batch(sheet_name="Sheet1", bad_batch),
  ) catch {
    err => Err(err)
  }
  assert_true(res is Err(@base.InvalidTarget(..)))
  assert_eq(session.state_identity(), id_before)
  assert_eq(session.version_id(), ver_before)
  assert_eq(session.undo_depth(), 0)
  assert_eq(
    session.state().sheet_at(0).cell_value(a1),
    @store.CellValue::Number(1.0),
  )
  assert_eq(
    session.state().sheet_at(0).cell_value(b1),
    @store.CellValue::Text("init"),
  )

  // Valid batch commits atomically in one undo step.
  let ok_batch : ReadOnlyArray[(@store.CellCoord, @edit.XlsxBatchOp)] = [
    (a1, @edit.XlsxBatchOp::SetNumber(42.0)),
    (b1, @edit.XlsxBatchOp::SetString("batched")),
  ]
  let after_id = session.apply_atomic_batch(sheet_name="Sheet1", ok_batch)
  assert_eq(session.state_identity(), after_id)
  assert_eq(session.undo_depth(), 1)
  assert_eq(
    session.state().sheet_at(0).cell_value(a1),
    @store.CellValue::Number(42.0),
  )
  assert_eq(
    session.state().sheet_at(0).cell_value(b1),
    @store.CellValue::Text("batched"),
  )
}

///|
test "R09 WorkbookSession deterministic replay and tamper detection" {
  let a1 = r09_wb_cc(1, 1)
  let b1 = r09_wb_cc(1, 2)
  let c1 = r09_wb_cc(1, 3)
  let baseline = make_r09_workbook()
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(903UL),
    origin_digest="r09-wb-replay",
    initial_state=baseline,
  )
  let baseline_id = session.state_identity()
  ignore(session.set_cell_number("Sheet1", a1, 12.5))
  ignore(
    session.apply_atomic_batch(sheet_name="Sheet1", [
      (b1, @edit.XlsxBatchOp::SetString("row1")),
      (c1, @edit.XlsxBatchOp::SetBool(true)),
    ]),
  )
  let head_id = session.state_identity()
  let log = session.export_tx_log()
  assert_eq(log.entries.length(), 2)

  // Clean deterministic replay matches exact head StateIdentity and values.
  let (replayed, replayed_id) = @edit.WorkbookSession::replay_and_verify(
    baseline,
    baseline_id,
    log,
    expected_head_id=head_id,
  )
  assert_eq(replayed_id, head_id)
  assert_eq(replayed.sheet_at(0).cell_value(a1), @store.CellValue::Number(12.5))
  assert_eq(replayed.sheet_at(0).cell_value(b1), @store.CellValue::Text("row1"))
  assert_eq(replayed.sheet_at(0).cell_value(c1), @store.CellValue::Bool(true))

  // 1. Wrong baseline rejected.
  let wrong_base = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(904UL),
    origin_digest="wrong-origin",
    initial_state=baseline,
  ).state_identity()
  let bad_base_res : Result[
    (@store.WorkbookState, @transaction.StateIdentity),
    @base.CoreError,
  ] = Ok(@edit.WorkbookSession::replay_and_verify(baseline, wrong_base, log)) catch {
    err => Err(err)
  }
  assert_true(bad_base_res is Err(@base.ReplayMismatch(..)))

  // 2. Dropped middle batch rejected.
  let dropped_log : @transaction.DomainTxLog[@edit.WorkbookChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([log.entries[1]]),
  }
  let drop_res : Result[
    (@store.WorkbookState, @transaction.StateIdentity),
    @base.CoreError,
  ] = Ok(
    @edit.WorkbookSession::replay_and_verify(baseline, baseline_id, dropped_log),
  ) catch {
    err => Err(err)
  }
  assert_true(drop_res is Err(@base.ReplayMismatch(..)))

  // 3. Tampered entry_digest rejected.
  let e0 = log.entries[0]
  let tampered_log : @transaction.DomainTxLog[@edit.WorkbookChange] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array([
      { ..e0, entry_digest: e0.entry_digest ^ 1UL, },
      log.entries[1],
    ]),
  }
  let tamper_res : Result[
    (@store.WorkbookState, @transaction.StateIdentity),
    @base.CoreError,
  ] = Ok(
    @edit.WorkbookSession::replay_and_verify(
      baseline, baseline_id, tampered_log,
    ),
  ) catch {
    err => Err(err)
  }
  assert_true(tamper_res is Err(@base.ReplayMismatch(..)))
}

///|
fn assert_wb_fork_replay(
  session : @edit.WorkbookSession,
  baseline : @store.WorkbookState,
  baseline_id : @transaction.StateIdentity,
  expected_crevs : Array[UInt64],
  checks : Array[(@store.CellCoord, @store.CellValue)],
) -> @transaction.DomainTxLog[@edit.WorkbookChange] raise {
  let log = session.export_tx_log()
  let seqs : Array[Int32] = []
  let crevs : Array[UInt64] = []
  for entry in log.entries {
    seqs.push(entry.seq)
    crevs.push(entry.content_revision_after.value())
  }
  let want_seqs : Array[Int32] = []
  for i in 0..<expected_crevs.length() {
    want_seqs.push(i + 1)
  }
  assert_eq(seqs, want_seqs)
  assert_eq(crevs, expected_crevs)
  let head_id = session.state_identity()
  let (replayed, replayed_id) = @edit.WorkbookSession::replay_and_verify(
    baseline,
    baseline_id,
    log,
    expected_head_id=head_id,
  )
  assert_eq(replayed_id, head_id)
  for pair in checks {
    assert_eq(replayed.sheet_at(0).cell_value(pair.0), pair.1)
  }
  log
}

///|
fn assert_wb_replay_rejected(
  baseline : @store.WorkbookState,
  baseline_id : @transaction.StateIdentity,
  log : @transaction.DomainTxLog[@edit.WorkbookChange],
) -> Unit raise {
  let res : Result[
    (@store.WorkbookState, @transaction.StateIdentity),
    @base.CoreError,
  ] = Ok(@edit.WorkbookSession::replay_and_verify(baseline, baseline_id, log)) catch {
    err => Err(err)
  }
  assert_true(res is Err(@base.ReplayMismatch(..)))
}

///|
test "R09 WorkbookSession undo-forked tx log replay across all 7 P0-01 scenarios" {
  let a1 = r09_wb_cc(1, 1)
  let b1 = r09_wb_cc(1, 2)
  let c1 = r09_wb_cc(1, 3)
  let baseline = make_r09_workbook()

  // 1. Single undo + fork: init(0) -> A(1) -> B(2) -> undo B -> C(3) => [1, 3].
  let s1 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(911UL),
    origin_digest="r09-wb-fork-1",
    initial_state=baseline,
  )
  let s1_base = s1.state_identity()
  ignore(s1.set_cell_number("Sheet1", a1, 10.0))
  ignore(s1.set_cell_number("Sheet1", b1, 20.0))
  assert_true(s1.undo() is Some(_))
  ignore(s1.set_cell_number("Sheet1", c1, 30.0))
  let log1 = assert_wb_fork_replay(s1, baseline, s1_base, [1UL, 3UL], [
    (a1, @store.CellValue::Number(10.0)),
    (b1, @store.CellValue::Text("init")),
    (c1, @store.CellValue::Number(30.0)),
  ])

  // 2. Multi-undo + multi-fork: A(1)->B(2)->C(3)->undo C->undo B->D(4)->E(5)->undo E->F(6).
  let s2 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(912UL),
    origin_digest="r09-wb-fork-2",
    initial_state=baseline,
  )
  let s2_base = s2.state_identity()
  ignore(s2.set_cell_number("Sheet1", a1, 1.0))
  ignore(s2.set_cell_number("Sheet1", b1, 2.0))
  ignore(s2.set_cell_number("Sheet1", c1, 3.0))
  assert_true(s2.undo() is Some(_))
  assert_true(s2.undo() is Some(_))
  ignore(s2.set_cell_number("Sheet1", b1, 4.0))
  ignore(s2.set_cell_number("Sheet1", c1, 5.0))
  assert_true(s2.undo() is Some(_))
  ignore(s2.set_cell_number("Sheet1", c1, 6.0))
  ignore(
    assert_wb_fork_replay(s2, baseline, s2_base, [1UL, 4UL, 6UL], [
      (a1, @store.CellValue::Number(1.0)),
      (b1, @store.CellValue::Number(4.0)),
      (c1, @store.CellValue::Number(6.0)),
    ]),
  )

  // 3. Undo ALL the way to baseline + fork: init(0) -> A(1) -> undo A -> B(2).
  let s3 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(913UL),
    origin_digest="r09-wb-fork-3",
    initial_state=baseline,
  )
  let s3_base = s3.state_identity()
  ignore(s3.set_cell_number("Sheet1", a1, 11.0))
  assert_true(s3.undo() is Some(_))
  ignore(s3.set_cell_number("Sheet1", b1, 22.0))
  ignore(
    assert_wb_fork_replay(s3, baseline, s3_base, [2UL], [
      (a1, @store.CellValue::Number(1.0)),
      (b1, @store.CellValue::Number(22.0)),
    ]),
  )

  // 4. Atomic batch fork: A(1) -> batch[B1,B2](2) -> undo batch -> batch[C1,C2](3).
  let s4 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(914UL),
    origin_digest="r09-wb-fork-4",
    initial_state=baseline,
  )
  let s4_base = s4.state_identity()
  ignore(s4.set_cell_number("Sheet1", a1, 100.0))
  ignore(
    s4.apply_atomic_batch(sheet_name="Sheet1", [
      (b1, @edit.XlsxBatchOp::SetString("B1")),
      (c1, @edit.XlsxBatchOp::SetString("B2")),
    ]),
  )
  assert_true(s4.undo() is Some(_))
  ignore(
    s4.apply_atomic_batch(sheet_name="Sheet1", [
      (b1, @edit.XlsxBatchOp::SetString("C1")),
      (c1, @edit.XlsxBatchOp::SetString("C2")),
    ]),
  )
  ignore(
    assert_wb_fork_replay(s4, baseline, s4_base, [1UL, 3UL], [
      (a1, @store.CellValue::Number(100.0)),
      (b1, @store.CellValue::Text("C1")),
      (c1, @store.CellValue::Text("C2")),
    ]),
  )

  // 5. Undo -> Redo -> Undo -> Fork -> Replay: [1, 3].
  let s5 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(915UL),
    origin_digest="r09-wb-fork-5",
    initial_state=baseline,
  )
  let s5_base = s5.state_identity()
  ignore(s5.set_cell_number("Sheet1", a1, 5.0))
  ignore(s5.set_cell_number("Sheet1", b1, 6.0))
  assert_true(s5.undo() is Some(_))
  assert_true(s5.redo() is Some(_))
  assert_true(s5.undo() is Some(_))
  ignore(s5.set_cell_number("Sheet1", c1, 7.0))
  ignore(
    assert_wb_fork_replay(s5, baseline, s5_base, [1UL, 3UL], [
      (a1, @store.CellValue::Number(5.0)),
      (b1, @store.CellValue::Text("init")),
      (c1, @store.CellValue::Number(7.0)),
    ]),
  )

  // 6. Undo -> Redo (no fork) -> Replay: [1, 2].
  let s6 = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(916UL),
    origin_digest="r09-wb-fork-6",
    initial_state=baseline,
  )
  let s6_base = s6.state_identity()
  ignore(s6.set_cell_number("Sheet1", a1, 8.0))
  ignore(s6.set_cell_number("Sheet1", b1, 9.0))
  assert_true(s6.undo() is Some(_))
  assert_true(s6.redo() is Some(_))
  ignore(
    assert_wb_fork_replay(s6, baseline, s6_base, [1UL, 2UL], [
      (a1, @store.CellValue::Number(8.0)),
      (b1, @store.CellValue::Number(9.0)),
    ]),
  )

  // 7. Tamper controls still reject on forked logs.
  let e1 = log1.entries[1]
  let bad_logs : Array[@transaction.DomainTxLog[@edit.WorkbookChange]] = [
    // Non-monotonic content_revision_after (<= cur).
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, content_revision_after: @base.ContentRevision::new(1UL), },
      ]),
    },
    // Mutated content_revision_after with old after_id.
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, content_revision_after: @base.ContentRevision::new(4UL), },
      ]),
    },
    // Non-mutating flag forged while changing content_revision_after.
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, mutates_content: false, },
      ]),
    },
    // Dropped entry.
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([log1.entries[1]]),
    },
    // Tampered entry_digest.
    {
      baseline_id: log1.baseline_id,
      entries: ReadOnlyArray::from_array([
        log1.entries[0],
        { ..e1, entry_digest: e1.entry_digest ^ 1UL, },
      ]),
    },
  ]
  for bad_log in bad_logs {
    assert_wb_replay_rejected(baseline, s1_base, bad_log)
  }
  // Wrong baseline.
  assert_wb_replay_rejected(baseline, s2_base, log1)
}
