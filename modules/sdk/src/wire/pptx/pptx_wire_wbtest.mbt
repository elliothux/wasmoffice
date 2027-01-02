///|
/// White-box wire dispatcher tests for P1-05 budget inheritance on `PptxSlot`.

///|
fn wire_pptx_ascii(s : String) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<s.length() {
    out.push(s.code_unit_at(i).to_int().to_byte())
  }
  Bytes::from_array(out[:])
}

///|
fn wire_minimal_pptx() -> Bytes {
  let p = "http://schemas.openxmlformats.org/presentationml/2006/main"
  let a = "http://schemas.openxmlformats.org/drawingml/2006/main"
  let r = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
  let ct = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/><Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/><Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/><Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/><Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/></Types>"
  let root_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
  let pres = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:presentation xmlns:p=\"\{p}\" xmlns:r=\"\{r}\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rIdMaster1\"/></p:sldMasterIdLst><p:sldSz cx=\"9144000\" cy=\"6858000\"/><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId1\"/></p:sldIdLst></p:presentation>"
  let pres_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdTheme1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/><Relationship Id=\"rIdMaster1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/></Relationships>"
  let theme = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><a:theme xmlns:a=\"\{a}\" name=\"Office\"><a:themeElements><a:clrScheme name=\"Office\"><a:accent1><a:srgbClr val=\"4472C4\"/></a:accent1></a:clrScheme><a:fontScheme name=\"Office\"><a:majorFont><a:latin typeface=\"Calibri\"/></a:majorFont><a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont></a:fontScheme><a:fmtScheme name=\"Office\"/></a:themeElements></a:theme>"
  let master = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:sldMaster xmlns:p=\"\{p}\" xmlns:a=\"\{a}\" xmlns:r=\"\{r}\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rIdLayout1\"/></p:sldLayoutIdLst></p:sldMaster>"
  let master_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdLayout1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/><Relationship Id=\"rIdTheme1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"../theme/theme1.xml\"/></Relationships>"
  let layout = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:sldLayout xmlns:p=\"\{p}\" xmlns:a=\"\{a}\" type=\"blank\"><p:cSld name=\"Blank\"><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld></p:sldLayout>"
  let layout_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdMaster1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"../slideMasters/slideMaster1.xml\"/></Relationships>"
  let slide = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:sld xmlns:p=\"\{p}\" xmlns:a=\"\{a}\" xmlns:r=\"\{r}\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Title\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000000\" cy=\"500000\"/></a:xfrm></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Slide One</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"
  let slide_rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rIdLayout1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/></Relationships>"
  @archive.create_zip([
    ("[Content_Types].xml", wire_pptx_ascii(ct)),
    ("_rels/.rels", wire_pptx_ascii(root_rels)),
    ("ppt/presentation.xml", wire_pptx_ascii(pres)),
    ("ppt/_rels/presentation.xml.rels", wire_pptx_ascii(pres_rels)),
    ("ppt/theme/theme1.xml", wire_pptx_ascii(theme)),
    ("ppt/slideMasters/slideMaster1.xml", wire_pptx_ascii(master)),
    (
      "ppt/slideMasters/_rels/slideMaster1.xml.rels",
      wire_pptx_ascii(master_rels),
    ),
    ("ppt/slideLayouts/slideLayout1.xml", wire_pptx_ascii(layout)),
    (
      "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
      wire_pptx_ascii(layout_rels),
    ),
    ("ppt/slides/slide1.xml", wire_pptx_ascii(slide)),
    ("ppt/slides/_rels/slide1.xml.rels", wire_pptx_ascii(slide_rels)),
  ]) catch {
    e => abort("zip failed: \{@common.core_error_message(e)}")
  }
}

///|
fn pptx_dispatch_json(
  slot : PptxSlot,
  raw : String,
  inputs : @common.InputList,
  cancels : @common.CancelRegistry,
) -> Map[String, Json] {
  let (cmd, obj) = match @common.parse_command_request(raw) {
    Ok(pair) => pair
    Err(msg) => abort("invalid test request: \{msg}")
  }
  let resp = slot.dispatch(cmd, obj, inputs, cancels)
  let parsed = @json.parse(resp) catch { e => abort("bad response json: \{e}") }
  guard parsed is Object(m) else { abort("response root not object") }
  m
}

///|
fn pptx_expect_ok(resp : Map[String, Json]) -> Map[String, Json] {
  guard resp.get("ok") is Some(True) else {
    abort("expected ok: \{Json::object(resp).stringify()}")
  }
  guard resp.get("value") is Some(Object(v)) else {
    abort("expected object value")
  }
  v
}

///|
fn pptx_expect_err(resp : Map[String, Json]) -> String {
  guard resp.get("ok") is Some(False) else {
    abort("expected err: \{Json::object(resp).stringify()}")
  }
  guard resp.get("error") is Some(Object(e)) else {
    abort("expected error object")
  }
  guard e.get("code") is Some(String(c)) else { abort("expected error code") }
  c
}

///|
test "P1-05 PPTX wire: session budget inheritance across omitted, empty, partial, and tightening budgets" {
  let cancels = @common.CancelRegistry::new()
  let empty = @common.InputList::new()

  // 1. Session opened with { maxOps: 0 }: omitted, {}, { maxBytes: 10000 }, and { maxOps: 100 } MUST all fail!
  let s0 = PptxSlot::new()
  let in0 = @common.InputList::new()
  in0.push(wire_minimal_pptx())
  let open0 = pptx_expect_ok(
    pptx_dispatch_json(
      s0, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":0}}", in0,
      cancels,
    ),
  )
  guard open0.get("slideIds") is Some(Array(sids0)) &&
    sids0.length() > 0 &&
    sids0[0] is String(sid0) else {
    fail("missing slideId")
  }
  for
    budget_suffix in [
      "", ",\"budget\":{}", ",\"budget\":{\"maxBytes\":10000}", ",\"budget\":{\"maxOps\":100}",
    ] {
    assert_eq(
      pptx_expect_err(
        pptx_dispatch_json(
          s0,
          "{\"command\":\"set_shape_text\",\"slideId\":\"\{sid0}\",\"shapeId\":2,\"paragraphs\":[\"Blocked\"]\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
    assert_eq(
      pptx_expect_err(
        pptx_dispatch_json(
          s0,
          "{\"command\":\"add_slide\"\{budget_suffix}}",
          empty,
          cancels,
        ),
      ),
      "ResourceLimit",
    )
  }
  s0.close()

  // 2. Session opened with { maxOps: 10 }: tightening { maxOps: 0 } fails, {} succeeds!
  let s10 = PptxSlot::new()
  let in10 = @common.InputList::new()
  in10.push(wire_minimal_pptx())
  let open10 = pptx_expect_ok(
    pptx_dispatch_json(
      s10, "{\"command\":\"open\",\"bytesSlot\":0,\"budget\":{\"maxOps\":10}}", in10,
      cancels,
    ),
  )
  guard open10.get("slideIds") is Some(Array(sids10)) &&
    sids10.length() > 0 &&
    sids10[0] is String(sid10) else {
    fail("missing slideId")
  }
  assert_eq(
    pptx_expect_err(
      pptx_dispatch_json(
        s10,
        "{\"command\":\"set_shape_text\",\"slideId\":\"\{sid10}\",\"shapeId\":2,\"paragraphs\":[\"Blocked\"],\"budget\":{\"maxOps\":0}}",
        empty,
        cancels,
      ),
    ),
    "ResourceLimit",
  )
  ignore(
    pptx_expect_ok(
      pptx_dispatch_json(
        s10,
        "{\"command\":\"set_shape_text\",\"slideId\":\"\{sid10}\",\"shapeId\":2,\"paragraphs\":[\"Allowed\"],\"budget\":{}}",
        empty,
        cancels,
      ),
    ),
  )
  s10.close()
}
