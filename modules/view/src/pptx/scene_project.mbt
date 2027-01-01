///|
/// Stateful O(shapes_on_visible_slide) single-slide scene projector from
/// immutable `@pmodel.PresentationState` to WOSC v2 `@scene.SceneFrame` deltas.
/// Never scans untouched slides in the presentation.

///|
/// Stateful PPTX slide projector tracking only the previously projected slide
/// window to emit minimal WOSC v2 deltas and 0-content-byte overlay updates.
pub struct PptxSlideProjector {
  spec : PptxSlideViewSpec
  mut prev_window : @scene.WindowedScene?
  mut generation : UInt64
  mut last_theme_rev : UInt64
  mut last_slide_rev : UInt64
  mut last_visited_slides : Int32
  mut last_affected_shapes : Int32
  mut last_built_content_nodes : Int32
  mut last_doc_version : UInt64
  mut last_slide_index : Int32
  priv mut has_published_doc : Bool
  priv mut last_doc_id : UInt64
  priv mut prev_state : @pmodel.PresentationState?
  priv mut prev_slide_data : @pmodel.SlideData?
  priv mut prev_theme : @pmodel.ThemeModel?
  priv mut last_slide_w_emu : Int64
  priv mut last_slide_h_emu : Int64
  priv mut last_viewport : @scene.ViewportSpec?
  priv mut prev_font_sig : PptxFontEnvSignature?
  priv mut last_overlays : ReadOnlyArray[@scene.OverlayItem]
}

///|
pub fn PptxSlideProjector::new(
  spec~ : PptxSlideViewSpec = PptxSlideViewSpec::default(),
) -> PptxSlideProjector {
  {
    spec,
    prev_window: None,
    generation: 0UL,
    last_theme_rev: 0UL,
    last_slide_rev: 0UL,
    last_visited_slides: 0,
    last_affected_shapes: 0,
    last_built_content_nodes: 0,
    last_doc_version: 0UL,
    last_slide_index: -1,
    has_published_doc: false,
    last_doc_id: 0UL,
    prev_state: None,
    prev_slide_data: None,
    prev_theme: None,
    last_slide_w_emu: 0L,
    last_slide_h_emu: 0L,
    last_viewport: None,
    prev_font_sig: None,
    last_overlays: [],
  }
}

///|
pub fn PptxSlideProjector::current_generation(
  self : PptxSlideProjector,
) -> UInt64 {
  self.generation
}

///|
pub fn PptxSlideProjector::last_theme_rev(self : PptxSlideProjector) -> UInt64 {
  self.last_theme_rev
}

///|
pub fn PptxSlideProjector::last_slide_rev(self : PptxSlideProjector) -> UInt64 {
  self.last_slide_rev
}

///|
pub fn PptxSlideProjector::last_visited_slides(
  self : PptxSlideProjector,
) -> Int32 {
  self.last_visited_slides
}

///|
pub fn PptxSlideProjector::last_affected_shapes(
  self : PptxSlideProjector,
) -> Int32 {
  self.last_affected_shapes
}

///|
pub fn PptxSlideProjector::last_built_content_nodes(
  self : PptxSlideProjector,
) -> Int32 {
  self.last_built_content_nodes
}

///|
pub fn PptxSlideProjector::last_doc_version(
  self : PptxSlideProjector,
) -> UInt64 {
  self.last_doc_version
}

///|
pub fn PptxSlideProjector::last_slide_index(self : PptxSlideProjector) -> Int32 {
  self.last_slide_index
}

///|
pub fn PptxSlideProjector::reset(self : PptxSlideProjector) -> Unit {
  self.prev_window = None
  self.generation = 0UL
  self.last_theme_rev = 0UL
  self.last_slide_rev = 0UL
  self.last_visited_slides = 0
  self.last_affected_shapes = 0
  self.last_built_content_nodes = 0
  self.last_doc_version = 0UL
  self.last_slide_index = -1
  self.has_published_doc = false
  self.last_doc_id = 0UL
  self.prev_state = None
  self.prev_slide_data = None
  self.prev_theme = None
  self.last_slide_w_emu = 0L
  self.last_slide_h_emu = 0L
  self.last_viewport = None
  self.prev_font_sig = None
  self.last_overlays = []
}

///|
fn count_affected_shapes(
  prev_nodes : Map[UInt64, @scene.DrawNode],
  next_nodes : Map[UInt64, @scene.DrawNode],
) -> Int32 {
  let affected : Map[Int32, Bool] = Map([])
  prev_nodes.each((id, old_node) => {
    let changed = match next_nodes.get(id) {
      None => true
      Some(new_node) => old_node != new_node
    }
    if changed {
      if node_shape_ordinal(id) is Some(ord) {
        affected[ord] = true
      }
    }
  })
  next_nodes.each((id, _) => {
    if !prev_nodes.contains(id) {
      if node_shape_ordinal(id) is Some(ord) {
        affected[ord] = true
      }
    }
  })
  affected.length()
}

///|
fn PptxSlideProjector::can_use_overlay_fast_path(
  self : PptxSlideProjector,
  state : @pmodel.PresentationState,
  slide_index : Int32,
  font_env : @fonts.LayoutFontEnv,
  viewport : @scene.ViewportSpec,
  doc_id : UInt64,
  doc_version : UInt64,
  budget : @scene.WindowBudget,
) -> Bool {
  let prev = match self.prev_window {
    Some(w) => w
    None => return false
  }
  let font_sig = match self.prev_font_sig {
    Some(s) => s
    None => return false
  }
  if !self.has_published_doc ||
    self.last_doc_id != doc_id ||
    self.last_slide_index != slide_index ||
    self.last_doc_version != doc_version ||
    self.last_viewport != Some(viewport) ||
    self.last_theme_rev != state.theme_rev() ||
    self.last_slide_w_emu != state.slide_width_emu() ||
    self.last_slide_h_emu != state.slide_height_emu() {
    return false
  }
  if !font_sig.matches(self.spec, font_env) {
    return false
  }
  if check_window_budget(prev, budget) is Err(_) {
    return false
  }
  match self.prev_state {
    Some(prev_st) if physical_equal(prev_st, state) => return true
    _ => ()
  }
  let slot = match state.slide_at(slide_index) {
    Some(s) => s
    None => return false
  }
  let slide_data = match slot.loaded {
    Some(d) => d
    None => return false
  }
  let prev_data = match self.prev_slide_data {
    Some(d) => d
    None => return false
  }
  let prev_theme = match self.prev_theme {
    Some(t) => t
    None => return false
  }
  self.last_slide_rev == slide_data.revision &&
  physical_equal(prev_data, slide_data) &&
  physical_equal(prev_theme, state.theme())
}

///|
fn PptxSlideProjector::emit_overlay_only_frame(
  self : PptxSlideProjector,
  viewport : @scene.ViewportSpec,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  doc_version : UInt64,
  budget : @scene.WindowBudget,
) -> Result[@scene.SceneFrame, String] {
  let screen_overlays = match transform_overlays(overlays, viewport) {
    Ok(o) => o
    Err(e) => return Err(e)
  }
  if budget.max_ops_per_frame > 0 && 1 > budget.max_ops_per_frame {
    return Err("ops_per_frame_over_budget: ops=1/\{budget.max_ops_per_frame}")
  }
  let next_gen = self.generation + 1UL
  let frame = @scene.Delta(
    base_generation=self.generation,
    target_generation=next_gen,
    doc_version~,
    required_resources=[],
    ops=[@scene.UpdateOverlay(screen_overlays)],
  )
  self.last_visited_slides = 0
  self.last_affected_shapes = 0
  self.last_built_content_nodes = 0
  self.last_overlays = screen_overlays
  self.generation = next_gen
  Ok(frame)
}

///|
/// Projects only volatile document-space overlays against the last published
/// slide viewport with zero slide lookup, zero shaping, and zero content ops.
///
/// Fails without advancing `generation` or cached state when no window has
/// been published yet, when `doc_id` or `doc_version` mismatches, when `state`
/// does not match the live published state identity (cross-doc / undo ABA guard),
/// or when `budget` rejects the delta frame.
pub fn PptxSlideProjector::project_overlays_only(
  self : PptxSlideProjector,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  doc_id~ : UInt64,
  doc_version~ : UInt64,
  state~ : @pmodel.PresentationState,
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  guard self.prev_window is Some(prev) &&
    self.last_viewport is Some(vp) &&
    self.prev_state is Some(prev_st) &&
    self.has_published_doc else {
    return Err("no_published_window")
  }
  if doc_id != self.last_doc_id {
    return Err("doc_id_mismatch: published=\{self.last_doc_id}, got=\{doc_id}")
  }
  if doc_version != self.last_doc_version {
    return Err(
      "doc_version_mismatch: published=\{self.last_doc_version}, got=\{doc_version}",
    )
  }
  if !physical_equal(prev_st, state) {
    return Err("state_identity_mismatch")
  }
  match check_window_budget(prev, budget) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  self.emit_overlay_only_frame(vp, overlays, doc_version, budget)
}

///|
/// Incrementally projects one visible slide (`slide_index`) from immutable
/// `@pmodel.PresentationState` into a `Reset` (first call) or minimal `Delta`
/// WOSC v2 frame. Never scans untouched slides.
pub fn PptxSlideProjector::project_slide_window(
  self : PptxSlideProjector,
  state : @pmodel.PresentationState,
  slide_index : Int32,
  font_env : @fonts.LayoutFontEnv,
  viewport : @scene.ViewportSpec,
  doc_id~ : UInt64 = 0UL,
  doc_version~ : UInt64,
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  if !viewport.is_valid() {
    return Err("invalid_viewport")
  }
  if self.can_use_overlay_fast_path(
      state, slide_index, font_env, viewport, doc_id, doc_version, budget,
    ) {
    return self.emit_overlay_only_frame(viewport, overlays, doc_version, budget)
  }
  let (next_window, slide_data, slide_rev, font_sig, shape_count) = match
    build_slide_window(
      self.spec,
      state,
      slide_index,
      font_env,
      viewport,
      overlays,
      budget,
    ) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let next_gen = self.generation + 1UL
  let (frame, affected_shapes) = match self.prev_window {
    None =>
      (
        next_window.to_reset_frame(generation=next_gen, doc_version~),
        shape_count,
      )
    Some(prev) => {
      let prev_synced = if prev.overlays == self.last_overlays {
        prev
      } else {
        @scene.WindowedScene::new(
          prev.viewport,
          prev.spatials,
          prev.clips,
          prev.styles,
          prev.nodes,
          self.last_overlays,
        )
      }
      let delta = @scene.diff_windowed_scene(
        prev_synced,
        next_window,
        doc_version~,
        base_generation=self.generation,
        target_generation=next_gen,
      )
      (delta, count_affected_shapes(prev_synced.nodes, next_window.nodes))
    }
  }
  if budget.max_ops_per_frame > 0 &&
    frame.ops().length() > budget.max_ops_per_frame {
    return Err(
      "ops_per_frame_over_budget: ops=\{frame.ops().length()}/\{budget.max_ops_per_frame}",
    )
  }
  self.last_visited_slides = 1
  self.last_affected_shapes = affected_shapes
  self.last_built_content_nodes = next_window.nodes.length()
  self.last_theme_rev = state.theme_rev()
  self.last_slide_rev = slide_rev
  self.last_doc_version = doc_version
  self.last_slide_index = slide_index
  self.has_published_doc = true
  self.last_doc_id = doc_id
  self.prev_state = Some(state)
  self.prev_slide_data = Some(slide_data)
  self.prev_theme = Some(state.theme())
  self.last_slide_w_emu = state.slide_width_emu()
  self.last_slide_h_emu = state.slide_height_emu()
  self.last_viewport = Some(viewport)
  self.prev_font_sig = Some(font_sig)
  self.last_overlays = next_window.overlays
  self.prev_window = Some(next_window)
  self.generation = next_gen
  Ok(frame)
}

///|
/// Statelessly projects one visible slide as a full `Reset` frame for exact
/// node-by-node parity verification against incremental delta replay.
pub fn PptxSlideProjector::project_full_slide_window(
  self : PptxSlideProjector,
  state : @pmodel.PresentationState,
  slide_index : Int32,
  font_env : @fonts.LayoutFontEnv,
  viewport : @scene.ViewportSpec,
  doc_version~ : UInt64,
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let (window, _, _, _, _) = match
    build_slide_window(
      self.spec,
      state,
      slide_index,
      font_env,
      viewport,
      overlays,
      budget,
    ) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok(window.to_reset_frame(generation=1UL, doc_version~))
}
