///|
fn rewrite_cell_bytes(
  raw : Bytes,
  edit : MergedWriteCell,
  prefix : String,
  sml_prefixes~ : Set[String] = Set([]),
) -> Bytes raise @failure.Failure {
  let parts : Array[Bytes] = []
  for
    part in build_cell_stream_parts(
      raw,
      0,
      raw.length(),
      edit,
      prefix,
      sml_prefixes~,
    ) {
    match part {
      Literal(b) => parts.push(b)
      CarrySpan(s, e) => parts.push(raw[s:e].to_owned())
    }
  }
  join_raw_bytes(parts)
}

///|
fn wb_reg2_locked_styles() -> Bytes {
  @utf8.encode(
    "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border/></borders><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" applyProtection=\"1\"><protection locked=\"0\"/></xf><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" applyProtection=\"1\"><protection locked=\"1\"/></xf></cellXfs></styleSheet>",
  )
}

///|
fn wb_reg2_evicted_rows(count : Int32, row1_prefix~ : String = "") -> String {
  let sb = StringBuilder()
  let pad = "P".repeat(22_000)
  for r in 1..<=count {
    sb.write_string("<row r=\"")
    sb.write_string(r.to_string())
    sb.write_string("\">")
    if r == 1 && !row1_prefix.is_empty() {
      sb.write_string(row1_prefix)
    } else {
      sb.write_string("<c r=\"A")
      sb.write_string(r.to_string())
      sb.write_string("\"><v>")
      sb.write_string(r.to_string())
      sb.write_string("</v></c>")
    }
    sb.write_string("<c r=\"B")
    sb.write_string(r.to_string())
    sb.write_string("\" t=\"inlineStr\"><is><t>")
    sb.write_string(pad)
    sb.write_string("</t></is></c></row>")
  }
  sb.to_string()
}

///|
fn wb_reg2_run_with_ranges(
  zip : Bytes,
  ops : Array[(Session) -> Unit raise],
) -> Unit raise {
  let cache : Map[(Int64, Int32), Bytes] = Map([])
  let mut max_end = 0L
  let mut evicting = false
  let reader = (offset : Int64, length : Int32) => {
    let key = (offset, length)
    if cache.get(key) is Some(bytes) {
      return bytes[:]
    }
    if evicting && offset + length.to_int64() <= max_end - 4096L {
      @failure.reject(
        "invalid-operation", "Resumable scan restarted an earlier evicted range",
      )
    }
    @failure.reject(
      "source-range-required",
      "range required",
      part="\{offset}:\{length}",
    )
  }
  let budget = @archive.Budget::default()
  let mut tries = 0
  let session = for ;; {
    tries += 1
    guard tries <= 512 else {
      @failure.reject(
        "limit-exceeded", "Too many range retries opening session",
      )
    }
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
        let end = off + len.to_int64()
        cache[(off, len)] = zip[off.to_int():end.to_int()].to_owned()
      }
      err => raise err
    }
  }
  defer session.close()
  evicting = true
  for op in ops {
    cache.clear()
    max_end = 0L
    tries = 0
    for ;; {
      tries += 1
      guard tries <= 512 else {
        @failure.reject("limit-exceeded", "Too many range retries in operation")
      }
      try {
        op(session)
        break
      } catch {
        @failure.Failure(code="source-range-required", part~, ..) => {
          let split = part.split(":").map(v => v.to_owned()).collect()
          let off = @string.parse_int64(split[0]) catch { _ => 0L }
          let len = @string.parse_int(split[1]) catch { _ => 0 }
          let end = off + len.to_int64()
          if end > max_end {
            max_end = end
          }
          cache.clear()
          cache[(off, len)] = zip[off.to_int():end.to_int()].to_owned()
        }
        err => raise err
      }
    }
  }
}

///|
test "XML whitespace, comments, CDATA, entities, and foreign-namespace preservation" {
  let budget = @archive.Budget::default()
  // P1 #3: <row\nr="2">, <c\tr="A2">, </row >, comment and CDATA inside row.
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row><row\nr=\"2\"><!-- c --><![CDATA[ ]]><c\tr=\"A2\"><v>2</v></c></row ></sheetData></worksheet>"
  let opc = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(xml), false),
    budget,
  )
  defer opc.close()
  let merged = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc, "xl/worksheets/sheet1.xml", [
        {
          row: 2,
          column: 1,
          address: "A2",
          kind: ReplaceValue(Number(42.0), None),
        },
      ]),
    )[:],
  )
  assert_eq(merged.split("r=\"A2\"").collect().length(), 2)
  assert_true(merged.contains("<c r=\"A2\"><v>42</v></c>"))
  // P1 #5: rewrite_cell_bytes keeps foreign <other:v> and <v xmlns="urn:other">.
  let raw_foreign = @utf8.encode(
    "<c r=\"A1\"><other:v>keep</other:v><v xmlns=\"urn:other\">keep2</v><v>1</v></c>",
  )
  let rewritten = @utf8.decode_lossy(
    rewrite_cell_bytes(
      raw_foreign,
      {
        row: 1,
        column: 1,
        address: "A1",
        kind: ReplaceValue(Number(9.0), None),
      },
      "",
    )[:],
  )
  assert_true(rewritten.contains("<other:v>keep</other:v>"))
  assert_true(rewritten.contains("<v xmlns=\"urn:other\">keep2</v>"))
  assert_true(rewritten.contains("<v>9</v>"))
  // P2 #15: inlineStr decodes _x0041_, &#x42;, &#67; and skips <rPh>.
  let raw_inline = @utf8.encode(
    "<c r=\"A1\" t=\"inlineStr\"><is><t>_x0041_&#x42;&#67;</t><rPh sb=\"0\" eb=\"1\"><t>skip</t></rPh></is></c>",
  )
  assert_true(parse_xml_cell_value(raw_inline, []) == Text("ABC"))
  assert_eq(unescape_xml("&amp;lt;"), "&lt;")
  // P1 #5 & P2 #19: parse_sparse_cell flags rich/unknown and allows t="shared".
  let rich_sst = parse_sparse_cell(
    @utf8.encode("<c r=\"A1\" t=\"s\"><v>0</v></c>"),
    1,
    1,
    None,
    [],
    [("rich", true)],
    1,
  )
  assert_eq(rich_sst.read_only, rich_cell_reason)
  let rich_inline = parse_sparse_cell(
    @utf8.encode("<c r=\"A1\" t=\"inlineStr\"><is><r><t>a</t></r></is></c>"),
    1,
    1,
    None,
    [],
    [],
    1,
  )
  assert_eq(rich_inline.read_only, rich_cell_reason)
  let unknown_attr = parse_sparse_cell(
    @utf8.encode("<c r=\"A1\" ph=\"1\"><v>5</v></c>"),
    1,
    1,
    None,
    [],
    [],
    1,
  )
  assert_true(!unknown_attr.read_only.is_empty())
  let orphan_shared_member = parse_sparse_cell(
    @utf8.encode("<c r=\"A2\"><f t=\"shared\" si=\"0\"/></c>"),
    2,
    1,
    None,
    [],
    [],
    1,
  )
  assert_eq(orphan_shared_member.read_only, "Unsupported formula group")
  assert_eq(orphan_shared_member.group, Some(0))
  let shared_member = parse_sparse_cell(
    @utf8.encode("<c r=\"A2\"><f t=\"shared\" si=\"0\"/></c>"),
    2,
    1,
    None,
    [],
    [],
    1,
    known_shared=Map([
      (0, ({ row: 1, column: 1, }, Range::parse("A1:A2"), "B1+1")),
    ]),
  )
  assert_eq(shared_member.read_only, "")
  assert_eq(shared_member.group, Some(0))
  // P2 #16 & P1 #11: t = "s" counted in shared_refs on formula-less row; formula_bytes incremental.
  let scan = SparseScanState::new()
  scan.observe_row(
    @utf8.encode("<row r=\"1\"><c r=\"A1\" t = \"s\"><v>0</v></c></row>"),
    1,
  )
  assert_eq(scan.shared_refs, 1)
  assert_eq(scan.formula_bytes, 0)
  let f_scan = SparseScanState::new()
  f_scan.observe_row(
    @utf8.encode("<row r=\"1\"><c r=\"B1\"><f>1+2</f><v>3</v></c></row>"),
    1,
  )
  assert_eq(f_scan.shared_refs, 0)
  assert_eq(f_scan.formula_bytes, 3 * 2 + 48)
}

///|
test "SheetMergeStream compacts buffer and install_row_window handles split worksheet tail" {
  let budget = @archive.Budget::default()
  let edits : Array[MergedWriteCell] = []
  let big = "Z".repeat(30_000)
  for col in 1..<=14 {
    edits.push({
      row: 2,
      column: col,
      address: Address::{ row: 2, column: col, }.name(),
      kind: ReplaceValue(Text(big), None),
    })
  }
  let empty = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>"
  let opc = @opc.Package::open(
    wb_p25_minimal_opc(@utf8.encode(empty), false),
    budget,
  )
  defer opc.close()
  @archive.start_reader_metrics()
  let out = @utf8.decode_lossy(
    wb_p25_drain_merger(
      SheetMergeStream::new(opc, "xl/worksheets/sheet1.xml", edits),
    )[:],
  )
  let metrics = @archive.reader_metrics()
  assert_true(metrics.peak_output_buffer_bytes <= 524_288)
  assert_true(out.contains("<row r=\"2\">"))
  assert_true(out.contains("</row>"))
  assert_true(out.find("<c r=\"N2\"").unwrap() < out.find("</row>").unwrap())
  // P2 #18: </sheetData> ends inside chunk 0 (<= 262144) while </worksheet> arrives in chunk 1.
  let rows_sb = StringBuilder()
  let chunk_pad = "a".repeat(26_000)
  for r in 1..<=9 {
    rows_sb.write_string("<row r=\"")
    rows_sb.write_string(r.to_string())
    rows_sb.write_string("\"><c r=\"A")
    rows_sb.write_string(r.to_string())
    rows_sb.write_string("\" t=\"inlineStr\"><is><t>")
    rows_sb.write_string(chunk_pad)
    rows_sb.write_string("</t></is></c></row>")
  }
  let xml_head = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
  let tail_head = "<row r=\"10\"><c r=\"A10\" t=\"inlineStr\"><is><t>"
  let tail_end = "</t></is></c></row></sheetData>"
  let rem_pad = 262_144 -
    xml_head.length() -
    rows_sb.to_string().length() -
    tail_head.length() -
    tail_end.length() -
    32
  rows_sb.write_string(tail_head)
  rows_sb.write_string("b".repeat(rem_pad))
  rows_sb.write_string(tail_end)
  let split_tail = xml_head +
    rows_sb.to_string() +
    "<pageMargins left=\"0.7\" right=\"0.7\" top=\"0.7\" bottom=\"0.7\" header=\"0.3\" footer=\"0.3\"/></worksheet>"
  let s_opc = @opc.Package::open(wb_reg_zip_opc(split_tail), budget)
  let session = Session::open_indexed(s_opc, budget)
  defer session.close()
  let blocks = session.row_blocks.unwrap()
  blocks.pull()
  assert_true(blocks.data_closed)
  assert_true(!blocks.complete)
  session.install_row_window(full=false)
  assert_true(session.sheets[0].cells.get("A1") is Some(_))
  session.pump_rows(None)
  assert_true(blocks.complete)
}

///|
test "evicted locked row style blocks empty cell edit and rejects invalid row style" {
  let budget = @archive.Budget::default()
  let locked_rows = wb_reg2_evicted_rows(
      60,
      row1_prefix="<c r=\"A1\"><v>1</v></c>",
    ) +
    "<row r=\"61\" s=\"1\" customFormat=\"1\"/>"
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetProtection sheet=\"1\" objects=\"1\" scenarios=\"1\"/><cols><col min=\"1\" max=\"1\" style=\"0\"/></cols><sheetData>" +
    locked_rows +
    "</sheetData></worksheet>"
  let opc = @opc.Package::open(
    wb_reg_zip_opc(xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let session = Session::open_indexed(opc, budget)
  defer session.close()
  session.pump_rows(Some(1))
  let blocked = try {
    ignore(
      session.replace(
        session.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A61",
        [["x"]],
      ),
    )
    false
  } catch {
    @failure.Failure(code="protected-content", ..) => true
    err => raise err
  }
  assert_true(blocked)
  // Invalid custom row style index s="99" must raise malformed-xlsx.
  let bad_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\" s=\"99\" customFormat=\"1\"/></sheetData></worksheet>"
  let bad_opc = @opc.Package::open(
    wb_reg_zip_opc(bad_xml, styles_xml=wb_reg2_locked_styles()),
    budget,
  )
  let bad_session = Session::open_indexed(bad_opc, budget)
  defer bad_session.close()
  let bad_rejected = try {
    ignore(bad_session.read_sparse_rect_raw(0, Range::parse("A1"), max_cells=1))
    false
  } catch {
    @failure.Failure(code="malformed-xlsx", ..) => true
    err => raise err
  }
  assert_true(bad_rejected)
}

///|
test "cross-sheet dynamic array and volatile audit force full check" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let s2_vol = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>TODAY()</f><v>45000</v></c></row></sheetData></worksheet>"
  let opc_vol = @opc.Package::open(
    wb_reg_zip_opc(s1, sheet2_xml=Some(s2_vol)),
    budget,
  )
  let sess_vol = Session::open_indexed(opc_vol, budget)
  defer sess_vol.close()
  sess_vol.pump_rows(Some(1))
  assert_true(sess_vol.ensure_sparse_audit(0).requires_full_check)
  let s2_arr = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" cm=\"1\"><f t=\"array\" ref=\"A1:A1\">Sheet1!A1+1</f><v>2</v></c></row></sheetData></worksheet>"
  let opc_arr = @opc.Package::open(
    wb_reg_zip_opc(s1, sheet2_xml=Some(s2_arr)),
    budget,
  )
  let sess_arr = Session::open_indexed(opc_arr, budget)
  defer sess_arr.close()
  sess_arr.pump_rows(Some(1))
  assert_true(sess_arr.ensure_sparse_audit(0).requires_full_check)
}

///|
test "sparse evaluator matches ordinary engine semantics, order, work billing, and depth limit" {
  let run = () => {
    let budget = @archive.Budget::default()
    let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1e16</v></c></row><row r=\"2\"><c r=\"A2\"><v>0</v></c></row><row r=\"3\"><c r=\"A3\"><v>-1e16</v></c></row><row r=\"4\"><c r=\"A4\" t=\"e\"><v>#DIV/0!</v></c></row><row r=\"5\"><c r=\"A5\" t=\"inlineStr\"><is><t>TRUE</t></is></c></row><row r=\"6\"><c r=\"A6\" t=\"b\"><v>1</v></c></row></sheetData></worksheet>"
    let s2 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"B1\"><f>Sheet1!A2^(-1)</f><v>0</v></c></row><row r=\"2\"><c r=\"B2\"><f>IF(Sheet1!A5,1,0)</f><v>0</v></c></row><row r=\"3\"><c r=\"B3\"><f>COUNT(Sheet1!A1:A4)</f><v>0</v></c></row><row r=\"4\"><c r=\"B4\"><f>SUM(Sheet1!A2,\"3\")</f><v>0</v></c></row><row r=\"5\"><c r=\"B5\"><f>COUNTA(Sheet1!A1:A4)</f><v>0</v></c></row><row r=\"6\"><c r=\"B6\"><f>PRODUCT(Sheet1!A2,Sheet1!A5:A6)</f><v>0</v></c></row><row r=\"7\"><c r=\"B7\"><f>SUM(Sheet1!A1:A3)</f><v>0</v></c></row></sheetData></worksheet>"
    let opc = @opc.Package::open(
      wb_reg_zip_opc(s1, sheet2_xml=Some(s2)),
      budget,
    )
    let session = Session::open_indexed(opc, budget)
    defer session.close()
    session.pump_rows(Some(6))
    // Trigger sparse recalc by editing A2 from 0 -> 0? Change A2 -> 1 (tests sum order 1e16, 1, -1e16 = 0 and B4 = 4).
    let audit = session.ensure_sparse_audit(0)
    // First verify 0^(-1) = #DIV/0! with A2 = 0.
    let (d0, _) = match session.sparse_evaluate(0, audit, [(2, 1)]) {
      Ok(v) => v
      Err(msg) => fail(msg)
    }
    let find_other = (
      deltas : Array[(Int32, Map[String, CellContent])],
      key : String,
    ) => deltas[0].1.get(key).unwrap().value
    ignore(d0)
    let (_, u0) = match
      session.sparse_evaluate(0, audit, [(2, 1), (1, 1), (5, 1)]) {
      Ok(v) => v
      Err(msg) => fail(msg)
    }
    let s1_map = match u0.get(1) {
      Some(m) => m
      None =>
        fail(
          "missing sheet 1 in u0; full=\{audit.requires_full_check} cross=\{audit.cross_sheet_formulas.length()}",
        )
    }
    let keys = s1_map.keys().to_array().join(",")
    guard s1_map.get("B3") is Some(_) else {
      fail(
        "missing B3; keys=\{keys} full=\{audit.requires_full_check} cross=\{audit.cross_sheet_formulas.length()}",
      )
    }
    assert_true(s1_map.get("B1").unwrap().value == Error("#DIV/0!"))
    assert_true(s1_map.get("B2").unwrap().value == Number(1.0))
    assert_true(s1_map.get("B3").unwrap().value == Number(3.0))
    assert_true(s1_map.get("B4").unwrap().value == Number(3.0))
    assert_true(s1_map.get("B5").unwrap().value == Number(4.0))
    assert_true(s1_map.get("B6").unwrap().value == Number(0.0))
    ignore(find_other)
    // Coordinate-order floating sum: A1=1e16, A2=1 (sparse edit), A3=-1e16 => 0.
    ignore(
      session.replace(
        session.current_revision(),
        "xl/worksheets/sheet1.xml",
        "A2",
        [["1"]],
      ),
    )
    assert_true(session.sheets[1].cells.get("B7").unwrap().value == Number(0.0))
    // P1 #9: work billing charges scanned rows/cells outside target column Z:Z.
    let z_acc = SparseAggAcc::new("SUM")
    let work = session.formula_work()
    let before_work = work.remaining
    session.sparse_eval_range_agg(
      audit,
      (1, { row: 1, column: 3, }),
      0,
      0,
      Range::parse("Z1:Z6"),
      z_acc,
      Map([]),
      work,
      _ => None,
    )
    assert_true(before_work - work.remaining >= 12)
    // P1 #10: >256 dependency chain raises limit-exceeded.
    let chain = StringBuilder()
    chain.write_string(
      "<row r=\"1\"><c r=\"A1\"><f>A2+B1</f><v>1</v></c><c r=\"B1\"><v>0</v></c></row>",
    )
    for r in 2..<=259 {
      chain.write_string("<row r=\"")
      chain.write_string(r.to_string())
      chain.write_string("\"><c r=\"A")
      chain.write_string(r.to_string())
      chain.write_string("\"><f>A")
      chain.write_string((r + 1).to_string())
      chain.write_string("+1</f><v>0</v></c></row>")
    }
    chain.write_string("<row r=\"260\"><c r=\"A260\"><v>1</v></c></row>")
    let c_pad = "P".repeat(22_000)
    for r in 261..<=315 {
      chain.write_string("<row r=\"")
      chain.write_string(r.to_string())
      chain.write_string("\"><c r=\"B")
      chain.write_string(r.to_string())
      chain.write_string("\" t=\"inlineStr\"><is><t>")
      chain.write_string(c_pad)
      chain.write_string("</t></is></c></row>")
    }
    let c_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
      chain.to_string() +
      "</sheetData></worksheet>"
    let c_opc = @opc.Package::open(wb_reg_zip_opc(c_xml), budget)
    let c_sess = Session::open_indexed(c_opc, budget)
    defer c_sess.close()
    c_sess.pump_rows(Some(260))
    let c_audit = c_sess.ensure_sparse_audit(0)
    let depth_hit = try {
      ignore(c_sess.sparse_evaluate(0, c_audit, [(1, 2)]))
      false
    } catch {
      @failure.Failure(code="limit-exceeded", ..) => true
      err => raise err
    }
    assert_true(depth_hit)
  }
  run() catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
}

///|
test "merged row size budget rejects >1 MiB row before commit leaving revision intact" {
  let budget = @archive.Budget::default()
  let s1 = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let opc = @opc.Package::open(wb_reg_zip_opc(s1), budget)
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
        "A1:G1",
        [[amp, amp, amp, amp, amp, amp, amp]],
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
}

///|
test "resumable range-backed commit, undo/redo, and finish_row_blocks handle evicted selections" {
  let rows = wb_reg2_evicted_rows(60)
  let xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" +
    rows +
    "</sheetData></worksheet>"
  let zip = wb_reg_zip_opc(xml)
  wb_reg2_run_with_ranges(zip, [
    session => session.pump_rows(Some(1)),
    session => session.pump_rows(Some(60)),
    session => {
      assert_true(
        !session.sparse_range_resident(
          "xl/worksheets/sheet1.xml",
          Range::parse("A1"),
        ),
      )
      let r0 = session.current_revision()
      ignore(session.replace(r0, "xl/worksheets/sheet1.xml", "A1", [["99"]]))
      assert_eq(session.current_revision(), r0 + 1)
    },
    session => session.pump_rows(Some(60)),
    session => {
      let r1 = session.current_revision()
      ignore(session.undo(r1))
      assert_eq(session.current_revision(), r1 + 1)
    },
    session => {
      let r2 = session.current_revision()
      ignore(session.undo(r2, redo=true))
    },
    session => {
      session.finish_row_blocks()
      assert_true(
        session.sheets[0].cells.get("A1").unwrap().value == Number(99.0),
      )
    },
  ]) catch {
    @failure.Failure(code~, message~, part~, ..) =>
      fail("\{code}: \{message} (\{part})")
    err => raise err
  }
}

///|
test "small complete sheet calculates on open, statistics reads sparse cache, shared formula falls back, and frozen check" {
  let budget = @archive.Budget::default()
  // P2 #14: small complete sheet opened via open_indexed calculates formula without <v>.
  let small = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>5</v></c><c r=\"B1\"><f>A1*4</f></c></row></sheetData></worksheet>"
  let opc_small = @opc.Package::open(wb_reg_zip_opc(small), budget)
  let s_small = Session::open_indexed(opc_small, budget)
  defer s_small.close()
  s_small.pump_rows(Some(1))
  assert_true(s_small.calculation is Some(_))
  assert_true(
    s_small.calculation.unwrap().values.get((0, { row: 1, column: 2, })) ==
    Some(Number(20.0)),
  )
  // P1 #1 / P2 #14: editing A1 from 5 -> 7 updates self.calculation, query(), and selection_statistics() without clearing calculation.
  ignore(
    s_small.replace(
      s_small.current_revision(),
      "xl/worksheets/sheet1.xml",
      "A1",
      [["7"]],
    ),
  )
  assert_true(
    s_small.calculation.unwrap().values.get((0, { row: 1, column: 2, })) ==
    Some(Number(28.0)),
  )
  let q_after = s_small.query(
    sheet=Some("xl/worksheets/sheet1.xml"),
    range=Some("B1"),
  )
  assert_true(q_after.stringify().contains("28"))
  let b1_after = s_small.sheets[0].cells.get("B1").unwrap()
  let stats_after = s_small.selection_statistics(0, Range::parse("B1"), [
    b1_after,
  ])
  assert_true(stats_after.sum.value == Some(28.0))
  assert_eq(stats_after.reason, "")
  ignore(s_small.undo(s_small.current_revision()))
  assert_true(
    s_small.calculation.unwrap().values.get((0, { row: 1, column: 2, })) ==
    Some(Number(20.0)),
  )
  let q_undo = s_small.query(
    sheet=Some("xl/worksheets/sheet1.xml"),
    range=Some("B1"),
  )
  assert_true(q_undo.stringify().contains("20"))
  let b1_undo = s_small.sheets[0].cells.get("B1").unwrap()
  let stats_undo = s_small.selection_statistics(0, Range::parse("B1"), [b1_undo])
  assert_true(stats_undo.sum.value == Some(20.0))
  assert_eq(stats_undo.reason, "")
  // P2 #19: editing a shared formula member falls back to ordinary transaction cleanly.
  let shared = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>2</v></c><c r=\"B1\"><f t=\"shared\" ref=\"B1:B2\" si=\"0\">A1*2</f><v>4</v></c></row><row r=\"2\"><c r=\"A2\"><v>3</v></c><c r=\"B2\"><f t=\"shared\" si=\"0\"/><v>6</v></c></row></sheetData></worksheet>"
  let opc_sh = @opc.Package::open(wb_reg_zip_opc(shared), budget)
  let s_sh = Session::open_indexed(opc_sh, budget)
  defer s_sh.close()
  s_sh.pump_rows(Some(2))
  ignore(
    s_sh.replace(s_sh.current_revision(), "xl/worksheets/sheet1.xml", "B2", [
      ["11"],
    ]),
  )
  assert_true(s_sh.sheets[0].cells.get("B2").unwrap().value == Number(11.0))
  assert_true(s_sh.sheets[0].cells.get("B1").unwrap().value == Number(4.0))
  // P2 #13: sparse_range_resident checks installed_span.
  let rows = wb_reg2_evicted_rows(60)
  let fr_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews><sheetData>" +
    rows +
    "</sheetData></worksheet>"
  let opc_fr = @opc.Package::open(wb_reg_zip_opc(fr_xml), budget)
  let s_fr = Session::open_indexed(opc_fr, budget)
  defer s_fr.close()
  s_fr.pump_rows(Some(60))
  assert_true(
    !s_fr.sparse_range_resident("xl/worksheets/sheet1.xml", Range::parse("A1")),
  )
  let (row1_cells, _, _) = s_fr.read_sparse_rect(
    0,
    Range::parse("A1"),
    max_cells=1,
  )
  assert_true(row1_cells.get((1, 1)).unwrap().value == Number(1.0))
}
