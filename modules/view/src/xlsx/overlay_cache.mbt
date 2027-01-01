///|
/// Published-window content cache signature and zero-shape overlay fast path
/// for `XlsxWindowProjector`.

///|
priv struct PrimaryFaceSig {
  face_id : UInt64
  version : UInt64
  units_per_em : Int32
  ascent : Int32
  descent : Int32
  line_gap : Int32
}

///|
impl Eq for PrimaryFaceSig with fn equal(self, other) {
  self.face_id == other.face_id &&
  self.version == other.version &&
  self.units_per_em == other.units_per_em &&
  self.ascent == other.ascent &&
  self.descent == other.descent &&
  self.line_gap == other.line_gap
}

///|
fn capture_primary_face_sig(
  font_env : @fonts.LayoutFontEnv,
  style : @text.TextStyle,
) -> PrimaryFaceSig? {
  match
    font_env.primary_face_metrics(
      preferred_family=style.font_family,
      weight=style.weight,
      italic=style.italic,
    ) {
    Some(f) =>
      Some(PrimaryFaceSig::{
        face_id: f.face_id,
        version: f.version,
        units_per_em: f.units_per_em,
        ascent: f.ascent,
        descent: f.descent,
        line_gap: f.line_gap,
      })
    None => None
  }
}

///|
priv struct FontEnvSignature {
  primary_family : String
  fallback_families : ReadOnlyArray[String]
  language : String
  compat_mode : String
  shaping_flags : UInt32
  primary_face : PrimaryFaceSig?
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
}

///|
fn build_font_env_signature(
  font_env : @fonts.LayoutFontEnv,
  style : @text.TextStyle,
  used_faces_map : Map[@fonts.FontFaceRef, Bool],
  missed_cps_map : Map[UInt32, Bool],
) -> FontEnvSignature {
  let used_faces : Array[@fonts.FontFaceRef] = Array(
    capacity=used_faces_map.length(),
  )
  used_faces_map.each((r, _) => used_faces.push(r))
  let missed_codepoints : Array[UInt32] = Array(
    capacity=missed_cps_map.length(),
  )
  missed_cps_map.each((cp, _) => missed_codepoints.push(cp))
  FontEnvSignature::{
    primary_family: font_env.primary_family,
    fallback_families: font_env.fallback_families,
    language: font_env.language,
    compat_mode: font_env.compat_mode,
    shaping_flags: font_env.shaping_flags,
    primary_face: capture_primary_face_sig(font_env, style),
    used_faces: ReadOnlyArray::from_array(used_faces),
    missed_codepoints: ReadOnlyArray::from_array(missed_codepoints),
  }
}

///|
fn FontEnvSignature::matches(
  self : FontEnvSignature,
  style : @text.TextStyle,
  font_env : @fonts.LayoutFontEnv,
) -> Bool {
  self.primary_family == font_env.primary_family &&
  self.fallback_families == font_env.fallback_families &&
  self.language == font_env.language &&
  self.compat_mode == font_env.compat_mode &&
  self.shaping_flags == font_env.shaping_flags &&
  self.primary_face == capture_primary_face_sig(font_env, style) &&
  font_env.dependency_still_valid(
    self.used_faces,
    self.missed_codepoints,
    style.font_family,
    weight=style.weight,
    italic=style.italic,
    expected_language=self.language,
    expected_compat_mode=self.compat_mode,
    expected_shaping_flags=self.shaping_flags,
  )
}

///|
priv struct WindowBudgetFootprint {
  max_tile_region_id : UInt64
  max_tile_nodes : Int32
  max_tile_resources : Int32
  max_tile_bytes : Int32
  total_nodes : Int32
  total_resources : Int32
  total_bytes : Int32
}

///|
fn WindowBudgetFootprint::check(
  self : WindowBudgetFootprint,
  budget : @scene.WindowBudget,
) -> Result[Unit, String] {
  if (
      budget.max_resident_nodes > 0 &&
      self.max_tile_nodes > budget.max_resident_nodes
    ) ||
    (
      budget.max_resident_resources > 0 &&
      self.max_tile_resources > budget.max_resident_resources
    ) ||
    (
      budget.max_resident_bytes > 0 &&
      self.max_tile_bytes > budget.max_resident_bytes
    ) {
    return Err(
      "single_tile_over_budget: region=\{self.max_tile_region_id} nodes=\{self.max_tile_nodes}/\{budget.max_resident_nodes} resources=\{self.max_tile_resources}/\{budget.max_resident_resources} bytes=\{self.max_tile_bytes}/\{budget.max_resident_bytes}",
    )
  }
  if budget.max_resident_nodes > 0 &&
    self.total_nodes > budget.max_resident_nodes {
    return Err(
      "window_over_budget: nodes=\{self.total_nodes}/\{budget.max_resident_nodes}",
    )
  }
  if budget.max_resident_resources > 0 &&
    self.total_resources > budget.max_resident_resources {
    return Err(
      "window_over_budget: resources=\{self.total_resources}/\{budget.max_resident_resources}",
    )
  }
  if budget.max_resident_bytes > 0 &&
    self.total_bytes > budget.max_resident_bytes {
    return Err(
      "window_over_budget: bytes=\{self.total_bytes}/\{budget.max_resident_bytes}",
    )
  }
  Ok(())
}

///|
priv struct PublishedWindowKey {
  source_view : @formula.EffectiveSheetView
  sheet_name : String
  content_version : UInt64
  calc_version : UInt64
  is_stale_manual : Bool
  viewport : @scene.ViewportSpec
  merge_ranges : ReadOnlyArray[@store.MergeRange]
  font_sig : FontEnvSignature
  footprint : WindowBudgetFootprint
}

///|
fn PublishedWindowKey::matches_request(
  self : PublishedWindowKey,
  view : @formula.EffectiveSheetView,
  viewport : @scene.ViewportSpec,
  style : @text.TextStyle,
  font_env : @fonts.LayoutFontEnv,
) -> Bool {
  self.source_view.same_source(view) &&
  self.sheet_name == view.sheet_name() &&
  self.content_version == view.content_version() &&
  self.calc_version == view.calc_version() &&
  self.is_stale_manual == view.is_stale_manual() &&
  self.viewport == viewport &&
  self.merge_ranges == view.merge_ranges() &&
  self.font_sig.matches(style, font_env)
}

///|
priv struct BuildStats {
  mut visited_cells : Int32
  mut visited_tiles : Int32
  mut shape_calls : Int32
  mut built_content_nodes : Int32
}

///|
fn BuildStats::new() -> BuildStats {
  BuildStats::{
    visited_cells: 0,
    visited_tiles: 0,
    shape_calls: 0,
    built_content_nodes: 0,
  }
}

///|
/// Emit an overlay-only `SceneFrame::Delta` against the last successfully
/// published window with zero text shaping and zero content node builds.
/// Leaves `generation` and `prev_window` unchanged on error or budget overflow.
pub fn XlsxWindowProjector::project_overlays_only(
  self : XlsxWindowProjector,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  doc_version~ : UInt64,
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let prev = match self.prev_window {
    Some(w) => w
    None => return Err("no_published_window")
  }
  let key = match self.published_key {
    Some(k) => k
    None => return Err("no_published_window")
  }
  if doc_version != key.content_version {
    return Err(
      "doc_version_mismatch: published=\{key.content_version}, got=\{doc_version}",
    )
  }
  if !key.source_view.is_fresh() {
    return Err("stale_effective_sheet_view")
  }
  match key.footprint.check(budget) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if overlays.length() > @scene.MAX_OVERLAYS {
    return Err(
      "overlays_over_limit: count=\{overlays.length()}/\{@scene.MAX_OVERLAYS}",
    )
  }
  let screen_overlays : Array[@scene.OverlayItem] = Array(
    capacity=overlays.length(),
  )
  for ov in overlays {
    let transformed = ov.transform_by_viewport(prev.viewport)
    if !transformed.is_finite() {
      return Err("non_finite_overlay")
    }
    screen_overlays.push(transformed)
  }
  if budget.max_ops_per_frame > 0 && 1 > budget.max_ops_per_frame {
    return Err("ops_per_frame_over_budget: ops=1/\{budget.max_ops_per_frame}")
  }
  let next_overlays = ReadOnlyArray::from_array(screen_overlays)
  let next_gen = self.generation + 1UL
  let frame = @scene.SceneFrame::Delta(
    base_generation=self.generation,
    target_generation=next_gen,
    doc_version~,
    required_resources=[],
    ops=[@scene.UpdateOverlay(next_overlays)],
  )
  self.prev_overlays = next_overlays
  self.generation = next_gen
  self.last_visited_cells = 0
  self.last_visited_tiles = 0
  self.last_shape_calls = 0
  self.last_built_content_nodes = 0
  Ok(frame)
}

///|
fn XlsxWindowProjector::commit_window(
  self : XlsxWindowProjector,
  next_window : @scene.WindowedScene,
  next_key : PublishedWindowKey,
  stats : BuildStats,
  vis_rows : (Int32, Int32),
  vis_cols : (Int32, Int32),
  doc_version : UInt64,
  budget : @scene.WindowBudget,
) -> Result[@scene.SceneFrame, String] {
  let next_gen = self.generation + 1UL
  let raw_frame = match self.prev_window {
    None => next_window.to_reset_frame(generation=next_gen, doc_version~)
    Some(prev) =>
      @scene.diff_windowed_scene(
        prev,
        next_window,
        doc_version~,
        base_generation=self.generation,
        target_generation=next_gen,
      )
  }
  let frame = match raw_frame {
    @scene.Delta(
      base_generation~,
      target_generation~,
      doc_version~,
      required_resources~,
      ops~,
    ) if self.prev_overlays != next_window.overlays => {
      let mut has_overlay = false
      for op in ops {
        if op.is_overlay() {
          has_overlay = true
          break
        }
      }
      if has_overlay {
        raw_frame
      } else {
        let patched : Array[@scene.SceneDeltaOp] = Array(
          capacity=ops.length() + 1,
        )
        for op in ops {
          patched.push(op)
        }
        patched.push(@scene.UpdateOverlay(next_window.overlays))
        @scene.Delta(
          base_generation~,
          target_generation~,
          doc_version~,
          required_resources~,
          ops=ReadOnlyArray::from_array(patched),
        )
      }
    }
    _ => raw_frame
  }
  if budget.max_ops_per_frame > 0 &&
    frame.ops().length() > budget.max_ops_per_frame {
    return Err(
      "ops_per_frame_over_budget: ops=\{frame.ops().length()}/\{budget.max_ops_per_frame}",
    )
  }
  self.last_visited_cells = stats.visited_cells
  self.last_visited_tiles = stats.visited_tiles
  self.last_shape_calls = stats.shape_calls
  self.last_built_content_nodes = stats.built_content_nodes
  self.last_visible_rows = vis_rows
  self.last_visible_cols = vis_cols
  self.prev_window = Some(next_window)
  self.prev_overlays = next_window.overlays
  self.published_key = Some(next_key)
  self.generation = next_gen
  Ok(frame)
}
