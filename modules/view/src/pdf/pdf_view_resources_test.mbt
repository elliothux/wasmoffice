///|
/// Diagnostic, budget-isolation, save-safety, encoding/ToUnicode, and shared
/// resource cache eviction tests for `wasmoffice/view/pdf`.

///|
test "diagnostics report JPXDecode, MissingFont, PixelBudgetExceeded (0 bytes), and UnsupportedColorSpace while rotate+save succeeds" {
  // 1x1 JPXDecode image (obj 6), 100x100 huge image exceeding pixel budget (obj 7),
  // ICCBased color space (obj 8), missing font /CustomMissingFont.
  let content = pdf_ascii(
    "q /ImJpx Do /ImBig Do /CS1 cs 0.2 0.3 0.4 scn 0 0 10 10 re f 0.1 0.2 0.3 0.4 k 12 0 10 10 re f BT /F1 12 Tf (X) Tj ET Q",
  )
  let pdf = build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 200] >>",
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
          "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /CustomMissingFont >> >> /XObject << /ImJpx 6 0 R /ImBig 7 0 R >> /ColorSpace << /CS1 [/ICCBased 8 0 R] >> >>",
        ),
      ),
      (5, make_stream_obj("", content)),
      (
        6,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /JPXDecode",
          b"\x00\x00\x00\x00",
        ),
      ),
      (
        7,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 100 /Height 100 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          b"\x00",
        ),
      ),
      (8, make_stream_obj("/N 3", b"\x00\x01\x02")),
    ],
    1,
  )
  let container = @pdf_reader.PdfContainer::open_bytes(pdf)
  let init_state = container.to_initial_state()
  let font_env = make_pdf_test_font_env()
  let strict_budget : @pdf.PdfPreviewBudget = {
    ..@pdf.PdfPreviewBudget::default(),
    max_image_pixels: 64L,
    max_resource_bytes: 256L,
  }
  let projector = @pdf.PdfPageProjector::new(budget=strict_budget)
  let res = projector.project_page(container, init_state, 0, font_env).unwrap()
  assert_eq(res.status, @pdf.PartialWithDiagnostics)
  // ZERO bytes allocated for rejected JPXDecode and over-budget images!
  assert_eq(res.metrics.active_resource_bytes, 0L)
  assert_eq(res.metrics.active_resource_count, 0)
  assert_eq(res.images.length(), 0)

  let jpx_ref = @pdf_model.PdfObjRef::new(6, 0)
  let big_ref = @pdf_model.PdfObjRef::new(7, 0)
  assert_true(
    res.diagnostics.contains(
      @pdf.UnsupportedDecoder(obj_ref=jpx_ref, filter="JPXDecode"),
    ),
  )
  assert_true(
    res.diagnostics.contains(@pdf.MissingFont(font_name="CustomMissingFont")),
  )
  assert_true(
    res.diagnostics.contains(
      @pdf.PixelBudgetExceeded(
        obj_ref=big_ref,
        required_pixels=10000L,
        max_pixels=64L,
      ),
    ),
  )
  assert_true(
    res.diagnostics.contains(
      @pdf.UnsupportedColorSpace(color_space="/ICCBased", context="fill"),
    ),
  )
  assert_true(
    res.diagnostics.contains(
      @pdf.UnsupportedColorSpace(color_space="/DeviceCMYK", context="fill"),
    ),
  )

  // Rotating page and saving incrementally MUST STILL succeed without losing original bytes!
  let editor = @pdf_edit.PdfEditor::new(init_state)
  let page_id = init_state.page_at(0).unwrap().page_id
  let rotated = editor.rotate_page(page_id, 90)
  let (saved_bytes, save_metrics) = @pdf_writer.write_incremental_pdf(
    container.to_incremental_source(),
    rotated,
  )
  assert_true(save_metrics.prefix_preserved)
  let reopened = @pdf_reader.PdfContainer::open_bytes(saved_bytes)
  assert_eq(reopened.pages()[0].effective_rotate, 90)
}

///|
test "resource cache shares XObjects across pages, drops bytes on set_visible_pages, and zeroes on close" {
  // 2x2 RGB FlateDecode image (16 bytes RGBA) + 2x2 8-bit SMask (shared across pages 0 & 1)
  // 4x4 RGB raw image (64 bytes RGBA, unique to page 2)
  let rgb_2x2 = make_test_zlib_stored(
    b"\xFF\x00\x00\x00\xFF\x00\x00\x00\xFF\xFF\xFF\x00",
  )
  let smask_2x2 = b"\x80\xFF\x40\x00"
  let rgb_4x4 = Bytes::make(48, b'\x42')
  let pdf = build_test_pdf(
    [
      (1, pdf_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        pdf_ascii(
          "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (
        3,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Sh 6 0 R >> >> /Contents 9 0 R >>",
        ),
      ),
      (
        4,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Sh 6 0 R >> >> /Contents 9 0 R >>",
        ),
      ),
      (
        5,
        pdf_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Big 8 0 R >> >> /Contents 10 0 R >>",
        ),
      ),
      (
        6,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /SMask 7 0 R",
          rgb_2x2,
        ),
      ),
      (
        7,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8",
          smask_2x2,
        ),
      ),
      (
        8,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          rgb_4x4,
        ),
      ),
      (9, make_stream_obj("", pdf_ascii("q 20 0 0 20 10 10 cm /Sh Do Q"))),
      (10, make_stream_obj("", pdf_ascii("q 40 0 0 40 10 10 cm /Big Do Q"))),
    ],
    1,
  )
  let container = @pdf_reader.PdfContainer::open_bytes(pdf)
  let state = container.to_initial_state()
  let font_env = make_pdf_test_font_env()
  let projector = @pdf.PdfPageProjector::new()
  let sh_ref = @pdf_model.PdfObjRef::new(6, 0)
  let big_ref = @pdf_model.PdfObjRef::new(8, 0)

  let r0 = projector.project_page(container, state, 0, font_env).unwrap()
  assert_eq(r0.images.length(), 1)
  // Verify SMask alpha channel was composited into RGBA pixels!
  assert_eq(r0.images[0].rgba[3], 0x80)
  assert_eq(r0.images[0].rgba[7], 0xFF)
  assert_eq(r0.images[0].rgba[11], 0x40)
  assert_eq(r0.images[0].rgba[15], 0x00)
  assert_eq(projector.resource_refcount(sh_ref), 1)
  assert_eq(r0.metrics.active_resource_bytes, 16L)
  let img_decodes_after_p0 = r0.metrics.decoded_image_streams

  // Project page 1 sharing /Sh -> cache hit (0 extra image decodes!), refcount bumps to 2!
  let r1 = projector.project_page(container, state, 1, font_env).unwrap()
  assert_eq(projector.resource_refcount(sh_ref), 2)
  assert_eq(r1.metrics.decoded_image_streams, img_decodes_after_p0)
  assert_eq(r1.metrics.active_resource_bytes, 16L)

  // Project page 2 with /Big (64 bytes RGBA) -> active = 80 bytes.
  let r2 = projector.project_page(container, state, 2, font_env).unwrap()
  assert_eq(projector.resource_refcount(big_ref), 1)
  assert_eq(r2.metrics.active_resource_bytes, 80L)
  assert_eq(r2.metrics.peak_resource_bytes, 80L)

  // Move page 2 out of viewport, keeping pages [0, 1] -> /Big evicted, /Sh still refcount 2.
  projector.set_visible_pages([0, 1])
  assert_eq(projector.resource_refcount(big_ref), 0)
  assert_eq(projector.resource_refcount(sh_ref), 2)
  assert_eq(projector.metrics().active_resource_bytes, 16L)
  assert_eq(projector.metrics().evicted_resource_count, 1)

  // Move page 0 out of viewport, keeping [1] -> /Sh stays alive with refcount 1!
  projector.set_visible_pages([1])
  assert_eq(projector.resource_refcount(sh_ref), 1)
  assert_eq(projector.metrics().active_resource_bytes, 16L)

  // Close projector -> every resource evicted to zero!
  projector.close()
  let end_m = projector.metrics()
  assert_eq(end_m.active_resource_count, 0)
  assert_eq(end_m.active_resource_bytes, 0L)
  assert_true(end_m.evicted_resource_count >= 2)
  assert_eq(end_m.peak_resource_bytes, 80L)
}

///|
test "ToUnicode CMap and MacRomanEncoding decode correctly and font registration invalidates NoOp" {
  let cmap = pdf_ascii(
    "/CIDInit /ProcSet findresource begin 1 begincodespacerange <00> <FF> endcodespacerange 1 beginbfchar <01> <0041> endbfchar 1 beginbfrange <02> <03> <0042> endbfrange endcmap",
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
          "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /LateFont /ToUnicode 6 0 R >> >> >>",
        ),
      ),
      (
        5,
        make_stream_obj(
          "",
          pdf_ascii("BT /F1 12 Tf 1 0 0 1 10 50 Tm <010203> Tj ET"),
        ),
      ),
      (6, make_stream_obj("", cmap)),
    ],
    1,
  )
  let container = @pdf_reader.PdfContainer::open_bytes(pdf)
  let state = container.to_initial_state()
  let projector = @pdf.PdfPageProjector::new()

  // First project without /LateFont registered -> PartialWithDiagnostics + MissingFont.
  let env_missing = make_pdf_test_font_env()
  let r_miss = projector.project_page(container, state, 0, env_missing).unwrap()
  assert_eq(r_miss.status, @pdf.PartialWithDiagnostics)
  assert_true(
    r_miss.diagnostics.contains(@pdf.MissingFont(font_name="LateFont")),
  )

  // Register LateFont -> projector MUST invalidate cache (NOT emit stale NoOp) and return Complete!
  let env_found = make_pdf_test_font_env(families=[
    (10UL, "Helvetica", 1UL),
    (20UL, "LateFont", 1UL),
  ])
  let r_found = projector.project_page(container, state, 0, env_found).unwrap()
  assert_eq(r_found.status, @pdf.Complete)
  assert_eq(r_found.diagnostics, [])
  assert_true(r_found.was_incremental)
  let player = make_pdf_scene_player(env_found, r_found.images, extra_font_refs=[
    (10UL, 1UL),
    (20UL, 1UL),
  ])
  let cold = @pdf.project_pdf_page_cold(container, state, 0, env_found).unwrap()
  assert_true(player.apply_scene_frame(cold.scene_delta) is @scene.Applied(..))
  let mut glyph_count = 0
  for n in player.snapshot_nodes_sorted() {
    if n.op is @scene.Glyphs(face_id~, glyphs~, ..) {
      assert_eq(face_id, 20UL)
      glyph_count += glyphs.length()
    }
  }
  assert_eq(glyph_count, 3)
}

///|
test "1-bit DeviceGray image and node ID bounds check" {
  // 4x2 1-bit DeviceGray image with ASCIIHexDecode: row 0 = 1010 (0xA0), row 1 = 0101 (0x50)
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
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /M1 4 0 R >> >> /Contents 5 0 R >>",
        ),
      ),
      (
        4,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 4 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /ASCIIHexDecode",
          pdf_ascii("A0 50>"),
        ),
      ),
      (5, make_stream_obj("", pdf_ascii("q 4 0 0 2 0 0 cm /M1 Do Q"))),
    ],
    1,
  )
  let container = @pdf_reader.PdfContainer::open_bytes(pdf)
  let res = @pdf.project_pdf_page_cold(
    container,
    container.to_initial_state(),
    0,
    make_pdf_test_font_env(),
  ).unwrap()
  assert_eq(res.status, @pdf.Complete)
  assert_eq(res.images.length(), 1)
  let rgba = res.images[0].rgba
  assert_eq(rgba.length(), 32)
  assert_eq(rgba[0], b'\xFF')
  assert_eq(rgba[4], b'\x00')
  assert_eq(rgba[8], b'\xFF')
  assert_eq(rgba[12], b'\x00')
  assert_eq(rgba[16], b'\x00')
  assert_eq(rgba[20], b'\xFF')
  // Bounds check on 64-bit PDF node IDs.
  assert_true(@pdf.make_pdf_node_id(16UL, 0, 0UL) is Err(_))
  assert_true(@pdf.make_pdf_node_id(1UL, -1, 0UL) is Err(_))
  assert_true(@pdf.make_pdf_node_id(1UL, 0x100000, 0UL) is Err(_))
  assert_true(@pdf.make_pdf_node_id(1UL, 0, 0x100_0000_0000UL) is Err(_))
  assert_eq(
    @pdf.make_pdf_node_id(2UL, 5, 42UL),
    Ok((2UL << 60) | (5UL << 40) | 42UL),
  )
}

///|
test "MacRomanEncoding, Form XObject matrix/BBox/depth guard, SMask /None balance, and byte-budget enforcement" {
  // MacRoman byte 0x8E maps to U+00E9 ('é'), NOT WinAnsi U+017D.
  let mac_face = @fonts.FontFaceMetrics::new(
    face_id=30UL,
    version=1UL,
    family="MacFont",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x00E9U, 0x00E9U, 550, glyph_id_base=77U),
    default_advance_units=Some(500),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let mac_env = @fonts.LayoutFontEnv::new(primary_family="MacFont", faces=[
    mac_face,
  ])
  // Form XObject (obj 6) draws a rect and recursively calls itself via /Fm1 -> hits max_form_depth.
  // Page also tests /GS1 (Alpha SMask) -> ClipRect -> /GSNone (/SMask /None) -> Q balance.
  let content = pdf_ascii(
    "q /GS1 gs 5 5 50 50 re W n /GSNone gs 0 0 10 10 re f /Fm1 Do BT /F1 10 Tf 1 0 0 1 10 20 Tm <8E> Tj ET Q q /Im1 Do /Im2 Do Q",
  )
  let form_stream = make_stream_obj(
    "/Type /XObject /Subtype /Form /BBox [0 0 40 40] /Matrix [1 0 0 1 10 10] /Resources << /XObject << /Fm1 6 0 R >> >>",
    pdf_ascii("0 0.5 0 rg 2 2 10 10 re f /Fm1 Do"),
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
          "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /MacFont /Encoding /MacRomanEncoding >> >> /ExtGState << /GS1 << /SMask << /S /Alpha /G 7 0 R >> >> /GSNone << /SMask /None >> >> /XObject << /Fm1 6 0 R /Im1 8 0 R /Im2 9 0 R >> >>",
        ),
      ),
      (5, make_stream_obj("", content)),
      (6, form_stream),
      (
        7,
        make_stream_obj(
          "/Type /XObject /Subtype /Form /BBox [0 0 20 20]",
          pdf_ascii("1 g 0 0 20 20 re f"),
        ),
      ),
      // 2x2 RGB raw = 16 bytes RGBA (fits in 24-byte remaining budget).
      (
        8,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          Bytes::make(12, b'\x7F'),
        ),
      ),
      // Second 2x2 RGB raw = 16 bytes RGBA (pushes active > max_resource_bytes -> rejected with 0 extra bytes!).
      (
        9,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          Bytes::make(12, b'\x22'),
        ),
      ),
    ],
    1,
  )
  let container = @pdf_reader.PdfContainer::open_bytes(pdf)
  let budget : @pdf.PdfPreviewBudget = {
    ..@pdf.PdfPreviewBudget::default(),
    max_form_depth: 2,
    max_resource_bytes: 200L,
  }
  let res = @pdf.project_pdf_page_cold(
    container,
    container.to_initial_state(),
    0,
    mac_env,
    budget~,
  ).unwrap()
  // Recursive Form XObject must emit PartialWithDiagnostics (no infinite loop!).
  assert_eq(res.status, @pdf.PartialWithDiagnostics)
  assert_true(
    res.diagnostics.any(d => {
      d is @pdf.MalformedContentStream(detail~) &&
      detail.contains("max_form_depth")
    }),
  )
  let player = make_pdf_scene_player(mac_env, res.images, extra_font_refs=[
    (30UL, 1UL),
  ])
  assert_true(player.apply_scene_frame(res.scene_delta) is @scene.Applied(..))
  let mut pushes = 0
  let mut restores = 0
  let mut saw_mac_glyph = false
  for node in player.snapshot_nodes_sorted() {
    match node.op {
      @scene.ClipRect(..)
      | @scene.ClipPath(..)
      | @scene.Mask(..)
      | @scene.Layer(..)
      | @scene.Transform(..) => pushes += 1
      @scene.Restore => restores += 1
      @scene.Glyphs(face_id=30UL, glyphs~, ..) =>
        if glyphs.length() == 1 && glyphs[0].glyph_id == 77U {
          saw_mac_glyph = true
        }
      _ => ()
    }
  }
  assert_eq(pushes, restores)
  assert_true(saw_mac_glyph)
  // Now test tight byte budget with 2 images (no Form XObjects consuming cache bytes).
  let img_only_pdf = build_test_pdf(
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
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /A 4 0 R /B 5 0 R >> >> /Contents 6 0 R >>",
        ),
      ),
      (
        4,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          Bytes::make(12, b'\x11'),
        ),
      ),
      (
        5,
        make_stream_obj(
          "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8",
          Bytes::make(12, b'\x22'),
        ),
      ),
      (6, make_stream_obj("", pdf_ascii("q 10 0 0 10 0 0 cm /A Do /B Do Q"))),
    ],
    1,
  )
  let c2 = @pdf_reader.PdfContainer::open_bytes(img_only_pdf)
  let byte_budget : @pdf.PdfPreviewBudget = {
    ..@pdf.PdfPreviewBudget::default(),
    max_image_pixels: 100L,
    max_resource_bytes: 20L,
  }
  let proj2 = @pdf.PdfPageProjector::new(budget=byte_budget)
  let r_tight = proj2
    .project_page(c2, c2.to_initial_state(), 0, mac_env)
    .unwrap()
  assert_eq(r_tight.status, @pdf.PartialWithDiagnostics)
  assert_eq(r_tight.images.length(), 1)
  assert_eq(r_tight.metrics.active_resource_bytes, 16L)
  assert_true(
    r_tight.diagnostics.contains(
      @pdf.PixelBudgetExceeded(
        obj_ref=@pdf_model.PdfObjRef::new(5, 0),
        required_pixels=4L,
        max_pixels=1L,
      ),
    ),
  )
  proj2.evict_offscreen_pages()
  assert_eq(proj2.metrics().active_resource_bytes, 16L)
  proj2.close()
  assert_eq(proj2.metrics().active_resource_bytes, 0L)
}
