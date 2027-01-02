///|
/// End-to-end pure in-memory tests for P58.8D (`OP-PDF-003` and `OP-PDF-004`).

///|
test "OP-PDF-004: irreversible full-rewrite physical redaction, residue verification, host cleanup failure lock, and history cut" {
  let orig = p8d_build_redaction_pdf()
  let s = @pdf.PdfSdkSession::open_bytes(
    orig,
    source_id="secret.pdf",
    source_version=5UL,
  )
  assert_eq(s.open_metrics().xref_sections_parsed, 2)
  // Perform a prior edit so undo history is non-empty before redaction.
  let p0_id = s.page_at(0).unwrap().page_id
  ignore(s.rotate_page(p0_id, 90))
  assert_true(s.can_undo())

  let targets : Array[@model.RedactionTarget] = [
    @model.TextMarker(
      page_index=0,
      secret_text="SECRET_TEXT_ALPHA",
      rect=Some({ llx: 70.0, lly: 690.0, urx: 240.0, ury: 712.0, }),
    ),
    @model.TextMarker(page_index=0, secret_text="TOP_SECRET_BETA", rect=None),
    @model.TextMarker(page_index=0, secret_text="SECRET_FORM_GAMMA", rect=None),
    @model.TextMarker(page_index=0, secret_text="SECRET_META_DELTA", rect=None),
    @model.ImageRegion(page_index=0, image_name="ImSecret", rect=None),
  ]
  // Validation guards: empty targets, OOB page_index, missing image name.
  guard s.apply_redactions([]) is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for empty redaction targets")
  }
  guard s.apply_redactions([
      @model.TextMarker(page_index=9, secret_text="X", rect=None),
    ])
    is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for OOB page_index")
  }
  guard s.apply_redactions([
      @model.ImageRegion(page_index=0, image_name="NoSuchImg", rect=None),
    ])
    is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for missing image XObject")
  }
  // Cancelled token guard.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="stop")
  guard s.apply_redactions(targets, cancel~) is Err(@model.Cancelled(..)) else {
    fail("expected Cancelled")
  }

  // Run real redaction!
  let receipt = match s.apply_redactions(targets) {
    Ok(r) => r
    Err(e) => fail("expected redaction success, got \{e.message()}")
  }
  assert_eq(receipt.verified_zero_residue, true)
  assert_eq(receipt.target_count, 5)
  // History MUST NOT be cut before host confirms replacement & cleanup!
  assert_true(s.can_undo())
  assert_eq(s.pending_redaction_id(), Some(receipt.redaction_id))

  // Inspect rewritten clean PDF independently: single revision, zero /Prev, zero secrets,
  // opaque black box drawn, unrelated text & page 2 & /ImKeep preserved, /ImSecret black!
  let out = receipt.redacted_bytes
  assert_true(!bytes_contain_ascii(out, "/Prev"))
  assert_true(!bytes_contain_ascii(out, "SECRET_TEXT_ALPHA"))
  assert_true(!bytes_contain_ascii(out, "SECRET_BETA"))
  assert_true(!bytes_contain_ascii(out, "SECRET_FORM_GAMMA"))
  assert_true(!bytes_contain_ascii(out, "SECRET_META_DELTA"))
  assert_true(!bytes_contain_ascii(out, "SECRET_ORPHAN_OLD"))
  assert_true(!bytes_contain_ascii(out, "SECRET_ORPHAN_REV2"))
  assert_true(bytes_contain_ascii(out, "PUBLIC_KEEP_TEXT"))
  assert_true(bytes_contain_ascii(out, "UNRELATED_PAGE_TWO"))
  assert_true(bytes_contain_ascii(out, "0 0 0 rg"))
  assert_true(bytes_contain_ascii(out, "re f"))
  let reopened = @pdf.PdfSdkSession::open_bytes(out)
  assert_eq(reopened.open_metrics().xref_sections_parsed, 1)
  assert_eq(reopened.page_count(), 2)
  assert_eq(reopened.page_at(0).unwrap().effective_rotate, 90)
  let p0_dict = reopened.resolve_object(reopened.page_at(0).unwrap().obj_ref)
  let res_ref = p0_dict.dict_get("Resources").unwrap().as_ref().unwrap()
  let xobjs = reopened.resolve_object(res_ref).dict_get("XObject").unwrap()
  let im_sec_ref = xobjs.dict_get("ImSecret").unwrap().as_ref().unwrap()
  let im_sec_bytes = reopened.decode_stream(reopened.resolve_object(im_sec_ref))
  assert_eq(im_sec_bytes.length(), 48)
  for i in 0..<im_sec_bytes.length() {
    assert_eq(im_sec_bytes[i], 0)
  }
  let im_keep_ref = xobjs.dict_get("ImKeep").unwrap().as_ref().unwrap()
  let im_keep_bytes = reopened.decode_stream(
    reopened.resolve_object(im_keep_ref),
  )
  assert_eq(im_keep_bytes, b"\x0A\xB0\xC0\x0A\xB0\xC1\x0A\xB0\xC2\x0A\xB0\xC3")

  // Branch A (!host_replacement_ok): original & history preserved, replay rejected, fresh apply allowed.
  assert_eq(
    s.confirm_redaction_replacement(receipt.redaction_id, false, true),
    Err(@model.IoError(reason="redaction_host_replacement_failed")),
  )
  assert_eq(s.redaction_cleanup_failed(), true)
  assert_eq(s.pending_redaction_id(), None)
  assert_true(s.can_undo())
  assert_eq(s.source_version().value(), 5UL)
  assert_eq(
    s.confirm_redaction_replacement(receipt.redaction_id, true, true),
    Err(@model.IoError(reason="redaction_host_replacement_failed")),
  )

  // Branch B (host_replacement_ok=true, host_cleanup_ok=false): irreversible swap + freeze until (id, true, true).
  let receipt2 = s.apply_redactions(targets).unwrap()
  assert_eq(
    s.confirm_redaction_replacement(receipt2.redaction_id, true, false),
    Err(@model.IoError(reason="redaction_host_cleanup_failed")),
  )
  assert_eq(s.redaction_cleanup_failed(), true)
  assert_eq(s.pending_redaction_id(), Some(receipt2.redaction_id))
  assert_eq(s.can_undo(), false)
  assert_eq(s.source_version().value(), 6UL)
  let p0_clean = s.page_at(0).unwrap().page_id
  p8d_assert_cleanup_frozen(
    () => ignore(s.rotate_page(p0_clean, 180)),
    "rotate",
  )
  p8d_assert_cleanup_frozen(
    () => ignore(s.begin_save(target=@common.Primary(s.primary_target_id()))),
    "begin_save",
  )
  assert_eq(
    s.confirm_redaction_replacement(receipt2.redaction_id, true, true),
    Ok(()),
  )
  assert_eq(s.redaction_cleanup_failed(), false)
  assert_eq(s.pending_redaction_id(), None)
  assert_eq(s.can_undo(), false)
  assert_eq(s.can_redo(), false)
  assert_eq(s.undo(), false)
  assert_eq(s.redo(), false)
  assert_eq(s.is_dirty(), false)
  assert_eq(s.export_tx_log().entries.length(), 0)
  assert_eq(s.source_version().value(), 6UL)
  assert_eq(s.open_metrics().xref_sections_parsed, 1)
  // Post-cleanup rotate + primary save MUST NEVER write pre-redaction secrets back!
  ignore(s.rotate_page(p0_clean, 180))
  let post_bytes = s
    .begin_save(target=@common.Primary(s.primary_target_id()))
    .output_bytes()
  assert_true(!bytes_contain_ascii(post_bytes, "SECRET_TEXT_ALPHA"))
  assert_true(!bytes_contain_ascii(post_bytes, "SECRET_BETA"))
  assert_true(!bytes_contain_ascii(post_bytes, "SECRET_ORPHAN_OLD"))
  assert_true(bytes_contain_ascii(post_bytes, "PUBLIC_KEEP_TEXT"))
}

///|
test "OP-PDF-004: partial ImageRegion redaction, JPXDecode full redaction, unsaved annot/form redaction, and security guards" {
  // 1. Partial ImageRegion: 4x2 RGB image, redact left half [0..2, 0..2].
  let px : Array[Byte] = []
  for y in 0..<2 {
    for x in 0..<4 {
      px.push((50 + x * 40).to_byte())
      px.push((100 + y * 50).to_byte())
      px.push((180 - x * 20).to_byte())
    }
  }
  let img_data = Bytes::from_array(px[:])
  let pdf_part = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 200 200] /Resources << /XObject << /Im1 4 0 R >> >> >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (
        4,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 4 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length \{img_data.length()} >>\nstream\n",
          ),
          img_data,
          ascii("\nendstream"),
        ]),
      ),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let sp = @pdf.PdfSdkSession::open_bytes(pdf_part)
  let rp = match
    sp.apply_redactions([
      @model.ImageRegion(
        page_index=0,
        image_name="/Im1",
        rect=Some({ llx: 0.0, lly: 0.0, urx: 2.0, ury: 2.0, }),
      ),
    ]) {
    Ok(r) => r
    Err(e) => fail("partial image redaction failed: \{e.message()}")
  }
  let rep = @pdf.PdfSdkSession::open_bytes(rp.redacted_bytes)
  let p0d = rep.resolve_object(rep.page_at(0).unwrap().obj_ref)
  let res_v = match p0d.dict_get("Resources") {
    Some(r) => r
    None =>
      rep
      .resolve_object(p0d.dict_get("Parent").unwrap().as_ref().unwrap())
      .dict_get("Resources")
      .unwrap()
  }
  let im_ref = res_v
    .dict_get("XObject")
    .unwrap()
    .dict_get("Im1")
    .unwrap()
    .as_ref()
    .unwrap()
  let dec_px = rep.decode_stream(rep.resolve_object(im_ref))
  assert_eq(dec_px.length(), 24)
  // Left 2 pixels of both rows are black (0,0,0); right 2 pixels untouched!
  for y in 0..<2 {
    for x in 0..<4 {
      let idx = (y * 4 + x) * 3
      if x < 2 {
        assert_eq(dec_px[idx], 0)
        assert_eq(dec_px[idx + 1], 0)
        assert_eq(dec_px[idx + 2], 0)
      } else {
        assert_eq(dec_px[idx], (50 + x * 40).to_byte())
        assert_eq(dec_px[idx + 1], (100 + y * 50).to_byte())
        assert_eq(dec_px[idx + 2], (180 - x * 20).to_byte())
      }
    }
  }

  // 2. Full-image redaction on unsupported /JPXDecode drops raw secret bytes and emits black RGB.
  let jpx_secret = b"\xCA\xFE\xBA\xBE\xDE\xAD\xBE\xEF"
  let pdf_jpx = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] /Resources << /XObject << /ImJ 4 0 R >> >> >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (
        4,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /JPXDecode /Length 8 >>\nstream\n",
          ),
          jpx_secret,
          ascii("\nendstream"),
        ]),
      ),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let sj = @pdf.PdfSdkSession::open_bytes(pdf_jpx)
  let rj = match
    sj.apply_redactions([
      @model.ImageRegion(page_index=0, image_name="ImJ", rect=None),
    ]) {
    Ok(r) => r
    Err(e) => fail("JPX full redaction failed: \{e.message()}")
  }
  assert_eq(rj.verified_zero_residue, true)
  let rej = @pdf.PdfSdkSession::open_bytes(rj.redacted_bytes)
  let j_p0 = rej.resolve_object(rej.page_at(0).unwrap().obj_ref)
  let j_res = match j_p0.dict_get("Resources") {
    Some(r) => r
    None =>
      rej
      .resolve_object(j_p0.dict_get("Parent").unwrap().as_ref().unwrap())
      .dict_get("Resources")
      .unwrap()
  }
  let j_ref = j_res
    .dict_get("XObject")
    .unwrap()
    .dict_get("ImJ")
    .unwrap()
    .as_ref()
    .unwrap()
  let j_dec = rej.decode_stream(rej.resolve_object(j_ref))
  assert_eq(j_dec.length(), 12)
  for b in j_dec {
    assert_eq(b, 0)
  }

  // 3. Unsaved annotation + form fill preserved across full-rewrite redaction.
  let rich = p8d_build_rich_org_annot_form_pdf()
  let sr = @pdf.PdfSdkSession::open_bytes(rich)
  let p0_id = sr.page_at(0).unwrap().page_id
  ignore(sr.set_form_field("person.name", "Redacted User"))
  ignore(
    sr.add_annotation(
      p0_id,
      @model.Square,
      { llx: 10.0, lly: 10.0, urx: 60.0, ury: 50.0, },
      "Keep Box",
    ),
  )
  let rr = match
    sr.apply_redactions([
      @model.TextMarker(
        page_index=0,
        secret_text="Page One Original",
        rect=None,
      ),
    ]) {
    Ok(r) => r
    Err(e) => fail("redaction with pending edits failed: \{e.message()}")
  }
  let re_r = @pdf.PdfSdkSession::open_bytes(rr.redacted_bytes)
  assert_eq(re_r.open_metrics().xref_sections_parsed, 1)
  assert_eq(
    re_r.form_fields().iter().find_first(f => f.name == "person.name").unwrap().value,
    "Redacted User",
  )
  assert_eq(re_r.annotations(re_r.page_at(0).unwrap().page_id).length(), 1)
  assert_true(!bytes_contain_ascii(rr.redacted_bytes, "Page One Original"))
  assert_true(bytes_contain_ascii(rr.redacted_bytes, "Page Two Original"))

  // 4. Encrypted and signed PDFs reject redaction cleanly.
  let enc_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (4, ascii("<< /Filter /Standard /V 2 /R 3 >>")),
    ],
    "/Root 1 0 R /Encrypt 4 0 R",
  )
  let se = @pdf.PdfSdkSession::open_bytes(enc_pdf)
  guard se.apply_redactions([
      @model.TextMarker(page_index=0, secret_text="A", rect=None),
    ])
    is Err(@model.UnsupportedConstruct(..)) else {
    fail("expected UnsupportedConstruct on encrypted PDF redaction")
  }
  let sig_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (4, ascii("<< /SigFlags 3 /Fields [5 0 R] >>")),
      (5, ascii("<< /FT /Sig /T (S1) /V 6 0 R >>")),
      (6, ascii("<< /Type /Sig /ByteRange [0 1 2 3] >>")),
    ],
    "/Root 1 0 R",
  )
  let ss = @pdf.PdfSdkSession::open_bytes(sig_pdf)
  guard ss.apply_redactions([
      @model.TextMarker(page_index=0, secret_text="A", rect=None),
    ])
    is Err(@model.PermissionDenied(..)) else {
    fail("expected PermissionDenied on signed PDF redaction")
  }
}

///|
fn p8d_page_image_and_smask(
  sess : @pdf.PdfSdkSession,
  page_idx : Int32,
  img_name : String,
) -> (Bytes, Bytes?) raise @model.PdfError {
  let pd = sess.resolve_object(sess.page_at(page_idx).unwrap().obj_ref)
  let rv = match pd.dict_get("Resources").unwrap() {
    @model.Ref(r) => sess.resolve_object(r)
    other => other
  }
  let xv = match rv.dict_get("XObject").unwrap() {
    @model.Ref(r) => sess.resolve_object(r)
    other => other
  }
  let img_ref = xv.dict_get(img_name).unwrap().as_ref().unwrap()
  let img_obj = sess.resolve_object(img_ref)
  let img_dec = sess.decode_stream(img_obj)
  let smask_dec = match img_obj.dict_get("SMask") {
    Some(@model.Ref(sr)) => Some(sess.decode_stream(sess.resolve_object(sr)))
    _ => None
  }
  (img_dec, smask_dec)
}

///|
test "P0-5: partial ImageRegion CTM inversion, /SMask scrub, and shared XObject per-site cloning" {
  let px : Array[Byte] = []
  let sm : Array[Byte] = []
  for y in 0..<4 {
    for x in 0..<4 {
      px.push((20 + x * 50).to_byte())
      px.push((30 + y * 50).to_byte())
      px.push((220 - x * 30).to_byte())
      sm.push((40 + y * 40 + x * 10).to_byte())
    }
  }
  let img_bytes = Bytes::from_array(px[:])
  let sm_bytes = Bytes::from_array(sm[:])
  let c0 = "q 64 0 0 64 72 500 cm /Im1 Do Q q 64 0 0 64 200 500 cm /Im1 Do Q"
  let c1 = "q 64 0 0 64 72 500 cm /Im1 Do Q"
  let pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 612 792] /Resources 5 0 R >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R /Contents 8 0 R >>")),
      (4, ascii("<< /Type /Page /Parent 2 0 R /Contents 9 0 R >>")),
      (5, ascii("<< /XObject << /Im1 6 0 R >> >>")),
      (
        6,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceRGB /BitsPerComponent 8 /SMask 7 0 R /Length \{img_bytes.length()} >>\nstream\n",
          ),
          img_bytes,
          ascii("\nendstream"),
        ]),
      ),
      (
        7,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceGray /BitsPerComponent 8 /Matte [1 1 1] /Length \{sm_bytes.length()} >>\nstream\n",
          ),
          sm_bytes,
          ascii("\nendstream"),
        ]),
      ),
      (8, ascii("<< /Length \{c0.length()} >>\nstream\n\{c0}\nendstream")),
      (9, ascii("<< /Length \{c1.length()} >>\nstream\n\{c1}\nendstream")),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let sess = @pdf.PdfSdkSession::open_bytes(pdf)
  let receipt = match
    sess.apply_redactions([
      @model.ImageRegion(
        page_index=0,
        image_name="Im1",
        rect=Some({ llx: 72.0, lly: 532.0, urx: 104.0, ury: 564.0, }),
      ),
    ]) {
    Ok(r) => r
    Err(e) => fail("P0-5 partial SMask redaction failed: \{e.message()}")
  }
  assert_eq(receipt.verified_zero_residue, true)
  let re = @pdf.PdfSdkSession::open_bytes(receipt.redacted_bytes)
  let (scrub_px, scrub_sm_opt) = p8d_page_image_and_smask(re, 0, "Im1_r1")
  let scrub_sm = scrub_sm_opt.unwrap()
  for y in 0..<4 {
    for x in 0..<4 {
      let i3 = (y * 4 + x) * 3
      let i1 = y * 4 + x
      if x < 2 && y < 2 {
        assert_eq(scrub_px[i3], 0)
        assert_eq(scrub_px[i3 + 1], 0)
        assert_eq(scrub_px[i3 + 2], 0)
        assert_eq(scrub_sm[i1], 255)
      } else {
        assert_eq(scrub_px[i3], img_bytes[i3])
        assert_eq(scrub_sm[i1], sm_bytes[i1])
      }
    }
  }
  let (site2_px, site2_sm) = p8d_page_image_and_smask(re, 0, "Im1")
  let (p1_px, p1_sm) = p8d_page_image_and_smask(re, 1, "Im1")
  assert_eq(site2_px, img_bytes)
  assert_eq(site2_sm.unwrap(), sm_bytes)
  assert_eq(p1_px, img_bytes)
  assert_eq(p1_sm.unwrap(), sm_bytes)
  // Unshared partial image + /SMask leaves zero original /SMask row signature.
  let single_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (
        3,
        ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> /Contents 6 0 R >>",
        ),
      ),
      (
        4,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 8 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /SMask 5 0 R /Length 48 >>\nstream\n",
          ),
          Bytes::from_iter(Array::makei(48, i => (10 + i * 3).to_byte()).iter()),
          ascii("\nendstream"),
        ]),
      ),
      (
        5,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 8 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 16 >>\nstream\n",
          ),
          Bytes::from_iter(
            Array::makei(16, i => (30 + i * 11).to_byte()).iter(),
          ),
          ascii("\nendstream"),
        ]),
      ),
      (
        6,
        ascii(
          "<< /Length 28 >>\nstream\nq 80 0 0 20 100 500 cm /Im1 Do Q\nendstream",
        ),
      ),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let s_single = @pdf.PdfSdkSession::open_bytes(single_pdf)
  let r_single = match
    s_single.apply_redactions([
      @model.ImageRegion(
        page_index=0,
        image_name="Im1",
        rect=Some({ llx: 100.0, lly: 510.0, urx: 180.0, ury: 520.0, }),
      ),
    ]) {
    Ok(r) => r
    Err(e) => fail("unshared SMask partial redaction failed: \{e.message()}")
  }
  assert_eq(r_single.verified_zero_residue, true)
  let re_single = @pdf.PdfSdkSession::open_bytes(r_single.redacted_bytes)
  let (_, single_sm_opt) = p8d_page_image_and_smask(re_single, 0, "Im1")
  let single_sm = single_sm_opt.unwrap()
  for x in 0..<8 {
    assert_eq(single_sm[x], 255)
    assert_eq(single_sm[8 + x], (30 + (8 + x) * 11).to_byte())
  }
}

///|
test "P0-5: redaction scrubs FreeText annot (/Contents & /AP /N) and depth-2 nested /Form XObject" {
  let content = "BT /F1 12 Tf 72 720 Td (KEEP_BODY) Tj ET q 1 0 0 1 72 600 cm /Fm1 Do Q"
  let fm1 = "q 1 0 0 1 0 0 cm /Fm2 Do Q"
  let fm2 = "BT /F1 12 Tf 0 0 Td (DEEP_SECRET_XYZ) Tj ET"
  let ap_stream = "BT /F1 10 Tf 4 4 Td (DEEP_SECRET_XYZ note) Tj ET"
  let pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (
        3,
        ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> /XObject << /Fm1 5 0 R >> >> /Contents 4 0 R /Annots [7 0 R] >>",
        ),
      ),
      (
        4,
        ascii(
          "<< /Length \{content.length()} >>\nstream\n\{content}\nendstream",
        ),
      ),
      (
        5,
        ascii(
          "<< /Type /XObject /Subtype /Form /BBox [0 0 200 40] /Resources << /XObject << /Fm2 6 0 R >> >> /Length \{fm1.length()} >>\nstream\n\{fm1}\nendstream",
        ),
      ),
      (
        6,
        ascii(
          "<< /Type /XObject /Subtype /Form /BBox [0 0 200 20] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> /Length \{fm2.length()} >>\nstream\n\{fm2}\nendstream",
        ),
      ),
      (
        7,
        ascii(
          "<< /Type /Annot /Subtype /FreeText /Rect [50 500 200 540] /Contents (DEEP_SECRET_XYZ) /AP << /N 8 0 R >> >>",
        ),
      ),
      (
        8,
        ascii(
          "<< /Type /XObject /Subtype /Form /BBox [0 0 150 40] /Length \{ap_stream.length()} >>\nstream\n\{ap_stream}\nendstream",
        ),
      ),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let sess = @pdf.PdfSdkSession::open_bytes(pdf)
  let receipt = match
    sess.apply_redactions([
      @model.TextMarker(page_index=0, secret_text="DEEP_SECRET_XYZ", rect=None),
    ]) {
    Ok(r) => r
    Err(e) => fail("depth-2 Form + annot redaction failed: \{e.message()}")
  }
  assert_eq(receipt.verified_zero_residue, true)
  assert_true(!bytes_contain_ascii(receipt.redacted_bytes, "DEEP_SECRET_XYZ"))
  assert_true(bytes_contain_ascii(receipt.redacted_bytes, "KEEP_BODY"))
}

///|
test "P0-5: single-byte WinAnsi preservation and BI..ID..EI inline image survival" {
  let inline_payload = b"\x28\x3C\x5B\x20\x45\x49"
  let content = p8d_concat([
    ascii("BT /F1 12 Tf 72 720 Td (Caf"),
    b"\xE9",
    ascii(" SECRET) Tj 0 -20 Td [(Caf"),
    b"\xE9",
    ascii(" ) -10 (SEC) 5 (RET)] TJ ET\nBI /W 2 /H 1 /CS /RGB /BPC 8 ID "),
    inline_payload,
    ascii(" EI\nBT /F1 12 Tf 72 680 Td (AFTER_INLINE_SECRET) Tj ET"),
  ])
  let pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>")),
      (
        4,
        p8d_concat([
          ascii("<< /Length \{content.length()} >>\nstream\n"),
          content,
          ascii("\nendstream"),
        ]),
      ),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let sess = @pdf.PdfSdkSession::open_bytes(pdf)
  let receipt = match
    sess.apply_redactions([
      @model.TextMarker(page_index=0, secret_text="SECRET", rect=None),
      @model.TextMarker(
        page_index=0,
        secret_text="AFTER_INLINE_SECRET",
        rect=None,
      ),
    ]) {
    Ok(r) => r
    Err(e) => fail("WinAnsi + inline image redaction failed: \{e.message()}")
  }
  assert_eq(receipt.verified_zero_residue, true)
  let re = @pdf.PdfSdkSession::open_bytes(receipt.redacted_bytes)
  let c_ref = re
    .resolve_object(re.page_at(0).unwrap().obj_ref)
    .dict_get("Contents")
    .unwrap()
    .as_ref()
    .unwrap()
  let dec = re.decode_stream(re.resolve_object(c_ref))
  assert_true(bytes_contain_ascii(dec, "<436166E920>"))
  assert_true(!bytes_contain_ascii(dec, "C3A9"))
  assert_true(!bytes_contain_ascii(dec, "\u{00C3}\u{00A9}"))
  let mut found_payload = false
  let plen = inline_payload.length()
  for i in 0..<=(dec.length() - plen) {
    let mut ok = true
    for j in 0..<plen {
      if dec[i + j] != inline_payload[j] {
        ok = false
        break
      }
    }
    if ok {
      found_payload = true
      break
    }
  }
  assert_true(found_payload)
}

///|
test "P0-5: inherited direct /Resources << ... >> survives reorder, delete, and redaction" {
  let c0 = "BT /F1 12 Tf 72 720 Td (PAGE0_SECRET) Tj ET"
  let c1 = "BT /F1 12 Tf 72 720 Td (PAGE1_KEEP) Tj ET"
  let pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 2 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (
        3,
        ascii(
          "<< /Type /Pages /Parent 2 0 R /Kids [4 0 R 5 0 R] /Count 2 /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>",
        ),
      ),
      (4, ascii("<< /Type /Page /Parent 3 0 R /Contents 6 0 R >>")),
      (5, ascii("<< /Type /Page /Parent 3 0 R /Contents 7 0 R >>")),
      (6, ascii("<< /Length \{c0.length()} >>\nstream\n\{c0}\nendstream")),
      (7, ascii("<< /Length \{c1.length()} >>\nstream\n\{c1}\nendstream")),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let s_reord = @pdf.PdfSdkSession::open_bytes(pdf)
  let p0 = s_reord.page_at(0).unwrap()
  let p1 = s_reord.page_at(1).unwrap()
  assert_eq(p0.resources_ref, None)
  ignore(s_reord.reorder_pages([p1.page_id, p0.page_id]))
  let re_ord = @pdf.PdfSdkSession::open_bytes(s_reord.save_incremental_bytes())
  for i in 0..<2 {
    let res = re_ord
      .resolve_object(re_ord.page_at(i).unwrap().obj_ref)
      .dict_get("Resources")
      .unwrap()
    assert_true(res.dict_get("Font").unwrap().dict_get("F1") is Some(_))
  }
  let s_del = @pdf.PdfSdkSession::open_bytes(pdf)
  ignore(s_del.delete_page(s_del.page_at(0).unwrap().page_id))
  let re_del = @pdf.PdfSdkSession::open_bytes(s_del.save_incremental_bytes())
  assert_eq(re_del.page_count(), 1)
  let del_res = re_del
    .resolve_object(re_del.page_at(0).unwrap().obj_ref)
    .dict_get("Resources")
    .unwrap()
  assert_true(del_res.dict_get("Font").unwrap().dict_get("F1") is Some(_))
  let s_red = @pdf.PdfSdkSession::open_bytes(pdf)
  let r_red = match
    s_red.apply_redactions([
      @model.TextMarker(page_index=0, secret_text="PAGE0_SECRET", rect=None),
    ]) {
    Ok(r) => r
    Err(e) => fail("direct Resources redaction failed: \{e.message()}")
  }
  let re_red = @pdf.PdfSdkSession::open_bytes(r_red.redacted_bytes)
  for i in 0..<2 {
    let res = re_red
      .resolve_object(re_red.page_at(i).unwrap().obj_ref)
      .dict_get("Resources")
      .unwrap()
    assert_true(res.dict_get("Font").unwrap().dict_get("F1") is Some(_))
  }
}

///|
test "P0-5: rotate_page recomputes visual_rect on base and added annotations" {
  let pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R /Annots [4 0 R] >>")),
      (
        4,
        ascii(
          "<< /Type /Annot /Subtype /Text /Rect [60 700 100 740] /Contents (Base) >>",
        ),
      ),
    ],
    "/Root 1 0 R",
    version="1.7",
  )
  let sess = @pdf.PdfSdkSession::open_bytes(pdf)
  let p0 = sess.page_at(0).unwrap()
  let box = @model.page_effective_box(p0)
  let added_id = sess.add_annotation(
    p0.page_id,
    @model.Square,
    { llx: 20.0, lly: 30.0, urx: 120.0, ury: 80.0, },
    "Added",
  )
  for rot in [90, 180, 270, 0] {
    ignore(sess.rotate_page(p0.page_id, rot))
    let annots = sess.annotations(p0.page_id)
    assert_eq(annots.length(), 2)
    for a in annots {
      assert_eq(
        a.visual_rect,
        @model.user_space_to_visual_rect(a.rect, box, rot),
      )
      if a.id == added_id {
        assert_eq(a.contents, "Added")
      }
    }
  }
}

///|
test "P0-01: pending redaction freezes all writes and cancel_pending_redaction unfreezes cleanly" {
  let s = @pdf.PdfSdkSession::open_bytes(
    p8d_build_rich_org_annot_form_pdf(),
    source_id="freeze.pdf",
    source_version=10UL,
  )
  let p0 = s.page_at(0).unwrap().page_id
  let p1 = s.page_at(1).unwrap().page_id
  let p2 = s.page_at(2).unwrap().page_id
  let box : @model.PdfRect = { llx: 10.0, lly: 10.0, urx: 50.0, ury: 50.0, }
  let annot_id = s.add_annotation(p0, @model.Square, box, "Pre")
  let targets = [
    @model.TextMarker(page_index=0, secret_text="Page One Original", rect=None),
  ]
  let receipt = s.apply_redactions(targets).unwrap()
  assert_eq(s.pending_redaction_id(), Some(receipt.redaction_id))
  p8d_assert_frozen(() => ignore(s.rotate_page(p0, 90)), "rotate_page")
  p8d_assert_frozen(() => ignore(s.rotate_page_by(p0, 90)), "rotate_page_by")
  p8d_assert_frozen(
    () => ignore(s.reorder_pages([p2, p1, p0])),
    "reorder_pages",
  )
  p8d_assert_frozen(() => ignore(s.move_page(p0, 1)), "move_page")
  p8d_assert_frozen(() => ignore(s.delete_page(p2)), "delete_page")
  p8d_assert_frozen(
    () => ignore(s.add_annotation(p0, @model.Text, box, "Blocked")),
    "add_annotation",
  )
  p8d_assert_frozen(
    () => ignore(s.move_annotation(p0, annot_id, box)),
    "move_annotation",
  )
  p8d_assert_frozen(
    () => ignore(s.delete_annotation(p0, annot_id)),
    "delete_annotation",
  )
  p8d_assert_frozen(
    () => ignore(s.set_form_field("person.name", "Blocked")),
    "set_form_field",
  )
  p8d_assert_frozen(
    () => {
      ignore(s.apply_batch([@edit.SetPageRotation(page_id=p0, rotation=90)]))
    },
    "apply_batch",
  )
  p8d_assert_frozen(() => ignore(s.undo()), "undo")
  p8d_assert_frozen(() => ignore(s.redo()), "redo")
  p8d_assert_frozen(
    () => ignore(s.begin_save(target=@common.Primary(s.primary_target_id()))),
    "begin_save",
  )
  p8d_assert_frozen(
    () => ignore(s.save_incremental_suffix()),
    "save_incremental_suffix",
  )
  p8d_assert_frozen(
    () => ignore(s.save_incremental_bytes()),
    "save_incremental_bytes",
  )
  guard s.apply_redactions(targets) is Err(@model.InvalidTarget(reason~)) &&
    reason.contains("pending_redaction_active") else {
    fail("expected pending_redaction_active for second apply_redactions")
  }
  guard s.cancel_pending_redaction(receipt.redaction_id + 99UL)
    is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget on mismatched cancel_pending_redaction")
  }
  assert_eq(s.pending_redaction_id(), Some(receipt.redaction_id))
  assert_eq(s.cancel_pending_redaction(receipt.redaction_id), Ok(()))
  assert_eq(s.pending_redaction_id(), None)
  assert_true(s.can_undo())
  ignore(s.rotate_page(p0, 180))
  assert_eq(s.page_at(0).unwrap().effective_rotate, 180)
  assert_true(s.save_incremental_suffix().length() > 0)
  assert_true(s.save_incremental_bytes().length() > 0)
}

///|
test "P0-02 & P0-04: monotonic save receiptId across redaction and guard enforcement" {
  let s = @pdf.PdfSdkSession::open_bytes(
    p8d_build_redaction_pdf(),
    source_id="guarded.pdf",
    source_version=42UL,
  )
  let p0 = s.page_at(0).unwrap().page_id
  ignore(s.rotate_page(p0, 90))
  let req1 = s.begin_save(target=@common.Primary(s.primary_target_id()))
  assert_eq(req1.request_seq(), 1UL)
  assert_eq(s.pending_save_count(), 1)
  let targets = [
    @model.TextMarker(page_index=0, secret_text="SECRET_TEXT_ALPHA", rect=None),
  ]
  guard s.apply_redactions(
      targets,
      expected_source_version=@base.VersionId::new(41UL),
    )
    is Err(@model.VersionMismatch(expected=41UL, actual=42UL)) else {
    fail("expected VersionMismatch for expected_source_version=41")
  }
  let no_content = @base.PermissionSet::from_array([
    @base.Permission::Read,
    @base.Permission::EditStructure,
  ])
  guard s.apply_redactions(targets, permissions=no_content)
    is Err(@model.PermissionDenied(..)) else {
    fail("expected PermissionDenied when EditContent missing")
  }
  let no_struct = @base.PermissionSet::from_array([
    @base.Permission::Read,
    @base.Permission::EditContent,
  ])
  guard s.apply_redactions(targets, permissions=no_struct)
    is Err(@model.PermissionDenied(..)) else {
    fail("expected PermissionDenied when EditStructure missing")
  }
  guard s.apply_redactions(targets, budget=p8d_budget(0, 100, 1000000))
    is Err(@model.BudgetExceeded(kind="ops", actual=1, limit=0)) else {
    fail("expected BudgetExceeded for max_ops=0")
  }
  guard s.apply_redactions(targets, budget=p8d_budget(10, 0, 1000000))
    is Err(@model.BudgetExceeded(kind="nodes", ..)) else {
    fail("expected BudgetExceeded for max_nodes=0")
  }
  guard s.apply_redactions(targets, budget=p8d_budget(10, 10, 16))
    is Err(@model.BudgetExceeded(kind="bytes", ..)) else {
    fail("expected BudgetExceeded for tiny max_bytes")
  }
  let receipt = s
    .apply_redactions(
      targets,
      expected_source_version=@base.VersionId::new(42UL),
    )
    .unwrap()
  assert_eq(
    s.confirm_redaction_replacement(receipt.redaction_id, true, true),
    Ok(()),
  )
  assert_eq(s.source_version().value(), 43UL)
  assert_eq(s.pending_save_count(), 0)
  assert_false(s.is_dirty())
  let p0_after = s.page_at(0).unwrap().page_id
  let stale_rot : Result[Unit, @model.PdfError] = try {
    ignore(
      s.rotate_page(
        p0_after,
        180,
        expected_source_version=@base.VersionId::new(42UL),
      ),
    )
    Ok(())
  } catch {
    e => Err(e)
  }
  guard stale_rot is Err(@model.VersionMismatch(expected=42UL, actual=43UL)) else {
    fail("expected VersionMismatch on rotate_page with stale sourceVersion=42")
  }
  ignore(
    s.rotate_page(
      p0_after,
      180,
      expected_source_version=@base.VersionId::new(43UL),
    ),
  )
  assert_true(s.is_dirty())
  let req2 = s.begin_save(target=@common.Primary(s.primary_target_id()))
  assert_eq(req2.request_seq(), 2UL)
  assert_eq(s.pending_save_count(), 1)
  assert_true(s.confirm_save(p8d_confirm_receipt(req1)) is @common.Ignored(..))
  assert_eq(s.pending_save_count(), 1)
  assert_true(s.is_dirty())
  assert_eq(s.confirm_save(p8d_confirm_receipt(req2)), @common.DirtyCleared)
  assert_eq(s.pending_save_count(), 0)
  assert_false(s.is_dirty())
}
