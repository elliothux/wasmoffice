///|
fn recovery_test_pdf(
  content~ : String = "0 0 1 rg 1 1 9 9 re f",
  length_adjustment~ : Int32 = 0,
  header_prefix~ : String = "",
  tail~ : String = "",
  annotation~ : String = "",
  include_xref~ : Bool = true,
) -> Bytes {
  let output = StringBuilder()
  output.write_string(header_prefix + "%PDF-1.4\n")
  let positions : Array[Int32] = []
  let objects = [
    "<</Type /Catalog /Pages 2 0 R>>",
    "<</Type /Pages /Count 1 /Kids [3 0 R]>>",
    "<</Type /Page /Parent 2 0 R /MediaBox [0 0 30 30] /Contents 4 0 R " +
    annotation +
    ">>",
    "<</Length \{content.length() + length_adjustment}>>\nstream\n" +
    content +
    "\nendstream",
  ]
  for i, object in objects {
    positions.push(output.to_string().length())
    output.write_string("\{i + 1} 0 obj\n\{object}\nendobj\n")
  }
  if include_xref {
    let xref = output.to_string().length()
    output.write_string("xref\n0 5\n0000000000 65535 f \n")
    for offset in positions {
      let value = offset.to_string()
      output.write_string("0000000000"[:10 - value.length()].to_owned() + value)
      output.write_string(" 00000 n \n")
    }
    output.write_string(
      "trailer\n<</Root 1 0 R /Size 5>>\nstartxref\n\{xref}\n%%EOF\n",
    )
  }
  output.write_string(tail)
  @utf8.encode(output.to_string())
}

///|
test "PDF structure recovery protects source edits, redaction, and original bytes" {
  let budget = PdfBudget::default()
  let clean = PdfSession::open(recovery_test_pdf(), budget)
  defer clean.close()
  assert_eq(clean.readOnlyReason, "")
  for
    input in [
      recovery_test_pdf(tail="trailing bytes"),
      recovery_test_pdf(header_prefix="preamble\n"),
      recovery_test_pdf(length_adjustment=2),
      recovery_test_pdf(length_adjustment=-2),
      recovery_test_pdf(include_xref=false),
      recovery_test_pdf(annotation="/Annots 99 0 R"),
    ] {
    let session = PdfSession::open(input, budget)
    defer session.close()
    assert_true(!session.recoveryDiagnostics.is_empty())
    assert_eq(session.readOnlyReason, PdfRecoveredSourceReason)
    assert_eq(session.save(0), input)
    try session.rotate_pages(0, [session.pages[0].id], 90) catch {
      @failure.Failure(code="protected-content", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Recovered source allowed a page edit")
    }
    try session.redaction_regions(0, []) catch {
      @failure.Failure(code="protected-content", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Recovered source allowed physical redaction")
    }
    try session.extract_pages(0, [session.pages[0].id]) catch {
      @failure.Failure(code="protected-content", ..) => ()
      error => raise error
    } noraise {
      _ => fail("Recovered source allowed a rewritten page extract")
    }
  }
}

///|
test "PDF recovery skips object-like bytes in streams and rejects missing required objects" {
  let source = recovery_test_pdf(
    content="% words\n9 0 obj\n<</Type /Catalog>>\nendobj",
    include_xref=false,
  )
  let session = PdfSession::open(source, PdfBudget::default())
  defer session.close()
  assert_false(session.generations.contains(9))
  let input = recovery_test_pdf(annotation="/Group 99 0 R")
  try PdfSession::open(input, PdfBudget::default()) catch {
    @failure.Failure(code="invalid-pdf", ..) => ()
    error => raise error
  } noraise {
    _ => fail("Missing required reference was accepted")
  }
}

///|
test "PDF recovery distinguishes a header-only source from a missing Catalog" {
  let budget = PdfBudget::default()
  for input in [b"%PDF-1.4\n \t\r\n", b"missing header and cross-reference"] {
    try PdfSession::open(input, budget) catch {
      @failure.Failure(code="invalid-pdf", message~, ..) =>
        assert_eq(
          message, "PDF operation failed: moonbitlang/pdflite/core.PdfError.StartXRefExpected",
        )
      error => raise error
    } noraise {
      _ => fail("Source without a PDF cross-reference or objects was accepted")
    }
  }
  try
    PdfSession::open(b"%PDF-1.4\n1 0 obj\n<</Type /Pages>>\nendobj\n", budget)
  catch {
    @failure.Failure(
      code="invalid-pdf",
      message="Missing PDF Catalog during recovery",
      ..
    ) => ()
    error => raise error
  } noraise {
    _ => fail("PDF without a Catalog was accepted")
  }
}
