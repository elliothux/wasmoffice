///|
fn wb_reg12_font_probe() -> @layout.TextProbe raise {
  let probe = @layout.TextProbe::new()
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => fail("font load failed")
  }
  ignore(probe.add_font(font_bytes, "latin"))
  probe
}

///|
test "R12 P1 #1 sequential undo across different sparse transactions keeps cross-sheet patches valid" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>5*2</f></c><c r=\"B1\"><f>Sheet1!A1</f><v>1</v></c><c r=\"C1\"><f>Sheet1!A2</f></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(s1, sheet2_xml=Some(s2)), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 2)
  s.load_deferred_sheet(1)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["10"]]),
  )
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A2", [["20"]]),
  )
  s.finish_row_blocks()
  // Undo tx2 must not rewrite unrelated Sheet2!A1 missing <v> and break tx1's patch on Sheet2!B1.
  ignore(s.undo(s.current_revision()))
  assert_true(
    s.calculation.unwrap().values.get((1, Address::parse("B1"))) ==
    Some(Number(10.0)),
  )
  assert_true(
    s.calculation.unwrap().values.get((1, Address::parse("C1"))) ==
    Some(Number(2.0)),
  )
  ignore(s.undo(s.current_revision()))
  assert_true(
    s.calculation.unwrap().values.get((1, Address::parse("B1"))) ==
    Some(Number(1.0)),
  )
  ignore(s.undo(s.current_revision(), redo=true))
  ignore(s.undo(s.current_revision(), redo=true))
  assert_true(
    s.calculation.unwrap().values.get((1, Address::parse("B1"))) ==
    Some(Number(10.0)),
  )
  assert_true(
    s.calculation.unwrap().values.get((1, Address::parse("C1"))) ==
    Some(Number(20.0)),
  )
}

///|
test "R12 P1 #2 sticky materialize_fallback avoids re-entering sparse agg under range eviction" {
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
  let order : Array[(Int64, Int32)] = []
  let mut saw_fallback = false
  let mut agg_after_fallback = false
  let cache2 : Map[(Int64, Int32), Bytes] = Map([])
  let reader2 = (offset : Int64, length : Int32) => {
    let key = (offset, length)
    if cache2.get(key) is Some(bytes) {
      return bytes[:]
    }
    @failure.reject(
      "source-range-required",
      "range required",
      part="\{offset}:\{length}",
    )
  }
  let mut s2_opt : Session? = None
  for _ in 0..<256 {
    try {
      let opc = @opc.Package::open_reader(
        zip.length().to_int64(),
        reader2,
        budget,
      )
      s2_opt = Some(Session::open_indexed(opc, budget))
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache2[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  let s2 = s2_opt.unwrap()
  defer s2.close()
  ignore(wb_reg11_drain_ranges(zip, cache2, () => s2.pump_rows(Some(120))))
  cache2.clear()
  let mut done = false
  for _ in 0..<256 {
    try {
      ignore(
        s2.replace(s2.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["2"],
        ]),
      )
      done = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if s2.row_blocks is Some(b) {
          if b.materialize_fallback is Some(_) {
            saw_fallback = true
          }
          if saw_fallback && b.agg_scan is Some(_) {
            agg_after_fallback = true
          }
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        let key = (off, len)
        if !cache2.contains(key) {
          order.push(key)
          cache2[key] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
          while order.length() > 3 {
            cache2.remove(order.remove(0))
          }
        }
      }
      err => raise err
    }
  }
  assert_true(done)
  assert_true(saw_fallback)
  assert_true(!agg_after_fallback)
  assert_true(
    s2.sheets[0].cells.get("C1").map(c => c.value) == Some(Number(23.0)),
  )
}

///|
test "R12 P1 #3 and P2 #4 viewport persists multi-pass state past 8 passes across hidden rows" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  sb.write_string(wb_reg3_padded_tail(1, 85))
  for r in 86..<=215 {
    let extra_pad = if r >= 100 && r <= 135 {
      "<c r=\"B\{r}\" t=\"inlineStr\"><is><t>\{"P".repeat(22_000)}</t></is></c>"
    } else {
      ""
    }
    sb.write_string(
      "<row r=\"\{r}\" hidden=\"1\"><c r=\"A\{r}\"><v>\{r}</v></c>\{extra_pad}</row>",
    )
  }
  sb.write_string(
    "<row r=\"216\"><c r=\"A216\" t=\"inlineStr\"><is><t>AFTER_130_HIDDEN</t></is></c></row>",
  )
  for r in 217..<=235 {
    sb.write_string("<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c></row>")
  }
  sb.write_string(wb_reg3_padded_tail(236, 45))
  sb.write_string("</sheetData></worksheet>")
  let zip = wb_reg3_stored_zip(sb.to_string())
  let (s, cache) = wb_reg11_open_ranged(zip, budget)
  defer s.close()
  ignore(wb_reg11_drain_ranges(zip, cache, () => s.pump_rows(Some(280))))
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A86")),
  )
  let probe = wb_reg12_font_probe()
  defer probe.close()
  let mut vp_json : Json? = None
  let mut max_fetched_ranges = 0
  let mut completed = false
  let vp_order : Array[(Int64, Int32)] = []
  let mut evicted_once = false
  cache.clear()
  for _ in 0..<256 {
    try {
      vp_json = Some(
        s.viewport(
          "xl/worksheets/sheet1.xml",
          0.0,
          1200.0,
          400.0,
          200.0,
          probe,
          Map([("Calibri", "latin")]),
        ),
      )
      completed = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if s.row_blocks is Some(b) && b.viewport_state is Some(vs) {
          if vs.fetched_ranges.length() > max_fetched_ranges {
            max_fetched_ranges = vs.fetched_ranges.length()
          }
          if !evicted_once && !vs.fetched_ranges.is_empty() && !cache.is_empty() {
            cache.clear()
            vp_order.clear()
            evicted_once = true
          }
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        let key = (off, len)
        if !cache.contains(key) {
          vp_order.push(key)
          cache[key] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
          while vp_order.length() > 3 {
            cache.remove(vp_order.remove(0))
          }
        }
      }
      err => raise err
    }
  }
  assert_true(completed)
  assert_true(max_fetched_ranges >= 1)
  assert_true(vp_json.unwrap().stringify().contains("AFTER_130_HIDDEN"))
  assert_true(s.row_blocks.unwrap().viewport_state is None)
}

///|
test "R12 P2 #5 viewport reruns reveal after fetching custom row height" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  sb.write_string(wb_reg3_padded_tail(1, 85))
  sb.write_string(
    "<row r=\"86\" ht=\"48\" customHeight=\"1\"><c r=\"A86\"><v>86</v></c></row>",
  )
  for r in 87..<=96 {
    if r == 96 {
      sb.write_string(
        "<row r=\"96\"><c r=\"A96\" t=\"inlineStr\"><is><t>FOCUS_TARGET</t></is></c></row>",
      )
    } else {
      sb.write_string("<row r=\"\{r}\"><c r=\"A\{r}\"><v>\{r}</v></c></row>")
    }
  }
  sb.write_string(wb_reg3_padded_tail(97, 45))
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(wb_reg_zip_opc(sb.to_string()), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 141)
  s.selection = ("xl/worksheets/sheet1.xml", Range::parse("A96"))
  s.focus = Address::parse("A96")
  let probe = wb_reg12_font_probe()
  defer probe.close()
  let vp = s.viewport(
    "xl/worksheets/sheet1.xml",
    0.0,
    1200.0,
    400.0,
    200.0,
    probe,
    Map([("Calibri", "latin")]),
    reveal=true,
  )
  assert_eq(s.grid.unwrap().dimensions.rows.size(86), 48.0)
  assert_true(vp.stringify().contains("FOCUS_TARGET"))
}

///|
test "R12 P2 #6 zeroHeight sheet renders evicted explicitly visible row" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetFormatPr defaultRowHeight=\"15\" zeroHeight=\"1\"/><sheetData>",
  )
  for r in 1..<=4 {
    sb.write_string(
      "<row r=\"\{r}\" hidden=\"1\"><c r=\"A\{r}\"><v>\{r}</v></c></row>",
    )
  }
  sb.write_string(
    "<row r=\"5\" ht=\"20\" customHeight=\"1\"><c r=\"A5\" t=\"inlineStr\"><is><t>VISIBLE_5</t></is></c></row>",
  )
  for r in 6..<=65 {
    let pad = "P".repeat(22_000)
    sb.write_string(
      "<row r=\"\{r}\" hidden=\"1\"><c r=\"B\{r}\" t=\"inlineStr\"><is><t>\{pad}</t></is></c></row>",
    )
  }
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(wb_reg_zip_opc(sb.to_string()), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 65)
  assert_true(s.row_blocks.unwrap().zero_height)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A5")),
  )
  let probe = wb_reg12_font_probe()
  defer probe.close()
  let vp = s.viewport(
    "xl/worksheets/sheet1.xml",
    0.0,
    0.0,
    400.0,
    200.0,
    probe,
    Map([("Calibri", "latin")]),
  )
  assert_true(vp.stringify().contains("VISIBLE_5"))
  assert_eq(s.grid.unwrap().dimensions.rows.size(5), 20.0)
}

///|
test "R12 P2 #7 and #8 incremental patch budget rejects early and shared extra_meta_rows counts once" {
  let budget = @archive.Budget::default()
  let comment = "c".repeat(2000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><!--\{comment}--><v>1</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  s.finish_row_blocks()
  let rejected = try {
    ignore(
      s.sheets[0].prepare(
        Map([("A1", { value: Number(2.0), formula: None, keep_shared: false, })]),
        max_payload_bytes=Some(1000L),
      ),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(rejected)
  // Verify shared extra_meta_rows between area_cache and rect_scan is counted only once.
  let xml2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let zip = wb_reg3_stored_zip(xml2)
  let (s2, cache) = wb_reg11_open_ranged(zip, budget)
  defer s2.close()
  ignore(wb_reg11_drain_ranges(zip, cache, () => s2.pump_rows(Some(61))))
  cache.clear()
  let shared : Set[Int32] = Set([1, 2, 3, 4, 5])
  let mut checked_pause = false
  for _ in 0..<256 {
    try {
      ignore(
        s2.read_sparse_areas_full(
          0,
          [Range::parse("A1:B2")],
          collect_row_meta=true,
          extra_meta_rows=Some(shared),
          cache_tag=9,
        ),
      )
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        let b = s2.row_blocks.unwrap()
        if b.area_cache is Some(ac) && b.rect_scan is Some(rect) {
          let actual = b.scan_resident_bytes()
          let saved_ac = ac.extra_meta_rows
          // Compare against setting area_cache.extra_meta_rows to None (rect_scan then counts once) — must equal actual.
          let without_rect_dup = {
            let mut expected = b.blocks.length() * 40 +
              b.scan_state.formula_bytes +
              b.meta_doc_bytes +
              (if b.prefix_parts.is_empty() {
                b.prefix.length()
              } else {
                b.prefix_len
              }) +
              (if b.suffix_parts.is_empty() {
                b.suffix.length()
              } else {
                b.suffix_len
              }) +
              b.carry.length() +
              b.visible_row_spans.length() * 24 +
              rect.carry.length() +
              sparse_rect_result_bytes(rect.result) +
              rect.wanted_coords.map(ss => ss.length() * 16).unwrap_or(0) +
              sparse_cell_map_bytes(ac.cells) +
              ac.row_styles.length() * 16 +
              ac.hidden_rows.length() * 8 +
              ac.extra_meta_rows.map(ss => ss.length() * 8).unwrap_or(0) +
              ac.row_heights.length() * 16
            if b.revisit is Some(rev) {
              expected += rev.buf.length()
            }
            if b.baseline_cache is Some((_, _, _, cached)) {
              expected += sparse_rect_result_bytes(cached)
            }
            if b.frozen_heights_cache is Some((_, _, _, heights)) {
              expected += heights.length() * 16
            }
            expected
          }
          ignore(saved_ac)
          assert_eq(actual, without_rect_dup)
          checked_pause = true
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  assert_true(checked_pause)
}

///|
test "R13 P1 plain-text paste stays sparse and updates formula undo/redo" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row>" +
    wb_reg3_padded_tail(3, 61) +
    "<row r=\"64\"><c r=\"B64\"><f>A2*3</f><v>6</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 64)
  ignore(s.select(s.current_revision(), "xl/worksheets/sheet1.xml", "A2"))
  ignore(s.paste(s.current_revision(), "7"))
  assert_true(s.is_sparse_sheet("xl/worksheets/sheet1.xml"))
  let (c1, _, _) = s.read_sparse_rect(0, Range::parse("B64"))
  assert_true(c1.get((64, 2)).map(c => c.value) == Some(Number(21.0)))
  ignore(s.undo(s.current_revision()))
  let (c2, _, _) = s.read_sparse_rect(0, Range::parse("B64"))
  assert_true(c2.get((64, 2)).map(c => c.value) == Some(Number(6.0)))
  ignore(s.undo(s.current_revision(), redo=true))
  let (c3, _, _) = s.read_sparse_rect(0, Range::parse("B64"))
  assert_true(c3.get((64, 2)).map(c => c.value) == Some(Number(21.0)))
}

///|
test "R13 P2 keyboard navigation skips non-resident hidden row" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  sb.write_string(wb_reg3_padded_tail(1, 85))
  sb.write_string("<row r=\"86\"><c r=\"A86\"><v>86</v></c></row>")
  sb.write_string("<row r=\"87\" hidden=\"1\"><c r=\"A87\"><v>87</v></c></row>")
  sb.write_string("<row r=\"88\"><c r=\"A88\"><v>88</v></c></row>")
  sb.write_string(wb_reg3_padded_tail(89, 55))
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(wb_reg_zip_opc(sb.to_string()), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 143)
  assert_true(
    !s.sparse_range_resident(
      "xl/worksheets/sheet1.xml",
      Range::parse("A86:A88"),
    ),
  )
  ignore(s.select(s.current_revision(), "xl/worksheets/sheet1.xml", "A86"))
  ignore(s.navigate(s.current_revision(), "down", false))
  assert_eq(s.focus.name(), "A88")
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A88", [["99"]]),
  )
  ignore(s.navigate(s.current_revision(), "up", false))
  assert_eq(s.focus.name(), "A86")
  let (cells, _, _) = s.read_sparse_rect(0, Range::parse("A87:A88"))
  assert_true(cells.get((87, 1)).map(c => c.value) == Some(Number(87.0)))
  assert_true(cells.get((88, 1)).map(c => c.value) == Some(Number(99.0)))
}
