///|
fn crc32(data : Bytes) -> UInt32 {
  let mut crc = 0xffffffffU
  for b in data {
    crc = crc ^ b.to_uint()
    for _ in 0..<8 {
      let mask = if (crc & 1U) != 0U { 0xedb88320U } else { 0U }
      crc = (crc >> 1) ^ mask
    }
  }
  crc ^ 0xffffffffU
}

///|
fn put_u16_le(buf : FixedArray[Byte], offset : Int32, val : Int32) -> Unit {
  buf[offset] = (val & 0xff).to_byte()
  buf[offset + 1] = ((val >> 8) & 0xff).to_byte()
}

///|
fn put_u32_le(buf : FixedArray[Byte], offset : Int32, val : UInt32) -> Unit {
  for i in 0..<4 {
    buf[offset + i] = ((val >> (i * 8)) & 0xffU).to_byte()
  }
}

///|
fn put_i32_le(buf : FixedArray[Byte], offset : Int32, val : Int32) -> Unit {
  put_u32_le(buf, offset, val.reinterpret_as_uint())
}

///|
fn build_stored_zip(entries : Array[(String, Bytes)]) -> Bytes {
  let local_chunks : Array[Bytes] = []
  let central_chunks : Array[Bytes] = []
  let mut offset = 0
  for item in entries {
    let (name, payload) = item
    let name_bytes = @utf8.encode(name)
    let crc = crc32(payload)
    let lh = FixedArray::make(30 + name_bytes.length(), b'\x00')
    put_u32_le(lh, 0, 0x04034b50U)
    put_u16_le(lh, 4, 20)
    put_u16_le(lh, 8, 0)
    put_u32_le(lh, 14, crc)
    put_u32_le(lh, 18, payload.length().reinterpret_as_uint())
    put_u32_le(lh, 22, payload.length().reinterpret_as_uint())
    put_u16_le(lh, 26, name_bytes.length())
    lh.blit_from_bytesview(30, name_bytes[:])
    local_chunks.push(Bytes::from_array(lh))
    local_chunks.push(payload)
    let cd = FixedArray::make(46 + name_bytes.length(), b'\x00')
    put_u32_le(cd, 0, 0x02014b50U)
    put_u16_le(cd, 4, 20)
    put_u16_le(cd, 6, 20)
    put_u16_le(cd, 10, 0)
    put_u32_le(cd, 16, crc)
    put_u32_le(cd, 20, payload.length().reinterpret_as_uint())
    put_u32_le(cd, 24, payload.length().reinterpret_as_uint())
    put_u16_le(cd, 28, name_bytes.length())
    put_i32_le(cd, 42, offset)
    cd.blit_from_bytesview(46, name_bytes[:])
    central_chunks.push(Bytes::from_array(cd))
    offset += lh.length() + payload.length()
  }
  let central_start = offset
  let mut central_size = 0
  for chunk in central_chunks {
    central_size += chunk.length()
  }
  let eocd = FixedArray::make(22, b'\x00')
  put_u32_le(eocd, 0, 0x06054b50U)
  put_u16_le(eocd, 8, entries.length())
  put_u16_le(eocd, 10, entries.length())
  put_u32_le(eocd, 12, central_size.reinterpret_as_uint())
  put_u32_le(eocd, 16, central_start.reinterpret_as_uint())
  let total = central_start + central_size + 22
  let out = FixedArray::make(total, b'\x00')
  let mut pos = 0
  for chunk in local_chunks {
    out.blit_from_bytesview(pos, chunk[:])
    pos += chunk.length()
  }
  for chunk in central_chunks {
    out.blit_from_bytesview(pos, chunk[:])
    pos += chunk.length()
  }
  out.blit_from_bytesview(pos, Bytes::from_array(eocd)[:])
  Bytes::from_array(out)
}

///|
fn rels_xml(targets : Array[(String, String, String)]) -> Bytes {
  let buf = StringBuilder()
  buf.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  for item in targets {
    let (id, kind, target) = item
    buf.write_string(
      "<Relationship Id=\"\{id}\" Type=\"\{kind}\" Target=\"\{target}\"/>",
    )
  }
  buf.write_string("</Relationships>")
  @utf8.encode(buf.to_string())
}

///|
fn content_types_xml(overrides : Array[(String, String)]) -> Bytes {
  let buf = StringBuilder()
  buf.write_string(
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>",
  )
  for item in overrides {
    let (part, ctype) = item
    buf.write_string(
      "<Override PartName=\"\{part}\" ContentType=\"\{ctype}\"/>",
    )
  }
  buf.write_string("</Types>")
  @utf8.encode(buf.to_string())
}

///|
let office_doc_rel : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"

///|
let core_props_rel : String = "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties"

///|
fn make_docx_bytes(padding_bytes~ : Int32 = 0) -> Bytes {
  let entries : Array[(String, Bytes)] = []
  if padding_bytes > 0 {
    entries.push(("word/media/pad.bin", Bytes::make(padding_bytes, b'\x41')))
  }
  entries.push(
    (
      "_rels/.rels",
      rels_xml([
        ("rId1", office_doc_rel, "word/document.xml"),
        ("rId2", core_props_rel, "docProps/core.xml"),
      ]),
    ),
  )
  entries.push(
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
        ),
      ]),
    ),
  )
  entries.push(("word/document.xml", @utf8.encode("<w:document/>")))
  entries.push(
    (
      "docProps/core.xml",
      @utf8.encode(
        "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Bridge Plan</dc:title></cp:coreProperties>",
      ),
    ),
  )
  build_stored_zip(entries)
}

///|
fn make_xlsx_bytes() -> Bytes {
  build_stored_zip([
    ("_rels/.rels", rels_xml([("rId1", office_doc_rel, "xl/workbook.xml")])),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/xl/workbook.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
        ),
      ]),
    ),
    ("xl/workbook.xml", @utf8.encode("<workbook/>")),
  ])
}

///|
fn make_pptx_bytes() -> Bytes {
  build_stored_zip([
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "ppt/presentation.xml")]),
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/ppt/presentation.xml", "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml",
        ),
      ]),
    ),
    ("ppt/presentation.xml", @utf8.encode("<p:presentation/>")),
  ])
}

///|
fn make_conflict_bytes() -> Bytes {
  build_stored_zip([
    (
      "_rels/.rels",
      rels_xml([
        ("rId1", office_doc_rel, "word/document.xml"),
        ("rId2", office_doc_rel, "xl/workbook.xml"),
      ]),
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
        ),
        (
          "/xl/workbook.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
        ),
      ]),
    ),
    ("word/document.xml", @utf8.encode("<w:document/>")),
    ("xl/workbook.xml", @utf8.encode("<workbook/>")),
  ])
}

///|
fn make_pdf_bytes(padding~ : Int32 = 0) -> Bytes {
  let body = StringBuilder()
  body.write_string("%PDF-1.7\n")
  for _ in 0..<padding {
    body.write_string("%pad\n")
  }
  let xref_offset = body.to_string().length()
  body.write_string(
    "xref\n0 1\n0000000000 65535 f \ntrailer\n<< /Size 1 /Root 1 0 R >>\nstartxref\n\{xref_offset}\n%%EOF\n",
  )
  @utf8.encode(body.to_string())
}

///|
fn call_json(
  ctx : @inspect.Context,
  req : Json,
  attachments : Array[Bytes],
) -> Json raise {
  let inputs = @common.abi_new_inputs()
  for bytes in attachments {
    inputs.push_owned(bytes)
  }
  let raw = @inspect.call(ctx, req.stringify(), inputs=Some(inputs))
  @json.parse(raw)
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
fn json_field(obj : Json, key : String) -> Json raise {
  guard obj is Object(map) && map.get(key) is Some(value) else {
    fail("missing json field \{key}")
  }
  value
}

///|
test "inspectBytes detects docx xlsx pptx pdf unknown and conflict" {
  let ctx = @inspect.new_context()
  defer @inspect.close(ctx)

  let docx_res = call_json(
    ctx,
    {
      "operation": "inspectBytes",
      "bytes": 0,
      "filename": "report.docx",
      "mime": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    },
    [make_docx_bytes()],
  )
  guard docx_res is { "ok": true, "value": docx_val, .. } else {
    fail("expected ok for docx")
  }
  assert_eq(json_field(docx_val, "format"), ToJson::to_json(@probe.Docx))
  assert_eq(json_field(docx_val, "status"), ToJson::to_json(@probe.Ok))
  assert_eq(json_field(json_field(docx_val, "metadata"), "title"), {
    "value": "Bridge Plan",
    "source": "package-property",
  })

  let xlsx_res = call_json(ctx, { "operation": "inspectBytes", "bytes": 0 }, [
    make_xlsx_bytes(),
  ])
  guard xlsx_res is { "ok": true, "value": xlsx_val, .. } else {
    fail("expected ok for xlsx")
  }
  assert_eq(json_field(xlsx_val, "format"), ToJson::to_json(@probe.Xlsx))
  assert_eq(json_field(xlsx_val, "status"), ToJson::to_json(@probe.Ok))

  let pptx_res = call_json(ctx, { "operation": "inspectBytes", "bytes": 0 }, [
    make_pptx_bytes(),
  ])
  guard pptx_res is { "ok": true, "value": pptx_val, .. } else {
    fail("expected ok for pptx")
  }
  assert_eq(json_field(pptx_val, "format"), ToJson::to_json(@probe.Pptx))
  assert_eq(json_field(pptx_val, "status"), ToJson::to_json(@probe.Ok))

  let pdf_res = call_json(ctx, { "operation": "inspectBytes", "bytes": 0 }, [
    make_pdf_bytes(),
  ])
  guard pdf_res is { "ok": true, "value": pdf_val, .. } else {
    fail("expected ok for pdf")
  }
  assert_eq(json_field(pdf_val, "format"), ToJson::to_json(@probe.Pdf))
  assert_eq(json_field(pdf_val, "status"), ToJson::to_json(@probe.Ok))

  let unknown_res = call_json(
    ctx,
    { "operation": "inspectBytes", "bytes": 0 },
    [b"NOT_AN_OFFICE_FILE_OR_PDF_12345"],
  )
  guard unknown_res is { "ok": true, "value": unknown_val, .. } else {
    fail("expected ok for unknown")
  }
  assert_eq(json_field(unknown_val, "format"), ToJson::to_json(@probe.Unknown))
  assert_eq(
    json_field(unknown_val, "status"),
    ToJson::to_json(@probe.Unsupported),
  )

  let conflict_res = call_json(
    ctx,
    { "operation": "inspectBytes", "bytes": 0 },
    [make_conflict_bytes()],
  )
  guard conflict_res is { "ok": true, "value": conflict_val, .. } else {
    fail("expected ok for conflict")
  }
  assert_eq(json_field(conflict_val, "format"), ToJson::to_json(@probe.Unknown))
  assert_eq(
    json_field(conflict_val, "status"),
    ToJson::to_json(@probe.Conflict),
  )
}

///|
test "ranged inspect reader loops source-range-required and completes Ok" {
  let ctx = @inspect.new_context()
  defer @inspect.close(ctx)

  let source = make_docx_bytes(padding_bytes=2048)
  let start_res = call_json(
    ctx,
    {
      "operation": "startInspectReader",
      "size": source.length().to_double(),
      "filename": "large.docx",
    },
    [],
  )
  assert_eq(start_res, { "ok": true, "value": { "ready": true } })

  let mut steps = 0
  let mut range_supplies = 0
  let mut final_report : Json? = None
  while steps < 32 {
    steps += 1
    let step_res = call_json(ctx, { "operation": "stepInspectReader" }, [])
    match step_res {
      { "ok": true, "value": report, .. } => {
        final_report = Some(report)
        break
      }
      {
        "ok": false,
        "error": { "code": "source-range-required", .. } as err,
        ..
      } => {
        let (off, len) = parse_needed_range(err)
        let slice = source[off.to_int():off.to_int() + len].to_owned()
        let supply_res = call_json(
          ctx,
          {
            "operation": "supplyInspectRange",
            "offset": off.to_double(),
            "bytes": 0,
          },
          [slice],
        )
        assert_eq(supply_res, { "ok": true, "value": { "ok": true } })
        range_supplies += 1
      }
      _ =>
        fail("unexpected stepInspectReader response: \{step_res.stringify()}")
    }
  }
  assert_true(range_supplies >= 2)
  guard final_report is Some(report) else {
    fail("did not finish ranged probe")
  }
  assert_eq(json_field(report, "format"), ToJson::to_json(@probe.Docx))
  assert_eq(json_field(report, "status"), ToJson::to_json(@probe.Ok))

  // Pending state should be cleared after completion.
  let after_res = call_json(ctx, { "operation": "stepInspectReader" }, [])
  guard after_res
    is { "ok": false, "error": { "code": "invalid-operation", .. }, .. } else {
    fail("expected invalid-operation after completion")
  }
}

///|
test "ranged inspect reader supports Incomplete budget, cancel, and close" {
  let ctx = @inspect.new_context()
  let pdf = make_pdf_bytes(padding=300)

  let start_res = call_json(
    ctx,
    {
      "operation": "startInspectReader",
      "size": pdf.length().to_double(),
      "maxRangeRequests": 1,
    },
    [],
  )
  assert_eq(start_res, { "ok": true, "value": { "ready": true } })

  let step1 = call_json(ctx, { "operation": "stepInspectReader" }, [])
  guard step1
    is {
      "ok": false,
      "error": { "code": "source-range-required", .. } as err,
      ..
    } else {
    fail("expected initial source-range-required for PDF")
  }
  let (off, len) = parse_needed_range(err)
  let slice = pdf[off.to_int():off.to_int() + len].to_owned()
  let supply = call_json(
    ctx,
    { "operation": "supplyInspectRange", "offset": off.to_double(), "bytes": 0 },
    [slice],
  )
  assert_eq(supply, { "ok": true, "value": { "ok": true } })

  let step2 = call_json(ctx, { "operation": "stepInspectReader" }, [])
  guard step2 is { "ok": true, "value": incomplete_val, .. } else {
    fail("expected Incomplete report")
  }
  assert_eq(json_field(incomplete_val, "format"), ToJson::to_json(@probe.Pdf))
  assert_eq(
    json_field(incomplete_val, "status"),
    ToJson::to_json(@probe.Incomplete),
  )

  let start2 = call_json(
    ctx,
    { "operation": "startInspectReader", "size": pdf.length().to_double() },
    [],
  )
  assert_eq(start2, { "ok": true, "value": { "ready": true } })
  let cancel_res = call_json(ctx, { "operation": "cancelInspectReader" }, [])
  assert_eq(cancel_res, { "ok": true, "value": { "ok": true } })
  let after_cancel = call_json(ctx, { "operation": "stepInspectReader" }, [])
  guard after_cancel
    is { "ok": false, "error": { "code": "invalid-operation", .. }, .. } else {
    fail("expected invalid-operation after cancel")
  }

  assert_eq(@inspect.take_output(ctx, 0), None)
  @inspect.close(ctx)
  let after_close = call_json(ctx, { "operation": "cancelInspectReader" }, [])
  guard after_close
    is { "ok": false, "error": { "code": "closed-session", .. }, .. } else {
    fail("expected closed-session after close")
  }
}

///|
test "ranged inspect reader A-24 enforces cumulative bytesRead and rangeRequests" {
  let ctx = @inspect.new_context()
  defer @inspect.close(ctx)

  let source = make_docx_bytes(padding_bytes=2048)
  let base_res = call_json(ctx, { "operation": "inspectBytes", "bytes": 0 }, [
    source,
  ])
  guard base_res is { "ok": true, "value": base_val, .. } else {
    fail("expected ok baseline inspectBytes")
  }
  let base_metrics = json_field(base_val, "metrics")
  let base_bytes = json_field(base_metrics, "bytes_read")
  let base_reqs = json_field(base_metrics, "range_requests")

  // Unconstrained ranged run must report exact cumulative metrics matching inspectBytes.
  let _ = call_json(
    ctx,
    { "operation": "startInspectReader", "size": source.length().to_double() },
    [],
  )
  let mut final_report : Json? = None
  for _ in 0..<32 {
    let step_res = call_json(ctx, { "operation": "stepInspectReader" }, [])
    match step_res {
      { "ok": true, "value": report, .. } => {
        final_report = Some(report)
        break
      }
      {
        "ok": false,
        "error": { "code": "source-range-required", .. } as err,
        ..
      } => {
        let (off, len) = parse_needed_range(err)
        let slice = source[off.to_int():off.to_int() + len].to_owned()
        let _ = call_json(
          ctx,
          {
            "operation": "supplyInspectRange",
            "offset": off.to_double(),
            "bytes": 0,
          },
          [slice],
        )
      }
      _ => fail("unexpected step response: \{step_res.stringify()}")
    }
  }
  guard final_report is Some(report) else { fail("expected ranged report") }
  let ranged_metrics = json_field(report, "metrics")
  assert_eq(json_field(ranged_metrics, "bytes_read"), base_bytes)
  assert_eq(json_field(ranged_metrics, "range_requests"), base_reqs)

  // Tight maxRangeRequests (base_reqs - 1) must stop with Incomplete across retries.
  guard base_reqs is Number(req_num, ..) else { fail("expected numeric reqs") }
  let tight_reqs = req_num.to_int() - 1
  let _ = call_json(
    ctx,
    {
      "operation": "startInspectReader",
      "size": source.length().to_double(),
      "maxRangeRequests": tight_reqs,
    },
    [],
  )
  let mut inc_report : Json? = None
  for _ in 0..<32 {
    let step_res = call_json(ctx, { "operation": "stepInspectReader" }, [])
    match step_res {
      { "ok": true, "value": report, .. } => {
        inc_report = Some(report)
        break
      }
      {
        "ok": false,
        "error": { "code": "source-range-required", .. } as err,
        ..
      } => {
        let (off, len) = parse_needed_range(err)
        let slice = source[off.to_int():off.to_int() + len].to_owned()
        let _ = call_json(
          ctx,
          {
            "operation": "supplyInspectRange",
            "offset": off.to_double(),
            "bytes": 0,
          },
          [slice],
        )
      }
      _ => fail("unexpected step response: \{step_res.stringify()}")
    }
  }
  guard inc_report is Some(inc) else { fail("expected Incomplete report") }
  assert_eq(json_field(inc, "status"), ToJson::to_json(@probe.Incomplete))
  assert_eq(
    json_field(json_field(inc, "metrics"), "range_requests"),
    Json(tight_reqs),
  )
}
