///|
test "R4 A-29 PPTX render_target keeps distinct identities and RGBA pixels for original and #recolor: images" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [255, 0, 0, 255, 0, 255, 0, 255]
  let png = @image.encode_png(2, 1, pixels)
  let slide_part = session.slides[0].tree.part
  ignore(session.select(session.revision, slide_part, "", "object", 0, 0))
  ignore(
    session.edit_objects(
      session.revision,
      InsertImage(png, 20, 20, 80, 40),
      probe,
      Map([]),
    ),
  )
  ignore(session.select(session.revision, slide_part, "", "object", 0, 0))
  ignore(
    session.edit_objects(
      session.revision,
      InsertImage(png, 140, 20, 80, 40),
      probe,
      Map([]),
    ),
  )
  ignore(
    session.edit_objects(
      session.revision,
      ImageRecolor([Grayscale]),
      probe,
      Map([]),
    ),
  )
  let store = @layout.Images::new()
  let (meta, scene) = session.render_target(1, probe~, images=store)
  assert_true(scene.length() >= 28)
  guard meta
    is {
      "images": Array([String(id0), String(id1)]),
      "imageDimensions": Array(dims),
      ..
    } else {
    fail("Expected 2 distinct image identities: \{meta.stringify()}")
  }
  assert_true(id0 != id1)
  assert_eq(dims.length(), 2)
  let key0 = store.source_key(id0).unwrap()
  let key1 = store.source_key(id1).unwrap()
  assert_true(key0 != key1)
  let (_, p0_opt) = session.prepare_image(key0, store)
  let (_, p1_opt) = session.prepare_image(key1, store)
  let p0 = p0_opt.unwrap()
  let p1 = p1_opt.unwrap()
  assert_true(p0.rgba != p1.rgba)
  let (orig_rgba, gray_rgba) = if key0.has_prefix("#recolor:") {
    (p1.rgba, p0.rgba)
  } else {
    (p0.rgba, p1.rgba)
  }
  assert_eq(orig_rgba, pixels)
  assert_eq(gray_rgba[0], gray_rgba[1])
  assert_eq(gray_rgba[1], gray_rgba[2])
}

///|
test "R4 C-12 measure_text_range honors explicit bold font profile matching selection_geometry" {
  let regular_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => return
  }
  let bold_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Bold.ttf",
  ) catch {
    _ => return
  }
  let budget = @archive.Budget::default()
  let text = "Financial results and strategic priorities for Project Beta"
  let shape = object_markup("2", "rect", 40, 40, 560, 80, text)
    .replace(old="Arial", new="Liberation Sans")
    .replace(old="<a:rPr ", new="<a:rPr b=\"1\" ")
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(probe.add_font(regular_bytes, "liberation-sans"))
  ignore(probe.add_font(bold_bytes, "liberation-sans-bold"))
  let profile = Map([
    ("Liberation Sans", "liberation-sans"),
    ("Liberation Sans|bold", "liberation-sans-bold"),
  ])
  let slide = session.source_slide(session.slides[0].tree.part)
  let paths = slide_object_paths(slide)
  let object_path = paths.get(slide.objects[0].id).unwrap()
  let measured = session.measure_text_range(
    1,
    object_path,
    55,
    59,
    probe~,
    profile~,
  )
  assert_eq(measured.length(), 4)
  let (layout, _) = session.layout(probe, profile, @layout.Images::new())
  let layout_id = match layout {
    { "id": Number(n, ..), .. } => n.to_int()
    { "layoutId": Number(n, ..), .. } => n.to_int()
    _ => fail("Expected layout id: \{layout.stringify()}")
  }
  ignore(
    session.select(
      session.revision,
      slide.tree.part,
      slide.objects[0].id,
      "text",
      55,
      59,
    ),
  )
  let sel_geom = session.selection_geometry(layout_id)
  guard sel_geom is { "rects": Array(sel_rects), .. } else {
    fail("Expected rects in selection_geometry")
  }
  assert_eq(measured.length(), sel_rects.length())
  for i in 0..<measured.length() {
    guard measured[i]
      is {
        "x": Number(mx, ..),
        "y": Number(my, ..),
        "width": Number(mw, ..),
        "height": Number(mh, ..),
        ..
      } else {
      fail("Invalid measured rect")
    }
    guard sel_rects[i] is Array(pts) && !pts.is_empty() else {
      fail("Invalid selection polygon")
    }
    let mut min_x = 1.0e30
    let mut min_y = 1.0e30
    let mut max_x = -1.0e30
    let mut max_y = -1.0e30
    for pt in pts {
      if pt is { "x": Number(px, ..), "y": Number(py, ..), .. } {
        if px < min_x {
          min_x = px
        }
        if px > max_x {
          max_x = px
        }
        if py < min_y {
          min_y = py
        }
        if py > max_y {
          max_y = py
        }
      }
    }
    assert_true((mx - min_x).abs() < 1.0e-6)
    assert_true((my - min_y).abs() < 1.0e-6)
    assert_true((mw - (max_x - min_x)).abs() < 1.0e-6)
    assert_true((mh - (max_y - min_y)).abs() < 1.0e-6)
  }
  // Confirm bold face metrics differ from regular-only fallback metrics.
  let reg_probe = @layout.TextProbe::new()
  defer reg_probe.close()
  ignore(reg_probe.add_font(regular_bytes, "liberation-sans"))
  let reg_measured = session.measure_text_range(
    1,
    object_path,
    55,
    59,
    probe=reg_probe,
    profile=Map([("Liberation Sans", "liberation-sans")]),
  )
  assert_true(reg_measured != measured)
}

///|
fn r5_put16(out : FixedArray[Byte], offset : Int32, value : Int32) -> Unit {
  out[offset] = (value & 255).to_byte()
  out[offset + 1] = ((value >> 8) & 255).to_byte()
}

///|
fn r5_put32(out : FixedArray[Byte], offset : Int32, value : UInt32) -> Unit {
  out[offset] = (value & 255U).to_byte()
  out[offset + 1] = ((value >> 8) & 255U).to_byte()
  out[offset + 2] = ((value >> 16) & 255U).to_byte()
  out[offset + 3] = ((value >> 24) & 255U).to_byte()
}

///|
fn r5_pptx_zip(entries : Array[(String, Bytes, Bool)]) -> Bytes {
  let local_parts : Array[Bytes] = []
  let central_parts : Array[Bytes] = []
  let mut offset = 0
  for entry in entries {
    let (name, raw, deflate) = entry
    let encoded = @utf8.encode(name)
    let payload = if deflate {
      @flate.deflate_all_split(raw, level=6)
    } else {
      raw
    }
    let crc = @checksum.crc32(raw)
    let lh = FixedArray::make(30 + encoded.length(), b'\x00')
    r5_put32(lh, 0, 0x04034b50U)
    r5_put16(lh, 4, 20)
    r5_put16(lh, 6, 0x800)
    r5_put16(lh, 8, if deflate { 8 } else { 0 })
    r5_put32(lh, 14, crc)
    r5_put32(lh, 18, payload.length().reinterpret_as_uint())
    r5_put32(lh, 22, raw.length().reinterpret_as_uint())
    r5_put16(lh, 26, encoded.length())
    lh.blit_from_bytesview(30, encoded)
    local_parts.push(Bytes::from_array(lh))
    local_parts.push(payload)
    let cd = FixedArray::make(46 + encoded.length(), b'\x00')
    r5_put32(cd, 0, 0x02014b50U)
    r5_put16(cd, 4, 20)
    r5_put16(cd, 6, 20)
    r5_put16(cd, 8, 0x800)
    r5_put16(cd, 10, if deflate { 8 } else { 0 })
    r5_put32(cd, 16, crc)
    r5_put32(cd, 20, payload.length().reinterpret_as_uint())
    r5_put32(cd, 24, raw.length().reinterpret_as_uint())
    r5_put16(cd, 28, encoded.length())
    r5_put32(cd, 42, offset.reinterpret_as_uint())
    cd.blit_from_bytesview(46, encoded)
    central_parts.push(Bytes::from_array(cd))
    offset += 30 + encoded.length() + payload.length()
  }
  let mut central_len = 0
  for part in central_parts {
    central_len += part.length()
  }
  let end = FixedArray::make(22, b'\x00')
  r5_put32(end, 0, 0x06054b50U)
  r5_put16(end, 8, entries.length())
  r5_put16(end, 10, entries.length())
  r5_put32(end, 12, central_len.reinterpret_as_uint())
  r5_put32(end, 16, offset.reinterpret_as_uint())
  let mut total = central_len + end.length()
  for part in local_parts {
    total += part.length()
  }
  let out = FixedArray::make(total, b'\x00')
  let mut pos = 0
  for part in local_parts {
    out.blit_from_bytesview(pos, part)
    pos += part.length()
  }
  for part in central_parts {
    out.blit_from_bytesview(pos, part)
    pos += part.length()
  }
  out.blit_from_bytesview(pos, Bytes::from_array(end))
  Bytes::from_array(out)
}

///|
test "R5 B-19 inspect_full quick_only enforces metadata inflate budget without inflating oversized docProps/core.xml" {
  let budget = @archive.Budget::default()
  let base = Session::create(budget)
  let base_bytes = base.save(base.revision)
  base.close()
  let base_opc = @opc.Package::open(base_bytes, budget)
  let big_desc = "D".repeat(270_000)
  let core_xml = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>ShouldSkip</dc:title><dc:description>\{big_desc}</dc:description></cp:coreProperties>"
  let entries : Array[(String, Bytes, Bool)] = []
  for name in base_opc.archive.names() {
    let raw = base_opc.read(name)
    let updated = if name == "_rels/.rels" {
      @utf8.encode(
        @utf8.decode(raw).replace(
          old="</Relationships>",
          new="<Relationship Id=\"coreProps\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/></Relationships>",
        ),
      )
    } else if name == "[Content_Types].xml" {
      @utf8.encode(
        @utf8.decode(raw).replace(
          old="</Types>",
          new="<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/></Types>",
        ),
      )
    } else {
      raw
    }
    entries.push((name, updated, false))
  }
  base_opc.close()
  entries.push(("docProps/core.xml", @utf8.encode(core_xml), true))
  let zip = r5_pptx_zip(entries)
  let session = Session::open(zip, budget)
  defer session.close()
  try
    ignore(session.inspect_full(quick_only=true, max_metadata_inflate_bytes=-1))
  catch {
    @failure.Failure(code="invalid-operation", ..) => ()
    err => raise err
  } noraise {
    _ => fail("Expected invalid-operation for negative maxMetadataInflateBytes")
  }
  let report = session.inspect_full(quick_only=true)
  guard report
    is {
      "status": "incomplete",
      "metadataInflatedBytes": Number(0.0, ..),
      "missing": Array(missing),
      "metadata": { "title": Null, .. },
      ..
    } else {
    fail(
      "Unexpected PPTX quick_only inspect_full report: \{report.stringify()}",
    )
  }
  assert_true(missing.contains(Json("docProps/core.xml")))
  assert_false(
    session.opc.archive.verified_entries.contains("docProps/core.xml"),
  )
  assert_false(session.opc.archive.cache.contains("docProps/core.xml"))
}
