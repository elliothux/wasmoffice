///|
/// Black-box tests for `wasmoffice/spreadsheet/edit`.

///|
fn make_two_sheet_workbook() -> @store.WorkbookState raise @base.CoreError {
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let c1 = @store.CellCoord::parse_a1("C1")
  let c2 = @store.CellCoord::parse_a1("C2")
  let c3 = @store.CellCoord::parse_a1("C3")
  let d1 = @store.CellCoord::parse_a1("D1")
  let s1 = @store.SheetState::unloaded(
      id=@base.NodeId::new(1UL),
      sheet_id=1,
      name="Sheet1",
      part_path="xl/worksheets/sheet1.xml",
    )
    .with_cell(
      @store.CellRecord::new(
        coord=a1,
        value=@store.CellValue::Text("SharedLabel"),
        style_index=Some(1),
        shared_string_index=Some(0),
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=c1,
        value=@store.CellValue::Number(10.0),
        raw_number_text=Some("10"),
        style_index=Some(2),
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=c2,
        value=@store.CellValue::Number(20.0),
        raw_number_text=Some("20"),
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=c3,
        value=@store.CellValue::Number(30.0),
        formula=Some(
          @store.FormulaCell::from_xml(
            expr="C1+C2",
            raw_f_xml="<f>C1+C2</f>",
            cached_value=@store.CellValue::Number(30.0),
          ),
        ),
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=d1,
        value=@store.CellValue::Number(5.0),
        style_index=Some(3),
      ),
      dirty=false,
    )
  let s2 = @store.SheetState::unloaded(
      id=@base.NodeId::new(2UL),
      sheet_id=2,
      name="Sheet2",
      part_path="xl/worksheets/sheet2.xml",
    )
    .with_cell(
      @store.CellRecord::new(
        coord=a1,
        value=@store.CellValue::Text("SharedLabel"),
        shared_string_index=Some(0),
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=b1,
        value=@store.CellValue::Number(5.0),
        formula=Some(
          @store.FormulaCell::from_xml(
            expr="Sheet1!D1",
            raw_f_xml="<f>Sheet1!D1</f>",
            cached_value=@store.CellValue::Number(5.0),
          ),
        ),
      ),
      dirty=false,
    )
  @store.WorkbookState::new(
    sheets=ReadOnlyArray::from_array([s1, s2]),
    shared_strings=ReadOnlyArray::from_array([
      @store.SharedStringEntry::from_xml(
        text="SharedLabel",
        raw_si_xml="<si><t>SharedLabel</t></si>",
      ),
    ]),
    has_shared_strings_part=true,
  )
}

///|
test "shared-string isolation across edit, undo, and redo" {
  let wb = make_two_sheet_workbook()
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(1UL),
    origin_digest="test-origin",
    initial_state=wb,
  )
  let init_crev = session.content_revision()
  let a1 = @store.CellCoord::parse_a1("A1")
  let after = session.set_cell_string("Sheet1", a1, "UpdatedLabel")
  assert_eq(after.shared_string_count(), 1)
  assert_eq(after.shared_string_at(0).unwrap().text, "SharedLabel")
  assert_eq(after.sheet_at(0).cell(a1).unwrap().shared_string_index, None)
  assert_eq(after.sheet_at(0).cell(a1).unwrap().style_index, Some(1))
  assert_eq(after.sheet_at(1).cell(a1).unwrap().shared_string_index, Some(0))
  assert_eq(
    after.sheet_at(1).cell_value(a1),
    @store.CellValue::Text("SharedLabel"),
  )
  assert_true(after.sheet_at(0).dirty)
  assert_false(after.sheet_at(1).dirty)
  let undone = session.undo().unwrap()
  assert_eq(session.content_revision(), init_crev)
  assert_eq(undone.shared_string_count(), 1)
  assert_eq(
    undone.sheet_at(0).cell_value(a1),
    @store.CellValue::Text("SharedLabel"),
  )
  assert_false(undone.sheet_at(0).dirty)
  let redone = session.redo().unwrap()
  assert_eq(
    redone.sheet_at(0).cell_value(a1),
    @store.CellValue::Text("UpdatedLabel"),
  )
  assert_eq(
    redone.sheet_at(1).cell_value(a1),
    @store.CellValue::Text("SharedLabel"),
  )
}

///|
test "rejects NaN, Infinity, invalid XML text, and lone surrogates atomically" {
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(2UL),
    origin_digest="test-origin",
    initial_state=make_two_sheet_workbook(),
  )
  let init_ver = session.version_id()
  let e1 = @store.CellCoord::parse_a1("E1")
  assert_true(
    (Some(session.set_cell_number("Sheet1", e1, 0.0 / 0.0)) catch { _ => None })
    is None,
  )
  assert_true(
    (Some(session.set_cell_number("Sheet1", e1, 1.0 / 0.0)) catch { _ => None })
    is None,
  )
  assert_true(
    (Some(session.set_cell_number("Sheet1", e1, -1.0 / 0.0)) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(session.set_cell_string("Sheet1", e1, "bad\u0000text")) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(session.set_cell_string("Sheet1", e1, "bad\u000btext")) catch {
      _ => None
    })
    is None,
  )
  let lone_hi = String::from_array([Int32::unsafe_to_char(0xd800)])
  assert_true(
    (Some(session.set_cell_string("Sheet1", e1, lone_hi)) catch { _ => None })
    is None,
  )
  assert_eq(session.version_id(), init_ver)
  assert_false(session.can_undo())
}

///|
test "formula guard blocks target formula, same-sheet precedent, and cross-sheet precedent" {
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(3UL),
    origin_digest="test-origin",
    initial_state=make_two_sheet_workbook(),
  )
  let init_ver = session.version_id()
  let c1 = @store.CellCoord::parse_a1("C1")
  let c3 = @store.CellCoord::parse_a1("C3")
  let d1 = @store.CellCoord::parse_a1("D1")
  let z9 = @store.CellCoord::parse_a1("Z9")
  match
    (Ok(session.set_cell_number("Sheet1", c3, 99.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected UnsupportedConstruct on formula cell")
  }
  match
    (Ok(session.set_cell_number("Sheet1", c1, 15.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected UnsupportedConstruct on same-sheet precedent")
  }
  match (Ok(session.set_cell_number("Sheet1", d1, 8.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected UnsupportedConstruct on cross-sheet precedent")
  }
  assert_eq(session.version_id(), init_ver)
  assert_false(session.can_undo())
  let ok = session.set_cell_number("Sheet1", z9, 42.0)
  assert_eq(ok.sheet_at(0).cell_value(z9), @store.CellValue::Number(42.0))
  assert_eq(ok.shared_string_count(), 1)
}

///|
test "protected sheet rejects locked cells and allows unlocked cells" {
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let s1 = @store.SheetState::unloaded(
      id=@base.NodeId::new(1UL),
      sheet_id=1,
      name="Protected",
      part_path="xl/worksheets/sheet1.xml",
    )
    .with_cell(
      @store.CellRecord::new(
        coord=a1,
        value=@store.CellValue::Number(1.0),
        locked=true,
      ),
      dirty=false,
    )
    .with_cell(
      @store.CellRecord::new(
        coord=b1,
        value=@store.CellValue::Number(2.0),
        locked=false,
      ),
      dirty=false,
    )
  let s1 = @store.SheetState::unloaded(
    id=s1.id,
    sheet_id=s1.sheet_id,
    name=s1.name,
    part_path=s1.part_path,
  ).with_loaded(s1.effective_cells(), is_protected=true)
  let wb = @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([s1]))
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(4UL),
    origin_digest="prot",
    initial_state=wb,
  )
  assert_true(
    (Some(session.set_cell_number("Protected", a1, 9.0)) catch { _ => None })
    is None,
  )
  assert_true(
    (Some(
      session.set_cell_number(
        "Protected",
        @store.CellCoord::parse_a1("C1"),
        9.0,
      ),
    ) catch {
      _ => None
    })
    is None,
  )
  assert_false(session.can_undo())
  let updated = session.set_cell_number("Protected", b1, 99.0)
  assert_eq(updated.sheet_at(0).cell_value(b1), @store.CellValue::Number(99.0))
}

///|
test "P0-01: DomainSession encodes exact numeric bits into StateIdentity and enforces UTF-16 max_bytes budget" {
  let wb = make_two_sheet_workbook()
  let a1 = @store.CellCoord::parse_a1("A1")
  let e1 = @store.CellCoord::parse_a1("E1")
  let s_a = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(10UL),
    origin_digest="same-origin",
    initial_state=wb,
  )
  let s_b = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(10UL),
    origin_digest="same-origin",
    initial_state=wb,
  )
  let init_id = s_a.state_identity()
  assert_eq(init_id, s_b.state_identity())
  assert_eq(s_a.snapshot().state_identity(), init_id)
  ignore(s_a.set_cell_number("Sheet1", e1, 77.0))
  ignore(s_b.set_cell_number("Sheet1", e1, 88.0))
  assert_true(s_a.state_identity() != s_b.state_identity())
  let id_77 = s_a.state_identity()
  ignore(s_a.undo())
  assert_eq(s_a.state_identity(), init_id)
  ignore(s_a.redo())
  assert_eq(s_a.state_identity(), id_77)

  // 80 ASCII chars = 160 UTF-16 bytes -> MUST be rejected under max_bytes = 32.
  let long_text = String::make(80, 'x')
  let ver_before = s_a.version_id()
  let id_before = s_a.state_identity()
  let sst_len_before = s_a.state().shared_string_count()
  let tiny_bytes = @base.Budget::new(
    max_ops=10,
    max_nodes=10,
    max_bytes=32,
    max_resources=10,
  )
  match
    (Ok(s_a.set_cell_string("Sheet1", a1, long_text, budget=tiny_bytes)) catch {
      e => Err(e)
    }) {
    Err(@base.BudgetExceeded(kind~, actual~, limit~)) => {
      assert_eq(kind, "bytes")
      assert_eq(actual, 160)
      assert_eq(limit, 32)
    }
    _ =>
      fail(
        "expected BudgetExceeded for 160-byte UTF-16 string under max_bytes=32",
      )
  }
  assert_eq(s_a.version_id(), ver_before)
  assert_eq(s_a.state_identity(), id_before)
  assert_eq(s_a.state().shared_string_count(), sst_len_before)
  assert_eq(
    s_a.state().sheet_at(0).cell_value(a1),
    @store.CellValue::Text("SharedLabel"),
  )

  // max_nodes = 0 rejects inserting a brand-new cell while permitting existing-cell update.
  let zero_nodes = @base.Budget::new(
    max_ops=10,
    max_nodes=0,
    max_bytes=1024,
    max_resources=10,
  )
  let f1 = @store.CellCoord::parse_a1("F1")
  match
    (Ok(s_a.set_cell_bool("Sheet1", f1, true, budget=zero_nodes)) catch {
      e => Err(e)
    }) {
    Err(@base.BudgetExceeded(kind~, ..)) => assert_eq(kind, "nodes")
    _ => fail("expected BudgetExceeded on new cell insert with max_nodes=0")
  }
  ignore(s_a.set_cell_number("Sheet1", e1, 99.0, budget=zero_nodes))
  assert_eq(
    s_a.state().sheet_at(0).cell_value(e1),
    @store.CellValue::Number(99.0),
  )
}

///|
test "P0-06, P0-04, and hydration preserve DomainSession identity and reject non-master merges / derived caches" {
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let d1 = @store.CellCoord::parse_a1("D1")
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Data",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    @immut_hashmap.HashMap::empty(),
    is_protected=false,
    merge_ranges=ReadOnlyArray::from_array([@store.MergeRange::new(b1, a1)]),
  )
  let s2_unloaded = @store.SheetState::unloaded(
    id=@base.NodeId::new(2UL),
    sheet_id=2,
    name="Other",
    part_path="xl/worksheets/sheet2.xml",
  )
  let wb = @store.WorkbookState::new(
    sheets=ReadOnlyArray::from_array([s1, s2_unloaded]),
    has_shared_strings_part=false,
  )
  let session = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(11UL),
    origin_digest="merge-and-hydrate",
    initial_state=wb,
  )
  // Non-master merged cell B1 rejected; master A1 allowed.
  match (Ok(session.set_cell_number("Data", b1, 5.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) => {
      assert_true(reason.contains("merged_cell_non_master"))
      assert_true(reason.contains("Data!B1"))
      assert_true(reason.contains("A1:B1"))
      assert_true(reason.contains("master A1"))
    }
    _ => fail("expected merged_cell_non_master UnsupportedConstruct")
  }
  assert_false(session.can_undo())
  ignore(session.set_cell_number("Data", a1, 12.0))
  assert_eq(
    session.state().sheet_at(0).cell_value(a1),
    @store.CellValue::Number(12.0),
  )

  // Hydrating sheet 2 and derived deps must NOT alter version, content_revision, state_identity, or dirty flags.
  let ver_pre = session.version_id()
  let crev_pre = session.content_revision()
  let id_pre = session.state_identity()
  let dirty_pre = session.state().sheet_at(0).dirty
  let s2_loaded = s2_unloaded.with_loaded(
    @immut_hashmap.HashMap::empty(),
    is_protected=false,
  )
  session.hydrate_loaded_sheet(1, s2_loaded)
  let deps = @store.DerivedDependencyIndex::from_array([
    @store.DerivedDependency::new(
      kind=@store.DerivedDepKind::Chart(
        part="xl/charts/chart1.xml",
        formula="Data!$D$1:$D$2",
      ),
      source_sheet="",
      refs=ReadOnlyArray::from_array([
        @store.FormulaRef::Range(
          sheet=Some("Data"),
          start=d1,
          end=@store.CellCoord::parse_a1("D2"),
        ),
      ]),
      conservative_unresolved=false,
    ),
  ])
  session.hydrate_derived_deps(deps)
  assert_eq(session.version_id(), ver_pre)
  assert_eq(session.content_revision(), crev_pre)
  assert_eq(session.state_identity(), id_pre)
  assert_eq(session.state().sheet_at(0).dirty, dirty_pre)
  assert_true(session.state().sheet_at(1).is_loaded())
  assert_false(session.state().sheet_at(1).dirty)
  // Verify derived deps also propagated to undo snapshot.
  ignore(session.undo())
  assert_true(session.state().sheet_at(1).is_loaded())
  assert_false(session.state().sheet_at(0).dirty)
  match (Ok(session.set_cell_number("Data", d1, 99.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("derived_cache_recalc_not_delivered"))
    _ =>
      fail("expected derived_cache_recalc_not_delivered UnsupportedConstruct")
  }
}

///|
test "P0-03 & P1: synthetic initial digest distinguishes cells/formulas/merges/sst and 500-edit hydration stays visible on undo" {
  let a1 = @store.CellCoord::parse_a1("A1")
  let b1 = @store.CellCoord::parse_a1("B1")
  let base_sheet = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    @immut_hashmap.HashMap::empty().insert(
      a1,
      @store.CellRecord::new(coord=a1, value=@store.CellValue::Number(1.0)),
    ),
    is_protected=false,
  )
  let diff_cell = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    @immut_hashmap.HashMap::empty().insert(
      a1,
      @store.CellRecord::new(coord=a1, value=@store.CellValue::Number(2.0)),
    ),
    is_protected=false,
  )
  let diff_formula = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    @immut_hashmap.HashMap::empty().insert(
      a1,
      @store.CellRecord::new(
        coord=a1,
        value=@store.CellValue::Number(1.0),
        formula=Some(
          @store.FormulaCell::from_xml(
            expr="B1",
            raw_f_xml="<f>B1</f>",
            cached_value=@store.CellValue::Number(1.0),
          ),
        ),
      ),
    ),
    is_protected=false,
  )
  let diff_merge = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    @immut_hashmap.HashMap::empty().insert(
      a1,
      @store.CellRecord::new(coord=a1, value=@store.CellValue::Number(1.0)),
    ),
    is_protected=false,
    merge_ranges=ReadOnlyArray::from_array([@store.MergeRange::new(a1, b1)]),
  )
  let s2_unloaded = @store.SheetState::unloaded(
    id=@base.NodeId::new(2UL),
    sheet_id=2,
    name="Sheet2",
    part_path="xl/worksheets/sheet2.xml",
  )
  let wb_base = @store.WorkbookState::new(
    sheets=ReadOnlyArray::from_array([base_sheet, s2_unloaded]),
    shared_strings=ReadOnlyArray::from_array([
      @store.SharedStringEntry::fresh("alpha"),
    ]),
    has_shared_strings_part=true,
  )
  let wb_diff_sst = @store.WorkbookState::new(
    sheets=ReadOnlyArray::from_array([base_sheet, s2_unloaded]),
    shared_strings=ReadOnlyArray::from_array([
      @store.SharedStringEntry::fresh("beta"),
    ]),
    has_shared_strings_part=true,
  )
  let doc_id = @base.DocumentId::new(21UL)
  let id_base = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="same",
    initial_state=wb_base,
  ).state_identity()
  let id_cell = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="same",
    initial_state=@store.WorkbookState::new(
      sheets=ReadOnlyArray::from_array([diff_cell, s2_unloaded]),
      shared_strings=ReadOnlyArray::from_array([
        @store.SharedStringEntry::fresh("alpha"),
      ]),
      has_shared_strings_part=true,
    ),
  ).state_identity()
  let id_formula = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="same",
    initial_state=@store.WorkbookState::new(
      sheets=ReadOnlyArray::from_array([diff_formula, s2_unloaded]),
      shared_strings=ReadOnlyArray::from_array([
        @store.SharedStringEntry::fresh("alpha"),
      ]),
      has_shared_strings_part=true,
    ),
  ).state_identity()
  let id_merge = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="same",
    initial_state=@store.WorkbookState::new(
      sheets=ReadOnlyArray::from_array([diff_merge, s2_unloaded]),
      shared_strings=ReadOnlyArray::from_array([
        @store.SharedStringEntry::fresh("alpha"),
      ]),
      has_shared_strings_part=true,
    ),
  ).state_identity()
  let id_sst = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="same",
    initial_state=wb_diff_sst,
  ).state_identity()
  assert_true(id_base != id_cell)
  assert_true(id_base != id_formula)
  assert_true(id_base != id_merge)
  assert_true(id_base != id_sst)

  // Commit 500 edits on Sheet1, hydrate Sheet2 once, then undo all 500 edits.
  let session = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="deep-history",
    initial_state=wb_base,
  )
  let sibling = @edit.WorkbookSession::new(
    doc_id~,
    origin_digest="deep-history",
    initial_state=wb_base,
  )
  for i in 1..<=500 {
    ignore(session.set_cell_number("Sheet1", a1, i.to_double()))
  }
  ignore(session.set_cell_string("Sheet1", b1, "appended"))
  assert_eq(session.state().shared_string_count(), 1)
  assert_eq(
    session.state().sheet_at(0).cell(b1).unwrap().shared_string_index,
    None,
  )
  let ver_pre = session.version_id()
  let crev_pre = session.content_revision()
  let id_pre = session.state_identity()
  let s2_loaded = s2_unloaded.with_loaded(
    @immut_hashmap.HashMap::empty().insert(
      a1,
      @store.CellRecord::new(coord=a1, value=@store.CellValue::Text("lazy-s2")),
    ),
    is_protected=false,
  )
  session.hydrate_loaded_sheet(1, s2_loaded)
  // Independent session forked from the same initial_state must stay unloaded.
  assert_false(sibling.state().sheet_at(1).is_loaded())
  assert_eq(session.version_id(), ver_pre)
  assert_eq(session.content_revision(), crev_pre)
  assert_eq(session.state_identity(), id_pre)
  assert_true(session.state().sheet_at(1).is_loaded())
  for _ in 0..<501 {
    assert_true(session.undo() is Some(_))
  }
  assert_true(session.undo() is None)
  let restored = session.state()
  assert_eq(restored.sheet_at(0).cell_value(a1), @store.CellValue::Number(1.0))
  assert_eq(restored.sheet_at(0).cell_value(b1), @store.CellValue::Empty)
  assert_eq(restored.shared_string_count(), 1)
  assert_true(restored.sheet_at(1).is_loaded())
  assert_eq(
    restored.sheet_at(1).cell_value(a1),
    @store.CellValue::Text("lazy-s2"),
  )
}

///|
test "P1-01 sparse WorkbookSession::copy_range enforces O(delta) budget, protection, and formula guards" {
  let a1 = @store.CellCoord::parse_a1("A1")
  let a2 = @store.CellCoord::parse_a1("A2")
  let a3 = @store.CellCoord::parse_a1("A3")
  let g1 = @store.CellCoord::parse_a1("G1")
  let mut cells = @immut_hashmap.HashMap::empty()
  cells = cells.insert(
    a1,
    @store.CellRecord::new(coord=a1, value=@store.CellValue::Number(1.0)),
  )
  cells = cells.insert(
    a2,
    @store.CellRecord::new(coord=a2, value=@store.CellValue::Number(2.0)),
  )
  cells = cells.insert(
    a3,
    @store.CellRecord::new(coord=a3, value=@store.CellValue::Number(3.0)),
  )
  cells = cells.insert(
    g1,
    @store.CellRecord::new(
      coord=g1,
      value=@store.CellValue::Number(0.0),
      formula=Some(
        @store.FormulaCell::from_xml(
          expr="SUM(F1:F10)",
          raw_f_xml="<f>SUM(F1:F10)</f>",
          cached_value=@store.CellValue::Number(0.0),
        ),
      ),
    ),
  )
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(cells, is_protected=false)
  let wb = @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([s1]))
  let sess = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(777UL),
    origin_digest="p1-01-sparse-copy",
    initial_state=wb,
  )
  let big_src = @store.MergeRange::new(
    @store.CellCoord::parse_a1("A1"),
    @store.CellCoord::parse_a1("A250000"),
  )
  let e1 = @store.CellCoord::parse_a1("E1")
  let f1 = @store.CellCoord::parse_a1("F1")
  // Lightweight formula guard catches newly populated F1 referenced by G1=SUM(F1:F10).
  let guarded : Result[@store.WorkbookState, @base.CoreError] = Ok(
    sess.copy_range(
      src_sheet="Sheet1",
      src_range=big_src,
      dst_sheet="Sheet1",
      dst_top_left=f1,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(guarded is Err(@base.UnsupportedConstruct(..)))
  // Budget max_nodes=2 rejects copying 3 populated cells across 250k range.
  let b2 = @base.Budget::new(
    max_ops=1,
    max_nodes=2,
    max_bytes=1024,
    max_resources=0,
  )
  let over_nodes : Result[@store.WorkbookState, @base.CoreError] = Ok(
    sess.copy_range(
      src_sheet="Sheet1",
      src_range=big_src,
      dst_sheet="Sheet1",
      dst_top_left=e1,
      budget=b2,
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(
    over_nodes is Err(@base.BudgetExceeded(kind="nodes", actual=3, limit=2)),
  )
  // Unrelated sparse copy E1:E250000 succeeds under max_nodes=3 in O(delta).
  let b3 = @base.Budget::new(
    max_ops=1,
    max_nodes=3,
    max_bytes=24,
    max_resources=0,
  )
  let next = sess.copy_range(
    src_sheet="Sheet1",
    src_range=big_src,
    dst_sheet="Sheet1",
    dst_top_left=e1,
    budget=b3,
  )
  assert_eq(next.sheet_at(0).dirty_coords.length(), 3)
  assert_eq(next.sheet_at(0).cell_value(e1), @store.CellValue::Number(1.0))
}

///|
test "P1-A: sparse SheetState::for_each_range and copy_range on large baseline visit O(delta) cells across point-probe and lazy index" {
  // Build a 10,000-cell baseline in A1:D2500 plus 1 sparse cell at E5.
  let mut cells = @immut_hashmap.HashMap::empty()
  for r in 1..<=2500 {
    for c in 1..<=4 {
      let coord = @store.CellCoord::new(row=r, col=c)
      cells = cells.insert(
        coord,
        @store.CellRecord::new(
          coord~,
          value=@store.CellValue::Number((r * 10 + c).to_double()),
        ),
      )
    }
  }
  let e5 = @store.CellCoord::parse_a1("E5")
  cells = cells.insert(
    e5,
    @store.CellRecord::new(coord=e5, value=@store.CellValue::Text("SparseHit")),
  )
  let s1 = @store.SheetState::unloaded(
    id=@base.NodeId::new(10UL),
    sheet_id=1,
    name="Sheet1",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(cells, is_protected=false)
  let wb = @store.WorkbookState::new(sheets=ReadOnlyArray::from_array([s1]))
  let sess = @edit.WorkbookSession::new(
    doc_id=@base.DocumentId::new(888UL),
    origin_digest="p1-a-large-baseline",
    initial_state=wb,
  )
  // 1. E1:N10 (area=100, >64 and <=1024) point-probes sparsely and visits only 1 populated cell.
  let small_hits : Array[(@store.CellCoord, @store.CellValue)] = []
  sess
  .state()
  .sheet_at(0)
  .for_each_range(1, 5, 10, 14, (coord, rec) => {
    small_hits.push((coord, rec.value))
  })
  assert_eq(small_hits, [(e5, @store.CellValue::Text("SparseHit"))])
  // 2. Copy E1:N10 -> P1 succeeds under strict max_nodes=1 budget and copies E5 -> P5.
  let p5 = @store.CellCoord::parse_a1("P5")
  let after_copy = sess.copy_range(
    src_sheet="Sheet1",
    src_range=@store.MergeRange::new(
      @store.CellCoord::parse_a1("E1"),
      @store.CellCoord::parse_a1("N10"),
    ),
    dst_sheet="Sheet1",
    dst_top_left=@store.CellCoord::parse_a1("P1"),
    budget=@base.Budget::new(
      max_ops=1,
      max_nodes=1,
      max_bytes=1024,
      max_resources=0,
    ),
  )
  assert_eq(
    after_copy.sheet_at(0).cell_value(p5),
    @store.CellValue::Text("SparseHit"),
  )
  // 3. Overlay edit on E5 + large-area query (>1024 cells) triggers lazy index and respects overlay without duplicates.
  let after_edit = sess.set_cell_string("Sheet1", e5, "OverlayUpdated")
  let large_hits : Array[(@store.CellCoord, @store.CellValue)] = []
  after_edit
  .sheet_at(0)
  .for_each_range(1, 5, 200, 26, (coord, rec) => {
    large_hits.push((coord, rec.value))
  })
  large_hits.sort_by((a, b) => Compare::compare(a.0, b.0))
  assert_eq(large_hits.length(), 2)
  assert_eq(large_hits[0], (e5, @store.CellValue::Text("OverlayUpdated")))
  assert_eq(large_hits[1], (p5, @store.CellValue::Text("SparseHit")))
  // 4. Row-narrow large-area query (10 rows x 200 cols = 2000 > 1024) exercises by_row lazy index.
  let row_narrow_hits : Array[@store.CellCoord] = []
  after_edit
  .sheet_at(0)
  .for_each_range(5, 5, 14, 204, (coord, _) => row_narrow_hits.push(coord))
  row_narrow_hits.sort()
  assert_eq(row_narrow_hits, [e5, p5])
}
