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

///|
fn parse_i64_decimal(text : String) -> Int64 raise {
  guard !text.is_empty() else { fail("empty decimal") }
  let mut acc = 0L
  for ch in text {
    guard ch >= '0' && ch <= '9' else { fail("non-digit in decimal") }
    acc = acc * 10L + (ch.to_int() - '0'.to_int()).to_int64()
  }
  acc
}

///|
fn parse_needed_range(error : Json) -> (Int64, Int32) raise {
  guard error is { "part": String(part), "offset": Number(off_num, ..), .. } else {
    fail("missing range error fields")
  }
  let off_i32 = off_num.to_int()
  if off_i32 >= 0 {
    (off_i32.to_int64(), parse_i64_decimal(part).to_int())
  } else {
    guard part.find(":") is Some(colon) else { fail("expected offset:length") }
    let off = parse_i64_decimal(part[:colon].to_owned())
    let len = parse_i64_decimal(part[colon + 1:].to_owned()).to_int()
    (off, len)
  }
}

///|
test "ffi-native supports Inspect bytes, ranged reader, add_font rejection, close, and budget" {
  assert_eq(@ffi_native.native_sdk_version(), "0.0.3")

  // Create real DOCX bytes through the native DOCX handle.
  let docx = @ffi_native.native_new(@ffi_native.Docx)
  let budget = parse_ok(docx.call("{\"operation\":\"budget\"}"))
  let create_req : Json = { "operation": "createDocx", "budget": budget }
  ignore(parse_ok(docx.call(create_req.stringify())))
  let saved = parse_ok(docx.call("{\"operation\":\"saveDocx\"}"))
  guard saved is { "bytes": Number(slot, ..), .. } &&
    docx.take_output(slot.to_int()) is Some(docx_bytes) else {
    fail("Expected DOCX bytes")
  }
  docx.close()

  let inspect = @ffi_native.native_new(@ffi_native.Inspect)
  assert_eq(inspect.format(), @ffi_native.Inspect)

  // Inspect DOCX bytes
  let inspect_req : Json = {
    "operation": "inspectBytes",
    "bytes": 0,
    "filename": "sample.docx",
  }
  let report = parse_ok(
    inspect.call(inspect_req.stringify(), attachments=[docx_bytes]),
  )
  guard report is { "format": String(fmt), "status": String(status), .. } else {
    fail("Expected inspect report fields")
  }
  assert_eq(fmt, "Docx")
  assert_eq(status, "Ok")

  // Inspect unknown bytes using @utf8.encode
  let unknown_report = parse_ok(
    inspect.call("{\"operation\":\"inspectBytes\",\"bytes\":0}", attachments=[
      @utf8.encode("NOT_AN_OFFICE_DOCUMENT"),
    ]),
  )
  guard unknown_report is { "format": String(ufmt), .. } else {
    fail("Expected unknown inspect report")
  }
  assert_eq(ufmt, "Unknown")

  // Ranged inspect reader round-trip
  let start_req : Json = {
    "operation": "startInspectReader",
    "size": docx_bytes.length().to_double(),
    "filename": "ranged.docx",
  }
  assert_eq(parse_ok(inspect.call(start_req.stringify())), { "ready": true })
  let mut steps = 0
  let mut range_supplies = 0
  let mut final_report : Json? = None
  while steps < 32 {
    steps += 1
    let raw = inspect.call("{\"operation\":\"stepInspectReader\"}")
    let parsed = @json.parse(raw)
    match parsed {
      { "ok": true, "value": value, .. } => {
        final_report = Some(value)
        break
      }
      {
        "ok": false,
        "error": { "code": "source-range-required", .. } as err,
        ..
      } => {
        let (off, len) = parse_needed_range(err)
        let slice = docx_bytes[off.to_int():off.to_int() + len].to_owned()
        let supply_req : Json = {
          "operation": "supplyInspectRange",
          "offset": off.to_double(),
          "bytes": 0,
        }
        ignore(
          parse_ok(inspect.call(supply_req.stringify(), attachments=[slice])),
        )
        range_supplies += 1
      }
      _ => fail("Unexpected stepInspectReader response: " + raw)
    }
  }
  assert_true(range_supplies > 0)
  guard final_report
    is Some({ "format": String(rfmt), "status": String(rstatus), .. }) else {
    fail("Expected ranged inspect report")
  }
  assert_eq(rfmt, "Docx")
  assert_eq(rstatus, "Ok")

  // add_font is rejected on Inspect
  assert_eq(
    parse_err_code(inspect.add_font(Bytes::make(16, b'\x00'), "test-font")),
    "invalid-operation",
  )

  // Over-budget attachment rejection (8 * (32 MiB + 1) > 256 MiB)
  let chunk = Bytes::make(33_554_433, b'\x00')
  assert_eq(
    parse_err_code(
      inspect.call("{\"operation\":\"inspectBytes\",\"bytes\":0}", attachments=[
        chunk, chunk, chunk, chunk, chunk, chunk, chunk, chunk,
      ]),
    ),
    "limit-exceeded",
  )

  // Close & closed-session behavior
  inspect.close()
  inspect.close()
  assert_true(inspect.is_closed())
  assert_eq(
    parse_err_code(inspect.call("{\"operation\":\"stepInspectReader\"}")),
    "closed-session",
  )
  assert_eq(
    parse_err_code(inspect.add_font(Bytes::make(16, b'\x00'), "test-font")),
    "closed-session",
  )
  assert_true(inspect.take_output(0) is None)
}
