///|
fn make_rgba(r : Byte, g : Byte, b : Byte, a : Byte) -> @scene.Rgba8 {
  { r, g, b, a, }
}

///|
fn sample_segs() -> ReadOnlyArray[@scene.PathSeg] {
  [
    @scene.Move(1.5, -2.25),
    @scene.Line(10.0, 20.0),
    @scene.Cubic(12.0, 18.0, 14.0, 22.0, 16.0, 20.0),
    @scene.Close,
  ]
}

///|
fn sample_stops() -> ReadOnlyArray[@scene.GradientStop] {
  [
    { offset: 0.0, color: make_rgba(b'\xFF', b'\x00', b'\x00', b'\xFF'), },
    { offset: 0.5, color: make_rgba(b'\x00', b'\xFF', b'\x00', b'\x80'), },
    { offset: 1.0, color: make_rgba(b'\x00', b'\x00', b'\xFF', b'\xFF'), },
  ]
}

///|
fn all_26_draw_ops() -> Array[@scene.DrawOp] {
  let rect : @scene.Rect = { x: 10.0, y: 20.0, w: 120.0, h: 48.0, }
  let red = make_rgba(b'\xE0', b'\x20', b'\x20', b'\xFF')
  let blue = make_rgba(b'\x20', b'\x40', b'\xE0', b'\xC0')
  let stops = sample_stops()
  let segs = sample_segs()
  [
    @scene.FillRect(rect~, color=red),
    @scene.GradientRect(
      rect~,
      x0=0.0,
      y0=0.0,
      x1=100.0,
      y1=50.0,
      has_clip_halfplane=true,
      stops~,
    ),
    @scene.RadialGradientRect(
      rect~,
      cx0=10.0,
      cy0=10.0,
      r0=2.0,
      cx1=20.0,
      cy1=20.0,
      r1=30.0,
      stops~,
    ),
    @scene.PatternRect(
      rect~,
      img_id=101UL,
      img_ver=3UL,
      tile_w=16.0,
      tile_h=16.0,
      sample_mode=@scene.Nearest,
    ),
    @scene.StrokeRect(
      rect~,
      stroke_w=1.5,
      color=blue,
      raster_mode=@scene.Coverage,
    ),
    @scene.Glyphs(
      face_id=7UL,
      face_ver=2UL,
      font_size=12.0,
      color=red,
      integer_snap=true,
      glyphs=[
        { glyph_id: 42U, x: -3.5, y: 14.0, },
        { glyph_id: 43U, x: 5.25, y: 14.0, },
      ],
    ),
    @scene.Image(rect~, img_id=102UL, img_ver=4UL, sample_mode=@scene.Linear),
    @scene.Path(is_stroke=true, even_odd=true, stroke_w=2.0, color=blue, segs~),
    @scene.Transform(
      matrix=@scene.Mat2D::scale(2.0, 2.0).multiply(
        @scene.Mat2D::translate(5.0, -3.0),
      ),
    ),
    @scene.ClipRect(rect~),
    @scene.Style(fill_alpha=0.5, stroke_alpha=0.75, blend_mode=@scene.SoftLight),
    @scene.PixelCenters(enabled=true),
    @scene.IntegerScreenGlyphs(enabled=false),
    @scene.Restore,
    @scene.ClipPath(even_odd=true, segs~),
    @scene.Layer(opacity=0.25, blend_mode=@scene.Multiply, clip_bounds=rect),
    @scene.Mask(mask_kind=@scene.Luminosity, mask_bounds=rect, prims=[
      @scene.Rect(0.0, 0.0, 50.0, 20.0, red),
      @scene.Radial(5.0, 5.0, 1.0, 10.0, 10.0, 12.0, stops),
      @scene.Path(false, blue, segs),
    ]),
    @scene.Tile(tile_id=999UL, rect~, rx=4U, ry=8U, color=red),
    @scene.ChartTile(chart_id=55UL, rect~, bars=[
      { x: 0.0, y: 10.0, w: 12.0, h: 30.0, color: red, },
      { x: 16.0, y: 4.0, w: 12.0, h: 36.0, color: blue, },
    ]),
    @scene.OutlinedPath(
      stroke_w=1.25,
      fill_color=red,
      stroke_color=blue,
      even_odd=false,
      segs~,
    ),
    @scene.DashedPath(
      stroke_w=1.0,
      color=blue,
      dash_offset=2.5,
      dashes=[4.0, 2.0, 1.0],
      segs~,
    ),
    @scene.RectangleDashedPath(
      rect~,
      stroke_w=0.75,
      color=red,
      dash_offset=1.0,
      dashes=[3.0, 3.0],
    ),
    @scene.TextRule(
      x0=10.0,
      y0=25.0,
      x1=110.0,
      y1=25.0,
      thickness=0.5,
      color=blue,
      integer_snap=true,
    ),
    @scene.ImageRow(x=0.0, y=0.0, item_w=24.0, item_h=24.0, gap=4.0, images=[
      (10UL, 1UL),
      (11UL, 2UL),
    ]),
    @scene.ImageFrame(
      x=2.0,
      y=3.0,
      w=64.0,
      h=48.0,
      border_w=1.0,
      border_color=blue,
      img_id=103UL,
      img_ver=1UL,
      sample_mode=@scene.Auto,
    ),
    @scene.BitmapGlyph(
      rect~,
      img_id=104UL,
      img_ver=5UL,
      color=red,
      integer_snap=false,
    ),
  ]
}

///|
fn patch_byte(src : Bytes, index : Int32, value : Byte) -> Bytes {
  let out : Array[Byte] = Array(capacity=src.length())
  for i in 0..<src.length() {
    out.push(if i == index { value } else { src[i] })
  }
  Bytes::from_array(out)
}

///|
fn patch_u32_le(src : Bytes, offset : Int32, value : UInt32) -> Bytes {
  let out : Array[Byte] = Array(capacity=src.length())
  for i in 0..<src.length() {
    out.push(src[i])
  }
  out[offset] = (value & 0xFFU).to_byte()
  out[offset + 1] = ((value >> 8) & 0xFFU).to_byte()
  out[offset + 2] = ((value >> 16) & 0xFFU).to_byte()
  out[offset + 3] = ((value >> 24) & 0xFFU).to_byte()
  Bytes::from_array(out)
}

///|
fn resign_crc(src : Bytes) -> Bytes {
  let payload_len = src.length() - @scene.WOSC_HEADER_BYTES
  let crc = @scene.crc32_ieee(src, @scene.WOSC_HEADER_BYTES, payload_len)
  patch_u32_le(src, 40, crc)
}

///|
fn make_basic_node(
  id : UInt64,
  region_id : UInt64,
  op : @scene.DrawOp,
  spatial_id~ : UInt32 = 0U,
  clip_id~ : UInt32 = 0U,
  style_id~ : UInt32 = 0U,
  z_order~ : Int32 = 0,
  resource_refs~ : ReadOnlyArray[@scene.ResourceRef] = [],
) -> @scene.DrawNode {
  {
    id,
    region_id,
    spatial_id,
    clip_id,
    style_id,
    z_order,
    bounds: { x: 0.0, y: 0.0, w: 100.0, h: 50.0, },
    resource_refs,
    op,
  }
}

///|
test "WOSC v2 roundtrips all 26 draw ops and verifies opcodes excluding 14" {
  let ops_list = all_26_draw_ops()
  assert_eq(ops_list.length(), 26)
  let seen_opcodes : Map[Byte, Bool] = Map([])
  let delta_ops : Array[@scene.SceneDeltaOp] = []
  delta_ops.push(
    @scene.SetViewport({
      scroll_x: 0.0,
      scroll_y: 12.5,
      width: 800.0,
      height: 600.0,
      zoom: 1.5,
      prefetch_margin: 100.0,
    }),
  )
  delta_ops.push(
    @scene.UpsertSpatial(
      spatial_id=1U,
      matrix=@scene.Mat2D::translate(4.0, 8.0),
    ),
  )
  delta_ops.push(
    @scene.UpsertClip(clip_id=1U, clip=@scene.Rect(0.0, 0.0, 50.0, 50.0)),
  )
  delta_ops.push(
    @scene.UpsertClip(clip_id=2U, clip=@scene.Path(true, sample_segs())),
  )
  delta_ops.push(
    @scene.UpsertClip(
      clip_id=3U,
      clip=@scene.GradientHalfPlane(0.0, 0.0, 10.0, 20.0, true),
    ),
  )
  delta_ops.push(
    @scene.UpsertStyle(style_id=1U, style={
      fill_alpha: 0.5,
      stroke_alpha: 1.0,
      blend_mode: @scene.Overlay,
      line_width: 1.5,
      miter_limit: 4.0,
      cap: b'\x01',
      join: b'\x02',
    }),
  )
  for i in 0..<ops_list.length() {
    let op = ops_list[i]
    let code = op.opcode()
    assert_true(code != b'\x0E', msg="opcode 14 must never be emitted")
    assert_true(code <= b'\x1A', msg="opcode must be <= 26")
    seen_opcodes[code] = true
    delta_ops.push(
      @scene.InsertNode(
        make_basic_node(
          (i + 1).to_uint64(),
          1UL,
          op,
          spatial_id=1U,
          clip_id=1U,
          style_id=1U,
          z_order=i,
        ),
      ),
    )
  }
  assert_eq(seen_opcodes.length(), 26)
  delta_ops.push(
    @scene.UpdateOverlay([
      {
        kind: @scene.Caret,
        x: 5.0,
        y: 10.0,
        w: 1.0,
        h: 14.0,
        color: make_rgba(b'\x00', b'\x00', b'\x00', b'\xFF'),
      },
      {
        kind: @scene.Selection,
        x: 5.0,
        y: 10.0,
        w: 60.0,
        h: 14.0,
        color: make_rgba(b'\x20', b'\x60', b'\xFF', b'\x40'),
      },
      {
        kind: @scene.DragGuide,
        x: 0.0,
        y: 25.0,
        w: 200.0,
        h: 1.0,
        color: make_rgba(b'\xFF', b'\x00', b'\x00', b'\x80'),
      },
    ]),
  )
  let frame = @scene.Reset(
    generation=1UL,
    doc_version=42UL,
    required_resources=[],
    ops=ReadOnlyArray::from_array(delta_ops),
  )
  let wire = match @scene.encode_scene_frame(frame) {
    Ok(b) => b
    Err(e) => fail("encode failed: \{e}")
  }
  assert_eq(wire[0], b'\x57')
  assert_eq(wire[1], b'\x4F')
  assert_eq(wire[2], b'\x53')
  assert_eq(wire[3], b'\x43')
  let decoded = match @scene.decode_scene_frame(wire) {
    Ok(f) => f
    Err(e) => fail("decode failed: \{e}")
  }
  assert_eq(decoded, frame)
  let player = @scene.ScenePlayer::new()
  match player.apply_wosc_bytes(wire) {
    @scene.Applied(
      generation~,
      doc_version~,
      resident_nodes~,
      overlay_only~,
      ..
    ) => {
      assert_eq(generation, 1UL)
      assert_eq(doc_version, 42UL)
      assert_eq(resident_nodes, 26)
      assert_false(overlay_only)
    }
    other => fail("expected Applied, got \{Repr(other)}")
  }
}

///|
test "WOSC v2 rejects opcode 14, bad magic, version, length, CRC32, and NaN" {
  let base_frame = @scene.Reset(
    generation=1UL,
    doc_version=1UL,
    required_resources=[],
    ops=[@scene.InsertNode(make_basic_node(1UL, 1UL, @scene.Restore))],
  )
  let wire = match @scene.encode_scene_frame(base_frame) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  // Mutate opcode byte (last byte of payload: Restore = 0x0D) -> 0x0E (14) and fix CRC.
  let bad_op14 = resign_crc(patch_byte(wire, wire.length() - 1, b'\x0E'))
  assert_eq(
    @scene.decode_scene_frame(bad_op14),
    Err("illegal_reserved_opcode_14"),
  )
  // Opcode 27 (> 26).
  let bad_op27 = resign_crc(patch_byte(wire, wire.length() - 1, b'\x1B'))
  assert_eq(@scene.decode_scene_frame(bad_op27), Err("unknown_draw_opcode"))
  // Bad magic.
  assert_eq(
    @scene.decode_scene_frame(patch_byte(wire, 0, b'\x00')),
    Err("bad_magic"),
  )
  // Bad version.
  assert_eq(
    @scene.decode_scene_frame(patch_u32_le(wire, 4, 1U)),
    Err("unsupported_version"),
  )
  // Bad length (header payload_len bumped by 1).
  let bad_len = patch_u32_le(
    wire,
    36,
    (wire.length() - 44 + 1).reinterpret_as_uint(),
  )
  assert_eq(@scene.decode_scene_frame(bad_len), Err("payload_length_mismatch"))
  // Corrupt CRC32 (flip one payload byte without resigning).
  assert_eq(
    @scene.decode_scene_frame(patch_byte(wire, wire.length() - 1, b'\x0B')),
    Err("crc32_mismatch"),
  )
  // NaN in f64 field (node bounds.x -> bytes offset = 44 + 4 + 4 + 1 + 8 + 8 + 4 + 4 + 4 + 4 = 85).
  let nan_wire = Array(capacity=wire.length())
  for i in 0..<wire.length() {
    nan_wire.push(wire[i])
  }
  for i in 0..<8 {
    nan_wire[85 + i] = b'\xFF'
  }
  let nan_signed = resign_crc(Bytes::from_array(nan_wire))
  assert_eq(@scene.decode_scene_frame(nan_signed), Err("non_finite_f64"))
}

///|
test "ScenePlayer atomicity: NeedResync, WaitingForResource, dangling ref, and bad suffix" {
  let font_ref = @scene.ResourceRef::new(11UL, 2UL, @scene.FontFace)
  let player = @scene.ScenePlayer::new()
  // Delta before initial Reset -> NeedResync.
  let early_delta = @scene.Delta(
    base_generation=0UL,
    target_generation=1UL,
    doc_version=1UL,
    required_resources=[],
    ops=[],
  )
  assert_eq(
    player.apply_scene_frame(early_delta),
    @scene.NeedResync(expected_base=0UL, got_base=0UL),
  )
  // Missing font resource -> WaitingForResource with zero mutation.
  let f1 = @scene.Reset(
    generation=1UL,
    doc_version=10UL,
    required_resources=[font_ref],
    ops=[
      @scene.InsertNode(
        make_basic_node(
          1UL,
          100UL,
          @scene.FillRect(
            rect={ x: 0.0, y: 0.0, w: 10.0, h: 10.0, },
            color=make_rgba(b'\x10', b'\x20', b'\x30', b'\xFF'),
          ),
          resource_refs=[font_ref],
        ),
      ),
    ],
  )
  assert_eq(
    player.apply_scene_frame(f1),
    @scene.WaitingForResource(missing=[font_ref]),
  )
  assert_eq(player.presented_generation(), 0UL)
  assert_eq(player.resident_node_count(), 0)
  // Wrong resource version -> still WaitingForResource.
  player.register_resource(@scene.ResourceRef::new(11UL, 1UL, @scene.FontFace))
  assert_eq(
    player.apply_scene_frame(f1),
    @scene.WaitingForResource(missing=[font_ref]),
  )
  // Register matching version -> recovers cleanly.
  player.register_resource(font_ref)
  match player.apply_scene_frame(f1) {
    @scene.Applied(generation=1UL, resident_nodes=1, resident_resources=1, ..) =>
      ()
    other => fail("expected Applied gen 1, got \{Repr(other)}")
  }
  let snapshot_before = player.snapshot_nodes_sorted()
  // Missing frame gap (base=5 != 1) -> NeedResync.
  let gap_delta = @scene.Delta(
    base_generation=5UL,
    target_generation=6UL,
    doc_version=11UL,
    required_resources=[],
    ops=[@scene.RemoveNode(node_id=1UL)],
  )
  assert_eq(
    player.apply_scene_frame(gap_delta),
    @scene.NeedResync(expected_base=1UL, got_base=5UL),
  )
  // Stale generation (target=1 <= 1) -> NeedResync.
  let stale_delta = @scene.Delta(
    base_generation=1UL,
    target_generation=1UL,
    doc_version=11UL,
    required_resources=[],
    ops=[@scene.RemoveNode(node_id=1UL)],
  )
  assert_eq(
    player.apply_scene_frame(stale_delta),
    @scene.NeedResync(expected_base=1UL, got_base=1UL),
  )
  // First op removes node 1, second op has dangling spatial ref -> atomic rollback!
  let bad_atomic = @scene.Delta(
    base_generation=1UL,
    target_generation=2UL,
    doc_version=12UL,
    required_resources=[],
    ops=[
      @scene.RemoveNode(node_id=1UL),
      @scene.InsertNode(
        make_basic_node(2UL, 100UL, @scene.Restore, spatial_id=99U),
      ),
    ],
  )
  assert_eq(
    player.apply_scene_frame(bad_atomic),
    @scene.Rejected(reason="dangling_spatial_ref"),
  )
  assert_eq(player.presented_generation(), 1UL)
  assert_eq(player.presented_doc_version(), 10UL)
  assert_eq(player.snapshot_nodes_sorted(), snapshot_before)
  // Budget exceeded -> rejected with zero mutation.
  let tiny_player = @scene.ScenePlayer::new(budget={
    max_resident_nodes: 1,
    max_resident_resources: 4,
    max_resident_bytes: 10000,
    max_ops_per_frame: 10,
  })
  let two_nodes = @scene.Reset(
    generation=1UL,
    doc_version=1UL,
    required_resources=[],
    ops=[
      @scene.InsertNode(make_basic_node(1UL, 1UL, @scene.Restore)),
      @scene.InsertNode(make_basic_node(2UL, 1UL, @scene.Restore)),
    ],
  )
  assert_eq(
    tiny_player.apply_scene_frame(two_nodes),
    @scene.Rejected(reason="resident_nodes_budget_exceeded"),
  )
  assert_eq(tiny_player.resident_node_count(), 0)
  // Overlay-only delta has 0 content ops and 0 content bytes.
  let ov_frame = @scene.diff_windowed_scene(
    player.snapshot_window(),
    @scene.WindowedScene::new(
      player.viewport(),
      Map([]),
      Map([]),
      Map([]),
      { 1UL: snapshot_before[0] },
      [
        {
          kind: @scene.Caret,
          x: 4.0,
          y: 6.0,
          w: 1.0,
          h: 12.0,
          color: make_rgba(b'\x00', b'\x00', b'\x00', b'\xFF'),
        },
      ],
    ),
    doc_version=10UL,
    base_generation=1UL,
    target_generation=2UL,
  )
  match player.apply_scene_frame(ov_frame) {
    @scene.Applied(content_ops=0, content_bytes=0, overlay_only=true, ..) => ()
    other =>
      fail("expected overlay-only zero-content apply, got \{Repr(other)}")
  }
}

///|
test "WOSC v2 rejects invalid bool, trailing bytes, nonzero reset base, and mutation faults" {
  // Invalid bool byte in PixelCenters(enabled=true) -> set last byte to 2.
  let px_frame = @scene.Reset(
    generation=1UL,
    doc_version=1UL,
    required_resources=[],
    ops=[
      @scene.InsertNode(
        make_basic_node(1UL, 10UL, @scene.PixelCenters(enabled=true)),
      ),
    ],
  )
  let px_wire = match @scene.encode_scene_frame(px_frame) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  let bad_bool = resign_crc(patch_byte(px_wire, px_wire.length() - 1, b'\x02'))
  assert_eq(@scene.decode_scene_frame(bad_bool), Err("invalid_bool"))
  // Trailing payload byte with updated payload_len and CRC.
  let ext : Array[Byte] = Array(capacity=px_wire.length() + 1)
  for i in 0..<px_wire.length() {
    ext.push(px_wire[i])
  }
  ext.push(b'\x00')
  let trailing = resign_crc(
    patch_u32_le(
      Bytes::from_array(ext),
      36,
      (px_wire.length() - 44 + 1).reinterpret_as_uint(),
    ),
  )
  assert_eq(@scene.decode_scene_frame(trailing), Err("trailing_payload_bytes"))
  // Reset with non-zero base_generation.
  let nonzero_base = resign_crc(patch_u32_le(px_wire, 12, 1U))
  assert_eq(
    @scene.decode_scene_frame(nonzero_base),
    Err("reset_nonzero_base_generation"),
  )
  // Player rejects stale Reset, duplicate Insert, missing Remove/Update, and budgets.
  let player = @scene.ScenePlayer::new()
  let res = @scene.ResourceRef::new(5UL, 1UL, @scene.Image)
  player.register_resource(res)
  let r1 = @scene.Reset(
    generation=2UL,
    doc_version=1UL,
    required_resources=[res],
    ops=[
      @scene.UpsertSpatial(spatial_id=1U, matrix=@scene.Mat2D::identity()),
      @scene.InsertNode(
        make_basic_node(10UL, 7UL, @scene.Restore, spatial_id=1U, resource_refs=[
          res,
        ]),
      ),
    ],
  )
  match player.apply_scene_frame(r1) {
    @scene.Applied(generation=2UL, resident_nodes=1, resident_resources=1, ..) =>
      ()
    other => fail("expected Applied, got \{Repr(other)}")
  }
  assert_eq(
    player.apply_scene_frame(r1),
    @scene.NeedResync(expected_base=2UL, got_base=0UL),
  )
  let dup = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=2UL,
    required_resources=[],
    ops=[@scene.InsertNode(make_basic_node(10UL, 7UL, @scene.Restore))],
  )
  assert_eq(
    player.apply_scene_frame(dup),
    @scene.Rejected(reason="duplicate_insert_node"),
  )
  let miss_rm = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=2UL,
    required_resources=[],
    ops=[@scene.RemoveNode(node_id=999UL)],
  )
  assert_eq(
    player.apply_scene_frame(miss_rm),
    @scene.Rejected(reason="remove_missing_node"),
  )
  let miss_upd = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=2UL,
    required_resources=[],
    ops=[@scene.UpdateNode(make_basic_node(999UL, 7UL, @scene.Restore))],
  )
  assert_eq(
    player.apply_scene_frame(miss_upd),
    @scene.Rejected(reason="update_missing_node"),
  )
  let rm_in_use = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=2UL,
    required_resources=[],
    ops=[@scene.RemoveSpatial(spatial_id=1U)],
  )
  assert_eq(
    player.apply_scene_frame(rm_in_use),
    @scene.Rejected(reason="dangling_spatial_ref"),
  )
  // EvictRegion frees node and its resident resource cleanly.
  let evict = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=3UL,
    required_resources=[],
    ops=[@scene.EvictRegion(region_id=7UL)],
  )
  match player.apply_scene_frame(evict) {
    @scene.Applied(resident_nodes=0, resident_resources=0, evicted_nodes=1, ..) =>
      ()
    other => fail("expected EvictRegion Applied, got \{Repr(other)}")
  }
  assert_eq(player.total_evicted_nodes(), 1)
  assert_eq(player.total_evicted_regions(), 1)
}

///|
fn apply_mat2d_point(
  m : @scene.Mat2D,
  x : Double,
  y : Double,
) -> (Double, Double) {
  (m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f)
}

///|
test "ViewportSpec::to_spatial_matrix, document_to_screen_rect, and OverlayItem::transform_by_viewport" {
  let red = make_rgba(b'\xE0', b'\x20', b'\x20', b'\xFF')
  // Horizontal scroll only.
  let vp_h : @scene.ViewportSpec = {
    scroll_x: 40.0,
    scroll_y: 0.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  assert_eq(vp_h.to_spatial_matrix(), {
    a: 1.0,
    b: 0.0,
    c: 0.0,
    d: 1.0,
    e: -40.0,
    f: 0.0,
  })
  // Vertical scroll only.
  let vp_v : @scene.ViewportSpec = {
    scroll_x: 0.0,
    scroll_y: 808.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.0,
    prefetch_margin: 0.0,
  }
  assert_eq(vp_v.to_spatial_matrix(), {
    a: 1.0,
    b: 0.0,
    c: 0.0,
    d: 1.0,
    e: 0.0,
    f: -808.0,
  })
  // Combined horizontal/vertical scroll with non-integer zoom 1.25.
  let vp_125 : @scene.ViewportSpec = {
    scroll_x: 40.0,
    scroll_y: 808.0,
    width: 612.0,
    height: 800.0,
    zoom: 1.25,
    prefetch_margin: 50.0,
  }
  let m_125 = vp_125.to_spatial_matrix()
  assert_eq(m_125, { a: 1.25, b: 0.0, c: 0.0, d: 1.25, e: -50.0, f: -1010.0, })
  let doc_rect : @scene.Rect = { x: 72.0, y: 880.0, w: 120.0, h: 14.0, }
  let screen_rect = vp_125.document_to_screen_rect(doc_rect)
  assert_eq(screen_rect, { x: 40.0, y: 90.0, w: 150.0, h: 17.5, })
  assert_eq(
    apply_mat2d_point(m_125, doc_rect.x, doc_rect.y),
    (screen_rect.x, screen_rect.y),
  )
  assert_eq(
    apply_mat2d_point(m_125, doc_rect.x + doc_rect.w, doc_rect.y + doc_rect.h),
    (screen_rect.x + screen_rect.w, screen_rect.y + screen_rect.h),
  )
  let ov : @scene.OverlayItem = {
    kind: @scene.Selection,
    x: doc_rect.x,
    y: doc_rect.y,
    w: doc_rect.w,
    h: doc_rect.h,
    color: red,
  }
  assert_eq(ov.transform_by_viewport(vp_125), {
    kind: @scene.Selection,
    x: 40.0,
    y: 90.0,
    w: 150.0,
    h: 17.5,
    color: red,
  })
  // Combined horizontal/vertical scroll with non-integer zoom 0.75.
  let vp_075 : @scene.ViewportSpec = {
    scroll_x: 120.0,
    scroll_y: 200.0,
    width: 800.0,
    height: 600.0,
    zoom: 0.75,
    prefetch_margin: 0.0,
  }
  let m_075 = vp_075.to_spatial_matrix()
  assert_eq(m_075, { a: 0.75, b: 0.0, c: 0.0, d: 0.75, e: -90.0, f: -150.0, })
  let doc_rect2 : @scene.Rect = { x: 200.0, y: 360.0, w: 80.0, h: 40.0, }
  let screen_rect2 = vp_075.document_to_screen_rect(doc_rect2)
  assert_eq(screen_rect2, { x: 60.0, y: 120.0, w: 60.0, h: 30.0, })
  assert_eq(
    apply_mat2d_point(m_075, doc_rect2.x, doc_rect2.y),
    (screen_rect2.x, screen_rect2.y),
  )
}

///|
test "ScenePlayer supports coexisting immutable versions for the same resource id and kind" {
  let player = @scene.ScenePlayer::new()
  let img_v1 = @scene.ResourceRef::new(1UL, 1UL, @scene.Image)
  let img_v2 = @scene.ResourceRef::new(1UL, 2UL, @scene.Image)
  let img_v3 = @scene.ResourceRef::new(1UL, 3UL, @scene.Image)
  let other_img = @scene.ResourceRef::new(2UL, 1UL, @scene.Image)
  let rect : @scene.Rect = { x: 0.0, y: 0.0, w: 32.0, h: 32.0, }
  player.register_resource(img_v1)
  player.register_resource(img_v2)
  player.register_resource(other_img)
  let f_both = @scene.Reset(
    generation=1UL,
    doc_version=1UL,
    required_resources=[img_v1, img_v2],
    ops=[
      @scene.InsertNode(
        make_basic_node(
          1UL,
          1UL,
          @scene.Image(
            rect~,
            img_id=1UL,
            img_ver=1UL,
            sample_mode=@scene.Linear,
          ),
          resource_refs=[img_v1],
        ),
      ),
      @scene.InsertNode(
        make_basic_node(
          2UL,
          1UL,
          @scene.Image(
            rect~,
            img_id=1UL,
            img_ver=2UL,
            sample_mode=@scene.Linear,
          ),
          resource_refs=[img_v2],
        ),
      ),
    ],
  )
  match player.apply_scene_frame(f_both) {
    @scene.Applied(generation=1UL, resident_nodes=2, resident_resources=2, ..) =>
      ()
    other => fail("expected both versions applied, got \{Repr(other)}")
  }
  let f_v1 = @scene.Delta(
    base_generation=1UL,
    target_generation=2UL,
    doc_version=2UL,
    required_resources=[img_v1],
    ops=[],
  )
  match player.apply_scene_frame(f_v1) {
    @scene.Applied(generation=2UL, ..) => ()
    other => fail("expected v1 delta applied, got \{Repr(other)}")
  }
  // Version-specific unregister removes only v1; v2 remains resident.
  player.unregister_resource_ref(img_v1)
  let f_v1_missing = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=3UL,
    required_resources=[img_v1],
    ops=[],
  )
  assert_eq(
    player.apply_scene_frame(f_v1_missing),
    @scene.WaitingForResource(missing=[img_v1]),
  )
  let f_v2_only = @scene.Delta(
    base_generation=2UL,
    target_generation=3UL,
    doc_version=3UL,
    required_resources=[img_v2],
    ops=[@scene.RemoveNode(node_id=1UL)],
  )
  match player.apply_scene_frame(f_v2_only) {
    @scene.Applied(generation=3UL, resident_nodes=1, resident_resources=1, ..) =>
      ()
    other => fail("expected v2-only delta applied, got \{Repr(other)}")
  }
  // Unregister by (id, kind) removes all remaining versions of (1, Image) without touching (2, Image).
  player.register_resource(img_v3)
  player.unregister_resource(1UL, @scene.Image)
  let f_check_all = @scene.Delta(
    base_generation=3UL,
    target_generation=4UL,
    doc_version=4UL,
    required_resources=[img_v2, img_v3, other_img],
    ops=[],
  )
  assert_eq(
    player.apply_scene_frame(f_check_all),
    @scene.WaitingForResource(missing=[img_v2, img_v3]),
  )
  let f_other = @scene.Delta(
    base_generation=3UL,
    target_generation=4UL,
    doc_version=4UL,
    required_resources=[other_img],
    ops=[@scene.RemoveNode(node_id=2UL)],
  )
  match player.apply_scene_frame(f_other) {
    @scene.Applied(generation=4UL, ..) => ()
    other => fail("expected other_img delta applied, got \{Repr(other)}")
  }
}
