///|
fn repeat_payload(pattern : Bytes, count : Int32) -> Bytes {
  let out : Array[Byte] = []
  for _ in 0..<count {
    for b in pattern {
      out.push(b)
    }
  }
  Bytes::from_array(out)
}

///|
fn sample_docx_zip(strict_rels~ : Bool = false) -> Bytes raise @base.CoreError {
  let rel_type = if strict_rels {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"
  }
  let img_rel_type = if strict_rels {
    "http://purl.oclc.org/ooxml/officeDocument/relationships/image"
  } else {
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"
  }
  let content_types = b"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
    b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    b"<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    b"<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    b"<Default Extension=\"bin\" ContentType=\"application/octet-stream\"/>" +
    b"<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>" +
    b"</Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"\{rel_type}\" Target=\"word/document.xml\"/>" +
    "</Relationships>"
  let doc_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdImg\" Type=\"\{img_rel_type}\" Target=\"media/big.bin\"/>" +
    "<Relationship Id=\"rIdExt\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" Target=\"https://example.com\" TargetMode=\"External\"/>" +
    "</Relationships>"
  let doc_xml = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Hello</w:t></w:r></w:p></w:body></w:document>"
  let big_media = repeat_payload(b"\x01\x02\x03\x04\x05\x06\x07\x08", 16384)
  @archive.create_zip_with_compression([
    ("[Content_Types].xml", content_types, @archive.Compression::Deflate),
    ("_rels/.rels", @utf8.encode(root_rels), @archive.Compression::Deflate),
    ("word/document.xml", doc_xml, @archive.Compression::Deflate),
    (
      "word/_rels/document.xml.rels",
      @utf8.encode(doc_rels),
      @archive.Compression::Deflate,
    ),
    ("word/media/big.bin", big_media, @archive.Compression::Store),
  ])
}

///|
test "lazy OPC open parses only metadata and skips large media" {
  let bytes = sample_docx_zip()
  let pkg = @opc.OpcPackage::open_bytes(bytes, source_id="sample.docx")
  assert_eq(pkg.parsed_parts(), ["[Content_Types].xml", "_rels/.rels"])
  assert_true(pkg.bytes_read() < 2048)
  assert_eq(pkg.has_part("WORD/DOCUMENT.XML"), true)
  assert_eq(
    pkg.content_type("word/document.xml"),
    Some(
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml",
    ),
  )
  assert_eq(pkg.is_signed(), false)
  let root_rels = pkg.root_relationships()
  assert_eq(root_rels.length(), 1)
  assert_eq(root_rels[0].target, "word/document.xml")
  // Lazily load part relationships.
  let doc_rels = pkg.relationships_for("word/document.xml")
  assert_eq(doc_rels.length(), 2)
  assert_eq(doc_rels[0].target, "word/media/big.bin")
  assert_eq(doc_rels[1].external, true)
  assert_eq(pkg.parsed_parts(), [
    "[Content_Types].xml", "_rels/.rels", "word/_rels/document.xml.rels",
  ])
  assert_true(pkg.bytes_read() < 4096)
}

///|
test "Strict relationship type is preserved while canonical_kind matches Transitional" {
  let strict_zip = sample_docx_zip(strict_rels=true)
  let pkg = @opc.OpcPackage::open_bytes(strict_zip)
  let root_rels = pkg.root_relationships()
  assert_eq(
    root_rels[0].kind,
    "http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument",
  )
  assert_eq(
    root_rels[0].canonical_kind,
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument",
  )
  let doc_rels = pkg.relationships_for("word/document.xml")
  assert_eq(
    doc_rels[0].canonical_kind,
    "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
  )
}

///|
test "surgical OPC save rewrites only modified part and preserves untouched media raw" {
  let bytes = sample_docx_zip()
  let pkg = @opc.OpcPackage::open_bytes(bytes)
  let media_raw_before = pkg
    .archive()
    .read_raw_entry_bytes("word/media/big.bin")
  let new_doc = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body><w:p><w:r><w:t>Updated</w:t></w:r></w:p></w:body></w:document>"
  let (saved, metrics) = pkg.save_with_updates([
    @opc.PartUpdate::SetPart(
      name="word/document.xml",
      bytes=new_doc,
      content_type=None,
    ),
  ])
  assert_eq(metrics.rewritten_parts, 1)
  assert_eq(metrics.passthrough_parts, 4)
  assert_eq(metrics.deleted_parts, 0)
  let reopened = @opc.OpcPackage::open_bytes(saved)
  assert_eq(
    reopened.read_xml("word/document.xml").root().local_name,
    "document",
  )
  assert_eq(reopened.read_part("word/document.xml"), new_doc)
  assert_eq(
    reopened.archive().read_raw_entry_bytes("word/media/big.bin"),
    media_raw_before,
  )
  // Adding a part with explicit content type patches [Content_Types].xml cleanly.
  let (with_extra, m2) = reopened.save_with_updates([
    @opc.PartUpdate::SetPart(
      name="customXml/item1.custom",
      bytes=b"<item/>",
      content_type=Some("application/vnd.custom+xml"),
    ),
  ])
  assert_eq(m2.rewritten_parts, 2)
  let r2 = @opc.OpcPackage::open_bytes(with_extra)
  assert_eq(
    r2.content_type("customXml/item1.custom"),
    Some("application/vnd.custom+xml"),
  )
}

///|
test "OPC pre-save rejects dangling relationships, missing content types, signed packages, and drift" {
  let bytes = sample_docx_zip()
  let pkg = @opc.OpcPackage::open_bytes(bytes)
  // Dangling relationship in modified .rels.
  let bad_rels = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    b"<Relationship Id=\"rIdMissing\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"media/missing.png\"/>" +
    b"</Relationships>"
  try {
    ignore(
      pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="word/_rels/document.xml.rels",
          bytes=bad_rels,
          content_type=None,
        ),
      ]),
    )
    fail("expected dangling relationship rejection")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Deleting a target referenced by an untouched lazily loaded .rels.
  let pkg_del = @opc.OpcPackage::open_bytes(bytes)
  assert_eq(pkg_del.parsed_parts(), ["[Content_Types].xml", "_rels/.rels"])
  try {
    ignore(
      pkg_del.save_with_updates([
        @opc.PartUpdate::DeletePart(name="word/media/big.bin"),
      ]),
    )
    fail("expected dangling relationship rejection on delete")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Missing content type for new extension without explicit content_type.
  try {
    ignore(
      pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="word/extra.unknown",
          bytes=b"x",
          content_type=None,
        ),
      ]),
    )
    fail("expected missing content type rejection")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Invalid URI / traversal / escaped separator.
  for bad_uri in ["../escape.xml", "word/a%2Fb.xml", "word//doc.xml"] {
    try {
      ignore(@opc.validate_part_name(bad_uri))
      fail("expected invalid OPC URI rejection for \{bad_uri}")
    } catch {
      @base.InvalidTarget(..) => ()
      err => fail("unexpected error for \{bad_uri}: \{Repr(err)}")
    }
  }
  // Signed package cannot be modified.
  let signed_zip = @archive.create_zip([
    (
      "[Content_Types].xml", b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"xml\" ContentType=\"application/xml\"/></Types>",
    ),
    ("_xmlsignatures/sig1.xml", b"<sig/>"),
  ])
  let signed_pkg = @opc.OpcPackage::open_bytes(signed_zip)
  assert_eq(signed_pkg.is_signed(), true)
  try {
    ignore(
      signed_pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="doc.xml",
          bytes=b"<a/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected ResourceViolation on signed package")
  } catch {
    @base.ResourceViolation(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  // Source version drift rejected before save.
  let ver : Ref[UInt64] = Ref(5UL)
  let src = @archive.ByteSource::from_range(
    source_id="ver.docx",
    total_size=bytes.length(),
    source_version=5UL,
    current_version=() => ver.val,
    read_at=(off, len) => bytes[off:off + len].to_owned(),
  )
  let ver_pkg = @opc.OpcPackage::open_source(src)
  ver.val = 6UL
  try {
    ignore(
      ver_pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="word/document.xml",
          bytes=b"<a/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected ReplayMismatch")
  } catch {
    @base.ReplayMismatch(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
}

///|
test "OPC package ignores 0-byte directory entries and preserves them on surgical save" {
  let ct = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    b"<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    b"</Types>"
  let zip_bytes = @archive.create_zip_with_compression([
    ("xl/_rels/", b"", @archive.Compression::Store),
    ("xl/worksheets/", b"", @archive.Compression::Store),
    ("[Content_Types].xml", ct, @archive.Compression::Deflate),
    ("xl/workbook.xml", b"<workbook/>", @archive.Compression::Deflate),
  ])
  let pkg = @opc.OpcPackage::open_bytes(zip_bytes)
  assert_eq(pkg.part_names(), ["[Content_Types].xml", "xl/workbook.xml"])
  assert_eq(pkg.has_part("xl/worksheets/"), false)
  let (saved, metrics) = pkg.save_with_updates([
    @opc.PartUpdate::SetPart(
      name="xl/workbook.xml",
      bytes=b"<workbook v=\"2\"/>",
      content_type=None,
    ),
  ])
  assert_eq(metrics.rewritten_parts, 1)
  assert_eq(metrics.passthrough_parts, 3)
  let reopened = @opc.OpcPackage::open_bytes(saved)
  assert_eq(reopened.part_names(), ["[Content_Types].xml", "xl/workbook.xml"])
  assert_eq(
    reopened.archive().entry("xl/worksheets/").unwrap().is_directory,
    true,
  )
  assert_eq(reopened.read_part("xl/workbook.xml"), b"<workbook v=\"2\"/>")
}

///|
fn xlsx_content_types() -> Bytes {
  b"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
  b"<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
  b"<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
  b"<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
  b"<Default Extension=\"bin\" ContentType=\"application/octet-stream\"/>" +
  b"</Types>"
}

///|
fn xlsx_root_rels() -> Bytes {
  b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
  b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
  b"<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/worksheets/sheet1.xml\"/>" +
  b"</Relationships>"
}

///|
test "lazy open skips untouched drawing rels and save without deletion rejects dangling target" {
  let drawing_rels = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    b"<Relationship Id=\"rIdChart\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart9.xml\"/>" +
    b"</Relationships>"
  let zip_bytes = @archive.create_zip_with_compression([
    ("[Content_Types].xml", xlsx_content_types(), @archive.Compression::Deflate),
    ("_rels/.rels", xlsx_root_rels(), @archive.Compression::Deflate),
    ("xl/worksheets/sheet1.xml", b"<worksheet/>", @archive.Compression::Deflate),
    ("xl/drawings/drawing1.xml", b"<drawing/>", @archive.Compression::Deflate),
    (
      "xl/drawings/_rels/drawing1.xml.rels",
      drawing_rels,
      @archive.Compression::Deflate,
    ),
  ])
  let pkg = @opc.OpcPackage::open_bytes(zip_bytes)
  assert_eq(pkg.parsed_parts(), ["[Content_Types].xml", "_rels/.rels"])
  try {
    ignore(
      pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="xl/worksheets/sheet1.xml",
          bytes=b"<worksheet v=\"2\"/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected dangling relationship rejection on save without deletion")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error: \{Repr(err)}")
  }
  assert_eq(pkg.parsed_parts(), [
    "[Content_Types].xml", "_rels/.rels", "xl/drawings/_rels/drawing1.xml.rels",
  ])
  // A retry must still reject because baseline validation did not succeed.
  try {
    ignore(
      pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="xl/worksheets/sheet1.xml",
          bytes=b"<worksheet v=\"3\"/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected repeated dangling relationship rejection")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error on retry: \{Repr(err)}")
  }
}

///|
test "save rejects orphaned non-root rels part and hidden signature relationship" {
  let empty_rels = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>"
  let orphan_zip = @archive.create_zip_with_compression([
    ("[Content_Types].xml", xlsx_content_types(), @archive.Compression::Deflate),
    ("_rels/.rels", xlsx_root_rels(), @archive.Compression::Deflate),
    ("xl/worksheets/sheet1.xml", b"<worksheet/>", @archive.Compression::Deflate),
    (
      "xl/drawings/_rels/ghost.xml.rels",
      empty_rels,
      @archive.Compression::Deflate,
    ),
  ])
  let orphan_pkg = @opc.OpcPackage::open_bytes(orphan_zip)
  assert_eq(orphan_pkg.parsed_parts(), ["[Content_Types].xml", "_rels/.rels"])
  try {
    ignore(
      orphan_pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="xl/worksheets/sheet1.xml",
          bytes=b"<worksheet v=\"2\"/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected orphaned .rels rejection")
  } catch {
    @base.InvalidTarget(..) => ()
    err => fail("unexpected error for orphan .rels: \{Repr(err)}")
  }
  // Hidden signature relationship in an untouched non-root .rels part.
  let sig_rels = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    b"<Relationship Id=\"rIdSig\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/digital-signature/signature\" Target=\"../charts/chart1.xml\"/>" +
    b"</Relationships>"
  let sig_zip = @archive.create_zip_with_compression([
    ("[Content_Types].xml", xlsx_content_types(), @archive.Compression::Deflate),
    ("_rels/.rels", xlsx_root_rels(), @archive.Compression::Deflate),
    ("xl/worksheets/sheet1.xml", b"<worksheet/>", @archive.Compression::Deflate),
    ("xl/drawings/drawing1.xml", b"<drawing/>", @archive.Compression::Deflate),
    ("xl/charts/chart1.xml", b"<chart/>", @archive.Compression::Deflate),
    (
      "xl/drawings/_rels/drawing1.xml.rels",
      sig_rels,
      @archive.Compression::Deflate,
    ),
  ])
  let sig_pkg = @opc.OpcPackage::open_bytes(sig_zip)
  assert_eq(sig_pkg.parsed_parts(), ["[Content_Types].xml", "_rels/.rels"])
  try {
    ignore(
      sig_pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="xl/worksheets/sheet1.xml",
          bytes=b"<worksheet v=\"2\"/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected ResourceViolation for hidden non-root signature rel")
  } catch {
    @base.ResourceViolation(..) => ()
    err => fail("unexpected error for hidden sig rel: \{Repr(err)}")
  }
  // Pre-loading the signed non-root .rels into cache must still be rejected on save.
  let cached_sig_pkg = @opc.OpcPackage::open_bytes(sig_zip)
  ignore(cached_sig_pkg.relationships_for("xl/drawings/drawing1.xml"))
  try {
    ignore(
      cached_sig_pkg.save_with_updates([
        @opc.PartUpdate::SetPart(
          name="xl/worksheets/sheet1.xml",
          bytes=b"<worksheet v=\"2\"/>",
          content_type=None,
        ),
      ]),
    )
    fail("expected ResourceViolation for cached non-root signature rel")
  } catch {
    @base.ResourceViolation(..) => ()
    err => fail("unexpected error for cached sig rel: \{Repr(err)}")
  }
}

///|
test "valid multi-part package opens lazily, validates rels once, and reuses cache on second save" {
  let drawing_rels = b"<?xml version=\"1.0\" encoding=\"UTF-8\"?>" +
    b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    b"<Relationship Id=\"rIdChart\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/>" +
    b"<Relationship Id=\"rIdMedia\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/blob.bin\"/>" +
    b"</Relationships>"
  let chart_payload = repeat_payload(b"<chart-data/>", 256)
  let big_media = repeat_payload(b"\x0A\x0B\x0C\x0D\x0E\x0F\x10\x11", 8192)
  let zip_bytes = @archive.create_zip_with_compression([
    ("[Content_Types].xml", xlsx_content_types(), @archive.Compression::Deflate),
    ("_rels/.rels", xlsx_root_rels(), @archive.Compression::Deflate),
    ("xl/worksheets/sheet1.xml", b"<worksheet/>", @archive.Compression::Deflate),
    ("xl/drawings/drawing1.xml", b"<drawing/>", @archive.Compression::Deflate),
    (
      "xl/drawings/_rels/drawing1.xml.rels",
      drawing_rels,
      @archive.Compression::Store,
    ),
    ("xl/charts/chart1.xml", chart_payload, @archive.Compression::Store),
    ("xl/media/blob.bin", big_media, @archive.Compression::Store),
  ])
  let pkg = @opc.OpcPackage::open_bytes(zip_bytes)
  assert_eq(pkg.parsed_parts(), ["[Content_Types].xml", "_rels/.rels"])
  assert_true(pkg.bytes_read() < 2048)
  let (saved1, metrics1) = pkg.save_with_updates([
    @opc.PartUpdate::SetPart(
      name="xl/worksheets/sheet1.xml",
      bytes=b"<worksheet v=\"2\"/>",
      content_type=None,
    ),
  ])
  assert_eq(metrics1.rewritten_parts, 1)
  assert_eq(metrics1.passthrough_parts, 6)
  assert_eq(pkg.parsed_parts(), [
    "[Content_Types].xml", "_rels/.rels", "xl/drawings/_rels/drawing1.xml.rels",
  ])
  // Validation reads only the tiny .rels part; chart and media bytes are copied once by save_surgical.
  assert_true(
    metrics1.bytes_read < zip_bytes.length() + drawing_rels.length() + 1024,
  )
  // Second save reuses cached relationships without re-reading drawing1.xml.rels.
  let (saved2, metrics2) = pkg.save_with_updates([
    @opc.PartUpdate::SetPart(
      name="xl/worksheets/sheet1.xml",
      bytes=b"<worksheet v=\"3\"/>",
      content_type=None,
    ),
  ])
  assert_eq(metrics2.rewritten_parts, 1)
  assert_eq(metrics2.passthrough_parts, 6)
  assert_eq(pkg.parsed_parts(), [
    "[Content_Types].xml", "_rels/.rels", "xl/drawings/_rels/drawing1.xml.rels",
  ])
  assert_true(metrics2.bytes_read < metrics1.bytes_read)
  assert_true(
    metrics1.bytes_read - metrics2.bytes_read >= drawing_rels.length(),
  )
  assert_eq(
    @opc.OpcPackage::open_bytes(saved1).read_part("xl/worksheets/sheet1.xml"),
    b"<worksheet v=\"2\"/>",
  )
  assert_eq(
    @opc.OpcPackage::open_bytes(saved2).read_part("xl/worksheets/sheet1.xml"),
    b"<worksheet v=\"3\"/>",
  )
}
