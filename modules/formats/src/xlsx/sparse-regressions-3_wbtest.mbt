///|
fn wb_reg3_stored_zip(sheet1_xml : String) -> Bytes {
  let types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let wb = "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  wb_p25_zip([
    ("[Content_Types].xml", @utf8.encode(types), false),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    ("xl/workbook.xml", @utf8.encode(wb), false),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1_xml), false),
    ("xl/styles.xml", empty_cell_styles(), false),
  ])
}

///|
fn wb_reg3_padded_tail(start_row : Int32, count : Int32) -> String {
  let sb = StringBuilder()
  let pad = "P".repeat(22_000)
  for i in 0..<count {
    let r = start_row + i
    sb.write_string("<row r=\"")
    sb.write_string(r.to_string())
    sb.write_string("\"><c r=\"B")
    sb.write_string(r.to_string())
    sb.write_string("\" t=\"inlineStr\"><is><t>")
    sb.write_string(pad)
    sb.write_string("</t></is></c></row>")
  }
  sb.to_string()
}

///|
fn wb_reg3_frozen_styles() -> Bytes {
  @utf8.encode(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border/></borders><cellXfs count=\"3\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/><xf numFmtId=\"14\" fontId=\"0\" fillId=\"0\" borderId=\"0\" applyNumberFormat=\"1\"/><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" applyProtection=\"1\"><protection locked=\"1\" hidden=\"1\"/></xf></cellXfs></styleSheet>",
  )
}

///|
test "P1 #2 stored 350 KiB sheet first edit installs remaining block rows" {
  let budget = @archive.Budget::default()
  let sb = StringBuilder()
  let pad = "S".repeat(7_000)
  for r in 1..<=50 {
    sb.write_string("<row r=\"")
    sb.write_string(r.to_string())
    sb.write_string("\"><c r=\"A")
    sb.write_string(r.to_string())
    sb.write_string("\"><v>")
    sb.write_string(r.to_string())
    sb.write_string("</v></c><c r=\"B")
    sb.write_string(r.to_string())
    sb.write_string("\" t=\"inlineStr\"><is><t>")
    sb.write_string(pad)
    sb.write_string("</t></is></c></row>")
  }
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    sb.to_string() +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg3_stored_zip(xml), budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(1))
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A51",
      [["99"]],
    ),
  )
  let q50 = session.query(
    sheet=Some("xl/worksheets/sheet1.xml"),
    range=Some("A50"),
  )
  let q51 = session.query(
    sheet=Some("xl/worksheets/sheet1.xml"),
    range=Some("A51"),
  )
  assert_true(q50.stringify().contains("\"value\":50"))
  assert_true(q51.stringify().contains("\"value\":99"))
}

///|
test "P1 #3 clearing last unstyled cell in window avoids post-commit range read" {
  let row1 = "<row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>" +
    "A".repeat(25_000) +
    "</t></is></c><!--" +
    "1".repeat(580_000) +
    "--></row>"
  let row2 = "<row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>" +
    "B".repeat(25_000) +
    "</t></is></c><!--" +
    "2".repeat(1_023_500) +
    "--></row>"
  let row3 = "<row r=\"3\"><c r=\"A3\"><v>1</v></c></row>"
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    row1 +
    row2 +
    row3 +
    "</sheetData></worksheet>"
  let zip = wb_reg_zip_opc(xml)
  wb_reg2_run_with_ranges(zip, [
    session => session.pump_rows(Some(3)),
    session => {
      assert_true(
        !session.sparse_range_resident(
          "xl/worksheets/sheet1.xml",
          Range::parse("A1"),
        ),
      )
      assert_eq(session.sheets[0].cells.length(), 1)
      let rev = session.current_revision()
      ignore(session.replace(rev, "xl/worksheets/sheet1.xml", "A3", [[""]]))
      assert_eq(session.current_revision(), rev + 1)
      assert_true(
        session.sheets[0].cells.get("A3").map(c => c.value) == Some(Blank),
      )
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
}

///|
test "P1 #4 entering cross-sheet formula on sparse Sheet1 loads deferred Sheet2" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>21</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(s1, sheet2_xml=Some(s2)), budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(1))
  assert_true(session.sheets[1].deferred)
  ignore(
    session.replace(
      session.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A1",
      [["=Sheet2!A1*2"]],
    ),
  )
  let q = session.query(
    sheet=Some("xl/worksheets/sheet1.xml"),
    range=Some("A1"),
  )
  assert_true(q.stringify().contains("\"value\":42"))
}

///|
test "P1 #5 aborted candidate edit does not pollute subsequent aggregate at same revision" {
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B1\"><f>SUM(Sheet1!A1:A60)</f><v>3</v></c></row></sheetData></worksheet>"
  let types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let wb = "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  let zip = wb_p25_zip([
    ("[Content_Types].xml", @utf8.encode(types), false),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    ("xl/workbook.xml", @utf8.encode(wb), false),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(s1), false),
    ("xl/worksheets/sheet2.xml", @utf8.encode(s2), false),
    ("xl/styles.xml", empty_cell_styles(), false),
  ])
  let cache : Map[(Int64, Int32), Bytes] = Map([])
  let reader = (offset : Int64, length : Int32) => {
    match cache.get((offset, length)) {
      Some(bytes) => bytes[:]
      None =>
        @failure.reject(
          "source-range-required",
          "range required",
          part="\{offset}:\{length}",
        )
    }
  }
  let budget = @archive.Budget::default()
  let session = for ;; {
    try {
      let opc = @opc.Package::open_reader(
        zip.length().to_int64(),
        reader,
        budget,
      )
      break Session::open_indexed(opc, budget)
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        let split = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(split[0]) catch { _ => 0L }
        let len = @string.parse_int(split[1]) catch { _ => 0 }
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  defer session.close()
  let supply = (op : () -> Unit raise) => {
    for ;; {
      try {
        op()
        break
      } catch {
        @failure.Failure(code="source-range-required", part~, ..) => {
          let split = part.split(":").map(v => v.to_owned()).collect()
          let off = @string.parse_int64(split[0]) catch { _ => 0L }
          let len = @string.parse_int(split[1]) catch { _ => 0 }
          cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
        }
        err => raise err
      }
    }
  }
  supply(() => session.pump_rows(Some(62)))
  let rev = session.current_revision()
  // Start candidate A2 -> 7 with empty cache on each miss so agg_scan pauses mid-flight, then abort it.
  cache.clear()
  let mut aborted = false
  for _ in 0..<64 {
    try {
      ignore(session.replace(rev, "xl/worksheets/sheet1.xml", "A2", [["7"]]))
      break
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        if session.row_blocks is Some(blocks) && blocks.agg_scan is Some(_) {
          aborted = true
          break
        }
        let split = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(split[0]) catch { _ => 0L }
        let len = @string.parse_int(split[1]) catch { _ => 0 }
        cache.clear()
        cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  assert_true(aborted)
  assert_eq(session.current_revision(), rev)
  // Now apply A2 -> 9 at the SAME revision and verify Sheet2!B1 == 10 (1 + 9, not 8).
  supply(() => {
    ignore(session.replace(rev, "xl/worksheets/sheet1.xml", "A2", [["9"]]))
  })
  assert_true(session.sheets[1].cells.get("B1").unwrap().value == Number(10.0))
}

///|
test "P1 #6 #11 #12 exact merged row budget rejects comment overflow and resumes multi-block check" {
  let budget = @archive.Budget::default()
  // P1 #11: 920 KiB XML comment + 32,000 '&' edit exceeds 1 MiB once escaped.
  let heavy_row = "<row r=\"1\"><c r=\"A1\"><v>1</v><!--" +
    "c".repeat(920_000) +
    "--></c></row>"
  let heavy_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    heavy_row +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(heavy_xml), budget)
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(1))
  let rev_before = session.current_revision()
  let amp = "&".repeat(32_000)
  let rejected = try {
    ignore(
      session.replace(
        rev_before,
        "xl/worksheets/sheet1.xml",
        "A1",
        [[amp]],
        literal=true,
      ),
    )
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(rejected)
  assert_eq(session.current_revision(), rev_before)
  // P1 #6 / #12 / R4 P2 #18: multi-block resumable exact budget validation across evicted blocks.
  let txt25 = "T".repeat(25_000)
  let blk0_row = "<row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>" +
    txt25 +
    "</t></is></c><!--" +
    "x".repeat(990_000) +
    "--></row>"
  let blk1_row = "<row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>" +
    txt25 +
    "</t></is></c><!--" +
    "y".repeat(990_000) +
    "--></row>"
  let blk2_row = "<row r=\"3\"><c r=\"A3\" t=\"inlineStr\"><is><t>" +
    txt25 +
    "</t></is></c><!--" +
    "z".repeat(990_000) +
    "--></row>"
  let multi_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    blk0_row +
    blk1_row +
    blk2_row +
    "</sheetData></worksheet>"
  let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B1\"><f>COUNTA(Sheet1!A1:A3)</f><v>3</v></c></row></sheetData></worksheet>"
  let types = "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let wb = "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  let zip = wb_p25_zip([
    ("[Content_Types].xml", @utf8.encode(types), false),
    (
      "_rels/.rels", b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"officeDocument\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
      false,
    ),
    ("xl/workbook.xml", @utf8.encode(wb), false),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels), false),
    ("xl/worksheets/sheet1.xml", @utf8.encode(multi_xml), false),
    ("xl/worksheets/sheet2.xml", @utf8.encode(s2), false),
    ("xl/styles.xml", empty_cell_styles(), false),
  ])
  let amp8 = "&".repeat(8_000)
  let mut saw_budget_scan = false
  let mut in_budget_scan = false
  let b_cache : Map[(Int64, Int32), Bytes] = Map([])
  let mut b_max_end = 0L
  let mut b_budget_max_end = 0L
  let mut b_evicting = false
  let b_reader = (offset : Int64, length : Int32) => {
    if b_cache.get((offset, length)) is Some(bytes) {
      return bytes[:]
    }
    if b_evicting &&
      in_budget_scan &&
      offset + length.to_int64() <= b_budget_max_end - 4096L {
      @failure.reject(
        "invalid-operation", "Resumable budget scan restarted an earlier evicted range",
      )
    }
    @failure.reject(
      "source-range-required",
      "range required",
      part="\{offset}:\{length}",
    )
  }
  let b_session = for ;; {
    try {
      let b_opc = @opc.Package::open_reader(
        zip.length().to_int64(),
        b_reader,
        budget,
      )
      break Session::open_indexed(b_opc, budget)
    } catch {
      @failure.Failure(code="source-range-required", part~, ..) => {
        let split = part.split(":").map(v => v.to_owned()).collect()
        let off = @string.parse_int64(split[0]) catch { _ => 0L }
        let len = @string.parse_int(split[1]) catch { _ => 0 }
        b_cache[(off, len)] = zip[off.to_int():(off + len.to_int64()).to_int()].to_owned()
      }
      err => raise err
    }
  }
  defer b_session.close()
  let b_supply = (op : () -> Unit raise) => {
    b_cache.clear()
    b_max_end = 0L
    b_budget_max_end = 0L
    in_budget_scan = false
    let mut finished = false
    for _ in 0..<512 {
      try {
        op()
        finished = true
        break
      } catch {
        @failure.Failure(code="source-range-required", part~, ..) => {
          let split = part.split(":").map(v => v.to_owned()).collect()
          let off = @string.parse_int64(split[0]) catch { _ => 0L }
          let len = @string.parse_int(split[1]) catch { _ => 0 }
          let end = off + len.to_int64()
          if b_session.row_blocks is Some(blks) && blks.budget_scan is Some(_) {
            saw_budget_scan = true
            in_budget_scan = true
            if end > b_budget_max_end {
              b_budget_max_end = end
            }
          }
          if end > b_max_end {
            b_max_end = end
          }
          b_cache.clear()
          b_cache[(off, len)] = zip[off.to_int():end.to_int()].to_owned()
        }
        err => raise err
      }
    }
    guard finished else {
      @failure.reject("limit-exceeded", "b_supply did not converge")
    }
  }
  b_evicting = true
  b_supply(() => b_session.pump_rows(Some(3)))
  b_supply(() => ignore(b_session.ensure_sparse_audit(0)))
  b_supply(() => {
    assert_true(
      !b_session.sparse_range_resident(
        "xl/worksheets/sheet1.xml",
        Range::parse("A1"),
      ),
    )
    ignore(
      b_session.replace(
        b_session.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A1:A3",
        [[amp8], [amp8], [amp8]],
        literal=true,
      ),
    )
    assert_true(
      b_session.sheets[1].cells.get("B1").unwrap().value == Number(3.0),
    )
  })
  guard saw_budget_scan else {
    fail(
      "budget_scan never paused; has_blocks=\{b_session.row_blocks is Some(_)} rev=\{b_session.current_revision()}",
    )
  }
}

///|
test "P1 #7 #8 #9 #10 FP order, ns alias, commented cell, and Unicode text decoding" {
  let budget = @archive.Budget::default()
  // P1 #7: SUM(1e16, Sheet1!A1:A2) with A1=-1e16, A2=1 => 1.0 (left-to-right order).
  let s1_fp = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>-1e16</v></c></row><row r=\"2\"><c r=\"A2\"><v>0</v></c></row>" +
    wb_reg3_padded_tail(3, 60) +
    "</sheetData></worksheet>"
  let s2_fp = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B1\"><f>SUM(1e16,Sheet1!A1:A2)</f><v>0</v></c></row></sheetData></worksheet>"
  let opc_fp = @opc.Package::open(
    wb_reg_zip_opc(s1_fp, sheet2_xml=Some(s2_fp)),
    budget,
  )
  let sess_fp = Session::open_indexed(opc_fp, budget)
  defer sess_fp.close()
  sess_fp.pump_rows(Some(62))
  ignore(
    sess_fp.replace(
      sess_fp.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A2",
      [["1"]],
    ),
  )
  assert_true(sess_fp.sheets[1].cells.get("B1").unwrap().value == Number(1.0))
  // P1 #8: namespace aliases <x:c><y:f> detect formula and update cache.
  let ns_xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><x:sheetData><x:row r=\"1\"><x:c r=\"A1\"><x:v>2</x:v></x:c><x:c r=\"B1\"><y:f>A1*3</y:f><y:v>6</y:v></x:c></x:row></x:sheetData></x:worksheet>"
  let ns_scan = SparseScanState::new()
  ns_scan.observe_row(
    @utf8.encode(
      "<x:row r=\"1\"><x:c r=\"A1\"><x:v>2</x:v></x:c><x:c r=\"B1\"><y:f>A1*3</y:f><y:v>6</y:v></x:c></x:row>",
    ),
    1,
    sml_prefixes=Set(["x:", "y:"]),
  )
  assert_eq(ns_scan.formulas.length(), 1)
  assert_eq(ns_scan.formulas[0].source, "A1*3")
  let opc_ns = @opc.Package::open(wb_reg_zip_opc(ns_xml), budget)
  let sess_ns = Session::open_indexed(opc_ns, budget)
  defer sess_ns.close()
  sess_ns.pump_rows(Some(1))
  ignore(
    sess_ns.replace(
      sess_ns.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A1",
      [["5"]],
    ),
  )
  assert_true(sess_ns.sheets[0].cells.get("B1").unwrap().value == Number(15.0))
  // P1 #9: commented pseudo-cell inside row is ignored by observe_row and merger.
  let cmt_row = "<row r=\"2\"><!-- <c r=\"B2\"><f>A2*3</f><v>6</v></c> --><c r=\"A2\"><v>2</v></c></row>"
  let cmt_scan = SparseScanState::new()
  cmt_scan.observe_row(@utf8.encode(cmt_row), 2)
  assert_eq(cmt_scan.formulas.length(), 0)
  let cmt_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    cmt_row +
    "</sheetData></worksheet>"
  let opc_cmt = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(cmt_xml), false),
    budget,
  )
  defer opc_cmt.close()
  let merged_cmt = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_cmt, "xl/worksheets/sheet1.xml", [
        {
          row: 2,
          column: 1,
          address: "A2",
          kind: ReplaceValue(Number(8.0), None),
        },
      ]),
    )[:],
  )
  assert_true(merged_cmt.contains("<c r=\"A2\"><v>8</v></c>"))
  assert_true(
    merged_cmt.contains("<!-- <c r=\"B2\"><f>A2*3</f><v>6</v></c> -->"),
  )
  assert_eq(merged_cmt.split("<c r=\"B2\">").collect().length(), 2)
  // P1 #10: surrogate pairs and inline comment/CDATA extraction.
  assert_eq(unescape_xml("😀&amp;X"), "😀&X")
  assert_eq(extract_element_text(b"a<!--note-->b"), "ab")
  let rich_inline = @utf8.encode(
    "<c r=\"A1\" t=\"inlineStr\"><is><t>a<!--note-->b<![CDATA[<&>]]></t></is></c>",
  )
  assert_true(parse_xml_cell_value(rich_inline, []) == Text("ab<&>"))
}

///|
test "P1 #13 evicted frozen row retains date format and formula_hidden" {
  let budget = @archive.Budget::default()
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><sheetProtection sheet=\"1\" objects=\"1\" scenarios=\"1\"/><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\"><v>45000</v></c><c r=\"B1\" s=\"2\"><f>A1+1</f><v>45001</v></c></row>" +
    wb_reg3_padded_tail(2, 60) +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(
    wb_reg_zip_opc(xml, styles_xml=wb_reg3_frozen_styles()),
    budget,
  )
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(61))
  assert_true(
    !session.sparse_range_resident(
      "xl/worksheets/sheet1.xml",
      Range::parse("A1:B1"),
    ),
  )
  let (extra_cells, extra_row_styles, _) = session.read_sparse_rect(
    0,
    Range::parse("A1:B1"),
    max_cells=4,
  )
  let sheet = session.sheets[0]
  let a1 = extra_cells.get((1, 1)).unwrap()
  let b1 = extra_cells.get((1, 2)).unwrap()
  let a1_style = session.cell_base_style(
    sheet,
    Range::parse("A1"),
    { row: 1, column: 1, },
    Some(a1),
    Some(a1),
    Some(extra_cells),
    Some(extra_row_styles),
  )
  let b1_style = session.cell_base_style(
    sheet,
    Range::parse("B1"),
    { row: 1, column: 2, },
    Some(b1),
    Some(b1),
    Some(extra_cells),
    Some(extra_row_styles),
  )
  assert_true(a1_style.format != "General")
  assert_eq(a1_style.format, session.styles[1].format)
  assert_true(b1_style.formula_hidden)
  let q_b1 = session.query(
    sheet=Some("xl/worksheets/sheet1.xml"),
    range=Some("B1"),
  )
  assert_true(q_b1.stringify().contains("\"input\":\"\""))
}

///|
test "P2 #14 #15 #16 #17 #18 work billing, formula budget, comment streaming, rect clamp, ns close" {
  let budget = @archive.Budget::default()
  // P2 #14: agg_cache hit re-charges cached_work.
  let agg_s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c></row><row r=\"3\"><c r=\"A3\"><v>3</v></c></row><row r=\"4\"><c r=\"A4\"><v>4</v></c></row><row r=\"5\"><c r=\"A5\"><v>5</v></c></row><row r=\"6\"><c r=\"A6\"><v>6</v></c></row>" +
    wb_reg3_padded_tail(7, 55) +
    "</sheetData></worksheet>"
  let opc_agg = @opc.Package::open(wb_reg_zip_opc(agg_s1), budget)
  let s_agg = Session::open_indexed(opc_agg, budget)
  defer s_agg.close()
  s_agg.pump_rows(Some(61))
  let audit = s_agg.ensure_sparse_audit(0)
  let w1 = s_agg.formula_work()
  let before1 = w1.remaining
  let acc1 = SparseAggAcc::new("SUM")
  s_agg.sparse_eval_range_agg(
    audit,
    (0, { row: 1, column: 3, }),
    0,
    0,
    Range::parse("Z1:Z6"),
    acc1,
    Map([]),
    w1,
    _ => None,
  )
  let spent1 = before1 - w1.remaining
  assert_true(spent1 >= 12)
  let w2 = s_agg.formula_work()
  let before2 = w2.remaining
  let acc2 = SparseAggAcc::new("SUM")
  s_agg.sparse_eval_range_agg(
    audit,
    (0, { row: 1, column: 3, }),
    0,
    0,
    Range::parse("Z1:Z6"),
    acc2,
    Map([]),
    w2,
    _ => None,
  )
  let spent2 = before2 - w2.remaining
  assert_eq(spent2, spent1)
  // P2 #15: observe_row clears formulas immediately on >1,048,576 source units; ensure_sparse_audit rejects.
  let big_f = "1+".repeat(13_500) + "1"
  let over_scan = SparseScanState::new()
  for r in 1..<=40 {
    over_scan.observe_row(
      @utf8.encode(
        "<row r=\"\{r}\"><c r=\"A\{r}\"><f>\{big_f}</f><v>1</v></c></row>",
      ),
      r,
    )
  }
  assert_true(!over_scan.scan_error.is_empty())
  assert_eq(over_scan.formulas.length(), 0)
  assert_eq(over_scan.formula_bytes, 0)
  let f_sb = StringBuilder()
  for r in 1..<=40 {
    f_sb.write_string("<row r=\"")
    f_sb.write_string(r.to_string())
    f_sb.write_string("\"><c r=\"A")
    f_sb.write_string(r.to_string())
    f_sb.write_string("\"><f>")
    f_sb.write_string(big_f)
    f_sb.write_string("</f><v>1</v></c></row>")
  }
  let over_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    f_sb.to_string() +
    "</sheetData></worksheet>"
  let opc_over = @opc.Package::open(wb_reg_zip_opc(over_xml), budget)
  let s_over = Session::open_indexed(opc_over, budget)
  defer s_over.close()
  s_over.pump_rows(Some(1))
  let over_rejected = try {
    ignore(s_over.ensure_sparse_audit(0))
    false
  } catch {
    @failure.Failure(code="limit-exceeded", ..) => true
    err => raise err
  }
  assert_true(over_rejected)
  // P2 #16: 600 KiB inline comment streams with peak_output_buffer_bytes <= 524,288.
  let cmt600 = "M".repeat(600_000)
  let stream_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><!--" +
    cmt600 +
    "--></row></sheetData></worksheet>"
  let opc_stream = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(stream_xml), true),
    budget,
  )
  defer opc_stream.close()
  @archive.start_reader_metrics()
  let stream_out = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc_stream, "xl/worksheets/sheet1.xml", [
        {
          row: 1,
          column: 1,
          address: "A1",
          kind: ReplaceValue(Number(9.0), None),
        },
      ]),
    )[:],
  )
  let metrics = @archive.reader_metrics()
  assert_true(metrics.peak_output_buffer_bytes <= 524_288)
  assert_true(stream_out.contains("<c r=\"A1\"><v>9</v></c>"))
  assert_true(stream_out.contains(cmt600))
  // P2 #17: read_sparse_rect_raw clamps chunk end to run_end_offset without double-counting resident block.
  let clamp_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c><c r=\"B1\"><v>10</v><!--" +
    "a".repeat(300_000) +
    "--></c></row><row r=\"2\"><c r=\"A2\"><v>2</v></c><c r=\"B2\"><v>20</v><!--" +
    "b".repeat(300_000) +
    "--></c></row><row r=\"3\"><c r=\"A3\"><v>3</v></c><c r=\"B3\"><v>30</v><!--" +
    "c".repeat(300_000) +
    "--></c></row><row r=\"4\"><c r=\"A4\"><v>4</v></c><c r=\"B4\"><v>40</v><!--" +
    "d".repeat(300_000) +
    "--></c></row></sheetData></worksheet>"
  let opc_clamp = @opc.Package::open(wb_reg_zip_opc(clamp_xml), budget)
  let s_clamp = Session::open_indexed(opc_clamp, budget)
  defer s_clamp.close()
  s_clamp.pump_rows(Some(4))
  let raw_clamp = s_clamp.read_sparse_rect_raw(
    0,
    Range::parse("A1:B4"),
    max_cells=8,
  )
  assert_eq(raw_clamp.cells.length(), 8)
  // P2 #18: mismatched <x:worksheet>/<y:sheetData> prefixes use </x:worksheet>, and omitted r preserves row index.
  let mismatch_xml = "<x:worksheet xmlns:x=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:y=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><y:sheetData><y:row r=\"1\"><y:c r=\"A1\"><y:v>7</y:v></y:c></y:row></y:sheetData></x:worksheet>"
  let opc_mm = @opc.Package::open(wb_reg_zip_opc(mismatch_xml), budget)
  let s_mm = Session::open_indexed(opc_mm, budget)
  defer s_mm.close()
  s_mm.pump_rows(Some(1))
  let mm_blocks = s_mm.row_blocks.unwrap()
  assert_eq(mm_blocks.sheet_close, "</x:worksheet>")
  assert_eq(mm_blocks.data_close, "</y:sheetData>")
  assert_true(s_mm.sheets[0].cells.get("A1").unwrap().value == Number(7.0))
  let omit_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v><!--" +
    "p".repeat(300_000) +
    "--></c></row><row r=\"2\"><c r=\"A2\"><v>2</v><!--" +
    "q".repeat(300_000) +
    "--></c></row><row><c><v>123</v><!--" +
    "r".repeat(300_000) +
    "--></c></row><row r=\"4\"><c r=\"A4\"><v>4</v><!--" +
    "s".repeat(300_000) +
    "--></c></row></sheetData></worksheet>"
  let opc_omit = @opc.Package::open(wb_reg_zip_opc(omit_xml), budget)
  let s_omit = Session::open_indexed(opc_omit, budget)
  defer s_omit.close()
  s_omit.pump_rows(Some(4))
  s_omit.pump_rows(Some(3))
  assert_true(s_omit.sheets[0].cells.get("A3").unwrap().value == Number(123.0))
  assert_true(s_omit.sheets[0].cells.get("A1") is None)
}
