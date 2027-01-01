///|
/// Regression test ensuring `DocxWindowProjector`'s overlay-only fast path
/// keys off `physical_equal(prev_output, output)` so distinct outputs sharing
/// the same `doc_version` and line count always emit content updates.

///|
test "docx_projector_same_doc_version_same_line_count_does_not_hit_stale_overlay_fast_path" {
  let env = base_env()
  let spec = @docx.DocxPageViewSpec::default()
  let vp : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 0.0,
    width: spec.page_width,
    height: spec.page_height,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  let make_single = (txt : String) => {
    let style = body_style("Primary", 12.0)
    let blocks : Array[@docx.LayoutBlock] = [
      @docx.Paragraph(
        id=@base.NodeId::new(1UL),
        text=txt,
        style~,
        space_before=0.0,
        space_after=0.0,
        first_line_indent=0.0,
        keep_next=false,
        keep_lines=false,
        footnotes=[],
        floats=[],
        revision=1UL,
      ),
    ]
    try! @docx.DocxLayoutDoc::from_blocks(
      ReadOnlyArray::from_array(blocks),
      initial_section=@docx.SectionLayoutSpec::default(),
      doc_revision=1UL,
    )
  }
  let out_hello = @docx.DocxPaginator::new().paginate_cold(
    make_single("Hello"),
    env,
  )
  let out_world = @docx.DocxPaginator::new().paginate_cold(
    make_single("World"),
    env,
  )
  let refs : ReadOnlyArray[@scene.ResourceRef] = [
    @scene.ResourceRef::new(1UL, 1UL, @scene.FontFace),
  ]
  let projector = @docx.DocxWindowProjector::new(spec~)
  let player = @scene.ScenePlayer::new()
  for r in refs {
    player.register_resource(r)
  }
  let f1 = match projector.project_window(out_hello, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("hello projection failed: \{e}")
  }
  ignore(player.apply_scene_frame(f1))
  let f2 = match projector.project_window(out_world, vp, doc_version=1UL) {
    Ok(f) => f
    Err(e) => fail("world projection failed: \{e}")
  }
  assert_true(projector.last_visited_pages() > 0)
  assert_true(projector.last_built_content_nodes() > 0)
  ignore(player.apply_scene_frame(f2))
  assert_player_matches_full(
    player,
    projector,
    out_world,
    vp,
    1UL,
    [],
    refs,
    "r08_same_len_hello_world",
  )
}
