///|
fn i10_make_jpeg(
  width : Int32,
  height : Int32,
  extra_markers : Array[Bytes],
  dc_values : Array[Int32],
  trailing~ : Bytes = b"",
) -> Bytes {
  let out : Array[Byte] = [0xff, 0xd8]
  let push = (bytes : Bytes) => {
    for b in bytes {
      out.push(b)
    }
  }
  for seg in extra_markers {
    push(seg)
  }
  push(b"\xff\xdb\x00\x43\x00")
  for _ in 0..<64 {
    out.push(b'\x08')
  }
  push(b"\xff\xc0\x00\x11\x08")
  out.push(((height >> 8) & 0xff).to_byte())
  out.push((height & 0xff).to_byte())
  out.push(((width >> 8) & 0xff).to_byte())
  out.push((width & 0xff).to_byte())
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
  let (mx, my, prev) = ((width + 15) / 16, (height + 15) / 16, [0, 0, 0])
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
    for _ in 0..<mx {
      for _ in 0..<4 {
        encode_block(0, dc_values[0])
      }
      encode_block(1, dc_values[1])
      encode_block(2, dc_values[2])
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
  push(trailing)
  Bytes::from_array(out)
}

///|
fn i10_make_pdf_with_jpegs(
  images : Array[(Int32, Int32, Bytes, Bool)],
) -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 7)
  doc.set_root(1)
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
  let xobjects : Array[(String, @syntax.PdfObject)] = []
  let draw = StringBuilder()
  let mut next_obj = 5
  for i, spec in images {
    let (w, h, jpeg, with_smask) = spec
    let img_obj = next_obj
    next_obj += 1
    let name = "Im\{i + 1}"
    let entries : Array[(String, @syntax.PdfObject)] = [
      ("Type", tag("XObject")),
      ("Subtype", tag("Image")),
      ("Width", @syntax.PdfInteger(w)),
      ("Height", @syntax.PdfInteger(h)),
      ("BitsPerComponent", @syntax.PdfInteger(8)),
      ("ColorSpace", tag("DeviceRGB")),
      ("Filter", tag("DCTDecode")),
    ]
    if with_smask {
      let mask_obj = next_obj
      next_obj += 1
      let alpha = Bytes::makei(w * h, p => {
        if p % w < w / 2 {
          b'\x00'
        } else {
          b'\xff'
        }
      })
      doc.add_object_given_number(
        mask_obj,
        stream(@flate.pdf_flate_encode(alpha), [
          ("Type", tag("XObject")),
          ("Subtype", tag("Image")),
          ("Width", @syntax.PdfInteger(w)),
          ("Height", @syntax.PdfInteger(h)),
          ("BitsPerComponent", @syntax.PdfInteger(8)),
          ("ColorSpace", tag("DeviceGray")),
          ("Filter", tag("FlateDecode")),
        ]),
      )
      entries.push(("SMask", @syntax.PdfIndirect(mask_obj)))
    }
    doc.add_object_given_number(img_obj, stream(jpeg, entries))
    xobjects.push((name, @syntax.PdfIndirect(img_obj)))
    draw.write_string("q 100 0 0 100 \{i * 110} 0 cm /\{name} Do Q\n")
  }
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 300, 120)),
      ("Resources", dict([("XObject", dict(xobjects))])),
      ("Contents", @syntax.PdfIndirect(4)),
    ]),
  )
  doc.add_object_given_number(4, stream(@utf8.encode(draw.to_string()), []))
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  @pdflite.pdf_write_document(doc)
}

///|
test "issue10: PDF require_rgba decodes 600x600 JPEG over step budget while default keeps deferred jpeg" {
  let jpg = i10_make_jpeg(600, 600, [], [0, -64, 96])
  let pdf = i10_make_pdf_with_jpegs([(600, 600, jpg, false)])
  let session = PdfSession::open(pdf, PdfBudget::default())
  defer session.close()
  let (meta, _) = session.render_target(1, defer_flate_decode=true)
  guard meta
    is {
      "layoutId": Number(lid_f, ..),
      "images": [{ "key": String(k), .. }],
      ..
    } else {
    fail("Unexpected meta: \{meta.stringify()}")
  }
  let lid = lid_f.to_int()
  // Default (browser) path remains deferred "jpeg" when over core step budget.
  let (k_default, _, dw, dh, _) = session.image(lid, k, @layout.Images::new())
  assert_eq((k_default, dw, dh), ("jpeg", 600, 600))
  // Headless require_rgba path decodes to full 600x600 RGBA with accurate pixels.
  let (k_core, rgba, rw, rh, _) = session.image(
    lid,
    k,
    @layout.Images::new(),
    require_rgba=true,
  )
  assert_eq((k_core, rw, rh, rgba.length()), ("rgba", 600, 600, 600 * 600 * 4))
  assert_true(rgba[0].to_int() > 220 && rgba[2].to_int() < 50)
  session.release_view(lid)
}

///|
test "issue10: PDF require_rgba decodes preview-downsampled JPEG with and without Flate /SMask" {
  // Two 1600x1600 JPEGs exceed half of the 4M-pixel budget combined (with SMask cap = 16M/12),
  // forcing preview downsampling on both images.
  let jpg = i10_make_jpeg(1600, 1600, [], [0, 96, -64])
  let pdf = i10_make_pdf_with_jpegs([
    (1600, 1600, jpg, false),
    (1600, 1600, jpg, true),
  ])
  let session = PdfSession::open(pdf, PdfBudget::default())
  defer session.close()
  let (meta, _) = session.render_target(1, defer_flate_decode=true)
  guard meta
    is {
      "layoutId": Number(lid_f, ..),
      "images": [{ "key": String(k1), .. }, { "key": String(k2), .. }],
      ..
    } else {
    fail("Unexpected meta: \{meta.stringify()}")
  }
  let lid = lid_f.to_int()
  // Default path defers the preview-scaled SMask image as jpeg with sourceSamples=true.
  let (kind2_def, _, pw2_def, ph2_def, src_samples) = session.image(
    lid,
    k2,
    @layout.Images::new(),
  )
  assert_eq((kind2_def, src_samples), ("jpeg", true))
  assert_true(pw2_def < 1600 && ph2_def < 1600)
  // require_rgba decodes both plain and SMask preview-downsampled JPEGs cleanly.
  let (kind1, rgba1, w1, h1, _) = session.image(
    lid,
    k1,
    @layout.Images::new(),
    require_rgba=true,
  )
  assert_eq((kind1, rgba1.length()), ("rgba", w1 * h1 * 4))
  assert_true(
    w1 > 0 && w1 <= 1600 && rgba1[2].to_int() > 210 && rgba1[0].to_int() < 60,
  )
  let (kind2, rgba2, w2, h2, _) = session.image(
    lid,
    k2,
    @layout.Images::new(),
    require_rgba=true,
  )
  assert_eq(
    (kind2, w2, h2, rgba2.length()),
    ("rgba", pw2_def, ph2_def, pw2_def * ph2_def * 4),
  )
  assert_eq(rgba2[3], b'\x00')
  let right_alpha = rgba2[(w2 - 1) * 4 + 3]
  assert_eq(right_alpha, b'\xff')
  assert_true(rgba2[(w2 - 1) * 4 + 2].to_int() > 210)
  session.release_view(lid)
}

///|
test "issue10: PDF require_rgba decodes XMP, Photoshop, Adobe RGB transform=0, and trailing bytes JPEG" {
  let xmp = b"\xff\xe1\x00\x2bhttp://ns.adobe.com/xap/1.0/\x00<x:xmpmeta/>"
  let iptc = b"\xff\xed\x00\x14Photoshop 3.0\x008BIM"
  let adobe = b"\xff\xee\x00\x0eAdobe\x00\x64\x00\x00\x00\x00\x00"
  let jpg = i10_make_jpeg(
    16,
    16,
    [xmp, iptc, adobe],
    [100, -100, -80],
    trailing=b"\x0d\x0a",
  )
  let pdf = i10_make_pdf_with_jpegs([(16, 16, jpg, false)])
  let session = PdfSession::open(pdf, PdfBudget::default())
  defer session.close()
  let (meta, _) = session.render_target(1, defer_flate_decode=true)
  guard meta
    is {
      "layoutId": Number(lid_f, ..),
      "images": [{ "key": String(k), .. }],
      ..
    } else {
    fail("Unexpected meta: \{meta.stringify()}")
  }
  let lid = lid_f.to_int()
  let (kind, rgba, w, h, _) = session.image(
    lid,
    k,
    @layout.Images::new(),
    require_rgba=true,
  )
  assert_eq((kind, w, h), ("rgba", 16, 16))
  assert_true(
    rgba[0].to_int() > 210 && rgba[1].to_int() < 50 && rgba[2].to_int() < 70,
  )
  session.release_view(lid)
}
