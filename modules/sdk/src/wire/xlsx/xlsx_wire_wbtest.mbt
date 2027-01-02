///|
/// White-box wire dispatcher tests for P1-05 budget inheritance on `XlsxSlot`.

///|
fn wire_xlsx_ascii(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<s.length() {
    out.push(s.code_unit_at(i).to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn wire_minimal_xlsx() -> Bytes {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
  let wb = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"
  let wb_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>"
  let s1 = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\"><v>10</v></c></row></sheetData></worksheet>"
  @archive.create_zip([
    ("[Content_Types].xml", wire_xlsx_ascii(ct)),
    ("_rels/.rels", wire_xlsx_ascii(root_rels)),
    ("xl/workbook.xml", wire_xlsx_ascii(wb)),
    ("xl/_rels/workbook.xml.rels", wire_xlsx_ascii(wb_rels)),
    ("xl/worksheets/sheet1.xml", wire_xlsx_ascii(s1)),
  ]) catch {
    e => abort("zip failed: \{@common.core_error_message(e)}")
  }
}

///|
fn xlsx_dispatch_json(
  slot : XlsxSlot,
  raw : String,
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> Map[String, Json] {
  let (cmd, obj) = match @common.parse_command_request(raw) {
    Ok(pair) => pair
    Err(msg) => abort("invalid test request: \{msg}")
  }
  let resp = slot.dispatch(cmd, obj, inputs, cancels)
  let parsed = @json.parse(resp) catch { e => abort("bad response json: \{e}") }
  guard parsed is Object(m) else { abort("response root not object") }
  m
}

///|
fn xlsx_expect_ok(resp : Map[String, Json]) -> Map[String, Json] {
  guard resp.get("ok") is Some(True) else {
    abort("expected ok: \{Json::object(resp).stringify()}")
  }
  guard resp.get("value") is Some(Object(v)) else {
    abort("expected object value")
  }
  v
}

///|
fn xlsx_expect_err(resp : Map[String, Json]) -> String {
  guard resp.get("ok") is Some(False) else {
    abort("expected err: \{Json::object(resp).stringify()}")
  }
  guard resp.get("error") is Some(Object(e)) else {
    abort("expected error object")
  }
  guard e.get("code") is Some(String(c)) else { abort("expected error code") }
  c
}

///|
test "P1-05 XLSX wire: session budget inheritance across omitted, empty, partial, and tightening budgets" {
  let cancels = @common.CancelRegistry::new()
  let empty = @common.InputList::new()

  // 1. Session opened with { maxOps: 0 }: omitted, {}, { maxBytes: 10000 }, and { maxOps: 100 } MUST all fail!
  let s0 = XlsxSlot::new()
  let in0 = @common.InputList::new()
  in0.push(wire_minimal_xlsx())
  ignore(
    xlsx_expect_ok(
      xlsx_dispatch_json(
        s0, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":0}}", in0,
        cancels,
      ),
    ),
  )
  for
    budget_suffix in [
      "", ",\"budget\":{}", ",\"budget\":{\"maxBytes\":10000}", ",\"budget\":{\"maxOps\":100}",
    ] {
    assert_eq(
      xlsx_expect_err(
        xlsx_dispatch_json(
          s0,
          "{\"command\":\"set_cell_number\",\"sheetName\":\"Sheet1\",\"coord\":\"B1\",\"value\":42\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
    assert_eq(
      xlsx_expect_err(
        xlsx_dispatch_json(
          s0,
          "{\"command\":\"copy_range\",\"srcSheet\":\"Sheet1\",\"srcRange\":\"A1:A1\",\"dstSheet\":\"Sheet1\",\"dstTopLeft\":\"C1\"\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
  }
  s0.close()

  // 2. Session opened with { maxOps: 10 }: tightening { maxOps: 0 } fails, {} succeeds!
  let s10 = XlsxSlot::new()
  let in10 = @common.InputList::new()
  in10.push(wire_minimal_xlsx())
  ignore(
    xlsx_expect_ok(
      xlsx_dispatch_json(
        s10, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":10}}",
        in10, cancels,
      ),
    ),
  )
  assert_eq(
    xlsx_expect_err(
      xlsx_dispatch_json(
        s10, "{\"command\":\"set_cell_number\",\"sheetName\":\"Sheet1\",\"coord\":\"B1\",\"value\":42,\"budget\":{\"maxOps\":0}}",
        empty, cancels,
      ),
    ),
    "ResourceLimit",
  )
  ignore(
    xlsx_expect_ok(
      xlsx_dispatch_json(
        s10, "{\"command\":\"set_cell_number\",\"sheetName\":\"Sheet1\",\"coord\":\"B1\",\"value\":42,\"budget\":{}}",
        empty, cancels,
      ),
    ),
  )
  s10.close()
}
