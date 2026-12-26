///|
/// Feature and regression tests for P48 collaborative XLSX engine.

///|
fn expect_xlsx_err(
  f : () -> Unit raise @xlsx.XlsxCollabError,
  expected : @protocol.CollabErrorCode,
) -> Unit raise {
  let mut got : @protocol.CollabErrorCode? = None
  f() catch {
    @xlsx.XlsxCollabError(code~, ..) => got = Some(code)
  }
  assert_eq(got, Some(expected))
}

///|
fn make_base_wb(
  replica_id : String,
) -> @xlsx.XlsxCollabWorkbook raise @xlsx.XlsxCollabError {
  let wb = @xlsx.XlsxCollabWorkbook::new(replica_id, generation="gen1")
  wb.add_sheet("s1", "Sheet1", initial_rows=100, initial_cols=26)
  wb
}

///|
test "P48.1 canonical scenario: C1:C5=1..5, A inserts 2 rows before C3 with 10,20, B writes D1=SUM(C1:C5)" {
  let seed_wb = make_base_wb("seed")
  let seed_ops : Array[@xlsx.CellWriteOp] = []
  for i in 0..<5 {
    let addr = "C" + (i + 1).to_string()
    let op = seed_wb.capture_cell_write_a1(
      "s1",
      addr,
      Number((i + 1).to_double()),
    )
    let _ = seed_wb.apply_cell_write_op(op)
    seed_ops.push(op)
  }

  let rep_a = make_base_wb("rep-a")
  let rep_b = make_base_wb("rep-b")
  for op in seed_ops {
    let _ = rep_a.apply_cell_write_op(op)
    let _ = rep_b.apply_cell_write_op(op)
  }
  let old_c5 = rep_a.cell_key_from_a1("s1", "C5").unwrap()

  // Replica A inserts 2 rows before C3 (0-based rank 2) and fills 10, 20 into new C3, C4.
  let ins_a = rep_a.make_insert_run_op("s1", Row, 2, 2, author_id="alice")
  let _ = rep_a.submit_axis_op(ins_a)
  let write_10 = rep_a.capture_cell_write_a1(
    "s1",
    "C3",
    Number(10.0),
    author_id="alice",
  )
  let _ = rep_a.apply_cell_write_op(write_10)
  let write_20 = rep_a.capture_cell_write_a1(
    "s1",
    "C4",
    Number(20.0),
    author_id="alice",
  )
  let _ = rep_a.apply_cell_write_op(write_20)

  // Replica B OFFLINE (without A's insert) writes D1 = SUM(C1:C5).
  let write_sum_b = rep_b.capture_formula_write_a1(
    "s1",
    "D1",
    "=SUM(C1:C5)",
    author_id="bob",
  )
  let _ = rep_b.apply_cell_write_op(write_sum_b)

  // Merge B -> A (order 1: A then B) + duplicate resends.
  let _ = rep_a.apply_cell_write_op(write_sum_b)
  assert_eq(rep_a.apply_cell_write_op(write_sum_b), false)
  assert_eq(rep_a.submit_axis_op(ins_a), false)

  // Merge A -> B (order 2: B then A) + duplicate resends.
  let _ = rep_b.submit_axis_op(ins_a)
  let _ = rep_b.apply_cell_write_op(write_10)
  let _ = rep_b.apply_cell_write_op(write_20)
  assert_eq(rep_b.apply_cell_write_op(write_10), false)

  // Verify exact expected result on both replicas.
  assert_eq(rep_a.formula_a1("s1", "D1"), Some("=SUM(C1:C7)"))
  assert_eq(rep_b.formula_a1("s1", "D1"), Some("=SUM(C1:C7)"))
  assert_eq(rep_a.eval_a1("s1", "D1"), Num(45.0))
  assert_eq(rep_b.eval_a1("s1", "D1"), Num(45.0))
  assert_eq(rep_a.cell_key_to_a1(old_c5), Some("C7"))
  assert_eq(rep_b.cell_key_to_a1(old_c5), Some("C7"))
  assert_eq(rep_a.has_blocking_conflicts(), false)
  assert_eq(rep_a.state_digest(), rep_b.state_digest())
  assert_eq(rep_a.verify_axis_parity("s1", Row), true)
  assert_eq(rep_b.verify_axis_parity("s1", Row), true)
}

///|
test "P48.2 outer insert exclusion, endpoint delete shrink, full delete and single-point #REF!" {
  let wb = make_base_wb("rep-a")
  for i in 0..<5 {
    let op = wb.capture_cell_write_a1(
      "s1",
      "C" + (i + 1).to_string(),
      Number((i + 1).to_double()),
    )
    let _ = wb.apply_cell_write_op(op)
  }
  let sum_op = wb.capture_formula_write_a1("s1", "D10", "=SUM(C1:C5)")
  let _ = wb.apply_cell_write_op(sum_op)
  let single_op = wb.capture_formula_write_a1("s1", "E10", "=C3")
  let _ = wb.apply_cell_write_op(single_op)

  // Outer insert BEFORE C1 (rank 0) with value 999 => excluded from SUM.
  let ins_top = wb.make_insert_run_op("s1", Row, 0, 1)
  let _ = wb.submit_axis_op(ins_top)
  let fill_top = wb.capture_cell_write_a1("s1", "C1", Number(999.0))
  let _ = wb.apply_cell_write_op(fill_top)
  assert_eq(wb.formula_a1("s1", "D11"), Some("=SUM(C2:C6)"))
  assert_eq(wb.eval_a1("s1", "D11"), Num(15.0))

  // Outer insert AFTER C6 (rank 6) with value 888 => excluded from SUM.
  let ins_bot = wb.make_insert_run_op("s1", Row, 6, 1)
  let _ = wb.submit_axis_op(ins_bot)
  let fill_bot = wb.capture_cell_write_a1("s1", "C7", Number(888.0))
  let _ = wb.apply_cell_write_op(fill_bot)
  assert_eq(wb.formula_a1("s1", "D12"), Some("=SUM(C2:C6)"))
  assert_eq(wb.eval_a1("s1", "D12"), Num(15.0))

  // Delete start endpoint (rank 1 = original C1, value 1) => shrinks inward to C2:C5 (sum 14); D12->D11.
  let del_start = wb.make_delete_axis_op("s1", Row, 1, 1)
  let _ = wb.submit_axis_op(del_start)
  assert_eq(wb.formula_a1("s1", "D11"), Some("=SUM(C2:C5)"))
  assert_eq(wb.eval_a1("s1", "D11"), Num(14.0))

  // Delete end endpoint (rank 4 = original C5, value 5) => shrinks inward to C2:C4 (sum 9); D11->D10.
  let del_end = wb.make_delete_axis_op("s1", Row, 4, 1)
  let _ = wb.submit_axis_op(del_end)
  assert_eq(wb.formula_a1("s1", "D10"), Some("=SUM(C2:C4)"))
  assert_eq(wb.eval_a1("s1", "D10"), Num(9.0))

  // Delete single-point target C3 (now rank 2) => E9 becomes #REF!, SUM becomes 6.
  let del_mid = wb.make_delete_axis_op("s1", Row, 2, 1)
  let _ = wb.submit_axis_op(del_mid)
  assert_eq(wb.formula_a1("s1", "E9"), Some("=#REF!"))
  assert_eq(wb.eval_a1("s1", "E9"), Err("#REF!"))
  assert_eq(wb.eval_a1("s1", "D9"), Num(6.0))

  // Delete remaining members (ranks 1..2) => full delete => #REF!.
  let del_rest = wb.make_delete_axis_op("s1", Row, 1, 2)
  let _ = wb.submit_axis_op(del_rest)
  assert_eq(wb.formula_a1("s1", "D7"), Some("=SUM(#REF!)"))
  assert_eq(wb.eval_a1("s1", "D7"), Err("#REF!"))
  assert_eq(wb.verify_axis_parity("s1", Row), true)
}

///|
test "P48.2 copy-fill shift =$C1+C$1 and cross-sheet rename escaping" {
  let wb = @xlsx.XlsxCollabWorkbook::new("rep-a")
  wb.add_sheet("s1", "Summary", initial_rows=50, initial_cols=20)
  wb.add_sheet(
    "s2",
    "Q1 Sales",
    initial_rows=50,
    initial_cols=20,
    origin_op="op-sheet-2",
  )

  // Copy-fill =$C1+C$1 down 2 rows and right 1 col => =$C3+D$1.
  let fill_op = wb.capture_copy_fill_a1("s1", "D3", "=$C1+C$1", 2, 1)
  let _ = wb.apply_cell_write_op(fill_op)
  assert_eq(wb.formula_a1("s1", "D3"), Some("=$C3+D$1"))

  // Copy-fill shifted before column A => #REF!.
  let oob_op = wb.capture_copy_fill_a1("s1", "A1", "=B1", 0, -2)
  let _ = wb.apply_cell_write_op(oob_op)
  assert_eq(wb.formula_a1("s1", "A1"), Some("=#REF!"))

  // Cross-sheet reference with quoting and rename re-escaping.
  let xref = wb.capture_formula_write_a1("s1", "B1", "=SUM('Q1 Sales'!$C1:C$5)")
  let _ = wb.apply_cell_write_op(xref)
  assert_eq(wb.formula_a1("s1", "B1"), Some("=SUM('Q1 Sales'!$C1:C$5)"))

  // Insert 1 row before row 3 on Q1 Sales & rename to "Q2's Plan".
  let ins = wb.make_insert_run_op("s2", Row, 2, 1)
  let _ = wb.submit_axis_op(ins)
  wb.rename_sheet("s2", "Q2's Plan")
  wb.reorder_sheet("s2", 0)
  assert_eq(wb.sheet_order_ids(), ["s2", "s1"])
  assert_eq(wb.formula_a1("s1", "B1"), Some("=SUM('Q2''s Plan'!$C1:C$6)"))
}

///|
test "P48.2 MV-Register same-cell conflict, save block, equal-value merge, resolution, and style merge" {
  let rep_a = make_base_wb("rep-a")
  let rep_b = make_base_wb("rep-b")
  let rep_c = make_base_wb("rep-c")

  // Concurrent distinct writes to A1.
  let wa = rep_a.capture_cell_write_a1(
    "s1",
    "A1",
    Number(10.0),
    author_id="alice",
  )
  let wb_op = rep_b.capture_cell_write_a1(
    "s1",
    "A1",
    Number(20.0),
    author_id="bob",
  )

  // Apply A then B on rep_a, B then A on rep_b => identical display & blocking conflict!
  let _ = rep_a.apply_cell_write_op(wa)
  let _ = rep_a.apply_cell_write_op(wb_op)
  let _ = rep_b.apply_cell_write_op(wb_op)
  let _ = rep_b.apply_cell_write_op(wa)
  assert_eq(rep_a.has_blocking_conflicts(), true)
  assert_eq(rep_b.has_blocking_conflicts(), true)
  assert_eq(rep_a.eval_a1("s1", "A1"), rep_b.eval_a1("s1", "A1"))
  assert_eq(rep_a.state_digest(), rep_b.state_digest())

  // Stale resolution missing one active candidate MUST fail and keep conflict blocking.
  let cell_a1 = rep_a.cell_key_from_a1("s1", "A1").unwrap()
  expect_xlsx_err(
    () => {
      rep_a.apply_conflict_resolve_op({
        id: { replica_id: "rep-a", counter: 99UL, step: 0U, },
        lamport: 10UL,
        author_id: "alice",
        observed_candidate_ids: [wa.id.key()],
        cell: cell_a1,
        chosen_content: Number(15.0),
        batch_id: "res-stale",
      })
    },
    Conflict,
  )
  assert_eq(rep_a.has_blocking_conflicts(), true)

  // Resolution including ALL active candidates clears the conflict.
  let all_cids = rep_a.cell_candidate_ids_a1("s1", "A1")
  assert_eq(all_cids.length(), 2)
  rep_a.apply_conflict_resolve_op({
    id: { replica_id: "rep-a", counter: 100UL, step: 0U, },
    lamport: 11UL,
    author_id: "alice",
    observed_candidate_ids: all_cids,
    cell: cell_a1,
    chosen_content: Number(15.0),
    batch_id: "res-ok",
  })
  assert_eq(rep_a.has_blocking_conflicts(), false)
  assert_eq(rep_a.eval_a1("s1", "A1"), Num(15.0))

  // Concurrent EQUAL values merge without conflict while retaining both provenance IDs.
  let ea = rep_a.capture_cell_write_a1(
    "s1",
    "B1",
    Text("same"),
    author_id="alice",
  )
  let eb = rep_c.capture_cell_write_a1(
    "s1",
    "B1",
    Text("same"),
    author_id="carol",
  )
  let _ = rep_a.apply_cell_write_op(ea)
  let _ = rep_a.apply_cell_write_op(eb)
  assert_eq(rep_a.has_blocking_conflicts(), false)
  assert_eq(rep_a.cell_candidate_ids_a1("s1", "B1").length(), 2)

  // Independent cell style properties merge per-key without conflict.
  let cell_b1 = rep_a.cell_key_from_a1("s1", "B1").unwrap()
  let _ = rep_a.apply_style_write_op({
    id: { replica_id: "rep-a", counter: 201UL, step: 0U, },
    lamport: 20UL,
    author_id: "alice",
    cell: cell_b1,
    prop_key: "bold",
    value: "true",
    batch_id: "st1",
  })
  let _ = rep_a.apply_style_write_op({
    id: { replica_id: "rep-b", counter: 202UL, step: 0U, },
    lamport: 20UL,
    author_id: "bob",
    cell: cell_b1,
    prop_key: "fillColor",
    value: "#FFEEAA",
    batch_id: "st2",
  })
  assert_eq(rep_a.get_style_a1("s1", "B1", "bold"), Some("true"))
  assert_eq(rep_a.get_style_a1("s1", "B1", "fillColor"), Some("#FFEEAA"))
}

///|
test "P48.3 personal undo/redo: peer cell/formula/table refusal, delete tombstone isolation, agent batch guard" {
  let wb = make_base_wb("alice")
  // Alice inserts row before rank 2.
  let ins_op = wb.make_insert_run_op("s1", Row, 2, 1, author_id="alice")
  let _ = wb.submit_axis_op(ins_op)
  let ins_tx = ins_op.op_id().key()

  // Bob writes a cell in Alice's inserted row => undo MUST refuse!
  let bob_cell = wb.capture_cell_write_a1(
    "s1",
    "A3",
    Number(42.0),
    author_id="bob",
  )
  let _ = wb.apply_cell_write_op(bob_cell)
  let r1 = wb.undo_op("alice", ins_tx)
  assert_true(r1 is Refused(..))

  // Undo Bob's cell write => now check formula ref dependency refusal.
  let u_bob = wb.undo_op("bob", bob_cell.id.key())
  assert_true(u_bob is Applied(..))
  let carol_f = wb.capture_formula_write_a1(
    "s1",
    "D1",
    "=SUM(A1:A5)",
    author_id="carol",
  )
  let _ = wb.apply_cell_write_op(carol_f)
  let r2 = wb.undo_op("alice", ins_tx)
  assert_true(r2 is Refused(..))

  // Undo Carol's formula => now check table span dependency refusal.
  let _ = wb.undo_op("carol", carol_f.id.key())
  let r0 = wb.axis_tree("s1", Row).unwrap().rank_to_id(1).unwrap()
  let r4 = wb.axis_tree("s1", Row).unwrap().rank_to_id(4).unwrap()
  let c0 = wb.axis_tree("s1", Column).unwrap().rank_to_id(0).unwrap()
  let c2 = wb.axis_tree("s1", Column).unwrap().rank_to_id(2).unwrap()
  wb.add_table_span({
    table_id: "t1",
    sheet_id: "s1",
    author_id: "bob",
    start_row_id: r0,
    end_row_id: r4,
    start_col_id: c0,
    end_col_id: c2,
  })
  let r3 = wb.undo_op("alice", ins_tx)
  assert_true(r3 is Refused(..))

  // Independent empty row insert by Alice with no peer dep => undo & redo succeed.
  let ins2 = wb.make_insert_run_op("s1", Row, 10, 1, author_id="alice")
  let _ = wb.submit_axis_op(ins2)
  assert_true(wb.undo_op("alice", ins2.op_id().key()) is Applied(..))
  assert_true(wb.redo_op("alice", ins2.op_id().key()) is Applied(..))

  // Concurrent deletes by Alice & Bob on row 8: undoing Alice's delete keeps Bob's tombstone!
  let target_row = wb.axis_tree("s1", Row).unwrap().rank_to_id(8).unwrap()
  let del_a = wb.make_delete_axis_op("s1", Row, 8, 1, author_id="alice")
  let _ = wb.submit_axis_op(del_a)
  let del_b : @xlsx.AxisOp = Delete({
    id: { replica_id: "bob", counter: 50UL, step: 0U, },
    lamport: 99UL,
    preds: [],
    sheet: "s1",
    axis: Row,
    targets: [target_row],
    author_id: "bob",
    is_agent_batch: false,
    executor_id: None,
    approver_id: None,
    batch_id: "bob-del",
  })
  let _ = wb.submit_axis_op(del_b)
  assert_true(wb.undo_op("alice", del_a.op_id().key()) is Applied(..))
  assert_eq(wb.axis_tree("s1", Row).unwrap().id_to_rank(target_row), None)
  // Once Bob also undoes, the row reappears.
  assert_true(wb.undo_op("bob", del_b.op_id().key()) is Applied(..))
  assert_true(
    wb.axis_tree("s1", Row).unwrap().id_to_rank(target_row) is Some(_),
  )

  // Agent batch cannot be undone via plain human undo impersonating the agent.
  let agent_write = wb.capture_cell_write_a1(
    "s1",
    "E5",
    Number(77.0),
    author_id="agent-1",
    is_agent_batch=true,
    executor_id="agent-1",
    approver_id="alice",
    batch_id="agent-batch-1",
  )
  let _ = wb.apply_cell_write_op(agent_write)
  assert_true(wb.undo_op("alice", agent_write.id.key()) is Refused(..))
}

///|
test "P48.1 10K vs 1M empty axis share identical segment count, Excel grid limit & 32MiB budget guards" {
  let wb_10k = @xlsx.XlsxCollabWorkbook::new("r1")
  wb_10k.add_sheet("s1", "Sheet1", initial_rows=10_000, initial_cols=16_384)
  let wb_1m = @xlsx.XlsxCollabWorkbook::new("r1")
  wb_1m.add_sheet("s1", "Sheet1", initial_rows=1_048_576, initial_cols=16_384)

  // Empty 10K vs 1M axis MUST have identical initial segment count (1).
  assert_eq(wb_10k.axis_segment_count("s1", Row), 1)
  assert_eq(wb_1m.axis_segment_count("s1", Row), 1)
  assert_eq(wb_10k.axis_segment_count("s1", Column), 1)
  assert_eq(wb_1m.axis_segment_count("s1", Column), 1)

  // Fixed Excel grid limit guard: cell at row 1,048,576 blocks insert above it.
  let tail_op = wb_1m.capture_cell_write_a1("s1", "A1048576", Number(1.0))
  let _ = wb_1m.apply_cell_write_op(tail_op)
  let before_digest = wb_1m.state_digest()
  let push_op = wb_1m.make_insert_run_op("s1", Row, 0, 1)
  expect_xlsx_err(
    () => {
      let _ = wb_1m.submit_axis_op(push_op)
    },
    LimitExceeded,
  )
  assert_eq(wb_1m.state_digest(), before_digest)

  // Same for column limit XFD (16,384).
  let tail_col_op = wb_10k.capture_cell_write_a1("s1", "XFD1", Number(2.0))
  let _ = wb_10k.apply_cell_write_op(tail_col_op)
  let push_col_op = wb_10k.make_insert_run_op("s1", Column, 0, 1)
  expect_xlsx_err(
    () => {
      let _ = wb_10k.submit_axis_op(push_col_op)
    },
    LimitExceeded,
  )

  // 32 MiB default budget constant verified and small budget rejects before commit.
  assert_eq(@xlsx.DefaultMaxIndexBytes, 33_554_432L)
  let tiny = @xlsx.XlsxCollabWorkbook::new("tiny", max_index_bytes=1_050L)
  tiny.add_sheet("s1", "Sheet1", initial_rows=10, initial_cols=10)
  let big_text = String::make(256, 'x')
  let tiny_w = tiny.capture_cell_write_a1("s1", "A1", Text(big_text))
  expect_xlsx_err(
    () => {
      let _ = tiny.apply_cell_write_op(tiny_w)
    },
    LimitExceeded,
  )
  assert_eq(tiny.eval_a1("s1", "A1"), Empty)
}

///|
test "P48.2 dependency closure invalidation and formula edge cases" {
  let wb = make_base_wb("r1")
  let w1 = wb.capture_cell_write_a1("s1", "C1", Number(5.0))
  let w2 = wb.capture_cell_write_a1("s1", "C2", Number(7.0))
  let f1 = wb.capture_formula_write_a1("s1", "D1", "=SUM(C1:C3)+LOG10_x")
  let f1_clean = wb.capture_formula_write_a1("s1", "D1", "=SUM(C1:C3)")
  let f2 = wb.capture_formula_write_a1("s1", "E1", "=D1*2")
  let f_div = wb.capture_formula_write_a1("s1", "F1", "=10/0")
  let f_cyc1 = wb.capture_formula_write_a1("s1", "G1", "=G2+1")
  let f_cyc2 = wb.capture_formula_write_a1("s1", "G2", "=G1+1")
  let _ = wb.apply_cell_write_op(w1)
  let _ = wb.apply_cell_write_op(w2)
  let _ = wb.apply_cell_write_op(f1)
  let _ = wb.apply_cell_write_op(f1_clean)
  let _ = wb.apply_cell_write_op(f2)
  let _ = wb.apply_cell_write_op(f_div)
  let _ = wb.apply_cell_write_op(f_cyc1)
  let _ = wb.apply_cell_write_op(f_cyc2)

  assert_eq(wb.eval_a1("s1", "E1"), Num(24.0))
  assert_eq(wb.eval_a1("s1", "F1"), Err("#DIV/0!"))
  assert_eq(wb.eval_a1("s1", "G1"), Err("#CYCLE!"))

  // Invalidating C2 returns BOTH D1 (range dep) and E1 (transitive downstream dep).
  let c2 = wb.cell_key_from_a1("s1", "C2").unwrap()
  let d1 = wb.cell_key_from_a1("s1", "D1").unwrap().key()
  let e1 = wb.cell_key_from_a1("s1", "E1").unwrap().key()
  let closure = wb.invalidated_formula_closure([c2], [])
  assert_true(closure.contains(d1))
  assert_true(closure.contains(e1))
}

///|
test "make_insert_run_op rejects negative before_rank without mutating workbook" {
  let wb = make_base_wb("r1")
  let w1 = wb.capture_cell_write_a1("s1", "A1", Number(42.0))
  let _ = wb.apply_cell_write_op(w1)
  let before_digest = wb.state_digest()
  let before_len = wb.axis_tree("s1", Row).unwrap().visible_len()
  expect_xlsx_err(
    () => {
      let _ = wb.make_insert_run_op("s1", Row, -5, 2)
    },
    Unsupported,
  )
  expect_xlsx_err(
    () => {
      let _ = wb.make_insert_run_op("s1", Column, -1, 1)
    },
    Unsupported,
  )
  assert_eq(wb.axis_tree("s1", Row).unwrap().visible_len(), before_len)
  assert_eq(wb.state_digest(), before_digest)
}
