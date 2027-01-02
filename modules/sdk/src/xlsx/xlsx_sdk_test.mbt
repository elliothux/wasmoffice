///|
/// End-to-end black-box tests for `wasmoffice/sdk/xlsx` (P58.2B + P58.2C + G02).

///|
fn make_zip(entries : Array[(String, Bytes)]) -> Bytes raise @base.CoreError {
  @archive.create_zip(entries)
}

///|
fn make_fixture_xlsx(
  protected_sheet2~ : Bool = false,
  extra_cross_sheet_formula~ : Bool = false,
) -> (Bytes, Bytes, Bytes, Bytes) raise @base.CoreError {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"2\" uniqueCount=\"1\"><si><t>SharedLabel</t></si></sst>"
  let styles = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/></font></fonts><cellXfs count=\"3\"><xf numFmtId=\"0\" fontId=\"0\"/><xf numFmtId=\"0\" fontId=\"0\" applyProtection=\"1\"><protection locked=\"1\"/></xf><xf numFmtId=\"0\" fontId=\"0\" applyProtection=\"1\"><protection locked=\"0\"/></xf></cellXfs></styleSheet>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:D5\"/><sheetData><row r=\"1\"><c r=\"A1\" s=\"1\" t=\"s\"><v>0</v></c><c r=\"B1\" s=\"1\"><v>10</v></c><c r=\"C1\"><v>10</v></c></row><row r=\"2\"><c r=\"C2\"><v>20</v></c></row><row r=\"3\"><c r=\"C3\"><f>C1+C2</f><v>30</v></c></row><row r=\"4\"><c r=\"A4\"><v>1</v></c><c r=\"B4\"><v>2</v></c><c r=\"C4\"><f>SUM(A4:B4)</f><v>3</v></c></row></sheetData></worksheet>"
  let prot_tag = if protected_sheet2 {
    "<sheetProtection sheet=\"1\"/>"
  } else {
    ""
  }
  let extra_formula = if extra_cross_sheet_formula {
    "<c r=\"B2\"><f>Sheet1!D1</f><v>0</v></c>"
  } else {
    ""
  }
  let sheet2 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><dimension ref=\"A1:C2\"/>\{prot_tag}<sheetData><row r=\"1\"><c r=\"A1\" s=\"1\" t=\"s\"><v>0</v></c><c r=\"B1\" s=\"2\"><v>5</v></c></row><row r=\"2\">\{extra_formula}</row></sheetData></worksheet>"
  let sst_bytes = @utf8.encode(sst)
  let styles_bytes = @utf8.encode(styles)
  let sheet2_bytes = @utf8.encode(sheet2)
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/sharedStrings.xml", sst_bytes),
    ("xl/styles.xml", styles_bytes),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1)),
    ("xl/worksheets/sheet2.xml", sheet2_bytes),
  ])
  (zip, sst_bytes, styles_bytes, sheet2_bytes)
}

///|
fn read_zip_entry(zip : Bytes, name : String) -> Bytes raise @base.CoreError {
  let src = @archive.ByteSource::from_bytes(zip)
  let arch = @archive.ZipArchive::open(src)
  arch.read_entry(name)
}

///|
test "1. multi-sheet shared-string edit, undo, redo, save, reopen keeps Sheet2 and styles byte-equal" {
  let (zip, _, styles_bytes, sheet2_bytes) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  assert_eq(session.sheet_count(), 2)
  assert_eq(session.sheet_names(), ["Sheet1", "Sheet2"])
  assert_false(session.parsed_xml_parts().contains("xl/worksheets/sheet1.xml"))
  assert_eq(
    session.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_eq(session.get_cell("Sheet1", "A1").shared_string_index, Some(0))
  assert_eq(session.get_cell("Sheet1", "A1").style_index, Some(1))
  // Lazy: Sheet2 has not been parsed yet during Sheet1 read.
  assert_false(session.parsed_xml_parts().contains("xl/worksheets/sheet2.xml"))
  assert_eq(
    session.get_cell("Sheet2", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_eq(session.get_cell("Sheet2", "A1").shared_string_index, Some(0))
  session.set_cell_string("Sheet1", "A1", "UpdatedLabel")
  assert_true(session.is_dirty())
  assert_eq(
    session.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("UpdatedLabel"),
  )
  assert_eq(
    session.get_cell("Sheet2", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_true(session.undo())
  assert_false(session.is_dirty())
  assert_eq(
    session.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_eq(
    session.get_cell("Sheet2", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_true(session.redo())
  assert_true(session.is_dirty())
  let req = session.prepare_save(target=@common.SaveTarget::Primary("primary"))
  assert_true(session.is_dirty())
  let saved = req.output_bytes()
  // Independent raw ZIP & XML check.
  assert_eq(read_zip_entry(saved, "xl/worksheets/sheet2.xml"), sheet2_bytes)
  assert_eq(read_zip_entry(saved, "xl/styles.xml"), styles_bytes)
  let s1_src = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(s1_src.contains("s=\"1\" t=\"s\"><v>1</v>"))
  assert_true(s1_src.contains("<f>C1+C2</f><v>30</v>"))
  let sst_src = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_src.contains("<si><t>SharedLabel</t></si>"))
  assert_true(sst_src.contains("<si><t>UpdatedLabel</t></si>"))
  // Reopen confirms isolated shared string.
  let reopened = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(
    reopened.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("UpdatedLabel"),
  )
  assert_eq(
    reopened.get_cell("Sheet2", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_eq(
    reopened.get_cell("Sheet1", "C3").value,
    @store.CellValue::Number(30.0),
  )
  assert_eq(reopened.get_cell("Sheet1", "C3").formula_expr, Some("C1+C2"))
  session.close()
  session.close()
}

///|
test "2. number edit preserves style, skips sharedStrings rewrite, rejects NaN/Inf" {
  let (zip, sst_bytes, styles_bytes, sheet2_bytes) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  assert_true(
    (Some(session.set_cell_number("Sheet1", "B1", 0.0 / 0.0)) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(session.set_cell_number("Sheet1", "B1", 1.0 / 0.0)) catch {
      _ => None
    })
    is None,
  )
  assert_false(session.is_dirty())
  session.set_cell_number("Sheet1", "B1", 42.75)
  let req = session.prepare_save(target=@common.SaveTarget::Primary("primary"))
  let saved = req.output_bytes()
  assert_eq(session.last_save_metrics().unwrap().serialized_xml_parts, 1)
  assert_eq(read_zip_entry(saved, "xl/sharedStrings.xml"), sst_bytes)
  assert_eq(read_zip_entry(saved, "xl/styles.xml"), styles_bytes)
  assert_eq(read_zip_entry(saved, "xl/worksheets/sheet2.xml"), sheet2_bytes)
  let reopened = @xlsx.XlsxSession::open_bytes(saved)
  let b1 = reopened.get_cell("Sheet1", "B1")
  assert_eq(b1.value, @store.CellValue::Number(42.75))
  assert_eq(b1.style_index, Some(1))
}

///|
test "3. protected sheet blocks locked cells with zero partial write and allows unlocked cell" {
  let (zip, _, _, _) = make_fixture_xlsx(protected_sheet2=true)
  let session = @xlsx.XlsxSession::open_bytes(zip)
  assert_true(session.is_sheet_protected("Sheet2"))
  assert_false(session.is_sheet_protected("Sheet1"))
  assert_true(
    (Some(session.set_cell_string("Sheet2", "A1", "Blocked")) catch {
      _ => None
    })
    is None,
  )
  assert_true(
    (Some(session.set_cell_number("Sheet2", "Z9", 1.0)) catch { _ => None })
    is None,
  )
  assert_false(session.is_dirty())
  assert_false(session.can_undo())
  session.set_cell_number("Sheet2", "B1", 99.0)
  assert_true(session.is_dirty())
  assert_eq(
    session.get_cell("Sheet2", "B1").value,
    @store.CellValue::Number(99.0),
  )
}

///|
test "4. formula recalc guard blocks formula cell, same-sheet range, and cross-sheet precedent" {
  let (zip, _, _, _) = make_fixture_xlsx(extra_cross_sheet_formula=true)
  let session = @xlsx.XlsxSession::open_bytes(zip)
  match
    (Ok(session.set_cell_number("Sheet1", "C3", 1.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected formula cell rejection")
  }
  match
    (Ok(session.set_cell_number("Sheet1", "A4", 9.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected range precedent rejection")
  }
  match
    (Ok(session.set_cell_number("Sheet1", "D1", 7.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected cross-sheet precedent rejection")
  }
  assert_false(session.is_dirty())
  session.set_cell_bool("Sheet1", "E5", true)
  assert_true(session.is_dirty())
  assert_eq(
    session.get_cell("Sheet1", "E5").value,
    @store.CellValue::Bool(true),
  )
}

///|
test "5. source version drift, truncated data, budget exhaustion, and cancel reject cleanly" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let mut live_ver = 1UL
  let src = @archive.ByteSource::from_range(
    source_id="range-xlsx",
    total_size=zip.length(),
    source_version=1UL,
    current_version=() => live_ver,
    read_at=(offset, length) => zip[offset:offset + length].to_owned(),
  )
  let session = @xlsx.XlsxSession::open_source(
    src,
    primary_target_id="doc-main",
  )
  session.set_cell_number("Sheet1", "E1", 5.0)
  // Simulate external version drift.
  live_ver = 2UL
  match
    (Ok(session.prepare_save(target=@common.SaveTarget::Primary("doc-main"))) catch {
      e => Err(e)
    }) {
    Err(@base.VersionMismatch(..)) => ()
    _ => fail("expected VersionMismatch on source version drift")
  }
  // Truncated ZIP must fail.
  let truncated = zip[0:zip.length() / 2].to_owned()
  assert_true(
    (Some(@xlsx.XlsxSession::open_bytes(truncated)) catch { _ => None }) is None,
  )
  // Tight byte budget must reject.
  let tiny = @base.Budget::new(
    max_ops=100,
    max_nodes=100,
    max_bytes=16,
    max_resources=10,
  )
  match
    (Ok(@xlsx.XlsxSession::open_bytes(zip, budget=tiny)) catch { e => Err(e) }) {
    Err(@base.BudgetExceeded(..)) => ()
    _ => fail("expected BudgetExceeded")
  }
  // Cancelled token must reject save.
  live_ver = 1UL
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="user aborted")
  match
    (Ok(
      session.prepare_save(
        target=@common.SaveTarget::Primary("doc-main"),
        cancel~,
      ),
    ) catch {
      e => Err(e)
    }) {
    Err(@base.Cancelled(..)) => ()
    _ => fail("expected Cancelled")
  }
}

///|
test "6. G02 save lifecycle and lazy pure-memory telemetry" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(
    zip,
    source_id="mem-src",
    primary_target_id="primary-file",
  )
  let tel_open = session.telemetry()
  assert_eq(tel_open.storage_api_calls(), 0)
  assert_eq(tel_open.fs_api_calls(), 0)
  assert_eq(tel_open.recovery_probe_calls(), 0)
  // Edit V1 and start save.
  session.set_cell_number("Sheet1", "E1", 10.0)
  let v1 = session.version_id()
  let req_v1 = session.prepare_save(
    target=@common.SaveTarget::Primary("primary-file"),
  )
  // Edit V2 while V1 save is still in flight.
  session.set_cell_number("Sheet1", "E1", 20.0)
  let v2 = session.version_id()
  assert_true(v2 != v1)
  // Save-As Copy confirmed must NOT clear dirty.
  let copy_req = session.prepare_save(
    target=@common.SaveTarget::Copy("backup-copy"),
  )
  let copy_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=copy_req.request_seq(),
      doc_id=copy_req.doc_id(),
      source_id=copy_req.source_id(),
      target=copy_req.target(),
      version_id=copy_req.version_id(),
      content_hash=copy_req.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_true(copy_ack is @common.AckResult::StillDirty(..))
  assert_true(session.is_dirty())
  // Wrong target receipt is Ignored.
  let wrong_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v1.request_seq(),
      doc_id=req_v1.doc_id(),
      source_id=req_v1.source_id(),
      target=@common.SaveTarget::Primary("other-file"),
      version_id=req_v1.version_id(),
      content_hash=req_v1.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_true(wrong_ack is @common.AckResult::Ignored(..))
  assert_true(session.is_dirty())
  // Failed / Cancelled / StreamIncomplete on V2 leave V2 dirty.
  let req_v2_fail = session.prepare_save(
    target=@common.SaveTarget::Primary("primary-file"),
  )
  let fail_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v2_fail.request_seq(),
      doc_id=req_v2_fail.doc_id(),
      source_id=req_v2_fail.source_id(),
      target=req_v2_fail.target(),
      version_id=req_v2_fail.version_id(),
      content_hash=req_v2_fail.content_hash(),
      outcome=@common.SaveOutcome::Failed(reason="disk full"),
    ),
  )
  assert_true(fail_ack is @common.AckResult::StillDirty(..))
  let req_v2_cancel = session.prepare_save(
    target=@common.SaveTarget::Primary("primary-file"),
  )
  let cancel_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v2_cancel.request_seq(),
      doc_id=req_v2_cancel.doc_id(),
      source_id=req_v2_cancel.source_id(),
      target=req_v2_cancel.target(),
      version_id=req_v2_cancel.version_id(),
      content_hash=req_v2_cancel.content_hash(),
      outcome=@common.SaveOutcome::Cancelled(reason="aborted"),
    ),
  )
  assert_true(cancel_ack is @common.AckResult::StillDirty(..))
  let req_v2_stream = session.prepare_save(
    target=@common.SaveTarget::Primary("primary-file"),
  )
  let stream_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v2_stream.request_seq(),
      doc_id=req_v2_stream.doc_id(),
      source_id=req_v2_stream.source_id(),
      target=req_v2_stream.target(),
      version_id=req_v2_stream.version_id(),
      content_hash=req_v2_stream.content_hash(),
      outcome=@common.SaveOutcome::StreamIncomplete(
        bytes_written=10,
        total_bytes=req_v2_stream.byte_length(),
      ),
    ),
  )
  assert_true(stream_ack is @common.AckResult::StillDirty(..))
  // Late V1 receipt confirmed does NOT clear V2 dirty state!
  let late_v1_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v1.request_seq(),
      doc_id=req_v1.doc_id(),
      source_id=req_v1.source_id(),
      target=req_v1.target(),
      version_id=req_v1.version_id(),
      content_hash=req_v1.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_true(late_v1_ack is @common.AckResult::StillDirty(..))
  assert_eq(session.last_confirmed_version(), Some(v1))
  assert_true(session.is_dirty())
  // Only Primary V2 Confirmed clears dirty state.
  let req_v2_ok = session.prepare_save(
    target=@common.SaveTarget::Primary("primary-file"),
  )
  let ok_ack = session.acknowledge_save(
    @common.SaveReceipt::new(
      request_seq=req_v2_ok.request_seq(),
      doc_id=req_v2_ok.doc_id(),
      source_id=req_v2_ok.source_id(),
      target=req_v2_ok.target(),
      version_id=req_v2_ok.version_id(),
      content_hash=req_v2_ok.content_hash(),
      outcome=@common.SaveOutcome::Confirmed,
    ),
  )
  assert_eq(ok_ack, @common.AckResult::DirtyCleared)
  assert_false(session.is_dirty())
  assert_eq(session.last_confirmed_version(), Some(v2))
  let tel = session.telemetry()
  assert_true(tel.first_readable_bytes() < tel.editable_bytes())
  assert_eq(tel.storage_api_calls(), 0)
  assert_eq(tel.fs_api_calls(), 0)
  assert_eq(tel.recovery_probe_calls(), 0)
}

///|
test "7. clear_cell preserves style, undo-to-clean serializes 0 XML parts, volatile INDIRECT and signed reject" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  session.clear_cell("Sheet1", "B1")
  assert_eq(session.get_cell("Sheet1", "B1").value, @store.CellValue::Empty)
  assert_eq(session.get_cell("Sheet1", "B1").style_index, Some(1))
  let req = session.prepare_save(target=@common.SaveTarget::Primary("primary"))
  let s1_src = @xml.XmlDocument::parse_bytes(
    read_zip_entry(req.output_bytes(), "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(s1_src.contains("<c r=\"B1\" s=\"1\"/>"))
  // Undo back to clean -> 0 XML parts serialized.
  assert_true(session.undo())
  assert_false(session.is_dirty())
  let clean_req = session.prepare_save(
    target=@common.SaveTarget::Primary("primary"),
  )
  assert_eq(session.last_save_metrics().unwrap().serialized_xml_parts, 0)
  assert_true(clean_req.byte_length() > 0)
  // Volatile INDIRECT formula blocks editing unrelated cells conservatively.
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"
  let s1_vol = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>INDIRECT(\"B1\")</f><v>0</v></c></row></sheetData></worksheet>"
  let vol_zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(s1_vol)),
  ])
  let vol_session = @xlsx.XlsxSession::open_bytes(vol_zip)
  match
    (Ok(vol_session.set_cell_number("Sheet1", "Z9", 1.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected UnsupportedConstruct on volatile INDIRECT workbook")
  }
  assert_false(vol_session.is_dirty())
  // Signed workbook rejects edits and saves.
  let sig_zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    (
      "xl/worksheets/sheet1.xml",
      @utf8.encode(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData/></worksheet>",
      ),
    ),
    ("_xmlsignatures/sig1.xml", @utf8.encode("<sig/>")),
  ])
  let sig_session = @xlsx.XlsxSession::open_bytes(sig_zip)
  match
    (Ok(sig_session.set_cell_number("Sheet1", "A1", 1.0)) catch { e => Err(e) }) {
    Err(@base.PermissionDenied(..)) => ()
    _ => fail("expected PermissionDenied on signed workbook edit")
  }
  assert_false(sig_session.is_dirty())
}

///|
test "8. shared-formula slave blocks its shifted precedent while allowing unrelated edits" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"3\"><c r=\"A3\"><v>1</v></c><c r=\"B3\"><v>10</v></c><c r=\"C3\"><f t=\"shared\" si=\"0\" ref=\"C3:C4\">A3+$B$3</f><v>11</v></c></row><row r=\"4\"><c r=\"A4\"><v>2</v></c><c r=\"C4\"><f t=\"shared\" si=\"0\"/><v>12</v></c></row></sheetData></worksheet>"
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(s1)),
  ])
  let session = @xlsx.XlsxSession::open_bytes(zip)
  // A4 is referenced only by shared-formula slave C4 -> must reject.
  match
    (Ok(session.set_cell_number("Sheet1", "A4", 9.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ =>
      fail("expected UnsupportedConstruct on shared-formula slave precedent A4")
  }
  // B3 is absolute in both master and slave -> must reject.
  match
    (Ok(session.set_cell_number("Sheet1", "B3", 20.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected UnsupportedConstruct on absolute ref B3")
  }
  assert_false(session.is_dirty())
  // Unrelated cell Z9 on same sheet must succeed.
  session.set_cell_number("Sheet1", "Z9", 77.0)
  assert_true(session.is_dirty())
  assert_eq(
    session.get_cell("Sheet1", "Z9").value,
    @store.CellValue::Number(77.0),
  )
}

///|
test "9. failed or cancelled prepare_save does not mutate pre_save_bytes telemetry" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  session.set_cell_number("Sheet1", "E1", 5.0)
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="abort")
  assert_true(
    (Some(
      session.prepare_save(
        target=@common.SaveTarget::Primary("primary"),
        cancel~,
      ),
    ) catch {
      _ => None
    })
    is None,
  )
  assert_eq(session.telemetry().pre_save_bytes(), 0)
  ignore(session.prepare_save(target=@common.SaveTarget::Primary("primary")))
  assert_true(session.telemetry().pre_save_bytes() > 0)
}

///|
test "10. P0-04: chart and pivotCache protect referenced cells while leaving unrelated edits and XML byte-equal" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/><Override PartName=\"/xl/pivotCache/pivotCacheDefinition1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.pivotCacheDefinition+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Data\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Other\" sheetId=\"2\" r:id=\"rId2\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/></Relationships>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c><c r=\"B1\"><v>20</v></c><c r=\"D1\"><v>30</v></c></row><row r=\"2\"><c r=\"A2\"><v>40</v></c><c r=\"B2\"><v>50</v></c></row></sheetData></worksheet>"
  let sheet2 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let chart1_bytes = @utf8.encode(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart><c:plotArea><c:barChart><c:ser><c:val><c:numRef><c:f>Data!$A$1:$A$2</c:f></c:numRef></c:val></c:ser></c:barChart></c:plotArea></c:chart></c:chartSpace>",
  )
  let pivot1_bytes = @utf8.encode(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><pivotCacheDefinition xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><cacheSource type=\"worksheet\"><worksheetSource sheet=\"Data\" ref=\"B1:B2\"/></cacheSource></pivotCacheDefinition>",
  )
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(sheet2)),
    ("xl/charts/chart1.xml", chart1_bytes),
    ("xl/pivotCache/pivotCacheDefinition1.xml", pivot1_bytes),
  ])
  let session = @xlsx.XlsxSession::open_bytes(zip)
  // Read-only access must NOT eagerly parse chart/pivot parts.
  assert_eq(
    session.get_cell("Data", "A1").value,
    @store.CellValue::Number(10.0),
  )
  assert_false(session.parsed_xml_parts().contains("xl/charts/chart1.xml"))
  assert_false(
    session
    .parsed_xml_parts()
    .contains("xl/pivotCache/pivotCacheDefinition1.xml"),
  )
  match
    (Ok(session.set_cell_number("Data", "A1", 99.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("derived_cache_recalc_not_delivered"))
    _ => fail("expected chart derived_cache_recalc_not_delivered rejection")
  }
  match
    (Ok(session.set_cell_number("Data", "B2", 99.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("derived_cache_recalc_not_delivered"))
    _ =>
      fail("expected pivotCache derived_cache_recalc_not_delivered rejection")
  }
  assert_false(session.is_dirty())
  session.set_cell_number("Data", "D1", 77.0)
  session.set_cell_number("Other", "A1", 5.0)
  let req = session.prepare_save(target=@common.SaveTarget::Primary("primary"))
  let saved = req.output_bytes()
  assert_eq(read_zip_entry(saved, "xl/charts/chart1.xml"), chart1_bytes)
  assert_eq(
    read_zip_entry(saved, "xl/pivotCache/pivotCacheDefinition1.xml"),
    pivot1_bytes,
  )
}

///|
test "11. P0-05 & P0-06: <extLst> preservation and merged non-master rejection end-to-end" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>"
  let sst = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" count=\"0\" uniqueCount=\"0\"/>"
  let ext_xml = "<extLst><ext uri=\"{EXT-KEEP}\"><vendor:meta>KEEP_ME</vendor:meta></ext></extLst>"
  let sheet1 = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:vendor=\"https://example.com/vendor\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v>\{ext_xml}</c><c r=\"B1\"/></row></sheetData><mergeCells count=\"1\"><mergeCell ref=\"A1:B1\"/></mergeCells></worksheet>"
  let zip = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/sharedStrings.xml", @utf8.encode(sst)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(sheet1)),
  ])
  let session = @xlsx.XlsxSession::open_bytes(zip)
  // P0-06: non-master B1 rejected; master A1 allowed.
  match
    (Ok(session.set_cell_number("Sheet1", "B1", 99.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) => {
      assert_true(reason.contains("merged_cell_non_master"))
      assert_true(reason.contains("A1:B1"))
    }
    _ => fail("expected merged_cell_non_master rejection")
  }
  assert_false(session.is_dirty())
  // P0-05: same-type numeric edit preserves <extLst> verbatim.
  session.set_cell_number("Sheet1", "A1", 77.0)
  let saved_num = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_num = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_num, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_num.contains("<c r=\"A1\"><v>77</v>\{ext_xml}</c>"))
  // P0-05: type-change string edit preserves <extLst> verbatim.
  session.set_cell_string("Sheet1", "A1", "hello")
  let saved_str = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let xml_str = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved_str, "xl/worksheets/sheet1.xml"),
  ).source()
  assert_true(xml_str.contains("<c r=\"A1\" t=\"s\"><v>0</v>\{ext_xml}</c>"))
}

///|
test "12. P1-01: editing Sheet1 leaves plain Sheet2..Sheet5 unloaded and unparsed while catching unloaded-sheet formula" {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet4.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet5.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Sheet2\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"Sheet3\" sheetId=\"3\" r:id=\"rId3\"/><sheet name=\"Sheet4\" sheetId=\"4\" r:id=\"rId4\"/><sheet name=\"Sheet5\" sheetId=\"5\" r:id=\"rId5\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet3.xml\"/><Relationship Id=\"rId4\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet4.xml\"/><Relationship Id=\"rId5\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet5.xml\"/></Relationships>"
  let plain = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>1</v></c></row></sheetData></worksheet>"
  let zip_plain = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet3.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet4.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet5.xml", @utf8.encode(plain)),
  ])
  let s_plain = @xlsx.XlsxSession::open_bytes(zip_plain)
  s_plain.set_cell_number("Sheet1", "A1", 123.0)
  assert_true(s_plain.is_sheet_loaded("Sheet1"))
  let parsed = s_plain.parsed_xml_parts()
  for name in ["Sheet2", "Sheet3", "Sheet4", "Sheet5"] {
    assert_false(s_plain.is_sheet_loaded(name))
  }
  for
    part in [
      "xl/worksheets/sheet2.xml", "xl/worksheets/sheet3.xml", "xl/worksheets/sheet4.xml",
      "xl/worksheets/sheet5.xml",
    ] {
    assert_false(parsed.contains(part))
  }

  // Variant: unloaded Sheet4 has a cross-sheet formula referencing Sheet1!B2.
  let sheet4_formula = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><f>Sheet1!B2</f><v>0</v></c></row></sheetData></worksheet>"
  let zip_formula = make_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("xl/workbook.xml", @utf8.encode(wb)),
    ("xl/_rels/workbook.xml.rels", @utf8.encode(wb_rels)),
    ("xl/worksheets/sheet1.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet2.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet3.xml", @utf8.encode(plain)),
    ("xl/worksheets/sheet4.xml", @utf8.encode(sheet4_formula)),
    ("xl/worksheets/sheet5.xml", @utf8.encode(plain)),
  ])
  let s_f = @xlsx.XlsxSession::open_bytes(zip_formula)
  match (Ok(s_f.set_cell_number("Sheet1", "B2", 42.0)) catch { e => Err(e) }) {
    Err(@base.UnsupportedConstruct(reason~)) =>
      assert_true(reason.contains("formula_recalc_not_delivered"))
    _ => fail("expected unloaded Sheet4 formula rejection on Sheet1!B2")
  }
  assert_false(s_f.is_dirty())
  for name in ["Sheet2", "Sheet3", "Sheet4", "Sheet5"] {
    assert_false(s_f.is_sheet_loaded(name))
  }
  let parsed_f = s_f.parsed_xml_parts()
  for
    part in [
      "xl/worksheets/sheet2.xml", "xl/worksheets/sheet3.xml", "xl/worksheets/sheet4.xml",
      "xl/worksheets/sheet5.xml",
    ] {
    assert_false(parsed_f.contains(part))
  }
}

///|
test "13. P0-03: distinct central-directory origin_digest distinguishes unloaded Sheet2 formula with zero extra open reads" {
  let (zip_plain, _, _, _) = make_fixture_xlsx(extra_cross_sheet_formula=false)
  let (zip_formula, _, _, _) = make_fixture_xlsx(extra_cross_sheet_formula=true)
  // Default open_bytes path (exact Codex P0-03 counterexample).
  let s_plain = @xlsx.XlsxSession::open_bytes(zip_plain)
  let s_formula = @xlsx.XlsxSession::open_bytes(zip_formula)
  let s_plain_copy = @xlsx.XlsxSession::open_bytes(zip_plain)
  assert_false(s_plain.is_sheet_loaded("Sheet1"))
  assert_false(s_plain.is_sheet_loaded("Sheet2"))
  assert_false(s_formula.is_sheet_loaded("Sheet1"))
  assert_false(s_formula.is_sheet_loaded("Sheet2"))
  s_plain.set_cell_number("Sheet1", "B1", 77.0)
  s_formula.set_cell_number("Sheet1", "B1", 77.0)
  s_plain_copy.set_cell_number("Sheet1", "B1", 77.0)
  let r = s_plain.prepare_save(target=@common.SaveTarget::Primary("primary"))
  let q = s_formula.prepare_save(target=@common.SaveTarget::Primary("primary"))
  let r_copy = s_plain_copy.prepare_save(
    target=@common.SaveTarget::Primary("primary"),
  )
  assert_true(r.state_identity() != q.state_identity())
  assert_true(r.content_hash() != q.content_hash())
  assert_eq(r.state_identity(), r_copy.state_identity())
  assert_eq(r.content_hash(), r_copy.content_hash())

  // Verify open_source performs zero extra reads beyond workbook index parsing.
  let src = @archive.ByteSource::from_range(
    source_id="zero-extra-read",
    total_size=zip_formula.length(),
    source_version=1UL,
    current_version=() => 1UL,
    read_at=(offset, length) => zip_formula[offset:offset + length].to_owned(),
  )
  let s_src = @xlsx.XlsxSession::open_source(src)
  assert_eq(src.bytes_read(), s_src.telemetry().first_readable_bytes())
  assert_false(s_src.parsed_xml_parts().contains("xl/worksheets/sheet1.xml"))
  assert_false(s_src.parsed_xml_parts().contains("xl/worksheets/sheet2.xml"))
  assert_false(s_src.parsed_xml_parts().contains("xl/sharedStrings.xml"))
}

///|
test "14. P1: 500-edit undo history preserves lazily hydrated Sheet2 in O(1) and restores Sheet1 cleanly" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  for i in 1..<=500 {
    session.set_cell_number("Sheet1", "E1", i.to_double())
  }
  assert_true(session.is_sheet_loaded("Sheet1"))
  assert_false(session.is_sheet_loaded("Sheet2"))
  assert_eq(
    session.get_cell("Sheet2", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
  assert_true(session.is_sheet_loaded("Sheet2"))
  for _ in 0..<500 {
    assert_true(session.undo())
  }
  assert_false(session.undo())
  assert_false(session.is_dirty())
  assert_eq(session.get_cell("Sheet1", "E1").value, @store.CellValue::Empty)
  assert_true(session.is_sheet_loaded("Sheet2"))
  assert_eq(
    session.get_cell("Sheet2", "A1").value,
    @store.CellValue::Text("SharedLabel"),
  )
}

///|
test "15. P0-02: end-to-end _xHHHH_ round-trip via XlsxSession save and reopen" {
  let (zip, _, _, _) = make_fixture_xlsx()
  let session = @xlsx.XlsxSession::open_bytes(zip)
  session.set_cell_string("Sheet1", "A1", "A_x005F_B")
  session.set_cell_string("Sheet1", "E1", "_x000D_")
  session.set_cell_string("Sheet1", "E2", "A\rB")
  session.set_cell_string("Sheet1", "E3", "A_x005F_x005F_B")
  let saved = session
    .prepare_save(target=@common.SaveTarget::Primary("primary"))
    .output_bytes()
  let sst_xml = @xml.XmlDocument::parse_bytes(
    read_zip_entry(saved, "xl/sharedStrings.xml"),
  ).source()
  assert_true(sst_xml.contains("<si><t>A_x005F_x005F_B</t></si>"))
  assert_true(sst_xml.contains("<si><t>_x005F_x000D_</t></si>"))
  assert_true(sst_xml.contains("<si><t>A_x000D_B</t></si>"))
  assert_true(sst_xml.contains("<si><t>A_x005F_x005F_x005F_x005F_B</t></si>"))
  let reopened = @xlsx.XlsxSession::open_bytes(saved)
  assert_eq(
    reopened.get_cell("Sheet1", "A1").value,
    @store.CellValue::Text("A_x005F_B"),
  )
  assert_eq(
    reopened.get_cell("Sheet1", "E1").value,
    @store.CellValue::Text("_x000D_"),
  )
  assert_eq(
    reopened.get_cell("Sheet1", "E2").value,
    @store.CellValue::Text("A\rB"),
  )
  assert_eq(
    reopened.get_cell("Sheet1", "E3").value,
    @store.CellValue::Text("A_x005F_x005F_B"),
  )
}
