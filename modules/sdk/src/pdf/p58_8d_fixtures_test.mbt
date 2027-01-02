///|
/// Shared in-memory PDF fixture builders for P58.8D SDK tests (`p58_8d_test.mbt`).

///|
fn p8d_concat(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for p in parts {
    for i in 0..<p.length() {
      out.push(p[i])
    }
  }
  Bytes::from_array(out[:])
}

///|
fn p8d_build_rich_org_annot_form_pdf() -> Bytes {
  // Multi-page PDF with nested /Pages node inheriting /MediaBox, /CropBox, /Rotate, /Resources,
  // plus existing unrelated annotation, AcroForm /Tx, /Btn, /Ch, hierarchical /Kids, split widget,
  // read-only field, and pushbutton.
  let c0 = "BT /F1 14 Tf 72 700 Td (Page One Original) Tj ET"
  let c1 = "BT /F1 14 Tf 72 700 Td (Page Two Original) Tj ET"
  let c2 = "BT /F1 14 Tf 72 700 Td (Page Three Original) Tj ET"
  let objs : Array[(Int32, Bytes)] = [
    (1, ascii("<< /Type /Catalog /Pages 2 0 R /AcroForm 10 0 R >>")),
    (
      2,
      ascii(
        "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 3 /MediaBox [0 0 612 792] /Resources 8 0 R >>",
      ),
    ),
    (
      3,
      ascii(
        "<< /Type /Pages /Parent 2 0 R /Kids [5 0 R 6 0 R] /Count 2 /CropBox [18 24 594 768] /Rotate 90 >>",
      ),
    ),
    (
      4,
      ascii(
        "<< /Type /Pages /Parent 2 0 R /Kids [7 0 R] /Count 1 /Rotate 180 >>",
      ),
    ),
    (
      5,
      ascii(
        "<< /Type /Page /Parent 3 0 R /Contents 9 0 R /Annots [11 0 R 12 0 R 13 0 R 14 0 R 16 0 R 17 0 R 18 0 R] >>",
      ),
    ),
    (6, ascii("<< /Type /Page /Parent 3 0 R /Rotate 270 /Contents 19 0 R >>")),
    (7, ascii("<< /Type /Page /Parent 4 0 R /Contents 20 0 R >>")),
    (
      8,
      ascii(
        "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >>",
      ),
    ),
    (9, ascii("<< /Length \{c0.length()} >>\nstream\n\{c0}\nendstream")),
    (
      10,
      ascii(
        "<< /NeedAppearances true /Fields [15 0 R 13 0 R 14 0 R 17 0 R 18 0 R] >>",
      ),
    ),
    (
      11,
      ascii(
        "<< /Type /Annot /Subtype /Link /Rect [10 10 40 40] /A << /URI (https://example.com) /S /URI >> >>",
      ),
    ),
    (
      12,
      ascii(
        "<< /Type /Annot /Subtype /Widget /FT /Tx /T (name) /Parent 15 0 R /Rect [60 640 260 664] /P 5 0 R /V () >>",
      ),
    ),
    (
      13,
      ascii(
        "<< /Type /Annot /Subtype /Widget /FT /Btn /T (agree) /Rect [60 600 80 620] /P 5 0 R /V /Off /AS /Off /AP << /N << /Yes 21 0 R /Off 22 0 R >> >> >>",
      ),
    ),
    (
      14,
      ascii(
        "<< /Type /Annot /Subtype /Widget /FT /Ch /T (plan) /Rect [60 560 220 584] /P 5 0 R /Opt [(Starter) (Team) (Enterprise)] /V (Starter) >>",
      ),
    ),
    (15, ascii("<< /T (person) /Kids [12 0 R 16 0 R] >>")),
    (
      16,
      ascii(
        "<< /Type /Annot /Subtype /Widget /FT /Tx /T (note) /Parent 15 0 R /Rect [60 520 260 544] /P 5 0 R /V (initial) >>",
      ),
    ),
    (
      17,
      ascii(
        "<< /Type /Annot /Subtype /Widget /FT /Tx /T (locked) /Ff 1 /Rect [60 480 260 504] /P 5 0 R /V (Fixed) >>",
      ),
    ),
    (
      18,
      ascii(
        "<< /Type /Annot /Subtype /Widget /FT /Btn /T (submit) /Ff 65536 /Rect [60 440 160 464] /P 5 0 R >>",
      ),
    ),
    (19, ascii("<< /Length \{c1.length()} >>\nstream\n\{c1}\nendstream")),
    (20, ascii("<< /Length \{c2.length()} >>\nstream\n\{c2}\nendstream")),
    (
      21,
      ascii(
        "<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length 0 >>\nstream\n\nendstream",
      ),
    ),
    (
      22,
      ascii(
        "<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Length 0 >>\nstream\n\nendstream",
      ),
    ),
  ]
  build_classic_pdf(objs, "/Root 1 0 R", version="1.6")
}

///|
fn p8d_build_redaction_pdf() -> Bytes {
  // Build a multi-revision PDF containing:
  // - Flate-free content stream with PUBLIC_KEEP_TEXT, SECRET_TEXT_ALPHA, split [(TOP_)(SECRET_BETA)] TJ
  // - Form XObject with SECRET_FORM_GAMMA
  // - /Info and XMP /Metadata containing SECRET_META_DELTA
  // - 4x4 RGB Image XObject /ImSecret with distinctive pixel bytes
  // - 2x2 RGB Image XObject /ImKeep that stays intact
  // - Older incremental revision carrying SECRET_ORPHAN_OLD
  let content = "BT /F1 12 Tf 72 720 Td (PUBLIC_KEEP_TEXT) Tj 0 -24 Td (SECRET_TEXT_ALPHA) Tj 0 -24 Td [(TOP_) -10 (SECRET_BETA)] TJ ET q 40 0 0 40 72 560 cm /ImSecret Do Q q 20 0 0 20 150 560 cm /ImKeep Do Q q 1 0 0 1 72 500 cm /Fm1 Do Q"
  let form_body = "BT /F1 12 Tf 0 0 Td (SECRET_FORM_GAMMA) Tj ET"
  let xmp = "<x:xmpmeta><dc:title>SECRET_META_DELTA</dc:title></x:xmpmeta>"
  let secret_px : Array[Byte] = []
  for i in 0..<16 {
    secret_px.push((100 + i * 7).to_byte())
    secret_px.push((50 + i * 11).to_byte())
    secret_px.push((200 - i * 5).to_byte())
  }
  let secret_img = Bytes::from_array(secret_px[:])
  let keep_img = b"\x0A\xB0\xC0\x0A\xB0\xC1\x0A\xB0\xC2\x0A\xB0\xC3"
  let page2_content = "BT /F1 12 Tf 72 720 Td (UNRELATED_PAGE_TWO) Tj ET"
  let base_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R /Metadata 10 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 612 792] /Resources 5 0 R >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R /Contents 6 0 R >>")),
      (4, ascii("<< /Type /Page /Parent 2 0 R /Contents 11 0 R >>")),
      (
        5,
        ascii(
          "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> /XObject << /ImSecret 7 0 R /ImKeep 8 0 R /Fm1 9 0 R >> >>",
        ),
      ),
      (
        6,
        ascii(
          "<< /Length \{content.length()} >>\nstream\n\{content}\nendstream",
        ),
      ),
      (
        7,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length \{secret_img.length()} >>\nstream\n",
          ),
          secret_img,
          ascii("\nendstream"),
        ]),
      ),
      (
        8,
        p8d_concat([
          ascii(
            "<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length \{keep_img.length()} >>\nstream\n",
          ),
          keep_img,
          ascii("\nendstream"),
        ]),
      ),
      (
        9,
        ascii(
          "<< /Type /XObject /Subtype /Form /FormType 1 /BBox [0 0 200 20] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> /Length \{form_body.length()} >>\nstream\n\{form_body}\nendstream",
        ),
      ),
      (
        10,
        ascii(
          "<< /Type /Metadata /Subtype /XML /Length \{xmp.length()} >>\nstream\n\{xmp}\nendstream",
        ),
      ),
      (
        11,
        ascii(
          "<< /Length \{page2_content.length()} >>\nstream\n\{page2_content}\nendstream",
        ),
      ),
      (12, ascii("<< /Title (SECRET_META_DELTA) /Author (Alice) >>")),
      (13, ascii("<< /Orphan (SECRET_ORPHAN_OLD) >>")),
    ],
    "/Root 1 0 R /Info 12 0 R",
    version="1.7",
  )
  let buf : Array[Byte] = []
  for i in 0..<base_pdf.length() {
    buf.push(base_pdf[i])
  }
  let push_s = (s : String) => {
    for i in 0..<s.length() {
      buf.push(s[i].to_int().to_byte())
    }
  }
  let orig_xref_pos = {
    let mut found = 0
    let marker = "startxref\n"
    let mlen = marker.length()
    let mut i = base_pdf.length() - mlen
    while i >= 0 {
      let mut ok = true
      for j in 0..<mlen {
        if base_pdf[i + j] != marker[j].to_int().to_byte() {
          ok = false
          break
        }
      }
      if ok {
        let mut p = i + mlen
        let mut acc = 0
        while p < base_pdf.length() &&
              base_pdf[p] >= b'0' &&
              base_pdf[p] <= b'9' {
          acc = acc * 10 + (base_pdf[p] - b'0').to_int()
          p += 1
        }
        found = acc
        break
      }
      i -= 1
    }
    found
  }
  let obj13_off = buf.length()
  push_s("13 0 obj\n<< /Orphan (SECRET_ORPHAN_REV2) >>\nendobj\n")
  let new_xref_off = buf.length()
  push_s(
    "xref\n13 1\n\{pad10(obj13_off)} 00000 n\r\ntrailer\n<< /Size 14 /Root 1 0 R /Info 12 0 R /Prev \{orig_xref_pos} >>\nstartxref\n\{new_xref_off}\n%%EOF\n",
  )
  Bytes::from_array(buf[:])
}

///|
fn p8d_assert_frozen(
  action : () -> Unit raise @model.PdfError,
  label : String,
) -> Unit raise {
  let res : Result[Unit, @model.PdfError] = try {
    action()
    Ok(())
  } catch {
    e => Err(e)
  }
  guard res is Err(@model.InvalidTarget(reason~)) &&
    reason.contains("pending_redaction_active") else {
    fail("expected pending_redaction_active for \{label}")
  }
}

///|
fn p8d_assert_cleanup_frozen(
  action : () -> Unit raise @model.PdfError,
  label : String,
) -> Unit raise {
  let res : Result[Unit, @model.PdfError] = try {
    action()
    Ok(())
  } catch {
    e => Err(e)
  }
  guard res is Err(@model.IoError(reason="redaction_host_cleanup_failed")) else {
    fail("expected redaction_host_cleanup_failed for \{label}")
  }
}

///|
fn p8d_budget(ops : Int32, nodes : Int32, bytes : Int32) -> @base.Budget {
  @base.Budget::new(
    max_ops=ops,
    max_nodes=nodes,
    max_bytes=bytes,
    max_resources=100,
  ) catch {
    e => abort("budget init failed: \{Repr(e)}")
  }
}

///|
fn p8d_confirm_receipt(req : @common.SaveRequest) -> @common.SaveReceipt {
  @common.SaveReceipt::new(
    request_seq=req.request_seq(),
    doc_id=req.doc_id(),
    source_id=req.source_id(),
    target=req.target(),
    version_id=req.version_id(),
    content_hash=req.content_hash(),
    outcome=@common.SaveOutcome::Confirmed,
  )
}
