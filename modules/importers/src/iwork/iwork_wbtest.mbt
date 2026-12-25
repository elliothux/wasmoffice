///|
fn iw_png() -> Bytes {
  b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x02\x00\x00\x00\x00\x00\x00\x00"
}

///|
fn iw_pdf() -> Bytes {
  b"%PDF-1.4\n1 0 obj << /Type /Catalog >> endobj\n%%EOF\n"
}

///|
fn iw_zip(parts : Map[String, Bytes]) -> Bytes raise @failure.Failure {
  let pkg = @archive.Package::create(parts, @archive.Budget::default())
  defer pkg.close()
  pkg.save(Map([]))
}

///|
fn pb_varint(out : Array[Byte], value : UInt64) -> Unit {
  let mut v = value
  while true {
    let chunk = (v & 0x7FUL).to_byte()
    v = v >> 7
    if v == 0UL {
      out.push(chunk)
      break
    } else {
      out.push((chunk.to_int() | 0x80).to_byte())
    }
  }
}

///|
fn pb_field_varint(out : Array[Byte], num : Int32, val : UInt64) -> Unit {
  pb_varint(out, ((num << 3) | 0).to_uint64())
  pb_varint(out, val)
}

///|
fn pb_field_fixed64(out : Array[Byte], num : Int32, val : Double) -> Unit {
  pb_varint(out, ((num << 3) | 1).to_uint64())
  let bits = val.reinterpret_as_uint64()
  for k = 0; k < 8; k = k + 1 {
    out.push(((bits >> (k * 8)) & 0xFFUL).to_byte())
  }
}

///|
fn pb_field_bytes(out : Array[Byte], num : Int32, data : Bytes) -> Unit {
  pb_varint(out, ((num << 3) | 2).to_uint64())
  pb_varint(out, data.length().to_uint64())
  for i = 0; i < data.length(); i = i + 1 {
    out.push(data[i])
  }
}

///|
fn pb_ref(out : Array[Byte], num : Int32, id : UInt64) -> Unit {
  let sub : Array[Byte] = []
  pb_field_varint(sub, 1, id)
  pb_field_bytes(out, num, Bytes::from_array(sub))
}

///|
fn snappy_literal_frame(payload : Bytes) -> Bytes {
  let raw : Array[Byte] = []
  pb_varint(raw, payload.length().to_uint64())
  let mut off = 0
  while off < payload.length() {
    let take = (payload.length() - off).min(60)
    raw.push(((take - 1) << 2).to_byte())
    for k = 0; k < take; k = k + 1 {
      raw.push(payload[off + k])
    }
    off += take
  }
  let frame : Array[Byte] = [
    b'\x00',
    (raw.length() & 0xFF).to_byte(),
    ((raw.length() >> 8) & 0xFF).to_byte(),
    ((raw.length() >> 16) & 0xFF).to_byte(),
  ]
  for b in raw {
    frame.push(b)
  }
  Bytes::from_array(frame)
}

///|
fn push_iwa_object(
  stream : Array[Byte],
  id : UInt64,
  msg_type : Int32,
  payload : Array[Byte],
) -> Unit {
  let mi : Array[Byte] = []
  pb_field_varint(mi, 1, msg_type.to_uint64())
  pb_field_varint(mi, 3, payload.length().to_uint64())
  let info : Array[Byte] = []
  pb_field_varint(info, 1, id)
  pb_field_bytes(info, 2, Bytes::from_array(mi))
  pb_varint(stream, info.length().to_uint64())
  for b in info {
    stream.push(b)
  }
  for b in payload {
    stream.push(b)
  }
}

///|
test "snappy_decompress supports literals and 1-byte copy, and rejects bad offsets" {
  // Uncompressed "abcabcabc" (len 9) via literal "abc" + 1-byte copy len=6 offset=3
  let compressed : Bytes = Bytes::from_array([
    b'\x09', // len = 9
    (2 << 2).to_byte(), // literal len = 3
    b'a',
    b'b',
    b'c',
    (((6 - 4) << 2) | 1).to_byte(), // copy-1, len=6, off hi=0
    b'\x03', // off lo = 3
  ])
  let out = snappy_decompress(
    compressed[:],
    @common.ImportBudget::default(),
    "test.iwa",
  )
  assert_eq(@utf8.decode(out[:]), "abcabcabc")

  // Offset 0 rejected
  let bad : Bytes = Bytes::from_array([b'\x05', b'\x00', b'a', b'\x01', b'\x00'])
  let res : Result[Bytes, @failure.Failure] = Ok(
    snappy_decompress(bad[:], @common.ImportBudget::default(), "bad.iwa"),
  ) catch {
    e => Err(e)
  }
  assert_true(res is Err(_))
}

///|
test "import_pages supports preview-only fallback and semantic IWA + media vs prefer_preview" {
  // Preview-only archive (no IWA)
  let preview_only = iw_zip(Map([("QuickLook/Preview.pdf", iw_pdf())]))
  let p_res = import_pages(preview_only)
  assert_eq(p_res.target_format, "pdf")
  assert_true(p_res.preview_only)
  assert_true(p_res.preview_pdf_bytes is Some(_))

  // Invalid PDF header rejected (neither editable nor valid preview)
  let bad_pdf = iw_zip(Map([("QuickLook/Preview.pdf", b"NOT_A_PDF_FILE")]))
  let bad_res : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_pages(bad_pdf),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_res is Err(_))

  // Editable Pages IWA + Data/photo.png + QuickLook/Preview.pdf
  let meta_stream : Array[Byte] = []
  let dm : Array[Byte] = []
  pb_field_varint(dm, 1, 77UL)
  pb_field_bytes(dm, 5, @utf8.encode("photo.png"))
  let pkg_meta : Array[Byte] = []
  pb_field_bytes(pkg_meta, 3, Bytes::from_array(dm))
  push_iwa_object(meta_stream, 2UL, 11006, pkg_meta)

  let doc_stream : Array[Byte] = []
  let storage : Array[Byte] = []
  pb_field_bytes(storage, 3, @utf8.encode("Pages Story Hello"))
  push_iwa_object(doc_stream, 10UL, 2001, storage)
  let data_ref : Array[Byte] = []
  pb_field_varint(data_ref, 1, 77UL)
  let img_arch : Array[Byte] = []
  pb_field_bytes(img_arch, 2, Bytes::from_array(data_ref))
  push_iwa_object(doc_stream, 20UL, 3005, img_arch)
  let tp_doc : Array[Byte] = []
  pb_ref(tp_doc, 2, 10UL)
  pb_ref(tp_doc, 4, 20UL)
  push_iwa_object(doc_stream, 1UL, 10000, tp_doc)

  let pages = iw_zip(
    Map([
      (
        "Index/Metadata.iwa",
        snappy_literal_frame(Bytes::from_array(meta_stream)),
      ),
      (
        "Index/Document.iwa",
        snappy_literal_frame(Bytes::from_array(doc_stream)),
      ),
      ("Data/photo.png", iw_png()),
      ("QuickLook/Preview.pdf", iw_pdf()),
    ]),
  )
  let sem = import_pages(pages)
  assert_eq(sem.target_format, "docx")
  assert_true(!sem.preview_only)
  assert_true(sem.preview_pdf_bytes is Some(_))
  assert_eq(@probe.probe_bytes(sem.package_bytes).format, @probe.Docx)
  let opc = @opc.Package::open(sem.package_bytes, @archive.Budget::default())
  defer opc.close()
  let xml = @utf8.decode(opc.read("word/document.xml")[:])
  assert_true(xml.contains("Pages Story Hello"))
  assert_true(xml.contains("r:embed=\"img1\""))

  // Explicit prefer_preview returns preview PDF with preview_only=true
  let pref = import_pages(pages, prefer_preview=true)
  assert_eq(pref.target_format, "pdf")
  assert_true(pref.preview_only)
  assert_eq(pref.package_bytes, iw_pdf())
}

///|
test "import_numbers maps each table to a worksheet and preserves source metadata" {
  let stream : Array[Byte] = []
  // Table model 100
  let tm1 : Array[Byte] = []
  let cell1 : Array[Byte] = []
  pb_field_varint(cell1, 1, 0UL)
  pb_field_varint(cell1, 2, 0UL)
  pb_field_bytes(cell1, 3, @utf8.encode("Revenue"))
  pb_field_bytes(tm1, 10, Bytes::from_array(cell1))
  let cell2 : Array[Byte] = []
  pb_field_varint(cell2, 1, 0UL)
  pb_field_varint(cell2, 2, 1UL)
  pb_field_fixed64(cell2, 4, 42.5)
  pb_field_bytes(tm1, 10, Bytes::from_array(cell2))
  push_iwa_object(stream, 100UL, 6001, tm1)
  let ti1 : Array[Byte] = []
  pb_field_bytes(ti1, 1, @utf8.encode("Summary"))
  pb_ref(ti1, 2, 100UL)
  push_iwa_object(stream, 10UL, 6000, ti1)

  // Table model 101
  let tm2 : Array[Byte] = []
  let cell3 : Array[Byte] = []
  pb_field_varint(cell3, 1, 0UL)
  pb_field_varint(cell3, 2, 0UL)
  pb_field_bytes(cell3, 3, @utf8.encode("Notes"))
  pb_field_bytes(tm2, 10, Bytes::from_array(cell3))
  push_iwa_object(stream, 101UL, 6001, tm2)
  let ti2 : Array[Byte] = []
  pb_field_bytes(ti2, 1, @utf8.encode("Details"))
  pb_ref(ti2, 2, 101UL)
  push_iwa_object(stream, 11UL, 6000, ti2)

  // Sheet pointing to both tables
  let sheet : Array[Byte] = []
  pb_field_bytes(sheet, 1, @utf8.encode("Q1"))
  pb_ref(sheet, 2, 10UL)
  pb_ref(sheet, 2, 11UL)
  push_iwa_object(stream, 1UL, 2, sheet)

  let numbers = iw_zip(
    Map([
      ("Index/Document.iwa", snappy_literal_frame(Bytes::from_array(stream))),
    ]),
  )
  let res = import_numbers(numbers) catch {
    @failure.Failure(code~, part~, message~, ..) =>
      fail("import_numbers failed: \{code} (\{part}): \{message}")
  }
  assert_eq(res.target_format, "xlsx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Xlsx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let wb_xml = @utf8.decode(opc.read("xl/workbook.xml")[:])
  assert_true(wb_xml.contains("Q1 - Summary"))
  assert_true(wb_xml.contains("Q1 - Details"))
  assert_true(
    res.diagnostics
    .iter()
    .any(d => d.code == "numbers-table-mapped" && d.part.contains("Summary")),
  )
}

///|
test "import_keynote preserves slide order, shapes, media, and rejects cyclic IWA refs" {
  let meta_stream : Array[Byte] = []
  let dm : Array[Byte] = []
  pb_field_varint(dm, 1, 55UL)
  pb_field_bytes(dm, 5, @utf8.encode("pic.png"))
  let pkg_meta : Array[Byte] = []
  pb_field_bytes(pkg_meta, 3, Bytes::from_array(dm))
  push_iwa_object(meta_stream, 2UL, 11006, pkg_meta)

  let stream : Array[Byte] = []
  let t1 : Array[Byte] = []
  pb_field_bytes(t1, 3, @utf8.encode("Slide Alpha"))
  push_iwa_object(stream, 20UL, 2001, t1)
  let t2 : Array[Byte] = []
  pb_field_bytes(t2, 3, @utf8.encode("Slide Beta"))
  push_iwa_object(stream, 21UL, 2001, t2)
  let dref : Array[Byte] = []
  pb_field_varint(dref, 1, 55UL)
  let img_arch : Array[Byte] = []
  pb_field_bytes(img_arch, 2, Bytes::from_array(dref))
  push_iwa_object(stream, 22UL, 3005, img_arch)
  let s1 : Array[Byte] = []
  pb_ref(s1, 3, 20UL)
  pb_ref(s1, 2, 22UL)
  push_iwa_object(stream, 10UL, 5, s1)
  let s2 : Array[Byte] = []
  pb_ref(s2, 3, 21UL)
  push_iwa_object(stream, 11UL, 5, s2)
  // Reverse order in SlideTree: node_beta -> s2 FIRST, node_alpha -> s1 SECOND
  let n_beta : Array[Byte] = []
  pb_ref(n_beta, 1, 11UL)
  push_iwa_object(stream, 30UL, 4, n_beta)
  let n_alpha : Array[Byte] = []
  pb_ref(n_alpha, 1, 10UL)
  push_iwa_object(stream, 31UL, 4, n_alpha)
  let show : Array[Byte] = []
  pb_ref(show, 1, 30UL)
  pb_ref(show, 1, 31UL)
  push_iwa_object(stream, 1UL, 2, show)

  let key = iw_zip(
    Map([
      (
        "Index/Metadata.iwa",
        snappy_literal_frame(Bytes::from_array(meta_stream)),
      ),
      ("Index/Document.iwa", snappy_literal_frame(Bytes::from_array(stream))),
      ("Data/pic.png", iw_png()),
    ]),
  )
  let res = import_keynote(key)
  assert_eq(res.target_format, "pptx")
  assert_eq(@probe.probe_bytes(res.package_bytes).format, @probe.Pptx)
  let opc = @opc.Package::open(res.package_bytes, @archive.Budget::default())
  defer opc.close()
  let sl1 = @utf8.decode(opc.read("ppt/slides/slide1.xml")[:])
  let sl2 = @utf8.decode(opc.read("ppt/slides/slide2.xml")[:])
  assert_true(sl1.contains("Slide Beta"))
  assert_true(sl2.contains("Slide Alpha"))
  assert_true(sl2.contains("r:embed=\"img1\""))

  // Cyclic reference (1 -> 2 -> 1) rejected
  let cyc : Array[Byte] = []
  let o1 : Array[Byte] = []
  pb_ref(o1, 1, 2UL)
  push_iwa_object(cyc, 1UL, 10000, o1)
  let o2 : Array[Byte] = []
  pb_ref(o2, 1, 1UL)
  push_iwa_object(cyc, 2UL, 10000, o2)
  let cyc_zip = iw_zip(
    Map([("Index/Document.iwa", snappy_literal_frame(Bytes::from_array(cyc)))]),
  )
  let cyc_res : Result[@common.ImportResult, @failure.Failure] = Ok(
    import_pages(cyc_zip),
  ) catch {
    e => Err(e)
  }
  assert_true(cyc_res is Err(_))
}
