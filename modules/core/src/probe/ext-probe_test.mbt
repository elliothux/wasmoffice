///|
fn make_zip_with_attrs(
  entries : Array[(String, Bytes, Int32, UInt32)],
) -> Bytes {
  let local_chunks : Array[Bytes] = []
  let central_chunks : Array[Bytes] = []
  let mut offset = 0
  for item in entries {
    let (name, payload, version_made_by, external_attrs) = item
    let name_bytes = @utf8.encode(name)
    let crc = @checksum.crc32(payload)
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
    put_u16_le(cd, 4, version_made_by)
    put_u16_le(cd, 6, 20)
    put_u16_le(cd, 10, 0)
    put_u32_le(cd, 16, crc)
    put_u32_le(cd, 20, payload.length().reinterpret_as_uint())
    put_u32_le(cd, 24, payload.length().reinterpret_as_uint())
    put_u16_le(cd, 28, name_bytes.length())
    put_u32_le(cd, 38, external_attrs)
    put_i32_le(cd, 42, offset)
    cd.blit_from_bytesview(46, name_bytes[:])
    central_chunks.push(Bytes::from_array(cd))
    offset += lh.length() + payload.length()
  }
  let central_start = offset
  let mut central_size = 0
  for c in central_chunks {
    central_size += c.length()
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
  for c in local_chunks {
    out.blit_from_bytesview(pos, c[:])
    pos += c.length()
  }
  for c in central_chunks {
    out.blit_from_bytesview(pos, c[:])
    pos += c.length()
  }
  out.blit_from_bytesview(pos, Bytes::from_array(eocd)[:])
  Bytes::from_array(out)
}

///|
fn make_odf_bytes(mime : String, encrypted~ : Bool = false) -> Bytes {
  let manifest = if encrypted {
    "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"><manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"\{mime}\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"><manifest:encryption-data/></manifest:file-entry></manifest:manifest>"
  } else {
    "<manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\"><manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"\{mime}\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"/></manifest:manifest>"
  }
  build_zip_bytes([
    ("mimetype", @utf8.encode(mime), false),
    ("META-INF/manifest.xml", @utf8.encode(manifest), true),
    ("content.xml", @utf8.encode("<office:document-content/>"), true),
  ])
}

///|
fn make_ole_with_storage(
  storages : Array[String],
  streams : Array[String],
) -> Bytes {
  let sector_size = 512
  let total_entries = 1 + storages.length() + streams.length()
  let dir_sectors = (total_entries + 3) / 4
  let buf = FixedArray::make((2 + dir_sectors) * sector_size, b'\x00')
  let sig : Bytes = b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"
  buf.blit_from_bytesview(0, sig[:])
  put_u16_le(buf, 26, 3)
  put_u16_le(buf, 28, 0xfffe)
  put_u16_le(buf, 30, 9)
  put_u16_le(buf, 32, 6)
  put_i32_le(buf, 44, 1)
  put_i32_le(buf, 48, 1)
  put_u32_le(buf, 56, 4096U)
  put_i32_le(buf, 68, -2)
  put_i32_le(buf, 72, 0)
  put_i32_le(buf, 76, 0)
  for i in 1..<109 {
    put_i32_le(buf, 76 + i * 4, -1)
  }
  put_i32_le(buf, 512, -3)
  for s in 1..<=dir_sectors {
    put_i32_le(buf, 512 + s * 4, if s == dir_sectors { -2 } else { s + 1 })
  }
  for s in (dir_sectors + 1)..<128 {
    put_i32_le(buf, 512 + s * 4, -1)
  }
  let dir_base = 1024
  write_ole_entry_name(buf, dir_base, "Root Entry")
  buf[dir_base + 66] = b'\x05'
  let mut idx = 1
  for name in storages {
    let off = dir_base + idx * 128
    write_ole_entry_name(buf, off, name)
    buf[off + 66] = b'\x01'
    idx += 1
  }
  for name in streams {
    let off = dir_base + idx * 128
    write_ole_entry_name(buf, off, name)
    buf[off + 66] = b'\x02'
    put_i32_le(buf, off + 116, -2)
    idx += 1
  }
  Bytes::from_array(buf)
}

///|
test "probe detects all ODF, XML package, publication, legacy, and iWork formats" {
  let odf_cases : Array[(String, @probe.ProbeFormat, String, String)] = [
    ("application/vnd.oasis.opendocument.text", @probe.Odt, "odt", "docx"),
    (
      "application/vnd.oasis.opendocument.text-template",
      @probe.Ott,
      "ott",
      "docx",
    ),
    (
      "application/vnd.oasis.opendocument.spreadsheet",
      @probe.Ods,
      "ods",
      "xlsx",
    ),
    (
      "application/vnd.oasis.opendocument.spreadsheet-template",
      @probe.Ots,
      "ots",
      "xlsx",
    ),
    (
      "application/vnd.oasis.opendocument.presentation",
      @probe.Odp,
      "odp",
      "pptx",
    ),
    (
      "application/vnd.oasis.opendocument.presentation-template",
      @probe.Otp,
      "otp",
      "pptx",
    ),
  ]
  for item in odf_cases {
    let (mime, expected_fmt, expected_str, expected_target) = item
    let report = @probe.probe_bytes(make_odf_bytes(mime))
    assert_eq(report.format, expected_fmt)
    assert_eq(report.format.as_string(), expected_str)
    assert_eq(report.status, @probe.Ok)
    assert_eq(report.importer_family, Some("odf"))
    assert_eq(report.target_format, Some(expected_target))
    assert_eq(find_capability(report, "identify").unwrap().status, "supported")
    assert_eq(
      find_capability(report, "semantic-import").unwrap().required_resources,
      ["odf-import.wasm"],
    )
    assert_eq(find_capability(report, "save").unwrap().status, "denied")
  }

  let hwpx = build_zip_bytes([
    ("mimetype", @utf8.encode("application/hwp+zip"), false),
    (
      "Contents/content.hpf",
      @utf8.encode("<opf:package xmlns:opf=\"http://www.idpf.org/2007/opf\"/>"),
      true,
    ),
  ])
  let r_hwpx = @probe.probe_bytes(hwpx)
  assert_eq(r_hwpx.format, @probe.Hwpx)
  assert_eq(r_hwpx.importer_family, Some("xml-packages"))
  assert_eq(r_hwpx.target_format, Some("docx"))

  let vsdx = build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "visio/document.xml")]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        ("/visio/document.xml", "application/vnd.ms-visio.drawing.main+xml"),
      ]),
      true,
    ),
    ("visio/document.xml", @utf8.encode("<VisioDocument/>"), true),
  ])
  let r_vsdx = @probe.probe_bytes(vsdx)
  assert_eq(r_vsdx.format, @probe.Vsdx)
  assert_eq(r_vsdx.importer_family, Some("xml-packages"))
  assert_eq(r_vsdx.target_format, Some("pptx"))

  let xlsb = build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "xl/workbook.bin")]),
      true,
    ),
    (
      "[Content_Types].xml",
      content_types_xml([
        (
          "/xl/workbook.bin", "application/vnd.ms-excel.sheet.binary.macroEnabled.main",
        ),
      ]),
      true,
    ),
    ("xl/workbook.bin", b"\x00\x01\x02", false),
  ])
  let r_xlsb = @probe.probe_bytes(xlsb)
  assert_eq(r_xlsb.format, @probe.Xlsb)
  assert_eq(r_xlsb.importer_family, Some("legacy"))
  assert_eq(r_xlsb.target_format, Some("xlsx"))

  let epub = build_zip_bytes([
    ("mimetype", @utf8.encode("application/epub+zip"), false),
    (
      "META-INF/container.xml",
      @utf8.encode(
        "<container><rootfiles><rootfile full-path=\"OEBPS/content.opf\"/></rootfiles></container>",
      ),
      true,
    ),
    ("OEBPS/content.opf", @utf8.encode("<package/>"), true),
  ])
  let r_epub = @probe.probe_bytes(epub)
  assert_eq(r_epub.format, @probe.Epub)
  assert_eq(r_epub.importer_family, Some("publication"))
  assert_eq(r_epub.target_format, Some("docx"))

  let mhtml = @probe.probe_bytes(
    @utf8.encode(
      "From: a@example.com\r\nMIME-Version: 1.0\r\nContent-Type: multipart/related; boundary=\"b1\"\r\n\r\n--b1\r\n",
    ),
  )
  assert_eq(mhtml.format, @probe.Mhtml)
  assert_eq(mhtml.importer_family, Some("publication"))

  let eml = @probe.probe_bytes(
    @utf8.encode(
      "From: alice@example.com\r\nTo: bob@example.com\r\nSubject: Hi\r\n\r\nHello!",
    ),
  )
  assert_eq(eml.format, @probe.Eml)
  assert_eq(eml.target_format, Some("docx"))

  let rtf = @probe.probe_bytes(@utf8.encode("{\\rtf1\\ansi Hello}"))
  assert_eq(rtf.format, @probe.Rtf)
  assert_eq(rtf.importer_family, Some("legacy"))

  let w2003 = @probe.probe_bytes(
    @utf8.encode(
      "<?xml version=\"1.0\"?><?mso-application progid=\"Word.Document\"?><w:wordDocument xmlns:w=\"http://schemas.microsoft.com/office/word/2003/wordml\"/>",
    ),
  )
  assert_eq(w2003.format, @probe.Word2003Xml)

  let x2003 = @probe.probe_bytes(
    @utf8.encode(
      "<?xml version=\"1.0\"?><?mso-application progid=\"Excel.Sheet\"?><Workbook xmlns=\"urn:schemas-microsoft-com:office:spreadsheet\"/>",
    ),
  )
  assert_eq(x2003.format, @probe.Excel2003Xml)
  assert_eq(x2003.target_format, Some("xlsx"))

  assert_eq(
    @probe.probe_bytes(make_ole_v3_bytes(["Workbook"])).format,
    @probe.Xls,
  )
  assert_eq(
    @probe.probe_bytes(make_ole_v3_bytes(["PowerPoint Document"])).format,
    @probe.Ppt,
  )
  assert_eq(
    @probe.probe_bytes(make_ole_with_storage(["BodyText"], ["FileHeader"])).format,
    @probe.Hwp,
  )
  assert_eq(
    @probe.probe_bytes(make_ole_v3_bytes(["__properties_version1.0"])).format,
    @probe.Msg,
  )

  let pages = build_zip_bytes([
    ("Index/Document.iwa", b"iwa", false),
    ("Index/DocumentStylesheet.iwa", b"css", false),
    ("QuickLook/Preview.pdf", b"%PDF-1.4", false),
  ])
  let r_pages = @probe.probe_bytes(pages)
  assert_eq(r_pages.format, @probe.Pages)
  assert_eq(r_pages.importer_family, Some("iwork"))
  assert_eq(
    find_capability(r_pages, "embedded-preview").unwrap().status,
    "supported",
  )

  let numbers = build_zip_bytes([
    ("Index/Document.iwa", b"iwa", false),
    ("Index/CalculationEngine.iwa", b"calc", false),
  ])
  let r_numbers = @probe.probe_bytes(numbers)
  assert_eq(r_numbers.format, @probe.Numbers)
  assert_eq(
    find_capability(r_numbers, "embedded-preview").unwrap().status,
    "denied",
  )

  let keynote = build_zip_bytes([
    ("Index/Document.iwa", b"iwa", false),
    ("Index/Presentation.iwa", b"pres", false),
  ])
  assert_eq(@probe.probe_bytes(keynote).format, @probe.Keynote)
}

///|
test "probe rejects traversal, duplicates, symlinks, cycles, implicit external refs, and encrypted ODF/EPUB" {
  let traversal = make_zip_with_attrs([("../evil.xml", b"bad", 0, 0U)])
  let r_trav = @probe.probe_bytes(traversal)
  assert_eq(r_trav.status, @probe.Corrupt)
  assert_true(
    r_trav.diagnostics.iter().any(d => d.code == "zip-path-traversal"),
  )

  let dup = make_zip_with_attrs([
    ("content.xml", b"a", 0, 0U),
    ("CONTENT.XML", b"b", 0, 0U),
  ])
  let r_dup = @probe.probe_bytes(dup)
  assert_eq(r_dup.status, @probe.Corrupt)
  assert_true(
    r_dup.diagnostics.iter().any(d => d.code == "duplicate-zip-entry"),
  )

  let symlink = make_zip_with_attrs([
    ("link.txt", b"/etc/passwd", 0x0314, 0o120777U << 16),
  ])
  let r_sym = @probe.probe_bytes(symlink)
  assert_eq(r_sym.status, @probe.Corrupt)
  assert_true(r_sym.diagnostics.iter().any(d => d.code == "zip-symlink-entry"))

  let cyclic = build_zip_bytes([
    ("_rels/.rels", rels_xml([("rId1", office_doc_rel, "_rels/.rels")]), true),
  ])
  let r_cyc = @probe.probe_bytes(cyclic)
  assert_eq(r_cyc.status, @probe.Corrupt)
  assert_true(
    r_cyc.diagnostics.iter().any(d => d.code == "cyclic-relationship"),
  )

  let implicit_ext = build_zip_bytes([
    (
      "_rels/.rels",
      rels_xml([("rId1", office_doc_rel, "https://evil.example/a.xml")]),
      true,
    ),
  ])
  let r_ext = @probe.probe_bytes(implicit_ext)
  assert_eq(r_ext.status, @probe.Corrupt)
  assert_true(
    r_ext.diagnostics.iter().any(d => d.code == "implicit-external-reference"),
  )

  let enc_odf = @probe.probe_bytes(
    make_odf_bytes("application/vnd.oasis.opendocument.text", encrypted=true),
  )
  assert_eq(enc_odf.format, @probe.Odt)
  assert_eq(enc_odf.status, @probe.Encrypted)
  assert_eq(enc_odf.encrypted, Some(true))

  let enc_epub = @probe.probe_bytes(
    build_zip_bytes([
      ("mimetype", @utf8.encode("application/epub+zip"), false),
      (
        "META-INF/encryption.xml",
        @utf8.encode("<encryption><EncryptedData/></encryption>"),
        true,
      ),
    ]),
  )
  assert_eq(enc_epub.format, @probe.Epub)
  assert_eq(enc_epub.status, @probe.Encrypted)
  assert_eq(enc_epub.encrypted, Some(true))

  // Hint conflict on ODT renamed .docx
  let mismatch = @probe.probe_bytes(
    make_odf_bytes("application/vnd.oasis.opendocument.text"),
    hint={ filename: Some("fake.docx"), mime: None, },
  )
  assert_eq(mismatch.format, @probe.Odt)
  assert_true(
    mismatch.diagnostics.iter().any(d => d.code == "extension-mismatch"),
  )

  // Macro storage on legacy DOC emits macro-ignored risk
  let doc_macro = @probe.probe_bytes(
    make_ole_with_storage(["Macros"], ["WordDocument"]),
  )
  assert_eq(doc_macro.format, @probe.Doc)
  assert_true(doc_macro.risks.iter().any(r => r.kind == "macro-ignored"))
}
