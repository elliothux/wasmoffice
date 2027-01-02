///|
/// P58.8C view projection tests for `wasmoffice/view/pptx`:
/// - Shape bounds edit emits minimal delta with incremental vs cold parity
/// - Picture crop and opacity emit balanced `Layer`/`ClipRect`/`Restore` at `z_order == 10`
///   with contiguous IDs, full `xfrm` frame preserved, and zero sibling alpha bleed
/// - `<a:tbl>` table grid, spans/merges, cell fill/stroke/text, single-cell edit delta parity

///|
test "P58.8C view: bounds, picture crop/opacity Style(fill_alpha), and table projection match cold reset" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(1UL)
  let table : @pmodel.TableModel = {
    col_widths_emu: ReadOnlyArray::from_array([1270000L, 2540000L]),
    rows: ReadOnlyArray::from_array([
      {
        height_emu: 381000L,
        cells: ReadOnlyArray::from_array([
          {
            paragraphs: ReadOnlyArray::from_array(["H1"]),
            fill: Some(@pmodel.ThemeScheme(slot="accent1")),
            grid_span: 2,
            row_span: 1,
            h_merge: false,
            v_merge: false,
          },
          {
            paragraphs: ReadOnlyArray::from_array([]),
            fill: None,
            grid_span: 1,
            row_span: 1,
            h_merge: true,
            v_merge: false,
          },
        ]),
      },
      {
        height_emu: 381000L,
        cells: ReadOnlyArray::from_array([
          {
            paragraphs: ReadOnlyArray::from_array(["A"]),
            fill: None,
            grid_span: 1,
            row_span: 1,
            h_merge: false,
            v_merge: false,
          },
          {
            paragraphs: ReadOnlyArray::from_array(["B"]),
            fill: Some(@pmodel.Rgb(r=b'\xEE', g=b'\xF2', b=b'\xFF', a=b'\xFF')),
            grid_span: 1,
            row_span: 1,
            h_merge: false,
            v_merge: false,
          },
        ]),
      },
    ]),
  }
  let base_shapes : Array[@pmodel.ShapeModel] = [
    @pmodel.ShapeModel::new(
      shape_id=1U,
      name="Box",
      kind=@pmodel.Rectangle,
      bounds_emu=make_emu_bounds(20L, 20L, 100L, 40L),
      fill=Some(@pmodel.Rgb(r=b'\xAA', g=b'\xBB', b=b'\xCC', a=b'\xFF')),
    ),
    @pmodel.ShapeModel::new(
      shape_id=2U,
      name="Pic",
      kind=@pmodel.Picture(rel_id="rId1", target_part="ppt/media/img.png"),
      bounds_emu=make_emu_bounds(20L, 80L, 200L, 100L),
      picture_style=Some(@pmodel.PictureStyle::default()),
    ),
    @pmodel.ShapeModel::new(
      shape_id=3U,
      name="Grid",
      kind=@pmodel.Rectangle,
      bounds_emu=make_emu_bounds(20L, 200L, 300L, 60L),
      table=Some(table),
    ),
  ]
  let slide1 = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array(base_shapes),
    revision=1UL,
  )
  let state1 = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide1),
      ),
    ],
    theme=make_theme(),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let f1 = match
    proj.project_slide_window(state1, 0, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("initial projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))
  assert_matches_full(
    player,
    proj,
    state1,
    0,
    env,
    vp,
    1UL,
    [],
    refs,
    "p58_8c_initial",
  )
  // Step 2: Move Box, crop+fade Pic (50% opacity), and edit table cell (1,1).
  let next_tbl = table.with_cell_paragraphs(
    1,
    1,
    ReadOnlyArray::from_array(["B2"]),
  )
  let shapes2 : Array[@pmodel.ShapeModel] = [
    base_shapes[0].with_bounds(make_emu_bounds(60L, 30L, 120L, 50L)),
    base_shapes[1].with_picture_style({
      crop_l: 10000,
      crop_t: 20000,
      crop_r: 10000,
      crop_b: 0,
      opacity_pct: 50000,
    }),
    base_shapes[2].with_table(next_tbl),
  ]
  let slide2 = slide1.with_updates(shapes=ReadOnlyArray::from_array(shapes2))
  let slot2 = state1.slide_at(0).unwrap().with_loaded(slide2, dirty=true)
  let state2 = state1.replace_slide_slot(
    slot2,
    content_rev=@base.ContentRevision::new(1UL),
  )
  let f2 = match
    proj.project_slide_window(state2, 0, env, vp, doc_version=2UL) {
    Ok(f) => f
    Err(e) => fail("delta projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f2))
  assert_matches_full(
    player,
    proj,
    state2,
    0,
    env,
    vp,
    2UL,
    [],
    refs,
    "p58_8c_edited",
  )
  // Verify balanced Layer/Restore at z_order=10 with full xfrm frame and expanded crop rect.
  let nodes2 = player.snapshot_nodes_sorted()
  let mut saw_style = false
  let mut saw_layer = false
  let mut saw_expanded_fill = false
  let mut layer_id = 0UL
  let mut fill_id = 0UL
  let mut restore_id = 0UL
  for n in nodes2 {
    match n.op {
      @scene.Style(..) => saw_style = true
      @scene.Layer(opacity~, blend_mode=@scene.Normal, clip_bounds~) =>
        if opacity == 0.5 &&
          n.z_order == 10 &&
          clip_bounds == { x: 20.0, y: 80.0, w: 200.0, h: 100.0, } &&
          n.bounds == { x: 20.0, y: 80.0, w: 200.0, h: 100.0, } {
          saw_layer = true
          layer_id = n.id
        }
      @scene.FillRect(rect~, ..) =>
        if n.z_order == 10 &&
          n.bounds == { x: 20.0, y: 80.0, w: 200.0, h: 100.0, } &&
          rect == { x: -5.0, y: 55.0, w: 250.0, h: 125.0, } {
          saw_expanded_fill = true
          fill_id = n.id
        }
      @scene.Restore => if saw_layer && n.z_order == 10 { restore_id = n.id }
      _ => ()
    }
  }
  assert_true(!saw_style, msg="expected no unclosed Style node")
  assert_true(
    saw_layer,
    msg="expected Layer(opacity=0.5) at z_order=10 with full xfrm clip_bounds",
  )
  assert_true(
    saw_expanded_fill,
    msg="expected expanded srcRect FillRect clipped to full xfrm bounds",
  )
  assert_true(
    layer_id < fill_id && fill_id < restore_id && layer_id + 1UL == fill_id,
    msg="expected strictly increasing contiguous Layer -> FillRect -> Restore IDs",
  )
  // Step 3: Reset picture opacity & crop back to default -> Layer/Restore removed cleanly with parity!
  let shapes3 : Array[@pmodel.ShapeModel] = [
    shapes2[0],
    shapes2[1].with_picture_style(@pmodel.PictureStyle::default()),
    shapes2[2],
  ]
  let slide3 = slide2.with_updates(shapes=ReadOnlyArray::from_array(shapes3))
  let slot3 = state2.slide_at(0).unwrap().with_loaded(slide3, dirty=true)
  let state3 = state2.replace_slide_slot(
    slot3,
    content_rev=@base.ContentRevision::new(2UL),
  )
  let f3 = match
    proj.project_slide_window(state3, 0, env, vp, doc_version=3UL) {
    Ok(f) => f
    Err(e) => fail("reset opacity delta failed: \{e}")
  }
  ignore(player.apply_scene_frame(f3))
  assert_matches_full(
    player,
    proj,
    state3,
    0,
    env,
    vp,
    3UL,
    [],
    refs,
    "p58_8c_reset_opacity",
  )
  let mut scope_after_reset = false
  for n in player.snapshot_nodes_sorted() {
    if n.op is @scene.Layer(..) ||
      n.op is @scene.ClipRect(..) ||
      n.op is @scene.Style(..) ||
      n.op is @scene.Restore {
      scope_after_reset = true
    }
  }
  assert_true(
    !scope_after_reset,
    msg="expected Layer/ClipRect/Style/Restore removed at default style",
  )
}

///|
test "P58.8C view: translucent and cropped pictures isolate opacity strictly from opaque siblings" {
  let (env, refs) = make_pptx_test_font_env()
  let vp = default_pptx_vp()
  let sid = @base.NodeId::new(10UL)
  let pic0_rect : @scene.Rect = { x: 20.0, y: 20.0, w: 180.0, h: 90.0, }
  let pic2_rect : @scene.Rect = { x: 20.0, y: 220.0, w: 180.0, h: 90.0, }
  let shapes : Array[@pmodel.ShapeModel] = [
    // Shape 0: translucent + cropped picture placed BEFORE opaque sibling!
    @pmodel.ShapeModel::new(
      shape_id=1U,
      name="HeroPic",
      kind=@pmodel.Picture(rel_id="rId1", target_part="ppt/media/hero.png"),
      bounds_emu=make_emu_bounds(20L, 20L, 180L, 90L),
      picture_style=Some({
        crop_l: 10000,
        crop_t: 0,
        crop_r: 0,
        crop_b: 0,
        opacity_pct: 55000,
      }),
    ),
    // Shape 1: opaque sibling rectangle + text.
    @pmodel.ShapeModel::new(
      shape_id=2U,
      name="OpaqueCard",
      kind=@pmodel.TextBox,
      bounds_emu=make_emu_bounds(240L, 20L, 200L, 90L),
      fill=Some(@pmodel.Rgb(r=b'\x22', g=b'\x44', b=b'\x66', a=b'\xFF')),
      stroke=Some(@pmodel.Rgb(r=b'\x11', g=b'\x22', b=b'\x33', a=b'\xFF')),
      paragraphs=ReadOnlyArray::from_array(["SolidSibling"]),
    ),
    // Shape 2: opaque cropped-only picture (no Layer opacity needed, ClipRect + Restore).
    @pmodel.ShapeModel::new(
      shape_id=3U,
      name="CroppedOnly",
      kind=@pmodel.Picture(rel_id="rId2", target_part="ppt/media/crop.png"),
      bounds_emu=make_emu_bounds(20L, 220L, 180L, 90L),
      picture_style=Some({
        crop_l: 10000,
        crop_t: 0,
        crop_r: 0,
        crop_b: 0,
        opacity_pct: 100000,
      }),
    ),
  ]
  let slide = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array(shapes),
    revision=1UL,
  )
  let state = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let frame = match
    proj.project_slide_window(state, 0, env, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(frame))
  let sorted = player.snapshot_nodes_sorted()
  // Walk sorted nodes mirroring cpu_renderer.rs stack semantics.
  let stack : Array[Double] = []
  let mut cur_alpha = 1.0
  let mut sibling_fill_count = 0
  let mut sibling_stroke_count = 0
  let mut sibling_text_count = 0
  let pic0_ids : Array[UInt64] = []
  let pic2_ids : Array[UInt64] = []
  let mut saw_pic0_layer = false
  let mut saw_pic2_clip = false
  for n in sorted {
    let shape_ord = ((n.id >> 20) & 0xFFFFFUL).to_int()
    let sub_kind = (n.id >> 60) & 0xFUL
    assert_true(!(n.op is @scene.Style(..)), msg="must not emit Style op")
    if sub_kind != 0UL && shape_ord == 0 {
      assert_eq(n.z_order, 10, msg="pic0 nodes must share z_order 10")
      pic0_ids.push(n.id)
      if n.op is @scene.Layer(opacity~, blend_mode=@scene.Normal, clip_bounds~) {
        assert_eq(opacity, Float::from_double(0.55).to_double())
        assert_eq(clip_bounds, pic0_rect)
        saw_pic0_layer = true
      }
      if n.op is @scene.FillRect(rect~, ..) {
        assert_eq(n.bounds, pic0_rect)
        assert_eq(rect, { x: 0.0, y: 20.0, w: 200.0, h: 90.0, })
      }
      if n.op is @scene.StrokeRect(rect~, ..) {
        assert_eq(rect, pic0_rect)
      }
    }
    if sub_kind != 0UL && shape_ord == 2 {
      assert_eq(n.z_order, 10, msg="pic2 nodes must share z_order 10")
      pic2_ids.push(n.id)
      if n.op is @scene.ClipRect(rect~) {
        assert_eq(rect, pic2_rect)
        saw_pic2_clip = true
      }
      if n.op is @scene.FillRect(rect~, ..) {
        assert_eq(n.bounds, pic2_rect)
        assert_eq(rect, { x: 0.0, y: 220.0, w: 200.0, h: 90.0, })
      }
    }
    if sub_kind != 0UL && shape_ord == 1 {
      assert_eq(
        stack.length(),
        0,
        msg="opaque sibling must render outside any Layer/ClipRect",
      )
      assert_eq(cur_alpha, 1.0, msg="opaque sibling must keep 100% opacity")
      match n.op {
        @scene.FillRect(..) => sibling_fill_count += 1
        @scene.StrokeRect(..) => sibling_stroke_count += 1
        @scene.Glyphs(..) => sibling_text_count += 1
        _ => ()
      }
    }
    match n.op {
      @scene.Layer(opacity~, ..) => {
        stack.push(cur_alpha)
        cur_alpha = cur_alpha * opacity
      }
      @scene.ClipRect(..) => stack.push(cur_alpha)
      @scene.Restore => {
        assert_true(!stack.is_empty(), msg="unbalanced Restore")
        cur_alpha = stack.pop().unwrap()
      }
      _ => ()
    }
  }
  assert_eq(stack.length(), 0, msg="Layer/ClipRect stack must end balanced")
  assert_eq(cur_alpha, 1.0)
  assert_true(saw_pic0_layer, msg="expected Layer on translucent picture")
  assert_true(saw_pic2_clip, msg="expected ClipRect on cropped opaque picture")
  assert_eq(sibling_fill_count, 1)
  assert_eq(sibling_stroke_count, 1)
  assert_eq(sibling_text_count, 1)
  assert_true(
    pic0_ids.length() >= 4,
    msg="expected Layer+Fill+Stroke+...+Restore",
  )
  for i in 1..<pic0_ids.length() {
    assert_eq(
      pic0_ids[i],
      pic0_ids[i - 1] + 1UL,
      msg="pic0 IDs must be strictly increasing and contiguous",
    )
  }
  assert_true(
    pic2_ids.length() >= 4,
    msg="expected ClipRect+Fill+Stroke+...+Restore",
  )
  for i in 1..<pic2_ids.length() {
    assert_eq(
      pic2_ids[i],
      pic2_ids[i - 1] + 1UL,
      msg="pic2 IDs must be strictly increasing and contiguous",
    )
  }
}

///|
test "P58.8C view: Layer/ClipRect clip in screen coordinates across cold and incremental zoom/scroll" {
  let (env, refs) = make_pptx_test_font_env()
  let vp1 = default_pptx_vp()
  let vp2 : @scene.ViewportSpec = {
    scroll_x: 20.0,
    scroll_y: 80.0,
    width: 720.0,
    height: 540.0,
    zoom: 2.0,
    prefetch_margin: 0.0,
  }
  let sid = @base.NodeId::new(20UL)
  let pic0_doc : @scene.Rect = { x: 36.0, y: 96.0, w: 96.0, h: 96.0, }
  let pic1_doc : @scene.Rect = { x: 160.0, y: 96.0, w: 80.0, h: 64.0, }
  let pic0_scr = vp2.document_to_screen_rect(pic0_doc)
  let pic1_scr = vp2.document_to_screen_rect(pic1_doc)
  let shapes : Array[@pmodel.ShapeModel] = [
    @pmodel.ShapeModel::new(
      shape_id=4U,
      name="SharedPic",
      kind=@pmodel.Picture(rel_id="rId1", target_part="ppt/media/image1.png"),
      bounds_emu=make_emu_bounds(36L, 96L, 96L, 96L),
      picture_style=Some({
        crop_l: 10000,
        crop_t: 0,
        crop_r: 0,
        crop_b: 0,
        opacity_pct: 55000,
      }),
    ),
    @pmodel.ShapeModel::new(
      shape_id=5U,
      name="CropOnly",
      kind=@pmodel.Picture(rel_id="rId2", target_part="ppt/media/crop.png"),
      bounds_emu=make_emu_bounds(160L, 96L, 80L, 64L),
      picture_style=Some({
        crop_l: 10000,
        crop_t: 0,
        crop_r: 0,
        crop_b: 0,
        opacity_pct: 100000,
      }),
    ),
  ]
  let slide = @pmodel.SlideData::new(
    slide_id=sid,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array(shapes),
    revision=1UL,
  )
  let state = @pmodel.PresentationState::new(
    slides=[
      @pmodel.SlideSlot::new(
        slide_id=sid,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(slide),
      ),
    ],
    theme=make_theme(),
    slide_width_emu=9144000L,
    slide_height_emu=6858000L,
  )
  let proj = @pptx.PptxSlideProjector::new()
  let player = make_player(refs)
  let f1 = match
    proj.project_slide_window(state, 0, env, vp1, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("zoom1 projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))
  let f2 = match
    proj.project_slide_window(state, 0, env, vp2, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("zoom2 incremental projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f2))
  assert_matches_full(
    player,
    proj,
    state,
    0,
    env,
    vp2,
    1UL,
    [],
    refs,
    "p58_8c_zoom2_incremental",
  )
  let mut saw_layer = false
  let mut saw_clip = false
  let mut restore_count = 0
  for n in player.snapshot_nodes_sorted() {
    let shape_ord = ((n.id >> 20) & 0xFFFFFUL).to_int()
    match n.op {
      @scene.Layer(opacity~, blend_mode=@scene.Normal, clip_bounds~) => {
        assert_eq(shape_ord, 0)
        assert_eq(n.spatial_id, 0U)
        assert_eq(opacity, Float::from_double(0.55).to_double())
        assert_eq(clip_bounds, pic0_scr)
        assert_eq(n.bounds, pic0_scr)
        saw_layer = true
      }
      @scene.ClipRect(rect~) => {
        assert_eq(shape_ord, 1)
        assert_eq(n.spatial_id, 0U)
        assert_eq(rect, pic1_scr)
        assert_eq(n.bounds, pic1_scr)
        saw_clip = true
      }
      @scene.Restore => {
        assert_eq(n.spatial_id, 0U)
        if shape_ord == 0 {
          assert_eq(n.bounds, pic0_scr)
        } else {
          assert_eq(n.bounds, pic1_scr)
        }
        restore_count += 1
      }
      @scene.FillRect(..) | @scene.StrokeRect(..) | @scene.Glyphs(..) =>
        assert_eq(n.spatial_id, 1U)
      _ => ()
    }
  }
  assert_true(saw_layer, msg="expected screen-space Layer at zoom=2")
  assert_true(saw_clip, msg="expected screen-space ClipRect at zoom=2")
  assert_eq(restore_count, 2)
}
