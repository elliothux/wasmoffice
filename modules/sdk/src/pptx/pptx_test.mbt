///|
/// End-to-end pure-memory `PptxSession` SDK tests covering shared-media protection,
/// SmartArt local rejection, 300-slide surgical saves, external chart blocking,
/// and G02 `SaveCoordinator` stale-source/abort/cancel/confirm semantics.

///|
const SDK_P_NS : String = "http://schemas.openxmlformats.org/presentationml/2006/main"

///|
const SDK_A_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/main"

///|
const SDK_R_NS : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
const SDK_C_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
const SDK_DGM_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/diagram"

///|
fn sdk_xml_header() -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
}

///|
fn sdk_slide(inner : String) -> String {
  sdk_xml_header() +
  "<p:sld xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
  "<p:cSld><p:spTree>" +
  "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>" +
  "<p:grpSpPr/>" +
  inner +
  "</p:spTree></p:cSld></p:sld>"
}

///|
fn sdk_sp(id : UInt32, name : String, text : String) -> String {
  "<p:sp><p:nvSpPr><p:cNvPr id=\"\{id}\" name=\"\{name}\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
  "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1000000\" cy=\"500000\"/></a:xfrm></p:spPr>" +
  "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>\{text}</a:t></a:r></a:p></p:txBody></p:sp>"
}

///|
fn sdk_pic(id : UInt32, name : String, rid : String) -> String {
  "<p:pic><p:nvPicPr><p:cNvPr id=\"\{id}\" name=\"\{name}\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>" +
  "<p:blipFill><a:blip r:embed=\"\{rid}\"/></p:blipFill>" +
  "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"500000\" cy=\"500000\"/></a:xfrm></p:spPr></p:pic>"
}

///|
fn sdk_build_pptx(
  slides : Array[(String, Array[(String, String, String, Bool)])],
  extra_parts~ : Array[(String, Bytes)] = [],
) -> Bytes raise @base.CoreError {
  let ct = StringBuilder()
  ct.write_string(sdk_xml_header())
  ct.write_string(
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">",
  )
  ct.write_string(
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>",
  )
  ct.write_string(
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>",
  )
  ct.write_string("<Default Extension=\"png\" ContentType=\"image/png\"/>")
  ct.write_string(
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>",
  )
  ct.write_string(
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>",
  )
  ct.write_string(
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>",
  )
  let ids = StringBuilder()
  let prels = StringBuilder()
  prels.write_string(sdk_xml_header())
  prels.write_string(
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
  )
  prels.write_string(
    "<Relationship Id=\"rIdTheme1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/>",
  )
  let entries : Array[(String, Bytes)] = []
  for i in 0..<slides.length() {
    let n = i + 1
    let (xml, rels) = slides[i]
    ct.write_string(
      "<Override PartName=\"/ppt/slides/slide\{n}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>",
    )
    ids.write_string("<p:sldId id=\"\{256 + i}\" r:id=\"rIdS\{n}\"/>")
    prels.write_string(
      "<Relationship Id=\"rIdS\{n}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide\{n}.xml\"/>",
    )
    entries.push(("ppt/slides/slide\{n}.xml", @utf8.encode(xml)))
    let sr = StringBuilder()
    sr.write_string(sdk_xml_header())
    sr.write_string(
      "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">",
    )
    for rel in rels {
      let mode = if rel.3 { " TargetMode=\"External\"" } else { "" }
      sr.write_string(
        "<Relationship Id=\"\{rel.0}\" Type=\"\{rel.1}\" Target=\"\{rel.2}\"\{mode}/>",
      )
    }
    sr.write_string("</Relationships>")
    entries.push(
      ("ppt/slides/_rels/slide\{n}.xml.rels", @utf8.encode(sr.to_string())),
    )
  }
  ct.write_string("</Types>")
  prels.write_string("</Relationships>")
  let pres = sdk_xml_header() +
    "<p:presentation xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<p:sldIdLst>\{ids.to_string()}</p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let root_rels = sdk_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/></Relationships>"
  let theme = sdk_xml_header() +
    "<a:theme xmlns:a=\"\{SDK_A_NS}\" name=\"Office\"><a:themeElements>" +
    "<a:clrScheme name=\"Office\"><a:accent1><a:srgbClr val=\"4F81BD\"/></a:accent1></a:clrScheme>" +
    "<a:fontScheme name=\"Office\"><a:majorFont><a:latin typeface=\"Calibri Light\"/></a:majorFont><a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont></a:fontScheme>" +
    "</a:themeElements></a:theme>"
  let all : Array[(String, Bytes)] = [
    ("[Content_Types].xml", @utf8.encode(ct.to_string())),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(prels.to_string())),
    ("ppt/theme/theme1.xml", @utf8.encode(theme)),
  ]
  for e in entries {
    all.push(e)
  }
  for ep in extra_parts {
    all.push(ep)
  }
  @archive.create_zip(all)
}

///|
test "PptxSession protects shared media across unloaded slide, then deletes safely when last ref removed" {
  let img_bytes = Bytes::from_array([
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
  ])
  let smartart = "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"5\" name=\"SmartArt 1\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"100\" cy=\"100\"/></p:xfrm><a:graphic><a:graphicData uri=\"\{SDK_DGM_NS}\"><dgm:relIds xmlns:dgm=\"\{SDK_DGM_NS}\" r:dm=\"rIdDm1\"/></a:graphicData></a:graphic></p:graphicFrame>"
  let dgm_bytes = @utf8.encode("<dgm:dataModel xmlns:dgm=\"\{SDK_DGM_NS}\"/>")
  let bytes = sdk_build_pptx(
    [
      (
        sdk_slide(
          sdk_sp(2U, "Title 1", "One") +
          sdk_pic(4U, "Shared", "rIdImg1") +
          smartart,
        ),
        [
          (
            "rIdImg1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
          (
            "rIdDm1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/diagramData",
            "../diagrams/data1.xml", false,
          ),
        ],
      ),
      (
        sdk_slide(
          sdk_sp(2U, "Title 1", "Two") + sdk_pic(4U, "Shared", "rIdImg1"),
        ),
        [
          (
            "rIdImg1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/image1.png", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/media/image1.png", img_bytes),
      ("ppt/diagrams/data1.xml", dgm_bytes),
    ],
  )
  let session = @pptx.PptxSession::open_bytes(bytes, source_id="deck.pptx")
  let ids = session.slide_ids()
  let s1 = ids[0]
  // Reject SmartArt direct edit cleanly.
  let v_before = session.version_id()
  let err = try {
    ignore(session.set_shape_text(s1, 5U, ReadOnlyArray::from_array(["Nope"])))
    None
  } catch {
    e => Some(e)
  }
  inspect(err is Some(@base.UnsupportedConstruct(..)), content="true")
  inspect(session.version_id() == v_before, content="true")
  // Delete picture on Slide 1 while Slide 2 is STILL unloaded.
  ignore(session.delete_shape(s1, 4U))
  inspect(session.open_metrics().decoded_slide_parts, content="1")
  inspect(session.open_metrics().decoded_media_parts, content="0")
  let saved1 = session.save_bytes()
  let opc1 = @opc.OpcPackage::open_bytes(saved1)
  inspect(opc1.has_part("ppt/media/image1.png"), content="true")
  inspect(opc1.read_part("ppt/media/image1.png") == img_bytes, content="true")
  inspect(opc1.read_part("ppt/diagrams/data1.xml") == dgm_bytes, content="true")
  // Now delete picture on Slide 2 -> media is unreferenced and deleted on save.
  let session2 = @pptx.PptxSession::open_bytes(saved1)
  let ids2 = session2.slide_ids()
  ignore(session2.delete_shape(ids2[1], 4U))
  let saved2 = session2.save_bytes()
  let opc2 = @opc.OpcPackage::open_bytes(saved2)
  inspect(opc2.has_part("ppt/media/image1.png"), content="false")
  inspect(session2.save_metrics().unwrap().deleted_parts, content="1")
}

///|
test "PptxSession enforces G02 SaveCoordinator stale-source, abort, cancel, confirm, and blocks external chart" {
  let chart_xml = sdk_xml_header() +
    "<c:chartSpace xmlns:c=\"\{SDK_C_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<c:chart><c:plotArea><c:lineChart><c:ser><c:tx><c:v>S1</c:v></c:tx>" +
    "<c:val><c:numRef><c:f>Sheet1!$A$1:$A$2</c:f><c:numCache><c:pt idx=\"0\"><c:v>1</c:v></c:pt><c:pt idx=\"1\"><c:v>2</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:lineChart></c:plotArea></c:chart><c:externalData r:id=\"rIdE\"/></c:chartSpace>"
  let chart_rels = sdk_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdE\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/package\" Target=\"https://untrusted.invalid/x.xlsx\" TargetMode=\"External\"/></Relationships>"
  let ch_frame = "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"7\" name=\"Chart\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"100\" cy=\"100\"/></p:xfrm><a:graphic><a:graphicData uri=\"\{SDK_C_NS}\"><c:chart xmlns:c=\"\{SDK_C_NS}\" r:id=\"rIdC1\"/></a:graphicData></a:graphic></p:graphicFrame>"
  let bytes = sdk_build_pptx(
    [
      (
        sdk_slide(sdk_sp(2U, "Title 1", "Initial") + ch_frame),
        [
          (
            "rIdC1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart",
            "../charts/chart1.xml", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/charts/chart1.xml", @utf8.encode(chart_xml)),
      ("ppt/charts/_rels/chart1.xml.rels", @utf8.encode(chart_rels)),
    ],
  )
  let mut live_ver = 1UL
  let source = @archive.ByteSource::from_range(
    source_id="deck-live",
    total_size=bytes.length(),
    source_version=1UL,
    current_version=() => live_ver,
    read_at=(offset, length) => bytes[offset:offset + length].to_owned(),
  )
  let session = @pptx.PptxSession::open_source(
    source,
    primary_target_id="primary:deck-live",
  )
  let s1 = session.slide_ids()[0]
  // External chart workbook access must be rejected.
  let ext_err = try {
    ignore(session.read_embedded_xlsx_bytes(s1, 7U))
    None
  } catch {
    e => Some(e)
  }
  inspect(ext_err is Some(@base.PermissionDenied(..)), content="true")
  // Edit + save_bytes must leave dirty == true.
  ignore(session.set_shape_text(s1, 2U, ReadOnlyArray::from_array(["Edited"])))
  ignore(session.save_bytes())
  inspect(session.is_dirty(), content="true")
  // begin_save + abort_save leaves dirty == true and pending == 0.
  let req1 = session.begin_save(target=@common.Primary("primary:deck-live"))
  inspect(session.pending_save_count(), content="1")
  inspect(session.abort_save(req1.request_seq()), content="true")
  inspect(session.pending_save_count(), content="0")
  inspect(session.is_dirty(), content="true")
  // Cancelled token rejects cleanly with zero pending request.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="user cancelled")
  let cancel_err = try {
    ignore(
      session.begin_save(target=@common.Primary("primary:deck-live"), cancel~),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(cancel_err is Some(@base.Cancelled(..)), content="true")
  inspect(session.pending_save_count(), content="0")
  // Normal begin_save + confirm_save clears dirty.
  let req2 = session.begin_save(target=@common.Primary("primary:deck-live"))
  let receipt = @common.SaveReceipt::new(
    request_seq=req2.request_seq(),
    doc_id=req2.doc_id(),
    source_id=req2.source_id(),
    target=req2.target(),
    version_id=req2.version_id(),
    content_hash=req2.content_hash(),
    outcome=@common.Confirmed,
  )
  inspect(session.confirm_save(receipt) == @common.DirtyCleared, content="true")
  inspect(session.is_dirty(), content="false")
  // Stale source version drift blocks save cleanly.
  live_ver = 2UL
  let stale_err = try {
    ignore(session.begin_save(target=@common.Primary("primary:deck-live")))
    None
  } catch {
    e => Some(e)
  }
  inspect(stale_err is Some(@base.VersionMismatch(..)), content="true")
  // Undo / redo update coordinator state.
  live_ver = 1UL
  ignore(session.undo())
  inspect(session.is_dirty(), content="true")
  assert_eq(session.shape_text(s1, 2U), ReadOnlyArray::from_array(["Initial"]))
  ignore(session.redo())
  inspect(session.is_dirty(), content="false")
  assert_eq(session.shape_text(s1, 2U), ReadOnlyArray::from_array(["Edited"]))
  session.close()
  inspect(session.is_closed(), content="true")
}

///|
test "PptxSession embedded chart update commits cache + chart XML + xlsx atomically with single undo/redo" {
  let chart_xml = sdk_xml_header() +
    "<c:chartSpace xmlns:c=\"\{SDK_C_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<c:chart><c:plotArea><c:barChart><c:ser><c:tx><c:v>Q</c:v></c:tx>" +
    "<c:cat><c:strRef><c:strCache><c:pt idx=\"0\"><c:v>A</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$2</c:f><c:numCache><c:pt idx=\"0\"><c:v>10</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>"
  let chart_rels = sdk_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdX\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/package\" Target=\"../embeddings/book1.xlsx\"/></Relationships>"
  let orig_xlsx = Bytes::from_array([0x50, 0x4b, 0x03, 0x04, 0x01])
  let next_xlsx = Bytes::from_array([0x50, 0x4b, 0x03, 0x04, 0x02])
  let next_chart_xml = sdk_xml_header() +
    "<c:chartSpace xmlns:c=\"\{SDK_C_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<c:chart><c:plotArea><c:barChart><c:ser><c:tx><c:v>Q</c:v></c:tx>" +
    "<c:cat><c:strRef><c:strCache><c:pt idx=\"0\"><c:v>A</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$2</c:f><c:numCache><c:pt idx=\"0\"><c:v>42</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>"
  let ch_frame = "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"8\" name=\"Chart\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"100\" cy=\"100\"/></p:xfrm><a:graphic><a:graphicData uri=\"\{SDK_C_NS}\"><c:chart xmlns:c=\"\{SDK_C_NS}\" r:id=\"rIdC1\"/></a:graphicData></a:graphic></p:graphicFrame>"
  let bytes = sdk_build_pptx(
    [
      (
        sdk_slide(ch_frame),
        [
          (
            "rIdC1", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart",
            "../charts/chart1.xml", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/charts/chart1.xml", @utf8.encode(chart_xml)),
      ("ppt/charts/_rels/chart1.xml.rels", @utf8.encode(chart_rels)),
      ("ppt/embeddings/book1.xlsx", orig_xlsx),
    ],
  )
  let session = @pptx.PptxSession::open_bytes(bytes)
  let s1 = session.slide_ids()[0]
  assert_eq(
    session.chart_cache(s1, 8U).unwrap().series[0].values,
    ReadOnlyArray::from_array([Some(10.0)]),
  )
  let (xlsx_part, read_xlsx) = session.read_embedded_xlsx_bytes(s1, 8U)
  inspect(xlsx_part, content="ppt/embeddings/book1.xlsx")
  inspect(read_xlsx == orig_xlsx, content="true")
  let next_cache = @model.ChartCacheData::{
    title: "",
    chart_type: "bar",
    categories: ReadOnlyArray::from_array([Some("A")]),
    series: ReadOnlyArray::from_array([
      @model.ChartSeriesCache::{
        name: "Q",
        formula_ref: "Sheet1!$B$2:$B$2",
        plot_type: "bar",
        values: ReadOnlyArray::from_array([Some(42.0)]),
        x_values: ReadOnlyArray::from_array([]),
        color: None,
      },
    ]),
  }
  ignore(
    session.commit_embedded_chart_updates(
      ReadOnlyArray::from_array([
        @edit.EmbeddedChartTargetUpdate::{
          slide_id: s1,
          shape_id: 8U,
          chart_part: "ppt/charts/chart1.xml",
          next_cache,
          chart_xml_bytes: @utf8.encode(next_chart_xml),
        },
      ]),
      xlsx_part,
      next_xlsx,
    ),
  )
  let saved = session.save_bytes()
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(
    opc.read_part("ppt/embeddings/book1.xlsx") == next_xlsx,
    content="true",
  )
  let reopened = @pptx.PptxSession::open_bytes(saved)
  assert_eq(
    reopened.chart_cache(reopened.slide_ids()[0], 8U).unwrap().series[0].values,
    ReadOnlyArray::from_array([Some(42.0)]),
  )
  // Single undo rolls back cache AND both part overrides.
  inspect(session.undo(), content="true")
  assert_eq(
    session.chart_cache(s1, 8U).unwrap().series[0].values,
    ReadOnlyArray::from_array([Some(10.0)]),
  )
  inspect(
    session.read_embedded_xlsx_bytes(s1, 8U).1 == orig_xlsx,
    content="true",
  )
  let reverted_saved = session.save_bytes()
  let reverted_opc = @opc.OpcPackage::open_bytes(reverted_saved)
  inspect(
    reverted_opc.read_part("ppt/embeddings/book1.xlsx") == orig_xlsx,
    content="true",
  )
  // Redo reapplies atomically.
  inspect(session.redo(), content="true")
  assert_eq(
    session.chart_cache(s1, 8U).unwrap().series[0].values,
    ReadOnlyArray::from_array([Some(42.0)]),
  )
  inspect(
    session.read_embedded_xlsx_bytes(s1, 8U).1 == next_xlsx,
    content="true",
  )
}

///|
test "PptxSession slide_id_at, master/in-session shared media, read_media_part, and lazy replay_and_verify" {
  let img_shared_master = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x01])
  let img_shared_slides = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x02])
  let master_xml = sdk_xml_header() +
    "<p:sldMaster xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldMaster>"
  let master_rels = sdk_xml_header() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/master.png\"/></Relationships>"
  let bytes = sdk_build_pptx(
    [
      (
        sdk_slide(
          sdk_sp(2U, "Title 1", "One") +
          sdk_pic(4U, "MasterLogo", "rIdImgM") +
          sdk_pic(5U, "PairPic", "rIdImgP"),
        ),
        [
          (
            "rIdImgM", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/master.png", false,
          ),
          (
            "rIdImgP", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/pair.png", false,
          ),
        ],
      ),
      (
        sdk_slide(
          sdk_sp(2U, "Title 2", "Two") + sdk_pic(5U, "PairPic", "rIdImgP"),
        ),
        [
          (
            "rIdImgP", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/pair.png", false,
          ),
        ],
      ),
    ],
    extra_parts=[
      ("ppt/slideMasters/slideMaster1.xml", @utf8.encode(master_xml)),
      (
        "ppt/slideMasters/_rels/slideMaster1.xml.rels",
        @utf8.encode(master_rels),
      ),
      ("ppt/media/master.png", img_shared_master),
      ("ppt/media/pair.png", img_shared_slides),
    ],
  )
  let session = @pptx.PptxSession::open_bytes(bytes, source_id="corp.pptx")
  let s1 = session.slide_id_at(0).unwrap()
  let s2 = session.slide_id_at(1).unwrap()
  inspect(session.slide_id_at(2) is None, content="true")
  // Delete picture referencing master-shared media -> must NOT delete master.png on save!
  ignore(session.delete_shape(s1, 4U))
  // In-session delete of both pictures sharing pair.png -> deleted on save, restored on undo!
  ignore(session.delete_shape(s1, 5U))
  ignore(session.delete_shape(s2, 5U))
  inspect(
    session.state_snapshot().state().is_media_deleted("ppt/media/master.png"),
    content="false",
  )
  inspect(
    session.state_snapshot().state().is_media_deleted("ppt/media/pair.png"),
    content="true",
  )
  let saved_del = session.save_bytes()
  let opc_del = @opc.OpcPackage::open_bytes(saved_del)
  inspect(opc_del.has_part("ppt/media/master.png"), content="true")
  inspect(opc_del.has_part("ppt/media/pair.png"), content="false")
  // Undo restores Slide 2 pic and pair.png!
  inspect(session.undo(), content="true")
  inspect(
    session.state_snapshot().state().is_media_deleted("ppt/media/pair.png"),
    content="false",
  )
  let saved_undo = session.save_bytes()
  let opc_undo = @opc.OpcPackage::open_bytes(saved_undo)
  inspect(opc_undo.has_part("ppt/media/pair.png"), content="true")
  // read_media_part genuinely advances decoded_media_parts telemetry.
  inspect(session.open_metrics().decoded_media_parts, content="0")
  inspect(
    session.read_media_part("ppt/media/master.png") == img_shared_master,
    content="true",
  )
  inspect(session.open_metrics().decoded_media_parts, content="1")
  // Lazy open -> set_shape_text -> export_tx_log -> replay_and_verify succeeds deterministically!
  let lazy_sess = @pptx.PptxSession::open_bytes(bytes, source_id="lazy.pptx")
  let ls1 = lazy_sess.slide_id_at(0).unwrap()
  ignore(
    lazy_sess.set_shape_text(ls1, 2U, ReadOnlyArray::from_array(["Updated"])),
  )
  let log = lazy_sess.export_tx_log()
  let expected_head = lazy_sess.state_snapshot().state_identity()
  let (_, replayed_id) = @edit.PresentationSession::replay_and_verify(
    lazy_sess.baseline_state(),
    lazy_sess.baseline_identity(),
    log,
    expected_head_id=expected_head,
  )
  inspect(replayed_id == expected_head, content="true")
}
