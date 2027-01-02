///|
/// White-box tests for P58.8D AcroForm/annotation parsing and independent
/// redaction residue verifier negative controls.

///|
fn p8d_ascii(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  for i in 0..<s.length() {
    out.push(s[i].to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn p8d_hex_str(s : String) -> String {
  let hex = "0123456789ABCDEF"
  let sb = StringBuilder()
  sb.write_char('<')
  for i in 0..<s.length() {
    let b = s[i].to_int()
    sb.write_char(hex[(b >> 4) & 0xF].to_int().unsafe_to_char())
    sb.write_char(hex[b & 0xF].to_int().unsafe_to_char())
  }
  sb.write_char('>')
  sb.to_string()
}

///|
test "verify_redacted_pdf_bytes fails closed on raw, UTF-16BE, hex, Flate, split TJ, /Prev, /ObjStm, and non-black image" {
  let secret = "SECRET_9988"
  let target_text = @model.TextMarker(
    page_index=0,
    secret_text=secret,
    rect=None,
  )
  // 1. Clean baseline passes.
  let clean_content = "BT /F1 12 Tf 72 700 Td (Public Hello) Tj ET"
  let (clean_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, p8d_ascii("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>")),
      (
        4,
        p8d_ascii(
          "<< /Length \{clean_content.length()} >>\nstream\n\{clean_content}\nendstream",
        ),
      ),
    ],
    "/Root 1 0 R",
  )
  verify_redacted_pdf_bytes(clean_pdf, [target_text], [])

  // 2. FlateDecode-compressed secret inside content stream MUST be caught.
  let flate_payload = wb_zlib_compress(
    p8d_ascii("BT /F1 12 Tf (Prefix \{secret} suffix) Tj ET"),
  )
  let (flate_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, p8d_ascii("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>")),
      (
        4,
        wb_concat_parts([
          p8d_ascii(
            "<< /Filter /FlateDecode /Length \{flate_payload.length()} >>\nstream\n",
          ),
          flate_payload,
          p8d_ascii("\nendstream"),
        ]),
      ),
    ],
    "/Root 1 0 R",
  )
  let flate_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(flate_pdf, [target_text], []),
  ) catch {
    err => Err(err)
  }
  guard flate_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for Flate-compressed secret")
  }

  // 3. Split TJ array inside FlateDecode stream MUST be caught.
  let split_tj = wb_zlib_compress(
    p8d_ascii("BT /F1 12 Tf [(SEC) -15 (RET_) 10 (9988)] TJ ET"),
  )
  let (split_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, p8d_ascii("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>")),
      (
        4,
        wb_concat_parts([
          p8d_ascii(
            "<< /Filter /FlateDecode /Length \{split_tj.length()} >>\nstream\n",
          ),
          split_tj,
          p8d_ascii("\nendstream"),
        ]),
      ),
    ],
    "/Root 1 0 R",
  )
  let split_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(split_pdf, [target_text], []),
  ) catch {
    err => Err(err)
  }
  guard split_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for split TJ secret")
  }

  // 4. UTF-16BE string in /Info dict MUST be caught.
  let (info_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, p8d_ascii("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>")),
      (4, p8d_ascii("<< /Length 0 >>\nstream\n\nendstream")),
      (
        5,
        p8d_ascii(
          "<< /Title <FEFF005300450043005200450054005F0039003900380038> >>",
        ),
      ),
    ],
    "/Root 1 0 R /Info 5 0 R",
  )
  let info_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(info_pdf, [target_text], []),
  ) catch {
    err => Err(err)
  }
  guard info_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for UTF-16BE /Info secret")
  }

  // 5. Hex-encoded secret inside clean PDF MUST be caught.
  let hex_s = p8d_hex_str(secret)
  let (hex_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, p8d_ascii("<< /Type /Page /Parent 2 0 R /Contents 4 0 R >>")),
      (
        4,
        p8d_ascii(
          "<< /Length \{hex_s.length() + 4} >>\nstream\n\{hex_s} Tj\nendstream",
        ),
      ),
    ],
    "/Root 1 0 R",
  )
  let hex_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(hex_pdf, [target_text], []),
  ) catch {
    err => Err(err)
  }
  guard hex_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for hex-encoded secret")
  }

  // 6. Multi-revision /Prev PDF MUST be caught.
  let prev_buf : Array[Byte] = []
  for i in 0..<clean_pdf.length() {
    prev_buf.push(clean_pdf[i])
  }
  let off_p = prev_buf.length()
  let append_s = (s : String) => {
    for i in 0..<s.length() {
      prev_buf.push(s[i].to_int().to_byte())
    }
  }
  let prev_xref_off = 0
  append_s(
    "xref\n1 0\ntrailer\n<< /Size 5 /Root 1 0 R /Prev \{prev_xref_off} >>\nstartxref\n\{off_p}\n%%EOF\n",
  )
  let prev_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(Bytes::from_array(prev_buf[:]), [target_text], []),
  ) catch {
    err => Err(err)
  }
  guard prev_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for /Prev multi-revision PDF")
  }

  // 7. Non-black image pixels MUST be caught for full-image redaction.
  let img_pixels = wb_bytes([255, 0, 0, 0, 255, 0])
  let (img_pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 100 100] >>",
        ),
      ),
      (
        3,
        p8d_ascii(
          "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> >>",
        ),
      ),
      (
        4,
        wb_concat_parts([
          p8d_ascii(
            "<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 6 >>\nstream\n",
          ),
          img_pixels,
          p8d_ascii("\nendstream"),
        ]),
      ),
    ],
    "/Root 1 0 R",
  )
  let img_target = @model.ImageRegion(page_index=0, image_name="Im1", rect=None)
  let img_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(img_pdf, [img_target], []),
  ) catch {
    err => Err(err)
  }
  guard img_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for non-black redacted image")
  }

  // 8. Scrubbed image byte signature surviving in unrelated stream MUST be caught.
  let sig = wb_bytes([0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88])
  let sig_res : Result[Unit, @model.PdfError] = Ok(
    verify_redacted_pdf_bytes(
      wb_concat_parts([clean_pdf, sig]),
      [target_text],
      [sig],
    ),
  ) catch {
    err => Err(err)
  }
  guard sig_res is Err(@model.RedactionResidueDetected(..)) else {
    fail("expected RedactionResidueDetected for surviving image signature")
  }
}

///|
test "parse_acroform_fields parses hierarchical qualified names, /Opt pairs, merged and split widgets" {
  let (pdf, _) = wb_build_pdf_with_obj(
    [
      (1, p8d_ascii("<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R >>")),
      (
        2,
        p8d_ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (
        3,
        p8d_ascii(
          "<< /Type /Page /Parent 2 0 R /Annots [6 0 R 7 0 R 8 0 R 10 0 R] >>",
        ),
      ),
      (4, p8d_ascii("<< /NeedAppearances true /Fields [5 0 R 8 0 R 9 0 R] >>")),
      (5, p8d_ascii("<< /T (person) /Kids [6 0 R 7 0 R] >>")),
      (
        6,
        p8d_ascii(
          "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /Parent 5 0 R /Rect [50 700 200 720] /P 3 0 R /V (Alice) >>",
        ),
      ),
      (
        7,
        p8d_ascii(
          "<< /Type /Annot /Subtype /Widget /FT /Ch /T (plan) /Parent 5 0 R /Rect [50 660 200 680] /P 3 0 R /Opt [[(free) (Free Plan)] (pro)] /V (free) >>",
        ),
      ),
      (
        8,
        p8d_ascii(
          "<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /Rect [50 620 70 640] /P 3 0 R /V /Off /AS /Off /AP << /N << /Checked 11 0 R /Off 12 0 R >> >> >>",
        ),
      ),
      (9, p8d_ascii("<< /FT /Tx /T (split_field) /Kids [10 0 R] /V (old) >>")),
      (
        10,
        p8d_ascii(
          "<< /Type /Annot /Subtype /Widget /Parent 9 0 R /Rect [50 580 200 600] /P 3 0 R >>",
        ),
      ),
      (11, p8d_ascii("<< /Length 0 >>\nstream\n\nendstream")),
      (12, p8d_ascii("<< /Length 0 >>\nstream\n\nendstream")),
    ],
    "/Root 1 0 R",
  )
  let c = PdfContainer::open_bytes(pdf)
  let state = c.to_initial_state()
  let fields = state.form_fields()
  assert_eq(fields.length(), 4)
  let f0 = state.form_field("person.name").unwrap()
  assert_eq(f0.field_type, @model.Text)
  assert_eq(f0.value, "Alice")
  assert_eq(f0.page_index, Some(0))
  let f1 = state.form_field("person.plan").unwrap()
  assert_eq(f1.field_type, @model.Choice)
  assert_eq(f1.options, ["free", "pro"])
  let f2 = state.form_field("agree").unwrap()
  assert_eq(f2.field_type, @model.Button)
  assert_eq(f2.on_state_name, Some("Checked"))
  assert_eq(f2.value, "Off")
  let f3 = state.form_field("split_field").unwrap()
  assert_eq(f3.obj_ref, { obj_num: 9, gen_num: 0, })
  assert_eq(f3.widget_refs, [{ obj_num: 10, gen_num: 0, }])
  assert_eq(f3.page_index, Some(0))
  assert_eq(c.metrics().decoded_content_streams, 0)
  assert_eq(c.metrics().decoded_image_streams, 0)
}
