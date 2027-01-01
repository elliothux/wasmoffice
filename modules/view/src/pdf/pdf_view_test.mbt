///|
/// Black-box tests for `wasmoffice/view/pdf`:
/// - Content stream tokenization & `/Contents` array boundary safety
/// - Exact page viewport transforms (0/90/180/270) and CropBox handling
/// - Multi-page mixed text + rect/path + alpha + clip + SMask projection
/// - Rotate 0->90->180->270 + undo + page jump + incremental vs cold parity
/// - On-demand visible-only decoding (offscreen `/Contents` untouched)

///|
fn pdf_ascii(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  for i in 0..<s.length() {
    out.push(s[i].to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn pdf_concat(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for p in parts {
    for i in 0..<p.length() {
      out.push(p[i])
    }
  }
  Bytes::from_array(out[:])
}

///|
fn pdf_pad10(v : Int32) -> String {
  let s = v.to_string()
  let sb = StringBuilder()
  let mut k = 10 - s.length()
  while k > 0 {
    sb.write_char('0')
    k -= 1
  }
  sb.write_string(s)
  sb.to_string()
}

///|
fn build_test_pdf(objects : Array[(Int32, Bytes)], root_num : Int32) -> Bytes {
  let buf : Array[Byte] = []
  let push_str = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  let push_bytes = (b : Bytes) => {
    for i in 0..<b.length() {
      buf.push(b[i])
    }
  }
  push_str("%PDF-1.7\n")
  let offsets : Map[Int32, Int32] = Map([])
  let mut max_num = 0
  for item in objects {
    let (num, body) = item
    if num > max_num {
      max_num = num
    }
    offsets[num] = buf.length()
    push_str("\{num} 0 obj\n")
    push_bytes(body)
    push_str("\nendobj\n")
  }
  let xref_off = buf.length()
  push_str("xref\n0 \{max_num + 1}\n0000000000 65535 f\r\n")
  for num in 1..<=max_num {
    match offsets.get(num) {
      Some(off) => push_str("\{pdf_pad10(off)} 00000 n\r\n")
      None => push_str("0000000000 65535 f\r\n")
    }
  }
  push_str(
    "trailer\n<< /Size \{max_num + 1} /Root \{root_num} 0 R >>\nstartxref\n\{xref_off}\n%%EOF\n",
  )
  Bytes::from_array(buf[:])
}

///|
fn make_stream_obj(dict_entries : String, data : Bytes) -> Bytes {
  let head = if dict_entries.is_empty() {
    "<< /Length \{data.length()} >>\nstream\n"
  } else {
    "<< \{dict_entries} /Length \{data.length()} >>\nstream\n"
  }
  pdf_concat([pdf_ascii(head), data, pdf_ascii("\nendstream")])
}

///|
fn make_test_zlib_stored(payload : Bytes) -> Bytes {
  let len = payload.length()
  let mut s1 = 1U
  let mut s2 = 0U
  for i in 0..<len {
    s1 = (s1 + payload[i].to_uint()) % 65521U
    s2 = (s2 + s1) % 65521U
  }
  let adler = (s2 << 16) | s1
  let out : Array[Byte] = [
    0x78,
    0x01,
    0x01,
    (len & 0xFF).to_byte(),
    ((len >> 8) & 0xFF).to_byte(),
    ((len ^ 0xFFFF) & 0xFF).to_byte(),
    (((len ^ 0xFFFF) >> 8) & 0xFF).to_byte(),
  ]
  for i in 0..<len {
    out.push(payload[i])
  }
  out.push(((adler >> 24) & 0xFFU).to_byte())
  out.push(((adler >> 16) & 0xFFU).to_byte())
  out.push(((adler >> 8) & 0xFFU).to_byte())
  out.push((adler & 0xFFU).to_byte())
  Bytes::from_array(out[:])
}

///|
fn make_pdf_test_font_env(
  families~ : Array[(UInt64, String, UInt64)] = [(10UL, "Helvetica", 1UL)],
) -> @fonts.LayoutFontEnv {
  let faces : Array[@fonts.FontFaceMetrics] = []
  for entry in families {
    let (id, fam, ver) = entry
    faces.push(
      @fonts.FontFaceMetrics::new(
        face_id=id,
        version=ver,
        family=fam,
        weight=400,
        italic=false,
        units_per_em=1000,
        ascent=800,
        descent=200,
        line_gap=0,
        languages=["en"],
        glyph_map=@fonts.glyph_range_map(0x20U, 0xFFU, 500, glyph_id_base=1U),
        default_advance_units=Some(500),
        covers_unmapped=false,
        glyph_id_salt=0U,
      ),
    )
  }
  let primary = if families.is_empty() { "None" } else { families[0].1 }
  @fonts.LayoutFontEnv::new(
    primary_family=primary,
    faces=ReadOnlyArray::from_array(faces),
  )
}

///|
fn make_pdf_scene_player(
  font_env : @fonts.LayoutFontEnv,
  images : ReadOnlyArray[@pdf.PdfDecodedImage],
  extra_font_refs~ : Array[(UInt64, UInt64)] = [(10UL, 1UL)],
) -> @scene.ScenePlayer {
  ignore(font_env)
  let player = @scene.ScenePlayer::new()
  for f in extra_font_refs {
    player.register_resource(@scene.ResourceRef::new(f.0, f.1, @scene.FontFace))
  }
  for img in images {
    player.register_resource(
      @scene.ResourceRef::new(img.img_id, img.img_ver, @scene.Image),
    )
  }
  player
}

///|
fn approx_eq(a : Double, b : Double, eps~ : Double = 1.0e-3) -> Bool {
  (a - b).abs() <= eps
}

///|
fn build_multipage_rich_pdf() -> Bytes {
  // Page 0: MediaBox [0 0 200 100], CropBox [10 20 190 90] (180x70)
  // Concatenated /Contents array testing boundary separation + comment termination.
  // Contains fill rect, clip rect, alpha ExtGState, SMask Form XObject, path, and text.
  let p0_part1 = pdf_ascii(
    "q 0.2 0.4 0.8 rg 20 30 40 20 re f % trailing comment",
  )
  let p0_part2 = pdf_ascii(
    "/GS1 gs 30 30 50 30 re W n 1 0 0 rg 30 30 30 20 re f 0 0 0 rg BT /F1 12 Tf 1 0 0 1 20 60 Tm (Hi) Tj ET Q",
  )
  let mask_form = make_stream_obj(
    "/Type /XObject /Subtype /Form /BBox [0 0 100 100]",
    pdf_ascii("0.5 g 10 10 80 80 re f"),
  )
  let p1_content = pdf_ascii(
    "q 0.1 0.8 0.2 rg 10 10 60 30 re f BT /F1 10 Tf (P1) Tj ET Q",
  )
  let p2_content = pdf_ascii("q 0.9 0.1 0.1 rg 5 5 50 25 re f Q")
  build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 200 100] /Resources 6 0 R >>",
        ),
      ),
      (
        3,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /CropBox [10 20 190 90] /Contents [7 0 R 8 0 R] >>",
        ),
      ),
      (4, pdf_ascii("<< /Type /Page /Parent 2 0 R /Contents 9 0 R >>")),
      (5, pdf_ascii("<< /Type /Page /Parent 2 0 R /Contents 10 0 R >>")),
      (
        6,
        pdf_ascii(
          "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> /ExtGState << /GS1 << /Type /ExtGState /ca 0.5 /CA 0.75 /SMask << /Type /Mask /S /Alpha /G 11 0 R >> >> >> >>",
        ),
      ),
      (7, make_stream_obj("", p0_part1)),
      (8, make_stream_obj("", p0_part2)),
      (9, make_stream_obj("", p1_content)),
      (10, make_stream_obj("", p2_content)),
      (11, mask_form),
    ],
    1,
  )
}

///|
test "content lexer handles escapes, balanced parens, hex, arrays, dicts, and stream boundaries" {
  let merged = @pdf.concat_content_streams([
    pdf_ascii("10 20%comment"),
    pdf_ascii("30 (a(b)\\(c\\)\\041) <48695> [/F1 << /K 12.5 >>] /A#20B Tj"),
  ])
  let (tokens, diags) = @pdf.tokenize_content_stream(merged)
  assert_eq(diags, [])
  assert_eq(tokens[0], @pdf.Int(10L))
  assert_eq(tokens[1], @pdf.Int(20L))
  assert_eq(tokens[2], @pdf.Int(30L))
  assert_eq(tokens[3], @pdf.Str(pdf_ascii("a(b)(c)!")))
  assert_eq(tokens[4], @pdf.Str(b"\x48\x69\x50"))
  assert_eq(
    tokens[5],
    @pdf.Array([@pdf.Name("F1"), @pdf.Dict([("K", @pdf.Real(12.5))])]),
  )
  assert_eq(tokens[6], @pdf.Name("A B"))
  assert_eq(tokens[7], @pdf.Op("Tj"))
}

///|
test "page viewport transform maps CropBox corners across 0, 90, 180, 270 clockwise rotations" {
  let box : @pdf_model.PdfRect = {
    llx: 10.0,
    lly: 20.0,
    urx: 190.0,
    ury: 90.0,
  }
  let (w0, h0, m0) = @pdf.page_viewport_transform(box, 0)
  assert_eq((w0, h0), (180.0, 70.0))
  assert_true(approx_eq(m0.a * 10.0 + m0.c * 90.0 + m0.e, 0.0))
  assert_true(approx_eq(m0.b * 10.0 + m0.d * 90.0 + m0.f, 0.0))
  let (w90, h90, m90) = @pdf.page_viewport_transform(box, 90)
  assert_eq((w90, h90), (70.0, 180.0))
  assert_true(approx_eq(m90.a * 10.0 + m90.c * 20.0 + m90.e, 0.0))
  assert_true(approx_eq(m90.b * 10.0 + m90.d * 20.0 + m90.f, 0.0))
  let (w180, h180, m180) = @pdf.page_viewport_transform(box, 180)
  assert_eq((w180, h180), (180.0, 70.0))
  assert_true(approx_eq(m180.a * 190.0 + m180.c * 20.0 + m180.e, 0.0))
  assert_true(approx_eq(m180.b * 190.0 + m180.d * 20.0 + m180.f, 0.0))
  let (w270, h270, m270) = @pdf.page_viewport_transform(box, 270)
  assert_eq((w270, h270), (70.0, 180.0))
  assert_true(approx_eq(m270.a * 190.0 + m270.c * 90.0 + m270.e, 0.0))
  assert_true(approx_eq(m270.b * 190.0 + m270.d * 90.0 + m270.f, 0.0))
}

///|
test "multi-page rich PDF rotates 0->90->180->270, undoes, jumps, and decodes only visible pages" {
  let bytes = build_multipage_rich_pdf()
  let container = @pdf_reader.PdfContainer::open_bytes(bytes)
  assert_eq(container.metrics().decoded_content_streams, 0)
  let init_state = container.to_initial_state()
  let editor = @pdf_edit.PdfEditor::new(init_state)
  let font_env = make_pdf_test_font_env()
  let projector = @pdf.PdfPageProjector::new()
  let p0_id = init_state.page_at(0).unwrap().page_id

  // Project page 0 only — pages 1 and 2 must NEVER be decoded!
  let r0 = projector
    .project_page(
      container,
      editor.state(),
      0,
      font_env,
      doc_version=1UL,
      state_identity=editor.snapshot().state_identity(),
    )
    .unwrap()
  assert_eq(r0.status, @pdf.Complete)
  assert_eq(r0.diagnostics, [])
  assert_eq((r0.page_width, r0.page_height, r0.rotation), (180.0, 70.0, 0))
  assert_eq(r0.was_incremental, false)
  // Decoded streams: 2 parts of page 0 /Contents + 1 SMask Form XObject = 3.
  assert_eq(container.metrics().decoded_content_streams, 3)
  assert_eq(r0.metrics.parsed_pages_count, 1)

  let player = make_pdf_scene_player(font_env, r0.images)
  assert_true(player.apply_scene_frame(r0.scene_delta) is @scene.Applied(..))
  let nodes0 = player.snapshot_nodes_sorted()
  let mut has_mask = false
  let mut has_clip = false
  let mut has_alpha_rect = false
  let mut push_count = 0
  let mut restore_count = 0
  let mut first_blue_rect : @scene.Rect? = None
  for node in nodes0 {
    match node.op {
      @scene.Mask(mask_kind=@scene.Alpha, prims~, ..) => {
        has_mask = true
        assert_true(!prims.is_empty())
        push_count += 1
      }
      @scene.ClipRect(..) | @scene.ClipPath(..) => {
        has_clip = true
        push_count += 1
      }
      @scene.Layer(..) | @scene.Transform(..) => push_count += 1
      @scene.Restore => restore_count += 1
      @scene.FillRect(rect~, color~) => {
        if color.r == b'\x33' && color.g == b'\x66' && color.b == b'\xCC' {
          first_blue_rect = Some(rect)
        }
        if color.r == b'\xFF' && color.g == b'\x00' && color.b == b'\x00' {
          assert_eq(color.a, 128)
          has_alpha_rect = true
        }
      }
      _ => ()
    }
  }
  assert_true(has_mask)
  assert_true(has_clip)
  assert_true(has_alpha_rect)
  assert_eq(push_count, restore_count)
  // PDF rect (20, 30, w=40, h=20) on CropBox [10 20 190 90] at rot 0 -> (10, 40, 40, 20).
  let br0 = first_blue_rect.unwrap()
  assert_true(approx_eq(br0.x, 10.0))
  assert_true(approx_eq(br0.y, 40.0))
  assert_true(approx_eq(br0.w, 40.0))
  assert_true(approx_eq(br0.h, 20.0))

  // Unchanged call returns NoOp incremental delta with ZERO extra decoding!
  let decoded_before_noop = container.metrics().decoded_content_streams
  let r0_noop = projector
    .project_page(
      container,
      editor.state(),
      0,
      font_env,
      doc_version=1UL,
      state_identity=editor.snapshot().state_identity(),
    )
    .unwrap()
  assert_eq(r0_noop.was_incremental, true)
  assert_eq(r0_noop.scene_delta.ops(), [])
  assert_eq(container.metrics().decoded_content_streams, decoded_before_noop)
  assert_true(
    player.apply_scene_frame(r0_noop.scene_delta) is @scene.Applied(..),
  )

  // Rotate 0 -> 90 -> 180 -> 270 and verify Reset, exact dimensions, Transform for rotated text,
  // and node-for-node parity with cold projection!
  let expected_dims = [
    (70.0, 180.0, 90),
    (180.0, 70.0, 180),
    (70.0, 180.0, 270),
  ]
  for i in 0..<expected_dims.length() {
    let (ew, eh, rot) = expected_dims[i]
    let next_state = editor.rotate_page(p0_id, rot)
    let res = projector
      .project_page(
        container,
        next_state,
        0,
        font_env,
        doc_version=(i + 2).to_uint64(),
        state_identity=editor.snapshot().state_identity(),
      )
      .unwrap()
    assert_eq(res.was_incremental, false)
    assert_true(res.scene_delta is @scene.Reset(..))
    assert_eq((res.page_width, res.page_height, res.rotation), (ew, eh, rot))
    assert_true(player.apply_scene_frame(res.scene_delta) is @scene.Applied(..))
    let cold = @pdf.project_pdf_page_cold(
      container,
      next_state,
      0,
      font_env,
      doc_version=(i + 2).to_uint64(),
    ).unwrap()
    let cold_player = make_pdf_scene_player(font_env, cold.images)
    assert_true(
      cold_player.apply_scene_frame(cold.scene_delta) is @scene.Applied(..),
    )
    assert_eq(
      player.snapshot_nodes_sorted(),
      cold_player.snapshot_nodes_sorted(),
    )
    if rot == 90 {
      // Rotated page text MUST emit a Transform op around Glyphs.
      let saw_transform = player
        .snapshot_nodes_sorted()
        .any(n => n.op is @scene.Transform(..))
      assert_true(saw_transform)
    }
  }

  // Undo back to 180 degrees -> matches cold projection 100%.
  let undone = editor.undo().unwrap()
  let r_undo = projector
    .project_page(
      container,
      undone,
      0,
      font_env,
      doc_version=5UL,
      state_identity=editor.snapshot().state_identity(),
    )
    .unwrap()
  assert_eq(r_undo.rotation, 180)
  assert_true(
    player.apply_scene_frame(r_undo.scene_delta) is @scene.Applied(..),
  )

  // Viewport zoom change on same page/rotation emits incremental Patch delta matching cold!
  let zoomed_vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 180.0,
    height: 70.0,
    zoom: 2.0,
    prefetch_margin: 0.0,
  }
  let r_zoom = projector
    .project_page(
      container,
      undone,
      0,
      font_env,
      doc_version=5UL,
      state_identity=editor.snapshot().state_identity(),
      viewport=zoomed_vp,
    )
    .unwrap()
  assert_eq(r_zoom.was_incremental, true)
  assert_true(r_zoom.scene_delta is @scene.Delta(..))
  assert_true(
    player.apply_scene_frame(r_zoom.scene_delta) is @scene.Applied(..),
  )
  let cold_zoom = @pdf.project_pdf_page_cold(
    container,
    undone,
    0,
    font_env,
    doc_version=5UL,
    viewport=zoomed_vp,
  ).unwrap()
  let cold_zoom_player = make_pdf_scene_player(font_env, cold_zoom.images)
  assert_true(
    cold_zoom_player.apply_scene_frame(cold_zoom.scene_delta)
    is @scene.Applied(..),
  )
  assert_eq(
    player.snapshot_nodes_sorted(),
    cold_zoom_player.snapshot_nodes_sorted(),
  )

  // Jump directly to page 2 (skipping page 1!) -> page 1 /Contents stays undecoded.
  let before_jump = container.metrics().decoded_content_streams
  let r2 = projector
    .project_page(
      container,
      undone,
      2,
      font_env,
      doc_version=5UL,
      state_identity=editor.snapshot().state_identity(),
    )
    .unwrap()
  assert_eq(r2.page_index, 2)
  assert_eq(r2.was_incremental, false)
  assert_eq(container.metrics().decoded_content_streams, before_jump + 1)
}
