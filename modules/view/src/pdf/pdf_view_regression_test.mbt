///|
/// Targeted regression tests for P58.6 Carbon Review #1 fixes:
/// - P0-3 cross-document cache isolation & ABA NoOp rejection
/// - P0-4 root Transform (`spatial_id = 0U`), local bounds, and viewport Delta patch
/// - P0-5 encrypted PDF fail-closed guard
/// - P0-6 surrogate safety, multi-char `/fi` `/Widths`, and mixed-face fallback runs
/// - P0-7 unbalanced `q`/`Q` isolation in Form XObject and `/SMask`
/// - P1-2 named image `/ColorSpace`, pre-inflate budget, and `ImageMask` `/Decode [1 0]`
/// - P1-3 ISO 32000-1 §9.4.4 `Tc`/`Tw`/`Tz` under scaled `Tm` and inline image `BI..ID..EI`

///|
test "cross-doc cache isolation, ABA NoOp rejection, and encrypted PDF fail-closed" {
  let make_single_img_pdf = (r : Byte, g : Byte, b : Byte) => {
    build_test_pdf(
      [
        (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
        (
          2,
          pdf_ascii(
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
          ),
        ),
        (
          3,
          pdf_ascii(
            "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im 6 0 R >> >> /Contents 5 0 R >>",
          ),
        ),
        (5, make_stream_obj("", pdf_ascii("q 10 0 0 10 0 0 cm /Im Do Q"))),
        (
          6,
          make_stream_obj(
            "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8",
            Bytes::from_array([r, g, b][:]),
          ),
        ),
      ],
      1,
    )
  }
  let c1 = @pdf_reader.PdfContainer::open_bytes(
    make_single_img_pdf(b'\xFF', b'\x00', b'\x00'),
  )
  let c2 = @pdf_reader.PdfContainer::open_bytes(
    make_single_img_pdf(b'\x00', b'\x00', b'\xFF'),
  )
  let s1 = c1.to_initial_state()
  let s2 = c2.to_initial_state()
  let font_env = make_pdf_test_font_env()
  let projector = @pdf.PdfPageProjector::new()
  let r1 = projector.project_page(c1, s1, 0, font_env).unwrap()
  assert_eq(r1.was_incremental, false)
  assert_eq(r1.images[0].rgba[0], b'\xFF')
  assert_eq(r1.images[0].rgba[2], b'\x00')
  let gen1 = r1.scene_delta.target_generation()
  // Project distinct PDF c2 with identical page dimensions, doc_id=1UL, and overlapping 6 0 R.
  let r2 = projector.project_page(c2, s2, 0, font_env).unwrap()
  assert_eq(r2.was_incremental, false)
  assert_true(r2.scene_delta is @scene.Reset(..))
  assert_true(r2.scene_delta.target_generation() > gen1)
  assert_eq(r2.images.length(), 1)
  assert_eq(r2.images[0].rgba[0], b'\x00')
  assert_eq(r2.images[0].rgba[2], b'\xFF')
  assert_eq(r2.metrics.active_resource_bytes, 4L)
  // Distinct PdfState on same container without state_identity MUST NOT emit NoOp.
  let s2_other = s2.with_page_rotation(s2.page_at(0).unwrap().page_id, 90)
  let r2_rot = projector.project_page(c2, s2_other, 0, font_env).unwrap()
  assert_eq(r2_rot.was_incremental, false)
  assert_eq(r2_rot.rotation, 90)

  // Encrypted PDF with unencrypted Catalog/Pages must fail closed in view/pdf.
  let buf : Array[Byte] = []
  let push_s = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  push_s("%PDF-1.7\n")
  let off1 = buf.length()
  push_s("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
  let off2 = buf.length()
  push_s(
    "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>\nendobj\n",
  )
  let off3 = buf.length()
  push_s("3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n")
  let off4 = buf.length()
  push_s("4 0 obj\n<< /Filter /Standard /V 2 /R 3 >>\nendobj\n")
  let xref_off = buf.length()
  push_s("xref\n0 5\n0000000000 65535 f\r\n")
  push_s("\{pdf_pad10(off1)} 00000 n\r\n")
  push_s("\{pdf_pad10(off2)} 00000 n\r\n")
  push_s("\{pdf_pad10(off3)} 00000 n\r\n")
  push_s("\{pdf_pad10(off4)} 00000 n\r\n")
  push_s(
    "trailer\n<< /Size 5 /Root 1 0 R /Encrypt 4 0 R >>\nstartxref\n\{xref_off}\n%%EOF\n",
  )
  let enc_container = @pdf_reader.PdfContainer::open_bytes(
    Bytes::from_array(buf[:]),
  )
  assert_true(enc_container.security().is_encrypted)
  let enc_state = enc_container.to_initial_state()
  assert_true(
    projector.project_page(enc_container, enc_state, 0, font_env)
    is Err("encrypted_pdf_unsupported"),
  )
  assert_true(
    @pdf.project_pdf_page_cold(enc_container, enc_state, 0, font_env)
    is Err("encrypted_pdf_unsupported"),
  )
}

///|
test "root Transform spatial_id=0, local bounds on rotated Image/Glyphs, and viewport delta patch" {
  let content = pdf_ascii(
    "q 20 10 -10 20 50 50 cm /Im Do Q BT /F1 12 Tf 0 1 -1 0 30 80 Tm (Hi) Tj ET",
  )
  let pdf = build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>",
        ),
      ),
      (
        3,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im 4 0 R >> /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >> >> >> /Contents 5 0 R >>",
        ),
      ),
      (
        4,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          Bytes::make(12, b'\xAA'),
        ),
      ),
      (5, make_stream_obj("", content)),
    ],
    1,
  )
  let c = @pdf_reader.PdfContainer::open_bytes(pdf)
  let s = c.to_initial_state()
  let font_env = make_pdf_test_font_env()
  let projector = @pdf.PdfPageProjector::new()
  let r0 = projector.project_page(c, s, 0, font_env).unwrap()
  let player = make_pdf_scene_player(font_env, r0.images)
  assert_true(player.apply_scene_frame(r0.scene_delta) is @scene.Applied(..))
  let sorted0 = player.snapshot_nodes_sorted()
  assert_true(sorted0.length() >= 4)
  // Every emitted node MUST have spatial_id == 0U; first is root Transform, last is Restore.
  for n in sorted0 {
    assert_eq(n.spatial_id, 0U)
  }
  assert_true(
    sorted0[0].op is @scene.Transform(matrix~) &&
    matrix == @scene.Mat2D::identity(),
  )
  assert_eq(sorted0[sorted0.length() - 1].op, @scene.Restore)
  // Inside inner Transforms, Image bounds MUST be {0,0,1,1} and Glyphs bounds local (x==0).
  let mut saw_local_img = false
  let mut saw_local_glyphs = false
  for n in sorted0 {
    match n.op {
      @scene.Image(rect~, ..) => {
        assert_eq(rect, { x: 0.0, y: 0.0, w: 1.0, h: 1.0, })
        assert_eq(n.bounds, { x: 0.0, y: 0.0, w: 1.0, h: 1.0, })
        saw_local_img = true
      }
      @scene.Glyphs(..) => {
        assert_eq(n.bounds.x, 0.0)
        assert_true(n.bounds.y < 0.0)
        saw_local_glyphs = true
      }
      _ => ()
    }
  }
  assert_true(saw_local_img)
  assert_true(saw_local_glyphs)
  // Pan/zoom viewport change emits incremental Patch updating SetViewport + root Transform.
  let pan_zoom_vp : @scene.ViewportSpec = {
    scroll_x: 15.0,
    scroll_y: 25.0,
    width: 200.0,
    height: 100.0,
    zoom: 2.0,
    prefetch_margin: 0.0,
  }
  let dec_before = c.metrics().decoded_content_streams
  let r_vp = projector
    .project_page(c, s, 0, font_env, viewport=pan_zoom_vp)
    .unwrap()
  assert_eq(r_vp.was_incremental, true)
  assert_true(r_vp.scene_delta is @scene.Delta(..))
  assert_eq(c.metrics().decoded_content_streams, dec_before)
  assert_true(player.apply_scene_frame(r_vp.scene_delta) is @scene.Applied(..))
  let cold_vp = @pdf.project_pdf_page_cold(
    c,
    s,
    0,
    font_env,
    viewport=pan_zoom_vp,
  ).unwrap()
  let cold_player = make_pdf_scene_player(font_env, cold_vp.images)
  assert_true(
    cold_player.apply_scene_frame(cold_vp.scene_delta) is @scene.Applied(..),
  )
  assert_eq(player.snapshot_nodes_sorted(), cold_player.snapshot_nodes_sorted())
  assert_true(
    player.snapshot_nodes_sorted()[0].op is @scene.Transform(matrix~) &&
    matrix == pan_zoom_vp.to_spatial_matrix(),
  )
}

///|
test "surrogate safety, multi-char /fi /Widths alignment, mixed-face fallback, and Tc/Tw/Tz scaling" {
  // Primary face covers ASCII 'A'..'Z' and 'f','i' (width 500), NOT U+00E9 ('é') or U+FFFD.
  let face_a = @fonts.FontFaceMetrics::new(
    face_id=11UL,
    version=1UL,
    family="FaceA",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7AU, 500, glyph_id_base=1U),
    default_advance_units=Some(500),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let face_b = @fonts.FontFaceMetrics::new(
    face_id=22UL,
    version=1UL,
    family="FaceB",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x00E9U, 0x00E9U, 600, glyph_id_base=100U),
    default_advance_units=Some(600),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let font_env = @fonts.LayoutFontEnv::new(
    primary_family="FaceA",
    fallback_families=["FaceB"],
    faces=[face_a, face_b],
  )
  // Font F1: /Differences maps 65 -> /fi (2-char ligature!), 66 -> /uniD800 (surrogate!).
  // Widths: [700 400].
  // Font F2: Identity-H with unpaired surrogate code <D800>.
  // Font F3: ToUnicode mapping <01> -> unpaired surrogate <D800>.
  let bad_cmap = pdf_ascii(
    "/CIDInit /ProcSet findresource begin 1 begincodespacerange <00> <FF> endcodespacerange 1 beginbfchar <01> <D800> endbfchar endcmap",
  )
  let content = pdf_ascii(
    "BT /F1 10 Tf 1 0 0 1 10 80 Tm (AC) Tj /F2 10 Tf 1 0 0 1 10 60 Tm <D800> Tj /F3 10 Tf 1 0 0 1 10 40 Tm <01> Tj /F4 10 Tf 1 0 0 1 10 20 Tm <41E942> Tj /F4 1 Tf 12 0 0 12 10 5 Tm 0.25 Tc 0.5 Tw 80 Tz (A B) Tj ET",
  )
  let pdf = build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 100] >>",
        ),
      ),
      (
        3,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources 4 0 R /Contents 5 0 R >>",
        ),
      ),
      (
        4,
        pdf_ascii(
          "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /FaceA /FirstChar 65 /Widths [700 400 500] /Encoding << /BaseEncoding /WinAnsiEncoding /Differences [65 /fi 66 /uniD800] >> >> /F2 << /Type /Font /Subtype /Type0 /BaseFont /FaceA /Encoding /Identity-H >> /F3 << /Type /Font /Subtype /Type1 /BaseFont /FaceA /ToUnicode 6 0 R >> /F4 << /Type /Font /Subtype /Type1 /BaseFont /FaceA /Encoding /WinAnsiEncoding >> >> >>",
        ),
      ),
      (5, make_stream_obj("", content)),
      (6, make_stream_obj("", bad_cmap)),
    ],
    1,
  )
  let c = @pdf_reader.PdfContainer::open_bytes(pdf)
  let res = @pdf.project_pdf_page_cold(c, c.to_initial_state(), 0, font_env).unwrap()
  let player = make_pdf_scene_player(font_env, res.images, extra_font_refs=[
    (11UL, 1UL),
    (22UL, 1UL),
  ])
  assert_true(player.apply_scene_frame(res.scene_delta) is @scene.Applied(..))
  let mut saw_lig_aligned = false
  let mixed_faces : Array[UInt64] = []
  let mut saw_scaled_tm_space = false
  for n in player.snapshot_nodes_sorted() {
    match n.op {
      @scene.Glyphs(face_id~, font_size~, glyphs~, ..) => {
        // /F1 (AC): 'f','i' share width 700 (7.0 px at 10pt), so 'C' MUST sit at 10 + 7 = 17.0!
        if glyphs.length() == 3 &&
          approx_eq(n.bounds.y, 20.0 - 8.0, eps=1.0) &&
          approx_eq(glyphs[0].x, 10.0) {
          assert_true(approx_eq(glyphs[2].x, 17.0))
          saw_lig_aligned = true
        }
        // /F4 <41E942> at y=20 (page_h=100 -> 80.0): must split into 3 runs FaceA(11), FaceB(22), FaceA(11).
        if approx_eq(font_size, 10.0) &&
          approx_eq(glyphs[0].y, 80.0, eps=0.5) &&
          glyphs.length() == 1 {
          mixed_faces.push(face_id)
        }
        // /F4 1 Tf with 12 0 0 12 10 5 Tm, Tc=0.25, Tw=0.5, Tz=80:
        // Glyph 'B' local x = (0.5 + 0.25) + (0.5 + 0.25 + 0.5) = 2.0 -> 2.0 * 12 = 24.0!
        if approx_eq(font_size, 12.0) && glyphs.length() == 3 {
          assert_true(approx_eq(glyphs[2].x, 24.0))
          saw_scaled_tm_space = true
        }
      }
      _ => ()
    }
  }
  assert_true(saw_lig_aligned)
  assert_eq(mixed_faces, [11UL, 22UL, 11UL])
  assert_true(saw_scaled_tm_space)
}

///|
test "unbalanced q/Q in Form XObject and SMask cannot corrupt outer graphics state or scopes" {
  // Outer pushes q + translate + clip, runs Form XObject with 2 extra Qs and 1 extra q,
  // applies /SMask stream with unmatched q + Q, then draws a rect that must still use outer CTM.
  let form_stream = make_stream_obj(
    "/Type /XObject /Subtype /Form /BBox [0 0 100 100]",
    pdf_ascii("Q Q q 50 0 0 50 40 40 cm 0 1 0 rg 0 0 1 1 re f"),
  )
  let smask_stream = make_stream_obj(
    "/Type /XObject /Subtype /Form /BBox [0 0 100 100]",
    pdf_ascii("Q q 80 0 0 80 20 20 cm 1 g 0 0 1 1 re f"),
  )
  let content = pdf_ascii(
    "q 10 20 80 60 re W n /Fm1 Do /GS1 gs 0 0 1 rg 5 5 10 10 re f Q 1 0 0 rg 1 1 5 5 re f",
  )
  let pdf = build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (
        3,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources 4 0 R /Contents 5 0 R >>",
        ),
      ),
      (
        4,
        pdf_ascii(
          "<< /XObject << /Fm1 6 0 R >> /ExtGState << /GS1 << /SMask << /S /Alpha /G 7 0 R >> >> >> >>",
        ),
      ),
      (5, make_stream_obj("", content)),
      (6, form_stream),
      (7, smask_stream),
    ],
    1,
  )
  let c = @pdf_reader.PdfContainer::open_bytes(pdf)
  let res = @pdf.project_pdf_page_cold(
    c,
    c.to_initial_state(),
    0,
    make_pdf_test_font_env(),
  ).unwrap()
  let player = make_pdf_scene_player(make_pdf_test_font_env(), res.images)
  assert_true(player.apply_scene_frame(res.scene_delta) is @scene.Applied(..))
  let mut pushes = 0
  let mut restores = 0
  let mut blue_rect : @scene.Rect? = None
  let mut red_rect : @scene.Rect? = None
  for n in player.snapshot_nodes_sorted() {
    match n.op {
      @scene.Transform(..)
      | @scene.ClipRect(..)
      | @scene.ClipPath(..)
      | @scene.Mask(..)
      | @scene.Layer(..) => pushes += 1
      @scene.Restore => restores += 1
      @scene.FillRect(rect~, color~) => {
        if color.b == b'\xFF' && color.r == b'\x00' {
          blue_rect = Some(rect)
        }
        if color.r == b'\xFF' && color.b == b'\x00' {
          red_rect = Some(rect)
        }
      }
      _ => ()
    }
  }
  assert_eq(pushes, restores)
  // Blue rect (5,5,10,10) at outer CTM (page_h=100) -> (5, 85, 10, 10).
  let br = blue_rect.unwrap()
  assert_true(approx_eq(br.x, 5.0))
  assert_true(approx_eq(br.y, 85.0))
  assert_true(approx_eq(br.w, 10.0))
  assert_true(approx_eq(br.h, 10.0))
  // Red rect (1,1,5,5) after outer Q MUST NOT inherit smask_stream's CTM (80, 0, 0, 80, 20, 20)!
  let rr = red_rect.unwrap()
  assert_true(approx_eq(rr.x, 1.0))
  assert_true(approx_eq(rr.y, 94.0))
  assert_true(approx_eq(rr.w, 5.0))
  assert_true(approx_eq(rr.h, 5.0))
}

///|
test "named image ColorSpace, pre-inflate stream budget, ImageMask /Decode [1 0], and inline image BI..ID..EI" {
  // ImIcc uses named /ColorSpace /CS1 -> [/ICCBased 8 0 R] (must report "/ICCBased", not "/CS1").
  // ImCal uses named /ColorSpace /MyCal -> [/CalRGB << >>] (must decode cleanly).
  // ImHuge is 4096x4096 RGB (expected raw 48 MiB > max_stream_bytes 16 MiB) -> rejected pre-inflate.
  // ImMask is 2x1 1-bit ImageMask with /Decode [1 0] and byte 0x80 (bit0=1 -> on=0 -> opaque, bit1=0 -> on=1 -> transparent).
  // Inline image payload contains '(', '<', '[', and '[EI' before real '\nEI'.
  let content = pdf_ascii(
    "q /ImIcc Do /ImHuge Do /ImCal Do /ImMask Do Q BI /W 2 /H 1 /CS /G /BPC 8 ID (<[EI\nEI q 1 0 0 rg 10 20 30 40 re f Q",
  )
  let pdf = build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (
        3,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources 4 0 R /Contents 5 0 R >>",
        ),
      ),
      (
        4,
        pdf_ascii(
          "<< /ColorSpace << /CS1 [/ICCBased 8 0 R] /MyCal [/CalRGB << /WhitePoint [1 1 1] >>] >> /XObject << /ImIcc 6 0 R /ImCal 7 0 R /ImHuge 9 0 R /ImMask 10 0 R >> >>",
        ),
      ),
      (5, make_stream_obj("", content)),
      (
        6,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /CS1 /BitsPerComponent 8",
          b"\x01\x02\x03",
        ),
      ),
      (
        7,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /MyCal /BitsPerComponent 8",
          b"\x10\x20\x30",
        ),
      ),
      (8, make_stream_obj("/N 3", b"\x00\x01\x02")),
      (
        9,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 4096 /Height 4096 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode",
          b"\x78\x9C\x03\x00\x00\x00\x00\x01",
        ),
      ),
      (
        10,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 1 /ImageMask true /Decode [1 0] /BitsPerComponent 1",
          b"\x80",
        ),
      ),
    ],
    1,
  )
  let c = @pdf_reader.PdfContainer::open_bytes(pdf)
  let res = @pdf.project_pdf_page_cold(
    c,
    c.to_initial_state(),
    0,
    make_pdf_test_font_env(),
  ).unwrap()
  assert_true(
    res.diagnostics.contains(
      @pdf.UnsupportedColorSpace(color_space="/ICCBased", context="image"),
    ),
  )
  assert_true(
    res.diagnostics.contains(
      @pdf.PixelBudgetExceeded(
        obj_ref=@pdf_model.PdfObjRef::new(9, 0),
        required_pixels=4096L * 4096L,
        max_pixels=@pdf.PdfPreviewBudget::default().max_image_pixels,
      ),
    ),
  )
  assert_true(res.diagnostics.contains(@pdf.UnsupportedOperator(op="BI")))
  // Only ImCal (obj 7) and ImMask (obj 10) were decoded (NOT ImIcc or ImHuge).
  assert_eq(res.metrics.decoded_image_streams, 2)
  assert_eq(res.images.length(), 2)
  // ImMask /Decode [1 0]: pixel 0 (bit=1 -> on=0) MUST be opaque (alpha 255), pixel 1 (bit=0 -> on=1) transparent (alpha 0).
  let mask_img = res.images[1]
  assert_eq(mask_img.rgba[3], b'\xFF')
  assert_eq(mask_img.rgba[7], b'\x00')
  // Red rect AFTER inline image MUST still have been tokenized and emitted!
  let player = make_pdf_scene_player(make_pdf_test_font_env(), res.images)
  assert_true(player.apply_scene_frame(res.scene_delta) is @scene.Applied(..))
  let saw_red_after_bi = player
    .snapshot_nodes_sorted()
    .any(n => {
      n.op is @scene.FillRect(rect~, color~) &&
      color.r == b'\xFF' &&
      color.g == b'\x00' &&
      approx_eq(rect.x, 10.0) &&
      approx_eq(rect.y, 40.0)
    })
  assert_true(saw_red_after_bi)
}
