///|
test "R9 P1 #1 multi-cell write enforces protection on evicted locked rows" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" s=\"1\" customFormat=\"1\"><c r=\"C1\" s=\"0\"><v>9</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData><sheetProtection sheet=\"1\"/></worksheet>"
  let opc = @opc.Package::open(
    wb_reg_zip_opc(xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 61)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1:B1")),
  )
  let rev0 = s.current_revision()
  let rejected = try {
    ignore(s.replace(rev0, "xl/worksheets/sheet1.xml", "A1:B1", [["5", "6"]]))
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    err => raise err
  }
  assert_true(rejected)
  assert_eq(s.current_revision(), rev0)
}

///|
test "R9 P1 #2 cross-sheet undo restores sparse sheet while non-sparse sheet is selected" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(s1, sheet2_xml=Some(s2)), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 61)
  s.load_deferred_sheet(1)
  s.selection = ("xl/worksheets/sheet2.xml", Range::parse("A1"))
  s.focus = Address::parse("A1")
  assert_true(s.is_sparse_sheet("xl/worksheets/sheet1.xml"))
  assert_true(!s.is_sparse_sheet("xl/worksheets/sheet2.xml"))
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["99"]]),
  )
  let rev_after_edit = s.current_revision()
  ignore(s.undo(rev_after_edit))
  assert_eq(s.current_revision(), rev_after_edit + 1)
  let (undone, _, _) = s.read_sparse_rect(0, Range::parse("A1"))
  assert_true(undone.get((1, 1)).map(c => c.value) == Some(Number(1.0)))
  assert_eq(s.selection.0, "xl/worksheets/sheet2.xml")
  ignore(s.undo(s.current_revision(), redo=true))
  let (redone, _, _) = s.read_sparse_rect(0, Range::parse("A1"))
  assert_true(redone.get((1, 1)).map(c => c.value) == Some(Number(99.0)))
}

///|
test "R9 P1 #3 materialized undo deletes newly added cell and keeps 4096 selection legal" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=4096 {
    sb.write_string("<row r=\"")
    sb.write_string(r.to_string())
    sb.write_string("\"><c r=\"A")
    sb.write_string(r.to_string())
    sb.write_string("\"><v>1</v></c></row>")
  }
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(wb_reg_zip_opc(sb.to_string()), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 4096)
  s.selection = ("xl/worksheets/sheet1.xml", Range::parse("A1:A4097"))
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A4097", [["5"]]),
  )
  s.finish_row_blocks()
  assert_true(!s.is_sparse_sheet("xl/worksheets/sheet1.xml"))
  assert_eq(s.sheets[0].cells.length(), 4097)
  let rev_before = s.current_revision()
  let undone = s.undo(rev_before)
  assert_eq(s.current_revision(), rev_before + 1)
  assert_eq(s.sheets[0].cells.length(), 4096)
  assert_true(s.sheets[0].cells.get("A4097") is None)
  guard undone is Object(uo) && uo.get("statistics") is Some(Object(ust)) else {
    fail("expected undo statistics")
  }
  assert_eq(ust.get("count"), Some(Json::number(4096.0)))
  ignore(s.undo(s.current_revision(), redo=true))
  assert_eq(s.sheets[0].cells.length(), 4097)
  assert_true(
    s.sheets[0].cells.get("A4097").map(c => c.value) == Some(Number(5.0)),
  )
}

///|
test "R9 P1 #4 foreign row tag ending at chunk boundary preserves subsequent row aggregate" {
  let budget = @archive.Budget::default()
  let row1_head = "<row r=\"1\"><c r=\"A1\"><v>1</v></c><!--"
  let row1_tail = "--></row>"
  let foreign = "<u:row r=\"2\"><c r=\"A2\"><v>999</v></c></u:row>"
  // Align the closing '>' of <u:row r="2"> precisely with the 262144-byte (256 KiB) stored pull boundary.
  let pad_len = 262144 -
    row1_head.length() -
    row1_tail.length() -
    "<u:row r=\"2\">".length()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:u=\"urn:foreign\"><sheetData>" +
    row1_head +
    "p".repeat(pad_len) +
    row1_tail +
    foreign +
    "<row r=\"2\"><c r=\"A2\"><v>2</v></c></row><row r=\"3\"><c r=\"B3\"><f>SUM(A1:A2)</f><v>3</v></c></row>" +
    wb_reg3_padded_tail(4, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg3_stored_zip(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 63)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1:A2")),
  )
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["4"]]),
  )
  let (cells, _, _) = s.read_sparse_rect(0, Range::parse("B3"))
  assert_true(cells.get((3, 2)).map(c => c.value) == Some(Number(6.0)))
}

///|
test "R9 P1 #5 frozen row heights cache survives phase-2 retries" {
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"2\" topLeftCell=\"A3\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><sheetData><row r=\"1\" hidden=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\" ht=\"40\" customHeight=\"1\"><c r=\"A2\"><v>2</v></c></row>" +
    wb_reg3_padded_tail(3, 100) +
    "</sheetData></worksheet>"
  let zip = wb_reg3_stored_zip(xml)
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => fail("font load failed")
  }
  ignore(probe.add_font(font_bytes, "latin"))
  // Custom range fetcher verifies phase-2 retries reuse frozen_heights_cache without clearing rect_scan.
  let cache : Map[(Int64, Int32), Bytes] = Map([])
  let mut phase2_retries = 0
  let mut saw_frozen_cache_before_finish = false
  let reader = (offset : Int64, length : Int32) => {
    let key = (offset, length)
    if cache.get(key) is Some(bytes) {
      return bytes[:]
    }
    @failure.reject(
      "source-range-required",
      "range required",
      part="\{offset}:\{length}",
    )
  }
  let budget = @archive.Budget::default()
  let mut session_opt : Session? = None
  for _ in 0..<256 {
    if session_opt is None {
      try {
        let opc = @opc.Package::open_reader(
          zip.length().to_int64(),
          reader,
          budget,
        )
        session_opt = Some(Session::open_indexed(opc, budget))
      } catch {
        @failure.Failure(code="source-range-required", part~, ..) => {
          let sp = part.split(":").map(v => v.to_owned()).collect()
          let off = @string.parse_int64(sp[0]) catch { _ => 0L }
          let len = @string.parse_int(sp[1]) catch { _ => 0 }
          cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
        }
        err => raise err
      }
    } else {
      break
    }
  }
  let s = session_opt.unwrap()
  defer s.close()
  for _ in 0..<256 {
    try {
      s.pump_rows(Some(68))
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  // Drop cached ranges so viewport phase 1 and phase 2 must fetch separately.
  cache.clear()
  let mut completed = false
  for _ in 0..<256 {
    try {
      ignore(
        s.viewport(
          "xl/worksheets/sheet1.xml",
          0.0,
          1200.0,
          400.0,
          160.0,
          probe,
          Map([("Calibri", "latin")]),
        ),
      )
      completed = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if s.row_blocks.unwrap().frozen_heights_cache is Some(_) {
          saw_frozen_cache_before_finish = true
          phase2_retries += 1
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  assert_true(completed)
  assert_true(saw_frozen_cache_before_finish && phase2_retries >= 1)
  assert_true(s.row_blocks.unwrap().frozen_heights_cache is Some(_))
  let dims = s.grid.unwrap().dimensions
  assert_eq(dims.rows.size(1), 0.0)
  assert_eq(dims.rows.size(2), 40.0)
}

///|
test "R9 P2 #6 writing blank cell on evicted hidden row keeps row hidden in stats" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" hidden=\"1\"><c r=\"B1\"><v>5</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 61)
  let res = s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
    ["7"],
  ])
  guard res is Object(ro) && ro.get("statistics") is Some(Object(rst)) else {
    fail("expected replace stats")
  }
  assert_eq(rst.get("count"), Some(Json::number(0.0)))
  let q = s.query(sheet=Some("xl/worksheets/sheet1.xml"), range=Some("A1:B1"))
  guard q is Object(qo) && qo.get("statistics") is Some(Object(qst)) else {
    fail("expected query stats")
  }
  assert_eq(qst.get("count"), Some(Json::number(0.0)))
  s.prior_areas = [Range::parse("A1")]
  s.selection = ("xl/worksheets/sheet1.xml", Range::parse("B61"))
  let ma = s.query()
  guard ma is Object(mao) && mao.get("statistics") is Some(Object(mast)) else {
    fail("expected multi-area stats")
  }
  assert_eq(mast.get("count"), Some(Json::number(1.0)))
  let r_u = s.undo(s.current_revision())
  guard r_u is Object(ruo) && ruo.get("statistics") is Some(Object(rust)) else {
    fail("expected undo stats")
  }
  assert_eq(rust.get("count"), Some(Json::number(0.0)))
  let r_r = s.undo(s.current_revision(), redo=true)
  guard r_r is Object(rro) && rro.get("statistics") is Some(Object(rrst)) else {
    fail("expected redo stats")
  }
  assert_eq(rrst.get("count"), Some(Json::number(0.0)))
}

///|
test "R9 P2 #7 scrolling to new sparse window invalidates cached grid dimensions" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    wb_reg3_padded_tail(1, 60) +
    "<row r=\"61\" ht=\"45\" customHeight=\"1\"><c r=\"A61\"><v>61</v></c></row><row r=\"62\" hidden=\"1\"><c r=\"A62\"><v>62</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => fail("font load failed")
  }
  ignore(probe.add_font(font_bytes, "latin"))
  wb_p25_pump_to(s, 1)
  ignore(
    s.viewport(
      "xl/worksheets/sheet1.xml",
      0.0,
      0.0,
      400.0,
      160.0,
      probe,
      Map([("Calibri", "latin")]),
    ),
  )
  assert_eq(s.grid.unwrap().dimensions.rows.size(61), 14.25)
  wb_p25_pump_to(s, 62)
  ignore(
    s.viewport(
      "xl/worksheets/sheet1.xml",
      0.0,
      1200.0,
      400.0,
      160.0,
      probe,
      Map([("Calibri", "latin")]),
    ),
  )
  let dims2 = s.grid.unwrap().dimensions
  assert_eq(dims2.rows.size(61), 45.0)
  assert_eq(dims2.rows.size(62), 0.0)
}

///|
test "R9 P2 #8 aggregate cache tracks prerequisite work without double billing" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=200 {
    let (before_b, after_b) = if r == 1 {
      ("<c r=\"A1\"><v>1</v></c>", "")
    } else if r == 2 {
      ("<c r=\"A2\"><f>SUM(B1:B200)</f><v>200</v></c>", "")
    } else if r == 3 {
      ("", "<c r=\"C3\"><f>SUM(A1:A5)</f><v>201</v></c>")
    } else {
      ("", "")
    }
    sb.write_string(
      "<row r=\"\{r}\">\{before_b}<c r=\"B\{r}\"><v>1</v></c>\{after_b}</row>",
    )
  }
  sb.write_string(wb_reg3_padded_tail(201, 60))
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(wb_reg_zip_opc(sb.to_string()), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 260)
  let audit = s.ensure_sparse_audit(0)
  let eval_s = s.replace(
    s.current_revision(),
    "xl/worksheets/sheet1.xml",
    "A1",
    [["2"]],
  )
  ignore(eval_s)
  let (after_c3, _, _) = s.read_sparse_rect(0, Range::parse("C3"))
  assert_true(after_c3.get((3, 3)).map(c => c.value) == Some(Number(202.0)))
  // Direct sparse_eval_range_agg verifies agg_cache records transitive prereqs and deduplicates billing.
  let a2_key = (0, Address::parse("A2"))
  let c3_key = (0, Address::parse("C3"))
  let w1 = s.formula_work()
  let acc1 = SparseAggAcc::new("SUM")
  fn eval_a2(k : (Int32, Address)) -> Value? raise @failure.Failure {
    if k == a2_key {
      let inner = SparseAggAcc::new("SUM")
      s.sparse_eval_range_agg(
        audit,
        a2_key,
        0,
        0,
        Range::parse("B1:B200"),
        inner,
        Map([]),
        w1,
        _ => None,
      )
      Some(inner.finish())
    } else {
      None
    }
  }
  s.sparse_eval_range_agg(
    audit,
    c3_key,
    0,
    0,
    Range::parse("A1:A5"),
    acc1,
    Map([]),
    w1,
    eval_a2,
  )
  let blocks = s.row_blocks.unwrap()
  let key : SparseAggCacheKey = {
    caller_sheet: 0,
    caller_row: 3,
    caller_col: 3,
    call_id: 0,
    arg_index: 0,
    target_sheet: 0,
    top: 1,
    left: 1,
    bottom: 5,
    right: 1,
    func: "SUM",
  }
  guard blocks.agg_cache.get(key) is Some((_, own_work, prereqs)) else {
    fail("expected agg_cache entry")
  }
  assert_true(prereqs.length() == 1 && prereqs[0].0 == a2_key)
  let pwork = prereqs[0].2
  assert_true(pwork > 100)
  // Retry with unbilled prereq charges own_work + pwork.
  let w2 = s.formula_work()
  let before2 = w2.remaining
  let billed : Set[(Int32, Address)] = Set([])
  s.sparse_eval_range_agg(
    audit,
    c3_key,
    0,
    0,
    Range::parse("A1:A5"),
    SparseAggAcc::new("SUM"),
    Map([]),
    w2,
    _ => None,
    restore_prereq=(pk, _, pw) => {
      if !billed.contains(pk) {
        w2.spend(amount=pw)
        billed.insert(pk)
      }
    },
  )
  assert_eq(before2 - w2.remaining, own_work + pwork)
  // Retry when prereq is already memoized charges only own_work (no double billing).
  let w3 = s.formula_work()
  let before3 = w3.remaining
  s.sparse_eval_range_agg(
    audit,
    c3_key,
    0,
    0,
    Range::parse("A1:A5"),
    SparseAggAcc::new("SUM"),
    Map([]),
    w3,
    _ => None,
    restore_prereq=(pk, _, pw) => {
      if !billed.contains(pk) {
        w3.spend(amount=pw)
        billed.insert(pk)
      }
    },
  )
  assert_eq(before3 - w3.remaining, own_work)
}

///|
test "R9 P2 #9 point dependency read bills decompressed bytes across real range retries" {
  let pad = "q".repeat(180_000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"C1\"><v>5</v></c><!--\{pad}--></row><row r=\"2\"><c r=\"C2\"><v>6</v></c><!--\{pad}--></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let zip = wb_reg3_stored_zip(xml)
  let cache : Map[(Int64, Int32), Bytes] = Map([])
  let mut rect_retries = 0
  let reader = (offset : Int64, length : Int32) => {
    let key = (offset, length)
    if cache.get(key) is Some(bytes) {
      return bytes[:]
    }
    @failure.reject(
      "source-range-required",
      "range required",
      part="\{offset}:\{length}",
    )
  }
  let budget = @archive.Budget::default()
  let mut session_opt : Session? = None
  for _ in 0..<256 {
    if session_opt is None {
      try {
        let opc = @opc.Package::open_reader(
          zip.length().to_int64(),
          reader,
          budget,
        )
        session_opt = Some(Session::open_indexed(opc, budget))
      } catch {
        @failure.Failure(code="source-range-required", part~, ..) => {
          let sp = part.split(":").map(v => v.to_owned()).collect()
          let off = @string.parse_int64(sp[0]) catch { _ => 0L }
          let len = @string.parse_int(sp[1]) catch { _ => 0 }
          cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
        }
        err => raise err
      }
    } else {
      break
    }
  }
  let s = session_opt.unwrap()
  defer s.close()
  for _ in 0..<256 {
    try {
      s.pump_rows(Some(62))
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  cache.clear()
  let mut completed = false
  for _ in 0..<256 {
    let work = s.formula_work()
    let before = work.remaining
    try {
      let raw = s.read_sparse_rect_raw(
        0,
        Range::parse("A1:C2"),
        max_cells=4,
        wanted_coords=Some(Set([(1, 3), (2, 3)])),
        work=Some(work),
        cache_tag=4,
      )
      assert_true(raw.cells.get((1, 3)).map(c => c.value) == Some(Number(5.0)))
      assert_true(raw.cells.get((2, 3)).map(c => c.value) == Some(Number(6.0)))
      // > 360 KiB across 2 stored chunks must trigger >= 1 range retry and bill far more than 2 cells.
      assert_true(rect_retries >= 1)
      assert_true(raw.work_units > 80)
      assert_eq(before - work.remaining, raw.work_units)
      completed = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if s.row_blocks.unwrap().rect_scan is Some(st) &&
          st.result.work_units > 0 {
          rect_retries += 1
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  assert_true(completed)
}

///|
test "R9 P2 #10 prefix scanner ignores foreign dimension and sheetData inside extLst" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:u=\"urn:foreign\"><extLst><u:dimension ref=\"Z99\"/><u:sheetData/></extLst><dimension ref=\"A1:A2\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 2)
  let (cells, _, _) = s.read_sparse_rect(0, Range::parse("A1:A2"))
  assert_true(cells.get((1, 1)).map(c => c.value) == Some(Number(1.0)))
  assert_true(cells.get((2, 1)).map(c => c.value) == Some(Number(2.0)))
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["5"]]),
  )
  let merged = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(
        opc,
        "xl/worksheets/sheet1.xml",
        [
          {
            row: 1,
            column: 1,
            address: "A1",
            kind: ReplaceValue(Number(5.0), None),
          },
        ],
        dimension_bounds=Some(Range::parse("A1:A2")),
      ),
    )[:],
  )
  assert_true(merged.contains("<u:dimension ref=\"Z99\"/><u:sheetData/>"))
  assert_true(merged.contains("<row r=\"1\"><c r=\"A1\"><v>5</v></c></row>"))
  let saved = s.save()
  let opc_re = @opc.Package::open(saved, budget)
  let s_re = Session::open_indexed(opc_re, budget)
  defer s_re.close()
  wb_p25_pump_to(s_re, 2)
  let (re_cells, _, _) = s_re.read_sparse_rect(0, Range::parse("A1:A2"))
  assert_true(re_cells.get((1, 1)).map(c => c.value) == Some(Number(5.0)))
  assert_true(re_cells.get((2, 1)).map(c => c.value) == Some(Number(2.0)))
}
