///|
test "p36 xlsx outline, scope reading, taint closure, and deterministic audit" {
  let s1_xml = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
    "<sheetFormatPr defaultRowHeight=\"15\" defaultColWidth=\"8\"/>" +
    "<sheetData>" +
    "<row r=\"1\" hidden=\"1\"><c r=\"A1\"><v>42</v></c><c r=\"B1\" t=\"inlineStr\"><is><t>SECRET_MARKER</t></is></c></row>" +
    "<row r=\"2\"><c r=\"A2\"><f>A1+1</f><v>43</v></c><c r=\"B2\" t=\"e\"><f>1/0</f><v>#DIV/0!</v></c><c r=\"C2\" t=\"inlineStr\"><is><t>TODO update me</t></is></c><c r=\"D2\"><f>A2*2</f><v>86</v></c></row>" +
    "</sheetData></worksheet>"
  let bytes = wb_p33_p34_build_zip([
    ("xl/worksheets/sheet1.xml", "Main", s1_xml),
  ])
  let budget = @archive.Budget::default()
  let session = Session::open(bytes, budget) catch {
    @failure.Failure(code~, message~, ..) =>
      fail("open failed: \{code}: \{message}")
  }
  defer session.close()

  let outline = session.outline(0)
  guard outline is Object(o_map) else { fail("outline not object") }
  assert_eq(o_map.get("format"), Some(Json("xlsx")))

  // Reject nonexistent range strictly.
  let missing_err = try {
    ignore(
      session.read_scope(
        0,
        sheet_selector=Some("NoSuchSheet"),
        range_text=Some("A1:B2"),
      ),
    )
    false
  } catch {
    @failure.Failure(code="not-found", ..) => true
    _ => false
  }
  assert_true(missing_err)

  // Read scope includes hidden taint closure (A1 hidden -> A2 tainted -> D2 tainted).
  let scope = session.read_scope(
    0,
    sheet_selector=Some("Main"),
    range_text=Some("A1:D2"),
  )
  guard scope is { "items": Array(items), .. } else {
    fail("scope missing items")
  }
  let mut a2_tainted = false
  let mut d2_tainted = false
  let mut b2_tainted = false
  for item in items {
    guard item is Object(im) else { continue }
    let oid = im.get("objectId")
    let tainted = im.get("hiddenTainted") == Some(Json(true))
    if oid == Some(Json("xl/worksheets/sheet1.xml!A2")) {
      a2_tainted = tainted
    } else if oid == Some(Json("xl/worksheets/sheet1.xml!D2")) {
      d2_tainted = tainted
    } else if oid == Some(Json("xl/worksheets/sheet1.xml!B2")) {
      b2_tainted = tainted
    }
  }
  assert_true(a2_tainted)
  assert_true(d2_tainted)
  assert_true(!b2_tainted)

  // Deterministic audit returns identical JSON on repeated calls.
  let audit1 = session.audit(0)
  let audit2 = session.audit(0)
  assert_eq(audit1.stringify(), audit2.stringify())
  guard audit1 is { "findings": Array(findings), .. } else {
    fail("audit missing findings")
  }
  let codes : Array[String] = []
  for f in findings {
    if f is Object(fm) && fm.get("code") is Some(String(c)) {
      codes.push(c)
    }
  }
  assert_true(codes.contains("formula-error"))
  assert_true(codes.contains("placeholder-text"))
}
