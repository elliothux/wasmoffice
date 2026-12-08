///|
test "scaled shape and text shadows preserve the public text and no-op save" {
  let budget = @archive.Budget::default()
  let blank = @pptx.Session::create(budget)
  defer blank.close()
  let opc = @opc.Package::open(blank.save(0), budget)
  defer opc.close()
  let part = "ppt/slides/slide1.xml"
  let scaled =
    #|<a:effectLst><a:outerShdw dist="50800" sx="1000" sy="1000" algn="ctr" rotWithShape="0"><a:srgbClr val="000000"/></a:outerShdw></a:effectLst>
  let shape_shadow = scaled.replace_all(old="1000", new="62000")
  let shape =
    $|<p:sp>
    $|<p:nvSpPr><p:cNvPr id="2" name="Pill"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>
    $|<p:spPr><a:xfrm><a:off x="127000" y="127000"/><a:ext cx="2540000" cy="1000000"/></a:xfrm><a:prstGeom prst="roundRect"><a:avLst/></a:prstGeom>\{shape_shadow}</p:spPr>
    $|<p:txBody><a:bodyPr/><a:lstStyle/>
    $|<a:p><a:r><a:rPr>\{scaled}</a:rPr><a:t>First</a:t></a:r><a:r><a:t> line</a:t></a:r></a:p>
    $|<a:p><a:r><a:t>Second line</a:t></a:r></a:p>
    $|</p:txBody></p:sp>
  let original = @utf8.decode(opc.read(part))
  let input = opc.save(
    Map([
      (
        part,
        @utf8.encode(
          original.replace(old="</p:spTree>", new=shape + "</p:spTree>"),
        ),
      ),
    ]),
  )
  let session = @pptx.Session::open(input, budget)
  defer session.close()
  guard session.query()
    is {
      "objects": [
        {
          "text": String(text),
          "readOnlyReason": String(reason),
          "textReadOnlyReason": String(text_reason),
          ..
        },
      ],
      "approximations": [String(approximation)],
      ..
    } else {
    fail("Expected a single protected, approximated object")
  }
  assert_eq(text, "First line\nSecond line")
  assert_true(reason.contains("Scaled or skewed outer shadows"))
  assert_eq(text_reason, reason)
  assert_eq(approximation, part + "#2:" + reason)
  assert_eq(session.save(0), input)
}
