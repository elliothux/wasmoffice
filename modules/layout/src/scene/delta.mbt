///|
/// Scene delta operations, frames, resident window representation, byte
/// estimation, and diffing (`UpdateOverlay`-only fast path emits 0 content ops).

///|
/// Single mutation operation inside a `SceneFrame`.
#derive(Eq, Debug)
pub(all) enum SceneDeltaOp {
  SetViewport(ViewportSpec)
  UpsertSpatial(spatial_id~ : UInt32, matrix~ : Mat2D)
  RemoveSpatial(spatial_id~ : UInt32)
  UpsertClip(clip_id~ : UInt32, clip~ : ClipSpec)
  RemoveClip(clip_id~ : UInt32)
  UpsertStyle(style_id~ : UInt32, style~ : StyleSpec)
  RemoveStyle(style_id~ : UInt32)
  InsertNode(DrawNode)
  UpdateNode(DrawNode)
  RemoveNode(node_id~ : UInt64)
  EvictRegion(region_id~ : UInt64)
  UpdateOverlay(ReadOnlyArray[OverlayItem])
}

///|
/// Returns the wire tag (`1..=12`) for `self`.
pub fn SceneDeltaOp::tag(self : SceneDeltaOp) -> Byte {
  match self {
    SetViewport(_) => b'\x01'
    UpsertSpatial(..) => b'\x02'
    RemoveSpatial(..) => b'\x03'
    UpsertClip(..) => b'\x04'
    RemoveClip(..) => b'\x05'
    UpsertStyle(..) => b'\x06'
    RemoveStyle(..) => b'\x07'
    InsertNode(_) => b'\x08'
    UpdateNode(_) => b'\x09'
    RemoveNode(..) => b'\x0A'
    EvictRegion(..) => b'\x0B'
    UpdateOverlay(_) => b'\x0C'
  }
}

///|
/// Returns true iff `self` affects only the volatile overlay layer.
pub fn SceneDeltaOp::is_overlay(self : SceneDeltaOp) -> Bool {
  self is UpdateOverlay(_)
}

///|
/// Complete WOSC v2 frame: full `Reset` or generation-chained `Delta`.
#derive(Eq, Debug)
pub(all) enum SceneFrame {
  Reset(
    generation~ : UInt64,
    doc_version~ : UInt64,
    required_resources~ : ReadOnlyArray[ResourceRef],
    ops~ : ReadOnlyArray[SceneDeltaOp],
  )
  Delta(
    base_generation~ : UInt64,
    target_generation~ : UInt64,
    doc_version~ : UInt64,
    required_resources~ : ReadOnlyArray[ResourceRef],
    ops~ : ReadOnlyArray[SceneDeltaOp],
  )
}

///|
pub fn SceneFrame::target_generation(self : SceneFrame) -> UInt64 {
  match self {
    Reset(generation~, ..) => generation
    Delta(target_generation~, ..) => target_generation
  }
}

///|
pub fn SceneFrame::base_generation(self : SceneFrame) -> UInt64 {
  match self {
    Reset(..) => 0UL
    Delta(base_generation~, ..) => base_generation
  }
}

///|
pub fn SceneFrame::doc_version(self : SceneFrame) -> UInt64 {
  match self {
    Reset(doc_version~, ..) => doc_version
    Delta(doc_version~, ..) => doc_version
  }
}

///|
pub fn SceneFrame::required_resources(
  self : SceneFrame,
) -> ReadOnlyArray[ResourceRef] {
  match self {
    Reset(required_resources~, ..) => required_resources
    Delta(required_resources~, ..) => required_resources
  }
}

///|
pub fn SceneFrame::ops(self : SceneFrame) -> ReadOnlyArray[SceneDeltaOp] {
  match self {
    Reset(ops~, ..) => ops
    Delta(ops~, ..) => ops
  }
}

///|
fn segs_wire_bytes(segs : ReadOnlyArray[PathSeg]) -> Int32 {
  let mut total = 4
  for seg in segs {
    total += match seg {
      Move(_, _) => 17
      Line(_, _) => 17
      Cubic(_, _, _, _, _, _) => 49
      Close => 1
    }
  }
  total
}

///|
fn mask_prim_wire_bytes(prim : MaskPrim) -> Int32 {
  match prim {
    Rect(_, _, _, _, _) => 37
    Radial(_, _, _, _, _, _, stops) => 53 + stops.length() * 8
    Path(_, _, segs) => 6 + segs_wire_bytes(segs)
  }
}

///|
/// Exact serialized byte length of a `DrawOp` payload (excluding opcode byte).
pub fn draw_op_payload_bytes(op : DrawOp) -> Int32 {
  match op {
    FillRect(..) => 36
    GradientRect(stops~, ..) => 69 + stops.length() * 8
    RadialGradientRect(stops~, ..) => 84 + stops.length() * 8
    PatternRect(..) => 65
    StrokeRect(..) => 45
    Glyphs(glyphs~, ..) => 33 + glyphs.length() * 20
    Image(..) => 49
    Path(segs~, ..) => 14 + segs_wire_bytes(segs)
    Transform(..) => 48
    ClipRect(..) => 32
    Style(..) => 9
    PixelCenters(..) | IntegerScreenGlyphs(..) => 1
    Restore => 0
    ClipPath(segs~, ..) => 1 + segs_wire_bytes(segs)
    Layer(..) => 37
    Mask(prims~, ..) => {
      let mut total = 37
      for p in prims {
        total += mask_prim_wire_bytes(p)
      }
      total
    }
    Tile(..) => 52
    ChartTile(bars~, ..) => 44 + bars.length() * 36
    OutlinedPath(segs~, ..) => 17 + segs_wire_bytes(segs)
    DashedPath(dashes~, segs~, ..) =>
      24 + dashes.length() * 8 + segs_wire_bytes(segs)
    RectangleDashedPath(dashes~, ..) => 56 + dashes.length() * 8
    TextRule(..) => 45
    ImageRow(images~, ..) => 44 + images.length() * 16
    ImageFrame(..) => 61
    BitmapGlyph(..) => 53
  }
}

///|
/// Deterministic resident byte estimate for one `DrawNode`.
pub fn estimate_node_bytes(node : DrawNode) -> Int32 {
  68 + node.resource_refs.length() * 17 + 1 + draw_op_payload_bytes(node.op)
}

///|
/// Deterministic resident byte estimate for a `ClipSpec`.
pub fn estimate_clip_bytes(clip : ClipSpec) -> Int32 {
  match clip {
    Rect(_, _, _, _) => 37
    Path(_, segs) => 6 + segs_wire_bytes(segs)
    GradientHalfPlane(_, _, _, _, _) => 38
  }
}

///|
/// Deterministic resident byte estimate for a `StyleSpec`.
pub fn estimate_style_bytes() -> Int32 {
  31
}

///|
/// Deterministic resident byte estimate for a `Mat2D` spatial entry.
pub fn estimate_spatial_bytes() -> Int32 {
  52
}

///|
fn saturating_add_i32(a : Int32, b : Int32) -> Int32 {
  let sum = a.to_int64() + b.to_int64()
  if sum > 2147483647L {
    2147483647
  } else if sum < -2147483648L {
    -2147483648
  } else {
    sum.to_int()
  }
}

///|
fn compare_resource_ref(a : ResourceRef, b : ResourceRef) -> Int32 {
  let c_id = a.id.compare(b.id)
  if c_id != 0 {
    return c_id
  }
  let c_kind = a.kind.to_u8().compare(b.kind.to_u8())
  if c_kind != 0 {
    return c_kind
  }
  a.version.compare(b.version)
}

///|
fn collect_unique_resources(
  nodes : Array[DrawNode],
) -> ReadOnlyArray[ResourceRef] {
  let seen : Map[ResourceRef, Bool] = Map([])
  let out : Array[ResourceRef] = []
  for node in nodes {
    for r in node.resource_refs {
      if !seen.contains(r) {
        seen[r] = true
        out.push(r)
      }
    }
  }
  out.sort_by(compare_resource_ref)
  ReadOnlyArray::from_array(out)
}

///|
fn sort_nodes_by_z_and_id(nodes : Array[DrawNode]) -> Unit {
  nodes.sort_by((a, b) => {
    let cz = a.z_order.compare(b.z_order)
    if cz != 0 {
      cz
    } else {
      a.id.compare(b.id)
    }
  })
}

///|
/// Immutable snapshot of one resident viewport window produced by a projector.
#derive(Debug)
pub struct WindowedScene {
  viewport : ViewportSpec
  spatials : Map[UInt32, Mat2D]
  clips : Map[UInt32, ClipSpec]
  styles : Map[UInt32, StyleSpec]
  nodes : Map[UInt64, DrawNode]
  overlays : ReadOnlyArray[OverlayItem]
  required_resources : ReadOnlyArray[ResourceRef]
  estimated_bytes : Int32
}

///|
/// Builds a `WindowedScene` and computes its sorted required resources and byte estimate.
pub fn WindowedScene::new(
  viewport : ViewportSpec,
  spatials : Map[UInt32, Mat2D],
  clips : Map[UInt32, ClipSpec],
  styles : Map[UInt32, StyleSpec],
  nodes : Map[UInt64, DrawNode],
  overlays : ReadOnlyArray[OverlayItem],
) -> WindowedScene {
  let node_list : Array[DrawNode] = []
  let mut bytes = 48
  spatials.each((_, _) => {
    bytes = saturating_add_i32(bytes, estimate_spatial_bytes())
  })
  clips.each((_, clip) => {
    bytes = saturating_add_i32(bytes, estimate_clip_bytes(clip))
  })
  styles.each((_, _) => {
    bytes = saturating_add_i32(bytes, estimate_style_bytes())
  })
  nodes.each((_, node) => {
    node_list.push(node)
    bytes = saturating_add_i32(bytes, estimate_node_bytes(node))
  })
  let required_resources = collect_unique_resources(node_list)
  {
    viewport,
    spatials,
    clips,
    styles,
    nodes,
    overlays,
    required_resources,
    estimated_bytes: bytes,
  }
}

///|
/// Builds an empty `WindowedScene` for `viewport`.
pub fn WindowedScene::empty(viewport : ViewportSpec) -> WindowedScene {
  {
    viewport,
    spatials: Map([]),
    clips: Map([]),
    styles: Map([]),
    nodes: Map([]),
    overlays: [],
    required_resources: [],
    estimated_bytes: 48,
  }
}

///|
/// Returns all resident draw nodes sorted deterministically by `(z_order, id)`.
pub fn WindowedScene::nodes_sorted(
  self : WindowedScene,
) -> ReadOnlyArray[DrawNode] {
  let out : Array[DrawNode] = Array(capacity=self.nodes.length())
  self.nodes.each((_, node) => out.push(node))
  sort_nodes_by_z_and_id(out)
  ReadOnlyArray::from_array(out)
}

///|
/// Converts this entire window snapshot into a full `Reset` frame.
pub fn WindowedScene::to_reset_frame(
  self : WindowedScene,
  generation~ : UInt64,
  doc_version~ : UInt64,
) -> SceneFrame {
  let ops : Array[SceneDeltaOp] = []
  ops.push(SetViewport(self.viewport))
  let spatial_ids : Array[UInt32] = []
  self.spatials.each((id, _) => spatial_ids.push(id))
  spatial_ids.sort()
  for id in spatial_ids {
    ops.push(UpsertSpatial(spatial_id=id, matrix=self.spatials[id]))
  }
  let clip_ids : Array[UInt32] = []
  self.clips.each((id, _) => clip_ids.push(id))
  clip_ids.sort()
  for id in clip_ids {
    ops.push(UpsertClip(clip_id=id, clip=self.clips[id]))
  }
  let style_ids : Array[UInt32] = []
  self.styles.each((id, _) => style_ids.push(id))
  style_ids.sort()
  for id in style_ids {
    ops.push(UpsertStyle(style_id=id, style=self.styles[id]))
  }
  for node in self.nodes_sorted() {
    ops.push(InsertNode(node))
  }
  if !self.overlays.is_empty() {
    ops.push(UpdateOverlay(self.overlays))
  }
  Reset(
    generation~,
    doc_version~,
    required_resources=self.required_resources,
    ops=ReadOnlyArray::from_array(ops),
  )
}

///|
fn maps_equal_spatial(a : Map[UInt32, Mat2D], b : Map[UInt32, Mat2D]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut same = true
  a.each((k, v) => {
    match b.get(k) {
      Some(other) => if v != other { same = false }
      None => same = false
    }
  })
  same
}

///|
fn maps_equal_clip(
  a : Map[UInt32, ClipSpec],
  b : Map[UInt32, ClipSpec],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut same = true
  a.each((k, v) => {
    match b.get(k) {
      Some(other) => if v != other { same = false }
      None => same = false
    }
  })
  same
}

///|
fn maps_equal_style(
  a : Map[UInt32, StyleSpec],
  b : Map[UInt32, StyleSpec],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut same = true
  a.each((k, v) => {
    match b.get(k) {
      Some(other) => if v != other { same = false }
      None => same = false
    }
  })
  same
}

///|
fn maps_equal_node(
  a : Map[UInt64, DrawNode],
  b : Map[UInt64, DrawNode],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  let mut same = true
  a.each((k, v) => {
    match b.get(k) {
      Some(other) => if v != other { same = false }
      None => same = false
    }
  })
  same
}

///|
/// Computes a compact, atomically replayable `Delta` frame from `prev` to `next`.
/// When only `overlays` changed, emits a single `UpdateOverlay` op with 0 content ops.
pub fn diff_windowed_scene(
  prev : WindowedScene,
  next : WindowedScene,
  doc_version~ : UInt64,
  base_generation~ : UInt64,
  target_generation~ : UInt64,
) -> SceneFrame {
  let content_same = prev.viewport == next.viewport &&
    maps_equal_spatial(prev.spatials, next.spatials) &&
    maps_equal_clip(prev.clips, next.clips) &&
    maps_equal_style(prev.styles, next.styles) &&
    maps_equal_node(prev.nodes, next.nodes)
  if content_same {
    if prev.overlays == next.overlays {
      return Delta(
        base_generation~,
        target_generation~,
        doc_version~,
        required_resources=[],
        ops=[],
      )
    }
    return Delta(
      base_generation~,
      target_generation~,
      doc_version~,
      required_resources=[],
      ops=[UpdateOverlay(next.overlays)],
    )
  }
  let ops : Array[SceneDeltaOp] = []
  if prev.viewport != next.viewport {
    ops.push(SetViewport(next.viewport))
  }
  let upsert_spatials : Array[UInt32] = []
  next.spatials.each((id, mat) => {
    match prev.spatials.get(id) {
      Some(old) if old == mat => ()
      _ => upsert_spatials.push(id)
    }
  })
  upsert_spatials.sort()
  for id in upsert_spatials {
    ops.push(UpsertSpatial(spatial_id=id, matrix=next.spatials[id]))
  }
  let upsert_clips : Array[UInt32] = []
  next.clips.each((id, clip) => {
    match prev.clips.get(id) {
      Some(old) if old == clip => ()
      _ => upsert_clips.push(id)
    }
  })
  upsert_clips.sort()
  for id in upsert_clips {
    ops.push(UpsertClip(clip_id=id, clip=next.clips[id]))
  }
  let upsert_styles : Array[UInt32] = []
  next.styles.each((id, style) => {
    match prev.styles.get(id) {
      Some(old) if old == style => ()
      _ => upsert_styles.push(id)
    }
  })
  upsert_styles.sort()
  for id in upsert_styles {
    ops.push(UpsertStyle(style_id=id, style=next.styles[id]))
  }
  let next_regions : Map[UInt64, Bool] = Map([])
  next.nodes.each((_, node) => next_regions[node.region_id] = true)
  let evict_regions_set : Map[UInt64, Bool] = Map([])
  let evict_regions : Array[UInt64] = []
  prev.nodes.each((_, node) => {
    if !next_regions.contains(node.region_id) &&
      !evict_regions_set.contains(node.region_id) {
      evict_regions_set[node.region_id] = true
      evict_regions.push(node.region_id)
    }
  })
  evict_regions.sort()
  for region_id in evict_regions {
    ops.push(EvictRegion(region_id~))
  }
  let removed_nodes : Array[UInt64] = []
  prev.nodes.each((id, node) => {
    if !evict_regions_set.contains(node.region_id) && !next.nodes.contains(id) {
      removed_nodes.push(id)
    }
  })
  removed_nodes.sort()
  for node_id in removed_nodes {
    ops.push(RemoveNode(node_id~))
  }
  let inserted_nodes : Array[DrawNode] = []
  let updated_nodes : Array[DrawNode] = []
  let touched_nodes : Array[DrawNode] = []
  next.nodes.each((id, node) => {
    match prev.nodes.get(id) {
      None => {
        inserted_nodes.push(node)
        touched_nodes.push(node)
      }
      Some(old) =>
        if old != node {
          updated_nodes.push(node)
          touched_nodes.push(node)
        }
    }
  })
  sort_nodes_by_z_and_id(inserted_nodes)
  sort_nodes_by_z_and_id(updated_nodes)
  for node in inserted_nodes {
    ops.push(InsertNode(node))
  }
  for node in updated_nodes {
    ops.push(UpdateNode(node))
  }
  let rm_spatials : Array[UInt32] = []
  prev.spatials.each((id, _) => {
    if !next.spatials.contains(id) {
      rm_spatials.push(id)
    }
  })
  rm_spatials.sort()
  for id in rm_spatials {
    ops.push(RemoveSpatial(spatial_id=id))
  }
  let rm_clips : Array[UInt32] = []
  prev.clips.each((id, _) => if !next.clips.contains(id) { rm_clips.push(id) })
  rm_clips.sort()
  for id in rm_clips {
    ops.push(RemoveClip(clip_id=id))
  }
  let rm_styles : Array[UInt32] = []
  prev.styles.each((id, _) => {
    if !next.styles.contains(id) {
      rm_styles.push(id)
    }
  })
  rm_styles.sort()
  for id in rm_styles {
    ops.push(RemoveStyle(style_id=id))
  }
  if prev.overlays != next.overlays {
    ops.push(UpdateOverlay(next.overlays))
  }
  let required_resources = collect_unique_resources(touched_nodes)
  Delta(
    base_generation~,
    target_generation~,
    doc_version~,
    required_resources~,
    ops=ReadOnlyArray::from_array(ops),
  )
}
