///|
/// P58.8C codec/lifecycle tests for `wasmoffice/presentation/pptx`:
/// - Multi-master add/duplicate/reorder/delete with surgical `presentation.xml` & `.rels`
/// - Chart/workbook deep-clone isolation, `notesSlide` non-sharing, shared-media refcounting
/// - Shape bounds (`<p:sp>`, `<p:pic>`, `<p:graphicFrame>`, transformed `<p:grpSp>`)
/// - Picture crop/opacity (`<a:srcRect>`, `<a:alphaModFix>`) on self-closing `<a:blip/>`
/// - Table (`<a:tbl>`) parsing, cell text surgical edit, and formatting preservation

///|
test "P58.8C codec: multi-master add/duplicate/move/delete isolates charts, preserves shared media & chart styles" {
  let raw = t8c_build_multimaster_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  assert_eq(
    c.available_layouts(),
    ReadOnlyArray::from_array([
      "ppt/slideLayouts/slideLayout1.xml", "ppt/slideLayouts/slideLayout2.xml",
    ]),
  )
  let s1 = ed.state().slide_at(0).unwrap()
  let (s1_data, s1_layout) = c.load_slide(ed.state(), 0)
  let s1_master = c.master_part_for_layout(s1_layout.unwrap())
  assert_eq(s1_master, Some("ppt/slideMasters/slideMaster1.xml"))
  ed.hydrate_slide(
    s1.slide_id,
    s1_data,
    layout_part=s1_layout,
    master_part=s1_master,
  )
  // Add slide with Master 2 layout at index 1.
  let prep_add = c.prepare_add_slide(
    ed.state(),
    layout_part=Some("ppt/slideLayouts/slideLayout2.xml"),
    insert_at=Some(1),
  )
  let st_added = ed.add_slide(
    prep_add.insert_at,
    prep_add.new_slot,
    prep_add.part_overrides,
    prep_add.content_types,
  )
  assert_eq(
    prep_add.new_slot.master_part,
    Some("ppt/slideMasters/slideMaster2.xml"),
  )
  inspect(prep_add.new_slot.slide_id.value() >= 256UL, content="true")
  // Duplicate slide 1 (with pic + chart + notes + table).
  let prep_dup = c.prepare_duplicate_slide(st_added, s1.slide_id)
  let dup_id = prep_dup.new_slot.slide_id
  let st_duped = ed.duplicate_slide(
    s1.slide_id,
    prep_dup.insert_at,
    prep_dup.new_slot,
    prep_dup.part_overrides,
    prep_dup.content_types,
  )
  inspect(st_duped.slide_count(), content="4")
  let dup_data = st_duped.slide_by_id(dup_id).unwrap().loaded.unwrap()
  let dup_chart = dup_data.shape_by_id(4U).unwrap()
  let (dup_chart_part, dup_xlsx_part) = match dup_chart.kind {
    @model.Chart(chart_part~, embedded_xlsx_part~, ..) =>
      (chart_part, embedded_xlsx_part.unwrap())
    _ => fail("expected cloned chart")
  }
  inspect(dup_chart_part != "ppt/charts/chart1.xml", content="true")
  inspect(dup_xlsx_part != "ppt/embeddings/book1.xlsx", content="true")
  // Duplicate must NOT share notesSlide1.xml.
  let dup_has_notes = dup_data.rels
    .iter()
    .any(r => r.target_part.contains("notesSlide"))
  inspect(dup_has_notes, content="false")
  // Reorder duplicate to end.
  let st_moved = ed.move_slide(dup_id, 3)
  assert_eq(st_moved.slide_ids()[3], dup_id)
  // Delete original slide 1: chart1, book1, notesSlide1 deleted; shared image1, style1, colors1, dup chart/wb preserved!
  let prep_del = c.prepare_delete_slide(st_moved, s1.slide_id)
  let st_del = ed.delete_slide(
    s1.slide_id,
    prep_del.deleted_parts,
    prep_del.media_external_refs,
  )
  let (saved, _) = c.save(st_del)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide1.xml"), content="false")
  inspect(opc.has_part("ppt/notesSlides/notesSlide1.xml"), content="false")
  inspect(opc.has_part("ppt/charts/chart1.xml"), content="false")
  inspect(opc.has_part("ppt/embeddings/book1.xlsx"), content="false")
  inspect(opc.has_part("ppt/media/image1.png"), content="true")
  inspect(opc.has_part("ppt/charts/style1.xml"), content="true")
  inspect(opc.has_part("ppt/charts/colors1.xml"), content="true")
  inspect(opc.has_part(dup_chart_part), content="true")
  inspect(opc.has_part(dup_xlsx_part), content="true")
  // Reopen & verify order, identities, layout/master.
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed2.state().slide_count(), content="3")
  assert_eq(ed2.state().slide_ids()[2], dup_id)
  let (_, dup_layout2) = c2.load_slide(ed2.state(), 2)
  assert_eq(dup_layout2, Some("ppt/slideLayouts/slideLayout1.xml"))
}

///|
test "P58.8C codec: bounds (sp/pic/table/grpSp), picture crop/opacity, and table cell surgical round-trip" {
  let raw = t8c_build_multimaster_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let (s1_data, s1_layout) = c.load_slide(ed.state(), 0)
  ed.hydrate_slide(s1_id, s1_data, layout_part=s1_layout)
  // Verify parsed table model.
  let tbl = s1_data.shape_by_id(5U).unwrap().table.unwrap()
  inspect(tbl.row_count(), content="2")
  inspect(tbl.col_count(), content="2")
  assert_eq(
    tbl.cell(0, 0).unwrap().paragraphs,
    ReadOnlyArray::from_array(["H1"]),
  )
  assert_eq(
    tbl.cell(0, 0).unwrap().fill,
    Some(@model.Rgb(r=b'\xdd', g=b'\xee', b=b'\xff', a=b'\xff')),
  )
  // Edit bounds on sp (with rot preserved), grouped child, pic crop+opacity, and table cell text.
  ignore(ed.edit_shape_bounds(s1_id, 2U, 300000L, 400000L, 3500000L, 700000L))
  ignore(ed.edit_shape_bounds(s1_id, 11U, 500000L, 5200000L, 600000L, 300000L))
  ignore(
    ed.edit_picture_style(
      s1_id,
      3U,
      crop_l=Some(10000),
      crop_t=Some(5000),
      crop_r=Some(15000),
      opacity_pct=Some(60000),
    ),
  )
  let st = ed.edit_table_cell_text(
    s1_id,
    5U,
    1,
    0,
    ReadOnlyArray::from_array(["Updated R1C1"]),
  )
  let (saved, _) = c.save(st)
  // Inspect raw XML preserves rot on shape 2 and border/fill on untouched table cells.
  let opc = @opc.OpcPackage::open_bytes(saved)
  let slide_xml = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(slide_xml.contains("rot=\"5400000\""), content="true")
  inspect(slide_xml.contains("DDEEFF"), content="true")
  inspect(slide_xml.contains("<a:lnL w=\"12700\"/>"), content="true")
  inspect(slide_xml.contains("srcRect"), content="true")
  inspect(slide_xml.contains("alphaModFix amt=\"60000\""), content="true")
  // Reopen and verify all semantic values round-trip accurately.
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(saved)
  let (r_data, _) = c2.load_slide(ed2.state(), 0)
  assert_eq(
    r_data.shape_by_id(2U).unwrap().bounds_emu,
    @model.ShapeBoundsEmu::new(x=300000L, y=400000L, cx=3500000L, cy=700000L),
  )
  assert_eq(
    r_data.shape_by_id(11U).unwrap().bounds_emu,
    @model.ShapeBoundsEmu::new(x=500000L, y=5200000L, cx=600000L, cy=300000L),
  )
  assert_eq(
    r_data.shape_by_id(3U).unwrap().picture_style,
    Some({
      crop_l: 10000,
      crop_t: 5000,
      crop_r: 15000,
      crop_b: 0,
      opacity_pct: 60000,
    }),
  )
  let r_tbl = r_data.shape_by_id(5U).unwrap().table.unwrap()
  assert_eq(
    r_tbl.cell(0, 0).unwrap().paragraphs,
    ReadOnlyArray::from_array(["H1"]),
  )
  assert_eq(
    r_tbl.cell(0, 1).unwrap().paragraphs,
    ReadOnlyArray::from_array(["H2"]),
  )
  assert_eq(
    r_tbl.cell(1, 0).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Updated R1C1"]),
  )
  assert_eq(
    r_tbl.cell(1, 1).unwrap().paragraphs,
    ReadOnlyArray::from_array(["R1C2"]),
  )
  // Verify PictureStyle validation rejects out-of-range values and inverted crops.
  let bad_crop = try {
    ignore(@model.PictureStyle::new(crop_l=60000, crop_r=50000))
    None
  } catch {
    e => Some(e)
  }
  inspect(bad_crop is Some(@base.InvalidTarget(..)), content="true")
  let bad_alpha = try {
    ignore(@model.PictureStyle::new(opacity_pct=100001))
    None
  } catch {
    e => Some(e)
  }
  inspect(bad_alpha is Some(@base.InvalidTarget(..)), content="true")
  // Partial update & reset picture style back to defaults cleanly.
  ignore(ed.edit_picture_style(s1_id, 3U, opacity_pct=Some(100000)))
  let st_reset = ed.edit_picture_style(
    s1_id,
    3U,
    crop_l=Some(0),
    crop_t=Some(0),
    crop_r=Some(0),
    crop_b=Some(0),
  )
  let (saved_reset, _) = c.save(st_reset)
  let reset_xml = @utf8.decode(
    @opc.OpcPackage::open_bytes(saved_reset).read_part("ppt/slides/slide1.xml"),
  )
  inspect(reset_xml.contains("alphaModFix"), content="false")
  inspect(reset_xml.contains("srcRect"), content="false")
}

///|
test "P58.8C codec: deleting unloaded slide removes exclusive media and preserves shared media" {
  let raw = t8c_build_unloaded_exclusive_media_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  let slide2 = ed.state().slide_at(1).unwrap()
  inspect(slide2.loaded is None, content="true")
  let prep = c.prepare_delete_slide(ed.state(), slide2.slide_id)
  let st = ed.delete_slide(
    slide2.slide_id,
    prep.deleted_parts,
    prep.media_external_refs,
  )
  let (saved, _) = c.save(st)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide2.xml"), content="false")
  inspect(opc.has_part("ppt/media/image2.png"), content="false")
  inspect(opc.has_part("ppt/media/shared.png"), content="true")
}

///|
test "P58.8C codec: slide IDs and part paths stay monotonic across undo" {
  let raw = t8c_build_multimaster_pptx()
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let a = c.prepare_add_slide(ed.state())
  ignore(
    ed.add_slide(a.insert_at, a.new_slot, a.part_overrides, a.content_types),
  )
  inspect(ed.undo() is Some(_), content="true")
  let b = c.prepare_add_slide(ed.state())
  inspect(a.new_slot.slide_id != b.new_slot.slide_id, content="true")
  inspect(a.new_slot.part_path != b.new_slot.part_path, content="true")
  inspect(a.new_slot.rel_id != b.new_slot.rel_id, content="true")
}

///|
test "P0-05 codec: deleting linked slide strips hlinkClick/hlinkMouseOver, preserves formatting, and undo restores both" {
  let slide1_body = "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"2\" name=\"JumpBtn\"><a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/></p:cNvPr><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"100\" y=\"200\"/><a:ext cx=\"3000\" cy=\"1000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/>" +
    "<a:p><a:pPr algn=\"ctr\"/><a:r><a:rPr lang=\"en-US\" b=\"1\">" +
    "<a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/>" +
    "<a:hlinkMouseOver r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/>" +
    "</a:rPr><a:t>Jump to Slide B</a:t></a:r></a:p></p:txBody></p:sp>" +
    "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"3\" name=\"WebLink\"><a:hlinkClick r:id=\"rIdWeb\"/></p:cNvPr><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"100\" y=\"1500\"/><a:ext cx=\"3000\" cy=\"1000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>External Link</a:t></a:r></a:p></p:txBody></p:sp>"
  let raw = t8c_build_slide_link_pptx(slide1_body, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
    (
      "rIdWeb", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink",
      "https://example.com", true,
    ),
  ])
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let (s1_data, s1_layout) = c.load_slide(ed.state(), 0)
  ed.hydrate_slide(s1_id, s1_data, layout_part=s1_layout)
  let prep = c.prepare_delete_slide(ed.state(), s2_id)
  let st_del = ed.delete_slide(
    s2_id,
    prep.deleted_parts,
    prep.media_external_refs,
    part_overrides=prep.part_overrides,
    removed_slide_rels=prep.removed_slide_rels,
  )
  // Loaded Slide A rels must immediately reflect rId2 removal while preserving rIdWeb.
  let loaded_s1_rels = st_del.slide_by_id(s1_id).unwrap().loaded.unwrap().rels
  inspect(loaded_s1_rels.iter().any(r => r.id == "rId2"), content="false")
  inspect(loaded_s1_rels.iter().any(r => r.id == "rIdWeb"), content="true")
  // Save must succeed with ZERO dangling relationships.
  let (saved, _) = c.save(st_del)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/slides/slide2.xml"), content="false")
  let saved_s1_xml = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(saved_s1_xml.contains("rId2"), content="false")
  inspect(saved_s1_xml.contains("hlinksldjump"), content="false")
  inspect(saved_s1_xml.contains("Jump to Slide B"), content="true")
  inspect(saved_s1_xml.contains("algn=\"ctr\""), content="true")
  inspect(saved_s1_xml.contains("b=\"1\""), content="true")
  inspect(saved_s1_xml.contains("rIdWeb"), content="true")
  let saved_s1_rels = @utf8.decode(
    opc.read_part("ppt/slides/_rels/slide1.xml.rels"),
  )
  inspect(saved_s1_rels.contains("Id=\"rId2\""), content="false")
  inspect(saved_s1_rels.contains("Id=\"rIdWeb\""), content="true")
  // Reopen saved bytes succeeds cleanly.
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed2.state().slide_count(), content="1")
  let (re_s1, _) = c2.load_slide(ed2.state(), 0)
  assert_eq(
    re_s1.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Jump to Slide B"]),
  )
  // Undo atomically restores BOTH Slide B AND Slide A's rId2 jump link!
  let st_undo = ed.undo().unwrap()
  inspect(st_undo.slide_count(), content="2")
  let (saved_undo, _) = c.save(st_undo)
  let opc_undo = @opc.OpcPackage::open_bytes(saved_undo)
  inspect(opc_undo.has_part("ppt/slides/slide2.xml"), content="true")
  let undo_s1_xml = @utf8.decode(opc_undo.read_part("ppt/slides/slide1.xml"))
  inspect(undo_s1_xml.contains("r:id=\"rId2\""), content="true")
  let undo_s1_rels = @utf8.decode(
    opc_undo.read_part("ppt/slides/_rels/slide1.xml.rels"),
  )
  inspect(undo_s1_rels.contains("Id=\"rId2\""), content="true")
}

///|
test "P0-05 codec: pre-edited Slide A keeps BOTH edited text and dead-link removal on delete_slide(slideB)" {
  let slide1_body = "<p:sp>" +
    "<p:nvSpPr><p:cNvPr id=\"2\" name=\"JumpBtn\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr>" +
    "<p:spPr><a:xfrm><a:off x=\"100\" y=\"200\"/><a:ext cx=\"3000\" cy=\"1000\"/></a:xfrm></p:spPr>" +
    "<p:txBody><a:bodyPr/><a:lstStyle/>" +
    "<a:p><a:pPr algn=\"ctr\"/><a:r><a:rPr lang=\"en-US\" b=\"1\">" +
    "<a:hlinkClick r:id=\"rId2\" action=\"ppaction://hlinksldjump\"/>" +
    "</a:rPr><a:t>Original Link</a:t></a:r></a:p></p:txBody></p:sp>"
  let raw = t8c_build_slide_link_pptx(slide1_body, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
  ])
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let (s1_data, s1_layout) = c.load_slide(ed.state(), 0)
  ed.hydrate_slide(s1_id, s1_data, layout_part=s1_layout)
  // Edit Slide A text BEFORE deleting Slide B.
  let st_edited = ed.set_shape_text(
    s1_id,
    2U,
    ReadOnlyArray::from_array(["Edited Title", "Second Line"]),
  )
  let prep = c.prepare_delete_slide(st_edited, s2_id)
  let st_del = ed.delete_slide(
    s2_id,
    prep.deleted_parts,
    prep.media_external_refs,
    part_overrides=prep.part_overrides,
    removed_slide_rels=prep.removed_slide_rels,
  )
  let (saved, _) = c.save(st_del)
  let opc = @opc.OpcPackage::open_bytes(saved)
  let xml = @utf8.decode(opc.read_part("ppt/slides/slide1.xml"))
  inspect(xml.contains("hlinkClick"), content="false")
  inspect(xml.contains("rId2"), content="false")
  inspect(xml.contains("Edited Title"), content="true")
  inspect(xml.contains("Second Line"), content="true")
  inspect(xml.contains("b=\"1\""), content="true")
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(saved)
  let (re_s1, _) = c2.load_slide(ed2.state(), 0)
  assert_eq(
    re_s1.shape_by_id(2U).unwrap().paragraphs,
    ReadOnlyArray::from_array(["Edited Title", "Second Line"]),
  )
}

///|
test "P0-05 codec: unsupported inbound reference (non-hyperlink element or non-slide part) fails closed" {
  // Case 1: non-hyperlink XML element (<p:custData r:id="rId2"/>) on Slide A referencing Slide B.
  let bad_slide_body = make_sp_xml(2U, "Box", "Hello") +
    "<p:custDataLst><p:custData r:id=\"rId2\"/></p:custDataLst>"
  let raw_el = t8c_build_slide_link_pptx(bad_slide_body, [
    (
      "rId2", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide",
      "slide2.xml", false,
    ),
  ])
  let (c1, ed1) = @pptx.PptxContainer::open_bytes(raw_el)
  let s2_id1 = ed1.state().slide_at(1).unwrap().slide_id
  let err1 = try {
    ignore(c1.prepare_delete_slide(ed1.state(), s2_id1))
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
    _ => fail("expected UnsupportedConstruct for non-hyperlink slide ref")
  }
  // Case 2: non-slide part (slideMaster1.xml) referencing Slide B.
  let master_rels = t8c_hdr() +
    "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
    "<Relationship Id=\"rIdBad\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"../slides/slide2.xml\"/>" +
    "</Relationships>"
  let raw_non_slide = t8c_build_slide_link_pptx(
    make_sp_xml(2U, "Box", "Clean"),
    [],
    extra_parts=[
      (
        "ppt/slideMasters/_rels/slideMaster1.xml.rels",
        @utf8.encode(master_rels),
      ),
    ],
  )
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(raw_non_slide)
  let s2_id2 = ed2.state().slide_at(1).unwrap().slide_id
  let err2 = try {
    ignore(c2.prepare_delete_slide(ed2.state(), s2_id2))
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
    _ => fail("expected UnsupportedConstruct for non-slide inbound ref")
  }
}

///|
test "P1-02 codec: bidirectional inbound index builds once and repeated delete_slide stays O(delta)" {
  let shared_png = Bytes::from_array([0x89, 0x50, 0x4e, 0x47, 0x55, 0x66])
  let slides : Array[(String, Array[(String, String, String, Bool)])] = []
  for i in 0..<40 {
    let n = i + 1
    slides.push(
      (
        wrap_slide_xml(
          make_sp_xml(2U, "Title", "Slide \{n}") +
          make_pic_xml(3U, "Logo", "rIdLogo"),
        ),
        [
          (
            "rIdLogo", "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
            "../media/logo.png", false,
          ),
        ],
      ),
    )
  }
  let raw = build_test_pptx_bytes(slides, extra_parts=[
    ("ppt/media/logo.png", shared_png),
  ])
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  inspect(c.rel_index_builds(), content="0")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  // Delete slide 10 -> builds index ONCE, touches O(1) owners (deleted slide + pres + 1 shared media ref).
  let id10 = ed.state().slide_at(9).unwrap().slide_id
  ignore(t8c_delete_slide_checked(c, ed, id10))
  inspect(c.rel_index_builds(), content="1")
  inspect(c.pres_ref_index_builds(), content="1")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  inspect(c.last_delete_inspected_owners() <= 4, content="true")
  let parsed_after_first = c.opc().parsed_parts().length()
  // Delete slides 20 and 30 -> ZERO index rebuilds, ZERO new OPC .rels parses, ZERO slide XML decodes, O(1) owners!
  let id20 = ed.state().slide_at(18).unwrap().slide_id
  ignore(t8c_delete_slide_checked(c, ed, id20))
  let id30 = ed.state().slide_at(27).unwrap().slide_id
  let st3 = t8c_delete_slide_checked(c, ed, id30)
  inspect(c.rel_index_builds(), content="1")
  inspect(c.pres_ref_index_builds(), content="1")
  inspect(c.opc().parsed_parts().length() == parsed_after_first, content="true")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  inspect(c.last_delete_inspected_owners() <= 4, content="true")
  let (saved, _) = c.save(st3)
  let opc = @opc.OpcPackage::open_bytes(saved)
  inspect(opc.has_part("ppt/media/logo.png"), content="true")
  let (_, ed_re) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed_re.state().slide_count(), content="37")
}

///|
test "P0-10 codec: custShowLst and p14:sectionLst prune deleted slide, keep empty sldLst valid, and undo restores both" {
  let tail = "<p:custShowLst>" +
    "<p:custShow name=\"Review\" id=\"1\"><p:sldLst><p:sld r:id=\"rId7\"/><p:sld r:id=\"rId8\"/></p:sldLst></p:custShow>" +
    "<p:custShow name=\"OnlyTwo\" id=\"2\"><p:sldLst><p:sld r:id=\"rId8\"/></p:sldLst></p:custShow>" +
    "</p:custShowLst>" +
    "<p:extLst><p:ext uri=\"{521415D9-36F7-43E2-AB2F-B90AF26B5E84}\">" +
    "<p14:sectionLst xmlns:p14=\"http://schemas.microsoft.com/office/powerpoint/2010/main\">" +
    "<p14:section name=\"Main\" id=\"{1}\"><p14:sldIdLst>" +
    "<p14:sldId id=\"256\"/><p14:sldId id=\"257\"/><p14:sldId id=\"258\"/>" +
    "</p14:sldIdLst></p14:section></p14:sectionLst></p:ext></p:extLst>"
  let raw = t8c_build_custshow_pptx(tail)
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let prep = c.prepare_delete_slide(ed.state(), s2_id)
  let st_del = ed.delete_slide(
    s2_id,
    prep.deleted_parts,
    prep.media_external_refs,
    part_overrides=prep.part_overrides,
    removed_slide_rels=prep.removed_slide_rels,
  )
  let (saved, _) = c.save(st_del)
  let opc = @opc.OpcPackage::open_bytes(saved)
  let pres_xml = @utf8.decode(opc.read_part("ppt/presentation.xml"))
  let pres_rels = @utf8.decode(opc.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_xml.contains("rId8"), content="false")
  inspect(pres_rels.contains("rId8"), content="false")
  inspect(pres_xml.contains("<p:sld r:id=\"rId7\"/>"), content="true")
  inspect(
    pres_xml.contains(
      "<p:custShow name=\"OnlyTwo\" id=\"2\"><p:sldLst></p:sldLst></p:custShow>",
    ),
    content="true",
  )
  inspect(pres_xml.contains("<p14:sldId id=\"257\"/>"), content="false")
  inspect(pres_xml.contains("<p14:sldId id=\"256\"/>"), content="true")
  inspect(pres_xml.contains("<p14:sldId id=\"258\"/>"), content="true")
  // Reopen saved deck succeeds cleanly.
  let (_, ed2) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed2.state().slide_count(), content="2")
  // Undo restores rId8 in both custShow entries and 257 in p14:sectionLst!
  let st_undo = ed.undo().unwrap()
  let (saved_undo, _) = c.save(st_undo)
  let opc_u = @opc.OpcPackage::open_bytes(saved_undo)
  let pres_u = @utf8.decode(opc_u.read_part("ppt/presentation.xml"))
  let rels_u = @utf8.decode(opc_u.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_u.contains("<p:sld r:id=\"rId8\"/>"), content="true")
  inspect(rels_u.contains("Id=\"rId8\""), content="true")
  inspect(pres_u.contains("<p14:sldId id=\"257\"/>"), content="true")
  let (_, ed3) = @pptx.PptxContainer::open_bytes(saved_undo)
  inspect(ed3.state().slide_count(), content="3")
}

///|
test "P0-10 codec: unknown presentation.xml r:id ref rejects pre-commit and save fails closed on dangling r:id" {
  // 1. Unknown <p:extLst> element referencing deleted slide rId8 rejects pre-commit.
  let bad_ext = "<p:extLst><p:ext uri=\"{DEADBEEF}\">" +
    "<custom:slideRef xmlns:custom=\"http://example.com/custom\" r:id=\"rId8\"/>" +
    "</p:ext></p:extLst>"
  let raw_bad = t8c_build_custshow_pptx(bad_ext)
  let (c1, ed1) = @pptx.PptxContainer::open_bytes(raw_bad)
  let s2_id = ed1.state().slide_at(1).unwrap().slide_id
  let err1 = try {
    ignore(c1.prepare_delete_slide(ed1.state(), s2_id))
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
    _ => fail("expected UnsupportedConstruct for unknown presentation.xml r:id")
  }
  inspect(ed1.state().slide_count(), content="3")
  // 2. Save-time integrity verification fails closed if a modified XML references a missing r:id.
  let raw_ok = t8c_build_custshow_pptx("")
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(raw_ok)
  let broken_slide = wrap_slide_xml(make_pic_xml(9U, "Broken", "rIdMissing"))
  let broken_state = ed2
    .state()
    .with_part_override("ppt/slides/slide1.xml", @utf8.encode(broken_slide))
  let err2 = try {
    ignore(c2.save(broken_state))
    None
  } catch {
    e => Some(e)
  }
  match err2 {
    Some(@base.InvalidTarget(reason~)) =>
      inspect(reason.contains("dangling_relationship_id"), content="true")
    _ => fail("expected save-time InvalidTarget for dangling r:id")
  }
}

///|
test "P0-12 codec: alias rId70 in custShowLst survives moveSlide, deleteSlide(slide2), and undo restores both" {
  let alias_rels = "<Relationship Id=\"rId70\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"./slides/slide1.xml\"/>" +
    "<Relationship Id=\"rIdExt\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"https://example.com/ext-slide.xml\" TargetMode=\"External\"/>"
  let tail = "<p:custShowLst>" +
    "<p:custShow name=\"AliasShow\" id=\"1\"><p:sldLst><p:sld r:id=\"rId70\"/><p:sld r:id=\"rId8\"/></p:sldLst></p:custShow>" +
    "</p:custShowLst>"
  let raw = t8c_build_custshow_pptx(tail, extra_pres_rels=alias_rels)
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  let s3_id = ed.state().slide_at(2).unwrap().slide_id
  // 1. Pure moveSlide(slide2, 0): rId70, rId8, and external rIdExt are ALL preserved!
  let st_moved = ed.move_slide(s2_id, 0)
  let (saved_move, _) = c.save(st_moved)
  let opc_m = @opc.OpcPackage::open_bytes(saved_move)
  let pres_m = @utf8.decode(opc_m.read_part("ppt/presentation.xml"))
  let rels_m = @utf8.decode(opc_m.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_m.contains("<p:sld r:id=\"rId70\"/>"), content="true")
  inspect(pres_m.contains("<p:sld r:id=\"rId8\"/>"), content="true")
  inspect(rels_m.contains("Id=\"rId70\""), content="true")
  inspect(rels_m.contains("Id=\"rId8\""), content="true")
  inspect(rels_m.contains("Id=\"rIdExt\""), content="true")
  let (_, ed_m) = @pptx.PptxContainer::open_bytes(saved_move)
  assert_eq(
    ed_m.state().slide_ids(),
    ReadOnlyArray::from_array([s2_id, s1_id, s3_id]),
  )
  // 2. deleteSlide(slide2): rId70 and rIdExt preserved; rId8 pruned from XML & .rels!
  let prep_del = c.prepare_delete_slide(ed.state(), s2_id)
  let st_del = ed.delete_slide(
    s2_id,
    prep_del.deleted_parts,
    prep_del.media_external_refs,
    part_overrides=prep_del.part_overrides,
    removed_slide_rels=prep_del.removed_slide_rels,
  )
  let (saved_del, _) = c.save(st_del)
  let opc_d = @opc.OpcPackage::open_bytes(saved_del)
  let pres_d = @utf8.decode(opc_d.read_part("ppt/presentation.xml"))
  let rels_d = @utf8.decode(opc_d.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_d.contains("<p:sld r:id=\"rId70\"/>"), content="true")
  inspect(rels_d.contains("Id=\"rId70\""), content="true")
  inspect(rels_d.contains("Id=\"rIdExt\""), content="true")
  inspect(pres_d.contains("rId8"), content="false")
  inspect(rels_d.contains("Id=\"rId8\""), content="false")
  let (_, ed_d) = @pptx.PptxContainer::open_bytes(saved_del)
  assert_eq(ed_d.state().slide_ids(), ReadOnlyArray::from_array([s1_id, s3_id]))
  // 3. undo() while presentation is STILL dirty (moveSlide active) restores rId70 AND rId8 via surgical serializer!
  let st_undo = ed.undo().unwrap()
  inspect(st_undo.is_presentation_dirty(), content="true")
  let (saved_u, _) = c.save(st_undo)
  let opc_u = @opc.OpcPackage::open_bytes(saved_u)
  let pres_u = @utf8.decode(opc_u.read_part("ppt/presentation.xml"))
  let rels_u = @utf8.decode(opc_u.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_u.contains("<p:sld r:id=\"rId70\"/>"), content="true")
  inspect(pres_u.contains("<p:sld r:id=\"rId8\"/>"), content="true")
  inspect(rels_u.contains("Id=\"rId70\""), content="true")
  inspect(rels_u.contains("Id=\"rId8\""), content="true")
  let (_, ed_u) = @pptx.PptxContainer::open_bytes(saved_u)
  assert_eq(
    ed_u.state().slide_ids(),
    ReadOnlyArray::from_array([s2_id, s1_id, s3_id]),
  )
}

///|
test "P0-12 codec: dual aliases rId8+rId80 to deleted slide2 prune cleanly and undo restores both" {
  let alias_rels = "<Relationship Id=\"rId70\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"/ppt/slides/slide1.xml\"/>" +
    "<Relationship Id=\"rId80\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>"
  let tail = "<p:custShowLst>" +
    "<p:custShow name=\"DualAlias\" id=\"1\"><p:sldLst><p:sld r:id=\"rId70\"/><p:sld r:id=\"rId8\"/><p:sld r:id=\"rId80\"/></p:sldLst></p:custShow>" +
    "</p:custShowLst>"
  let raw = t8c_build_custshow_pptx(tail, extra_pres_rels=alias_rels)
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  let s2_id = ed.state().slide_at(1).unwrap().slide_id
  // moveSlide preserves all aliases.
  let (saved_move, _) = c.save(ed.move_slide(s2_id, 0))
  let opc_m = @opc.OpcPackage::open_bytes(saved_move)
  let pres_m = @utf8.decode(opc_m.read_part("ppt/presentation.xml"))
  let rels_m = @utf8.decode(opc_m.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_m.contains("<p:sld r:id=\"rId70\"/>"), content="true")
  inspect(pres_m.contains("<p:sld r:id=\"rId8\"/>"), content="true")
  inspect(pres_m.contains("<p:sld r:id=\"rId80\"/>"), content="true")
  inspect(rels_m.contains("Id=\"rId70\""), content="true")
  inspect(rels_m.contains("Id=\"rId8\""), content="true")
  inspect(rels_m.contains("Id=\"rId80\""), content="true")
  // deleteSlide(slide2) prunes BOTH rId8 and rId80 cleanly, preserving rId70.
  let prep = c.prepare_delete_slide(ed.state(), s2_id)
  let st_del = ed.delete_slide(
    s2_id,
    prep.deleted_parts,
    prep.media_external_refs,
    part_overrides=prep.part_overrides,
    removed_slide_rels=prep.removed_slide_rels,
  )
  let (saved_del, _) = c.save(st_del)
  let opc_d = @opc.OpcPackage::open_bytes(saved_del)
  let pres_d = @utf8.decode(opc_d.read_part("ppt/presentation.xml"))
  let rels_d = @utf8.decode(opc_d.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_d.contains("<p:sld r:id=\"rId70\"/>"), content="true")
  inspect(rels_d.contains("Id=\"rId70\""), content="true")
  inspect(pres_d.contains("rId8"), content="false")
  inspect(pres_d.contains("rId80"), content="false")
  inspect(rels_d.contains("Id=\"rId8\""), content="false")
  inspect(rels_d.contains("Id=\"rId80\""), content="false")
  let (_, ed_d) = @pptx.PptxContainer::open_bytes(saved_del)
  inspect(ed_d.state().slide_count(), content="2")
  // undo() restores BOTH rId8 and rId80 in presentation.xml AND presentation.xml.rels!
  let (saved_u, _) = c.save(ed.undo().unwrap())
  let opc_u = @opc.OpcPackage::open_bytes(saved_u)
  let pres_u = @utf8.decode(opc_u.read_part("ppt/presentation.xml"))
  let rels_u = @utf8.decode(opc_u.read_part("ppt/_rels/presentation.xml.rels"))
  inspect(pres_u.contains("<p:sld r:id=\"rId70\"/>"), content="true")
  inspect(pres_u.contains("<p:sld r:id=\"rId8\"/>"), content="true")
  inspect(pres_u.contains("<p:sld r:id=\"rId80\"/>"), content="true")
  inspect(rels_u.contains("Id=\"rId8\""), content="true")
  inspect(rels_u.contains("Id=\"rId80\""), content="true")
  let (_, ed_u) = @pptx.PptxContainer::open_bytes(saved_u)
  inspect(ed_u.state().slide_count(), content="3")
}

///|
test "P0-12 codec: unsupported alias ref to deleted slide or unresolvable r:id in presentation.xml rejects pre-commit" {
  // 1. Alias rId80 -> slides/slide2.xml in <p:extLst> rejects deleteSlide(slide2) pre-commit.
  let raw_alias_ext = t8c_build_custshow_pptx(
    "<p:extLst><p:ext uri=\"{DEADBEEF}\"><custom:slideRef xmlns:custom=\"http://example.com/custom\" r:id=\"rId80\"/></p:ext></p:extLst>",
    extra_pres_rels="<Relationship Id=\"rId80\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide2.xml\"/>",
  )
  let (c1, ed1) = @pptx.PptxContainer::open_bytes(raw_alias_ext)
  let s2_id1 = ed1.state().slide_at(1).unwrap().slide_id
  let err1 = try {
    ignore(c1.prepare_delete_slide(ed1.state(), s2_id1))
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
    _ => fail("expected UnsupportedConstruct for alias rId80 in extLst")
  }
  // 2. Alias rId70 -> slides/slide1.xml in <p:extLst>: deleting slide2 succeeds & keeps rId70; deleting slide1 rejects pre-commit!
  let raw_live_ext = t8c_build_custshow_pptx(
    "<p:extLst><p:ext uri=\"{CAFEBABE}\"><custom:slideRef xmlns:custom=\"http://example.com/custom\" r:id=\"rId70\"/></p:ext></p:extLst>",
    extra_pres_rels="<Relationship Id=\"rId70\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide1.xml\"/>",
  )
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(raw_live_ext)
  let s1_id2 = ed2.state().slide_at(0).unwrap().slide_id
  let s2_id2 = ed2.state().slide_at(1).unwrap().slide_id
  let prep2 = c2.prepare_delete_slide(ed2.state(), s2_id2)
  let st2 = ed2.delete_slide(
    s2_id2,
    prep2.deleted_parts,
    prep2.media_external_refs,
    part_overrides=prep2.part_overrides,
    removed_slide_rels=prep2.removed_slide_rels,
  )
  let (saved2, _) = c2.save(st2)
  let rels2 = @utf8.decode(
    @opc.OpcPackage::open_bytes(saved2).read_part(
      "ppt/_rels/presentation.xml.rels",
    ),
  )
  inspect(rels2.contains("Id=\"rId70\""), content="true")
  let err2 = try {
    ignore(c2.prepare_delete_slide(ed2.state(), s1_id2))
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
    _ => fail("expected UnsupportedConstruct when deleting slide1 with rId70")
  }
  // 3. Unresolvable r:id in presentation.xml <p:extLst> rejects deleteSlide pre-commit.
  let raw_missing = t8c_build_custshow_pptx(
    "<p:extLst><p:ext uri=\"{BADC0DE}\"><custom:slideRef xmlns:custom=\"http://example.com/custom\" r:id=\"rIdMissing\"/></p:ext></p:extLst>",
  )
  let (c3, ed3) = @pptx.PptxContainer::open_bytes(raw_missing)
  let s2_id3 = ed3.state().slide_at(1).unwrap().slide_id
  let err3 = try {
    ignore(c3.prepare_delete_slide(ed3.state(), s2_id3))
    None
  } catch {
    e => Some(e)
  }
  match err3 {
    Some(@base.UnsupportedConstruct(reason~)) =>
      inspect(
        reason.contains("slide_has_unsupported_inbound_reference"),
        content="true",
      )
    _ =>
      fail("expected UnsupportedConstruct for unresolvable presentation r:id")
  }
}

///|
test "P0-12 codec: custShowLst rejects unresolvable or non-slide r:id and addSlide->deleteSlide checks presentation.xml" {
  // 1. Unresolvable r:id inside <p:custShowLst> rejects deleteSlide pre-commit.
  let raw_cust_missing = t8c_build_custshow_pptx(
    "<p:custShowLst><p:custShow name=\"BadMissing\" id=\"1\"><p:sldLst><p:sld r:id=\"rIdMissing\"/></p:sldLst></p:custShow></p:custShowLst>",
  )
  let (c1, ed1) = @pptx.PptxContainer::open_bytes(raw_cust_missing)
  let s2_id1 = ed1.state().slide_at(1).unwrap().slide_id
  let err1 = try {
    ignore(c1.prepare_delete_slide(ed1.state(), s2_id1))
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
    _ => fail("expected UnsupportedConstruct for missing r:id in custShowLst")
  }
  // 2. Non-slide relationship (slideMaster rIdMaster1) inside <p:custShowLst> rejects deleteSlide pre-commit.
  let raw_cust_master = t8c_build_custshow_pptx(
    "<p:custShowLst><p:custShow name=\"BadMaster\" id=\"1\"><p:sldLst><p:sld r:id=\"rIdMaster1\"/></p:sldLst></p:custShow></p:custShowLst>",
    extra_pres_rels="<Relationship Id=\"rIdMaster1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster\" Target=\"slideMasters/slideMaster1.xml\"/>",
  )
  let (c2, ed2) = @pptx.PptxContainer::open_bytes(raw_cust_master)
  let s2_id2 = ed2.state().slide_at(1).unwrap().slide_id
  let err2 = try {
    ignore(c2.prepare_delete_slide(ed2.state(), s2_id2))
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
    _ =>
      fail(
        "expected UnsupportedConstruct for non-slide rIdMaster1 in custShowLst",
      )
  }
  // 3. In-session addSlide() -> deleteSlide(added) still checks presentation.xml and rejects unresolvable <p:extLst> r:id pre-commit.
  let raw_ext_missing = t8c_build_custshow_pptx(
    "<p:extLst><p:ext uri=\"{BADC0DE}\"><custom:slideRef xmlns:custom=\"http://example.com/custom\" r:id=\"rIdMissing\"/></p:ext></p:extLst>",
  )
  let (c3, ed3) = @pptx.PptxContainer::open_bytes(raw_ext_missing)
  let prep_add = c3.prepare_add_slide(ed3.state())
  let added_id = prep_add.new_slot.slide_id
  let st_added = ed3.add_slide(
    prep_add.insert_at,
    prep_add.new_slot,
    prep_add.part_overrides,
    prep_add.content_types,
  )
  let err3 = try {
    ignore(c3.prepare_delete_slide(st_added, added_id))
    None
  } catch {
    e => Some(e)
  }
  match err3 {
    Some(@base.UnsupportedConstruct(reason~)) =>
      inspect(
        reason.contains("slide_has_unsupported_inbound_reference"),
        content="true",
      )
    _ =>
      fail(
        "expected UnsupportedConstruct when deleting in-session added slide with dangling extLst r:id",
      )
  }
  inspect(ed3.state().slide_count(), content="4")
  // 4. Sequential in-session deletes with custShowLst referencing both deleted slides succeed and save cleanly.
  let raw_seq = t8c_build_custshow_pptx(
    "<p:custShowLst><p:custShow name=\"Seq\" id=\"1\"><p:sldLst><p:sld r:id=\"rId7\"/><p:sld r:id=\"rId8\"/><p:sld r:id=\"rId9\"/></p:sldLst></p:custShow></p:custShowLst>",
  )
  let (c4, ed4) = @pptx.PptxContainer::open_bytes(raw_seq)
  let s2_id4 = ed4.state().slide_at(1).unwrap().slide_id
  let s3_id4 = ed4.state().slide_at(2).unwrap().slide_id
  ignore(t8c_delete_slide_checked(c4, ed4, s2_id4))
  let st4b = t8c_delete_slide_checked(c4, ed4, s3_id4)
  let (saved4, _) = c4.save(st4b)
  let (_, ed4_re) = @pptx.PptxContainer::open_bytes(saved4)
  inspect(ed4_re.state().slide_count(), content="1")
}

///|
test "P0-12 codec: opening deck with duplicate sldIdLst target slide part fails closed with CorruptFormat" {
  let raw = t8c_build_dup_sldid_pptx()
  let err = try {
    ignore(@pptx.PptxContainer::open_bytes(raw))
    None
  } catch {
    e => Some(e)
  }
  match err {
    Some(@base.CorruptFormat(part~, reason~)) => {
      inspect(part, content="ppt/presentation.xml")
      inspect(
        reason.contains(
          "duplicate slide target part in presentation.xml sldIdLst",
        ),
        content="true",
      )
    }
    _ => fail("expected CorruptFormat for duplicate sldIdLst target slide part")
  }
}

///|
test "P1-06 codec: lazy PresRefIndex builds once and repeated prepare_delete_slide stays O(delta)" {
  let raw = t8c_build_many_slides_with_ext_pptx(60)
  let (c, ed) = @pptx.PptxContainer::open_bytes(raw)
  inspect(c.pres_ref_index_builds(), content="0")
  inspect(c.rel_index_builds(), content="0")
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  // Delete -> undo -> re-delete + sequential deletes build PresRefIndex & RelIndex ONCE in O(1).
  let last_id = ed.state().slide_at(59).unwrap().slide_id
  ignore(t8c_delete_slide_checked(c, ed, last_id))
  inspect(c.pres_ref_index_builds(), content="1")
  inspect(c.rel_index_builds(), content="1")
  inspect(ed.undo() is Some(_), content="true")
  for step in 0..<5 {
    let idx = ed.state().slide_count() - 1 - step
    let sid = ed.state().slide_at(idx).unwrap().slide_id
    ignore(t8c_delete_slide_checked(c, ed, sid))
    inspect(c.pres_ref_index_builds(), content="1")
    inspect(c.rel_index_builds(), content="1")
    inspect(c.last_delete_inspected_owners() <= 3, content="true")
  }
  inspect(c.open_metrics().decoded_slide_parts, content="0")
  // Deleting slide 1 (pinned by <p:extLst> rIdAlias1) still rejects pre-commit in O(1).
  let s1_id = ed.state().slide_at(0).unwrap().slide_id
  let err = try {
    ignore(c.prepare_delete_slide(ed.state(), s1_id))
    None
  } catch {
    e => Some(e)
  }
  match err {
    Some(@base.UnsupportedConstruct(reason~)) =>
      inspect(
        reason.contains("slide_has_unsupported_inbound_reference"),
        content="true",
      )
    _ => fail("expected UnsupportedConstruct for extLst-pinned slide1")
  }
  inspect(c.pres_ref_index_builds(), content="1")
  let (saved, _) = c.save(ed.state())
  let (_, ed_re) = @pptx.PptxContainer::open_bytes(saved)
  inspect(ed_re.state().slide_count(), content="55")
  // Orphan SLIDE_REL in custShowLst or extLst still rejects pre-commit.
  for
    tail in [
      "<p:custShowLst><p:custShow name=\"Orphan\" id=\"1\"><p:sldLst><p:sld r:id=\"rIdOrphan\"/></p:sldLst></p:custShow></p:custShowLst>",
      "<p:extLst><p:ext uri=\"{BADC0DE}\"><custom:pin xmlns:custom=\"http://example.com/custom\" r:id=\"rIdOrphan\"/></p:ext></p:extLst>",
    ] {
    let raw_or = t8c_build_custshow_pptx(
      tail,
      extra_pres_rels="<Relationship Id=\"rIdOrphan\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide\" Target=\"slides/slide999.xml\"/>",
    )
    let (c_or, ed_or) = @pptx.PptxContainer::open_bytes(raw_or)
    let err_or = try {
      ignore(
        c_or.prepare_delete_slide(
          ed_or.state(),
          ed_or.state().slide_at(1).unwrap().slide_id,
        ),
      )
      None
    } catch {
      e => Some(e)
    }
    inspect(err_or is Some(@base.UnsupportedConstruct(..)), content="true")
  }
}

///|
test "P0-14 codec: delete unloaded slide -> undo -> hydrate across all 6 pre-read combos, strict rejection, and cold link undo" {
  for del_idx in [0, 1] {
    for pre in ["none", "other", "target"] {
      t8c_verify_delete_undo_hydrate_combo(del_idx, pre)
    }
  }
  t8c_verify_hydrate_rejects_deleted_or_missing()
  t8c_verify_cold_link_delete_hydrate_undo()
}
