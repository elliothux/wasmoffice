///|
fn p33_png(w : Int32, h : Int32, r : Byte, g : Byte, b : Byte) -> Bytes raise {
  let buf : Array[Byte] = []
  for _ in 0..<(w * h) {
    buf.push(r)
    buf.push(g)
    buf.push(b)
    buf.push(255)
  }
  @image.encode_png(w, h, Bytes::from_array(buf))
}

///|
fn p33_make_base_deck(
  slide1_extra : String,
  slide2_extra? : String,
  master_extra? : String,
  layout_extra? : String,
  extra_parts? : Map[String, Bytes],
  slide1_rels_extra? : String,
  slide2_rels_extra? : String,
  master_rels_extra? : String,
  layout_rels_extra? : String,
  types_extra? : String,
) -> Bytes raise {
  let budget = @archive.Budget::default()
  let blank = Session::create(budget)
  defer blank.close()
  let opc = @opc.Package::open(blank.save(0), budget)
  defer opc.close()
  let slide1 = "ppt/slides/slide1.xml"
  let slide1_rels = "ppt/slides/_rels/slide1.xml.rels"
  let master1 = "ppt/slideMasters/slideMaster1.xml"
  let master1_rels = "ppt/slideMasters/_rels/slideMaster1.xml.rels"
  let layout1 = "ppt/slideLayouts/slideLayout1.xml"
  let layout1_rels = "ppt/slideLayouts/_rels/slideLayout1.xml.rels"
  let pres = "ppt/presentation.xml"
  let pres_rels = "ppt/_rels/presentation.xml.rels"
  let types_part = "[Content_Types].xml"
  let updates : Map[String, Bytes] = Map([])
  let s1_raw = @utf8.decode(opc.read(slide1))
  updates[slide1] = @utf8.encode(
    s1_raw.replace(old="</p:spTree>", new=slide1_extra + "</p:spTree>"),
  )
  let s1_rels_raw = @utf8.decode(opc.read(slide1_rels))
  if slide1_rels_extra is Some(extra) {
    updates[slide1_rels] = @utf8.encode(
      s1_rels_raw.replace(
        old="</Relationships>",
        new=extra + "</Relationships>",
      ),
    )
  }
  if master_extra is Some(extra) {
    updates[master1] = @utf8.encode(
      @utf8.decode(opc.read(master1)).replace(
        old="</p:spTree>",
        new=extra + "</p:spTree>",
      ),
    )
  }
  if master_rels_extra is Some(extra) {
    updates[master1_rels] = @utf8.encode(
      @utf8.decode(opc.read(master1_rels)).replace(
        old="</Relationships>",
        new=extra + "</Relationships>",
      ),
    )
  }
  if layout_extra is Some(extra) {
    updates[layout1] = @utf8.encode(
      @utf8.decode(opc.read(layout1)).replace(
        old="</p:spTree>",
        new=extra + "</p:spTree>",
      ),
    )
  }
  if layout_rels_extra is Some(extra) {
    updates[layout1_rels] = @utf8.encode(
      @utf8.decode(opc.read(layout1_rels)).replace(
        old="</Relationships>",
        new=extra + "</Relationships>",
      ),
    )
  }
  let mut t_extra = types_extra.unwrap_or("")
  if slide2_extra is Some(s2_body) {
    let slide2 = "ppt/slides/slide2.xml"
    updates[slide2] = @utf8.encode(
      s1_raw.replace(old="</p:spTree>", new=s2_body + "</p:spTree>"),
    )
    let s2_rels = s1_rels_raw.replace(
      old="</Relationships>",
      new=slide2_rels_extra.unwrap_or("") + "</Relationships>",
    )
    updates["ppt/slides/_rels/slide2.xml.rels"] = @utf8.encode(s2_rels)
    updates[pres] = @utf8.encode(
      @utf8.decode(opc.read(pres)).replace(
        old="</p:sldIdLst>",
        new="<p:sldId id=\"257\" r:id=\"slide2\"/></p:sldIdLst>",
      ),
    )
    updates[pres_rels] = @utf8.encode(
      @utf8.decode(opc.read(pres_rels)).replace(
        old="</Relationships>",
        new="<Relationship Id=\"slide2\" Type=\"\{relationship_uri}/slide\" Target=\"slides/slide2.xml\"/></Relationships>",
      ),
    )
    t_extra += "<Override PartName=\"/ppt/slides/slide2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.slide+xml\"/>"
  }
  if !t_extra.is_empty() {
    updates[types_part] = @utf8.encode(
      @utf8.decode(opc.read(types_part)).replace(
        old="</Types>",
        new=t_extra + "</Types>",
      ),
    )
  }
  if extra_parts is Some(parts) {
    for k, v in parts {
      updates[k] = v
    }
  }
  opc.save(updates)
}

///|
fn p33_pic_xml(
  id : String,
  rid : String,
  descr : String,
  x : Int64,
  y : Int64,
  cx : Int64,
  cy : Int64,
) -> String {
  "<p:pic xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\"><p:nvPicPr><p:cNvPr id=\"\{id}\" name=\"Pic \{id}\" descr=\"\{descr}\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\{rid}\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{cx}\" cy=\"\{cy}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:pic>"
}

///|
fn p33_textbox_xml(
  id : String,
  x : Int64,
  y : Int64,
  cx : Int64,
  cy : Int64,
  body_xml : String,
) -> String {
  "<p:sp><p:nvSpPr><p:cNvPr id=\"\{id}\" name=\"Box \{id}\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{cx}\" cy=\"\{cy}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/>\{body_xml}</p:txBody></p:sp>"
}

///|
fn p33_slide_has_text(
  bytes : Bytes,
  idx : Int32,
  needle : String,
) -> Bool raise {
  let budget = @archive.Budget::default()
  let s = Session::open(bytes, budget)
  defer s.close()
  let slide = s.slides[idx]
  slide.objects.any(o => o.text().contains(needle))
}

///|
test "P31.3 pinned_image_keys returns shared master/layout and modified media keys only" {
  let budget = @archive.Budget::default()
  let blank = Session::create(budget)
  defer blank.close()
  assert_eq(blank.pinned_image_keys(), [])
  let master_png = p33_png(1, 1, 255, 0, 0)
  let layout_png = p33_png(1, 1, 0, 255, 0)
  let slide_png = p33_png(1, 1, 0, 0, 255)
  let added_png = p33_png(2, 1, 10, 20, 30)
  let img_rel = relationship_uri + "/image"
  let deck = p33_make_base_deck(
    p33_pic_xml("2", "imgSlide", "", 0L, 0L, 1270000L, 1270000L),
    master_extra=p33_pic_xml("90", "imgMaster", "", 0L, 0L, 1270000L, 1270000L),
    layout_extra=p33_pic_xml("91", "imgLayout", "", 0L, 0L, 1270000L, 1270000L),
    slide1_rels_extra="<Relationship Id=\"imgSlide\" Type=\"\{img_rel}\" Target=\"../media/slide.png\"/>",
    master_rels_extra="<Relationship Id=\"imgMaster\" Type=\"\{img_rel}\" Target=\"../media/master.png\"/>",
    layout_rels_extra="<Relationship Id=\"imgLayout\" Type=\"\{img_rel}\" Target=\"../media/layout.png\"/>",
    types_extra="<Default Extension=\"png\" ContentType=\"image/png\"/>",
    extra_parts=Map([
      ("ppt/media/master.png", master_png),
      ("ppt/media/layout.png", layout_png),
      ("ppt/media/slide.png", slide_png),
    ]),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let pinned0 = session.pinned_image_keys()
  assert_eq(pinned0, ["ppt/media/layout.png", "ppt/media/master.png"])
  assert_false(pinned0.contains("ppt/media/slide.png"))
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(
    session.edit_objects(
      session.revision,
      InsertImage(added_png, 20, 20, 40, 20),
      probe,
      Map([]),
    ),
  )
  let pinned1 = session.pinned_image_keys()
  assert_eq(pinned1.length(), 3)
  assert_true(pinned1.contains("ppt/media/layout.png"))
  assert_true(pinned1.contains("ppt/media/master.png"))
  assert_false(pinned1.contains("ppt/media/slide.png"))
  assert_true(pinned1.any(k => k.has_prefix("ppt/media/image")))
}

///|
test "P33.2 template cross-run preserves rPr, single-pass escapes, keeps ordinary braces, and keeps session read-only" {
  let budget = @archive.Budget::default()
  let body = "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"2400\" b=\"1\"/><a:t>Hi {{ti</a:t></a:r><a:r><a:rPr lang=\"en-US\" sz=\"1200\" i=\"1\"/><a:t>tle}} {keep} {{#if vip}}VIP{{else}}STD{{/if}}</a:t></a:r></a:p>"
  let deck = p33_make_base_deck(
    p33_textbox_xml("2", 127000L, 127000L, 6350000L, 1270000L, body),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let rev0 = session.revision
  let sel0 = session.selection
  let hist0 = session.history.length()
  let saved0 = session.save(rev0)
  let plan = session.compile_template()
  let (out_bytes, diags) = plan.generate({
    "title": "{{not_eval}} & <safe>",
    "vip": true,
  })
  assert_true(diags.is_empty())
  let (out2, _) = plan.generate({ "title": "Guest", "vip": false })
  assert_eq(session.revision, rev0)
  assert_true(session.selection == sel0)
  assert_eq(session.history.length(), hist0)
  assert_eq(session.save(rev0), saved0)
  assert_true(
    p33_slide_has_text(out_bytes, 0, "Hi {{not_eval}} & <safe> {keep} VIP"),
  )
  assert_true(p33_slide_has_text(out2, 0, "Hi Guest {keep} STD"))
  let opc = @opc.Package::open(out_bytes, budget)
  defer opc.close()
  let s1_xml = @utf8.decode(opc.read("ppt/slides/slide1.xml"))
  assert_true(
    s1_xml.contains(
      "<a:rPr lang=\"en-US\" sz=\"2400\" b=\"1\"/><a:t xml:space=\"preserve\">{{not_eval}} &amp; &lt;safe&gt;</a:t>",
    ),
  )
}

///|
test "P33.2 slide loop supports 0/1/3 items, duplicates notes, shares master, and rejects 0 remaining slides" {
  let budget = @archive.Budget::default()
  let cover = p33_textbox_xml(
    "2", 127000L, 127000L, 5080000L, 762000L, "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"2000\"/><a:t>{{deckTitle}}</a:t></a:r></a:p>",
  )
  let item_box = p33_textbox_xml(
    "3", 127000L, 127000L, 5080000L, 762000L, "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"2000\"/><a:t>Item: {{name}}</a:t></a:r></a:p>",
  )
  let deck = p33_make_base_deck(cover, slide2_extra=item_box)
  let session = Session::open(deck, budget)
  defer session.close()
  ignore(
    session.edit_slides(
      session.revision,
      "ppt/slides/slide2.xml",
      Notes("Speaker: {{note}}"),
    ),
  )
  let saved_master = {
    let opc = @opc.Package::open(session.save(session.revision), budget)
    defer opc.close()
    opc.read("ppt/slideMasters/slideMaster1.xml")
  }
  let plan = session.compile_template(bindings={
    "slides": [{ "slideIndex": 2, "path": "items" }],
  })
  let (zero_bytes, _) = plan.generate({ "deckTitle": "Zero", "items": [] })
  let s0 = Session::open(zero_bytes, budget)
  defer s0.close()
  assert_eq(s0.slides.length(), 1)
  assert_true(s0.slides[0].objects.any(o => o.text().contains("Zero")))

  let (one_bytes, _) = plan.generate({
    "deckTitle": "One",
    "items": [{ "name": "Alpha", "note": "NoteA" }],
  })
  let s1 = Session::open(one_bytes, budget)
  defer s1.close()
  assert_eq(s1.slides.length(), 2)
  assert_true(s1.slides[1].objects.any(o => o.text().contains("Item: Alpha")))
  assert_eq(
    s1.read_notes(s1.slides[1].tree.part).unwrap().text,
    "Speaker: NoteA",
  )

  let (three_bytes, _) = plan.generate({
    "deckTitle": "Three",
    "items": [
      { "name": "One", "note": "N1" },
      { "name": "Two", "note": "N2" },
      { "name": "Three", "note": "N3" },
    ],
  })
  let s3 = Session::open(three_bytes, budget)
  defer s3.close()
  assert_eq(s3.slides.length(), 4)
  assert_true(s3.slides[1].objects.any(o => o.text().contains("Item: One")))
  assert_true(s3.slides[2].objects.any(o => o.text().contains("Item: Two")))
  assert_true(s3.slides[3].objects.any(o => o.text().contains("Item: Three")))
  assert_eq(s3.read_notes(s3.slides[1].tree.part).unwrap().text, "Speaker: N1")
  assert_eq(s3.read_notes(s3.slides[2].tree.part).unwrap().text, "Speaker: N2")
  assert_eq(s3.read_notes(s3.slides[3].tree.part).unwrap().text, "Speaker: N3")
  let seen_parts : Set[String] = Set([])
  for s in s3.slides {
    assert_false(seen_parts.contains(s.tree.part))
    seen_parts.insert(s.tree.part)
  }
  let opc3 = @opc.Package::open(three_bytes, budget)
  defer opc3.close()
  assert_eq(opc3.read("ppt/slideMasters/slideMaster1.xml"), saved_master)

  let single_deck = p33_make_base_deck(item_box)
  let single = Session::open(single_deck, budget)
  defer single.close()
  let single_plan = single.compile_template(bindings={
    "slides": [{ "slideIndex": 1, "path": "items" }],
  })
  let mut rejected_empty = false
  ignore(single_plan.generate({ "items": [] })) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "invalid-slide")
      rejected_empty = true
    }
  }
  assert_true(rejected_empty)
}

///|
test "P33.2 named PNG replacement preserves untouched media and aspect ratio, rejects fake image, emits text-overflow" {
  let budget = @archive.Budget::default()
  let keep_png = p33_png(1, 1, 9, 8, 7)
  let logo_png = p33_png(4, 2, 200, 100, 50)
  let img_rel = relationship_uri + "/image"
  let slide_xml = p33_pic_xml("2", "keepImg", "", 0L, 0L, 1270000L, 1270000L) +
    p33_pic_xml(
      "3", "keepImg", "{{@image logo}}", 1270000L, 0L, 1270000L, 1270000L,
    ) +
    p33_textbox_xml(
      "4", 0L, 1500000L, 635000L, 254000L, "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"1800\"/><a:t>{{longText}}</a:t></a:r></a:p>",
    )
  let deck = p33_make_base_deck(
    slide_xml,
    slide1_rels_extra="<Relationship Id=\"keepImg\" Type=\"\{img_rel}\" Target=\"../media/keep.png\"/>",
    types_extra="<Default Extension=\"png\" ContentType=\"image/png\"/>",
    extra_parts=Map([("ppt/media/keep.png", keep_png)]),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let plan = session.compile_template()
  let (out_bytes, diags) = plan.generate(
    {
      "longText": "This is a deliberately very long text value that must overflow the tiny box",
    },
    images=Map([("logo", logo_png)]),
  )
  assert_true(
    diags.any(d => {
      d.code == "text-overflow" && d.message.contains("ppt/slides/slide1.xml")
    }),
  )
  let opc = @opc.Package::open(out_bytes, budget)
  defer opc.close()
  assert_eq(opc.read("ppt/media/keep.png"), keep_png)
  let mut found_logo = false
  for _, p in opc.names {
    if p.has_prefix("ppt/media/tplImage") && opc.read(p) == logo_png {
      found_logo = true
    }
  }
  assert_true(found_logo)
  let out_s = Session::open(out_bytes, budget)
  defer out_s.close()
  let replaced_pic = out_s.slides[0].objects
    .iter()
    .find_first(o => o.id.has_suffix("#3"))
    .unwrap()
  let g = replaced_pic.geometry.unwrap()
  assert_true((g.width / g.height - 2.0).abs() < 0.05)

  let mut rejected_fake = false
  ignore(
    plan.generate(
      { "longText": "ok" },
      images=Map([("logo", b"fake-image-bytes")]),
    ),
  ) catch {
    @failure.Failure(code~, message~, ..) => {
      assert_eq(code, "invalid-image")
      assert_true(message.contains("ppt/slides/slide1.xml"))
      rejected_fake = true
    }
  }
  assert_true(rejected_fake)
}

///|
test "P33.2 template rejects cross-slide block, unresolved jump, unremappable animation, forbidden expr, and limit+1" {
  let budget = @archive.Budget::default()
  // Cross-slide control block
  let cs_deck = p33_make_base_deck(
    p33_textbox_xml(
      "2", 0L, 0L, 1270000L, 500000L, "<a:p><a:r><a:t>{{#if flag}}A</a:t></a:r></a:p>",
    ),
    slide2_extra=p33_textbox_xml(
      "3", 0L, 0L, 1270000L, 500000L, "<a:p><a:r><a:t>B{{/if}}</a:t></a:r></a:p>",
    ),
  )
  let cs_sess = Session::open(cs_deck, budget)
  defer cs_sess.close()
  let mut cs_rejected = false
  ignore(cs_sess.compile_template()) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "cross-slide-block")
      cs_rejected = true
    }
  }
  assert_true(cs_rejected)

  // Unresolved slide jump hyperlink
  let jump_shape = "<p:sp xmlns:p=\"\{presentation_uri}\" xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\"><p:nvSpPr><p:cNvPr id=\"2\" name=\"Btn\"><a:hlinkClick r:id=\"\" action=\"ppaction://hlinksldjump\"/></p:cNvPr><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"1270000\" cy=\"500000\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t>Jump</a:t></a:r></a:p></p:txBody></p:sp>"
  let jump_sess = Session::open(p33_make_base_deck(jump_shape), budget)
  defer jump_sess.close()
  let mut jump_rejected = false
  ignore(jump_sess.compile_template()) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "unresolved-slide-jump")
      jump_rejected = true
    }
  }
  assert_true(jump_rejected)

  // Unremappable animation timing on looped slide
  let anim_base = p33_make_base_deck(
    p33_textbox_xml(
      "2", 0L, 0L, 1270000L, 500000L, "<a:p><a:r><a:t>{{name}}</a:t></a:r></a:p>",
    ),
  )
  let anim_opc = @opc.Package::open(anim_base, budget)
  defer anim_opc.close()
  let s1_anim = @utf8.decode(anim_opc.read("ppt/slides/slide1.xml")).replace(
    old="</p:sld>",
    new="<p:timing><p:tnLst><p:par><p:cTn id=\"1\"><p:childTnLst><p:set><p:tgtEl><p:spTgt spid=\"2\"/></p:tgtEl></p:set></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing></p:sld>",
  )
  let anim_sess = Session::open(
    anim_opc.save(Map([("ppt/slides/slide1.xml", @utf8.encode(s1_anim))])),
    budget,
  )
  defer anim_sess.close()
  let mut anim_rejected = false
  ignore(
    anim_sess.compile_template(bindings={
      "slides": [{ "slideIndex": 1, "path": "items" }],
    }),
  ) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "unremappable-animation")
      anim_rejected = true
    }
  }
  assert_true(anim_rejected)

  // Forbidden expression
  let bad_sess = Session::open(
    p33_make_base_deck(
      p33_textbox_xml(
        "2", 0L, 0L, 1270000L, 500000L, "<a:p><a:r><a:t>{{__proto__.x}}</a:t></a:r></a:p>",
      ),
    ),
    budget,
  )
  defer bad_sess.close()
  let mut bad_rejected = false
  ignore(bad_sess.compile_template()) catch {
    @failure.Failure(code~, ..) => {
      assert_true(code == "forbidden-path" || code == "forbidden-expression")
      bad_rejected = true
    }
  }
  assert_true(bad_rejected)

  // Limits boundary + 1 (maxExpandedUnits)
  let lim_sess = Session::open(
    p33_make_base_deck(
      p33_textbox_xml(
        "2", 0L, 0L, 1270000L, 500000L, "<a:p><a:r><a:t>Cover</a:t></a:r></a:p>",
      ),
      slide2_extra=p33_textbox_xml(
        "3", 0L, 0L, 1270000L, 500000L, "<a:p><a:r><a:t>{{x}}</a:t></a:r></a:p>",
      ),
    ),
    budget,
  )
  defer lim_sess.close()
  let lim_plan = lim_sess.compile_template(
    limits={ ..@template.TemplateLimits::default(), maxExpandedUnits: 2, },
    bindings={ "slides": [{ "slideIndex": 2, "path": "items" }] },
  )
  ignore(lim_plan.generate({ "items": [{ "x": "a" }, { "x": "b" }] }))
  let mut lim_rejected = false
  ignore(
    lim_plan.generate({ "items": [{ "x": "a" }, { "x": "b" }, { "x": "c" }] }),
  ) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "limit-exceeded")
      lim_rejected = true
    }
  }
  assert_true(lim_rejected)

  // Limits boundary + 1 (maxOutputBytes)
  let (ok_out, _) = lim_plan.generate({ "items": [{ "x": "a" }] })
  let tight_plan = lim_sess.compile_template(
    limits={
      ..@template.TemplateLimits::default(),
      maxOutputBytes: ok_out.length() - 1,
    },
    bindings={ "slides": [{ "slideIndex": 2, "path": "items" }] },
  )
  let mut out_rejected = false
  ignore(tight_plan.generate({ "items": [{ "x": "a" }] })) catch {
    @failure.Failure(code~, ..) => {
      assert_eq(code, "limit-exceeded")
      out_rejected = true
    }
  }
  assert_true(out_rejected)
}

///|
test "P34.1 execute_batch commits atomically with 1 revision/undo/redo, rolls back on error, rejects forbidden, handles no-op and dry_run" {
  let budget = @archive.Budget::default()
  let deck = p33_make_base_deck(
    p33_textbox_xml(
      "2", 127000L, 127000L, 2540000L, 635000L, "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"1800\"/><a:t>Old</a:t></a:r></a:p>",
    ),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let slide_part = session.slides[0].tree.part
  let obj_id = session.slides[0].objects[0].id
  let orig_geo = session.slides[0].objects[0].geometry.unwrap()
  let rev0 = session.revision
  let hist0 = session.history.length()

  // No-op empty batch -> 0 history, 0 revision bump
  let noop = session.execute_batch(rev0, "noop", [])
  assert_true(noop.committed && !noop.changed && noop.error is None)
  assert_eq(session.revision, rev0)
  assert_eq(session.history.length(), hist0)

  // Nested / forbidden operations rejected
  for
    bad_op in [
      "executeBatchPptx", "savePptx", "undoPptx", "exportPptxPdf", "openPptx",
    ] {
    let bad = session.execute_batch(rev0, "bad", [{ "operation": bad_op }])
    assert_true(
      !bad.committed && bad.error is Some({ code: "forbidden-operation", .. }),
    )
    assert_eq(session.revision, rev0)
  }

  // Step-2 failure rollback leaves live session untouched
  let fail_res = session.execute_batch(rev0, "fail", [
    {
      "operation": "editPptxText",
      "slide": slide_part,
      "object": obj_id,
      "anchor": 0,
      "focus": 3,
      "text": "Temp",
    },
    { "operation": "editPptxObjects", "change": { "action": "unknownAction" } },
  ])
  assert_true(!fail_res.committed && !fail_res.changed)
  assert_true(fail_res.error is Some({ stepIndex: 1, .. }))
  assert_eq(session.revision, rev0)
  assert_eq(session.history.length(), hist0)
  assert_eq(session.slides[0].objects[0].text(), "Old")

  // Dry-run produces candidateBytes without mutating live session
  let cmds : Array[Json] = [
    {
      "operation": "editPptxText",
      "slide": slide_part,
      "object": obj_id,
      "anchor": 0,
      "focus": 3,
      "text": "New",
    },
    {
      "operation": "selectPptx",
      "slide": slide_part,
      "object": obj_id,
      "mode": "object",
      "anchor": 0,
      "focus": 0,
    },
    {
      "operation": "editPptxObjects",
      "change": { "action": "move", "dx": 50.0, "dy": 25.0 },
    },
  ]
  let dry = session.execute_batch(rev0, "dry", cmds, dry_run=true)
  assert_true(!dry.committed && dry.dryRun && dry.changed && dry.error is None)
  assert_eq(dry.appliedSteps, 3)
  assert_true(dry.candidateBytes is Some(_))
  assert_eq(session.revision, rev0)
  assert_eq(session.slides[0].objects[0].text(), "Old")
  let preview_s = Session::open(dry.candidateBytes.unwrap(), budget)
  defer preview_s.close()
  assert_eq(preview_s.slides[0].objects[0].text(), "New")
  assert_true(
    (preview_s.slides[0].objects[0].geometry.unwrap().x - (orig_geo.x + 50.0)).abs() <
    0.1,
  )

  // Commit bumps revision by exactly 1 and adds exactly 1 compound history entry
  let sel_before = session.selection
  let committed = session.execute_batch(rev0, "apply", cmds)
  assert_true(
    committed.committed && committed.changed && committed.error is None,
  )
  assert_eq(session.revision, rev0 + 1)
  assert_eq(session.history.length(), hist0 + 1)
  assert_eq(session.slides[0].objects[0].text(), "New")
  assert_true(
    (session.slides[0].objects[0].geometry.unwrap().x - (orig_geo.x + 50.0)).abs() <
    0.1,
  )
  assert_true(
    (session.slides[0].objects[0].geometry.unwrap().y - (orig_geo.y + 25.0)).abs() <
    0.1,
  )

  // 1 undo restores BOTH text, geometry, and selection
  ignore(session.undo(session.revision))
  assert_eq(session.slides[0].objects[0].text(), "Old")
  assert_true(
    (session.slides[0].objects[0].geometry.unwrap().x - orig_geo.x).abs() < 0.1,
  )
  assert_true(session.selection == sel_before)

  // 1 redo restores BOTH text and geometry
  ignore(session.undo(session.revision, redo=true))
  assert_eq(session.slides[0].objects[0].text(), "New")
  assert_true(
    (session.slides[0].objects[0].geometry.unwrap().x - (orig_geo.x + 50.0)).abs() <
    0.1,
  )
}

///|
test "P33.2 PPTX slide loop preserves shared notesSlide referenced by an unlooped slide" {
  let budget = @archive.Budget::default()
  let notes_rel_type = relationship_uri + "/notesSlide"
  let slide_rel_type = relationship_uri + "/slide"
  let notes_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><p:notes xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\" xmlns:p=\"\{presentation_uri}\"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>" +
    p33_textbox_xml(
      "2", 0L, 0L, 1000000L, 500000L, "<a:p><a:r><a:t>Shared Note</a:t></a:r></a:p>",
    ) +
    "</p:spTree></p:cSld></p:notes>"
  let notes_rels_xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\{slide_rel_type}\" Target=\"../slides/slide1.xml\"/></Relationships>"
  let notes_rel_entry = "<Relationship Id=\"rIdNotes\" Type=\"\{notes_rel_type}\" Target=\"../notesSlides/notesSlide1.xml\"/>"
  let deck = p33_make_base_deck(
    p33_textbox_xml(
      "40", 100000L, 100000L, 2000000L, 600000L, "<a:p><a:r><a:t>{{title}}</a:t></a:r></a:p>",
    ),
    slide2_extra=p33_textbox_xml(
      "41", 100000L, 100000L, 2000000L, 600000L, "<a:p><a:r><a:t>Static Tail</a:t></a:r></a:p>",
    ),
    slide1_rels_extra=notes_rel_entry,
    slide2_rels_extra=notes_rel_entry,
    types_extra="<Override PartName=\"/ppt/notesSlides/notesSlide1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml\"/>",
    extra_parts=Map([
      ("ppt/notesSlides/notesSlide1.xml", @utf8.encode(notes_xml)),
      (
        "ppt/notesSlides/_rels/notesSlide1.xml.rels",
        @utf8.encode(notes_rels_xml),
      ),
    ]),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let bindings : Json = { "slides": [{ "slideIndex": 1, "path": "slides" }] }
  let plan = session.compile_template(bindings~)
  let (out_bytes, _) = plan.generate({
    "slides": [{ "title": "Q1" }, { "title": "Q2" }],
  })
  assert_true(p33_slide_has_text(out_bytes, 0, "Q1"))
  assert_true(p33_slide_has_text(out_bytes, 1, "Q2"))
  assert_true(p33_slide_has_text(out_bytes, 2, "Static Tail"))
  let out_opc = @opc.Package::open(out_bytes, budget)
  defer out_opc.close()
  assert_true(
    out_opc.names.contains("ppt/notesSlides/notesSlide1.xml".to_lower()),
  )
  let has_s2_notes = out_opc
    .relationships()
    .iter()
    .any(r => {
      r.owner == "ppt/slides/slide2.xml" &&
      r.kind == notes_rel_type &&
      r.target == "ppt/notesSlides/notesSlide1.xml"
    })
  assert_true(has_s2_notes)
}

///|
test "P34.1 PPTX execute_batch with >100 steps reverts step 0 and last step in a single undo" {
  let budget = @archive.Budget::default()
  let deck = p33_make_base_deck(
    p33_textbox_xml(
      "2", 127000L, 127000L, 2540000L, 635000L, "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"1800\"/><a:t>Start</a:t></a:r></a:p>",
    ),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let slide_part = session.slides[0].tree.part
  let obj_id = session.slides[0].objects[0].id
  let orig_geo = session.slides[0].objects[0].geometry.unwrap()
  let cmds : Array[Json] = [
    {
      "operation": "editPptxText",
      "slide": slide_part,
      "object": obj_id,
      "anchor": 0,
      "focus": 5,
      "text": "Changed",
    },
    {
      "operation": "selectPptx",
      "slide": slide_part,
      "object": obj_id,
      "mode": "object",
      "anchor": 0,
      "focus": 0,
    },
  ]
  for _i = 0; _i < 110; _i = _i + 1 {
    cmds.push({
      "operation": "editPptxObjects",
      "change": { "action": "move", "dx": 1.0, "dy": 0.0 },
    })
  }
  let res = session.execute_batch(session.revision, "over-100-steps", cmds)
  assert_true(res.committed && res.changed && res.error is None)
  assert_eq(session.slides[0].objects[0].text(), "Changed")
  assert_true(
    (session.slides[0].objects[0].geometry.unwrap().x - (orig_geo.x + 110.0)).abs() <
    0.1,
  )
  ignore(session.undo(session.revision))
  assert_eq(session.slides[0].objects[0].text(), "Start")
  assert_true(
    (session.slides[0].objects[0].geometry.unwrap().x - orig_geo.x).abs() < 0.1,
  )
}

///|
test "P34.1 PPTX execute_batch rejects over-budget merged history during dry_run preview" {
  let budget = @archive.Budget::default()
  let deck = p33_make_base_deck(
    p33_textbox_xml(
      "2", 127000L, 127000L, 2540000L, 635000L, "<a:p><a:r><a:rPr lang=\"en-US\" sz=\"1800\"/><a:t>init</a:t></a:r></a:p>",
    ),
  )
  let session = Session::open(deck, budget)
  defer session.close()
  let slide_part = session.slides[0].tree.part
  let obj_id = session.slides[0].objects[0].id
  let big_a = "A".repeat(32000)
  let big_b = "B".repeat(32000)
  let cmds : Array[Json] = []
  for i = 0; i < 40; i = i + 1 {
    let val = if i % 2 == 0 { big_a } else { big_b }
    cmds.push({
      "operation": "editPptxText",
      "slide": slide_part,
      "object": obj_id,
      "anchor": 0,
      "focus": if i == 0 {
        4
      } else {
        32000
      },
      "text": val,
    })
  }
  let dry = session.execute_batch(0, "over-budget-dry", cmds, dry_run=true)
  assert_false(dry.committed)
  assert_true(dry.dryRun)
  assert_false(dry.changed)
  assert_true(dry.candidateBytes is None)
  let dry_err = dry.error.unwrap()
  assert_eq(dry_err.code, "limit-exceeded")
  let committed = session.execute_batch(
    0,
    "over-budget-commit",
    cmds,
    dry_run=false,
  )
  assert_false(committed.committed)
  assert_false(committed.dryRun)
  let commit_err = committed.error.unwrap()
  assert_eq(commit_err.code, dry_err.code)
  assert_eq(commit_err.message, dry_err.message)
  assert_eq(commit_err.stepIndex, dry_err.stepIndex)
  assert_eq(session.revision, 0)
  assert_eq(session.history.length(), 0)
  assert_eq(session.slides[0].objects[0].text(), "init")
}
