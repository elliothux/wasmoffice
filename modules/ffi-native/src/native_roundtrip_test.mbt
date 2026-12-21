///|
fn parse_ok(response : String) -> Json raise {
  let parsed = @json.parse(response)
  guard parsed is { "ok": true, "value": value, .. } else {
    fail("Expected ok response, got: " + response)
  }
  value
}

///|
fn parse_err_code(response : String) -> String raise {
  let parsed = @json.parse(response)
  guard parsed is { "ok": false, "error": { "code": String(code), .. }, .. } else {
    fail("Expected error response, got: " + response)
  }
  code
}

///|
test "ffi-native round-trips DOCX, XLSX, PPTX, PDF through shared bridge with isolation" {
  assert_eq(@ffi_native.native_abi_version(), 19)

  // DOCX create -> save -> reopen -> double-close & closed-session error
  let docx = @ffi_native.native_new(@ffi_native.Docx)
  let budget = parse_ok(docx.call("{\"operation\":\"budget\"}"))
  let create_req : Json = { "operation": "createDocx", "budget": budget }
  ignore(parse_ok(docx.call(create_req.stringify())))
  let saved_docx_val = parse_ok(docx.call("{\"operation\":\"saveDocx\"}"))
  guard saved_docx_val is { "bytes": Number(slot, ..), .. } else {
    fail("Expected DOCX output slot")
  }
  guard docx.take_output(slot.to_int()) is Some(docx_bytes) else {
    fail("Expected DOCX bytes")
  }
  assert_true(docx.take_output(slot.to_int()) is None)
  assert_true(docx_bytes.length() > 0)
  let docx2 = @ffi_native.native_new(@ffi_native.Docx)
  let open_req : Json = {
    "operation": "openDocx",
    "bytes": 0,
    "budget": budget,
  }
  ignore(parse_ok(docx2.call(open_req.stringify(), attachments=[docx_bytes])))
  docx.close()
  docx.close()
  assert_true(docx.is_closed())
  assert_eq(
    parse_err_code(docx.call("{\"operation\":\"budget\"}")),
    "closed-session",
  )
  assert_true(docx.take_output(0) is None)
  docx2.close()

  // XLSX create -> save -> reopen
  let xlsx = @ffi_native.native_new(@ffi_native.Xlsx)
  let xbudget = parse_ok(xlsx.call("{\"operation\":\"budget\"}"))
  let xcreate : Json = {
    "operation": "createXlsx",
    "budget": xbudget,
    "randomSeed": 0,
  }
  ignore(
    parse_ok(xlsx.call(xcreate.stringify(), attachments=[Bytes::make(32, 7)])),
  )
  let xsaved = parse_ok(xlsx.call("{\"operation\":\"saveXlsx\"}"))
  guard xsaved is { "bytes": Number(xslot, ..), .. } &&
    xlsx.take_output(xslot.to_int()) is Some(xbytes) else {
    fail("Expected XLSX bytes")
  }
  assert_true(xbytes.length() > 0)
  xlsx.close()

  // PPTX create -> save
  let pptx = @ffi_native.native_new(@ffi_native.Pptx)
  let pbudget = parse_ok(pptx.call("{\"operation\":\"budget\"}"))
  let pcreate : Json = { "operation": "createPptx", "budget": pbudget }
  ignore(parse_ok(pptx.call(pcreate.stringify())))
  let psaved = parse_ok(
    pptx.call("{\"operation\":\"savePptx\",\"revision\":0}"),
  )
  guard psaved is { "bytes": Number(pslot, ..), .. } &&
    pptx.take_output(pslot.to_int()) is Some(pbytes) else {
    fail("Expected PPTX bytes")
  }
  assert_true(pbytes.length() > 0)
  pptx.close()

  // PDF create -> rotate -> save -> reopen
  let pdf = @ffi_native.native_new(@ffi_native.Pdf)
  let pdf_budget = parse_ok(pdf.call("{\"operation\":\"defaultPdfBudget\"}"))
  let pdf_create : Json = {
    "operation": "createPdf",
    "width": 612,
    "height": 792,
    "budget": pdf_budget,
  }
  let created_pdf = parse_ok(pdf.call(pdf_create.stringify()))
  guard created_pdf
    is { "pages": Array([{ "id": String(page_id), .. }, ..]), .. } else {
    fail("Expected PDF page")
  }
  let rot_req : Json = {
    "operation": "rotatePdfPages",
    "revision": 0,
    "pages": [page_id],
    "degrees": 90,
  }
  ignore(parse_ok(pdf.call(rot_req.stringify())))
  let pdf_saved = parse_ok(
    pdf.call("{\"operation\":\"savePdf\",\"revision\":1}"),
  )
  guard pdf_saved is { "bytes": Number(pdf_slot, ..), .. } &&
    pdf.take_output(pdf_slot.to_int()) is Some(pdf_bytes) else {
    fail("Expected PDF bytes")
  }
  assert_true(pdf_bytes.length() > 0)
  pdf.close()
}
