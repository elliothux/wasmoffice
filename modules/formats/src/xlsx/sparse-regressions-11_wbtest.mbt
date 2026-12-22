///|
fn wb_reg11_drain_ranges(
  zip : Bytes,
  cache : Map[(Int64, Int32), Bytes],
  action : () -> Unit raise @failure.Failure,
) -> Int32 raise @failure.Failure {
  let mut retries = 0
  for _ in 0..<256 {
    try {
      action()
      return retries
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        retries += 1
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  @failure.reject(
    "limit-exceeded", "range retries exhausted without completion",
  )
}

///|
fn wb_reg11_open_ranged(
  zip : Bytes,
  budget : @archive.Budget,
) -> (Session, Map[(Int64, Int32), Bytes]) raise @failure.Failure {
  let cache : Map[(Int64, Int32), Bytes] = Map([])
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
  let mut session_opt : Session? = None
  ignore(
    wb_reg11_drain_ranges(zip, cache, () => {
      let opc = @opc.Package::open_reader(
        zip.length().to_int64(),
        reader,
        budget,
      )
      session_opt = Some(Session::open_indexed(opc, budget))
    }),
  )
  (session_opt.unwrap(), cache)
}

///|
test "R11 P1 #1 materialized undo and redo preserve same-row and cross-sheet formula caches" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>B1*10</f><v>10</v></c><c r=\"B1\"><v>1</v></c></row></sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Sheet1!B1*10</f></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(s1, sheet2_xml=Some(s2)), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 1)
  s.load_deferred_sheet(1)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "B1", [["100"]]),
  )
  s.finish_row_blocks()
  assert_true(
    s.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(1000.0)),
  )
  assert_true(
    s.sheets[1].cells.get("A1").map(c => c.value) == Some(Number(1000.0)),
  )
  for _ in 0..<2 {
    ignore(s.undo(s.current_revision()))
    assert_true(
      s.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(10.0)),
    )
    assert_true(
      s.sheets[0].cells.get("B1").map(c => c.value) == Some(Number(1.0)),
    )
    assert_true(s.sheets[1].cells.get("A1").map(c => c.value) == Some(Blank))
    assert_true(
      s.calculation.unwrap().values.get((1, Address::parse("A1"))) ==
      Some(Number(10.0)),
    )
    assert_true(!s.sheets[1].document.source().contains("<v>1000</v>"))
    ignore(s.undo(s.current_revision(), redo=true))
    assert_true(
      s.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(1000.0)),
    )
    assert_true(
      s.sheets[0].cells.get("B1").map(c => c.value) == Some(Number(100.0)),
    )
    assert_true(
      s.sheets[1].cells.get("A1").map(c => c.value) == Some(Number(1000.0)),
    )
    assert_true(s.sheets[1].document.source().contains("<v>1000</v>"))
  }
}

///|
test "R11 P1 #2 oversized agg_cache falls back cleanly without livelocking" {
  let budget = @archive.Budget::default()
  let long_text = "T".repeat(32767)
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  sb.write_string(
    "<row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\" t=\"str\"><f>X1</f><v>\{long_text}</v></c><c r=\"C1\"><f>SUM(B1:B70)+SUM(E100:E120)+A1</f><v>22</v></c><c r=\"X1\" t=\"inlineStr\"><is><t>\{long_text}</t></is></c></row>",
  )
  for r in 2..<=70 {
    sb.write_string(
      "<row r=\"\{r}\"><c r=\"B\{r}\" t=\"str\"><f>X1</f><v>\{long_text}</v></c></row>",
    )
  }
  sb.write_string(wb_reg3_padded_tail(71, 29))
  for r in 100..<=120 {
    sb.write_string("<row r=\"\{r}\"><c r=\"E\{r}\"><v>1</v></c></row>")
  }
  sb.write_string("</sheetData></worksheet>")
  let zip = wb_reg3_stored_zip(sb.to_string())
  let (s, cache) = wb_reg11_open_ranged(zip, budget)
  defer s.close()
  ignore(wb_reg11_drain_ranges(zip, cache, () => s.pump_rows(Some(120))))
  cache.clear()
  ignore(
    wb_reg11_drain_ranges(zip, cache, () => {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["2"],
        ]),
      )
    }),
  )
  assert_true(
    s.sheets[0].cells.get("C1").map(c => c.value) == Some(Number(23.0)),
  )
  assert_true(!s.is_sparse_sheet("xl/worksheets/sheet1.xml"))
}

///|
test "R11 P1 #3 materialized history edits enforce per-entry and total history budget" {
  let budget = @archive.Budget::default()
  // (a) ~600 KiB comment stays within per-entry limit and updates entry.bytes + history_bytes.
  let comment = "c".repeat(600_000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><!--\{comment}--><v>1</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 1)
  for v in 2..<=4 {
    ignore(
      s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
        [v.to_string()],
      ]),
    )
  }
  s.finish_row_blocks()
  let before_total = s.history_bytes
  ignore(s.undo(s.current_revision()))
  let after_total = s.history_bytes
  assert_true(after_total > before_total + 500_000)
  let mut sum = 0
  for e in s.history {
    sum += e.bytes
  }
  for e in s.redo {
    sum += e.bytes
  }
  assert_eq(after_total, sum)
  assert_true(after_total <= 4194304 + ImageInputBytes)
  // (b) Single materialized patch exceeding 4 MiB across 6 rows rejects atomically without mutating state.
  let pad400k = "h".repeat(400_000)
  let sb2 = StringBuilder()
  sb2.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=6 {
    sb2.write_string(
      "<row r=\"\{r}\"><c r=\"A\{r}\"><!--\{pad400k}--><v>1</v></c></row>",
    )
  }
  sb2.write_string("</sheetData></worksheet>")
  let opc2 = @opc.Package::open(wb_reg_zip_opc(sb2.to_string()), budget)
  let s2 = Session::open_indexed(opc2, budget)
  defer s2.close()
  wb_p25_pump_to(s2, 6)
  ignore(
    s2.replace(s2.current_revision(), "xl/worksheets/sheet1.xml", "A1:A6", [
      ["2"],
      ["2"],
      ["2"],
      ["2"],
      ["2"],
      ["2"],
    ]),
  )
  s2.finish_row_blocks()
  let rev_before = s2.current_revision()
  let rejected = try {
    ignore(s2.undo(rev_before))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(rejected)
  assert_eq(s2.current_revision(), rev_before)
  assert_eq(s2.history.length(), 1)
  assert_true(s2.redo.is_empty())
  assert_true(
    s2.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(2.0)),
  )
  // (c) Verify trim_history_to_budget evicts FIFO on undo and redo while preserving active entry.
  let limit = 4194304 + ImageInputBytes
  let sample = s.history[0]
  let entry_size = 4_000_000
  let count = limit / entry_size + 2
  s.history.clear()
  s.redo.clear()
  s.history_bytes = 0
  for i in 0..<count {
    s.history.push({
      ..sample,
      bytes: entry_size,
      after_content_revision: 100 + i,
    })
    s.history_bytes += entry_size
  }
  s.redo.push({ ..sample, bytes: entry_size, after_content_revision: 999, })
  s.history_bytes += entry_size
  s.trim_history_to_budget(false)
  assert_true(s.history_bytes <= limit)
  assert_eq(s.redo.last().unwrap().after_content_revision, 999)
  assert_eq(s.history.last().unwrap().after_content_revision, 100 + count - 1)
  s.history.push({ ..sample, bytes: entry_size, after_content_revision: 888, })
  s.history_bytes += entry_size
  s.trim_history_to_budget(true)
  assert_true(s.history_bytes <= limit)
  assert_eq(s.history.last().unwrap().after_content_revision, 888)
}

///|
test "R11 P2 #4 and #8 fallback point read separates scan work and memo hit matches work" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>D100</f><v>10</v></c><c r=\"C1\"><f>SUM(B1:B2)+A1</f><v>11</v></c></row>" +
    wb_reg3_padded_tail(2, 98) +
    "<row r=\"100\"><c r=\"D100\"><v>10</v></c></row>" +
    wb_reg3_padded_tail(101, 60) +
    "</sheetData></worksheet>"
  let zip = wb_reg3_stored_zip(xml)
  let (s, cache) = wb_reg11_open_ranged(zip, budget)
  defer s.close()
  ignore(wb_reg11_drain_ranges(zip, cache, () => s.pump_rows(Some(160))))
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("D100")),
  )
  let audit = s.ensure_sparse_audit(0)
  cache.clear()
  let mut saw_tag6 = false
  let mut retries = 0
  let mut completed = false
  for _ in 0..<256 {
    try {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["2"],
        ]),
      )
      completed = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        retries += 1
        if s.row_blocks.unwrap().rect_scan is Some(st) && st.cache_tag == 6 {
          saw_tag6 = true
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
  assert_true(retries >= 1)
  assert_true(saw_tag6)
  let mut read_done = false
  for _ in 0..<256 {
    try {
      let (cells, _, _) = s.read_sparse_rect(0, Range::parse("C1"))
      assert_true(cells.get((1, 3)).map(c => c.value) == Some(Number(12.0)))
      read_done = true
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
  assert_true(read_done)
  // Verify eval_key entry spend + memo-hit spend match between cold range eval and cached agg_cache hit.
  let blocks = s.row_blocks.unwrap()
  let work_cached = s.formula_work()
  let rem_before_cached = work_cached.remaining
  let acc1 = SparseAggAcc::new("SUM")
  let eval_log1 : Array[((Int32, Address), Value, Int32)] = []
  let memo1 : Map[(Int32, Address), Value] = Map([])
  memo1[(0, Address::parse("B1"))] = Number(10.0)
  blocks.agg_cache.clear()
  s.sparse_eval_range_agg(
    audit,
    (0, Address::parse("C1")),
    0,
    0,
    Range::parse("B1:B2"),
    acc1,
    Map([]),
    work_cached,
    k => {
      work_cached.spend()
      memo1.get(k)
    },
    call_id=1,
    eval_log=Some(eval_log1),
  )
  let spent_cold = rem_before_cached - work_cached.remaining
  let work_hit = s.formula_work()
  let rem_before_hit = work_hit.remaining
  let acc2 = SparseAggAcc::new("SUM")
  s.sparse_eval_range_agg(
    audit,
    (0, Address::parse("C1")),
    0,
    0,
    Range::parse("B1:B2"),
    acc2,
    Map([]),
    work_hit,
    k => {
      work_hit.spend()
      memo1.get(k)
    },
    call_id=1,
  )
  let spent_hit = rem_before_hit - work_hit.remaining
  assert_eq(spent_cold, spent_hit)
}

///|
test "R11 P2 #5 and #6 viewport restores custom height and fetches rows revealed by hidden rows" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  sb.write_string(wb_reg3_padded_tail(1, 85))
  sb.write_string(
    "<row r=\"86\" ht=\"48\" customHeight=\"1\"><c r=\"A86\"><v>86</v></c></row>",
  )
  sb.write_string("<row r=\"87\"><c r=\"A87\"><v>87</v></c></row>")
  for r in 88..<=91 {
    sb.write_string(
      "<row r=\"\{r}\" hidden=\"1\"><c r=\"A\{r}\"><v>\{r}</v></c></row>",
    )
  }
  for r in 92..<=99 {
    if r == 96 {
      sb.write_string(
        "<row r=\"96\"><c r=\"A96\" t=\"inlineStr\"><is><t>REVEALED_96</t></is></c></row>",
      )
    } else {
      sb.write_string("<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c></row>")
    }
  }
  sb.write_string(wb_reg3_padded_tail(100, 40))
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(wb_reg_zip_opc(sb.to_string()), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 139)
  assert_true(
    !s.sparse_range_resident(
      "xl/worksheets/sheet1.xml",
      Range::parse("A86:A99"),
    ),
  )
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => fail("font load failed")
  }
  ignore(probe.add_font(font_bytes, "latin"))
  let vp = s.viewport(
    "xl/worksheets/sheet1.xml",
    0.0,
    1200.0,
    400.0,
    200.0,
    probe,
    Map([("Calibri", "latin")]),
  )
  let grid = s.grid.unwrap()
  assert_eq(grid.dimensions.rows.size(86), 48.0)
  assert_eq(grid.dimensions.rows.size(88), 0.0)
  assert_true(vp.stringify().contains("REVEALED_96"))
}

///|
test "R11 P2 #7 first-time materialized redo inserts cell before extLst" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><extLst><ext uri=\"{1111}\"/></extLst></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 1)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "B1", [["42"]]),
  )
  ignore(s.undo(s.current_revision()))
  s.finish_row_blocks()
  ignore(s.undo(s.current_revision(), redo=true))
  assert_true(
    s.sheets[0].cells.get("B1").map(c => c.value) == Some(Number(42.0)),
  )
  let src = s.sheets[0].document.source()
  let b1_pos = src.find("<c r=\"B1\"")
  let ext_pos = src.find("<extLst")
  assert_true(b1_pos is Some(_) && ext_pos is Some(_))
  assert_true(b1_pos.unwrap() < ext_pos.unwrap())
}

///|
test "R11 P2 #9 resident accounting counts existing_rows, wanted_coords, extra_meta_rows, and row_heights" {
  let res : SparseRectResult = {
    cells: Map([]),
    row_styles: Map([]),
    hidden_rows: Set([]),
    existing_rows: Set([1, 2, 3, 4]),
    row_heights: Map([]),
    work_units: 0,
  }
  assert_eq(sparse_rect_result_bytes(res), 32)
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 1)
  let blocks = s.row_blocks.unwrap()
  let base = blocks.scan_resident_bytes()
  blocks.rect_scan = Some({
    range: Range::parse("A1:B2"),
    max_cells: 4,
    cache_tag: 1,
    wanted_coords: Some(Set([(1, 1), (1, 2)])),
    collect_row_heights: false,
    collect_row_meta: true,
    extra_meta_rows: Some(Set([1, 2, 3])),
    revision: s.revision,
    window_version: blocks.window_version,
    next_idx: 0,
    active_stream: None,
    run_start_offset: 0L,
    run_end_offset: 0L,
    run_end_idx: 0,
    carry: b"",
    prev_row: 0,
    sheet_depth: 0,
    result: res,
  })
  blocks.area_cache = Some({
    revision: s.revision,
    window_version: blocks.window_version,
    apply_overlay: true,
    cache_tag: 7,
    collect_row_meta: true,
    collect_row_heights: true,
    default_row_height: 15.0,
    zero_height: false,
    extra_meta_rows: Some(Set([4, 5])),
    areas: [],
    next_area: 0,
    cells: Map([]),
    row_styles: Map([]),
    hidden_rows: Set([]),
    row_heights: Map([(1, 20.0), (2, 30.0)]),
  })
  let after = blocks.scan_resident_bytes()
  // area_cache owns extra_meta_rows (shared with rect_scan): res(32) + wanted_coords(32) + area.extra_meta_rows(16) + area.row_heights(32) = 112
  assert_eq(after - base, 112)
  blocks.area_cache = None
  // Without area_cache, rect_scan owns its extra_meta_rows (24): res(32) + wanted_coords(32) + rect.extra_meta_rows(24) = 88
  assert_eq(blocks.scan_resident_bytes() - base, 88)
}
