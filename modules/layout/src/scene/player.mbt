///|
/// Deviceless atomic retained-scene player enforcing generation chaining,
/// versioned resource readiness, reference integrity, and residency budgets.

///|
/// Outcome of applying one raw WOSC v2 frame to `ScenePlayer`.
#derive(Eq, Debug)
pub(all) enum ApplyOutcome {
  Applied(
    generation~ : UInt64,
    doc_version~ : UInt64,
    wire_bytes~ : Int32,
    content_bytes~ : Int32,
    content_ops~ : Int32,
    overlay_only~ : Bool,
    resident_nodes~ : Int32,
    resident_resources~ : Int32,
    evicted_nodes~ : Int32,
  )
  NeedResync(expected_base~ : UInt64, got_base~ : UInt64)
  WaitingForResource(missing~ : ReadOnlyArray[ResourceRef])
  Rejected(reason~ : String)
}

///|
/// Stateful deviceless player holding only the currently resident window.
pub struct ScenePlayer {
  budget : WindowBudget
  mut has_frame : Bool
  mut viewport : ViewportSpec
  mut spatials : Map[UInt32, Mat2D]
  mut clips : Map[UInt32, ClipSpec]
  mut styles : Map[UInt32, StyleSpec]
  mut nodes : Map[UInt64, DrawNode]
  mut overlays : ReadOnlyArray[OverlayItem]
  resources : Map[ResourceRef, Bool]
  mut presented_generation : UInt64
  mut presented_doc_version : UInt64
  mut total_evicted_nodes : Int32
  mut total_evicted_regions : Int32
}

///|
pub fn ScenePlayer::new(
  budget~ : WindowBudget = WindowBudget::default(),
) -> ScenePlayer {
  {
    budget,
    has_frame: false,
    viewport: {
      scroll_x: 0.0,
      scroll_y: 0.0,
      width: 0.0,
      height: 0.0,
      zoom: 1.0,
      prefetch_margin: 0.0,
    },
    spatials: Map([]),
    clips: Map([]),
    styles: Map([]),
    nodes: Map([]),
    overlays: [],
    resources: Map([]),
    presented_generation: 0UL,
    presented_doc_version: 0UL,
    total_evicted_nodes: 0,
    total_evicted_regions: 0,
  }
}

///|
pub fn ScenePlayer::presented_generation(self : ScenePlayer) -> UInt64 {
  self.presented_generation
}

///|
pub fn ScenePlayer::presented_doc_version(self : ScenePlayer) -> UInt64 {
  self.presented_doc_version
}

///|
pub fn ScenePlayer::viewport(self : ScenePlayer) -> ViewportSpec {
  self.viewport
}

///|
pub fn ScenePlayer::overlays(self : ScenePlayer) -> ReadOnlyArray[OverlayItem] {
  self.overlays
}

///|
pub fn ScenePlayer::total_evicted_nodes(self : ScenePlayer) -> Int32 {
  self.total_evicted_nodes
}

///|
pub fn ScenePlayer::total_evicted_regions(self : ScenePlayer) -> Int32 {
  self.total_evicted_regions
}

///|
pub fn ScenePlayer::resident_node_count(self : ScenePlayer) -> Int32 {
  self.nodes.length()
}

///|
pub fn ScenePlayer::resident_resource_count(self : ScenePlayer) -> Int32 {
  count_resident_resources(self.nodes)
}

///|
pub fn ScenePlayer::register_resource(
  self : ScenePlayer,
  res : ResourceRef,
) -> Unit {
  self.resources[res] = true
}

///|
pub fn ScenePlayer::unregister_resource(
  self : ScenePlayer,
  id : UInt64,
  kind : ResourceKind,
) -> Unit {
  let to_remove : Array[ResourceRef] = []
  self.resources.each((res, _) => {
    if res.id == id && res.kind == kind {
      to_remove.push(res)
    }
  })
  for res in to_remove {
    self.resources.remove(res)
  }
}

///|
pub fn ScenePlayer::unregister_resource_ref(
  self : ScenePlayer,
  res : ResourceRef,
) -> Unit {
  self.resources.remove(res)
}

///|
/// Returns a deterministic snapshot of all resident draw nodes sorted by `(z_order, id)`.
pub fn ScenePlayer::snapshot_nodes_sorted(
  self : ScenePlayer,
) -> ReadOnlyArray[DrawNode] {
  let out : Array[DrawNode] = Array(capacity=self.nodes.length())
  self.nodes.each((_, node) => out.push(node))
  sort_nodes_by_z_and_id(out)
  ReadOnlyArray::from_array(out)
}

///|
/// Returns a `WindowedScene` snapshot of the currently presented resident window.
pub fn ScenePlayer::snapshot_window(self : ScenePlayer) -> WindowedScene {
  WindowedScene::new(
    self.viewport,
    clone_spatials(self.spatials),
    clone_clips(self.clips),
    clone_styles(self.styles),
    clone_nodes(self.nodes),
    self.overlays,
  )
}

///|
fn clone_spatials(src : Map[UInt32, Mat2D]) -> Map[UInt32, Mat2D] {
  let out : Map[UInt32, Mat2D] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_clips(src : Map[UInt32, ClipSpec]) -> Map[UInt32, ClipSpec] {
  let out : Map[UInt32, ClipSpec] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_styles(src : Map[UInt32, StyleSpec]) -> Map[UInt32, StyleSpec] {
  let out : Map[UInt32, StyleSpec] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_nodes(src : Map[UInt64, DrawNode]) -> Map[UInt64, DrawNode] {
  let out : Map[UInt64, DrawNode] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn count_resident_resources(nodes : Map[UInt64, DrawNode]) -> Int32 {
  let seen : Map[ResourceRef, Bool] = Map([])
  nodes.each((_, node) => {
    for r in node.resource_refs {
      seen[r] = true
    }
  })
  seen.length()
}

///|
fn estimate_staged_bytes(
  spatials : Map[UInt32, Mat2D],
  clips : Map[UInt32, ClipSpec],
  styles : Map[UInt32, StyleSpec],
  nodes : Map[UInt64, DrawNode],
) -> Int32 {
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
    bytes = saturating_add_i32(bytes, estimate_node_bytes(node))
  })
  bytes
}

///|
fn ScenePlayer::collect_missing_resources(
  self : ScenePlayer,
  req : ReadOnlyArray[ResourceRef],
  staged_nodes : Map[UInt64, DrawNode],
) -> ReadOnlyArray[ResourceRef] {
  let missing_seen : Map[ResourceRef, Bool] = Map([])
  let missing : Array[ResourceRef] = []
  let check_ref = (r : ResourceRef) => {
    if !self.resources.contains(r) && !missing_seen.contains(r) {
      missing_seen[r] = true
      missing.push(r)
    }
  }
  for r in req {
    check_ref(r)
  }
  staged_nodes.each((_, node) => {
    for r in node.resource_refs {
      check_ref(r)
    }
  })
  missing.sort_by(compare_resource_ref)
  ReadOnlyArray::from_array(missing)
}

///|
/// Decodes and atomically applies a raw WOSC v2 frame.
/// On `NeedResync`, `WaitingForResource`, or `Rejected`, zero player state mutates.
pub fn ScenePlayer::apply_wosc_bytes(
  self : ScenePlayer,
  bytes : Bytes,
) -> ApplyOutcome {
  let frame = match decode_scene_frame(bytes) {
    Err(reason) => return Rejected(reason~)
    Ok(f) => f
  }
  self.apply_frame(frame, bytes.length())
}

///|
/// Atomically applies a decoded `SceneFrame` (using encoded byte size as `wire_bytes`).
pub fn ScenePlayer::apply_scene_frame(
  self : ScenePlayer,
  frame : SceneFrame,
) -> ApplyOutcome {
  match encode_scene_frame(frame) {
    Err(reason) => Rejected(reason~)
    Ok(bytes) => self.apply_wosc_bytes(bytes)
  }
}

///|
fn ScenePlayer::apply_frame(
  self : ScenePlayer,
  frame : SceneFrame,
  wire_bytes : Int32,
) -> ApplyOutcome {
  let ops = frame.ops()
  if self.budget.max_ops_per_frame > 0 &&
    ops.length() > self.budget.max_ops_per_frame {
    return Rejected(reason="ops_per_frame_budget_exceeded")
  }
  let (
    target_gen,
    doc_ver,
    staged_vp_init,
    staged_spatials,
    staged_clips,
    staged_styles,
    staged_nodes,
    staged_overlays_init,
  ) = match frame {
    Reset(generation~, doc_version~, ..) =>
      if generation == 0UL {
        return Rejected(reason="reset_zero_generation")
      } else if self.has_frame && generation <= self.presented_generation {
        return NeedResync(expected_base=self.presented_generation, got_base=0UL)
      } else {
        (
          generation,
          doc_version,
          self.viewport,
          Map([]),
          Map([]),
          Map([]),
          Map([]),
          ReadOnlyArray::from_array([]),
        )
      }
    Delta(base_generation~, target_generation~, doc_version~, ..) =>
      if !self.has_frame {
        return NeedResync(expected_base=0UL, got_base=base_generation)
      } else if target_generation <= self.presented_generation {
        return NeedResync(
          expected_base=self.presented_generation,
          got_base=base_generation,
        )
      } else if base_generation != self.presented_generation {
        return NeedResync(
          expected_base=self.presented_generation,
          got_base=base_generation,
        )
      } else {
        (
          target_generation,
          doc_version,
          self.viewport,
          clone_spatials(self.spatials),
          clone_clips(self.clips),
          clone_styles(self.styles),
          clone_nodes(self.nodes),
          self.overlays,
        )
      }
  }
  let mut staged_vp = staged_vp_init
  let mut staged_overlays = staged_overlays_init
  let mut evicted_nodes = 0
  let mut evicted_regions = 0
  let mut content_ops = 0
  for op in ops {
    if !op.is_overlay() {
      content_ops += 1
    }
    match op {
      SetViewport(vp) => {
        if !vp.is_valid() {
          return Rejected(reason="invalid_viewport")
        }
        staged_vp = vp
      }
      UpsertSpatial(spatial_id~, matrix~) => {
        if !matrix.is_finite() {
          return Rejected(reason="non_finite_spatial")
        }
        staged_spatials[spatial_id] = matrix
      }
      RemoveSpatial(spatial_id~) => {
        if !staged_spatials.contains(spatial_id) {
          return Rejected(reason="remove_missing_spatial")
        }
        staged_spatials.remove(spatial_id)
      }
      UpsertClip(clip_id~, clip~) => {
        if !clip.is_finite() {
          return Rejected(reason="non_finite_clip")
        }
        staged_clips[clip_id] = clip
      }
      RemoveClip(clip_id~) => {
        if !staged_clips.contains(clip_id) {
          return Rejected(reason="remove_missing_clip")
        }
        staged_clips.remove(clip_id)
      }
      UpsertStyle(style_id~, style~) => {
        if !style.is_finite() {
          return Rejected(reason="non_finite_style")
        }
        staged_styles[style_id] = style
      }
      RemoveStyle(style_id~) => {
        if !staged_styles.contains(style_id) {
          return Rejected(reason="remove_missing_style")
        }
        staged_styles.remove(style_id)
      }
      InsertNode(node) => {
        if !node.bounds.is_finite() || !node.op.is_finite() {
          return Rejected(reason="non_finite_node")
        }
        if staged_nodes.contains(node.id) {
          return Rejected(reason="duplicate_insert_node")
        }
        staged_nodes[node.id] = node
      }
      UpdateNode(node) => {
        if !node.bounds.is_finite() || !node.op.is_finite() {
          return Rejected(reason="non_finite_node")
        }
        if !staged_nodes.contains(node.id) {
          return Rejected(reason="update_missing_node")
        }
        staged_nodes[node.id] = node
      }
      RemoveNode(node_id~) => {
        if !staged_nodes.contains(node_id) {
          return Rejected(reason="remove_missing_node")
        }
        staged_nodes.remove(node_id)
      }
      EvictRegion(region_id~) => {
        let to_remove : Array[UInt64] = []
        staged_nodes.each((id, node) => {
          if node.region_id == region_id {
            to_remove.push(id)
          }
        })
        if !to_remove.is_empty() {
          evicted_regions += 1
          for id in to_remove {
            staged_nodes.remove(id)
            evicted_nodes += 1
          }
        }
      }
      UpdateOverlay(items) => {
        for item in items {
          if !item.is_finite() {
            return Rejected(reason="non_finite_overlay")
          }
        }
        staged_overlays = items
      }
    }
  }
  let mut ref_error : String? = None
  staged_nodes.each((_, node) => {
    if ref_error is Some(_) {
      return
    }
    if node.spatial_id != 0U && !staged_spatials.contains(node.spatial_id) {
      ref_error = Some("dangling_spatial_ref")
    } else if node.clip_id != 0U && !staged_clips.contains(node.clip_id) {
      ref_error = Some("dangling_clip_ref")
    } else if node.style_id != 0U && !staged_styles.contains(node.style_id) {
      ref_error = Some("dangling_style_ref")
    }
  })
  match ref_error {
    Some(reason) => return Rejected(reason~)
    None => ()
  }
  let missing = self.collect_missing_resources(
    frame.required_resources(),
    staged_nodes,
  )
  if !missing.is_empty() {
    return WaitingForResource(missing~)
  }
  let resident_nodes = staged_nodes.length()
  let resident_resources = count_resident_resources(staged_nodes)
  let resident_bytes = estimate_staged_bytes(
    staged_spatials, staged_clips, staged_styles, staged_nodes,
  )
  if self.budget.max_resident_nodes > 0 &&
    resident_nodes > self.budget.max_resident_nodes {
    return Rejected(reason="resident_nodes_budget_exceeded")
  }
  if self.budget.max_resident_resources > 0 &&
    resident_resources > self.budget.max_resident_resources {
    return Rejected(reason="resident_resources_budget_exceeded")
  }
  if self.budget.max_resident_bytes > 0 &&
    resident_bytes > self.budget.max_resident_bytes {
    return Rejected(reason="resident_bytes_budget_exceeded")
  }
  let content_bytes = if content_ops == 0 {
    0
  } else {
    match measure_content_bytes(frame) {
      Err(reason) => return Rejected(reason~)
      Ok(v) => v
    }
  }
  let overlay_only = match frame {
    Delta(required_resources~, ..) =>
      !ops.is_empty() && content_ops == 0 && required_resources.is_empty()
    Reset(..) => false
  }
  self.has_frame = true
  self.viewport = staged_vp
  self.spatials = staged_spatials
  self.clips = staged_clips
  self.styles = staged_styles
  self.nodes = staged_nodes
  self.overlays = staged_overlays
  self.presented_generation = target_gen
  self.presented_doc_version = doc_ver
  self.total_evicted_nodes += evicted_nodes
  self.total_evicted_regions += evicted_regions
  Applied(
    generation=target_gen,
    doc_version=doc_ver,
    wire_bytes~,
    content_bytes~,
    content_ops~,
    overlay_only~,
    resident_nodes~,
    resident_resources~,
    evicted_nodes~,
  )
}
