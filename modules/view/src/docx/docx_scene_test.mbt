///|
fn make_scene_test_font_env() -> (
  @fonts.LayoutFontEnv,
  ReadOnlyArray[@scene.ResourceRef],
) {
  let latin_metrics = @fonts.FontFaceMetrics::new(
    face_id=1UL,
    version=1UL,
    family="BodyFont",
    weight=400,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 500, glyph_id_base=1U),
    default_advance_units=Some(500),
    covers_unmapped=false,
    glyph_id_salt=0U,
  )
  let alt_metrics = @fonts.FontFaceMetrics::new(
    face_id=2UL,
    version=3UL,
    family="AltFont",
    weight=700,
    italic=false,
    units_per_em=1000,
    ascent=800,
    descent=200,
    line_gap=0,
    languages=["en"],
    glyph_map=@fonts.glyph_range_map(0x20U, 0x7EU, 520, glyph_id_base=10U),
    default_advance_units=Some(520),
    covers_unmapped=false,
    glyph_id_salt=1U,
  )
  let env = @fonts.LayoutFontEnv::new(primary_family="BodyFont", faces=[
    latin_metrics, alt_metrics,
  ])
  let refs : ReadOnlyArray[@scene.ResourceRef] = [
    @scene.ResourceRef::new(1UL, 1UL, @scene.FontFace),
    @scene.ResourceRef::new(2UL, 3UL, @scene.FontFace),
  ]
  (env, refs)
}

///|
fn make_multi_page_doc(
  page_count : Int32,
  marker_page : Int32,
  marker_text : String,
  rev : UInt64,
  with_extras~ : Bool = false,
) -> @docx.DocxLayoutDoc raise @base.CoreError {
  let body_style : @text.TextStyle = {
    font_family: "BodyFont",
    font_size_pt: 12.0,
    weight: 400,
    italic: false,
    line_height_mult: 1.2,
    letter_spacing_pt: 0.0,
    tab_stop_pt: 36.0,
    base_direction: @text.Ltr,
  }
  let alt_style : @text.TextStyle = {
    font_family: "AltFont",
    font_size_pt: 12.0,
    weight: 700,
    italic: false,
    line_height_mult: 1.2,
    letter_spacing_pt: 0.0,
    tab_stop_pt: 36.0,
    base_direction: @text.Ltr,
  }
  let blocks : Array[@docx.LayoutBlock] = []
  let mut next_id = 1UL
  // Section body height = 792 - 72 - 72 = 648; space_after = 620 forces 1 paragraph per page cleanly.
  for p in 0..<page_count {
    let text = if p == marker_page {
      marker_text
    } else {
      "Page \{p + 1} content"
    }
    let footnotes : ReadOnlyArray[@docx.FootnoteDef] = if with_extras && p == 0 {
      [{ id: 10UL, text: "Footnote one", style: alt_style, revision: rev, }]
    } else {
      []
    }
    let floats : ReadOnlyArray[@docx.FloatDef] = if with_extras && p == 0 {
      [
        {
          id: 20UL,
          width: 60.0,
          height: 40.0,
          align_right: true,
          revision: rev,
        },
      ]
    } else {
      []
    }
    blocks.push(
      @docx.Paragraph(
        id=@base.NodeId::new(next_id),
        text~,
        style=body_style,
        space_before=0.0,
        space_after=620.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes~,
        floats~,
        revision=rev,
      ),
    )
    next_id += 1UL
    if with_extras && p == 0 {
      blocks.push(
        @docx.Table(
          id=@base.NodeId::new(next_id),
          header_rows=[
            {
              id: 1UL,
              cells: [
                {
                  text: "Col A",
                  style: alt_style,
                  revision: rev,
                  grid_span: 1,
                  v_merge: @docx.MergeNone,
                },
              ],
              revision: rev,
            },
          ],
          body_rows=[
            {
              id: 2UL,
              cells: [
                {
                  text: "Val 1",
                  style: body_style,
                  revision: rev,
                  grid_span: 1,
                  v_merge: @docx.MergeNone,
                },
              ],
              revision: rev,
            },
          ],
          col_widths=[120.0],
          row_padding=2.0,
          revision=rev,
        ),
      )
      next_id += 1UL
    }
  }
  @docx.DocxLayoutDoc::from_blocks(
    ReadOnlyArray::from_array(blocks),
    initial_section=@docx.SectionLayoutSpec::default(),
    doc_revision=rev,
  )
}

///|
fn register_all_refs(
  player : @scene.ScenePlayer,
  refs : ReadOnlyArray[@scene.ResourceRef],
) -> Unit {
  for r in refs {
    player.register_resource(r)
  }
}

///|
fn assert_player_matches_full(
  player : @scene.ScenePlayer,
  projector : @docx.DocxWindowProjector,
  output : @docx.PaginationOutput,
  viewport : @scene.ViewportSpec,
  doc_version : UInt64,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  refs : ReadOnlyArray[@scene.ResourceRef],
  label : String,
) -> Unit raise {
  let full_frame = match
    projector.project_full_window(output, viewport, doc_version~, overlays~) {
    Ok(f) => f
    Err(e) => fail("\{label}: full window failed: \{e}")
  }
  let full_player = @scene.ScenePlayer::new()
  register_all_refs(full_player, refs)
  match full_player.apply_scene_frame(full_frame) {
    @scene.Applied(..) => ()
    other => fail("\{label}: full replay failed: \{Repr(other)}")
  }
  assert_eq(
    player.snapshot_nodes_sorted(),
    full_player.snapshot_nodes_sorted(),
    msg="\{label}: nodes mismatch",
  )
  assert_eq(
    player.viewport(),
    full_player.viewport(),
    msg="\{label}: viewport mismatch",
  )
  assert_eq(
    player.overlays(),
    full_player.overlays(),
    msg="\{label}: overlays mismatch",
  )
}

///|
test "DOCX windowed projection: pan, jump, zoom, edit/undo, reverse scroll parity and zero-content overlays" {
  let (env, refs) = make_scene_test_font_env()
  let paginator = @docx.DocxPaginator::new()
  let doc_v1 = make_multi_page_doc(
    12,
    2,
    "Original marker",
    1UL,
    with_extras=true,
  )
  let out_v1 = paginator.paginate_cold(doc_v1, env)
  let doc_v2 = make_multi_page_doc(
    12,
    2,
    "Edited marker!",
    2UL,
    with_extras=true,
  )
  let out_v2 = paginator.paginate_incremental(doc_v2, env, {
    dirty_block_ids: [@base.NodeId::new(4UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let spec = @docx.DocxPageViewSpec::default()
  let stride = spec.page_height + spec.page_gap
  let projector = @docx.DocxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_all_refs(player, refs)
  let apply_step = (
    out : @docx.PaginationOutput,
    vp : @scene.ViewportSpec,
    ver : UInt64,
    ov : ReadOnlyArray[@scene.OverlayItem],
    label : String,
  ) => {
    let frame = match
      projector.project_window(out, vp, doc_version=ver, overlays=ov) {
      Ok(f) => f
      Err(e) => fail("\{label}: project_window failed: \{e}")
    }
    let wire = match @scene.encode_scene_frame(frame) {
      Ok(b) => b
      Err(e) => fail("\{label}: encode failed: \{e}")
    }
    let outcome = player.apply_wosc_bytes(wire)
    assert_player_matches_full(player, projector, out, vp, ver, ov, refs, label)
    outcome
  }
  let vp0 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 100.0,
  }
  // Initial Reset at page 0 (includes Table border, Float border, Footnote TextRule, and Glyphs!).
  match apply_step(out_v1, vp0, 1UL, [], "initial") {
    @scene.Applied(generation=1UL, overlay_only=false, ..) => ()
    other => fail("initial expected Applied, got \{Repr(other)}")
  }
  let init_nodes = player.snapshot_nodes_sorted()
  assert_true(
    init_nodes.any(n => n.op is @scene.TextRule(..)),
    msg="expected footnote TextRule",
  )
  assert_true(
    init_nodes.any(n => n.op is @scene.Glyphs(..)),
    msg="expected Glyphs draw op",
  )
  // Caret + Selection overlay update -> 0 content ops, 0 content bytes!
  let caret : @scene.OverlayItem = {
    kind: @scene.Caret,
    x: 80.0,
    y: 80.0,
    w: 1.0,
    h: 14.0,
    color: { r: b'\x00', g: b'\x00', b: b'\x00', a: b'\xFF', },
  }
  match apply_step(out_v1, vp0, 1UL, [caret], "caret_only") {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other => fail("caret_only expected zero content bytes, got \{Repr(other)}")
  }
  let sel : @scene.OverlayItem = {
    kind: @scene.Selection,
    x: 80.0,
    y: 80.0,
    w: 120.0,
    h: 14.0,
    color: { r: b'\x25', g: b'\x63', b: b'\xEB', a: b'\x30', },
  }
  match apply_step(out_v1, vp0, 1UL, [caret, sel], "selection_only") {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other =>
      fail("selection_only expected zero content bytes, got \{Repr(other)}")
  }
  // Pan down to page 2, verify edit, undo, jump to page 10, zoom, reverse scroll to page 0.
  let vp_pan : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: stride * 2.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 100.0,
  }
  ignore(apply_step(out_v1, vp_pan, 1UL, [], "pan_page2"))
  ignore(apply_step(out_v2, vp_pan, 2UL, [], "edit_page2"))
  ignore(apply_step(out_v1, vp_pan, 3UL, [], "undo_page2"))
  let vp_jump : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: stride * 10.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 100.0,
  }
  ignore(apply_step(out_v1, vp_jump, 3UL, [], "jump_page10"))
  assert_true(
    player.total_evicted_regions() > 0,
    msg="expected region evictions on jump",
  )
  let vp_zoom : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: stride * 10.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.5,
    prefetch_margin: 100.0,
  }
  ignore(apply_step(out_v1, vp_zoom, 3UL, [], "zoom_150"))
  ignore(apply_step(out_v1, vp0, 3UL, [], "reverse_scroll_page0"))
}

///|
test "DOCX 100x page scaling stays constant within WindowBudget and rejects single-page over budget" {
  let (env, refs) = make_scene_test_font_env()
  let paginator = @docx.DocxPaginator::new()
  let doc_20 = make_multi_page_doc(20, 0, "Marker 20", 1UL)
  let out_20 = paginator.paginate_cold(doc_20, env)
  let paginator_big = @docx.DocxPaginator::new()
  let doc_2000 = make_multi_page_doc(2000, 0, "Marker 2000", 1UL)
  let out_2000 = paginator_big.paginate_cold(doc_2000, env)
  assert_true(out_2000.page_count() >= out_20.page_count() * 100)
  let spec = @docx.DocxPageViewSpec::default()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 612.0,
    height: 700.0,
    zoom: 1.0,
    prefetch_margin: 100.0,
  }
  let budget : @scene.WindowBudget = {
    max_resident_nodes: 128,
    max_resident_resources: 4,
    max_resident_bytes: 65536,
    max_ops_per_frame: 256,
  }
  let proj_20 = @docx.DocxWindowProjector::new(spec~)
  let p_20 = @scene.ScenePlayer::new(budget~)
  register_all_refs(p_20, refs)
  let f_20 = match
    proj_20.project_window(out_20, vp, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("20p failed: \{e}")
  }
  ignore(p_20.apply_scene_frame(f_20))
  let proj_2000 = @docx.DocxWindowProjector::new(spec~)
  let p_2000 = @scene.ScenePlayer::new(budget~)
  register_all_refs(p_2000, refs)
  let f_2000 = match
    proj_2000.project_window(out_2000, vp, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("2000p failed: \{e}")
  }
  ignore(p_2000.apply_scene_frame(f_2000))
  // Constant window visitation, resident nodes, and resident resources across 100x pages!
  assert_eq(proj_20.last_visited_pages(), proj_2000.last_visited_pages())
  assert_eq(p_20.resident_node_count(), p_2000.resident_node_count())
  assert_eq(p_20.resident_resource_count(), p_2000.resident_resource_count())
  // Jump to page 1500 and reverse scroll back to page 0 -> eviction + reload verified!
  let stride = spec.page_height + spec.page_gap
  let vp_far : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: stride * 1500.0,
    width: 612.0,
    height: 700.0,
    zoom: 1.0,
    prefetch_margin: 100.0,
  }
  let f_far = match
    proj_2000.project_window(out_2000, vp_far, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("2000p far jump failed: \{e}")
  }
  match p_2000.apply_scene_frame(f_far) {
    @scene.Applied(evicted_nodes~, ..) =>
      assert_true(evicted_nodes > 0, msg="expected evictions on jump to p1500")
    other => fail("expected Applied, got \{Repr(other)}")
  }
  // Interior page (1500) sees prefetch tail of page 1499 + page 1500 (2 pages, 6 nodes),
  // matching a small doc's interior page — constant w.r.t. total page count 20 vs 2000.
  assert_eq(proj_2000.last_visited_pages(), 2)
  assert_eq(p_2000.resident_node_count(), 6)
  assert_eq(p_2000.resident_resource_count(), 1)
  let vp_interior_20 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: stride * 10.0,
    width: 612.0,
    height: 700.0,
    zoom: 1.0,
    prefetch_margin: 100.0,
  }
  let f_int_20 = match
    proj_20.project_window(out_20, vp_interior_20, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("20p interior jump failed: \{e}")
  }
  ignore(p_20.apply_scene_frame(f_int_20))
  assert_eq(proj_20.last_visited_pages(), proj_2000.last_visited_pages())
  assert_eq(p_20.resident_node_count(), p_2000.resident_node_count())
  assert_eq(p_20.resident_resource_count(), p_2000.resident_resource_count())
  let f_back_20 = match
    proj_20.project_window(out_20, vp, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("20p reverse scroll failed: \{e}")
  }
  ignore(p_20.apply_scene_frame(f_back_20))
  let f_back = match
    proj_2000.project_window(out_2000, vp, doc_version=1UL, budget~) {
    Ok(f) => f
    Err(e) => fail("2000p reverse scroll failed: \{e}")
  }
  ignore(p_2000.apply_scene_frame(f_back))
  assert_player_matches_full(
    p_2000,
    proj_2000,
    out_2000,
    vp,
    1UL,
    [],
    refs,
    "2000p_reverse_scroll",
  )
  // Single-page over budget must fail explicitly (no silent missing nodes/images).
  let tiny_node_budget : @scene.WindowBudget = {
    max_resident_nodes: 2,
    max_resident_resources: 4,
    max_resident_bytes: 65536,
    max_ops_per_frame: 256,
  }
  match
    proj_20.project_window(out_20, vp, doc_version=1UL, budget=tiny_node_budget) {
    Err(msg) =>
      assert_true(
        msg.has_prefix("single_page_over_budget:"),
        msg="unexpected error: \{msg}",
      )
    Ok(_) => fail("expected single_page_over_budget error")
  }
  let extra_doc = make_multi_page_doc(
    1,
    0,
    "Header text",
    1UL,
    with_extras=true,
  )
  let extra_out = paginator.paginate_cold(extra_doc, env)
  let tiny_res_budget : @scene.WindowBudget = {
    max_resident_nodes: 256,
    max_resident_resources: 1,
    max_resident_bytes: 65536,
    max_ops_per_frame: 256,
  }
  match
    proj_20.project_window(
      extra_out,
      vp,
      doc_version=1UL,
      budget=tiny_res_budget,
    ) {
    Err(msg) =>
      assert_true(
        msg.has_prefix("single_page_over_budget:"),
        msg="unexpected error: \{msg}",
      )
    Ok(_) => fail("expected single_page_over_budget resource error")
  }
}

///|
fn find_spatial_matrix(
  frame : @scene.SceneFrame,
  spatial_id : UInt32,
) -> @scene.Mat2D? {
  let mut found : @scene.Mat2D? = None
  for op in frame.ops() {
    match op {
      @scene.UpsertSpatial(spatial_id=id, matrix~) if id == spatial_id =>
        found = Some(matrix)
      _ => ()
    }
  }
  found
}

///|
fn transform_rect_by_mat(m : @scene.Mat2D, r : @scene.Rect) -> @scene.Rect {
  {
    x: m.a * r.x + m.c * r.y + m.e,
    y: m.b * r.x + m.d * r.y + m.f,
    w: m.a * r.w,
    h: m.d * r.h,
  }
}

///|
fn assert_rect_within_viewport(
  r : @scene.Rect,
  vp : @scene.ViewportSpec,
  label : String,
) -> Unit raise {
  assert_true(
    r.x >= 0.0 && r.y >= 0.0 && r.x + r.w <= vp.width && r.y + r.h <= vp.height,
    msg="\{label}: rect \{Repr(r)} outside viewport [0..\{vp.width}, 0..\{vp.height}]",
  )
}

///|
test "DOCX viewport spatial transform maps Page 2 scroll, pan, zoom, overlays, and reverse scroll into screen coords" {
  let (env, refs) = make_scene_test_font_env()
  let paginator = @docx.DocxPaginator::new()
  let doc = make_multi_page_doc(4, 1, "Page 2 marker", 1UL)
  let out = paginator.paginate_cold(doc, env)
  let spec = @docx.DocxPageViewSpec::default()
  let projector = @docx.DocxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_all_refs(player, refs)
  let caret_doc : @scene.OverlayItem = {
    kind: @scene.Caret,
    x: 72.0,
    y: 880.0,
    w: 1.0,
    h: 14.0,
    color: { r: b'\x00', g: b'\x00', b: b'\x00', a: b'\xFF', },
  }
  let sel_doc : @scene.OverlayItem = {
    kind: @scene.Selection,
    x: 72.0,
    y: 880.0,
    w: 120.0,
    h: 14.0,
    color: { r: b'\x25', g: b'\x63', b: b'\xEB', a: b'\x30', },
  }
  let step = (
    vp : @scene.ViewportSpec,
    ov : ReadOnlyArray[@scene.OverlayItem],
    label : String,
  ) => {
    let frame = match
      projector.project_window(out, vp, doc_version=1UL, overlays=ov) {
      Ok(f) => f
      Err(e) => fail("\{label}: project_window failed: \{e}")
    }
    let outcome = player.apply_scene_frame(frame)
    assert_player_matches_full(player, projector, out, vp, 1UL, ov, refs, label)
    (frame, outcome)
  }
  let vp0 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let (f0, _) = step(vp0, [], "initial_p1")
  assert_eq(find_spatial_matrix(f0, 1U), Some(vp0.to_spatial_matrix()))
  // Scroll down to Page 2 (scroll_y = 808.0).
  let vp_p2 : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 808.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let (f_p2, _) = step(vp_p2, [], "scroll_p2")
  let m_p2 = match find_spatial_matrix(f_p2, 1U) {
    Some(m) => m
    None => fail("scroll_p2: expected UpsertSpatial(1U)")
  }
  assert_eq(m_p2, vp_p2.to_spatial_matrix())
  let p2_nodes = player.snapshot_nodes_sorted()
  let mut saw_p2_bg = false
  let mut saw_p2_glyph = false
  for n in p2_nodes {
    if n.region_id == 2UL && n.z_order == 0 {
      saw_p2_bg = true
      let sr = transform_rect_by_mat(m_p2, n.bounds)
      assert_eq(sr, { x: 0.0, y: 0.0, w: 612.0, h: 792.0, })
      assert_rect_within_viewport(sr, vp_p2, "p2_bg")
    }
    if n.region_id == 2UL && n.op is @scene.Glyphs(..) {
      saw_p2_glyph = true
      let sr = transform_rect_by_mat(m_p2, n.bounds)
      assert_rect_within_viewport(sr, vp_p2, "p2_glyph")
    }
  }
  assert_true(saw_p2_bg, msg="expected Page 2 background node")
  assert_true(saw_p2_glyph, msg="expected Page 2 glyph node")
  // Overlay-only update on Page 2 emits 0 content ops/bytes and lands on screen.
  let (_, ov_out) = step(vp_p2, [caret_doc, sel_doc], "p2_overlays")
  match ov_out {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other => fail("p2_overlays expected overlay_only, got \{Repr(other)}")
  }
  let p2_ovs = player.overlays()
  assert_eq(p2_ovs.length(), 2)
  assert_eq(p2_ovs[0].y, 72.0)
  assert_rect_within_viewport(
    { x: p2_ovs[0].x, y: p2_ovs[0].y, w: p2_ovs[0].w, h: p2_ovs[0].h, },
    vp_p2,
    "p2_caret",
  )
  assert_rect_within_viewport(
    { x: p2_ovs[1].x, y: p2_ovs[1].y, w: p2_ovs[1].w, h: p2_ovs[1].h, },
    vp_p2,
    "p2_sel",
  )
  // Horizontal pan + non-integer zoom 1.25 on Page 2.
  let vp_pan_zoom : @scene.ViewportSpec = {
    scroll_x: 40.0,
    scroll_y: 808.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.25,
    prefetch_margin: 0.0,
  }
  let (f_pz, _) = step(vp_pan_zoom, [caret_doc, sel_doc], "p2_pan_zoom")
  let m_pz = match find_spatial_matrix(f_pz, 1U) {
    Some(m) => m
    None => fail("p2_pan_zoom: expected UpsertSpatial(1U)")
  }
  assert_eq(m_pz, vp_pan_zoom.to_spatial_matrix())
  assert_eq(m_pz, { a: 1.25, b: 0.0, c: 0.0, d: 1.25, e: -50.0, f: -1010.0, })
  let mut saw_pz_glyph = false
  for n in player.snapshot_nodes_sorted() {
    if n.region_id == 2UL && n.op is @scene.Glyphs(..) {
      saw_pz_glyph = true
      let sr = transform_rect_by_mat(m_pz, n.bounds)
      assert_rect_within_viewport(sr, vp_pan_zoom, "p2_pz_glyph")
    }
  }
  assert_true(saw_pz_glyph, msg="expected Page 2 glyph under pan+zoom")
  let pz_ovs = player.overlays()
  assert_eq(pz_ovs[0], {
    kind: @scene.Caret,
    x: 40.0,
    y: 90.0,
    w: 1.25,
    h: 17.5,
    color: caret_doc.color,
  })
  assert_eq(pz_ovs[1], {
    kind: @scene.Selection,
    x: 40.0,
    y: 90.0,
    w: 150.0,
    h: 17.5,
    color: sel_doc.color,
  })
  // Reverse scroll back to Page 1 updates spatials[1U] back to vp0.
  let (f_back, _) = step(vp0, [caret_doc], "reverse_p1")
  let m_back = match find_spatial_matrix(f_back, 1U) {
    Some(m) => m
    None => fail("reverse_p1: expected UpsertSpatial(1U)")
  }
  assert_eq(m_back, vp0.to_spatial_matrix())
  let mut saw_p1_bg = false
  for n in player.snapshot_nodes_sorted() {
    if n.region_id == 1UL && n.z_order == 0 {
      saw_p1_bg = true
      assert_eq(transform_rect_by_mat(m_back, n.bounds), {
        x: 0.0,
        y: 0.0,
        w: 612.0,
        h: 792.0,
      })
    }
  }
  assert_true(saw_p1_bg, msg="expected Page 1 background after reverse scroll")
  assert_eq(player.overlays()[0].y, 880.0)
}

///|
test "DOCX R08 overlay-only zero-content-rebuild fast path, failure safety, and invalidation" {
  let (env, refs) = make_scene_test_font_env()
  let paginator = @docx.DocxPaginator::new()
  let doc_v1 = make_multi_page_doc(10, 1, "Initial page 2", 1UL)
  let out_v1 = paginator.paginate_cold(doc_v1, env)
  let spec = @docx.DocxPageViewSpec::default()
  let stride = spec.page_height + spec.page_gap
  let projector = @docx.DocxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  register_all_refs(player, refs)
  let caret1 : @scene.OverlayItem = {
    kind: @scene.Caret,
    x: 80.0,
    y: stride + 60.0,
    w: 1.5,
    h: 16.0,
    color: { r: b'\x00', g: b'\x00', b: b'\x00', a: b'\xFF', },
  }
  let sel1 : @scene.OverlayItem = {
    kind: @scene.Selection,
    x: 80.0,
    y: stride + 60.0,
    w: 110.0,
    h: 16.0,
    color: { r: b'\x25', g: b'\x63', b: b'\xEB', a: b'\x30', },
  }
  // 1. project_overlays_only before any published window fails without advancing generation.
  assert_true(
    projector.project_overlays_only([caret1], doc_version=1UL) is Err(_),
  )
  assert_eq(projector.current_generation(), 0UL)
  let vp_p2 : @scene.ViewportSpec = {
    scroll_x: 20.0,
    scroll_y: stride,
    width: 612.0,
    height: 800.0,
    zoom: 1.25,
    prefetch_margin: 40.0,
  }
  let f0 = match projector.project_window(out_v1, vp_p2, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("initial project_window failed: \{e}")
  }
  assert_true(projector.last_visited_pages() > 0)
  assert_true(projector.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f0))
  let gen_after_init = projector.current_generation()
  // 2. Explicit project_overlays_only emits ONLY UpdateOverlay with zero content rebuild/bytes.
  let f_ov1 = match
    projector.project_overlays_only([caret1, sel1], doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("project_overlays_only failed: \{e}")
  }
  assert_eq(projector.last_visited_pages(), 0)
  assert_eq(projector.last_built_content_nodes(), 0)
  assert_eq(f_ov1.ops().length(), 1)
  assert_true(f_ov1.ops()[0] is @scene.UpdateOverlay(_))
  let wire1 = match @scene.encode_scene_frame(f_ov1) {
    Ok(b) => b
    Err(e) => fail("encode failed: \{e}")
  }
  match player.apply_wosc_bytes(wire1) {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other => fail("expected zero-content overlay apply, got \{Repr(other)}")
  }
  assert_player_matches_full(
    player,
    projector,
    out_v1,
    vp_p2,
    1UL,
    [caret1, sel1],
    refs,
    "r08_explicit_overlay",
  )
  // 3. Mismatched doc_version fails without advancing generation or overwriting overlays.
  let gen_before_err = projector.current_generation()
  assert_true(
    projector.project_overlays_only([caret1], doc_version=2UL) is Err(_),
  )
  assert_eq(projector.current_generation(), gen_before_err)
  // 4. Automatic overlay-only fast path inside project_window on caret drag.
  let caret2 : @scene.OverlayItem = { ..caret1, x: 140.0, }
  let f_ov2 = match
    projector.project_window(out_v1, vp_p2, doc_version=1UL, overlays=[caret2]) {
    Ok(f) => f
    Err(e) => fail("auto overlay fast path failed: \{e}")
  }
  assert_eq(projector.last_visited_pages(), 0)
  assert_eq(projector.last_built_content_nodes(), 0)
  assert_eq(f_ov2.ops().length(), 1)
  assert_true(f_ov2.ops()[0] is @scene.UpdateOverlay(_))
  let wire2 = match @scene.encode_scene_frame(f_ov2) {
    Ok(b) => b
    Err(e) => fail("encode failed: \{e}")
  }
  match player.apply_wosc_bytes(wire2) {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other => fail("expected auto zero-content overlay, got \{Repr(other)}")
  }
  assert_player_matches_full(
    player,
    projector,
    out_v1,
    vp_p2,
    1UL,
    [caret2],
    refs,
    "r08_auto_overlay",
  )
  // Identical overlay emits empty ops and still visits 0 pages / builds 0 nodes.
  let f_noop = match
    projector.project_window(out_v1, vp_p2, doc_version=1UL, overlays=[caret2]) {
    Ok(f) => f
    Err(e) => fail("noop overlay failed: \{e}")
  }
  assert_eq(projector.last_visited_pages(), 0)
  assert_eq(projector.last_built_content_nodes(), 0)
  assert_eq(f_noop.ops().length(), 0)
  ignore(player.apply_scene_frame(f_noop))
  // 5. Failed budget check in project_window does NOT advance generation or prev_window.
  let gen_before_bud_err = projector.current_generation()
  let tiny_budget : @scene.WindowBudget = {
    max_resident_nodes: 1,
    max_resident_resources: 4,
    max_resident_bytes: 65536,
    max_ops_per_frame: 256,
  }
  assert_true(
    projector.project_window(
      out_v1,
      vp_p2,
      doc_version=1UL,
      overlays=[caret1],
      budget=tiny_budget,
    )
    is Err(_),
  )
  assert_eq(projector.current_generation(), gen_before_bud_err)
  assert_true(gen_before_bud_err > gen_after_init)
  // 6. Scroll invalidates the fast path cleanly.
  let vp_scroll : @scene.ViewportSpec = { ..vp_p2, scroll_y: stride * 3.0, }
  let f_scroll = match
    projector.project_window(out_v1, vp_scroll, doc_version=1UL, overlays=[
      caret2,
    ]) {
    Ok(f) => f
    Err(e) => fail("scroll invalidation failed: \{e}")
  }
  assert_true(projector.last_visited_pages() > 0)
  assert_true(projector.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f_scroll))
  assert_player_matches_full(
    player,
    projector,
    out_v1,
    vp_scroll,
    1UL,
    [caret2],
    refs,
    "r08_scroll_invalidate",
  )
  // 7. Zoom invalidates the fast path cleanly.
  let vp_zoom : @scene.ViewportSpec = { ..vp_scroll, zoom: 1.5, }
  let f_zoom = match
    projector.project_window(out_v1, vp_zoom, doc_version=1UL, overlays=[caret2]) {
    Ok(f) => f
    Err(e) => fail("zoom invalidation failed: \{e}")
  }
  assert_true(projector.last_visited_pages() > 0)
  assert_true(projector.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f_zoom))
  assert_player_matches_full(
    player,
    projector,
    out_v1,
    vp_zoom,
    1UL,
    [caret2],
    refs,
    "r08_zoom_invalidate",
  )
  // 8. doc_version change invalidates the fast path cleanly.
  let doc_v2 = make_multi_page_doc(10, 1, "Edited page 2", 2UL)
  let out_v2 = paginator.paginate_incremental(doc_v2, env, {
    dirty_block_ids: [@base.NodeId::new(2UL)],
    env_changed: false,
    structural_change_from: None,
  })
  let f_ver = match
    projector.project_window(out_v2, vp_zoom, doc_version=2UL, overlays=[caret2]) {
    Ok(f) => f
    Err(e) => fail("doc_version invalidation failed: \{e}")
  }
  assert_true(projector.last_visited_pages() > 0)
  assert_true(projector.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f_ver))
  assert_player_matches_full(
    player,
    projector,
    out_v2,
    vp_zoom,
    2UL,
    [caret2],
    refs,
    "r08_doc_version_invalidate",
  )
  // 9. Layout output change at same doc_version also invalidates the fast path.
  let vp_p2_check = vp_p2
  let f_p2_v1 = match
    projector.project_window(out_v1, vp_p2_check, doc_version=2UL, overlays=[
      caret2,
    ]) {
    Ok(f) => f
    Err(e) => fail("p2 v1 failed: \{e}")
  }
  ignore(player.apply_scene_frame(f_p2_v1))
  let f_p2_v2 = match
    projector.project_window(out_v2, vp_p2_check, doc_version=2UL, overlays=[
      caret2,
    ]) {
    Ok(f) => f
    Err(e) => fail("p2 v2 same doc_version failed: \{e}")
  }
  assert_true(projector.last_visited_pages() > 0)
  assert_true(projector.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f_p2_v2))
  assert_player_matches_full(
    player,
    projector,
    out_v2,
    vp_p2_check,
    2UL,
    [caret2],
    refs,
    "r08_output_change_same_version",
  )
}
