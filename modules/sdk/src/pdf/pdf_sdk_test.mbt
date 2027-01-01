///|
/// End-to-end pure in-memory tests for `wasmoffice/sdk/pdf`.

///|
fn ascii(s : String) -> Bytes {
  let out : Array[Byte] = Array(capacity=s.length())
  for i in 0..<s.length() {
    out.push(s[i].to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn pad10(v : Int32) -> String {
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
fn build_classic_pdf(
  objects : Array[(Int32, Bytes)],
  trailer_extras : String,
  leading_junk~ : Bytes = b"",
  version~ : String = "1.4",
) -> Bytes {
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
  push_bytes(leading_junk)
  let pdf_start = buf.length()
  push_str("%PDF-\{version}\n")
  let offsets : Array[(Int32, Int32)] = []
  let mut max_num = 0
  for item in objects {
    let (num, body) = item
    if num > max_num {
      max_num = num
    }
    offsets.push((num, buf.length() - pdf_start))
    push_str("\{num} 0 obj\n")
    push_bytes(body)
    push_str("\nendobj\n")
  }
  let xref_rel = buf.length() - pdf_start
  let entries : Map[Int32, Int32] = Map([])
  for p in offsets {
    let (num, off) = p
    entries[num] = off
  }
  push_str("xref\n0 \{max_num + 1}\n0000000000 65535 f\r\n")
  for num in 1..<=max_num {
    match entries.get(num) {
      Some(off) => push_str("\{pad10(off)} 00000 n\r\n")
      None => push_str("0000000000 65535 f\r\n")
    }
  }
  push_str(
    "trailer\n<< /Size \{max_num + 1} \{trailer_extras} >>\nstartxref\n\{xref_rel}\n%%EOF\n",
  )
  Bytes::from_array(buf[:])
}

///|
fn build_multipage_shared_resources_pdf(leading_junk~ : Bytes = b"") -> Bytes {
  let content_bytes = ascii("q 1 0 0 1 0 0 cm BT /F1 12 Tf (Hello) Tj ET Q")
  let img_bytes = b"\xDE\xAD\xBE\xEF"
  let objs : Array[(Int32, Bytes)] = [
    (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
    (
      2,
      ascii(
        "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /MediaBox [0 0 612 792] /Rotate 90 /Resources 6 0 R >>",
      ),
    ),
    (3, ascii("<< /Type /Page /Parent 2 0 R /Contents 7 0 R >>")),
    (
      4,
      ascii(
        "<< /Type /Page /Parent 2 0 R /Rotate 180 /CropBox [18 18 594 774] /Contents 7 0 R /WasmOfficeCustom << /Tag (keep-me) >> >>",
      ),
    ),
    (
      5,
      ascii(
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 842 595] /Rotate 0 /Contents 7 0 R >>",
      ),
    ),
    (
      6,
      ascii(
        "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> /XObject << /Im1 8 0 R >> >>",
      ),
    ),
    (
      7,
      ascii(
        "<< /Length \{content_bytes.length()} >>\nstream\nq 1 0 0 1 0 0 cm BT /F1 12 Tf (Hello) Tj ET Q\nendstream",
      ),
    ),
    (
      8,
      Bytes::from_iter(
        ascii(
          "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /Filter /JPXDecode /Length 4 >>\nstream\n",
        )
        .iter()
        .concat(img_bytes.iter())
        .concat(ascii("\nendstream").iter()),
      ),
    ),
  ]
  build_classic_pdf(
    objs,
    "/Root 1 0 R /ID [<01020304> <05060708>]",
    leading_junk~,
    version="1.6",
  )
}

///|
fn build_objstm_xref_stream_pdf() -> Bytes {
  let obj1 = "<< /Type /Catalog /Pages 2 0 R >>"
  let obj2 = "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 /MediaBox [0 0 600 800] /Resources 5 0 R >>"
  let obj3 = "<< /Type /Page /Parent 2 0 R /Contents 6 0 R >>"
  let obj4 = "<< /Type /Page /Parent 2 0 R /Rotate 90 /Contents 6 0 R >>"
  let obj5 = "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >>"
  let o1 = 0
  let o2 = o1 + obj1.length() + 1
  let o3 = o2 + obj2.length() + 1
  let o4 = o3 + obj3.length() + 1
  let o5 = o4 + obj4.length() + 1
  let header = "1 \{o1} 2 \{o2} 3 \{o3} 4 \{o4} 5 \{o5} "
  let objstm_body = ascii("\{header}\{obj1} \{obj2} \{obj3} \{obj4} \{obj5}")
  let content = "q 0 0 1 rg 10 10 50 50 re f Q"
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
  push_str("%PDF-1.6\n")
  let off_content = buf.length()
  push_str(
    "6 0 obj\n<< /Length \{content.length()} >>\nstream\n\{content}\nendstream\nendobj\n",
  )
  let off_objstm = buf.length()
  push_str(
    "7 0 obj\n<< /Type /ObjStm /N 5 /First \{header.length()} /Length \{objstm_body.length()} >>\nstream\n",
  )
  push_bytes(objstm_body)
  push_str("\nendstream\nendobj\n")
  let off_xref = buf.length()
  let push_row = (t : Int32, f1 : Int32, f2 : Int32) => {
    buf.push(t.to_byte())
    let u = f1.reinterpret_as_uint()
    buf.push(((u >> 24) & 0xFFU).to_byte())
    buf.push(((u >> 16) & 0xFFU).to_byte())
    buf.push(((u >> 8) & 0xFFU).to_byte())
    buf.push((u & 0xFFU).to_byte())
    buf.push(((f2 >> 8) & 0xFF).to_byte())
    buf.push((f2 & 0xFF).to_byte())
  }
  let stm : Array[Byte] = []
  let push_stm = (t : Int32, f1 : Int32, f2 : Int32) => {
    stm.push(t.to_byte())
    let u = f1.reinterpret_as_uint()
    stm.push(((u >> 24) & 0xFFU).to_byte())
    stm.push(((u >> 16) & 0xFFU).to_byte())
    stm.push(((u >> 8) & 0xFFU).to_byte())
    stm.push((u & 0xFFU).to_byte())
    stm.push(((f2 >> 8) & 0xFF).to_byte())
    stm.push((f2 & 0xFF).to_byte())
  }
  ignore(push_row)
  push_stm(0, 0, 65535) // 0
  push_stm(2, 7, 0) // 1
  push_stm(2, 7, 1) // 2
  push_stm(2, 7, 2) // 3
  push_stm(2, 7, 3) // 4
  push_stm(2, 7, 4) // 5
  push_stm(1, off_content, 0) // 6
  push_stm(1, off_objstm, 0) // 7
  push_stm(1, off_xref, 0) // 8
  push_str(
    "8 0 obj\n<< /Type /XRef /Size 9 /Root 1 0 R /W [1 4 2] /ID [<AABB> <CCDD>] /Length \{stm.length()} >>\nstream\n",
  )
  for b in stm {
    buf.push(b)
  }
  push_str("\nendstream\nendobj\nstartxref\n\{off_xref}\n%%EOF\n")
  Bytes::from_array(buf[:])
}

///|
fn assert_prefix_preserved(orig : Bytes, out : Bytes) -> Unit raise {
  assert_true(out.length() >= orig.length())
  for i in 0..<orig.length() {
    if out[i] != orig[i] {
      fail("prefix byte mismatch at offset \{i}")
    }
  }
}

///|
fn bytes_contain_ascii(haystack : Bytes, needle : String) -> Bool {
  let n = needle.length()
  if n == 0 || n > haystack.length() {
    return false
  }
  for i in 0..<=(haystack.length() - n) {
    let mut matched = true
    for j in 0..<n {
      if haystack[i + j] != needle[j].to_int().to_byte() {
        matched = false
        break
      }
    }
    if matched {
      return true
    }
  }
  false
}

///|
test "classic multi-page shared resources: rotate, undo/redo, byte-preserving incremental write, and reopen" {
  let orig = build_multipage_shared_resources_pdf(
    leading_junk=ascii("JUNK-HEADER!"),
  )
  let session = @pdf.PdfSdkSession::open_bytes(
    orig,
    source_id="shared.pdf",
    source_version=7UL,
  )
  assert_eq(session.page_count(), 3)
  let p0 = session.page_at(0).unwrap()
  let p1 = session.page_at(1).unwrap()
  let p2 = session.page_at(2).unwrap()
  assert_eq(p0.inherited_rotate, 90)
  assert_eq(p0.explicit_rotate, None)
  assert_eq(p0.effective_rotate, 90)
  assert_eq(p0.resources_ref, Some({ obj_num: 6, gen_num: 0, }))
  assert_eq(p1.inherited_rotate, 90)
  assert_eq(p1.explicit_rotate, Some(180))
  assert_eq(p1.effective_rotate, 180)
  assert_eq(p1.crop_box.unwrap().llx, 18.0)
  assert_eq(p2.media_box.urx, 842.0)
  assert_eq(p2.effective_rotate, 0)
  assert_eq(session.trailer().pdf_offset, 12)
  // Lazy open MUST NOT decode content or image streams.
  let open_m = session.open_metrics()
  assert_eq(open_m.decoded_content_streams, 0)
  assert_eq(open_m.decoded_image_streams, 0)
  assert_true(open_m.parsed_objects_count > 0)
  assert_true(open_m.bytes_read > 0)
  assert_eq(open_m.xref_sections_parsed, 1)
  // Rotate page 2 through 90 / 180 / 270 / 360 steps.
  ignore(session.rotate_page_by(p1.page_id, 90))
  assert_eq(session.page_by_id(p1.page_id).unwrap().effective_rotate, 270)
  ignore(session.rotate_page(p1.page_id, 90))
  assert_eq(session.page_by_id(p1.page_id).unwrap().effective_rotate, 90)
  ignore(session.rotate_page(p1.page_id, 360))
  assert_eq(session.page_by_id(p1.page_id).unwrap().effective_rotate, 0)
  ignore(session.rotate_page(p1.page_id, 270))
  assert_eq(session.page_by_id(p1.page_id).unwrap().effective_rotate, 270)
  // Undo / Redo.
  assert_true(session.undo())
  assert_eq(session.page_by_id(p1.page_id).unwrap().effective_rotate, 0)
  assert_true(session.redo())
  assert_eq(session.page_by_id(p1.page_id).unwrap().effective_rotate, 270)
  // Save incremental bytes (does NOT clear dirty state per G02).
  assert_true(session.is_dirty())
  let saved = session.save_incremental_bytes(
    expected_source_version=@base.VersionId::new(7UL),
  )
  assert_true(session.is_dirty())
  assert_prefix_preserved(orig, saved)
  let save_m = session.save_metrics().unwrap()
  assert_eq(save_m.prefix_preserved, true)
  assert_eq(save_m.rewritten_objects, 1)
  assert_eq(save_m.original_bytes_len, orig.length())
  assert_eq(save_m.output_bytes_len, saved.length())
  // Still ZERO decoded content or image streams across open + edit + save!
  let after_save_m = session.open_metrics()
  assert_eq(after_save_m.decoded_content_streams, 0)
  assert_eq(after_save_m.decoded_image_streams, 0)
  // Suffix preserves custom extension key and uses classic xref table.
  let suffix = session.save_incremental_suffix()
  assert_true(
    bytes_contain_ascii(suffix, "/WasmOfficeCustom << /Tag (keep-me) >>"),
  )
  assert_true(bytes_contain_ascii(suffix, "/Rotate 270"))
  assert_true(bytes_contain_ascii(suffix, "xref\n4 1\n"))
  assert_true(bytes_contain_ascii(suffix, "n\r\n"))
  // Reopen saved output and verify all pages, boxes, refs, and preserved custom entry.
  let reopened = @pdf.PdfSdkSession::open_bytes(saved)
  assert_eq(reopened.page_count(), 3)
  assert_eq(reopened.page_at(0).unwrap().effective_rotate, 90)
  assert_eq(reopened.page_at(1).unwrap().effective_rotate, 270)
  assert_eq(reopened.page_at(1).unwrap().crop_box.unwrap().ury, 774.0)
  assert_eq(
    reopened.page_at(1).unwrap().resources_ref,
    Some({ obj_num: 6, gen_num: 0, }),
  )
  assert_eq(reopened.page_at(2).unwrap().effective_rotate, 0)
  assert_eq(reopened.page_at(2).unwrap().media_box.urx, 842.0)
  assert_eq(reopened.open_metrics().xref_sections_parsed, 2)
  assert_eq(reopened.open_metrics().decoded_content_streams, 0)
  assert_eq(reopened.open_metrics().decoded_image_streams, 0)
  // Confirm G02 save clears dirty.
  let req = session.begin_save(
    target=@common.SaveTarget::Primary("primary:shared.pdf"),
  )
  let receipt = @common.SaveReceipt::new(
    request_seq=req.request_seq(),
    doc_id=req.doc_id(),
    source_id=req.source_id(),
    target=req.target(),
    version_id=req.version_id(),
    content_hash=req.content_hash(),
    outcome=@common.SaveOutcome::Confirmed,
  )
  assert_eq(session.confirm_save(receipt), @common.AckResult::DirtyCleared)
  assert_eq(session.is_dirty(), false)
  // Attempting to decode the JPXDecode image stream returns UnsupportedFilter without panic.
  let img_val = session.resolve_object({ obj_num: 8, gen_num: 0, })
  let img_res : Result[Bytes, @model.PdfError] = Ok(
    session.decode_stream(img_val, is_image=true),
  ) catch {
    err => Err(err)
  }
  assert_eq(img_res, Err(@model.UnsupportedFilter(name="JPXDecode")))
}

///|
test "PDF 1.5+ XRef stream and ObjStm: open, rotate, incremental XRef-stream write, double-revision reopen" {
  let orig = build_objstm_xref_stream_pdf()
  let s1 = @pdf.PdfSdkSession::open_bytes(orig)
  assert_eq(s1.page_count(), 2)
  assert_eq(s1.trailer().xref_style, @model.XRefStream)
  assert_eq(s1.page_at(0).unwrap().effective_rotate, 0)
  assert_eq(s1.page_at(1).unwrap().effective_rotate, 90)
  assert_eq(s1.open_metrics().decoded_content_streams, 0)
  assert_eq(s1.open_metrics().decoded_image_streams, 0)
  let p1_id = s1.page_at(1).unwrap().page_id
  ignore(s1.rotate_page(p1_id, 270))
  let rev1 = s1.save_incremental_bytes()
  assert_prefix_preserved(orig, rev1)
  let suffix1 = s1.save_incremental_suffix()
  assert_true(bytes_contain_ascii(suffix1, "/Type /XRef"))
  assert_true(!bytes_contain_ascii(suffix1, "\nxref\n"))
  // Reopen rev1 and apply a second incremental XRef-stream rotation on page 0.
  let s2 = @pdf.PdfSdkSession::open_bytes(rev1)
  assert_eq(s2.page_count(), 2)
  assert_eq(s2.page_at(0).unwrap().effective_rotate, 0)
  assert_eq(s2.page_at(1).unwrap().effective_rotate, 270)
  assert_eq(s2.open_metrics().xref_sections_parsed, 2)
  let p0_id = s2.page_at(0).unwrap().page_id
  ignore(s2.rotate_page(p0_id, 180))
  let rev2 = s2.save_incremental_bytes()
  assert_prefix_preserved(rev1, rev2)
  let s3 = @pdf.PdfSdkSession::open_bytes(rev2)
  assert_eq(s3.page_at(0).unwrap().effective_rotate, 180)
  assert_eq(s3.page_at(1).unwrap().effective_rotate, 270)
  assert_eq(s3.open_metrics().xref_sections_parsed, 3)
  assert_eq(s3.open_metrics().decoded_content_streams, 0)
  assert_eq(s3.open_metrics().decoded_image_streams, 0)
}

///|
test "failure protections: encrypted, signed, DocMDP, page sig widget, read-only, stale version, invalid page, non-90, cancel, batch rollback" {
  // 1. Encrypted PDF (/Encrypt in trailer) -> UnsupportedConstruct.
  let enc_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (4, ascii("<< /Filter /Standard /V 2 /R 3 >>")),
    ],
    "/Root 1 0 R /Encrypt 4 0 R",
  )
  let enc_s = @pdf.PdfSdkSession::open_bytes(enc_pdf)
  assert_eq(enc_s.security().is_encrypted, true)
  assert_eq(enc_s.security().can_modify_pages, false)
  let enc_p0 = enc_s.page_at(0).unwrap().page_id
  let enc_res : Result[@base.VersionId, @model.PdfError] = Ok(
    enc_s.rotate_page(enc_p0, 90),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    enc_res,
    Err(@model.UnsupportedConstruct(reason="encrypted PDF cannot be modified")),
  )
  assert_eq(enc_s.page_at(0).unwrap().effective_rotate, 0)
  // 2. Signed PDF via /AcroForm /SigFlags and /FT /Sig field with /V & /ByteRange.
  let signed_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R /AcroForm 4 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (4, ascii("<< /SigFlags 3 /Fields [5 0 R] >>")),
      (5, ascii("<< /FT /Sig /T (Sig1) /V 6 0 R >>")),
      (6, ascii("<< /Type /Sig /ByteRange [0 10 20 30] /Contents <00> >>")),
    ],
    "/Root 1 0 R",
  )
  let sig_s = @pdf.PdfSdkSession::open_bytes(signed_pdf)
  assert_eq(sig_s.security().has_signatures, true)
  assert_eq(sig_s.security().signature_count, 1)
  assert_eq(sig_s.security().can_modify_pages, false)
  let sig_res : Result[@base.VersionId, @model.PdfError] = Ok(
    sig_s.rotate_page(sig_s.page_at(0).unwrap().page_id, 90),
  ) catch {
    err => Err(err)
  }
  assert_eq(
    sig_res,
    Err(@model.PermissionDenied(detail="signed PDF forbids page modification")),
  )
  // 3. Page-level signature widget (/Annots -> /FT /Sig with /V).
  let annot_sig_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R /Annots [4 0 R] >>")),
      (
        4,
        ascii(
          "<< /Type /Annot /Subtype /Widget /FT /Sig /V << /Type /Sig /ByteRange [0 1 2 3] >> >>",
        ),
      ),
    ],
    "/Root 1 0 R",
  )
  let asig_s = @pdf.PdfSdkSession::open_bytes(annot_sig_pdf)
  assert_eq(asig_s.security().has_signatures, true)
  assert_eq(asig_s.security().signature_count, 1)
  // 4. /Perms /DocMDP with /P 1.
  let mdp_pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R /Perms << /DocMDP 4 0 R >> >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
      (
        4,
        ascii(
          "<< /Type /Sig /Reference [<< /TransformMethod /DocMDP /TransformParams << /P 1 >> >>] >>",
        ),
      ),
    ],
    "/Root 1 0 R",
  )
  let mdp_s = @pdf.PdfSdkSession::open_bytes(mdp_pdf)
  assert_eq(mdp_s.security().has_signatures, true)
  assert_eq(mdp_s.security().doc_mdp_perm, Some(1))
  // 5. Ordinary PDF guards: read-only, wrong version, stale snapshot, invalid page, non-90, cancel, batch rollback.
  let normal = build_multipage_shared_resources_pdf()
  let s = @pdf.PdfSdkSession::open_bytes(normal, source_version=3UL)
  let p0_id = s.page_at(0).unwrap().page_id
  let p1_id = s.page_at(1).unwrap().page_id
  let snap0 = s.state_snapshot()
  // Read-only permission.
  let ro_res : Result[@base.VersionId, @model.PdfError] = Ok(
    s.rotate_page(p0_id, 90, permissions=@base.PermissionSet::read_only()),
  ) catch {
    err => Err(err)
  }
  guard ro_res is Err(@model.PermissionDenied(..)) else {
    fail("expected PermissionDenied for read-only")
  }
  // Wrong expected_source_version on edit and save.
  let vm_res : Result[@base.VersionId, @model.PdfError] = Ok(
    s.rotate_page(p0_id, 90, expected_source_version=@base.VersionId::new(99UL)),
  ) catch {
    err => Err(err)
  }
  assert_eq(vm_res, Err(@model.VersionMismatch(expected=99UL, actual=3UL)))
  let vms_res : Result[Bytes, @model.PdfError] = Ok(
    s.save_incremental_bytes(expected_source_version=@base.VersionId::new(99UL)),
  ) catch {
    err => Err(err)
  }
  assert_eq(vms_res, Err(@model.VersionMismatch(expected=99UL, actual=3UL)))
  // Non-90 degree rotation.
  let bad_deg : Result[@base.VersionId, @model.PdfError] = Ok(
    s.rotate_page(p0_id, 45),
  ) catch {
    err => Err(err)
  }
  guard bad_deg is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for 45 degree rotation")
  }
  // Dangling page_id.
  let bad_page : Result[@base.VersionId, @model.PdfError] = Ok(
    s.rotate_page(@base.NodeId::new(9999UL), 90),
  ) catch {
    err => Err(err)
  }
  guard bad_page is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for dangling page_id")
  }
  // Cancelled token.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="user cancel")
  let can_edit : Result[@base.VersionId, @model.PdfError] = Ok(
    s.rotate_page(p0_id, 90, cancel~),
  ) catch {
    err => Err(err)
  }
  guard can_edit is Err(@model.Cancelled(..)) else {
    fail("expected Cancelled on rotate_page")
  }
  let can_save : Result[Bytes, @model.PdfError] = Ok(
    s.save_incremental_bytes(cancel~),
  ) catch {
    err => Err(err)
  }
  guard can_save is Err(@model.Cancelled(..)) else {
    fail("expected Cancelled on save_incremental_bytes")
  }
  // Atomic batch rollback if 2nd op fails.
  let batch_res : Result[@base.VersionId, @model.PdfError] = Ok(
    s.apply_batch(
      ReadOnlyArray::from_array([
        @edit.SetPageRotation(page_id=p0_id, rotation=270),
        @edit.SetPageRotation(page_id=@base.NodeId::new(9999UL), rotation=90),
      ]),
    ),
  ) catch {
    err => Err(err)
  }
  guard batch_res is Err(@model.InvalidTarget(..)) else {
    fail("expected InvalidTarget for failed batch")
  }
  assert_eq(s.page_at(0).unwrap().effective_rotate, 90)
  assert_eq(s.can_undo(), false)
  // Stale snapshot identity check.
  ignore(s.rotate_page(p1_id, 90))
  let stale_res : Result[@base.VersionId, @model.PdfError] = Ok(
    s.rotate_page(p0_id, 180, expected_state_identity=snap0.state_identity()),
  ) catch {
    err => Err(err)
  }
  guard stale_res is Err(@model.StaleSnapshot(..)) else {
    fail("expected StaleSnapshot")
  }
}

///|
test "export_tx_log and replay_and_verify determinism" {
  let pdf = build_multipage_shared_resources_pdf()
  let s = @pdf.PdfSdkSession::open_bytes(pdf)
  let p0 = s.page_at(0).unwrap().page_id
  let p1 = s.page_at(1).unwrap().page_id
  ignore(s.rotate_page(p0, 180))
  ignore(s.rotate_page_by(p1, 90))
  ignore(
    s.apply_batch(
      ReadOnlyArray::from_array([
        @edit.SetPageRotation(page_id=p0, rotation=270),
        @edit.SetPageRotation(page_id=p1, rotation=0),
      ]),
    ),
  )
  let log = s.export_tx_log()
  let head = s.state_snapshot()
  let (replayed, replayed_id) = @edit.PdfEditor::replay_and_verify(
    s.baseline_state(),
    s.baseline_identity(),
    log,
    expected_head_id=head.state_identity(),
  )
  assert_eq(replayed_id, head.state_identity())
  assert_eq(replayed.page_at(0).unwrap().effective_rotate, 270)
  assert_eq(replayed.page_at(1).unwrap().effective_rotate, 0)
  assert_eq(replayed.page_at(2).unwrap().effective_rotate, 0)
  // Tampering with an entry must fail replay verification.
  let bad_entries : Array[@transaction.DomainTxLogEntry[@edit.PdfOp]] = []
  for e in log.entries {
    bad_entries.push(e)
  }
  bad_entries[0] = {
    ..bad_entries[0],
    op: @edit.SetPageRotation(page_id=p0, rotation=0),
  }
  let bad_log : @transaction.DomainTxLog[@edit.PdfOp] = {
    baseline_id: log.baseline_id,
    entries: ReadOnlyArray::from_array(bad_entries),
  }
  let tamper_res : Result[
    (@model.PdfState, @transaction.StateIdentity),
    @model.PdfError,
  ] = Ok(
    @edit.PdfEditor::replay_and_verify(
      s.baseline_state(),
      s.baseline_identity(),
      bad_log,
      expected_head_id=head.state_identity(),
    ),
  ) catch {
    err => Err(err)
  }
  guard tamper_res is Err(@model.ReplayMismatch(..)) else {
    fail("expected ReplayMismatch for tampered tx log")
  }
}

///|
test "writer rejects non-Page target objects before emitting bytes" {
  let pdf = build_classic_pdf(
    [
      (1, ascii("<< /Type /Catalog /Pages 2 0 R >>")),
      (
        2,
        ascii(
          "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
        ),
      ),
      (3, ascii("<< /Type /Page /Parent 2 0 R >>")),
    ],
    "/Root 1 0 R",
  )
  let s = @pdf.PdfSdkSession::open_bytes(pdf)
  let p0 = s.page_at(0).unwrap().page_id
  ignore(s.rotate_page(p0, 90))
  let bad_source : @model.PdfIncrementalSource = {
    original_bytes: pdf,
    trailer: s.trailer(),
    security: s.security(),
    source_version: s.source_version(),
    resolve_raw_dict: _ => @model.Found(ascii("<< /Type /Pages /Kids [] >>")),
  }
  let bad_res : Result[(Bytes, @model.PdfSaveMetrics), @model.PdfError] = Ok(
    @writer.write_incremental_pdf(bad_source, s.state_snapshot().state()),
  ) catch {
    err => Err(err)
  }
  guard bad_res is Err(@model.InvalidObject(..)) else {
    fail("expected InvalidObject for non-/Page target dict")
  }
  // Missing object also rejected cleanly.
  let miss_source : @model.PdfIncrementalSource = {
    ..bad_source,
    resolve_raw_dict: _ => @model.Missing,
  }
  let miss_res : Result[(Bytes, @model.PdfSaveMetrics), @model.PdfError] = Ok(
    @writer.write_incremental_pdf(miss_source, s.state_snapshot().state()),
  ) catch {
    err => Err(err)
  }
  guard miss_res is Err(@model.InvalidObject(..)) else {
    fail("expected InvalidObject for missing target dict")
  }
}
