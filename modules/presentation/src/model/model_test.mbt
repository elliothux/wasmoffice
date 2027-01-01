///|
test "PresentationState persistent sharing handles 300+ slides without truncation" {
  let slides : Array[@model.SlideSlot] = []
  for i in 0..<300 {
    let n = i + 1
    slides.push(
      @model.SlideSlot::new(
        slide_id=@base.NodeId::new((256 + i).to_uint64()),
        part_path="ppt/slides/slide\{n}.xml",
        rel_id="rId\{n}",
      ),
    )
  }
  let theme = @model.ThemeModel::new(
    part_path="ppt/theme/theme1.xml",
    colors=[
      ("accent1", b'\x11', b'\x22', b'\x33'),
      ("bg1", b'\xff', b'\xff', b'\xff'),
    ],
    major_font="Calibri Light",
    minor_font="Calibri",
  )
  let state0 = @model.PresentationState::new(slides~, theme~)
  inspect(state0.slide_count(), content="300")
  assert_eq(state0.theme().color("lt1"), Some((b'\xff', b'\xff', b'\xff')))
  assert_eq(state0.theme().color("bg1"), Some((b'\xff', b'\xff', b'\xff')))
  let last_id = @base.NodeId::new(555UL)
  let last_slot = state0.slide_by_id(last_id).unwrap()
  let shape = @model.ShapeModel::new(
    shape_id=2U,
    name="Title 1",
    kind=@model.TextBox,
    bounds_emu=@model.ShapeBoundsEmu::new(x=0L, y=0L, cx=1000L, cy=500L),
    paragraphs=ReadOnlyArray::from_array(["Old Title"]),
  )
  let data = @model.SlideData::new(
    slide_id=last_id,
    part_path=last_slot.part_path,
    shapes=ReadOnlyArray::from_array([shape]),
  )
  let state1 = state0.replace_slide_slot(
    last_slot.with_loaded(data, dirty=true),
    content_rev=state0.content_rev().next(),
  )
  inspect(state0.has_dirty_slides(), content="false")
  inspect(state0.slide_by_id(last_id).unwrap().loaded is None, content="true")
  inspect(state1.dirty_slide_count(), content="1")
  inspect(state1.dirty_slide_ids().length(), content="1")
  inspect(state1.slide_at(0).unwrap().dirty, content="false")
  inspect(state1.slide_at(299).unwrap().dirty, content="true")
}

///|
test "ThemeModel color updates are immutable and resolve aliases" {
  let t0 = @model.ThemeModel::new(part_path="ppt/theme/theme1.xml", colors=[
    ("accent1", b'\x4f', b'\x81', b'\xbd'),
  ])
  let t1 = t0.with_color("accent1", b'\xaa', b'\xbb', b'\xcc')
  assert_eq(t0.color("accent1"), Some((b'\x4f', b'\x81', b'\xbd')))
  assert_eq(t1.color("accent1"), Some((b'\xaa', b'\xbb', b'\xcc')))
  inspect(t1.dirty, content="true")
  inspect(t1.is_slot_dirty("accent1"), content="true")
  inspect(t1.is_slot_dirty("dk1"), content="false")
  inspect(t1.revision, content="1")
  assert_eq(
    t1.resolve_color(@model.ThemeScheme(slot="accent1")),
    Some((b'\xaa', b'\xbb', b'\xcc', b'\xff')),
  )
}

///|
test "PresentationState pending_part_overrides is case-insensitive and preserves canonical casing" {
  let theme = @model.ThemeModel::new(part_path="ppt/theme/theme1.xml")
  let state0 = @model.PresentationState::new(slides=[], theme~)
  let b1 = Bytes::from_array([0x01, 0x02])
  let b2 = Bytes::from_array([0x03, 0x04])
  let state1 = state0.with_part_override("ppt/embeddings/Book1.xlsx", b1)
  assert_eq(state1.pending_part_override("PPT/EMBEDDINGS/book1.XLSX"), Some(b1))
  let state2 = state1.with_part_override("ppt/embeddings/book1.xlsx", b2)
  assert_eq(state2.pending_part_overrides().length(), 1)
  assert_eq(state2.pending_part_overrides()[0].0, "ppt/embeddings/Book1.xlsx")
  assert_eq(state2.pending_part_overrides()[0].1, b2)
}
