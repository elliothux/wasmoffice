///|
test "R10 P1 #1 materialized redo preserves row-scoped SML prefix on rebound row" {
  let budget = @archive.Budget::default()
  let xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData><y:row r=\"1\" xmlns:x=\"urn:foreign\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><y:c r=\"A1\"><y:v>1</y:v></y:c></y:row></x:sheetData></x:worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 1)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "B1", [["42"]]),
  )
  s.finish_row_blocks()
  ignore(s.undo(s.current_revision()))
  assert_true(s.sheets[0].cells.get("B1") is None)
  ignore(s.undo(s.current_revision(), redo=true))
  assert_true(
    s.sheets[0].cells.get("B1").map(c => c.value) == Some(Number(42.0)),
  )
  // Also cover first-time materialized redo (materialized_edits is None).
  let opc2 = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s2 = Session::open_indexed(opc2, budget)
  defer s2.close()
  wb_p25_pump_to(s2, 1)
  ignore(
    s2.replace(s2.current_revision(), "xl/worksheets/sheet1.xml", "B1", [["42"]]),
  )
  ignore(s2.undo(s2.current_revision()))
  s2.finish_row_blocks()
  assert_true(s2.sheets[0].cells.get("B1") is None)
  ignore(s2.undo(s2.current_revision(), redo=true))
  assert_true(
    s2.sheets[0].cells.get("B1").map(c => c.value) == Some(Number(42.0)),
  )
  assert_true(s2.sheets[0].document.source().contains("<y:c r=\"B1\""))
}

///|
test "R10 P1 #2 materialized redo restores exact style so subsequent XML edit redo succeeds" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" s=\"1\" customFormat=\"1\"></row></sheetData></worksheet>"
  let opc = @opc.Package::open(
    wb_reg_zip_opc(xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 1)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["5"]]),
  )
  s.finish_row_blocks()
  assert_eq(s.sheets[0].cells.get("A1").map(c => c.style), Some(1))
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [["=1+2"]]),
  )
  assert_true(
    s.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(3.0)),
  )
  ignore(s.undo(s.current_revision()))
  ignore(s.undo(s.current_revision()))
  assert_true(s.sheets[0].cells.get("A1") is None)
  ignore(s.undo(s.current_revision(), redo=true))
  assert_eq(s.sheets[0].cells.get("A1").map(c => c.style), Some(1))
  ignore(s.undo(s.current_revision(), redo=true))
  assert_true(
    s.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(3.0)),
  )
  // Also cover same-row preceding formula whose cached value length shrinks/grows on undo/redo.
  let xml_f = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>B1*10</f><v>10</v></c><c r=\"B1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc_f = @opc.Package::open(wb_reg_zip_opc(xml_f), budget)
  let sf = Session::open_indexed(opc_f, budget)
  defer sf.close()
  wb_p25_pump_to(sf, 1)
  ignore(
    sf.replace(sf.current_revision(), "xl/worksheets/sheet1.xml", "B1", [
      ["100"],
    ]),
  )
  sf.finish_row_blocks()
  assert_true(
    sf.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(1000.0)),
  )
  ignore(sf.undo(sf.current_revision()))
  assert_true(
    sf.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(10.0)),
  )
  ignore(sf.undo(sf.current_revision(), redo=true))
  assert_true(
    sf.sheets[0].cells.get("A1").map(c => c.value) == Some(Number(1000.0)),
  )
  assert_true(
    sf.sheets[0].cells.get("B1").map(c => c.value) == Some(Number(100.0)),
  )
}

///|
test "R10 P1 #3 range aggregate advances carry_at across huge inter-row whitespace" {
  let budget = @archive.Budget::default()
  let gap = " ".repeat(600_000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>3</v></c></row>\{gap}<row r=\"2\"><c r=\"A2\"><v>7</v></c></row><row r=\"3\"><c r=\"B3\"><f>SUM(A1:A2)</f><v>10</v></c></row>" +
    wb_reg3_padded_tail(4, 60) +
    "</sheetData></worksheet>"
  let zip = wb_reg3_stored_zip(xml)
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
  let mut s_opt : Session? = None
  let mut opened = false
  for _ in 0..<256 {
    try {
      let opc = @opc.Package::open_reader(
        zip.length().to_int64(),
        reader,
        budget,
      )
      s_opt = Some(Session::open_indexed(opc, budget))
      opened = true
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
  assert_true(opened)
  let s = s_opt.unwrap()
  defer s.close()
  let mut pumped = false
  for _ in 0..<256 {
    try {
      s.pump_rows(Some(63))
      pumped = true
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
  assert_true(pumped)
  cache.clear()
  @archive.start_reader_metrics()
  let mut max_carry = 0
  let mut replaced = false
  for _ in 0..<256 {
    try {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["5"],
        ]),
      )
      replaced = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if s.row_blocks.unwrap().agg_scan is Some(st) {
          if st.carry.length() > max_carry {
            max_carry = st.carry.length()
          }
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  assert_true(replaced)
  let mut read_done = false
  for _ in 0..<256 {
    try {
      let (cells, _, _) = s.read_sparse_rect(0, Range::parse("B3"))
      assert_true(cells.get((3, 2)).map(c => c.value) == Some(Number(12.0)))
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
  assert_true(max_carry < 300_000)
  assert_true(@archive.reader_metrics().resident_bytes < 1_500_000)
}

///|
test "R10 P2 #4 materialized undo removes newly created row and restores dimension" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A2\"/><sheetFormatPr defaultRowHeight=\"15\" zeroHeight=\"1\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml), budget)
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 2)
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A5", [["9"]]),
  )
  s.finish_row_blocks()
  assert_true(s.sheets[0].rows.contains(5))
  ignore(s.undo(s.current_revision()))
  assert_true(!s.sheets[0].rows.contains(5))
  assert_eq(s.sheets[0].dimensions.rows.size(5), 0.0)
  let props = Tree::worksheet_properties(s.sheets[0].document)
  let dim_ref = props
    .one(props.sheet_root().id, "dimension")
    .bind(n => n.attribute("ref"))
  assert_eq(dim_ref, Some("A1:A2"))
}

///|
test "R10 P2 #5 and #6 transitive aggregate prereqs deduplicate work and count resident bytes" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  let pad_e = "P".repeat(22_000)
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=200 {
    let before_e = if r == 1 {
      "<c r=\"A1\"><v>1</v></c><c r=\"B1\"><f>D1</f><v>200</v></c><c r=\"C1\"><f>SUM(B1:B2)+D1+A1</f><v>401</v></c><c r=\"D1\"><f>SUM(E1:E200)</f><v>200</v></c>"
    } else {
      ""
    }
    let pad_cell = if r >= 90 && r <= 105 {
      "<c r=\"F\{r}\" t=\"inlineStr\"><is><t>\{pad_e}</t></is></c>"
    } else {
      ""
    }
    sb.write_string(
      "<row r=\"\{r}\">\{before_e}<c r=\"E\{r}\"><v>1</v></c>\{pad_cell}</row>",
    )
  }
  sb.write_string(wb_reg3_padded_tail(201, 60))
  sb.write_string("</sheetData></worksheet>")
  let zip = wb_reg3_stored_zip(sb.to_string())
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
  let mut s_opt : Session? = None
  let mut opened = false
  for _ in 0..<256 {
    try {
      let opc = @opc.Package::open_reader(
        zip.length().to_int64(),
        reader,
        budget,
      )
      s_opt = Some(Session::open_indexed(opc, budget))
      opened = true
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
  assert_true(opened)
  let s = s_opt.unwrap()
  defer s.close()
  let mut pumped = false
  for _ in 0..<256 {
    try {
      s.pump_rows(Some(260))
      pumped = true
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
  assert_true(pumped)
  cache.clear()
  let mut agg_retries = 0
  let mut replaced = false
  for _ in 0..<256 {
    try {
      ignore(
        s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "A1", [
          ["2"],
        ]),
      )
      replaced = true
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if s.row_blocks.unwrap().agg_scan is Some(_) {
          agg_retries += 1
        }
        let sp = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(sp[0]) catch { _ => 0L }
        let len = @string.parse_int(sp[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  assert_true(replaced)
  assert_true(agg_retries >= 1)
  let mut read_done = false
  for _ in 0..<256 {
    try {
      let (cells, _, _) = s.read_sparse_rect(0, Range::parse("C1"))
      assert_true(cells.get((1, 3)).map(c => c.value) == Some(Number(402.0)))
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
  let blocks = s.row_blocks.unwrap()
  let base_bytes = blocks.scan_resident_bytes()
  // Verify resident accounting includes prereqs text payloads.
  let agg_key : SparseAggCacheKey = {
    caller_sheet: 0,
    caller_row: 1,
    caller_col: 3,
    call_id: 1,
    arg_index: 0,
    target_sheet: 0,
    top: 1,
    left: 2,
    bottom: 2,
    right: 2,
    func: "SUM",
  }
  blocks.agg_cache[agg_key] = (
    SparseAggAcc::new("SUM"),
    10,
    [((0, Address::parse("B1")), Text("X".repeat(1000)), 5)],
  )
  let after_bytes = blocks.scan_resident_bytes()
  assert_true(after_bytes > base_bytes + 2000)
}

///|
test "R10 P2 #7 and #8 viewport preserves frozen row style and refreshes after second pump" {
  let budget = @archive.Budget::default()
  let styles = @utf8.encode(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFF0000\"/></patternFill></fill></fills><borders count=\"1\"><border/></borders><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/><xf numFmtId=\"0\" fontId=\"0\" fillId=\"2\" borderId=\"0\" applyFill=\"1\"/></cellXfs></styleSheet>",
  )
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><sheetData><row r=\"1\" s=\"1\" customFormat=\"1\"><c r=\"Z1\" s=\"0\"><v>9</v></c></row>" +
    wb_reg3_padded_tail(2, 88) +
    "<row r=\"90\" ht=\"48\" customHeight=\"1\"><c r=\"A90\"><v>90</v></c></row><row r=\"91\" hidden=\"1\"><c r=\"A91\"><v>91</v></c></row>" +
    wb_reg3_padded_tail(92, 30) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(xml, styles_xml=styles), budget)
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
  // Scroll far down so row 1 is evicted; full viewport must render frozen row 1 with red fill.
  wb_p25_pump_to(s, 120)
  assert_true(
    !s.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1:F1")),
  )
  let vp = s.viewport(
    "xl/worksheets/sheet1.xml",
    0.0,
    1200.0,
    400.0,
    200.0,
    probe,
    Map([("Calibri", "latin")]),
  )
  assert_true(vp.stringify().to_lower().contains("ff0000"))
  // Initial viewport with unpumped tall/hidden rows at rows 90-91 triggers second pump and refreshed rebuild.
  let opc2 = @opc.Package::open(wb_reg_zip_opc(xml, styles_xml=styles), budget)
  let s2 = Session::open_indexed(opc2, budget)
  defer s2.close()
  ignore(
    s2.viewport(
      "xl/worksheets/sheet1.xml",
      0.0,
      1200.0,
      400.0,
      200.0,
      probe,
      Map([("Calibri", "latin")]),
    ),
  )
  assert_true(s2.row_blocks.unwrap().max_row >= 91)
  let dims = s2.grid.unwrap().dimensions
  assert_eq(dims.rows.size(90), 48.0)
  assert_eq(dims.rows.size(91), 0.0)
}

///|
test "R10 P2 #9 large dimension rewrite streams within 256 KiB output buffer" {
  let budget = @archive.Budget::default()
  let big_attr = "d".repeat(600_000)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:A1\" ext=\"\{big_attr}\"/><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg3_stored_zip(xml), budget)
  defer opc.close()
  @archive.start_reader_metrics()
  let merged = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(
        opc,
        "xl/worksheets/sheet1.xml",
        [
          {
            row: 5,
            column: 2,
            address: "B5",
            kind: ReplaceValue(Number(9.0), None),
          },
        ],
        dimension_bounds=Some(Range::parse("A1:B5")),
      ),
    )[:],
  )
  assert_true(merged.contains("ref=\"A1:B5\""))
  assert_true(merged.contains("ext=\"\{big_attr}\""))
  assert_true(@archive.reader_metrics().peak_output_buffer_bytes <= 262144)
}

///|
test "R10 P2 #10 edited_rows filters by column bounds" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  sb.write_string(
    "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>",
  )
  for r in 1..<=20 {
    sb.write_string(
      "<row r=\"\{r}\" s=\"1\" customFormat=\"1\" hidden=\"1\"><c r=\"B\{r}\"><v>\{r}</v></c></row>",
    )
  }
  sb.write_string(wb_reg3_padded_tail(21, 60))
  sb.write_string("</sheetData></worksheet>")
  let opc = @opc.Package::open(
    wb_reg_zip_opc(sb.to_string(), styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let s = Session::open_indexed(opc, budget)
  defer s.close()
  wb_p25_pump_to(s, 80)
  // Edit column B rows 1..20 (unlocked cells? Actually locked sheet not set so allowed).
  ignore(
    s.replace(s.current_revision(), "xl/worksheets/sheet1.xml", "B1", [["99"]]),
  )
  assert_true(
    edited_rows_in_range(s.sheets[0].sparse_edits, Range::parse("A1:A20"))
    is None,
  )
  let (cells, styles, hidden) = s.read_sparse_rect(0, Range::parse("A1:A20"))
  assert_true(cells.is_empty())
  assert_true(styles.is_empty())
  assert_true(hidden.is_empty())
}
