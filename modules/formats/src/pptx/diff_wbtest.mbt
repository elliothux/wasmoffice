///|
fn p35_shape_xml(
  id : String,
  x : Int64,
  y : Int64,
  cx : Int64,
  cy : Int64,
  fill_hex : String,
  text : String,
) -> String {
  "<p:sp><p:nvSpPr><p:cNvPr id=\"\{id}\" name=\"Shape \{id}\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{cx}\" cy=\"\{cy}\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:srgbClr val=\"\{fill_hex}\"/></a:solidFill></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr lang=\"en-US\" sz=\"1800\"/><a:t>\{text}</a:t></a:r></a:p></p:txBody></p:sp>"
}

///|
fn p35_replace_sld_id(
  deck : Bytes,
  old_id : String,
  new_id : String,
) -> Bytes raise {
  let budget = @archive.Budget::default()
  let opc = @opc.Package::open(deck, budget)
  defer opc.close()
  let pres = "ppt/presentation.xml"
  let xml = @utf8.decode(opc.read(pres))
  let updated = xml.replace(old="id=\"\{old_id}\"", new="id=\"\{new_id}\"")
  assert_true(updated != xml)
  opc.save(Map([(pres, @utf8.encode(updated))]))
}

///|
test "P35.4 moved-only shape reports kind geometry with old/new coords and P28 anchor" {
  let budget = @archive.Budget::default()
  let base_deck = p33_make_base_deck(
    p35_shape_xml("2", 127000L, 254000L, 2540000L, 1270000L, "336699", "Static"),
  )
  let left = Session::open(base_deck, budget)
  defer left.close()
  let right = Session::open(base_deck, budget)
  defer right.close()
  let slide_part = right.slides[0].tree.part
  let obj_id = right.slides[0].objects[0].id
  let probe = @layout.TextProbe::new()
  defer probe.close()
  ignore(right.select(right.revision, slide_part, obj_id, "object", 0, 0))
  let gid = right.begin_gesture(right.revision, "transform")
  let g = right.slides[0].objects[0].geometry.unwrap()
  ignore(
    right.transform(
      right.revision,
      gid,
      g.x + 50.0,
      g.y + 25.0,
      g.width,
      g.height,
      slide_position=true,
      query=false,
    ),
  )
  ignore(right.finish(right.revision, gid, probe, Map([])))

  let diff = compare_pptx_session(left, right)
  assert_false(diff.is_truncated())
  assert_eq(diff.unrefined_ranges().length(), 0)
  assert_eq(diff.total(), 1)
  let page = diff.page(0, 10, diff_id="d1")
  assert_eq(page.diffId, "d1")
  assert_eq(page.items.length(), 1)
  let item = page.items[0]
  assert_eq(item.kind, "geometry")
  assert_true(item.locatable)
  guard item.leftAnchor is Some(Object(la)) &&
    item.rightAnchor is Some(Object(ra)) else {
    fail("Expected left and right anchors")
  }
  assert_eq(la.get("slide"), Some(Json(slide_part)))
  assert_eq(la.get("slideIndex"), Some(Json(1)))
  assert_eq(la.get("objectId"), Some(Json(obj_id)))
  assert_eq(ra.get("slide"), Some(Json(slide_part)))
  assert_eq(ra.get("slideIndex"), Some(Json(1)))
  assert_eq(ra.get("objectId"), Some(Json(obj_id)))
  guard item.details is Some(Object(det)) &&
    det.get("before") is Some(Object(before)) &&
    det.get("after") is Some(Object(after)) else {
    fail("Expected before/after geometry details")
  }
  assert_true(before.get("x") is Some(Number(bx, ..)) && (bx - g.x).abs() < 0.1)
  assert_true(
    after.get("x") is Some(Number(ax, ..)) && (ax - (g.x + 50.0)).abs() < 0.1,
  )
  assert_true(
    after.get("y") is Some(Number(ay, ..)) && (ay - (g.y + 25.0)).abs() < 0.1,
  )
}

///|
test "P35.4 text edit and style edit produce distinct text and style diff items" {
  let budget = @archive.Budget::default()
  let base_deck = p33_make_base_deck(
    p35_shape_xml("2", 127000L, 127000L, 2540000L, 1270000L, "112233", "Hello"),
  )
  let left = Session::open(base_deck, budget)
  defer left.close()
  let right = Session::open(base_deck, budget)
  defer right.close()
  let slide_part = right.slides[0].tree.part
  let obj_id = right.slides[0].objects[0].id
  let probe = @layout.TextProbe::new()
  defer probe.close()

  ignore(right.select(right.revision, slide_part, obj_id, "text", 0, 5))
  ignore(right.replace(right.revision, "World", probe, Map([])))
  ignore(right.select(right.revision, slide_part, obj_id, "object", 0, 0))
  ignore(
    right.edit_objects(right.revision, Fill(Some("ff0000")), probe, Map([])),
  )

  let diff = compare_pptx_session(left, right)
  assert_false(diff.is_truncated())
  assert_eq(diff.total(), 2)
  let page = diff.page(0, 10)
  assert_true(
    page.items.any(it => {
      it.kind == "text" &&
      it.details is Some(Object(d)) &&
      d.get("before") == Some(Json("Hello")) &&
      d.get("after") == Some(Json("World"))
    }),
  )
  assert_true(
    page.items.any(it => {
      it.kind == "style" &&
      it.details is Some(Object(d)) &&
      d.get("changedFields") is Some(Array(fields)) &&
      fields.contains(Json("fill"))
    }),
  )
}

///|
test "P35.4 unknown-origin and mismatched slide IDs emit slide-delete and slide-insert instead of page-number pairing" {
  let budget = @archive.Budget::default()
  let deck_a = p33_make_base_deck(
    p35_shape_xml("2", 127000L, 127000L, 2540000L, 1270000L, "112233", "Alpha"),
  )
  let deck_b = p33_make_base_deck(
    p35_shape_xml("2", 127000L, 127000L, 2540000L, 1270000L, "445566", "Beta"),
  )
  let left = Session::open(deck_a, budget)
  defer left.close()

  // Unknown-origin: even matching part + sldId must NOT be paired.
  let unknown = left.compare_pptx(deck_b, budget, same_origin=false)
  assert_eq(unknown.total(), 2)
  let u_items = unknown.page(0, 10).items
  assert_true(u_items.any(it => it.kind == "slide-delete"))
  assert_true(u_items.any(it => it.kind == "slide-insert"))

  // Same-origin with mismatched sldId on identical slide1.xml part must NOT be paired.
  let deck_mismatch = p35_replace_sld_id(deck_b, "256", "999")
  let mismatch = left.compare_pptx(deck_mismatch, budget, same_origin=true)
  assert_eq(mismatch.total(), 2)
  let m_items = mismatch.page(0, 10).items
  assert_true(m_items.any(it => it.kind == "slide-delete"))
  assert_true(m_items.any(it => it.kind == "slide-insert"))
}

///|
test "P35.4 unmatched object IDs emit delete and insert" {
  let budget = @archive.Budget::default()
  let deck_a = p33_make_base_deck(
    p35_shape_xml("2", 127000L, 127000L, 1270000L, 1270000L, "112233", "OnlyA"),
  )
  let deck_b = p33_make_base_deck(
    p35_shape_xml("9", 127000L, 127000L, 1270000L, 1270000L, "112233", "OnlyB"),
  )
  let left = Session::open(deck_a, budget)
  defer left.close()
  let right = Session::open(deck_b, budget)
  defer right.close()
  let left_obj_id = left.slides[0].objects[0].id
  let right_obj_id = right.slides[0].objects[0].id
  let diff = left.compare_pptx(deck_b, budget)
  assert_eq(diff.total(), 2)
  let items = diff.page(0, 10).items
  assert_true(
    items.any(it => {
      it.kind == "delete" &&
      it.leftAnchor is Some(Object(a)) &&
      a.get("objectId") == Some(Json(left_obj_id)) &&
      it.rightAnchor is None
    }),
  )
  assert_true(
    items.any(it => {
      it.kind == "insert" &&
      it.leftAnchor is None &&
      it.rightAnchor is Some(Object(a)) &&
      a.get("objectId") == Some(Json(right_obj_id))
    }),
  )
}

///|
test "P35.4 budget truncation, pagination, and zero-write invariant" {
  let budget = @archive.Budget::default()
  let deck_a = p33_make_base_deck(
    p35_shape_xml("2", 0L, 0L, 1270000L, 635000L, "111111", "A1") +
    p35_shape_xml("3", 0L, 762000L, 1270000L, 635000L, "222222", "A2"),
  )
  let deck_b = p33_make_base_deck(
    p35_shape_xml("2", 127000L, 0L, 1270000L, 635000L, "aaaaaa", "B1") +
    p35_shape_xml("3", 127000L, 762000L, 1270000L, 635000L, "bbbbbb", "B2"),
  )
  let left = Session::open(deck_a, budget)
  defer left.close()
  let right = Session::open(deck_b, budget)
  defer right.close()
  let rev_l = left.revision
  let rev_r = right.revision
  let sel_l = left.selection
  let sel_r = right.selection
  let hist_l = left.history.length()
  let hist_r = right.history.length()
  let bytes_l = left.save(rev_l)
  let bytes_r = right.save(rev_r)

  // max_diffs truncation
  let capped_diffs = compare_pptx_session(
    left,
    right,
    diff_budget=PptxDiffBudget::new(max_objects=50, max_diffs=2),
  )
  assert_true(capped_diffs.is_truncated())
  assert_eq(capped_diffs.total(), 2)
  assert_false(capped_diffs.unrefined_ranges().is_empty())

  // max_objects truncation
  let capped_objs = compare_pptx_session(
    left,
    right,
    diff_budget=PptxDiffBudget::new(max_objects=1, max_diffs=50),
  )
  assert_true(capped_objs.is_truncated())
  assert_false(capped_objs.unrefined_ranges().is_empty())

  // Full diff pagination (shape 2: text+geometry+style=3, shape 3: text+geometry+style=3)
  let full = compare_pptx_session(left, right)
  assert_false(full.is_truncated())
  assert_eq(full.total(), 6)
  let p0 = full.page(0, 2)
  let p1 = full.page(2, 2)
  let p2 = full.page(4, 5)
  let p3 = full.page(100, 5)
  assert_eq(p0.items.length(), 2)
  assert_eq(p1.items.length(), 2)
  assert_eq(p2.items.length(), 2)
  assert_eq(p3.items.length(), 0)
  assert_eq(p3.offset, 6)
  assert_true(p0.items[0].id != p1.items[0].id)

  // Zero-write invariant on both sessions
  assert_eq(left.revision, rev_l)
  assert_eq(right.revision, rev_r)
  assert_true(left.selection == sel_l)
  assert_true(right.selection == sel_r)
  assert_eq(left.history.length(), hist_l)
  assert_eq(right.history.length(), hist_r)
  assert_eq(left.save(rev_l), bytes_l)
  assert_eq(right.save(rev_r), bytes_r)
}
