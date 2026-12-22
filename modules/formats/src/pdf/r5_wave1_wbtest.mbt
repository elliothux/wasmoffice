///|
fn r5_make_pdf(pages : Array[(@syntax.PdfObject, Bytes)]) -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 7)
  doc.set_root(1)
  let kids : Array[@syntax.PdfObject] = []
  let mut next_id = 3
  for page in pages {
    let (img_obj, content) = page
    let page_id = next_id
    let img_id = next_id + 1
    let content_id = next_id + 2
    next_id += 3
    kids.push(@syntax.PdfIndirect(page_id))
    doc.add_object_given_number(img_id, img_obj)
    doc.add_object_given_number(content_id, stream(content, []))
    doc.add_object_given_number(
      page_id,
      dict([
        ("Type", tag("Page")),
        ("Parent", @syntax.PdfIndirect(2)),
        ("MediaBox", pdf_rectangle(0, 0, 1024, 1024)),
        (
          "Resources",
          dict([("XObject", dict([("Im1", @syntax.PdfIndirect(img_id))]))]),
        ),
        ("Contents", @syntax.PdfIndirect(content_id)),
      ]),
    )
  }
  doc.add_object_given_number(
    1,
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
  )
  doc.add_object_given_number(
    2,
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(pages.length())),
      ("Kids", @syntax.PdfArray(kids)),
    ]),
  )
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  @pdflite.pdf_write_document(doc)
}

///|
fn r5_expect_limit_exceeded(
  label : String,
  action : () -> Unit raise,
) -> Unit raise {
  try action() catch {
    @failure.Failure(code="limit-exceeded", ..) => ()
    error => fail("\{label}: expected limit-exceeded, got \{error}")
  } noraise {
    _ => fail("\{label}: expected limit-exceeded")
  }
}

///|
fn r5_expect_missing_image(
  resources : @layout.Images,
  key : String,
) -> Unit raise {
  try ignore(resources.get(key)) catch {
    @failure.Failure(code="missing-image", ..) => ()
    @failure.Failure(code~, message~, ..) =>
      fail("Expected missing-image for \{key}, got \{code}: \{message}")
  } noraise {
    _ => fail("Expected \{key} to not be eagerly decoded in resources")
  }
}

///|
test "R5 A-31 temporary render_target views do not leak decoded Flate images into shared context.images" {
  let pages : Array[(@syntax.PdfObject, Bytes)] = []
  let draw = b"q 1024 0 0 1024 0 0 cm /Im1 Do Q\n"
  for i in 0..<5 {
    let r = (i * 40 + 20).to_byte()
    let g = (i * 30 + 10).to_byte()
    let b = (200 - i * 35).to_byte()
    let rgb = Bytes::makei(1024 * 1024 * 3, idx => {
      match idx % 3 {
        0 => r
        1 => g
        _ => b
      }
    })
    let flate = @flate.pdf_flate_encode(rgb)
    let img = stream(flate, [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(1024)),
      ("Height", @syntax.PdfInteger(1024)),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
      ("ColorSpace", tag("DeviceRGB")),
      ("Filter", tag("FlateDecode")),
    ])
    pages.push((img, draw))
  }
  let pdf = r5_make_pdf(pages)
  let session = PdfSession::open(pdf, PdfBudget::default())
  defer session.close()
  let shared_images = @layout.Images::new()
  // 5 pages * 4 MiB = 20 MiB > 16 MiB @layout.ImageBytes cap.
  for page in 1..<=5 {
    let (meta, scene) = session.render_target(
      page,
      images=shared_images,
      defer_flate_decode=true,
    )
    assert_true(scene.length() >= 28)
    guard meta
      is {
        "layoutId": Number(lid_f, ..),
        "images": [
          {
            "key": String(img_key),
            "width": Number(1024.0, ..),
            "height": Number(1024.0, ..),
            "encoding": String("flate"),
            ..
          },
        ],
        ..
      } else {
      fail("Page \{page}: unexpected render_target meta: \{meta.stringify()}")
    }
    let lid = lid_f.to_int()
    assert_true(session.views[lid].temporary)
    let (kind, rgba, w, h, _) = session.image(lid, img_key, shared_images)
    assert_eq(kind, "rgba")
    assert_eq(w, 1024)
    assert_eq(h, 1024)
    assert_eq(rgba.length(), 4 * 1024 * 1024)
    let i = page - 1
    assert_eq(rgba[0], (i * 40 + 20).to_byte())
    assert_eq(rgba[1], (i * 30 + 10).to_byte())
    assert_eq(rgba[2], (200 - i * 35).to_byte())
    assert_eq(rgba[3], b'\xff')
    // Shared images store must remain untouched for temporary render_target views.
    r5_expect_missing_image(shared_images, img_key)
    session.release_view(lid)
  }
}

///|
test "R5 B-02/B-03 pre-decompress budget check and unified deferred decode for Indexed, 1-bit Gray Flate, and uncompressed RGB" {
  let draw = b"q 1024 0 0 1024 0 0 cm /Im1 Do Q\n"
  let pixels = 1024 * 1024
  let four_mib = 4 * 1024 * 1024

  // (1) 1024x1024 8-bit Indexed Flate (palette: 0 -> red, 1 -> blue)
  let indexed_raw = Bytes::makei(pixels, i => {
    if i == 0 {
      b'\x00'
    } else {
      b'\x01'
    }
  })
  let indexed_flate = @flate.pdf_flate_encode(indexed_raw)
  let indexed_cs : @syntax.PdfObject = @syntax.PdfArray([
    tag("Indexed"),
    tag("DeviceRGB"),
    @syntax.PdfInteger(1),
    @syntax.PdfString(b"\xff\x00\x00\x00\x00\xff"),
  ])
  let indexed_obj = stream(indexed_flate, [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(1024)),
    ("Height", @syntax.PdfInteger(1024)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", indexed_cs),
    ("Filter", tag("FlateDecode")),
  ])
  let indexed_corrupt = stream(b"not-valid-zlib", [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(1024)),
    ("Height", @syntax.PdfInteger(1024)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", indexed_cs),
    ("Filter", tag("FlateDecode")),
  ])

  // (2) 1024x1024 1-bit Gray Flate (first pixel white, rest black)
  let gray_raw = Bytes::makei(pixels / 8, i => {
    if i == 0 {
      b'\x80'
    } else {
      b'\x00'
    }
  })
  let gray_flate = @flate.pdf_flate_encode(gray_raw)
  let gray_obj = stream(gray_flate, [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(1024)),
    ("Height", @syntax.PdfInteger(1024)),
    ("BitsPerComponent", @syntax.PdfInteger(1)),
    ("ColorSpace", tag("DeviceGray")),
    ("Filter", tag("FlateDecode")),
  ])
  let gray_corrupt = stream(b"not-valid-zlib", [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(1024)),
    ("Height", @syntax.PdfInteger(1024)),
    ("BitsPerComponent", @syntax.PdfInteger(1)),
    ("ColorSpace", tag("DeviceGray")),
    ("Filter", tag("FlateDecode")),
  ])

  // (3) 1024x1024 uncompressed DeviceRGB
  let rgb_raw = Bytes::makei(pixels * 3, i => {
    match i % 3 {
      0 => b'\x12'
      1 => b'\x34'
      _ => b'\x56'
    }
  })
  let rgb_obj = stream(rgb_raw, [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(1024)),
    ("Height", @syntax.PdfInteger(1024)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", tag("DeviceRGB")),
  ])

  let cases : Array[
    (String, @syntax.PdfObject, @syntax.PdfObject?, String, Bytes, Int32),
  ] = [
    (
      "indexed-flate",
      indexed_obj,
      Some(indexed_corrupt),
      "flate",
      b"\xff\x00\x00\xff",
      pixels,
    ),
    (
      "gray-1bit-flate",
      gray_obj,
      Some(gray_corrupt),
      "flate",
      b"\xff\xff\xff\xff",
      pixels / 8,
    ),
    ("rgb-raw", rgb_obj, None, "raw", b"\x12\x34\x56\xff", pixels * 3),
  ]
  for entry in cases {
    let (
      label,
      img_obj,
      corrupt_opt,
      expected_enc,
      expected_pixel0,
      expected_raw,
    ) = entry
    // B-02: corrupt Flate stream must still reject with limit-exceeded (not invalid-pdf)
    // proving image_stream_bytes() is never invoked before the header budget check.
    if corrupt_opt is Some(corrupt_obj) {
      let c_session = PdfSession::open(
        r5_make_pdf([(corrupt_obj, draw)]),
        PdfBudget::default(),
      )
      defer c_session.close()
      r5_expect_limit_exceeded("\{label} corrupt eager", () => {
        ignore(c_session.render_target(1, max_image_bytes=65536))
      })
      let (c_meta, _) = c_session.render_target(1, defer_flate_decode=true)
      guard c_meta
        is {
          "layoutId": Number(c_lid_f, ..),
          "images": [{ "key": String(c_key), .. }],
          ..
        } else {
        fail("\{label} corrupt deferred: unexpected meta \{c_meta.stringify()}")
      }
      let c_lid = c_lid_f.to_int()
      r5_expect_limit_exceeded("\{label} corrupt image()", () => {
        ignore(
          c_session.image(c_lid, c_key, @layout.Images::new(), max_bytes=65536),
        )
      })
      c_session.release_view(c_lid)
    }

    let session = PdfSession::open(
      r5_make_pdf([(img_obj, draw)]),
      PdfBudget::default(),
    )
    defer session.close()
    // B-02: eager path rejects under 64 KiB before decompression.
    r5_expect_limit_exceeded("\{label} eager", () => {
      ignore(session.render_target(1, max_image_bytes=65536))
    })

    // B-03: deferred path retains layoutId + header dimensions with zero eager RGBA pixels.
    let (meta, scene) = session.render_target(1, defer_flate_decode=true)
    assert_true(scene.length() >= 28)
    guard meta
      is {
        "layoutId": Number(lid_f, ..),
        "images": [
          {
            "key": String(img_key),
            "width": Number(1024.0, ..),
            "height": Number(1024.0, ..),
            "encoding": String(enc),
            "rawBytes": Number(raw_f, ..),
            ..
          },
        ],
        ..
      } else {
      fail("\{label}: unexpected deferred meta: \{meta.stringify()}")
    }
    assert_eq(enc, expected_enc)
    assert_eq(raw_f.to_int(), expected_raw)
    let lid = lid_f.to_int()
    let view = session.views[lid]
    assert_true(view.temporary)
    assert_true(view.deferredImages.contains(img_key))
    r5_expect_missing_image(view.resources, img_key)

    let store = @layout.Images::new()
    r5_expect_limit_exceeded("\{label} image() max_bytes=65536", () => {
      ignore(session.image(lid, img_key, store, max_bytes=65536))
    })
    let (kind, rgba, w, h, _) = session.image(
      lid,
      img_key,
      store,
      max_bytes=four_mib + expected_raw,
    )
    assert_eq(kind, "rgba")
    assert_eq(w, 1024)
    assert_eq(h, 1024)
    assert_eq(rgba.length(), four_mib)
    assert_eq(rgba[0:4].to_owned(), expected_pixel0)
    // Temporary view must not leak into shared store.
    r5_expect_missing_image(store, img_key)
    session.release_view(lid)
  }
}

///|
test "R6 A-32 deferred and eager decode enforce simultaneous rawBytes + rgbaBytes peak and support 3000x3000 preview" {
  let draw = b"q 1024 0 0 1024 0 0 cm /Im1 Do Q\n"
  let indexed_cs : @syntax.PdfObject = @syntax.PdfArray([
    tag("Indexed"),
    tag("DeviceRGB"),
    @syntax.PdfInteger(1),
    @syntax.PdfString(b"\xff\x00\x00\x00\x00\xff"),
  ])
  let small_raw = Bytes::makei(1024 * 1024, i => {
    if i == 0 {
      b'\x00'
    } else {
      b'\x01'
    }
  })
  let small_obj = stream(@flate.pdf_flate_encode(small_raw), [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(1024)),
    ("Height", @syntax.PdfInteger(1024)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", indexed_cs),
    ("Filter", tag("FlateDecode")),
  ])
  let s_session = PdfSession::open(
    r5_make_pdf([(small_obj, draw)]),
    PdfBudget::default(),
  )
  defer s_session.close()
  // Peak is 1 MiB raw + 4 MiB RGBA = 5 MiB; 4.5 MiB must reject on both eager and deferred paths.
  r5_expect_limit_exceeded("1024x1024 indexed eager 4.5 MiB", () => {
    ignore(s_session.render_target(1, max_image_bytes=4_718_592))
  })
  ignore(s_session.render_target(1, max_image_bytes=5_242_880))
  let (s_meta, _) = s_session.render_target(1, defer_flate_decode=true)
  guard s_meta
    is {
      "layoutId": Number(s_lid_f, ..),
      "images": [{ "key": String(s_key), "rawBytes": Number(s_raw_f, ..), .. }],
      ..
    } else {
    fail("Unexpected 1024x1024 meta: \{s_meta.stringify()}")
  }
  assert_eq(s_raw_f.to_int(), 1_048_576)
  let s_lid = s_lid_f.to_int()
  let s_store = @layout.Images::new()
  r5_expect_limit_exceeded("1024x1024 indexed deferred 4.5 MiB", () => {
    ignore(s_session.image(s_lid, s_key, s_store, max_bytes=4_718_592))
  })
  let (s_kind, s_rgba, s_w, s_h, _) = s_session.image(
    s_lid,
    s_key,
    s_store,
    max_bytes=5_242_880,
  )
  assert_eq(s_kind, "rgba")
  assert_eq(s_w, 1024)
  assert_eq(s_h, 1024)
  assert_eq(s_rgba[0:4].to_owned(), b"\xff\x00\x00\xff")
  s_session.release_view(s_lid)

  // 3000x3000 Indexed Flate downscaled to 1448x1448 preview: raw = 9_000_000, rgba = 8_386_816.
  let big_raw = Bytes::makei(3000 * 3000, i => {
    if i == 0 {
      b'\x00'
    } else {
      b'\x01'
    }
  })
  let big_obj = stream(@flate.pdf_flate_encode(big_raw), [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(3000)),
    ("Height", @syntax.PdfInteger(3000)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", indexed_cs),
    ("Filter", tag("FlateDecode")),
  ])
  let b_session = PdfSession::open(
    r5_make_pdf([(big_obj, draw)]),
    PdfBudget::default(),
  )
  defer b_session.close()
  let (b_meta, _) = b_session.render_target(1, defer_flate_decode=true)
  guard b_meta
    is {
      "layoutId": Number(b_lid_f, ..),
      "images": [
        {
          "key": String(b_key),
          "width": Number(bw_f, ..),
          "height": Number(bh_f, ..),
          "rawBytes": Number(b_raw_f, ..),
          ..
        },
      ],
      ..
    } else {
    fail("Unexpected 3000x3000 meta: \{b_meta.stringify()}")
  }
  assert_eq(bw_f.to_int(), 1448)
  assert_eq(bh_f.to_int(), 1448)
  assert_eq(b_raw_f.to_int(), 9_000_000)
  let b_lid = b_lid_f.to_int()
  let b_store = @layout.Images::new()
  let peak_3k = 9_000_000 + 8_386_816
  r5_expect_limit_exceeded("3000x3000 preview below peak", () => {
    ignore(b_session.image(b_lid, b_key, b_store, max_bytes=peak_3k - 1))
  })
  let (b_kind, b_rgba, b_w, b_h, _) = b_session.image(
    b_lid,
    b_key,
    b_store,
    max_bytes=peak_3k,
  )
  assert_eq(b_kind, "rgba")
  assert_eq(b_w, 1448)
  assert_eq(b_h, 1448)
  assert_eq(b_rgba.length(), 8_386_816)
  b_session.release_view(b_lid)
}

///|
test "R6 A-33 ranged PDF deferred decode preserves indirect SMask alpha" {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 7)
  doc.set_root(1)
  let side = 16
  let count = side * side
  let indexed_raw = Bytes::makei(count, _ => b'\x00')
  let alpha_raw = Bytes::makei(count, i => i.to_byte())
  let indexed_cs : @syntax.PdfObject = @syntax.PdfArray([
    tag("Indexed"),
    tag("DeviceRGB"),
    @syntax.PdfInteger(0),
    @syntax.PdfString(b"\x10\x80\xf0"),
  ])
  let smask_obj = stream(@flate.pdf_flate_encode(alpha_raw), [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(side)),
    ("Height", @syntax.PdfInteger(side)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", tag("DeviceGray")),
    ("Filter", tag("FlateDecode")),
  ])
  let img_obj = stream(@flate.pdf_flate_encode(indexed_raw), [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(side)),
    ("Height", @syntax.PdfInteger(side)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", indexed_cs),
    ("Filter", tag("FlateDecode")),
    ("SMask", @syntax.PdfIndirect(6)),
  ])
  let content = stream(b"q 16 0 0 16 0 0 cm /Im1 Do Q\n", [])
  doc.add_object_given_number(
    1,
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
  )
  doc.add_object_given_number(
    2,
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
  )
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 16, 16)),
      (
        "Resources",
        dict([("XObject", dict([("Im1", @syntax.PdfIndirect(4))]))]),
      ),
      ("Contents", @syntax.PdfIndirect(5)),
    ]),
  )
  doc.add_object_given_number(4, img_obj)
  doc.add_object_given_number(5, content)
  doc.add_object_given_number(6, smask_obj)
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  let pdf = @pdflite.pdf_write_document(doc)

  let byte_session = PdfSession::open(pdf, PdfBudget::default())
  defer byte_session.close()
  let range_reader = PdfRangeReader::new(
    pdf.length(),
    (off, len) => pdf[off:off + len],
    PdfBudget::default(),
  )
  let ranged_session = range_reader.open_preview()
  defer ranged_session.close()

  let (b_meta, _) = byte_session.render_target(1, defer_flate_decode=true)
  let (r_meta, _) = ranged_session.render_target(1, defer_flate_decode=true)
  guard b_meta
    is {
      "layoutId": Number(b_lid_f, ..),
      "images": [{ "key": String(b_key), .. }],
      ..
    } else {
    fail("Unexpected byte meta: \{b_meta.stringify()}")
  }
  guard r_meta
    is {
      "layoutId": Number(r_lid_f, ..),
      "images": [{ "key": String(r_key), .. }],
      ..
    } else {
    fail("Unexpected ranged meta: \{r_meta.stringify()}")
  }
  let (b_kind, b_rgba, b_w, b_h, _) = byte_session.image(
    b_lid_f.to_int(),
    b_key,
    @layout.Images::new(),
  )
  let (r_kind, r_rgba, r_w, r_h, _) = ranged_session.image(
    r_lid_f.to_int(),
    r_key,
    @layout.Images::new(),
  )
  assert_eq(r_kind, b_kind)
  assert_eq(r_w, b_w)
  assert_eq(r_h, b_h)
  assert_eq(r_rgba, b_rgba)
  assert_eq(r_rgba[3], b'\x00')
  assert_eq(r_rgba[7], b'\x01')
  assert_eq(r_rgba[128 * 4 + 3], b'\x80')
  assert_eq(r_rgba[255 * 4 + 3], b'\xff')
  byte_session.release_view(b_lid_f.to_int())
  ranged_session.release_view(r_lid_f.to_int())
}

///|
test "R7 A-34 indexed Flate with indirect SMask counts alpha buffer in rawBytes and peak budget" {
  let make_smask_pdf = fn(smask_decode : @syntax.PdfObject?) -> Bytes raise {
    let doc = @pdflite.pdf_document_empty()
    doc.set_version(1, 7)
    doc.set_root(1)
    let side = 1024
    let count = side * side
    let indexed_raw = Bytes::makei(count, _ => b'\x00')
    let alpha_raw = Bytes::makei(count, i => {
      if i % side < side / 2 {
        b'\x00'
      } else {
        b'\xff'
      }
    })
    let indexed_cs : @syntax.PdfObject = @syntax.PdfArray([
      tag("Indexed"),
      tag("DeviceRGB"),
      @syntax.PdfInteger(0),
      @syntax.PdfString(b"\x20\x90\xe0"),
    ])
    let smask_entries : Array[(String, @syntax.PdfObject)] = [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(side)),
      ("Height", @syntax.PdfInteger(side)),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
      ("ColorSpace", tag("DeviceGray")),
      ("Filter", tag("FlateDecode")),
    ]
    if smask_decode is Some(dec) {
      smask_entries.push(("Decode", dec))
    }
    let smask_obj = stream(@flate.pdf_flate_encode(alpha_raw), smask_entries)
    let img_obj = stream(@flate.pdf_flate_encode(indexed_raw), [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(side)),
      ("Height", @syntax.PdfInteger(side)),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
      ("ColorSpace", indexed_cs),
      ("Filter", tag("FlateDecode")),
      ("SMask", @syntax.PdfIndirect(6)),
    ])
    let content = stream(b"q 1024 0 0 1024 0 0 cm /Im1 Do Q\n", [])
    doc.add_object_given_number(
      1,
      dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
    )
    doc.add_object_given_number(
      2,
      dict([
        ("Type", tag("Pages")),
        ("Count", @syntax.PdfInteger(1)),
        ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
      ]),
    )
    doc.add_object_given_number(
      3,
      dict([
        ("Type", tag("Page")),
        ("Parent", @syntax.PdfIndirect(2)),
        ("MediaBox", pdf_rectangle(0, 0, 1024, 1024)),
        (
          "Resources",
          dict([("XObject", dict([("Im1", @syntax.PdfIndirect(4))]))]),
        ),
        ("Contents", @syntax.PdfIndirect(5)),
      ]),
    )
    doc.add_object_given_number(4, img_obj)
    doc.add_object_given_number(5, content)
    doc.add_object_given_number(6, smask_obj)
    doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
    @pdflite.pdf_write_document(doc)
  }

  let pdf = make_smask_pdf(None)
  let session = PdfSession::open(pdf, PdfBudget::default())
  defer session.close()
  let range_reader = PdfRangeReader::new(
    pdf.length(),
    (off, len) => pdf[off:off + len],
    PdfBudget::default(),
  )
  let ranged = range_reader.open_preview()
  defer ranged.close()

  // Peak = 1 MiB indexed + 1 MiB SMask alpha + 4 MiB RGBA = 6 MiB (6_291_456).
  r5_expect_limit_exceeded("SMask eager 5 MiB", () => {
    ignore(session.render_target(1, max_image_bytes=5_242_880))
  })
  r5_expect_limit_exceeded("SMask eager 5.5 MiB", () => {
    ignore(session.render_target(1, max_image_bytes=5_767_168))
  })
  ignore(session.render_target(1, max_image_bytes=6_291_456))

  for pair in [("bytes", session), ("ranged", ranged)] {
    let (label, s) = pair
    let (meta, _) = s.render_target(1, defer_flate_decode=true)
    guard meta
      is {
        "layoutId": Number(lid_f, ..),
        "images": [{ "key": String(key), "rawBytes": Number(raw_f, ..), .. }],
        ..
      } else {
      fail("\{label}: unexpected meta \{meta.stringify()}")
    }
    assert_eq(raw_f.to_int(), 2_097_152)
    let lid = lid_f.to_int()
    let store = @layout.Images::new()
    r5_expect_limit_exceeded("\{label} image() 5 MiB", () => {
      ignore(s.image(lid, key, store, max_bytes=5_242_880))
    })
    r5_expect_limit_exceeded("\{label} image() 5.5 MiB", () => {
      ignore(s.image(lid, key, store, max_bytes=5_767_168))
    })
    let (kind, rgba, w, h, _) = s.image(lid, key, store, max_bytes=6_291_456)
    assert_eq(kind, "rgba")
    assert_eq(w, 1024)
    assert_eq(h, 1024)
    assert_eq(rgba[3], b'\x00')
    assert_eq(rgba[512 * 4 + 3], b'\xff')
    s.release_view(lid)
  }

  // Non-identity Decode [1, 0] keeps both raw SMask bytes and remapped alpha live (rawBytes = 3 MiB).
  let inv_pdf = make_smask_pdf(
    Some(@syntax.PdfArray([@syntax.PdfInteger(1), @syntax.PdfInteger(0)])),
  )
  let inv = PdfSession::open(inv_pdf, PdfBudget::default())
  defer inv.close()
  let (inv_meta, _) = inv.render_target(1, defer_flate_decode=true)
  guard inv_meta
    is {
      "layoutId": Number(inv_lid_f, ..),
      "images": [
        { "key": String(inv_key), "rawBytes": Number(inv_raw_f, ..), .. },
      ],
      ..
    } else {
    fail("Unexpected inverted meta: \{inv_meta.stringify()}")
  }
  assert_eq(inv_raw_f.to_int(), 3_145_728)
  let inv_lid = inv_lid_f.to_int()
  r5_expect_limit_exceeded("inverted SMask 6 MiB", () => {
    ignore(
      inv.image(inv_lid, inv_key, @layout.Images::new(), max_bytes=6_291_456),
    )
  })
  let (_, inv_rgba, _, _, _) = inv.image(
    inv_lid,
    inv_key,
    @layout.Images::new(),
    max_bytes=7_340_032,
  )
  assert_eq(inv_rgba[3], b'\xff')
  assert_eq(inv_rgba[512 * 4 + 3], b'\x00')
  inv.release_view(inv_lid)
}

///|
fn r8_make_baseline_rgb_jpeg(width : Int32, height : Int32) -> Bytes {
  let out : Array[Byte] = []
  let push = (bytes : Bytes) => {
    for b in bytes {
      out.push(b)
    }
  }
  // SOI + APP0 (JFIF) + DQT (all 8) + SOF0 (4:4:4 3-component baseline)
  push(
    b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xdb\x00\x43\x00",
  )
  for _ in 0..<64 {
    out.push(b'\x08')
  }
  push(b"\xff\xc0\x00\x11\x08")
  out.push(((height >> 8) & 0xff).to_byte())
  out.push((height & 0xff).to_byte())
  out.push(((width >> 8) & 0xff).to_byte())
  out.push((width & 0xff).to_byte())
  // SOF0 4:2:0 (384x384 -> 3456 blocks, stays under PdfBudget::default().steps)
  push(b"\x03\x01\x22\x00\x02\x11\x00\x03\x11\x00")
  push(
    b"\xff\xc4\x00\x1c\x00\x00\x00\x00\x09\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x02\x03\x04\x05\x06\x07\x08",
  )
  push(
    b"\xff\xc4\x00\x14\x10\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00",
  )
  push(b"\xff\xda\x00\x0c\x03\x01\x00\x02\x00\x03\x00\x00\x3f\x00")
  let mut bits = 0
  let mut count = 0
  let emit = (code : Int32, len : Int32) => {
    bits = (bits << len) | code
    count += len
    while count >= 8 {
      count -= 8
      let b = (bits >> count) & 0xff
      out.push(b.to_byte())
      if b == 0xff {
        out.push(b'\x00')
      }
    }
  }
  let (mx, my, prev) = (width / 16, height / 16, [0, 0, 0])
  let encode_block = (c : Int32, target : Int32) => {
    let diff = target - prev[c]
    prev[c] = target
    let mut cat = 0
    let mut tmp = if diff < 0 { -diff } else { diff }
    while tmp > 0 {
      cat += 1
      tmp = tmp >> 1
    }
    emit(cat, 4)
    if cat > 0 {
      emit(if diff > 0 { diff } else { diff + ((1 << cat) - 1) }, cat)
    }
    emit(0, 1)
  }
  for _ in 0..<my {
    for col in 0..<mx {
      let dc = if col < mx / 2 { [-64, 72, -48] } else { [72, -48, 72] }
      for _ in 0..<4 {
        encode_block(0, dc[0])
      }
      encode_block(1, dc[1])
      encode_block(2, dc[2])
    }
  }
  if count > 0 {
    let pad = 8 - count
    let b = ((bits << pad) | ((1 << pad) - 1)) & 0xff
    out.push(b.to_byte())
    if b == 0xff {
      out.push(b'\x00')
    }
  }
  push(b"\xff\xd9")
  Bytes::from_array(out)
}

///|
fn r8_make_jpeg_pdf(
  width : Int32,
  height : Int32,
  draw : Bytes,
  with_smask : Bool,
) -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 7)
  doc.set_root(1)
  let entries : Array[(String, @syntax.PdfObject)] = [
    ("Type", tag("XObject")),
    ("Subtype", tag("Image")),
    ("Width", @syntax.PdfInteger(width)),
    ("Height", @syntax.PdfInteger(height)),
    ("BitsPerComponent", @syntax.PdfInteger(8)),
    ("ColorSpace", tag("DeviceRGB")),
    ("Filter", tag("DCTDecode")),
  ]
  if with_smask {
    let alpha = Bytes::makei(width * height, i => {
      if i % width < width / 2 {
        b'\x00'
      } else {
        b'\xff'
      }
    })
    doc.add_object_given_number(
      6,
      stream(@flate.pdf_flate_encode(alpha), [
        ("Type", tag("XObject")),
        ("Subtype", tag("Image")),
        ("Width", @syntax.PdfInteger(width)),
        ("Height", @syntax.PdfInteger(height)),
        ("BitsPerComponent", @syntax.PdfInteger(8)),
        ("ColorSpace", tag("DeviceGray")),
        ("Filter", tag("FlateDecode")),
      ]),
    )
    entries.push(("SMask", @syntax.PdfIndirect(6)))
  }
  doc.add_object_given_number(
    1,
    dict([("Type", tag("Catalog")), ("Pages", @syntax.PdfIndirect(2))]),
  )
  doc.add_object_given_number(
    2,
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
  )
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, width.to_double(), height.to_double())),
      (
        "Resources",
        dict([("XObject", dict([("Im1", @syntax.PdfIndirect(4))]))]),
      ),
      ("Contents", @syntax.PdfIndirect(5)),
    ]),
  )
  doc.add_object_given_number(
    4,
    stream(r8_make_baseline_rgb_jpeg(width, height), entries),
  )
  doc.add_object_given_number(5, stream(draw, []))
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  @pdflite.pdf_write_document(doc)
}

///|
test "R8 B-29/B-02/B-03 ranged PDF decodes plain JPEG and 384x384 JPEG+SMask with peak rawBytes" {
  // Plain 256x256 JPEG: byte-open and ranged-open decode to identical RGBA with rawBytes=0.
  let plain_pdf = r8_make_jpeg_pdf(
    256, 256, b"q 256 0 0 256 0 0 cm /Im1 Do Q\n", false,
  )
  let plain_bytes = PdfSession::open(plain_pdf, PdfBudget::default())
  defer plain_bytes.close()
  let plain_ranged = PdfRangeReader::new(
    plain_pdf.length(),
    (o, l) => plain_pdf[o:o + l],
    PdfBudget::default(),
  ).open_preview()
  defer plain_ranged.close()
  let plain_out : Array[Bytes] = []
  for s in [plain_bytes, plain_ranged] {
    let (meta, _) = s.render_target(1, defer_flate_decode=true)
    guard meta
      is {
        "layoutId": Number(lid_f, ..),
        "images": [{ "key": String(k), "rawBytes": Number(r_f, ..), .. }],
        ..
      } else {
      fail("Unexpected plain JPEG meta: \{meta.stringify()}")
    }
    assert_eq(r_f.to_int(), 0)
    let (kind, rgba, w, h, _) = s.image(
      lid_f.to_int(),
      k,
      @layout.Images::new(),
    )
    assert_eq((kind, w, h), ("rgba", 256, 256))
    plain_out.push(rgba)
    s.release_view(lid_f.to_int())
  }
  assert_eq(plain_out[1], plain_out[0])

  // 384x384 JPEG + indirect Flate /SMask: identical RGBA, rawBytes >= 589_824, rejects 884_736, passes 1_200_000.
  let pdf = r8_make_jpeg_pdf(
    384, 384, b"q 384 0 0 384 0 0 cm /Im1 Do Q\n", true,
  )
  let byte_s = PdfSession::open(pdf, PdfBudget::default())
  defer byte_s.close()
  let ranged_s = PdfRangeReader::new(
    pdf.length(),
    (o, l) => pdf[o:o + l],
    PdfBudget::default(),
  ).open_preview()
  defer ranged_s.close()
  let masked_out : Array[Bytes] = []
  for pair in [("bytes", byte_s), ("ranged", ranged_s)] {
    let (label, s) = pair
    let (meta, _) = s.render_target(1, defer_flate_decode=true)
    guard meta
      is {
        "layoutId": Number(lid_f, ..),
        "images": [{ "key": String(k), "rawBytes": Number(r_f, ..), .. }],
        ..
      } else {
      fail("\{label}: unexpected meta \{meta.stringify()}")
    }
    assert_true(r_f.to_int() >= 589_824)
    let lid = lid_f.to_int()
    let store = @layout.Images::new()
    r5_expect_limit_exceeded("\{label} JPEG SMask 884_736", () => {
      ignore(s.image(lid, k, store, max_bytes=884_736))
    })
    let (kind, rgba, w, h, _) = s.image(lid, k, store, max_bytes=1_200_000)
    assert_eq(
      (kind, w, h, rgba[3], rgba[192 * 4 + 3]),
      ("rgba", 384, 384, b'\x00', b'\xff'),
    )
    masked_out.push(rgba)
    s.release_view(lid)
  }
  assert_eq(masked_out[1], masked_out[0])
}
