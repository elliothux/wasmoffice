///|
/// P58.8C SDK tests for `PptxSession`:
/// - Multi-master slide add, duplicate, move, delete with undo/redo and save/reopen
/// - Chart/workbook isolation across duplicate edits (before and after save/reopen)
/// - Shared media reference safety across duplicate -> delete original -> delete copy
/// - Cancellation & mid-commit budget rollback atomicity
/// - Permission enforcement, last-slide delete guard, and nonexistent shape guard
/// - Shape bounds, picture crop/opacity, table cell edit, and tx log replay

///|
fn s8c_hdr() -> String {
  "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
}

///|
fn s8c_build_deck() -> Bytes raise @base.CoreError {
  let img_bytes = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0xaa, 0xbb])
  let xlsx_bytes = Bytes::from_array([0x50, 0x4b, 0x03, 0x04, 0x01])
  let ct = s8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Default Extension=\"xlsx\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>" +
    "<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>" +
    "<Override PartName=\"/ppt/slideMasters/slideMaster2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/charts/chart1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.drawingml.chart+xml\"/>" +
    "</Types>"
  let root_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = s8c_hdr() +
    "<p:presentation xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rIdS1\"/></p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let pres_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdT1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme\" Target=\"theme/theme1.xml\"/>" +
    "<Relationship Id=\"rIdS1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "</Relationships>"
  let theme = s8c_hdr() +
    "<a:theme xmlns:a=\"\{SDK_A_NS}\" name=\"T\"><a:themeElements>" +
    "<a:clrScheme name=\"T\"><a:accent1><a:srgbClr val=\"2563EB\"/></a:accent1></a:clrScheme>" +
    "<a:fontScheme name=\"T\"><a:majorFont><a:latin typeface=\"Calibri\"/></a:majorFont><a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont></a:fontScheme>" +
    "</a:themeElements></a:theme>"
  let master = s8c_hdr() +
    "<p:sldMaster xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldMaster>"
  let layout = s8c_hdr() +
    "<p:sldLayout xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let l1_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"../slideMasters/slideMaster1.xml\"/></Relationships>"
  let l2_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdM\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"../slideMasters/slideMaster2.xml\"/></Relationships>"
  let tbl = "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"9\" name=\"Tbl\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
    "<p:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"2000000\" cy=\"1000000\"/></p:xfrm>" +
    "<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\">" +
    "<a:tbl><a:tblGrid><a:gridCol w=\"1000000\"/><a:gridCol w=\"1000000\"/></a:tblGrid>" +
    "<a:tr h=\"500000\"><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>A1</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc>" +
    "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>B1</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc></a:tr>" +
    "</a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
  let ch = "<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"8\" name=\"Chart\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>" +
    "<p:xfrm><a:off x=\"100\" y=\"100\"/><a:ext cx=\"500\" cy=\"500\"/></p:xfrm>" +
    "<a:graphic><a:graphicData uri=\"\{SDK_C_NS}\"><c:chart xmlns:c=\"\{SDK_C_NS}\" r:id=\"rIdC\"/></a:graphicData></a:graphic></p:graphicFrame>"
  let slide1 = sdk_slide(
    sdk_sp(2U, "Box", "Orig") + sdk_pic(4U, "Pic", "rIdI") + ch + tbl,
  )
  let slide1_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdI\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/shared.png\"/>" +
    "<Relationship Id=\"rIdC\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart\" Target=\"../charts/chart1.xml\"/>" +
    "</Relationships>"
  let chart1 = s8c_hdr() +
    "<c:chartSpace xmlns:c=\"\{SDK_C_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<c:chart><c:plotArea><c:barChart><c:ser><c:tx><c:v>Q</c:v></c:tx>" +
    "<c:cat><c:strRef><c:strCache><c:pt idx=\"0\"><c:v>A</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$2</c:f><c:numCache><c:pt idx=\"0\"><c:v>10</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>"
  let chart1_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdX\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/package\" Target=\"../embeddings/book1.xlsx\"/>" +
    "</Relationships>"
  @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels)),
    ("ppt/theme/theme1.xml", @utf8.encode(theme)),
    ("ppt/slideMasters/slideMaster1.xml", @utf8.encode(master)),
    ("ppt/slideMasters/slideMaster2.xml", @utf8.encode(master)),
    ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout)),
    ("ppt/slideLayouts/slideLayout2.xml", @utf8.encode(layout)),
    ("ppt/slideLayouts/_rels/slideLayout1.xml.rels", @utf8.encode(l1_rels)),
    ("ppt/slideLayouts/_rels/slideLayout2.xml.rels", @utf8.encode(l2_rels)),
    ("ppt/slides/slide1.xml", @utf8.encode(slide1)),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(slide1_rels)),
    ("ppt/charts/chart1.xml", @utf8.encode(chart1)),
    ("ppt/charts/_rels/chart1.xml.rels", @utf8.encode(chart1_rels)),
    ("ppt/embeddings/book1.xlsx", xlsx_bytes),
    ("ppt/media/shared.png", img_bytes),
  ])
}

///|
test "P58.8C SDK: duplicate isolates chart/xlsx, delete preserves shared media until last ref removed" {
  let raw = s8c_build_deck()
  let session = @pptx.PptxSession::open_bytes(raw)
  let s1 = session.slide_ids()[0]
  // Reject deleting the last remaining slide.
  let last_err = try {
    ignore(session.delete_slide(s1))
    None
  } catch {
    e => Some(e)
  }
  inspect(last_err is Some(@base.InvalidTarget(..)), content="true")
  // Reject nonexistent shape edit cleanly with zero version drift.
  let v0 = session.version_id()
  let bad_shape = try {
    ignore(session.edit_shape_bounds(s1, 9999U, 0L, 0L, 10L, 10L))
    None
  } catch {
    e => Some(e)
  }
  inspect(bad_shape is Some(@base.InvalidTarget(..)), content="true")
  inspect(session.version_id() == v0, content="true")
  // Duplicate slide 1 -> s2.
  let s2 = session.duplicate_slide(s1)
  inspect(session.slide_count(), content="2")
  let (xlsx1, _) = session.read_embedded_xlsx_bytes(s1, 8U)
  let (xlsx2, _) = session.read_embedded_xlsx_bytes(s2, 8U)
  inspect(xlsx1 != xlsx2, content="true")
  // In-state chart lookup must strictly separate original and duplicated workbooks.
  assert_eq(
    session.chart_parts_for_embedded_xlsx(xlsx1),
    ReadOnlyArray::from_array(["ppt/charts/chart1.xml"]),
  )
  let s2_chart_parts = session.chart_parts_for_embedded_xlsx(xlsx2)
  inspect(s2_chart_parts.length(), content="1")
  inspect(s2_chart_parts[0] != "ppt/charts/chart1.xml", content="true")
  // Edit ONLY duplicate's chart, bounds, picture style, text, and table cell.
  let next_xlsx2 = Bytes::from_array([0x50, 0x4b, 0x03, 0x04, 0x99])
  let next_chart_xml = s8c_hdr() +
    "<c:chartSpace xmlns:c=\"\{SDK_C_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<c:chart><c:plotArea><c:barChart><c:ser><c:tx><c:v>Q</c:v></c:tx>" +
    "<c:cat><c:strRef><c:strCache><c:pt idx=\"0\"><c:v>A</c:v></c:pt></c:strCache></c:strRef></c:cat>" +
    "<c:val><c:numRef><c:f>Sheet1!$B$2:$B$2</c:f><c:numCache><c:pt idx=\"0\"><c:v>99</c:v></c:pt></c:numCache></c:numRef></c:val>" +
    "</c:ser></c:barChart></c:plotArea></c:chart><c:externalData r:id=\"rIdX\"/></c:chartSpace>"
  let next_cache = @model.ChartCacheData::{
    title: "",
    chart_type: "bar",
    categories: ReadOnlyArray::from_array([Some("A")]),
    series: ReadOnlyArray::from_array([
      @model.ChartSeriesCache::{
        name: "Q",
        formula_ref: "Sheet1!$B$2:$B$2",
        plot_type: "bar",
        values: ReadOnlyArray::from_array([Some(99.0)]),
        x_values: ReadOnlyArray::from_array([]),
        color: None,
      },
    ]),
  }
  ignore(
    session.commit_embedded_chart_updates(
      ReadOnlyArray::from_array([
        @edit.EmbeddedChartTargetUpdate::{
          slide_id: s2,
          shape_id: 8U,
          chart_part: s2_chart_parts[0],
          next_cache,
          chart_xml_bytes: @utf8.encode(next_chart_xml),
        },
      ]),
      xlsx2,
      next_xlsx2,
    ),
  )
  ignore(session.edit_shape_bounds(s2, 2U, 200L, 300L, 400000L, 200000L))
  ignore(
    session.edit_picture_style(
      s2,
      4U,
      crop_l=Some(5000),
      opacity_pct=Some(50000),
    ),
  )
  ignore(
    session.edit_table_cell_text(
      s2,
      9U,
      0,
      1,
      ReadOnlyArray::from_array(["DupB1"]),
    ),
  )
  // Original slide 1 MUST remain completely unchanged.
  assert_eq(
    session.chart_cache(s1, 8U).unwrap().series[0].values,
    ReadOnlyArray::from_array([Some(10.0)]),
  )
  assert_eq(
    session.chart_cache(s2, 8U).unwrap().series[0].values,
    ReadOnlyArray::from_array([Some(99.0)]),
  )
  assert_eq(
    session.slide_shapes(0)[3].table.unwrap().cell(0, 1).unwrap().paragraphs,
    ReadOnlyArray::from_array(["B1"]),
  )
  assert_eq(
    session.slide_shapes(1)[3].table.unwrap().cell(0, 1).unwrap().paragraphs,
    ReadOnlyArray::from_array(["DupB1"]),
  )
  // Add a clean blank slide on Master 2 so we can delete both s1 and s2 and watch shared.png drop only after last ref!
  let s3 = session.add_slide(
    layout_part=Some("ppt/slideLayouts/slideLayout2.xml"),
    insert_at=Some(2),
  )
  assert_eq(
    session.slide_master_part(s3),
    Some("ppt/slideMasters/slideMaster2.xml"),
  )
  // Delete original s1 -> shared.png MUST survive for s2.
  ignore(session.delete_slide(s1))
  let saved1 = session.save_bytes()
  let opc1 = @opc.OpcPackage::open_bytes(saved1)
  inspect(opc1.has_part("ppt/media/shared.png"), content="true")
  inspect(opc1.has_part("ppt/charts/chart1.xml"), content="false")
  inspect(opc1.has_part("ppt/embeddings/book1.xlsx"), content="false")
  inspect(opc1.has_part(s2_chart_parts[0]), content="true")
  inspect(opc1.read_part(xlsx2) == next_xlsx2, content="true")
  // Now delete duplicate s2 -> shared.png MUST be deleted!
  ignore(session.delete_slide(s2))
  let saved2 = session.save_bytes()
  let opc2 = @opc.OpcPackage::open_bytes(saved2)
  inspect(opc2.has_part("ppt/media/shared.png"), content="false")
  inspect(opc2.has_part(s2_chart_parts[0]), content="false")
  inspect(opc2.has_part(xlsx2), content="false")
  // Replay log from baseline verifies deterministically!
  let log = session.export_tx_log()
  let head_id = session.state_snapshot().state_identity()
  let (_, replayed_id) = @edit.PresentationSession::replay_and_verify(
    session.baseline_state(),
    session.baseline_identity(),
    log,
    expected_head_id=head_id,
  )
  inspect(replayed_id == head_id, content="true")
}

///|
test "P58.8C SDK: cancel, mid-tx budget rollback, permissions, move, undo/redo" {
  let raw = s8c_build_deck()
  let session = @pptx.PptxSession::open_bytes(raw)
  let s1 = session.slide_ids()[0]
  let v0 = session.version_id()
  // Pre-cancelled duplicate leaves everything intact.
  let cancel = @base.CancellationToken::new()
  cancel.cancel(reason="mid-dup")
  let c_err = try {
    ignore(session.duplicate_slide(s1, cancel~))
    None
  } catch {
    e => Some(e)
  }
  inspect(c_err is Some(@base.Cancelled(..)), content="true")
  inspect(session.slide_count(), content="1")
  inspect(session.version_id() == v0, content="true")
  // Budget failure inside DomainSession::commit rolls back duplicate atomically.
  let tiny = @base.Budget::new(
    max_ops=10,
    max_nodes=10,
    max_bytes=8,
    max_resources=10,
  )
  let b_err = try {
    ignore(session.duplicate_slide(s1, budget=tiny))
    None
  } catch {
    e => Some(e)
  }
  inspect(b_err is Some(@base.BudgetExceeded(..)), content="true")
  inspect(session.slide_count(), content="1")
  inspect(session.version_id() == v0, content="true")
  inspect(
    session.state_snapshot().state().pending_part_overrides().is_empty(),
    content="true",
  )
  // Missing EditStructure rejects add/duplicate/move/delete cleanly.
  let content_only = @base.PermissionSet::from_array([
    @base.Permission::Read,
    @base.Permission::EditContent,
  ])
  let p_err = try {
    ignore(session.add_slide(permissions=content_only))
    None
  } catch {
    e => Some(e)
  }
  inspect(p_err is Some(@base.PermissionDenied(..)), content="true")
  // Missing EditContent rejects bounds/picture/table edits cleanly.
  let struct_only = @base.PermissionSet::from_array([
    @base.Permission::Read,
    @base.Permission::EditStructure,
  ])
  let pic_err = try {
    ignore(
      session.edit_picture_style(
        s1,
        4U,
        opacity_pct=Some(50000),
        permissions=struct_only,
      ),
    )
    None
  } catch {
    e => Some(e)
  }
  inspect(pic_err is Some(@base.PermissionDenied(..)), content="true")
  // Add, move, undo, redo.
  let s2 = session.add_slide()
  assert_eq(session.slide_ids(), ReadOnlyArray::from_array([s1, s2]))
  ignore(session.move_slide(s2, 0))
  assert_eq(session.slide_ids(), ReadOnlyArray::from_array([s2, s1]))
  inspect(session.undo(), content="true")
  assert_eq(session.slide_ids(), ReadOnlyArray::from_array([s1, s2]))
  inspect(session.redo(), content="true")
  assert_eq(session.slide_ids(), ReadOnlyArray::from_array([s2, s1]))
  // Undo back to clean state.
  inspect(session.undo(), content="true")
  inspect(session.undo(), content="true")
  inspect(session.slide_count(), content="1")
  inspect(session.is_dirty(), content="false")
  // G01 monotonic NodeId across undo + new add_slide.
  let s_after_undo = session.add_slide()
  inspect(s_after_undo != s2, content="true")
}

///|
test "P58.8C SDK: deleting unloaded slide drops exclusive ppt/media/image2.png and keeps shared media" {
  let shared_png = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0xaa, 0x01])
  let exclusive_png = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0xbb, 0x02])
  let ct = s8c_hdr() +
    "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
    "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
    "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
    "<Default Extension=\"png\" ContentType=\"image/png\"/>" +
    "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml\"/>" +
    "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>" +
    "</Types>"
  let root_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"ppt/presentation.xml\"/>" +
    "</Relationships>"
  let pres = s8c_hdr() +
    "<p:presentation xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\">" +
    "<p:sldIdLst><p:sldId id=\"256\" r:id=\"rIdS1\"/><p:sldId id=\"257\" r:id=\"rIdS2\"/></p:sldIdLst>" +
    "<p:sldSz cx=\"12192000\" cy=\"6858000\"/></p:presentation>"
  let pres_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdS1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>" +
    "<Relationship Id=\"rIdS2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>" +
    "</Relationships>"
  let layout = s8c_hdr() +
    "<p:sldLayout xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let slide1 = sdk_slide(sdk_pic(2U, "Shared", "rIdSh"))
  let slide1_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdSh\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/shared.png\"/>" +
    "</Relationships>"
  let slide2 = sdk_slide(
    sdk_pic(2U, "Shared", "rIdSh") + sdk_pic(3U, "OnlyS2", "rIdEx"),
  )
  let slide2_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdL\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout\" Target=\"../slideLayouts/slideLayout1.xml\"/>" +
    "<Relationship Id=\"rIdSh\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/shared.png\"/>" +
    "<Relationship Id=\"rIdEx\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/image\" Target=\"../media/image2.png\"/>" +
    "</Relationships>"
  let raw = @archive.create_zip([
    ("[Content_Types].xml", @utf8.encode(ct)),
    ("_rels/.rels", @utf8.encode(root_rels)),
    ("ppt/presentation.xml", @utf8.encode(pres)),
    ("ppt/_rels/presentation.xml.rels", @utf8.encode(pres_rels)),
    ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout)),
    ("ppt/slides/slide1.xml", @utf8.encode(slide1)),
    ("ppt/slides/_rels/slide1.xml.rels", @utf8.encode(slide1_rels)),
    ("ppt/slides/slide2.xml", @utf8.encode(slide2)),
    ("ppt/slides/_rels/slide2.xml.rels", @utf8.encode(slide2_rels)),
    ("ppt/media/shared.png", shared_png),
    ("ppt/media/image2.png", exclusive_png),
  ])
  let session = @pptx.PptxSession::open_bytes(raw)
  let s2 = session.slide_ids()[1]
  inspect(session.open_metrics().decoded_slide_parts, content="0")
  ignore(session.delete_slide(s2))
  let saved = session.save_bytes()
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide2.xml"), content="false")
  inspect(opc.has_part("ppt/media/image2.png"), content="false")
  inspect(opc.has_part("ppt/media/shared.png"), content="true")
}

///|
fn s8c_build_linked_slides_deck(
  slide1_inner : String,
  slide1_rels : Array[(String, String, String, Bool)],
  extra_parts~ : Array[(String, Bytes)] = [],
) -> Bytes raise @base.CoreError {
  sdk_build_pptx(
    [
      (sdk_slide(slide1_inner), slide1_rels),
      (sdk_slide(sdk_sp(2U, "Target", "Slide B")), []),
    ],
    extra_parts~,
  )
}

///|
test "P0-05 SDK: delete_slide strips Slide A hlinkClick jump, saves/reopens cleanly, and undo restores both" {
  let s1_inner = "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"2\" name=\"Jump\"><a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/></p:cNvPr><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"2000\" cy=\"500\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\" b=\"1\"><a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/></a:rPr><a:t>Go to B</a:t></a:r></a:p></p:txBody></p:sp>"
  let raw = s8c_build_linked_slides_deck(s1_inner, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
  ])
  let session = @pptx.PptxSession::open_bytes(raw)
  let s1 = session.slide_ids()[0]
  let s2 = session.slide_ids()[1]
  // Duplicate Slide A too -> verifies incremental overlay strips BOTH Slide A and its duplicate!
  let s3 = session.duplicate_slide(s1)
  ignore(session.delete_slide(s2))
  inspect(session.slide_count(), content="2")
  let saved = session.save_bytes()
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide2.xml"), content="false")
  let xml1 = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(xml1.contains("hlinkClick"), content="false")
  inspect(xml1.contains("rId2"), content="false")
  inspect(xml1.contains("Go to B"), content="true")
  inspect(xml1.contains("b=\"1\""), content="true")
  let rels1 = @utf8.decode(opc.read_part("ppt/slides/_rels/slide1.xml.rels"))
  inspect(rels1.contains("Id=\"rId2\""), content="false")
  // Reopen succeeds cleanly and preserves Slide A & Slide C text.
  let reopened = @pptx.PptxSession::open_bytes(saved)
  inspect(reopened.slide_count(), content="2")
  assert_eq(
    reopened.shape_text(reopened.slide_ids()[0], 2U),
    ReadOnlyArray::from_array(["Go to B"]),
  )
  assert_eq(
    reopened.shape_text(reopened.slide_ids()[1], 2U),
    ReadOnlyArray::from_array(["Go to B"]),
  )
  // Replay tx log verifies deterministically.
  let log = session.export_tx_log()
  let head_id = session.state_snapshot().state_identity()
  let (_, replayed_id) = @edit.PresentationSession::replay_and_verify(
    session.baseline_state(),
    session.baseline_identity(),
    log,
    expected_head_id=head_id,
  )
  inspect(replayed_id == head_id, content="true")
  // Undo atomically restores BOTH Slide B AND Slide A's rId2 jump link!
  inspect(session.undo(), content="true")
  inspect(session.slide_count(), content="3")
  assert_eq(session.slide_ids(), ReadOnlyArray::from_array([s1, s3, s2]))
  let saved_undo = session.save_bytes()
  let opc_undo = @opc.OpcPackage::open_bytes(saved_undo)
  inspect(opc_undo.has_part("ppt/slides/slide2.xml"), content="true")
  let undo_xml1 = @utf8.decode(opc_undo.read_part("ppt/slides/slide1.xml"))
  inspect(undo_xml1.contains("r:id=\"rId2\""), content="true")
  let undo_rels1 = @utf8.decode(
    opc_undo.read_part("ppt/slides/_rels/slide1.xml.rels"),
  )
  inspect(undo_rels1.contains("Id=\"rId2\""), content="true")
}

///|
test "P0-05 SDK: pre-edited Slide A keeps BOTH edited shape text and dead-link removal on save_bytes" {
  let s1_inner = "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"2\" name=\"Jump\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"2000\" cy=\"500\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\" b=\"1\"><a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/></a:rPr><a:t>Before Edit</a:t></a:r></a:p></p:txBody></p:sp>"
  let raw = s8c_build_linked_slides_deck(s1_inner, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
  ])
  let session = @pptx.PptxSession::open_bytes(raw)
  let s1 = session.slide_ids()[0]
  let s2 = session.slide_ids()[1]
  // Edit Slide A BEFORE deleting Slide B.
  ignore(
    session.set_shape_text(
      s1,
      2U,
      ReadOnlyArray::from_array(["Edited Before Delete"]),
    ),
  )
  ignore(session.delete_slide(s2))
  let saved = session.save_bytes()
  let opc = @opc.OpcPackage::open_bytes(saved)
  let xml1 = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(xml1.contains("hlinkClick"), content="false")
  inspect(xml1.contains("rId2"), content="false")
  inspect(xml1.contains("Edited Before Delete"), content="true")
  let reopened = @pptx.PptxSession::open_bytes(saved)
  assert_eq(
    reopened.shape_text(reopened.slide_ids()[0], 2U),
    ReadOnlyArray::from_array(["Edited Before Delete"]),
  )
  // Undo delete_slide ONLY: Slide B + rId2 return AND Slide A's pre-delete text edit stays intact!
  inspect(session.undo(), content="true")
  let saved_undo = session.save_bytes()
  let opc_undo = @opc.OpcPackage::open_bytes(saved_undo)
  inspect(opc_undo.has_part("ppt/slides/slide2.xml"), content="true")
  let xml1_undo = @utf8.decode(opc_undo.read_part("ppt/slides/slide1.xml"))
  inspect(xml1_undo.contains("Edited Before Delete"), content="true")
  inspect(xml1_undo.contains("r:id=\"rId2\""), content="true")
}

///|
test "P0-05 SDK: unsupported inbound reference fails closed before commit with state unchanged" {
  // Non-hyperlink element referencing slide2.xml on Slide A.
  let bad_inner = sdk_sp(2U, "Box", "Keep") +
    "<p:custDataLst><p:custData r:id=\"rId2\"/></p:custDataLst>"
  let raw_bad_el = s8c_build_linked_slides_deck(bad_inner, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
  ])
  let sess1 = @pptx.PptxSession::open_bytes(raw_bad_el)
  let v0 = sess1.version_id()
  let s2 = sess1.slide_ids()[1]
  let err1 = try {
    ignore(sess1.delete_slide(s2))
    None
  } catch {
    e => Some(e)
  }
  match err1 {
    Some(@base.UnsupportedConstruct(reason~)) =>
      inspect(
        reason.contains("slide_has_unsupported_inbound_reference"),
        content="true",
      )
    _ => fail("expected UnsupportedConstruct")
  }
  inspect(sess1.slide_count(), content="2")
  inspect(sess1.version_id() == v0, content="true")
  inspect(sess1.is_dirty(), content="false")
  // Non-slide part (slideLayout1.xml) referencing slide2.xml.
  let layout_xml = s8c_hdr() +
    "<p:sldLayout xmlns:p=\"\{SDK_P_NS}\" xmlns:a=\"\{SDK_A_NS}\" xmlns:r=\"\{SDK_R_NS}\"><p:cSld><p:spTree/></p:cSld></p:sldLayout>"
  let bad_layout_rels = s8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdBad\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"../slides/slide2.xml\"/>" +
    "</Relationships>"
  let raw_bad_part = s8c_build_linked_slides_deck(
    sdk_sp(2U, "Box", "Clean"),
    [],
    extra_parts=[
      ("ppt/slideLayouts/slideLayout1.xml", @utf8.encode(layout_xml)),
      (
        "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
        @utf8.encode(bad_layout_rels),
      ),
    ],
  )
  let sess2 = @pptx.PptxSession::open_bytes(raw_bad_part)
  let v2 = sess2.version_id()
  let err2 = try {
    ignore(sess2.delete_slide(sess2.slide_ids()[1]))
    None
  } catch {
    e => Some(e)
  }
  match err2 {
    Some(@base.UnsupportedConstruct(reason~)) =>
      inspect(
        reason.contains("slide_has_unsupported_inbound_reference"),
        content="true",
      )
    _ => fail("expected UnsupportedConstruct for layout ref")
  }
  inspect(sess2.slide_count(), content="2")
  inspect(sess2.version_id() == v2, content="true")
  inspect(sess2.is_dirty(), content="false")
}

///|
test "P1-02 SDK: multi-slide delete_slide does not rescan unrelated slides after initial index build" {
  let shared_png = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x77, 0x88])
  let slides : Array[(String, Array[(String, String, String, Bool)])] = []
  for i in 0..<30 {
    let n = i + 1
    slides.push(
      (
        sdk_slide(sdk_sp(2U, "T", "S\{n}") + sdk_pic(3U, "Logo", "rIdLogo")),
        [
          (
            "rIdLogo", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/logo.png", false,
          ),
        ],
      ),
    )
  }
  let raw = sdk_build_pptx(slides, extra_parts=[
    ("ppt/media/logo.png", shared_png),
  ])
  let session = @pptx.PptxSession::open_bytes(raw)
  inspect(session.open_metrics().decoded_slide_parts, content="0")
  ignore(session.delete_slide(session.slide_ids()[5]))
  inspect(session.open_metrics().decoded_slide_parts, content="0")
  let parsed_after_1 = session.parsed_xml_parts().length()
  ignore(session.delete_slide(session.slide_ids()[10]))
  ignore(session.delete_slide(session.slide_ids()[15]))
  inspect(session.open_metrics().decoded_slide_parts, content="0")
  inspect(session.parsed_xml_parts().length() == parsed_after_1, content="true")
  let saved = session.save_bytes()
  let reopened = @pptx.PptxSession::open_bytes(saved)
  inspect(reopened.slide_count(), content="27")
}
