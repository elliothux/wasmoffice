///|
test "p36 pptx outline, scope reading, out-of-bounds suggestion, and intentional overlap" {
  let bg = "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"BgCard\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"12192000\" cy=\"6858000\"/></a:xfrm>" +
    "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"EEEEEE\"/></a:solidFill></p:spPr></p:sp>"
  let title = "<p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Title\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"457200\" y=\"457200\"/><a:ext cx=\"6000000\" cy=\"1500000\"/></a:xfrm>" +
    "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\" sz=\"1800\"/><a:t>Hello</a:t></a:r></a:p></p:txBody></p:sp>"
  let oob = "<p:sp><p:nvSpPr><p:cNvPr id=\"4\" name=\"OutOfBounds\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"11500000\" y=\"457200\"/><a:ext cx=\"2500000\" cy=\"600000\"/></a:xfrm>" +
    "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\" sz=\"1200\"/><a:t>Outside</a:t></a:r></a:p></p:txBody></p:sp>"
  let deck = p33_make_base_deck(bg + title + oob)
  let session = Session::open(deck, @archive.Budget::default())
  defer session.close()

  let outline = session.outline(0)
  guard outline is { "format": String("pptx"), "entries": Array(entries), .. } else {
    fail("bad pptx outline")
  }
  assert_eq(entries.length(), 1)

  // Missing slide rejected strictly.
  let missing_slide = try {
    ignore(session.read_scope(0, slide_id=Some("ppt/slides/missing.xml")))
    false
  } catch {
    @failure.Failure(code="not-found", ..) => true
    _ => false
  }
  assert_true(missing_slide)

  // Deterministic audit distinguishes intentional-overlap (no suggestedBatch) vs out-of-bounds (has suggestedBatch).
  let a1 = session.audit(0)
  let a2 = session.audit(0)
  assert_eq(a1.stringify(), a2.stringify())
  guard a1 is { "findings": Array(findings), .. } else {
    fail("missing pptx findings")
  }
  let mut saw_intentional = false
  let mut saw_oob_suggestion = false
  for f in findings {
    if f is Object(fm) {
      if fm.get("code") == Some(Json("intentional-overlap")) &&
        fm.get("classification") == Some(Json("intentional-overlap")) &&
        fm.get("suggestedBatch") is None {
        saw_intentional = true
      }
      if fm.get("code") == Some(Json("out-of-bounds")) &&
        fm.get("suggestedBatch") is Some(Array(batch)) &&
        batch.length() == 2 {
        saw_oob_suggestion = true
      }
    }
  }
  if !saw_intentional || !saw_oob_suggestion {
    fail(
      "saw_intentional=\{saw_intentional} saw_oob=\{saw_oob_suggestion} findings=\{a1.stringify()}",
    )
  }
}
