///|
/// White-box wire dispatcher tests for P1-05 budget inheritance on `DocxSlot`.

///|
fn wire_docx_ascii(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<s.length() {
    out.push(s.code_unit_at(i).to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn wire_minimal_docx() -> Bytes {
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"
  let rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"
  let doc = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Hello Wire</w:t></w:r></w:p><w:sectPr/></w:body></w:document>"
  @archive.create_zip([
    ("[Content_Types].xml", wire_docx_ascii(ct)),
    ("_rels/.rels", wire_docx_ascii(rels)),
    ("word/document.xml", wire_docx_ascii(doc)),
  ]) catch {
    e => abort("zip failed: \{@common.core_error_message(e)}")
  }
}

///|
fn docx_dispatch_json(
  slot : DocxSlot,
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
fn docx_expect_ok(resp : Map[String, Json]) -> Map[String, Json] {
  guard resp.get("ok") is Some(True) else {
    abort("expected ok: \{Json::object(resp).stringify()}")
  }
  guard resp.get("value") is Some(Object(v)) else {
    abort("expected object value")
  }
  v
}

///|
fn docx_expect_err(resp : Map[String, Json]) -> String {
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
test "P1-05 DOCX wire: session budget inheritance across omitted, empty, partial, and tightening budgets" {
  let cancels = @common.CancelRegistry::new()
  let empty = @common.InputList::new()

  // 1. Session opened with { maxOps: 0 }: omitted, {}, { maxBytes: 10000 }, and { maxOps: 100 } MUST all fail!
  let s0 = DocxSlot::new()
  let in0 = @common.InputList::new()
  in0.push(wire_minimal_docx())
  let open0 = docx_expect_ok(
    docx_dispatch_json(
      s0, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":0}}", in0,
      cancels,
    ),
  )
  guard open0.get("paragraphIds") is Some(Array(pids0)) &&
    pids0.length() > 0 &&
    pids0[0] is String(pid0) else {
    fail("missing paragraphId")
  }
  for
    budget_suffix in [
      "", ",\"budget\":{}", ",\"budget\":{\"maxBytes\":10000}", ",\"budget\":{\"maxOps\":100}",
    ] {
    assert_eq(
      docx_expect_err(
        docx_dispatch_json(
          s0,
          "{\"command\":\"replace_paragraph_text\",\"paragraphId\":\"\{pid0}\",\"text\":\"Blocked\"\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
    assert_eq(
      docx_expect_err(
        docx_dispatch_json(
          s0,
          "{\"command\":\"set_paragraph_style\",\"paragraphId\":\"\{pid0}\",\"styleId\":\"Heading1\"\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
  }
  s0.close()

  // 2. Session opened with { maxOps: 10 }: tightening { maxOps: 0 } fails, {} succeeds!
  let s10 = DocxSlot::new()
  let in10 = @common.InputList::new()
  in10.push(wire_minimal_docx())
  let open10 = docx_expect_ok(
    docx_dispatch_json(
      s10, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":10}}", in10,
      cancels,
    ),
  )
  guard open10.get("paragraphIds") is Some(Array(pids10)) &&
    pids10.length() > 0 &&
    pids10[0] is String(pid10) else {
    fail("missing paragraphId")
  }
  assert_eq(
    docx_expect_err(
      docx_dispatch_json(
        s10,
        "{\"command\":\"replace_paragraph_text\",\"paragraphId\":\"\{pid10}\",\"text\":\"Blocked\",\"budget\":{\"maxOps\":0}}",
        empty,
        cancels,
      ),
    ),
    "ResourceLimit",
  )
  let ok_res = docx_expect_ok(
    docx_dispatch_json(
      s10,
      "{\"command\":\"replace_paragraph_text\",\"paragraphId\":\"\{pid10}\",\"text\":\"Allowed\",\"budget\":{}}",
      empty,
      cancels,
    ),
  )
  assert_eq(ok_res.get("text"), Some(Json::string("Allowed")))
  s10.close()
}
