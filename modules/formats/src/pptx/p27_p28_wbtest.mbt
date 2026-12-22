///|
fn p27_p28_make_deck() -> (Session, Bytes) raise {
  let budget = @archive.Budget::default()
  let blank = Session::create(budget)
  defer blank.close()
  let opc = @opc.Package::open(blank.save(0), budget)
  defer opc.close()
  let slide1 = "ppt/slides/slide1.xml"
  let slide2 = "ppt/slides/slide2.xml"
  let slide3 = "ppt/slides/slide3.xml"
  let master1 = "ppt/slideMasters/slideMaster1.xml"
  let pres = "ppt/presentation.xml"
  let pres_rels = "ppt/_rels/presentation.xml.rels"
  let types_part = "[Content_Types].xml"
  let slide1_rels = "ppt/slides/_rels/slide1.xml.rels"
  let group_and_shapes =
    #|<p:sp><p:nvSpPr><p:cNvPr id="2" name="Intro"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="127000" y="127000"/><a:ext cx="2540000" cy="635000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="DDEEFF"/></a:solidFill></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US" sz="1800"/><a:t>Hello foo</a:t></a:r></a:p></p:txBody></p:sp>
    #|<p:grpSp><p:nvGrpSpPr><p:cNvPr id="3" name="GroupBox"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x="127000" y="889000"/><a:ext cx="3810000" cy="1270000"/><a:chOff x="0" y="0"/><a:chExt cx="3810000" cy="1270000"/></a:xfrm></p:grpSpPr>
    #|<p:sp><p:nvSpPr><p:cNvPr id="4" name="ChildA"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1905000" cy="635000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US" sz="1400"/><a:t>Group child alpha</a:t></a:r></a:p></p:txBody></p:sp>
    #|<p:sp><p:nvSpPr><p:cNvPr id="5" name="ChildB"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="1905000" y="0"/><a:ext cx="1905000" cy="635000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US" sz="1400"/><a:t>beta</a:t></a:r></a:p></p:txBody></p:sp>
    #|</p:grpSp>
    #|<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="6" name="UnknownObj"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="127000" y="2540000"/><a:ext cx="1270000" cy="635000"/></p:xfrm><a:graphic><a:graphicData uri="http://example.com/unknown-widget"/></a:graphic></p:graphicFrame>
  let slide2_body =
    #|<p:sp><p:nvSpPr><p:cNvPr id="10" name="Slide2Text"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="127000" y="127000"/><a:ext cx="2540000" cy="635000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US" sz="1800"/><a:t>bar slide two</a:t></a:r></a:p></p:txBody></p:sp>
    #|<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id="11" name="DataTable"/><p:cNvGraphicFramePr><a:graphicFrameLocks noGrp="1"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x="127000" y="889000"/><a:ext cx="2540000" cy="635000"/></p:xfrm><a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table"><a:tbl><a:tblPr/><a:tblGrid><a:gridCol w="1270000"/><a:gridCol w="1270000"/></a:tblGrid><a:tr h="635000"><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>cellOne</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc><a:tc><a:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>cellTwo</a:t></a:r></a:p></a:txBody><a:tcPr/></a:tc></a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>
  let slide3_body =
    #|<p:sp><p:nvSpPr><p:cNvPr id="20" name="HiddenSlideShape"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="127000" y="127000"/><a:ext cx="2540000" cy="635000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val="112233"/></a:solidFill></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US" sz="1800"/><a:t>Hidden slide secret</a:t></a:r></a:p></p:txBody></p:sp>
  let master_shape =
    #|<p:sp><p:nvSpPr><p:cNvPr id="99" name="MasterWatermark"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="127000" y="127000"/><a:ext cx="1270000" cy="381000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang="en-US" sz="1200"/><a:t>MasterFooter</a:t></a:r></a:p></p:txBody></p:sp>
  let s1_src = @utf8.decode(opc.read(slide1))
  let s1_updated = s1_src.replace(
    old="</p:spTree>",
    new=group_and_shapes + "</p:spTree>",
  )
  let s2_src = s1_src.replace(
    old="</p:spTree>",
    new=slide2_body + "</p:spTree>",
  )
  let s3_src = s1_src
    .replace(old="<p:sld ", new="<p:sld show=\"0\" ")
    .replace(old="</p:spTree>", new=slide3_body + "</p:spTree>")
  let m_src = @utf8.decode(opc.read(master1)).replace(
    old="</p:spTree>",
    new=master_shape + "</p:spTree>",
  )
  let p_src = @utf8.decode(opc.read(pres)).replace(
    old="</p:sldIdLst>",
    new="<p:sldId id=\"257\" r:id=\"slide2\"/><p:sldId id=\"258\" r:id=\"slide3\"/></p:sldIdLst>",
  )
  let r_src = @utf8.decode(opc.read(pres_rels)).replace(
    old="</Relationships>",
    new="<Relationship Id=\"slide2\" Type=\"\{relationship_uri}/slide\" Target=\"slides/slide2.xml\"/><Relationship Id=\"slide3\" Type=\"\{relationship_uri}/slide\" Target=\"slides/slide3.xml\"/></Relationships>",
  )
  let t_src = @utf8.decode(opc.read(types_part)).replace(
    old="</Types>",
    new="<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/><Override PartName=\"/ppt/slides/slide3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/></Types>",
  )
  let rels1 = @utf8.decode(opc.read(slide1_rels))
  let bytes = opc.save(
    Map([
      (slide1, @utf8.encode(s1_updated)),
      (slide2, @utf8.encode(s2_src)),
      (slide3, @utf8.encode(s3_src)),
      ("ppt/slides/_rels/slide2.xml.rels", @utf8.encode(rels1)),
      ("ppt/slides/_rels/slide3.xml.rels", @utf8.encode(rels1)),
      (master1, @utf8.encode(m_src)),
      (pres, @utf8.encode(p_src)),
      (pres_rels, @utf8.encode(r_src)),
      (types_part, @utf8.encode(t_src)),
    ]),
  )
  let session = Session::open(bytes, budget)
  ignore(
    session.edit_slides(session.revision, slide2, Notes("Speaker note alpha")),
  )
  let saved = session.save(session.revision)
  (session, saved)
}

///|
test "P26/P27 inspect_full reports slides, measured counts, capabilities, risks without state mutation" {
  let (session, saved) = p27_p28_make_deck()
  defer session.close()
  let rev_before = session.revision
  let sel_before = session.selection
  let last_before = session.last_slide
  let hist_before = session.history.length()
  let report = session.inspect_full()
  guard report
    is {
      "source": "measured",
      "countSource": "measured",
      "slideCount": 3,
      "visibleSlideCount": 2,
      "slides": Array(slides),
      "capabilities": Array(caps),
      "risks": Array(risks),
      "diagnostics": Array(diags),
      "protection": { "readOnly": True | False, .. },
      ..
    } else {
    fail("Unexpected inspect_full shape: " + report.stringify())
  }
  assert_eq(slides.length(), 3)
  assert_true(
    slides[0]
    is {
      "index": 1,
      "part": "ppt/slides/slide1.xml",
      "hidden": false,
      "hasNotes": false,
      ..
    },
  )
  assert_true(
    slides[1]
    is {
      "index": 2,
      "part": "ppt/slides/slide2.xml",
      "hidden": false,
      "hasNotes": true,
      ..
    },
  )
  assert_true(
    slides[2]
    is {
      "index": 3,
      "part": "ppt/slides/slide3.xml",
      "hidden": true,
      "hasNotes": false,
      ..
    },
  )
  assert_eq(caps.length(), 6)
  let actions : Array[String] = []
  for cap in caps {
    guard cap
      is {
        "action": String(action),
        "status": String(_),
        "reason": String(_),
        "scope": String(_),
        "requiredResources": Array(_),
        ..
      } else {
      fail("Invalid capability entry")
    }
    actions.push(action)
  }
  assert_eq(actions, ["view", "edit", "save", "extract", "render", "export"])
  assert_true(
    risks.any(r => {
      r is { "feature": "fonts", "category": "fontSubstitution", .. }
    }),
  )
  assert_true(diags.any(d => d is { "code": "unsupported-object", .. }))
  assert_eq(session.revision, rev_before)
  assert_true(session.selection == sel_before)
  assert_eq(session.last_slide, last_before)
  assert_eq(session.history.length(), hist_before)
  assert_eq(session.save(session.revision), saved)
}

///|
test "P27 first_visible_slide_index and render_target handle hidden targets, crop, transparency, and strict_fonts" {
  p27_test_render_target() catch {
    @failure.Failure(code~, message~, ..) => fail("\{code}: \{message}")
    error => raise error
  }
}

///|
fn p27_test_render_target() -> Unit raise {
  let budget = @archive.Budget::default()
  let blank = Session::create(budget)
  defer blank.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(blank.edit_slides(blank.revision, "ppt/slides/slide1.xml", AddSlide))
  ignore(
    blank.edit_slides(blank.revision, "ppt/slides/slide1.xml", HideSlide(true)),
  )
  assert_eq(blank.first_visible_slide_index(), Some(2))
  let slide2_part = blank.slides[1].tree.part
  let pixels : Bytes = [20, 120, 220, 255]
  let png = @image.encode_png(1, 1, pixels)
  ignore(blank.select(blank.revision, slide2_part, "", "object", 0, 0))
  ignore(
    blank.edit_objects(
      blank.revision,
      InsertImage(png, 40, 50, 120, 80),
      probe,
      Map([]),
    ),
  )
  ignore(
    blank.select(blank.revision, "ppt/slides/slide1.xml", "", "object", 0, 0),
  )
  let sel_before = blank.selection
  let rev_before = blank.revision
  let mut rejected_hidden = false
  ignore(blank.render_target(1)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "hidden-target")
      rejected_hidden = true
    }
  }
  assert_true(rejected_hidden)
  let mut rejected_invalid_rect = false
  ignore(blank.render_target(2, rect=(0.0, 0.0, 0.0, 10.0))) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      rejected_invalid_rect = true
    }
  }
  assert_true(rejected_invalid_rect)
  let (meta_hidden, scene_hidden) = blank.render_target(1, allow_hidden=true)
  assert_true(scene_hidden.length() >= 28)
  assert_eq(scene_hidden[0:4], b"\x4f\x44\x43\x32")
  assert_true(
    meta_hidden
    is {
      "target": { "slide": 1, "hidden": true, .. },
      "transparent": false,
      ..
    },
  )
  let (meta2, scene2) = blank.render_target(
    2,
    rect=(30.0, 40.0, 150.0, 100.0),
    transparent=true,
  )
  assert_true(scene2.length() >= 28)
  assert_true(
    meta2
    is {
      "width": 150.0,
      "height": 100.0,
      "transparent": true,
      "transform": { "e": -30.0, "f": -40.0, .. },
      "images": Array(imgs),
      ..
    } &&
    imgs.length() == 1,
  )
  let (meta_empty, scene_empty) = blank.render_target(
    2,
    rect=(5000.0, 5000.0, 100.0, 100.0),
  )
  assert_true(scene_empty.length() >= 28)
  assert_true(
    meta_empty
    is { "width": 0.0, "height": 0.0, "degradations": Array(degs), .. } &&
    degs.any(d => d is { "code": "empty-intersection", .. }),
  )
  let (deck, _) = p27_p28_make_deck()
  defer deck.close()
  let mut strict_rejected = false
  ignore(deck.render_target(2, strict_fonts=true)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "missing-font")
      strict_rejected = true
    }
  }
  assert_true(strict_rejected)
  let (degraded_meta, degraded_scene) = deck.render_target(
    2,
    strict_fonts=false,
  )
  assert_true(degraded_scene.length() >= 28)
  assert_true(
    degraded_meta
    is { "fontSubstitutions": Array(subs), "degradations": Array(degs), .. } &&
    !subs.is_empty() &&
    !degs.is_empty(),
  )
  assert_true(blank.selection == sel_before)
  assert_eq(blank.revision, rev_before)
}

///|
test "P27 render_target strict_fonts succeeds with exact font and detects fallback substitution" {
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => return
  }
  let budget = @archive.Budget::default()
  let shape = object_markup("2", "rect", 20, 20, 200, 80, "Font Check").replace(
    old="Arial",
    new="Liberation Sans",
  )
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(probe.add_font(font_bytes, "liberation-sans"))
  let exact_profile = Map([("Liberation Sans", "liberation-sans")])
  let (meta_ok, scene_ok) = session.render_target(
    1,
    strict_fonts=true,
    probe~,
    profile=exact_profile,
  )
  assert_true(scene_ok.length() >= 28)
  assert_true(
    meta_ok is { "fontSubstitutions": Array(subs), .. } && subs.is_empty(),
  )
  let sub_shape = object_markup("2", "rect", 20, 20, 200, 80, "Font Check")
  let sub_session = p19_test_slide(sub_shape, budget)
  defer sub_session.close()
  let mismatch_profile = Map([("*", "liberation-sans")])
  let mut rejected = false
  ignore(
    sub_session.render_target(
      1,
      strict_fonts=true,
      probe~,
      profile=mismatch_profile,
    ),
  ) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "missing-font")
      rejected = true
    }
  }
  assert_true(rejected)
}

///|
test "P28 extract_blocks traverses without activation, deduplicates masters, handles notes/hidden/unknown/limits" {
  let (session, _) = p27_p28_make_deck()
  defer session.close()
  let sel_before = session.selection
  let rev_before = session.revision
  let res1 = session.extract_blocks(
    include_hidden=false,
    include_notes=false,
    include_master=false,
  )
  guard res1
    is {
      "blocks": Array(blocks),
      "nextSlide": Null,
      "done": true,
      "truncated": false,
      "endReason": "complete",
      ..
    } else {
    fail("Unexpected extract_blocks result: " + res1.stringify())
  }
  assert_eq(blocks.length(), 2)
  assert_true(
    blocks[0]
    is {
      "slideIndex": 1,
      "slidePart": "ppt/slides/slide1.xml",
      "objects": Array(s1_objs),
      "unknownObjects": Array(unknowns),
      "notes": Null,
      ..
    } &&
    s1_objs.length() == 3 &&
    unknowns.length() == 1,
  )
  guard blocks[0]
    is {
      "objects": [
        _,
        {
          "kind": "group",
          "objectPath": "3",
          "children": [
            { "objectPath": "3/4", "text": "Group child alpha", .. },
            { "objectPath": "3/5", "text": "beta", .. },
          ],
          ..
        },
        {
          "kind": "unsupported",
          "unknown": {
            "type": "http://example.com/unknown-widget",
            "location": {
              "kind": "pptx",
              "slidePart": "ppt/slides/slide1.xml",
              "slideIndex": 1,
              "objectPath": "6",
              ..
            },
            ..
          },
          ..
        },
      ],
      ..
    } else {
    fail("Expected group children and unknown object record")
  }
  assert_true(blocks[1] is { "slideIndex": 2, "notes": Null, .. })
  let res_all = session.extract_blocks(
    include_hidden=true,
    include_notes=true,
    include_master=true,
  )
  guard res_all is { "blocks": Array(all_blocks), "done": true, .. } else {
    fail("Expected all_blocks")
  }
  assert_eq(all_blocks.length(), 3)
  guard all_blocks[0] is { "objects": Array(b0_objs), .. } else {
    fail("Expected objects")
  }
  guard all_blocks[1]
    is {
      "objects": Array(b1_objs),
      "notes": {
        "text": "Speaker note alpha",
        "location": {
          "kind": "pptx",
          "slidePart": "ppt/slides/slide2.xml",
          "slideIndex": 2,
          "objectPath": "notes",
          ..
        },
        ..
      },
      "deduplicatedSources": Array(dedup1),
      ..
    } else {
    fail("Expected notes and deduplicated master on slide 2")
  }
  assert_true(
    b0_objs.any(o => o is { "source": "master", "text": "MasterFooter", .. }),
  )
  assert_false(b1_objs.any(o => o is { "source": "master", .. }))
  assert_true(dedup1.contains(Json("ppt/slideMasters/slideMaster1.xml")))
  let page1 = session.extract_blocks(start_slide=1, limit=1)
  guard page1
    is {
      "blocks": Array(p1),
      "nextSlide": 2,
      "done": false,
      "truncated": true,
      "endReason": "limit",
      ..
    } else {
    fail("Expected paginated page1")
  }
  assert_eq(p1.length(), 1)
  let page2 = session.extract_blocks(start_slide=2, limit=1)
  guard page2 is { "blocks": Array(p2), "nextSlide": Null, "done": true, .. } else {
    fail("Expected paginated page2")
  }
  assert_eq(p2.length(), 1)
  assert_true(session.selection == sel_before)
  assert_eq(session.revision, rev_before)
}

///|
test "P28 search_structured matches literally without cross-slide or cross-object false hits" {
  let (session, _) = p27_p28_make_deck()
  defer session.close()
  let sel_before = session.selection
  let rev_before = session.revision
  let cross_slide = session.search_structured("foobar")
  assert_true(
    cross_slide is { "hits": Array(h1), "truncated": false, .. } &&
    h1.is_empty(),
  )
  let cross_obj = session.search_structured("alphabeta")
  assert_true(
    cross_obj is { "hits": Array(h2), "truncated": false, .. } && h2.is_empty(),
  )
  let cross_cell = session.search_structured("cellOnecellTwo")
  assert_true(
    cross_cell is { "hits": Array(h3), "truncated": false, .. } && h3.is_empty(),
  )
  let hidden_off = session.search_structured("secret")
  assert_true(hidden_off is { "hits": Array(h4), .. } && h4.is_empty())
  let hidden_on = session.search_structured("secret", include_hidden=true)
  assert_true(
    hidden_on
    is {
      "hits": [
        {
          "slideIndex": 3,
          "objectPath": "20",
          "location": {
            "kind": "pptx",
            "slidePart": "ppt/slides/slide3.xml",
            "slideIndex": 3,
            "objectPath": "20",
            "startUtf16": 13,
            "endUtf16": 19,
            ..
          },
          ..
        },
      ],
      ..
    },
  )
  let notes_off = session.search_structured("alpha", include_notes=false)
  assert_true(notes_off is { "hits": Array(n0), .. } && n0.length() == 1)
  let notes_on = session.search_structured("alpha", include_notes=true)
  assert_true(
    notes_on
    is {
      "hits": [
        { "slideIndex": 1, "objectPath": "3/4", .. },
        { "kind": "notes", "slideIndex": 2, "objectPath": "notes", .. },
      ],
      "truncated": false,
      "endReason": "complete",
      ..
    },
  )
  let limited = session.search_structured("alpha", limit=1, include_notes=true)
  assert_true(
    limited
    is { "hits": Array(lim_hits), "truncated": true, "endReason": "limit", .. } &&
    lim_hits.length() == 1,
  )
  assert_true(session.selection == sel_before)
  assert_eq(session.revision, rev_before)
}

///|
test "P26/P28 inspect_full detects modifyVerifier and extract_blocks enforces limit and max_bytes budgets" {
  let budget = @archive.Budget::default()
  let (deck, saved) = p27_p28_make_deck()
  defer deck.close()
  let mut rejected_limit = false
  ignore(deck.extract_blocks(limit=0)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      rejected_limit = true
    }
  }
  assert_true(rejected_limit)
  let mut rejected_bytes = false
  ignore(deck.extract_blocks(max_bytes=1048577)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-operation")
      rejected_bytes = true
    }
  }
  assert_true(rejected_bytes)
  let mut rejected_too_small = false
  ignore(deck.extract_blocks(max_bytes=64)) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "limit-exceeded")
      rejected_too_small = true
    }
  }
  assert_true(rejected_too_small)
  let first = deck.extract_blocks(start_slide=1, limit=64)
  guard first is { "blocks": [slide1_block, _], .. } else {
    fail("Expected two visible slide blocks")
  }
  let slide1_bytes = @utf8.encode(slide1_block.stringify()).length() + 170
  let byte_capped = deck.extract_blocks(start_slide=1, max_bytes=slide1_bytes)
  assert_true(
    byte_capped
    is {
      "blocks": Array(capped_blocks),
      "nextSlide": 2,
      "done": false,
      "truncated": true,
      "endReason": "max-bytes",
      ..
    } &&
    capped_blocks.length() == 1,
  )
  let opc = @opc.Package::open(saved, budget)
  defer opc.close()
  let pres = "ppt/presentation.xml"
  let p_src = @utf8.decode(opc.read(pres)).replace(
    old="</p:presentation>",
    new="<p:modifyVerifier cryptProviderType=\"rsaFull\" cryptAlgorithmClass=\"hash\" cryptAlgorithmType=\"typeAny\" cryptAlgorithmSid=\"4\" spinCount=\"100000\" saltData=\"AA==\" hashData=\"AA==\"/></p:presentation>",
  )
  let protected_session = Session::open(
    opc.save(Map([(pres, @utf8.encode(p_src))])),
    budget,
  )
  defer protected_session.close()
  let report = protected_session.inspect_full()
  assert_true(
    report
    is {
      "protection": { "readOnly": true, "modifyVerifier": true, .. },
      "capabilities": Array(caps),
      "risks": Array(risks),
      ..
    } &&
    caps.any(c => c is { "action": "edit", "status": "denied", .. }) &&
    risks.any(r => {
      r is { "category": "writeBackForbidden", "feature": "modifyVerifier", .. }
    }),
  )
}

///|
test "Wave 1 A-17 master deduplication is deterministic across batchSize=1 and batchSize=10, A-21 includes docProps metadata" {
  let (deck, saved) = p27_p28_make_deck()
  defer deck.close()
  let all_batch = deck.extract_blocks(
    start_slide=1,
    limit=10,
    include_master=true,
  )
  guard all_batch is { "blocks": Array(all_blocks), .. } else {
    fail("Expected all_batch blocks")
  }
  let mut all_master_count = 0
  for b in all_blocks {
    if b is { "objects": Array(objs), .. } {
      for o in objs {
        if o is { "source": "master", .. } {
          all_master_count += 1
        }
      }
    }
  }
  assert_true(all_master_count >= 1)
  let s1 = deck.extract_blocks(start_slide=1, limit=1, include_master=true)
  let s2 = deck.extract_blocks(start_slide=2, limit=1, include_master=true)
  guard s1 is { "blocks": [b1], .. } && s2 is { "blocks": [b2], .. } else {
    fail("Expected single slide blocks")
  }
  assert_eq(b1, all_blocks[0])
  assert_eq(b2, all_blocks[1])
  let mut split_master_count = 0
  for b in [b1, b2] {
    if b is { "objects": Array(objs), .. } {
      for o in objs {
        if o is { "source": "master", .. } {
          split_master_count += 1
        }
      }
    }
  }
  assert_eq(split_master_count, all_master_count)

  // A-21: inspect_full includes extracted docProps metadata without reported counts
  let budget = @archive.Budget::default()
  let opc = @opc.Package::open(saved, budget)
  defer opc.close()
  let rels_path = "_rels/.rels"
  let rels_src = @utf8.decode(opc.read(rels_path)).replace(
    old="</Relationships>",
    new="<Relationship Id=\"coreProps\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/><Relationship Id=\"appProps\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties\" Target=\"docProps/app.xml\"/></Relationships>",
  )
  let core_xml = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\"><dc:title>Board Deck</dc:title><dc:creator>Dana</dc:creator><dc:subject>Q4</dc:subject></cp:coreProperties>"
  let app_xml = "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>Keynote</Application><Slides>999</Slides></Properties>"
  let ct_path = "[Content_Types].xml"
  let ct_src = @utf8.decode(opc.read(ct_path)).replace(
    old="</Types>",
    new="<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/><Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/></Types>",
  )
  let with_props = Session::open(
    opc.save(
      Map([
        (ct_path, @utf8.encode(ct_src)),
        (rels_path, @utf8.encode(rels_src)),
        ("docProps/core.xml", @utf8.encode(core_xml)),
        ("docProps/app.xml", @utf8.encode(app_xml)),
      ]),
    ),
    budget,
  )
  defer with_props.close()
  let report = with_props.inspect_full()
  guard report
    is {
      "metadata": {
        "title": "Board Deck",
        "author": "Dana",
        "subject": "Q4",
        "application": "Keynote",
        ..
      },
      ..
    } else {
    fail("Expected PPTX inspect_full docProps metadata")
  }

  // A-20/A-21: ranged PPTX inspect_full propagates source-range-required for docProps
  let ranged_bytes = opc.save(
    Map([
      (ct_path, @utf8.encode(ct_src)),
      (rels_path, @utf8.encode(rels_src)),
      ("docProps/core.xml", @utf8.encode(core_xml)),
      ("docProps/app.xml", @utf8.encode(app_xml)),
    ]),
  )
  let available : Set[(Int64, Int32)] = Set([])
  let read_at = (offset : Int64, length : Int32) => {
    if !available.contains((offset, length)) {
      @failure.reject(
        "source-range-required",
        "Need range",
        part="\{length}",
        offset=offset.to_int(),
      )
    }
    ranged_bytes[offset.to_int():offset.to_int() + length]
  }
  let mut ranged_sess : Session? = None
  let mut ranged_report : Json? = None
  let mut supplies = 0
  for _ in 0..<128 {
    let mut needed : (Int64, Int32)? = None
    if ranged_sess is None {
      let opened = Some(
        Session::open_reader(ranged_bytes.length().to_int64(), read_at, budget),
      ) catch {
        @failure.Failure(code="source-range-required", part~, offset~, ..) => {
          needed = Some((offset.to_int64(), @string.parse_int(part)))
          None
        }
        err => raise err
      }
      if opened is Some(s) {
        ranged_sess = Some(s)
      } else {
        available.insert(needed.unwrap())
        supplies += 1
        continue
      }
    }
    let s = ranged_sess.unwrap()
    let rep = Some(s.inspect_full()) catch {
      @failure.Failure(code="source-range-required", part~, offset~, ..) => {
        needed = Some((offset.to_int64(), @string.parse_int(part)))
        None
      }
      err => {
        s.close()
        raise err
      }
    }
    if rep is Some(r) {
      ranged_report = Some(r)
      s.close()
      break
    }
    available.insert(needed.unwrap())
    supplies += 1
  }
  assert_true(supplies >= 1)
  guard ranged_report is Some({ "metadata": { "title": "Board Deck", .. }, .. }) else {
    fail("Expected ranged PPTX inspect_full metadata")
  }
}

///|
test "B-02/B-03 PPTX render_target defers PNG pixel decode and emits imageDimensions" {
  let budget = @archive.Budget::default()
  let session = Session::create(budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  let pixels : Bytes = [
    255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255, 10, 20, 30,
    255, 40, 50, 60, 255,
  ]
  let png = @image.encode_png(3, 2, pixels)
  ignore(
    session.edit_objects(
      session.revision,
      InsertImage(png, 20, 20, 90, 60),
      probe,
      Map([]),
    ),
  )
  let store = @layout.Images::new()
  let (meta, scene) = session.render_target(1, probe~, images=store)
  assert_true(scene.length() >= 28)
  guard meta
    is {
      "images": Array([String(identity), ..]),
      "imageDimensions": Array(
        [{ "key": String(dim_key), "width": 3, "height": 2, .. }, ..],
      ),
      ..
    } else {
    fail("Expected image identity and imageDimensions: \{meta.stringify()}")
  }
  assert_eq(dim_key, identity)
  let key = store.source_key(identity).unwrap()
  // B-02: pixels MUST NOT be eagerly decoded during render_target().
  assert_false(store.has_pixels(key))
  let (_, prepared) = session.prepare_image(key, store, max_bytes=64)
  assert_true(prepared is Some({ width: 3, height: 2, .. }))
  assert_true(store.has_pixels(key))
}

///|
test "C-12 measure_text_range matches selectionPptx geometry without mutating session selection" {
  let font_bytes = @fs.read_file_to_bytes(
    "../../examples/web-sdk/fonts/LiberationSans-Regular.ttf",
  ) catch {
    _ => return
  }
  let budget = @archive.Budget::default()
  let shape = object_markup("2", "rect", 40, 40, 320, 80, "Alpha and Beta").replace(
    old="Arial",
    new="Liberation Sans",
  )
  let session = p19_test_slide(shape, budget)
  defer session.close()
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(probe.add_font(font_bytes, "liberation-sans"))
  let profile = Map([("Liberation Sans", "liberation-sans")])
  let sel_before = session.selection
  let last_before = session.last_slide
  let rev_before = session.revision
  let hist_before = session.history.length()
  let slide = session.source_slide(session.slides[0].tree.part)
  let paths = slide_object_paths(slide)
  let object_path = paths.get(slide.objects[0].id).unwrap()
  let measured = session.measure_text_range(
    1,
    object_path,
    10,
    14,
    probe~,
    profile~,
  )
  assert_false(measured.is_empty())
  assert_true(session.selection == sel_before)
  assert_eq(session.last_slide, last_before)
  assert_eq(session.revision, rev_before)
  assert_eq(session.history.length(), hist_before)
  // Compare directly against selection_geometry (selectionPptx) for [10, 14).
  let (layout, _) = session.layout(probe, profile, @layout.Images::new())
  let layout_id = match layout {
    { "id": Number(n, ..), .. } => n.to_int()
    { "layoutId": Number(n, ..), .. } => n.to_int()
    _ => fail("Expected layout id: \{layout.stringify()}")
  }
  ignore(
    session.select(
      session.revision,
      slide.tree.part,
      slide.objects[0].id,
      "text",
      10,
      14,
    ),
  )
  let sel_geom = session.selection_geometry(layout_id)
  guard sel_geom is { "rects": Array(sel_rects), .. } else {
    fail("Expected rects in selection_geometry")
  }
  assert_eq(measured.length(), sel_rects.length())
  for i in 0..<measured.length() {
    guard measured[i]
      is {
        "x": Number(mx, ..),
        "y": Number(my, ..),
        "width": Number(mw, ..),
        "height": Number(mh, ..),
        ..
      } else {
      fail("Invalid measured rect")
    }
    assert_true(mw > 0.0 && mh > 0.0)
    guard sel_rects[i] is Array(pts) && !pts.is_empty() else {
      fail("Invalid selection polygon")
    }
    let mut min_x = 1.0e30
    let mut min_y = 1.0e30
    let mut max_x = -1.0e30
    let mut max_y = -1.0e30
    for pt in pts {
      if pt is { "x": Number(px, ..), "y": Number(py, ..), .. } {
        if px < min_x {
          min_x = px
        }
        if px > max_x {
          max_x = px
        }
        if py < min_y {
          min_y = py
        }
        if py > max_y {
          max_y = py
        }
      }
    }
    assert_true((mx - min_x).abs() < 1.0e-6)
    assert_true((my - min_y).abs() < 1.0e-6)
    assert_true((mw - (max_x - min_x)).abs() < 1.0e-6)
    assert_true((mh - (max_y - min_y)).abs() < 1.0e-6)
  }
}
