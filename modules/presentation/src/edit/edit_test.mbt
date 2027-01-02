///|
fn make_two_slide_state() -> (
  @model.PresentationState,
  @base.NodeId,
  @base.NodeId,
) raise @base.CoreError {
  let s1_id = @base.NodeId::new(256UL)
  let s2_id = @base.NodeId::new(257UL)
  let bounds = @model.ShapeBoundsEmu::new(x=0L, y=0L, cx=1000L, cy=500L)
  let s1_data = @model.SlideData::new(
    slide_id=s1_id,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([
      @model.ShapeModel::new(
        shape_id=2U,
        name="Title 1",
        kind=@model.TextBox,
        bounds_emu=bounds,
        paragraphs=ReadOnlyArray::from_array(["Slide 1 Title"]),
      ),
      @model.ShapeModel::new(
        shape_id=3U,
        name="Diagram 1",
        kind=@model.SmartArt(
          data_part=Some("ppt/diagrams/data1.xml"),
          drawing_part=Some("ppt/diagrams/drawing1.xml"),
        ),
        bounds_emu=bounds,
        paragraphs=ReadOnlyArray::from_array(["Node A"]),
      ),
      @model.ShapeModel::new(
        shape_id=4U,
        name="Picture 1",
        kind=@model.Picture(rel_id="rId2", target_part="ppt/media/image1.png"),
        bounds_emu=bounds,
      ),
    ]),
    rels=ReadOnlyArray::from_array([
      @model.SlideRelEntry::{
        id: "rId2",
        rel_type: "image",
        target_part: "ppt/media/image1.png",
        external: false,
      },
    ]),
    media_targets=ReadOnlyArray::from_array(["ppt/media/image1.png"]),
  )
  let s2_data = @model.SlideData::new(
    slide_id=s2_id,
    part_path="ppt/slides/slide2.xml",
    shapes=ReadOnlyArray::from_array([
      @model.ShapeModel::new(
        shape_id=2U,
        name="Title 1",
        kind=@model.TextBox,
        bounds_emu=bounds,
        paragraphs=ReadOnlyArray::from_array(["Slide 2 Title"]),
      ),
      @model.ShapeModel::new(
        shape_id=5U,
        name="Chart 1",
        kind=@model.Chart(
          rel_id="rId3",
          chart_part="ppt/charts/chart1.xml",
          embedded_xlsx_part=Some(
            "ppt/embeddings/Microsoft_Excel_Worksheet1.xlsx",
          ),
          external_link=false,
          cache=Some(@model.ChartCacheData::{
            title: "Sales",
            chart_type: "bar",
            categories: ReadOnlyArray::from_array([Some("Q1"), Some("Q2")]),
            series: ReadOnlyArray::from_array([
              @model.ChartSeriesCache::{
                name: "2027",
                formula_ref: "Sheet1!$B$2:$B$3",
                plot_type: "bar",
                values: ReadOnlyArray::from_array([Some(10.0), Some(20.0)]),
                x_values: ReadOnlyArray::from_array([]),
                color: Some(@model.ThemeScheme(slot="accent1")),
              },
            ]),
          }),
        ),
        bounds_emu=bounds,
      ),
      @model.ShapeModel::new(
        shape_id=4U,
        name="Picture 1",
        kind=@model.Picture(rel_id="rId2", target_part="ppt/media/image1.png"),
        bounds_emu=bounds,
      ),
    ]),
    rels=ReadOnlyArray::from_array([
      @model.SlideRelEntry::{
        id: "rId2",
        rel_type: "image",
        target_part: "ppt/media/image1.png",
        external: false,
      },
    ]),
    media_targets=ReadOnlyArray::from_array(["ppt/media/image1.png"]),
  )
  let theme = @model.ThemeModel::new(part_path="ppt/theme/theme1.xml", colors=[
    ("accent1", b'\x4f', b'\x81', b'\xbd'),
  ])
  let state = @model.PresentationState::new(
    slides=[
      @model.SlideSlot::new(
        slide_id=s1_id,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
        loaded=Some(s1_data),
      ),
      @model.SlideSlot::new(
        slide_id=s2_id,
        part_path="ppt/slides/slide2.xml",
        rel_id="rId2",
        loaded=Some(s2_data),
      ),
    ],
    theme~,
  )
  (state, s1_id, s2_id)
}

///|
test "PresentationSession isolates cross-slide edits, rejects SmartArt, and protects shared media" {
  let (baseline, s1_id, s2_id) = make_two_slide_state()
  let session = @edit.PresentationSession::new(
    doc_id=@base.DocumentId::new(1UL),
    origin_digest="test-origin",
    initial_state=baseline,
  )
  let base_id = session.snapshot().state_identity()
  let base_rev = session.snapshot().content_revision()
  // SmartArt direct edit must fail cleanly with zero version/content change.
  let smart_err = try {
    ignore(
      session.set_shape_text(s1_id, 3U, ReadOnlyArray::from_array(["Mutated"])),
    )
    None
  } catch {
    err => Some(err)
  }
  inspect(smart_err is Some(@base.UnsupportedConstruct(..)), content="true")
  inspect(session.snapshot().content_revision() == base_rev, content="true")
  inspect(session.snapshot().state_identity() == base_id, content="true")
  // Cross-slide same-name shape edit updates only Slide 2 shape 2.
  ignore(
    session.set_shape_text(
      s2_id,
      2U,
      ReadOnlyArray::from_array(["Slide 2 Updated"]),
    ),
  )
  assert_eq(
    session.state().slide_by_id(s1_id).unwrap().loaded
    .unwrap()
    .shape_by_id(2U)
    .unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide 1 Title"]),
  )
  assert_eq(
    session.state().slide_by_id(s2_id).unwrap().loaded
    .unwrap()
    .shape_by_id(2U)
    .unwrap().paragraphs,
    ReadOnlyArray::from_array(["Slide 2 Updated"]),
  )
  // Delete picture on Slide 1: shared media must stay intact.
  ignore(session.delete_shape(s1_id, 4U))
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="false",
  )
  // Delete picture on Slide 2: now no slide references it -> marked deleted.
  ignore(session.delete_shape(s2_id, 4U))
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="true",
  )
  // Undo restores Slide 2 picture and clears pending media deletion.
  ignore(session.undo())
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="false",
  )
  inspect(
    session.state().slide_by_id(s2_id).unwrap().loaded.unwrap().shape_by_id(4U)
    is Some(_),
    content="true",
  )
}

///|
test "PresentationSession unified embedded chart commit, candidate rebase, and replay verification" {
  let (baseline, s1_id, s2_id) = make_two_slide_state()
  let session = @edit.PresentationSession::new(
    doc_id=@base.DocumentId::new(2UL),
    origin_digest="test-origin",
    initial_state=baseline,
  )
  let base_id = session.snapshot().state_identity()
  ignore(session.set_theme_color("accent1", b'\x10', b'\x20', b'\x30'))
  // Candidate edit against base on Slide 1 shape 2 rebases cleanly past theme change.
  let (_, rebased) = session.apply_candidate_shape_text(
    expected_base=base_id,
    s1_id,
    2U,
    ReadOnlyArray::from_array(["Rebased Title"]),
  )
  inspect(rebased, content="true")
  // Commit embedded chart update atomically (cache + chart XML + xlsx override).
  let next_cache = @model.ChartCacheData::{
    title: "Sales",
    chart_type: "bar",
    categories: ReadOnlyArray::from_array([Some("Q1"), Some("Q2")]),
    series: ReadOnlyArray::from_array([
      @model.ChartSeriesCache::{
        name: "2027",
        formula_ref: "Sheet1!$B$2:$B$3",
        plot_type: "bar",
        values: ReadOnlyArray::from_array([Some(10.0), Some(99.0)]),
        x_values: ReadOnlyArray::from_array([]),
        color: Some(@model.ThemeScheme(slot="accent1")),
      },
    ]),
  }
  let chart_bytes = @utf8.encode("<c:chart/>")
  let xlsx_bytes = Bytes::from_array([0x50, 0x4b, 0x03, 0x04])
  ignore(
    session.commit_embedded_chart_updates(
      ReadOnlyArray::from_array([
        @edit.EmbeddedChartTargetUpdate::{
          slide_id: s2_id,
          shape_id: 5U,
          chart_part: "ppt/charts/chart1.xml",
          next_cache,
          chart_xml_bytes: chart_bytes,
        },
      ]),
      "ppt/embeddings/Microsoft_Excel_Worksheet1.xlsx",
      xlsx_bytes,
    ),
  )
  inspect(session.state().pending_part_overrides().length(), content="2")
  // Single undo reverts BOTH chart cache AND staged part overrides together!
  ignore(session.undo())
  inspect(session.state().pending_part_overrides().length(), content="0")
  inspect(
    session.state().slide_by_id(s2_id).unwrap().loaded
    .unwrap()
    .shape_by_id(5U)
    .unwrap().kind
    is @model.Chart(cache=Some({ series, .. }), ..) &&
    series[0].values[1] == Some(20.0),
    content="true",
  )
  // Redo restores both atomically.
  ignore(session.redo())
  inspect(session.state().pending_part_overrides().length(), content="2")
  // Deterministic replay matches head StateIdentity exactly.
  let log = session.export_tx_log()
  let expected_head = session.snapshot().state_identity()
  let (replayed, replayed_id) = @edit.PresentationSession::replay_and_verify(
    baseline,
    base_id,
    log,
    expected_head_id=expected_head,
  )
  inspect(replayed_id == expected_head, content="true")
  inspect(replayed.pending_part_overrides().length(), content="2")
  // Atomic batch rolls back entirely if any op fails (SmartArt edit).
  let before_batch_id = session.snapshot().state_identity()
  let batch_err = try {
    ignore(
      session.apply_atomic_batch(
        ReadOnlyArray::from_array([
          @edit.SetThemeColor(slot="accent2", r=b'\xff', g=b'\x00', b=b'\x00'),
          @edit.SetShapeText(
            slide_id=s1_id,
            shape_id=3U,
            paragraphs=ReadOnlyArray::from_array(["Bad"]),
          ),
        ]),
      ),
    )
    None
  } catch {
    err => Some(err)
  }
  inspect(batch_err is Some(@base.UnsupportedConstruct(..)), content="true")
  inspect(
    session.snapshot().state_identity() == before_batch_id,
    content="true",
  )
  inspect(session.state().theme().color("accent2") is None, content="true")
}

///|
test "P0-1: apply_atomic_batch requires EditStructure for DeleteShape, defends loaded refs, and deletes shared media in-session" {
  let (baseline, s1_id, s2_id) = make_two_slide_state()
  let session = @edit.PresentationSession::new(
    doc_id=@base.DocumentId::new(10UL),
    origin_digest="test-origin",
    initial_state=baseline,
  )
  // Batch containing DeleteShape must reject EditContent-only permissions!
  let content_only = @base.PermissionSet::none().grant(
    @base.Permission::EditContent,
  )
  let perm_err = try {
    ignore(
      session.apply_atomic_batch(
        ReadOnlyArray::from_array([
          @edit.DeleteShape(
            slide_id=s1_id,
            shape_id=4U,
            other_media_ref_count=Some(0),
          ),
        ]),
        permissions=content_only,
      ),
    )
    None
  } catch {
    err => Some(err)
  }
  inspect(perm_err is Some(@base.PermissionDenied(..)), content="true")
  // Direct delete_shape with caller-supplied Some(0) MUST NOT delete media still referenced by loaded Slide 2.
  ignore(session.delete_shape(s1_id, 4U, other_media_ref_count=Some(0)))
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="false",
  )
  ignore(session.undo())
  // Atomic batch deleting both pictures sharing image1.png keeps media on step 1 and marks deleted on step 2.
  ignore(
    session.apply_atomic_batch(
      ReadOnlyArray::from_array([
        @edit.DeleteShape(
          slide_id=s1_id,
          shape_id=4U,
          other_media_ref_count=Some(0),
        ),
        @edit.DeleteShape(
          slide_id=s2_id,
          shape_id=4U,
          other_media_ref_count=Some(0),
        ),
      ]),
    ),
  )
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="true",
  )
  ignore(session.undo())
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="false",
  )
}

///|
test "P0-1 & P0-4 & P0-5: bg/sp media rels, duplicate shape_id rejection, mce fallback guard, and lazy hydrate replay" {
  let s1_id = @base.NodeId::new(256UL)
  let s2_id = @base.NodeId::new(257UL)
  let bounds = @model.ShapeBoundsEmu::new(x=0L, y=0L, cx=1000L, cy=500L)
  // Slide 1 has pic shape 4 referencing rId2 -> image1.png AND a second rel rId9 (<p:bg>) referencing image1.png,
  // plus duplicate shape_id 77U and an mc:Choice/mc:Fallback shape 88U.
  let s1_data = @model.SlideData::new(
    slide_id=s1_id,
    part_path="ppt/slides/slide1.xml",
    shapes=ReadOnlyArray::from_array([
      @model.ShapeModel::new(
        shape_id=4U,
        name="Pic",
        kind=@model.Picture(rel_id="rId2", target_part="ppt/media/image1.png"),
        bounds_emu=bounds,
      ),
      @model.ShapeModel::new(
        shape_id=77U,
        name="Dup A",
        kind=@model.TextBox,
        bounds_emu=bounds,
        paragraphs=ReadOnlyArray::from_array(["A"]),
      ),
      @model.ShapeModel::new(
        shape_id=77U,
        name="Dup B",
        kind=@model.TextBox,
        bounds_emu=bounds,
        paragraphs=ReadOnlyArray::from_array(["B"]),
      ),
      @model.ShapeModel::new(
        shape_id=88U,
        name="MceShape",
        kind=@model.TextBox,
        bounds_emu=bounds,
        paragraphs=ReadOnlyArray::from_array(["Choice"]),
        has_mce_fallback=true,
      ),
    ]),
    rels=ReadOnlyArray::from_array([
      @model.SlideRelEntry::{
        id: "rId2",
        rel_type: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
        target_part: "ppt/media/image1.png",
        external: false,
      },
      @model.SlideRelEntry::{
        id: "rId9",
        rel_type: "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image",
        target_part: "ppt/media/image1.png",
        external: false,
      },
    ]),
    media_targets=ReadOnlyArray::from_array(["ppt/media/image1.png"]),
  )
  // Start with BOTH slides unloaded to test lazy hydrate + replay_and_verify.
  let theme = @model.ThemeModel::new(part_path="ppt/theme/theme1.xml")
  let initial = @model.PresentationState::new(
    slides=[
      @model.SlideSlot::new(
        slide_id=s1_id,
        part_path="ppt/slides/slide1.xml",
        rel_id="rId1",
      ),
      @model.SlideSlot::new(
        slide_id=s2_id,
        part_path="ppt/slides/slide2.xml",
        rel_id="rId2",
      ),
    ],
    theme~,
  )
  let session = @edit.PresentationSession::new(
    doc_id=@base.DocumentId::new(11UL),
    origin_digest="lazy-origin",
    initial_state=initial,
  )
  session.hydrate_slide(s1_id, s1_data)
  // Deleting pic 4 must keep image1.png alive because rId9 (<p:bg>) still targets image1.png!
  ignore(session.delete_shape(s1_id, 4U, other_media_ref_count=Some(0)))
  inspect(
    session.state().is_media_deleted("ppt/media/image1.png"),
    content="false",
  )
  // Duplicate shape_id 77U rejects both set_shape_text and delete_shape cleanly.
  let dup_edit_err = try {
    ignore(session.set_shape_text(s1_id, 77U, ReadOnlyArray::from_array(["X"])))
    None
  } catch {
    err => Some(err)
  }
  inspect(dup_edit_err is Some(@base.InvalidTarget(..)), content="true")
  let dup_del_err = try {
    ignore(session.delete_shape(s1_id, 77U))
    None
  } catch {
    err => Some(err)
  }
  inspect(dup_del_err is Some(@base.InvalidTarget(..)), content="true")
  // mc:Choice with mc:Fallback rejects mutation and deletion cleanly.
  let mce_edit_err = try {
    ignore(session.set_shape_text(s1_id, 88U, ReadOnlyArray::from_array(["X"])))
    None
  } catch {
    err => Some(err)
  }
  inspect(mce_edit_err is Some(@base.UnsupportedConstruct(..)), content="true")
  let mce_del_err = try {
    ignore(session.delete_shape(s1_id, 88U))
    None
  } catch {
    err => Some(err)
  }
  inspect(mce_del_err is Some(@base.UnsupportedConstruct(..)), content="true")
  // Lazy replay_and_verify using hydrated baseline_state() + baseline_identity() succeeds deterministically!
  let log = session.export_tx_log()
  let expected_head = session.snapshot().state_identity()
  let (_, replayed_id) = @edit.PresentationSession::replay_and_verify(
    session.baseline_state(),
    session.baseline_identity(),
    log,
    expected_head_id=expected_head,
  )
  inspect(replayed_id == expected_head, content="true")
}
