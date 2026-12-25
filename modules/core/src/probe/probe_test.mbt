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
fn build_zip_bytes(entries : Array[(String, Bytes, Bool)]) -> Bytes {
  let local_chunks : Array[Bytes] = []
  let central_chunks : Array[Bytes] = []
  let mut offset = 0
  for item in entries {
    let (name, payload, deflate) = item
    let name_bytes = @utf8.encode(name)
    let crc = @checksum.crc32(payload)
    let compressed = if deflate { @flate.deflate_all(payload) } else { payload }
    let method_code = if deflate { 8 } else { 0 }
    let lh = FixedArray::make(30 + name_bytes.length(), b'\x00')
    put_u32_le(lh, 0, 0x04034b50U)
    put_u16_le(lh, 4, 20)
    put_u16_le(lh, 8, method_code)
    put_u32_le(lh, 14, crc)
    put_u32_le(lh, 18, compressed.length().reinterpret_as_uint())
    put_u32_le(lh, 22, payload.length().reinterpret_as_uint())
    put_u16_le(lh, 26, name_bytes.length())
    lh.blit_from_bytesview(30, name_bytes[:])
    local_chunks.push(Bytes::from_array(lh))
    local_chunks.push(compressed)
    let cd = FixedArray::make(46 + name_bytes.length(), b'\x00')
    put_u32_le(cd, 0, 0x02014b50U)
    put_u16_le(cd, 4, 20)
    put_u16_le(cd, 6, 20)
    put_u16_le(cd, 10, method_code)
    put_u32_le(cd, 16, crc)
    put_u32_le(cd, 20, compressed.length().reinterpret_as_uint())
    put_u32_le(cd, 24, payload.length().reinterpret_as_uint())
    put_u16_le(cd, 28, name_bytes.length())
    put_i32_le(cd, 42, offset)
    cd.blit_from_bytesview(46, name_bytes[:])
    central_chunks.push(Bytes::from_array(cd))
    offset += lh.length() + compressed.length()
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
let app_props_rel : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties"

///|
fn make_docx_bytes(
  macro_enabled~ : Bool = false,
  with_props~ : Bool = true,
) -> Bytes {
  let ct = if macro_enabled {
    "application/vnd.ms-word.document.macroEnabled.main+xml"
  } else {
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
  }
  let rels = [("rId1", office_doc_rel, "word/document.xml")]
  if with_props {
    rels.push(("rId2", core_props_rel, "docProps/core.xml"))
    rels.push(("rId3", app_props_rel, "docProps/app.xml"))
  }
  let entries : Array[(String, Bytes, Bool)] = [
    ("_rels/.rels", rels_xml(rels), true),
    (
      "[Content_Types].xml",
      content_types_xml([("/word/document.xml", ct)]),
      true,
    ),
    ("word/document.xml", @utf8.encode("<w:document/>"), true),
  ]
  if with_props {
    entries.push(
      (
        "docProps/core.xml",
        @utf8.encode(
          "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Q4 Plan</dc:title><dc:creator>Alice</dc:creator></cp:coreProperties>",
        ),
        true,
      ),
    )
    entries.push(
      (
        "docProps/app.xml",
        @utf8.encode(
          "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>GenOffice</Application><Pages>12</Pages></Properties>",
        ),
        true,
      ),
    )
  }
  build_zip_bytes(entries)
}

///|
fn make_xlsx_bytes() -> Bytes {
  build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "xl/workbook.xml")]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/xl/workbook.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml",
        ),
      ]),
      true,
    ),
    ("xl/workbook.xml", @utf8.encode("<workbook/>"), true),
  ])
}

///|
fn make_pptx_bytes() -> Bytes {
  build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([
        ("rId1", office_doc_rel, "ppt/presentation.xml"),
        ("rId2", app_props_rel, "docProps/app.xml"),
      ]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/ppt/presentation.xml", "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml",
        ),
      ]),
      true,
    ),
    ("ppt/presentation.xml", @utf8.encode("<p:presentation/>"), true),
    (
      "docProps/app.xml",
      @utf8.encode(
        "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Slides>7</Slides></Properties>",
      ),
      true,
    ),
  ])
}

///|
fn make_pdf_bytes(encrypted~ : Bool = false, padding~ : Int32 = 0) -> Bytes {
  let body = StringBuilder()
  body.write_string("%PDF-1.7\n")
  for _ in 0..<padding {
    body.write_string("%pad\n")
  }
  let xref_offset = body.to_string().length()
  body.write_string(
    "xref\n0 1\n0000000000 65535 f \ntrailer\n<< /Size 1 /Root 1 0 R ",
  )
  if encrypted {
    body.write_string("/Encrypt 2 0 R ")
  }
  body.write_string(">>\nstartxref\n\{xref_offset}\n%%EOF\n")
  @utf8.encode(body.to_string())
}

///|
fn write_ole_entry_name(
  buf : FixedArray[Byte],
  entry_offset : Int32,
  name : String,
) -> Unit {
  for i = 0; i < name.length(); i = i + 1 {
    put_u16_le(buf, entry_offset + i * 2, name[i].to_int())
  }
  put_u16_le(buf, entry_offset + name.length() * 2, 0)
  put_u16_le(buf, entry_offset + 64, (name.length() + 1) * 2)
}

///|
fn make_ole_v3_bytes(streams : Array[String]) -> Bytes {
  // 4 sectors of 512 bytes: header, sector 0 = FAT, sector 1 = Directory
  let sector_size = 512
  let buf = FixedArray::make(sector_size * 3, b'\x00')
  let sig : Bytes = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"
  buf.blit_from_bytesview(0, sig[:])
  put_u16_le(buf, 26, 3) // version 3
  put_u16_le(buf, 28, 0xfffe)
  put_u16_le(buf, 30, 9) // shift 9 -> 512
  put_u16_le(buf, 32, 6) // mini shift
  put_i32_le(buf, 44, 1) // 1 FAT sector
  put_i32_le(buf, 48, 1) // first dir sector = 1
  put_u32_le(buf, 56, 4096U)
  put_i32_le(buf, 68, -2) // first difat = ENDOFCHAIN
  put_i32_le(buf, 72, 0) // difat count = 0
  put_i32_le(buf, 76, 0) // DIFAT[0] = sector 0
  for i in 1..<109 {
    put_i32_le(buf, 76 + i * 4, -1)
  }
  // FAT sector (sector 0 -> offset 512)
  put_i32_le(buf, 512, -3) // FATSECT
  put_i32_le(buf, 516, -2) // sector 1 (Directory) = ENDOFCHAIN
  for i in 2..<128 {
    put_i32_le(buf, 512 + i * 4, -1)
  }
  // Directory sector (sector 1 -> offset 1024)
  let dir_base = 1024
  write_ole_entry_name(buf, dir_base, "Root Entry")
  buf[dir_base + 66] = b'\x05'
  for i, name in streams {
    let entry_off = dir_base + (i + 1) * 128
    write_ole_entry_name(buf, entry_off, name)
    buf[entry_off + 66] = b'\x02'
    put_i32_le(buf, entry_off + 116, -2)
  }
  Bytes::from_array(buf)
}

///|
test "probe detects docx xlsx pptx pdf and preserves property metadata sources" {
  let docx = @probe.probe_bytes(make_docx_bytes())
  assert_eq(docx.format, @probe.Docx)
  assert_eq(docx.status, @probe.Ok)
  assert_eq(docx.encrypted, Some(false))
  assert_eq(docx.container, "zip")
  assert_eq(
    docx.metadata.title,
    Some({ value: "Q4 Plan", source: "package-property", }),
  )
  assert_eq(
    docx.metadata.author,
    Some({ value: "Alice", source: "package-property", }),
  )
  assert_eq(
    docx.metadata.reported_pages,
    Some({ value: "12", source: "package-property", }),
  )

  let xlsx = @probe.probe_bytes(make_xlsx_bytes())
  assert_eq(xlsx.format, @probe.Xlsx)
  assert_eq(xlsx.status, @probe.Ok)
  assert_eq(xlsx.metadata.title, None)
  assert_eq(xlsx.metadata.reported_pages, None)

  let pptx = @probe.probe_bytes(make_pptx_bytes())
  assert_eq(pptx.format, @probe.Pptx)
  assert_eq(pptx.status, @probe.Ok)
  assert_eq(
    pptx.metadata.reported_slides,
    Some({ value: "7", source: "package-property", }),
  )

  let pdf = @probe.probe_bytes(make_pdf_bytes())
  assert_eq(pdf.format, @probe.Pdf)
  assert_eq(pdf.status, @probe.Ok)
  assert_eq(pdf.encrypted, Some(false))
  assert_eq(pdf.container, "pdf")
  assert_eq(pdf.metadata.reported_pages, None)
}

///|
test "probe detects macro-enabled OOXML preserve-only risk and extension mismatch" {
  let docm = @probe.probe_bytes(
    make_docx_bytes(macro_enabled=true, with_props=false),
    hint={ filename: Some("misnamed.xlsx"), mime: None, },
  )
  assert_eq(docm.format, @probe.Docx)
  assert_eq(docm.status, @probe.Ok)
  assert_true(docm.risks.iter().any(r => r.kind == "preserve-only"))
  assert_true(
    docm.diagnostics.iter().any(d => d.code == "macro-enabled-ignored"),
  )
  assert_true(docm.diagnostics.iter().any(d => d.code == "extension-mismatch"))

  let pdf_wrong_ext = @probe.probe_bytes(make_pdf_bytes(), hint={
    filename: Some("contract.docx"),
    mime: Some("application/pdf"),
  })
  assert_eq(pdf_wrong_ext.format, @probe.Pdf)
  assert_true(
    pdf_wrong_ext.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )
}

///|
test "probe detects conflicting dual main parts and disguised non-ooxml zip" {
  let dual_rels = build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([
        ("rId1", office_doc_rel, "word/document.xml"),
        ("rId2", office_doc_rel, "xl/workbook.xml"),
      ]),
      true,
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
      true,
    ),
    ("word/document.xml", @utf8.encode("<w:document/>"), true),
    ("xl/workbook.xml", @utf8.encode("<workbook/>"), true),
  ])
  let r1 = @probe.probe_bytes(dual_rels)
  assert_eq(r1.format, @probe.Unknown)
  assert_eq(r1.status, @probe.Conflict)
  assert_true(r1.diagnostics.iter().any(d => d.code == "multiple-main-parts"))

  let dual_ct = build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "word/document.xml")]),
      true,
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
      true,
    ),
    ("word/document.xml", @utf8.encode("<w:document/>"), true),
    ("xl/workbook.xml", @utf8.encode("<workbook/>"), true),
  ])
  let r2 = @probe.probe_bytes(dual_ct)
  assert_eq(r2.format, @probe.Unknown)
  assert_eq(r2.status, @probe.Conflict)

  let disguised_zip = build_zip_bytes([
    ("readme.txt", @utf8.encode("hello world"), false),
  ])
  let r3 = @probe.probe_bytes(disguised_zip, hint={
    filename: Some("fake.docx"),
    mime: None,
  })
  assert_eq(r3.format, @probe.Unknown)
  assert_eq(r3.status, @probe.Unsupported)
  assert_true(r3.diagnostics.iter().any(d => d.code == "non-ooxml-zip"))
  assert_true(r3.diagnostics.iter().any(d => d.code == "extension-mismatch"))
}

///|
test "probe detects empty unknown truncated zip and truncated pdf" {
  let empty = @probe.probe_bytes(b"")
  assert_eq(empty.format, @probe.Unknown)
  assert_eq(empty.status, @probe.Corrupt)
  assert_true(empty.diagnostics.iter().any(d => d.code == "empty-input"))

  let unknown = @probe.probe_bytes(b"HELLO_PLAIN_TEXT_DATA_123456")
  assert_eq(unknown.format, @probe.Unknown)
  assert_eq(unknown.status, @probe.Unsupported)
  assert_true(unknown.diagnostics.iter().any(d => d.code == "unknown-format"))

  let full_zip = make_xlsx_bytes()
  let trunc_zip = @probe.probe_bytes(
    full_zip[:full_zip.length() - 10].to_owned(),
  )
  assert_eq(trunc_zip.format, @probe.Unknown)
  assert_eq(trunc_zip.status, @probe.Corrupt)

  let trunc_pdf = @probe.probe_bytes(
    b"%PDF-1.7\n1 0 obj\n<< /Type /Catalog >>\n",
  )
  assert_eq(trunc_pdf.format, @probe.Pdf)
  assert_eq(trunc_pdf.status, @probe.Corrupt)
}

///|
test "probe detects encrypted pdf encrypted ole and legacy ole" {
  let enc_pdf = @probe.probe_bytes(make_pdf_bytes(encrypted=true))
  assert_eq(enc_pdf.format, @probe.Pdf)
  assert_eq(enc_pdf.status, @probe.Encrypted)
  assert_eq(enc_pdf.encrypted, Some(true))
  assert_true(enc_pdf.risks.iter().any(r => r.kind == "write-blocked"))

  let enc_ole = @probe.probe_bytes(
    make_ole_v3_bytes(["EncryptionInfo", "EncryptedPackage"]),
  )
  assert_eq(enc_ole.format, @probe.Unknown)
  assert_eq(enc_ole.status, @probe.Encrypted)
  assert_eq(enc_ole.encrypted, Some(true))
  assert_true(
    enc_ole.diagnostics.iter().any(d => d.code == "encrypted-office-container"),
  )

  let legacy_ole = @probe.probe_bytes(make_ole_v3_bytes(["WordDocument"]))
  assert_eq(legacy_ole.format, @probe.Doc)
  assert_eq(legacy_ole.status, @probe.Ok)
  assert_eq(legacy_ole.encrypted, Some(false))
  assert_eq(legacy_ole.importer_family, Some("legacy"))
  assert_eq(legacy_ole.target_format, Some("docx"))
  assert_true(
    legacy_ole.diagnostics.iter().any(d => d.code == "legacy-ole-format"),
  )
}

///|
test "probe enforces exact read and request budgets and skips optional props gracefully" {
  // Large enough PDF (> 1024 bytes) so trailer requires a second read
  let pdf = make_pdf_bytes(padding=300)
  let base = @probe.probe_bytes(pdf)
  assert_eq(base.status, @probe.Ok)
  let exact_bytes = base.metrics.bytes_read
  let exact_reqs = base.metrics.range_requests
  assert_true(exact_reqs >= 2)

  let ok_exact = @probe.probe_bytes(pdf, budget={
    max_read_bytes: exact_bytes,
    max_range_requests: exact_reqs,
    max_metadata_inflate_bytes: 262_144,
  })
  assert_eq(ok_exact.status, @probe.Ok)

  let fail_minus_one_byte = @probe.probe_bytes(pdf, budget={
    max_read_bytes: exact_bytes - 1L,
    max_range_requests: exact_reqs,
    max_metadata_inflate_bytes: 262_144,
  })
  assert_eq(fail_minus_one_byte.status, @probe.Incomplete)
  assert_true(fail_minus_one_byte.missing.contains("pdf-trailer"))

  let fail_minus_one_req = @probe.probe_bytes(pdf, budget={
    max_read_bytes: exact_bytes,
    max_range_requests: exact_reqs - 1,
    max_metadata_inflate_bytes: 262_144,
  })
  assert_eq(fail_minus_one_req.status, @probe.Incomplete)

  // Large ZIP (> 1024 bytes) with dummy media entry that must NOT be read
  let big_dummy = Bytes::make(4096, b'\x41')
  let big_docx = build_zip_bytes([
    ("word/media/big.bin", big_dummy, false),
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "word/document.xml")]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
        ),
      ]),
      true,
    ),
    ("word/document.xml", @utf8.encode("<w:document/>"), true),
  ])
  let zip_base = @probe.probe_bytes(big_docx)
  assert_eq(zip_base.format, @probe.Docx)
  assert_eq(zip_base.status, @probe.Ok)
  assert_true(zip_base.metrics.bytes_read < 2500L)

  let zip_fail_req = @probe.probe_bytes(big_docx, budget={
    max_read_bytes: zip_base.metrics.bytes_read,
    max_range_requests: 1,
    max_metadata_inflate_bytes: 262_144,
  })
  assert_eq(zip_fail_req.status, @probe.Incomplete)
  assert_true(zip_fail_req.missing.contains("zip-central-directory"))

  // Tight metadata inflate budget: enough for _rels/.rels + [Content_Types].xml, not docProps/core.xml/app.xml
  let full_docx = make_docx_bytes(with_props=true)
  let full_probe = @probe.probe_bytes(full_docx)
  let tight_limit = full_probe.metrics.metadata_inflated_bytes - 10
  let tight = @probe.probe_bytes(full_docx, budget={
    max_read_bytes: 1_048_576L,
    max_range_requests: 32,
    max_metadata_inflate_bytes: tight_limit,
  })
  assert_eq(tight.format, @probe.Docx)
  assert_eq(tight.status, @probe.Incomplete)
  assert_true(
    tight.missing.contains("docProps/app.xml") ||
    tight.missing.contains("docProps/core.xml"),
  )
  assert_true(
    tight.diagnostics.iter().any(d => d.code == "probe-budget-exceeded"),
  )
}

///|
test "probe A-12 caches inflated entries across retries, A-13 avoids false Encrypt, A-14 prefers offset-0 ZIP" {
  // A-12: ranged probe suspends after first entries; retry reuses cache and reports full inflated bytes
  let docx = make_docx_bytes(with_props=true)
  let full = @probe.probe_bytes(docx)
  let cache = @probe.ProbeCache::new()
  let mut allow_props = false
  let read_at = (offset : Int64, length : Int32) => {
    if !allow_props && offset > 0L && length < 200 {
      @failure.reject(
        "source-range-required",
        "Need props range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    docx[offset.to_int():offset.to_int() + length]
  }
  let mut suspended = false
  try @probe.probe_source(docx.length().to_int64(), read_at, cache~) catch {
    @failure.Failure(code="source-range-required", ..) => suspended = true
    err => raise err
  } noraise {
    _ => ()
  }
  allow_props = true
  let retried = @probe.probe_source(docx.length().to_int64(), read_at, cache~)
  assert_eq(retried.format, @probe.Docx)
  assert_eq(retried.status, @probe.Ok)
  assert_eq(
    retried.metrics.metadata_inflated_bytes,
    full.metrics.metadata_inflated_bytes,
  )
  let _ = suspended

  // A-13: literal /Encrypt text in string, comment, or content stream must NOT trigger Encrypted
  let body = StringBuilder()
  body.write_string("%PDF-1.7\n% /Encrypt 99 0 R\n")
  body.write_string("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
  body.write_string(
    "2 0 obj\n<< /Title (See /Encrypt 5 0 R) /Note <2F456E6372797074> /Val /Encrypt >>\nendobj\n",
  )
  body.write_string(
    "3 0 obj\n<< /Length 26 >>\nstream\nBT (/Encrypt 2 0 R) Tj ET\nendstream\nendobj\n",
  )
  let xref_offset = body.to_string().length()
  body.write_string(
    "xref\n0 4\n0000000000 65535 f \ntrailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n\{xref_offset}\n%%EOF\n",
  )
  let non_enc = @probe.probe_bytes(@utf8.encode(body.to_string()))
  assert_eq(non_enc.format, @probe.Pdf)
  assert_eq(non_enc.status, @probe.Ok)
  assert_eq(non_enc.encrypted, Some(false))

  // Real XRef stream with /Encrypt must still report Encrypted
  let xref_stream = StringBuilder()
  xref_stream.write_string("%PDF-1.7\n")
  let xs_off = xref_stream.to_string().length()
  xref_stream.write_string(
    "5 0 obj\n<< /Type /XRef /Size 6 /Root 1 0 R /Encrypt 4 0 R /Length 0 >>\nstream\n\nendstream\nendobj\nstartxref\n\{xs_off}\n%%EOF\n",
  )
  let enc_xs = @probe.probe_bytes(@utf8.encode(xref_stream.to_string()))
  assert_eq(enc_xs.format, @probe.Pdf)
  assert_eq(enc_xs.status, @probe.Encrypted)
  assert_eq(enc_xs.encrypted, Some(true))

  // A-14: offset-0 ZIP containing "%PDF-" inside the first 1024 bytes must detect as Docx
  let zip_with_pdf_payload = build_zip_bytes([
    ("word/embed.bin", b"%PDF-1.7 fake embedded payload", false),
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "word/document.xml")]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
        ),
      ]),
      true,
    ),
    ("word/document.xml", @utf8.encode("<w:document/>"), true),
  ])
  let detected = @probe.probe_bytes(zip_with_pdf_payload)
  assert_eq(detected.format, @probe.Docx)
  assert_eq(detected.status, @probe.Ok)
}

///|
test "probe_source propagates source-range-required untouched and resumes on retry" {
  let bytes = make_xlsx_bytes()
  let mut ready = false
  let read_at = (offset : Int64, length : Int32) => {
    if !ready {
      @failure.reject(
        "source-range-required",
        "Range needed",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    bytes[offset.to_int():offset.to_int() + length]
  }
  try @probe.probe_source(bytes.length().to_int64(), read_at) catch {
    @failure.Failure(code="source-range-required", ..) => ()
    _ => fail("expected source-range-required")
  } noraise {
    _ => fail("expected source-range-required")
  }
  ready = true
  let report = @probe.probe_source(bytes.length().to_int64(), read_at)
  assert_eq(report.format, @probe.Xlsx)
  assert_eq(report.status, @probe.Ok)
}

///|
fn parse_test_range_len(text : String) -> Int32 {
  let mut acc = 0
  for ch in text {
    acc = acc * 10 + (ch.to_int() - '0'.to_int())
  }
  acc
}

///|
test "probe A-24 preserves cumulative bytes_read and range_requests across retries" {
  let big_dummy = Bytes::make(4096, b'\x41')
  let docx = build_zip_bytes([
    ("word/media/big.bin", big_dummy, false),
    (
      "_rels/.rels",
      rels_xml([
        ("rId1", office_doc_rel, "word/document.xml"),
        ("rId2", core_props_rel, "docProps/core.xml"),
      ]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
        ),
      ]),
      true,
    ),
    ("word/document.xml", @utf8.encode("<w:document/>"), true),
    (
      "docProps/core.xml",
      @utf8.encode(
        "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Cum</dc:title></cp:coreProperties>",
      ),
      true,
    ),
  ])
  let baseline = @probe.probe_bytes(docx)
  assert_eq(baseline.status, @probe.Ok)
  assert_true(baseline.metrics.range_requests >= 3)

  // Fulfill one missing range per retry and assert cumulative metrics match baseline exactly.
  let cache = @probe.ProbeCache::new()
  let available : Set[(Int64, Int32)] = Set([])
  let read_at = (offset : Int64, length : Int32) => {
    if !available.contains((offset, length)) {
      @failure.reject(
        "source-range-required",
        "Need range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    docx[offset.to_int():offset.to_int() + length]
  }
  let mut report : @probe.ProbeReport? = None
  for _ in 0..<24 {
    let mut needed : (Int64, Int32)? = None
    let done = try
      @probe.probe_source(docx.length().to_int64(), read_at, cache~)
    catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), parse_test_range_len(part)))
        None
      }
      err => raise err
    } noraise {
      r => Some(r)
    }
    if done is Some(r) {
      report = Some(r)
      break
    }
    available.insert(needed.unwrap())
  }
  guard report is Some(final_report) else {
    fail("expected final probe report")
  }
  assert_eq(final_report.status, @probe.Ok)
  assert_eq(final_report.metrics.bytes_read, baseline.metrics.bytes_read)
  assert_eq(
    final_report.metrics.range_requests,
    baseline.metrics.range_requests,
  )

  // Tight budget across retries must return Incomplete using cumulative counters.
  let tight_cache = @probe.ProbeCache::new()
  let tight_avail : Set[(Int64, Int32)] = Set([])
  let tight_read = (offset : Int64, length : Int32) => {
    if !tight_avail.contains((offset, length)) {
      @failure.reject(
        "source-range-required",
        "Need range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    docx[offset.to_int():offset.to_int() + length]
  }
  let tight_budget : @probe.ProbeBudget = {
    max_read_bytes: baseline.metrics.bytes_read,
    max_range_requests: baseline.metrics.range_requests - 1,
    max_metadata_inflate_bytes: 262_144,
  }
  let mut tight_report : @probe.ProbeReport? = None
  for _ in 0..<24 {
    let mut needed : (Int64, Int32)? = None
    let done = try
      @probe.probe_source(
        docx.length().to_int64(),
        tight_read,
        budget=tight_budget,
        cache=tight_cache,
      )
    catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), parse_test_range_len(part)))
        None
      }
      err => raise err
    } noraise {
      r => Some(r)
    }
    if done is Some(r) {
      tight_report = Some(r)
      break
    }
    tight_avail.insert(needed.unwrap())
  }
  guard tight_report is Some(inc) else { fail("expected Incomplete report") }
  assert_eq(inc.status, @probe.Incomplete)
  assert_eq(inc.metrics.range_requests, tight_budget.max_range_requests)
}

///|
fn find_capability(
  report : @probe.ProbeReport,
  action : String,
) -> @probe.ProbeCapability? {
  report.capabilities.iter().find_first(c => c.action == action)
}

///|
test "probe detects markdown and html with BOM, CJK, capabilities, and risks" {
  let md_src = "\u{feff}# 标题 Title\n\nVisit https://example.com and `\\\\server\\share`.\n"
  let md = @probe.probe_bytes(@utf8.encode(md_src), hint={
    filename: Some("notes.MD"),
    mime: Some("text/markdown; charset=utf-8"),
  })
  assert_eq(md.format, @probe.Markdown)
  assert_eq(md.format.as_string(), "markdown")
  assert_eq(md.status, @probe.Ok)
  assert_eq(md.encrypted, Some(false))
  assert_eq(md.container, "text")
  assert_eq(find_capability(md, "view").unwrap().status, "limited")
  assert_eq(find_capability(md, "edit").unwrap().status, "limited")
  let md_save = find_capability(md, "save").unwrap()
  assert_eq(md_save.status, "denied")
  assert_eq(md_save.reason, Some("cannot-overwrite-source-format"))
  assert_eq(find_capability(md, "extract").unwrap().status, "limited")
  assert_eq(find_capability(md, "render").unwrap().status, "limited")
  assert_eq(find_capability(md, "export").unwrap().status, "supported")
  assert_true(md.risks.iter().any(r => r.kind == "external-resource"))
  assert_true(!md.risks.iter().any(r => r.kind == "active-content"))

  // Long valid CJK Markdown (> 1024 bytes) crossing the header boundary mid-character
  let long_md = StringBuilder()
  long_md.write_string("# ")
  for _ in 0..<400 {
    long_md.write_string("你好世界")
  }
  long_md.write_string("\n")
  let long_md_bytes = @utf8.encode(long_md.to_string())
  assert_true(long_md_bytes.length() > 1024)
  let long_ok = @probe.probe_bytes(
    long_md_bytes,
    budget={
      max_read_bytes: 1024L,
      max_range_requests: 1,
      max_metadata_inflate_bytes: 262_144,
    },
    hint={ filename: Some("long.markdown"), mime: None, },
  )
  assert_eq(long_ok.format, @probe.Markdown)
  assert_eq(long_ok.status, @probe.Ok)

  // HTML sniff without extension/MIME, with BOM, whitespace, and risks
  let html_src = "\u{feff}  \n<!DocType HTML><html><body><p onclick=\"x()\">中文</p><script>1</script><a href=\"javascript:void(0)\">x</a><img src=\"file:///a.png\"></body></html>"
  let html = @probe.probe_bytes(@utf8.encode(html_src))
  assert_eq(html.format, @probe.Html)
  assert_eq(html.format.as_string(), "html")
  assert_eq(html.status, @probe.Ok)
  assert_eq(find_capability(html, "save").unwrap().status, "denied")
  assert_eq(
    find_capability(html, "save").unwrap().reason,
    Some("cannot-overwrite-source-format"),
  )
  assert_true(html.risks.iter().any(r => r.kind == "active-content"))
  assert_true(html.risks.iter().any(r => r.kind == "external-resource"))

  // Plain HTML tag prefix without doctype and event attribute detection avoids prose false positive
  let html_tag = @probe.probe_bytes(
    @utf8.encode(
      "<HTML lang=\"en\"><body><p>button=1 section=2</p></body></HTML>",
    ),
  )
  assert_eq(html_tag.format, @probe.Html)
  assert_eq(html_tag.status, @probe.Ok)
  assert_true(!html_tag.risks.iter().any(r => r.kind == "active-content"))
}

///|
test "probe rejects invalid UTF-8, binary masquerading, hint conflicts, and ambiguous text" {
  let bad_cases : Array[Bytes] = [
    b"\xc0\xaf", b"\xe4\xb8", b"\xed\xa0\x80", b"\xf4\x90\x80\x80", b"\x80abc",
  ]
  for bad in bad_cases {
    let report = @probe.probe_bytes(bad, hint={
      filename: Some("broken.md"),
      mime: None,
    })
    assert_eq(report.format, @probe.Unknown)
    assert_eq(report.status, @probe.Corrupt)
    assert_true(report.diagnostics.iter().any(d => d.code == "invalid-utf8"))
  }

  let binary_cases : Array[Bytes] = [
    b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR", b"\xff\xd8\xff\xe0hello", b"GIF89a\x01\x00",
    b"\x7fELF\x02\x01\x01", b"abc\x00def",
  ]
  for bin in binary_cases {
    let report = @probe.probe_bytes(bin, hint={
      filename: Some("fake.html"),
      mime: None,
    })
    assert_eq(report.format, @probe.Unknown)
    assert_eq(report.status, @probe.Conflict)
    assert_true(
      report.diagnostics
      .iter()
      .any(d => d.code == "binary-masquerading-as-text"),
    )
  }

  // Binary containers renamed .md / .html must report extension-mismatch
  let zip_as_md = @probe.probe_bytes(make_docx_bytes(), hint={
    filename: Some("doc.md"),
    mime: None,
  })
  assert_eq(zip_as_md.format, @probe.Docx)
  assert_true(
    zip_as_md.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )
  let pdf_as_html = @probe.probe_bytes(make_pdf_bytes(), hint={
    filename: Some("page.html"),
    mime: None,
  })
  assert_eq(pdf_as_html.format, @probe.Pdf)
  assert_true(
    pdf_as_html.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )
  let ole_as_md = @probe.probe_bytes(make_ole_v3_bytes(["WordDocument"]), hint={
    filename: Some("old.md"),
    mime: None,
  })
  assert_true(
    ole_as_md.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )

  // Conflicting extension and MIME hints
  let conflict = @probe.probe_bytes(@utf8.encode("# Hello"), hint={
    filename: Some("note.md"),
    mime: Some("text/html"),
  })
  assert_eq(conflict.format, @probe.Unknown)
  assert_eq(conflict.status, @probe.Conflict)
  assert_true(
    conflict.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )

  // Ambiguous plain text (even Markdown-like) must never auto-detect as Markdown
  let txt = @probe.probe_bytes(
    @utf8.encode("# Heading\n\n| A | B |\n|---|---|\n| 1 | 2 |\n"),
    hint={ filename: Some("readme.txt"), mime: None, },
  )
  assert_eq(txt.format, @probe.Unknown)
  assert_eq(txt.status, @probe.Unsupported)
  assert_true(
    txt.diagnostics.iter().any(d => d.code == "explicit-import-required"),
  )
  let no_ext = @probe.probe_bytes(@utf8.encode("# Plain markdown without hint"))
  assert_eq(no_ext.format, @probe.Unknown)
  assert_eq(no_ext.status, @probe.Unsupported)
  assert_true(
    no_ext.diagnostics.iter().any(d => d.code == "explicit-import-required"),
  )

  // Conflicting binary extension on HTML doctype
  let html_as_docx = @probe.probe_bytes(
    @utf8.encode("<!doctype html><html><body>hi</body></html>"),
    hint={ filename: Some("fake.docx"), mime: None, },
  )
  assert_eq(html_as_docx.format, @probe.Unknown)
  assert_eq(html_as_docx.status, @probe.Conflict)
  assert_true(
    html_as_docx.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )
}
