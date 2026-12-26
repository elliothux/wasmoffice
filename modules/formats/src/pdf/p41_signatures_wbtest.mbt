///|
fn p41_base_pdf(xref_stream~ : Bool = false) -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 5)
  doc.set_root(1)
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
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
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 300, 200)),
      ("Resources", dict([("Font", dict([("F", @syntax.PdfIndirect(5))]))])),
      ("Contents", @syntax.PdfIndirect(4)),
    ]),
  )
  doc.add_object_given_number(
    4,
    stream(b"BT /F 12 Tf 1 0 0 1 20 150 Tm (Contract Body) Tj ET\n", []),
  )
  doc.add_object_given_number(
    5,
    dict([
      ("Type", tag("Font")),
      ("Subtype", tag("Type1")),
      ("BaseFont", tag("Helvetica")),
      ("Encoding", tag("WinAnsiEncoding")),
    ]),
  )
  if xref_stream {
    @pdflite.pdf_write_document_with_xref_stream(doc)
  } else {
    @pdflite.pdf_write_document(doc)
  }
}

///|
fn p41_pdf_with_empty_field_and_visual_mark() -> Bytes raise {
  let doc = @pdflite.pdf_document_empty()
  doc.set_version(1, 5)
  doc.set_root(1)
  doc.set_trailer_dict(dict([("Root", @syntax.PdfIndirect(1))]))
  doc.add_object_given_number(
    1,
    dict([
      ("Type", tag("Catalog")),
      ("Pages", @syntax.PdfIndirect(2)),
      (
        "AcroForm",
        dict([("Fields", @syntax.PdfArray([@syntax.PdfIndirect(5)]))]),
      ),
    ]),
  )
  doc.add_object_given_number(
    2,
    dict([
      ("Type", tag("Pages")),
      ("Count", @syntax.PdfInteger(1)),
      ("Kids", @syntax.PdfArray([@syntax.PdfIndirect(3)])),
    ]),
  )
  doc.add_object_given_number(
    3,
    dict([
      ("Type", tag("Page")),
      ("Parent", @syntax.PdfIndirect(2)),
      ("MediaBox", pdf_rectangle(0, 0, 300, 200)),
      ("Contents", @syntax.PdfIndirect(4)),
      (
        "Annots",
        @syntax.PdfArray([@syntax.PdfIndirect(5), @syntax.PdfIndirect(6)]),
      ),
    ]),
  )
  doc.add_object_given_number(4, stream(b"", []))
  doc.add_object_given_number(
    5,
    dict([
      ("Type", tag("Annot")),
      ("Subtype", tag("Widget")),
      ("FT", tag("Sig")),
      ("T", @syntax.PdfString(b"EmptySig")),
      ("Rect", pdf_rectangle(10, 10, 100, 40)),
      ("P", @syntax.PdfIndirect(3)),
    ]),
  )
  doc.add_object_given_number(
    6,
    dict([
      ("Type", tag("Annot")),
      ("Subtype", tag("Stamp")),
      ("Name", tag("Signature")),
      ("ODSignature", @syntax.PdfBoolean(true)),
      ("T", @syntax.PdfString(b"Alice Stamp")),
      ("Rect", pdf_rectangle(120, 10, 220, 50)),
      ("P", @syntax.PdfIndirect(3)),
    ]),
  )
  @pdflite.pdf_write_document(doc)
}

///|
fn p41_raw_sig_pdf(
  byte_range_expr : String,
  contents_expr : String,
  gap_prefix~ : String = " /Contents ",
  tail~ : String = "",
) -> Bytes {
  let sb = StringBuilder()
  sb.write_string("%PDF-1.4\n")
  let offsets : Array[Int32] = []
  fn add(num : Int32, body : String) -> Unit {
    offsets.push(sb.to_string().length())
    sb.write_string("\{num} 0 obj\n\{body}\nendobj\n")
  }
  add(
    1, "<</Type /Catalog /Pages 2 0 R /AcroForm <</Fields [4 0 R] /SigFlags 3>>>>",
  )
  add(2, "<</Type /Pages /Count 1 /Kids [3 0 R]>>")
  add(
    3, "<</Type /Page /Parent 2 0 R /MediaBox [0 0 200 200] /Annots [4 0 R]>>",
  )
  add(
    4, "<</Type /Annot /Subtype /Widget /FT /Sig /T (S1) /V 5 0 R /P 3 0 R /Rect [10 10 90 40]>>",
  )
  add(
    5,
    "<</Type /Sig /Filter /Adobe.PPKLite /SubFilter /adbe.pkcs7.detached /ByteRange \{byte_range_expr}\{gap_prefix}\{contents_expr}>>",
  )
  let xref = sb.to_string().length()
  sb.write_string("xref\n0 6\n0000000000 65535 f \n")
  for off in offsets {
    sb.write_string("\{pdf_xref_offset(off)} 00000 n \n")
  }
  sb.write_string(
    "trailer\n<</Root 1 0 R /Size 6>>\nstartxref\n\{xref}\n%%EOF\n",
  )
  sb.write_string(tail)
  @utf8.encode(sb.to_string())
}

///|
fn p41_expect_failure(
  label : String,
  expected_code : String,
  action : () -> Unit raise,
) -> Unit raise {
  try action() catch {
    @failure.Failure(code~, message~, ..) =>
      assert_eq(code, expected_code, msg="\{label}: got \{code}: \{message}")
    err => fail("\{label}: unexpected error: \{err}")
  } noraise {
    _ => fail("\{label}: expected failure \{expected_code}")
  }
}

///|
test "P41.1 classifies unsigned, visual-mark, empty-field, and valid/updated signatures" {
  let empty = PdfSession::open(p41_base_pdf(), PdfBudget::default())
  defer empty.close()
  let r0 = empty.inspect_signatures(0)
  assert_eq(r0.hasSignature, false)
  assert_eq(r0.signatures.length(), 0)
  assert_eq(r0.hasUnsavedEdits, false)

  let mixed = PdfSession::open(
    p41_pdf_with_empty_field_and_visual_mark(),
    PdfBudget::default(),
  )
  defer mixed.close()
  let r1 = mixed.inspect_signatures(0)
  assert_eq(r1.hasSignature, false)
  assert_eq(r1.signatures.length(), 2)
  assert_eq(r1.signatures[0].kind, "empty-field")
  assert_eq(r1.signatures[0].fieldName, "EmptySig")
  assert_true(r1.signatures[0].pageId is Some(_))
  assert_true(r1.signatures[0].rect is Some(_))
  assert_eq(r1.signatures[1].kind, "visual-mark")
  assert_eq(r1.signatures[1].name, Some("Alice Stamp"))

  // Sign empty field on mixed PDF, then inspect both full coverage and post-sign append.
  let prep = mixed.prepare_incremental_sign(
    0,
    field_name=Some("EmptySig"),
    reason=Some("Approved"),
    location=Some("Bangkok"),
    signer_name=Some("Alice"),
    signing_time=Some("D:20261225100000Z"),
    reserved_contents_bytes=128,
  )
  let fake_der = Bytes::makei(16, i => (0x30 + i).to_byte())
  let committed = mixed.commit_incremental_sign(
    0,
    prep.requestId,
    prep.sourceDigest,
    fake_der,
  )
  let signed = PdfSession::open(committed.bytes, PdfBudget::default())
  defer signed.close()
  let r2 = signed.inspect_signatures(0)
  assert_eq(r2.hasSignature, true)
  let sig = r2.signatures.filter(e => e.kind == "digital-signature")[0]
  assert_eq(sig.fieldName, "EmptySig")
  assert_eq(sig.structureStatus, "valid")
  assert_eq(sig.coversFullDocument, true)
  assert_eq(sig.incrementalUpdatesAfter, false)
  assert_eq(sig.uncoveredTailBytes, 0)
  assert_eq(sig.permissionLevel, "unrestricted")
  assert_eq(sig.filter, Some("Adobe.PPKLite"))
  assert_eq(sig.subFilter, Some("adbe.pkcs7.detached"))
  assert_eq(sig.name, Some("Alice"))
  assert_eq(sig.signingReason, Some("Approved"))
  assert_eq(sig.location, Some("Bangkok"))
  assert_eq(sig.signingTime, Some("D:20261225100000Z"))
  // Existing signature protection remains intact on reopened signed PDF.
  assert_true(!signed.readOnlyReason.is_empty())
  // Appending bytes after signature marks incrementalUpdatesAfter = true.
  let appended = committed.bytes + b"\n% post-sign update\n"
  let signed_after = PdfSession::open(appended, PdfBudget::default())
  defer signed_after.close()
  let r3 = signed_after.inspect_signatures(0)
  let sig3 = r3.signatures.filter(e => e.kind == "digital-signature")[0]
  assert_eq(sig3.structureStatus, "valid")
  assert_eq(sig3.coversFullDocument, false)
  assert_eq(sig3.incrementalUpdatesAfter, true)
  assert_true(sig3.uncoveredTailBytes > 0)
}

///|
test "P41.1 strict ByteRange and raw /Contents gap validation edge cases" {
  let cases : Array[(String, Bytes)] = [
    ("a != 0", p41_raw_sig_pdf("[1 10 20 5]", "<01020304>")),
    ("b <= 0", p41_raw_sig_pdf("[0 0 20 5]", "<01020304>")),
    ("overlapping gap", p41_raw_sig_pdf("[0 20 20 5]", "<01020304>")),
    ("d <= 0", p41_raw_sig_pdf("[0 10 20 0]", "<01020304>")),
    ("past EOF", p41_raw_sig_pdf("[0 10 20 999999]", "<01020304>")),
    ("odd hex", p41_raw_sig_pdf("[0 10 20 5]", "<010>")),
    ("non-hex gap", p41_raw_sig_pdf("[0 10 20 5]", "<ZZZZ>")),
    (
      "wrong prefix",
      p41_raw_sig_pdf("[0 10 20 5]", "<0102>", gap_prefix=" /Other "),
    ),
  ]
  for pair in cases {
    let opened = Some(PdfSession::open(pair.1, PdfBudget::default())) catch {
      @failure.Failure(code="invalid-pdf", ..) if pair.0 == "non-hex gap" ||
        pair.0 == "odd hex" => None
      error => raise error
    }
    if opened is Some(session) {
      let report = session.inspect_signatures(0)
      session.close()
      assert_eq(report.hasSignature, true, msg=pair.0)
      assert_eq(report.signatures[0].structureStatus, "invalid", msg=pair.0)
      assert_true(!report.signatures[0].reason.is_empty(), msg=pair.0)
    }
  }
  // Valid literal mismatch when /ByteRange points at a different span than /Contents.
  let probe_pdf = p41_raw_sig_pdf("[0 100 106 20]", "<AABBCCDD>")
  let s = PdfSession::open(probe_pdf, PdfBudget::default())
  defer s.close()
  let rep = s.inspect_signatures(0)
  assert_eq(rep.signatures[0].structureStatus, "invalid")
}

///|
test "P41.2 extractSignatureMaterial returns exact /Contents, ByteRange bytes, and SHA-256 digest" {
  let base = PdfSession::open(p41_base_pdf(), PdfBudget::default())
  defer base.close()
  let prep = base.prepare_incremental_sign(0, reserved_contents_bytes=64)
  let der = Bytes::makei(12, i => (0xA0 + i).to_byte())
  let committed = base.commit_incremental_sign(
    0,
    prep.requestId,
    prep.sourceDigest,
    der,
  )
  let signed = PdfSession::open(committed.bytes, PdfBudget::default())
  defer signed.close()
  let rep = signed.inspect_signatures(0)
  let sig_id = rep.signatures[0].id
  let mat = signed.extract_signature_material(0, signature_id=Some(sig_id))
  assert_eq(mat.contentsBytes.length(), 64)
  assert_true(mat.contentsBytes[:12] == der[:])
  assert_eq(mat.signedDataBytes, prep.signedData)
  assert_eq(mat.digestSha256, prep.digestSha256)
  // Digest-only mode returns 32-byte raw SHA-256 digest.
  let digest_mat = signed.extract_signature_material(
    0,
    index=Some(0),
    digest_only=true,
  )
  assert_eq(digest_mat.signedDataBytes.length(), 32)
  assert_eq(
    sig_bytes_to_hex_lower(digest_mat.signedDataBytes[:]),
    prep.digestSha256,
  )
  // Reject maxBytes smaller than contents.
  p41_expect_failure("maxBytes too small", "limit-exceeded", () => {
    ignore(
      signed.extract_signature_material(
        0,
        signature_id=Some(sig_id),
        max_bytes=10,
      ),
    )
  })
}

///|
test "P41.3-P41.4 incremental signing works on classic and xref-stream PDFs, DocMDP, and rejects invalid commits" {
  for is_stream in [false, true] {
    let source = p41_base_pdf(xref_stream=is_stream)
    let session = PdfSession::open(source, PdfBudget::default())
    defer session.close()
    let prep = session.prepare_incremental_sign(
      0,
      doc_mdp_p=Some(2),
      reserved_contents_bytes=128,
      request_id=Some("req-\{is_stream}"),
    )
    assert_eq(prep.requestId, "req-\{is_stream}")
    assert_eq(prep.byteRange[0], 0)
    assert_true(prep.byteRange[1] > source.length())
    assert_true(prep.byteRange[2] > prep.byteRange[1])
    assert_true(prep.byteRange[3] > 0)
    let der = Bytes::makei(20, i => (i + 1).to_byte())
    let committed = session.commit_incremental_sign(
      0,
      prep.requestId,
      prep.sourceDigest,
      der,
    )
    // Source prefix is byte-for-byte identical, and session itself is unmutated.
    assert_true(committed.bytes[:source.length()] == source[:])
    assert_eq(session.original, source)
    assert_eq(session.revision, 0)
    assert_eq(session.stateId, 0)
    // Xref style preserved.
    let info = inspect_pdf_tail_xref(committed.bytes, PdfBudget::default())
    assert_eq(info.isXrefStream, is_stream)
    // Reopen and verify /DocMDP /P 2 (form-and-sign) allows a second approval signature.
    let signed = PdfSession::open(committed.bytes, PdfBudget::default())
    defer signed.close()
    let rep1 = signed.inspect_signatures(0)
    assert_eq(rep1.signatures[0].permissionLevel, "form-and-sign")
    assert_eq(rep1.signatures[0].docMdpP, Some(2))
    assert_eq(rep1.signatures[0].hasPermsRef, true)
    assert_eq(rep1.signatures[0].structureStatus, "valid")
    // Requesting DocMDP on an already signed document is rejected.
    p41_expect_failure("second DocMDP", "protected-content", () => {
      ignore(signed.prepare_incremental_sign(0, doc_mdp_p=Some(2)))
    })
    let prep2 = signed.prepare_incremental_sign(0, reserved_contents_bytes=128)
    let der2 = Bytes::makei(24, i => (0x50 + i).to_byte())
    let committed2 = signed.commit_incremental_sign(
      0,
      prep2.requestId,
      prep2.sourceDigest,
      der2,
    )
    assert_true(
      committed2.bytes[:committed.bytes.length()] == committed.bytes[:],
    )
    let double_signed = PdfSession::open(committed2.bytes, PdfBudget::default())
    defer double_signed.close()
    let rep2 = double_signed.inspect_signatures(0)
    assert_eq(rep2.signatures.length(), 2)
    assert_eq(rep2.signatures[0].incrementalUpdatesAfter, true)
    assert_eq(rep2.signatures[1].coversFullDocument, true)
    assert_eq(rep2.signatures[1].structureStatus, "valid")
  }
  // /DocMDP /P 1 forbids additional signatures.
  let base_p1 = PdfSession::open(p41_base_pdf(), PdfBudget::default())
  defer base_p1.close()
  let prep_p1 = base_p1.prepare_incremental_sign(
    0,
    doc_mdp_p=Some(1),
    reserved_contents_bytes=64,
  )
  let comm_p1 = base_p1.commit_incremental_sign(
    0,
    prep_p1.requestId,
    prep_p1.sourceDigest,
    b"\x30\x01\x02\x03",
  )
  let cert_p1 = PdfSession::open(comm_p1.bytes, PdfBudget::default())
  defer cert_p1.close()
  assert_eq(
    cert_p1.inspect_signatures(0).signatures[0].permissionLevel,
    "no-changes",
  )
  p41_expect_failure("DocMDP P=1 blocks signing", "protected-content", () => {
    ignore(cert_p1.prepare_incremental_sign(0))
  })
  // Rejection paths: oversized DER, empty DER, wrong requestId, wrong digest, cancel.
  let s = PdfSession::open(p41_base_pdf(), PdfBudget::default())
  defer s.close()
  let p_over = s.prepare_incremental_sign(0, reserved_contents_bytes=64)
  p41_expect_failure("oversized DER", "limit-exceeded", () => {
    ignore(
      s.commit_incremental_sign(
        0,
        p_over.requestId,
        p_over.sourceDigest,
        Bytes::makei(65, _ => b'\x01'),
      ),
    )
  })
  // Candidate was consumed and discarded on failure.
  p41_expect_failure("replay after failure", "invalid-operation", () => {
    ignore(
      s.commit_incremental_sign(
        0,
        p_over.requestId,
        p_over.sourceDigest,
        b"\x01",
      ),
    )
  })
  let p_cancel = s.prepare_incremental_sign(0, reserved_contents_bytes=64)
  assert_eq(
    s.cancel_incremental_sign(request_id=Some(p_cancel.requestId)),
    true,
  )
  assert_eq(s.cancel_incremental_sign(), false)
  p41_expect_failure("commit after cancel", "invalid-operation", () => {
    ignore(
      s.commit_incremental_sign(
        0,
        p_cancel.requestId,
        p_cancel.sourceDigest,
        b"\x01",
      ),
    )
  })
  let p_bad_id = s.prepare_incremental_sign(0, reserved_contents_bytes=64)
  p41_expect_failure("wrong requestId", "stale-revision", () => {
    ignore(
      s.commit_incremental_sign(0, "wrong-id", p_bad_id.sourceDigest, b"\x01"),
    )
  })
  let p_bad_digest = s.prepare_incremental_sign(0, reserved_contents_bytes=64)
  p41_expect_failure("wrong digest", "stale-revision", () => {
    ignore(
      s.commit_incremental_sign(0, p_bad_digest.requestId, "deadbeef", b"\x01"),
    )
  })
  // Unsaved in-memory edits block signing.
  ignore(s.rotate_pages(0, [s.pages[0].id], 90))
  p41_expect_failure("unsaved edits block signing", "protected-content", () => {
    ignore(s.prepare_incremental_sign(s.revision))
  })
}
