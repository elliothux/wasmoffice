///|
fn bg_u16(out : Array[Byte], v : Int32) -> Unit {
  let u = v.reinterpret_as_uint()
  out.push(((u >> 8) & 255U).to_byte())
  out.push((u & 255U).to_byte())
}

///|
fn bg_u32(out : Array[Byte], v : UInt32) -> Unit {
  out.push(((v >> 24) & 255U).to_byte())
  out.push(((v >> 16) & 255U).to_byte())
  out.push(((v >> 8) & 255U).to_byte())
  out.push((v & 255U).to_byte())
}

///|
fn bg_zeros(out : Array[Byte], n : Int32) -> Unit {
  for _ in 0..<n {
    out.push(b'\x00')
  }
}

///|
fn bg_tag(out : Array[Byte], s : String) -> Unit {
  for i in 0..<4 {
    out.push(s[i].to_byte())
  }
}

///|
fn bg_name(family : String) -> Bytes {
  let encoded : Array[Byte] = []
  for ch in family {
    encoded.push(b'\x00')
    encoded.push(ch.to_int().to_byte())
  }
  let out : Array[Byte] = []
  bg_u16(out, 0)
  bg_u16(out, 1)
  bg_u16(out, 18)
  bg_u16(out, 3)
  bg_u16(out, 1)
  bg_u16(out, 0x0409)
  bg_u16(out, 1)
  bg_u16(out, encoded.length())
  bg_u16(out, 0)
  out.append(encoded)
  Bytes::from_array(out[:])
}

///|
fn bg_test_png_2x2() -> Bytes {
  // Valid 2x2 RGBA PNG: (255,0,0,255), (0,255,0,255), (0,0,255,255), (255,255,255,255).
  Bytes::from_array([
    b'\x89', b'\x50', b'\x4e', b'\x47', b'\x0d', b'\x0a', b'\x1a', b'\x0a', b'\x00',
    b'\x00', b'\x00', b'\x0d', b'\x49', b'\x48', b'\x44', b'\x52', b'\x00', b'\x00',
    b'\x00', b'\x02', b'\x00', b'\x00', b'\x00', b'\x02', b'\x08', b'\x06', b'\x00',
    b'\x00', b'\x00', b'\x72', b'\xb6', b'\x0d', b'\x24', b'\x00', b'\x00', b'\x00',
    b'\x12', b'\x49', b'\x44', b'\x41', b'\x54', b'\x78', b'\x9c', b'\x63', b'\xf8',
    b'\xcf', b'\xc0', b'\xf0', b'\x1f', b'\x0c', b'\x81', b'\x34', b'\x18', b'\x00',
    b'\x00', b'\x49', b'\xc8', b'\x09', b'\xf7', b'\xf9', b'\xab', b'\xb6', b'\x0d',
    b'\x00', b'\x00', b'\x00', b'\x00', b'\x49', b'\x45', b'\x4e', b'\x44', b'\xae',
    b'\x42', b'\x60', b'\x82',
  ])
}

///|
fn bg_build_sbix_font(png : Bytes) -> Bytes {
  let head : Array[Byte] = []
  bg_u32(head, 0x00010000U)
  bg_u32(head, 0x00010000U)
  bg_u32(head, 0U)
  bg_u32(head, 0x5f0f3cf5U)
  bg_u16(head, 0x000b)
  bg_u16(head, 1000)
  bg_zeros(head, 16)
  bg_u16(head, 0)
  bg_u16(head, -200)
  bg_u16(head, 600)
  bg_u16(head, 800)
  bg_u16(head, 0)
  bg_u16(head, 8)
  bg_u16(head, 2)
  bg_u16(head, 1)
  bg_u16(head, 0)

  let hhea : Array[Byte] = []
  bg_u32(hhea, 0x00010000U)
  bg_u16(hhea, 800)
  bg_u16(hhea, -200)
  bg_u16(hhea, 200)
  bg_u16(hhea, 1000)
  bg_zeros(hhea, 22)
  bg_u16(hhea, 2)

  let hmtx : Array[Byte] = []
  for adv in [500, 1000] {
    bg_u16(hmtx, adv)
    bg_u16(hmtx, 0)
  }

  let maxp : Array[Byte] = []
  bg_u32(maxp, 0x00010000U)
  bg_u16(maxp, 2)
  bg_zeros(maxp, 26)

  let os2 : Array[Byte] = []
  bg_u16(os2, 4)
  bg_u16(os2, 500)
  bg_u16(os2, 400)
  bg_u16(os2, 5)
  bg_u16(os2, 0)
  bg_zeros(os2, 52)
  bg_u16(os2, 0x0040)
  bg_u16(os2, 0x0020)
  bg_u16(os2, 0x007e)
  bg_u16(os2, 800)
  bg_u16(os2, -200)
  bg_u16(os2, 200)
  bg_u16(os2, 800)
  bg_u16(os2, 200)
  bg_u32(os2, 1U)
  bg_u32(os2, 0U)
  bg_u16(os2, 500)
  bg_u16(os2, 700)
  bg_u16(os2, 0)
  bg_u16(os2, 0)
  bg_u16(os2, 1)

  // cmap format 4 mapping U+0020 -> gid 0, U+0041 ('A') -> gid 1
  let mappings : Array[(Int32, Int32)] = [(0x20, 0), (0x41, 1)]
  let seg_count = mappings.length() + 1
  let sub : Array[Byte] = []
  bg_u16(sub, 4)
  bg_u16(sub, 16 + seg_count * 8)
  bg_u16(sub, 0)
  bg_u16(sub, seg_count * 2)
  bg_u16(sub, 2)
  bg_u16(sub, 0)
  bg_u16(sub, seg_count * 2 - 2)
  for pair in mappings {
    bg_u16(sub, pair.0)
  }
  bg_u16(sub, 0xffff)
  bg_u16(sub, 0)
  for pair in mappings {
    bg_u16(sub, pair.0)
  }
  bg_u16(sub, 0xffff)
  for pair in mappings {
    bg_u16(sub, pair.1 - pair.0)
  }
  bg_u16(sub, 1)
  for _ in mappings {
    bg_u16(sub, 0)
  }
  bg_u16(sub, 0)
  let cmap : Array[Byte] = []
  bg_u16(cmap, 0)
  bg_u16(cmap, 1)
  bg_u16(cmap, 3)
  bg_u16(cmap, 1)
  bg_u32(cmap, 12U)
  cmap.append(sub)

  let loca : Array[Byte] = []
  bg_u32(loca, 0U)
  bg_u32(loca, 0U)
  bg_u32(loca, 0U)

  // sbix with 1 strike at 20 ppem containing glyph 1 PNG payload
  let sbix : Array[Byte] = []
  bg_u16(sbix, 1)
  bg_u16(sbix, 1)
  bg_u32(sbix, 1U)
  bg_u32(sbix, 12U)
  bg_u16(sbix, 20)
  bg_u16(sbix, 72)
  let data_start = 4 + 3 * 4
  bg_u32(sbix, data_start.reinterpret_as_uint())
  bg_u32(sbix, data_start.reinterpret_as_uint())
  let g1_len = 8 + png.length()
  bg_u32(sbix, (data_start + g1_len).reinterpret_as_uint())
  bg_u16(sbix, 0)
  bg_u16(sbix, 0)
  bg_tag(sbix, "png ")
  for b in png {
    sbix.push(b)
  }

  let tables : Array[(String, Bytes)] = [
    ("head", Bytes::from_array(head[:])),
    ("hhea", Bytes::from_array(hhea[:])),
    ("hmtx", Bytes::from_array(hmtx[:])),
    ("maxp", Bytes::from_array(maxp[:])),
    ("OS/2", Bytes::from_array(os2[:])),
    ("name", bg_name("SbixEmoji")),
    ("cmap", Bytes::from_array(cmap[:])),
    ("loca", Bytes::from_array(loca[:])),
    ("glyf", b""),
    ("sbix", Bytes::from_array(sbix[:])),
  ]
  let out : Array[Byte] = []
  bg_u32(out, 0x00010000U)
  bg_u16(out, tables.length())
  bg_u16(out, 0)
  bg_u16(out, 0)
  bg_u16(out, 0)
  let mut off = 12 + tables.length() * 16
  for entry in tables {
    bg_tag(out, entry.0)
    bg_u32(out, 0U)
    bg_u32(out, off.reinterpret_as_uint())
    bg_u32(out, entry.1.length().reinterpret_as_uint())
    off += entry.1.length() + (4 - entry.1.length() % 4) % 4
  }
  for entry in tables {
    for b in entry.1 {
      out.push(b)
    }
    bg_zeros(out, (4 - entry.1.length() % 4) % 4)
  }
  Bytes::from_array(out[:])
}

///|
fn bg_parse_ok(raw : String) -> Json raise {
  let parsed = @json.parse(raw)
  guard parsed is { "ok": true, "value": value, .. } else {
    fail("Expected ok response, got: " + raw)
  }
  value
}

///|
fn bg_parse_err_code(raw : String) -> String raise {
  let parsed = @json.parse(raw)
  guard parsed is { "ok": false, "error": { "code": String(code), .. }, .. } else {
    fail("Expected error response, got: " + raw)
  }
  code
}

///|
fn bg_scene_has_op26(scene : Bytes) -> Bool {
  for i in 28..<(scene.length() - 3) {
    if scene[i] == b'\x1a' &&
      scene[i + 1] == b'\x00' &&
      scene[i + 2] == b'\x00' &&
      scene[i + 3] == b'\x00' {
      return true
    }
  }
  false
}

///|
test "DOCX bridge hydrates sbix OP_BITMAP_GLYPH PNG and RGBA bytes under source_key with budget and close checks" {
  let ctx = new_context()
  defer close(ctx)
  let png = bg_test_png_2x2()
  let font_bytes = bg_build_sbix_font(png)
  ignore(bg_parse_ok(add_font(ctx, font_bytes.to_fixedarray(), "SbixEmoji")))

  let budget = bg_parse_ok(call(ctx, "{\"operation\":\"budget\"}"))
  let create_req : Json = { "operation": "createDocx", "budget": budget }
  ignore(bg_parse_ok(call(ctx, create_req.stringify())))

  let q = bg_parse_ok(call(ctx, "{\"operation\":\"query\"}"))
  guard q is { "revision": Number(rev_num, ..), .. } else {
    fail("Expected query revision")
  }
  let rev = rev_num.to_int()
  let sel_req : Json = { "operation": "selectAllDocx", "revision": rev }
  let sel = bg_parse_ok(call(ctx, sel_req.stringify()))
  guard sel is { "selection": selection, .. } else {
    fail("Expected selection after selectAllDocx: " + sel.stringify())
  }
  let rep_req : Json = {
    "operation": "replaceRange",
    "revision": rev,
    "selection": selection,
    "text": "A",
  }
  ignore(bg_parse_ok(call(ctx, rep_req.stringify())))

  let layout = bg_parse_ok(call(ctx, "{\"operation\":\"layout\"}"))
  guard layout
    is { "sceneSlot": Number(scene_slot, ..), "images": Array(images), .. } else {
    fail("Unexpected layout response: " + layout.stringify())
  }
  guard take_output(ctx, scene_slot.to_int()) is Some(scene) else {
    fail("Expected layout scene bytes")
  }
  assert_true(bg_scene_has_op26(scene))
  let mut bmp_key = ""
  for item in images {
    if item is String(k) && k.has_prefix("bmp:") {
      bmp_key = k
    }
  }
  assert_true(!bmp_key.is_empty())

  // drawingImage delivers exact validated PNG bytes under source_key.
  let img_req : Json = { "operation": "drawingImage", "key": bmp_key }
  let img_res = bg_parse_ok(call(ctx, img_req.stringify()))
  guard img_res
    is {
      "kind": "encoded",
      "key": String(resp_key),
      "bytes": Number(img_slot, ..),
      "header": { "width": Number(w, ..), "height": Number(h, ..), .. },
      ..
    } else {
    fail("Unexpected drawingImage response: " + img_res.stringify())
  }
  assert_eq(resp_key, bmp_key)
  assert_eq(w.to_int(), 2)
  assert_eq(h.to_int(), 2)
  assert_eq(take_output(ctx, img_slot.to_int()), Some(png))

  // Cold-start renderDocxTarget syncs forked render_probe bitmap cache back to context.probe and exposes imageDimensions.
  let saved_res = bg_parse_ok(call(ctx, "{\"operation\":\"saveDocx\"}"))
  guard saved_res is { "bytes": Number(saved_slot, ..), .. } &&
    take_output(ctx, saved_slot.to_int()) is Some(saved_docx) else {
    fail("Expected saved DOCX bytes")
  }
  let ctx2 = new_context()
  defer close(ctx2)
  ignore(bg_parse_ok(add_font(ctx2, font_bytes.to_fixedarray(), "SbixEmoji")))
  let open_req : Json = {
    "operation": "openDocx",
    "bytes": 0,
    "budget": bg_parse_ok(call(ctx2, "{\"operation\":\"budget\"}")),
  }
  let open_inputs = @common.abi_new_inputs()
  open_inputs.push_owned(saved_docx)
  ignore(
    bg_parse_ok(call(ctx2, open_req.stringify(), inputs=Some(open_inputs))),
  )
  assert_eq(ctx2.probe.bitmap_glyph_bytes(bmp_key), None)
  let target_res = bg_parse_ok(
    call(ctx2, "{\"operation\":\"renderDocxTarget\",\"page\":1}"),
  )
  guard target_res
    is {
      "sceneSlot": Number(target_slot, ..),
      "meta": {
        "images": Array(target_images),
        "imageDimensions": Array(target_dims),
        ..
      },
      ..
    } else {
    fail("Unexpected renderDocxTarget response: " + target_res.stringify())
  }
  guard take_output(ctx2, target_slot.to_int()) is Some(target_scene) else {
    fail("Expected renderDocxTarget scene bytes")
  }
  assert_true(bg_scene_has_op26(target_scene))
  assert_true(target_images.contains(Json(bmp_key)))
  assert_true(
    target_dims.any(d => {
      d
      is {
        "key": String(k),
        "width": Number(dw, ..),
        "height": Number(dh, ..),
        ..
      } &&
      k == bmp_key &&
      dw.to_int() == 2 &&
      dh.to_int() == 2
    }),
  )

  // decodeDocxImageRgba decodes synced PNG bytes into exact RGBA pixels for Node/Native renderers.
  let dec_req : Json = { "operation": "decodeDocxImageRgba", "key": bmp_key }
  let dec_res = bg_parse_ok(call(ctx2, dec_req.stringify()))
  guard dec_res
    is {
      "width": Number(dw, ..),
      "height": Number(dh, ..),
      "bytes": Number(rgba_slot, ..),
      ..
    } else {
    fail("Unexpected decodeDocxImageRgba response: " + dec_res.stringify())
  }
  assert_eq(dw.to_int(), 2)
  assert_eq(dh.to_int(), 2)
  assert_eq(
    take_output(ctx2, rgba_slot.to_int()),
    Some(
      Bytes::from_array([
        b'\xff', b'\x00', b'\x00', b'\xff', b'\x00', b'\xff', b'\x00', b'\xff', b'\x00',
        b'\x00', b'\xff', b'\xff', b'\xff', b'\xff', b'\xff', b'\xff',
      ]),
    ),
  )

  // maxBytes budget and missing-key checks stay enforced.
  let over_req : Json = {
    "operation": "decodeDocxImageRgba",
    "key": bmp_key,
    "maxBytes": 4,
  }
  assert_eq(
    bg_parse_err_code(call(ctx2, over_req.stringify())),
    "limit-exceeded",
  )
  assert_eq(
    bg_parse_err_code(
      call(
        ctx2, "{\"operation\":\"drawingImage\",\"key\":\"bmp:missing:0:1:20x20\"}",
      ),
    ),
    "missing-image",
  )
  assert_eq(
    bg_parse_err_code(
      call(
        ctx2, "{\"operation\":\"decodeDocxImageRgba\",\"key\":\"bmp:missing:0:1:20x20\"}",
      ),
    ),
    "missing-image",
  )

  // Invalid PNG payload injected into cache is rejected by IHDR re-validation.
  ctx2.probe.bitmap_cache["bmp:bad:0:1:2x2"] = b"not-a-png"
  assert_eq(
    bg_parse_err_code(
      call(ctx2, "{\"operation\":\"drawingImage\",\"key\":\"bmp:bad:0:1:2x2\"}"),
    ),
    "bitmap-invalid-image",
  )
  assert_eq(
    bg_parse_err_code(
      call(
        ctx2, "{\"operation\":\"decodeDocxImageRgba\",\"key\":\"bmp:bad:0:1:2x2\"}",
      ),
    ),
    "bitmap-invalid-image",
  )

  // Closing the session clears cached bitmap glyph payloads and byte counters.
  close(ctx2)
  assert_eq(ctx2.probe.bitmap_glyph_bytes(bmp_key), None)
  assert_eq(ctx2.probe.bitmap_cache_bytes, 0)
  close(ctx)
  assert_eq(ctx.probe.bitmap_glyph_bytes(bmp_key), None)
  assert_eq(ctx.probe.bitmap_cache_bytes, 0)
}
