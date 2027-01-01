///|
/// Stateful on-demand visible PDF page projector owning a `PdfResourceCache`,
/// tracking `(doc_id, doc_version, state_identity, page_index, rotation, font_env_sig, last_window)`,
/// emitting `Reset` on first/page-switch/rotation-change and exact `NoOp` / `Patch`
/// deltas otherwise.

///|
priv struct PdfFontEnvSignature {
  primary_family : String
  fallback_families : ReadOnlyArray[String]
  language : String
  compat_mode : String
  shaping_flags : UInt32
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
  resolved_fonts : ReadOnlyArray[(String, UInt64?, UInt64?)]
}

///|
fn PdfFontEnvSignature::matches(
  self : PdfFontEnvSignature,
  font_env : @fonts.LayoutFontEnv,
) -> Bool {
  if self.primary_family != font_env.primary_family ||
    self.fallback_families != font_env.fallback_families ||
    self.language != font_env.language ||
    self.compat_mode != font_env.compat_mode ||
    self.shaping_flags != font_env.shaping_flags {
    return false
  }
  for fref in self.used_faces {
    match font_env.get_face(fref.face_id) {
      Some(face) if face.version == fref.version => ()
      _ => return false
    }
  }
  for cp in self.missed_codepoints {
    let r = font_env.resolve_glyph(cp)
    if !r.is_missing {
      return false
    }
  }
  for entry in self.resolved_fonts {
    let (base_font, expected_id, expected_ver) = entry
    let (stripped_family, weight, italic) = parse_base_font_style(base_font)
    let clean_base = strip_subset_prefix(base_font)
    let cur = match
      font_env.primary_face_metrics(
        preferred_family=clean_base,
        weight~,
        italic~,
      ) {
      Some(f) if face_matches_pdf_font(f, base_font, stripped_family) => Some(f)
      _ =>
        match
          font_env.primary_face_metrics(
            preferred_family=stripped_family,
            weight~,
            italic~,
          ) {
          Some(f) if face_matches_pdf_font(f, base_font, stripped_family) =>
            Some(f)
          _ => None
        }
    }
    match (cur, expected_id, expected_ver) {
      (None, None, None) => ()
      (Some(f), Some(id), Some(ver)) if f.face_id == id && f.version == ver =>
        ()
      _ => return false
    }
  }
  true
}

///|
/// Stateful projector rendering one visible PDF page at a time to WOSC v2.
pub struct PdfPageProjector {
  cache : PdfResourceCache
  priv mut has_published : Bool
  priv mut generation : UInt64
  priv mut last_container : @pdf_reader.PdfContainer?
  priv mut last_state : @pdf_model.PdfState?
  priv mut last_source_version : @base.VersionId?
  priv mut last_doc_id : UInt64
  priv mut last_doc_version : UInt64
  priv mut last_state_identity : @transaction.StateIdentity?
  priv mut last_page_index : Int32
  priv mut last_rotation : Int32
  priv mut last_viewport : @scene.ViewportSpec?
  priv mut last_font_sig : PdfFontEnvSignature?
  priv mut last_window : @scene.WindowedScene?
  priv mut last_result : PdfPagePreviewResult?
}

///|
pub fn PdfPageProjector::new(
  budget~ : PdfPreviewBudget = PdfPreviewBudget::default(),
) -> PdfPageProjector {
  {
    cache: PdfResourceCache::new(budget~),
    has_published: false,
    generation: 0UL,
    last_container: None,
    last_state: None,
    last_source_version: None,
    last_doc_id: 0UL,
    last_doc_version: 0UL,
    last_state_identity: None,
    last_page_index: -1,
    last_rotation: 0,
    last_viewport: None,
    last_font_sig: None,
    last_window: None,
    last_result: None,
  }
}

///|
/// Return a snapshot of live decode, residency, peak, and eviction metrics.
pub fn PdfPageProjector::metrics(self : PdfPageProjector) -> PdfPreviewMetrics {
  self.cache.metrics()
}

///|
/// Return the resource cache refcount for `obj_ref` (useful for lifecycle verification).
pub fn PdfPageProjector::resource_refcount(
  self : PdfPageProjector,
  obj_ref : @pdf_model.PdfObjRef,
) -> Int32 {
  self.cache.refcount_of(obj_ref)
}

///|
/// Update the set of visible pages whose shared resources remain retained.
/// Offscreen pages are released and zero-refcount resources are evicted immediately.
pub fn PdfPageProjector::set_visible_pages(
  self : PdfPageProjector,
  visible : ReadOnlyArray[Int32],
) -> Unit {
  self.cache.set_visible_pages(visible)
}

///|
/// Evict resources for every page other than the currently published page.
pub fn PdfPageProjector::evict_offscreen_pages(self : PdfPageProjector) -> Unit {
  if self.has_published && self.last_page_index >= 0 {
    self.cache.set_visible_pages([self.last_page_index])
  } else {
    self.cache.set_visible_pages([])
  }
}

///|
/// Release all tracked pages, evict all cached resources to zero bytes, and reset state.
pub fn PdfPageProjector::close(self : PdfPageProjector) -> Unit {
  self.cache.close()
  self.has_published = false
  self.generation = 0UL
  self.last_container = None
  self.last_state = None
  self.last_source_version = None
  self.last_doc_id = 0UL
  self.last_doc_version = 0UL
  self.last_state_identity = None
  self.last_page_index = -1
  self.last_rotation = 0
  self.last_viewport = None
  self.last_font_sig = None
  self.last_window = None
  self.last_result = None
}

///|
fn build_page_window(
  page_width : Double,
  page_height : Double,
  nodes : Map[UInt64, @scene.DrawNode],
  viewport_override : @scene.ViewportSpec?,
) -> @scene.WindowedScene {
  let vp : @scene.ViewportSpec = match viewport_override {
    Some(v) => v
    None =>
      {
        scroll_x: 0.0,
        scroll_y: 0.0,
        width: page_width,
        height: page_height,
        zoom: 1.0,
        prefetch_margin: 0.0,
      }
  }
  @scene.WindowedScene::new(vp, Map([]), Map([]), Map([]), nodes, [])
}

///|
/// Project one visible PDF page into WOSC v2, reusing cached resources and
/// skipping re-decoding when state, page, rotation, viewport, and fonts are unchanged.
pub fn PdfPageProjector::project_page(
  self : PdfPageProjector,
  container : @pdf_reader.PdfContainer,
  state : @pdf_model.PdfState,
  page_index : Int32,
  font_env : @fonts.LayoutFontEnv,
  doc_version~ : UInt64 = 1UL,
  state_identity? : @transaction.StateIdentity,
  viewport? : @scene.ViewportSpec,
) -> Result[PdfPagePreviewResult, String] {
  if container.security().is_encrypted || state.security().is_encrypted {
    return Err("encrypted_pdf_unsupported")
  }
  if viewport is Some(vp) && !vp.is_valid() {
    return Err("invalid_viewport")
  }
  let page_meta = match state.page_at(page_index) {
    Some(m) => m
    None => return Err("page_index_out_of_range: \{page_index}")
  }
  let rotation = (page_meta.effective_rotate % 360 + 360) % 360
  let doc_id = state.doc_id()
  let source_version = state.source_version()
  let box = match page_meta.crop_box {
    Some(cb) => cb
    None => page_meta.media_box
  }
  let (expected_w, expected_h, _) = page_viewport_transform(box, rotation)
  let target_vp : @scene.ViewportSpec = match viewport {
    Some(v) => v
    None =>
      {
        scroll_x: 0.0,
        scroll_y: 0.0,
        width: expected_w,
        height: expected_h,
        zoom: 1.0,
        prefetch_margin: 0.0,
      }
  }
  let same_container = match self.last_container {
    Some(prev_c) => physical_equal(prev_c, container)
    None => false
  }
  let same_doc = self.has_published &&
    same_container &&
    self.last_doc_id == doc_id &&
    self.last_source_version == Some(source_version)
  if self.has_published && !same_doc {
    // Drop cached resources across documents while keeping generation monotonic.
    self.cache.close()
    self.has_published = false
    self.last_container = None
    self.last_source_version = None
    self.last_window = None
    self.last_result = None
    self.last_font_sig = None
    self.last_state_identity = None
    self.last_state = None
  }
  let same_state_ref = match self.last_state {
    Some(prev_s) => physical_equal(prev_s, state)
    None => false
  }
  let same_identity = match (self.last_state_identity, state_identity) {
    (Some(prev_id), Some(cur_id)) => prev_id == cur_id
    (None, None) => same_state_ref
    _ => false
  }
  let same_page = same_doc && self.last_page_index == page_index
  let same_rot = same_page && self.last_rotation == rotation
  let same_ver = same_rot && self.last_doc_version == doc_version
  let same_id = same_ver && same_identity
  let same_vp = same_id && self.last_viewport == Some(target_vp)
  if same_vp {
    if self.last_font_sig is Some(fsig) &&
      fsig.matches(font_env) &&
      self.last_result is Some(prev_res) {
      let next_gen = self.generation + 1UL
      let noop_frame = @scene.Delta(
        base_generation=self.generation,
        target_generation=next_gen,
        doc_version~,
        required_resources=[],
        ops=[],
      )
      self.generation = next_gen
      return Ok({
        ..prev_res,
        scene_delta: noop_frame,
        metrics: self.cache.metrics(),
        was_incremental: true,
      })
    }
  } else if same_id {
    if self.last_font_sig is Some(fsig) &&
      fsig.matches(font_env) &&
      self.last_window is Some(prev_win) &&
      self.last_result is Some(prev_res) {
      if make_pdf_node_id(NODE_TAG_CHROME, page_index, 0UL) is Ok(root_id) &&
        prev_win.nodes.get(root_id) is Some(old_root) {
        let next_nodes : Map[UInt64, @scene.DrawNode] = Map(
          [],
          capacity=prev_win.nodes.length(),
        )
        prev_win.nodes.each((k, v) => next_nodes[k] = v)
        next_nodes[root_id] = {
          ..old_root,
          op: @scene.Transform(matrix=target_vp.to_spatial_matrix()),
        }
        let next_window = build_page_window(
          prev_res.page_width,
          prev_res.page_height,
          next_nodes,
          Some(target_vp),
        )
        let next_gen = self.generation + 1UL
        let patch_frame = @scene.diff_windowed_scene(
          prev_win,
          next_window,
          doc_version~,
          base_generation=self.generation,
          target_generation=next_gen,
        )
        let next_res : PdfPagePreviewResult = {
          ..prev_res,
          scene_delta: patch_frame,
          metrics: self.cache.metrics(),
          was_incremental: true,
        }
        self.generation = next_gen
        self.last_viewport = Some(target_vp)
        self.last_window = Some(next_window)
        self.last_result = Some(next_res)
        return Ok(next_res)
      }
    }
  }
  let interp = match
    interpret_visible_page(
      container,
      page_meta,
      rotation,
      self.cache,
      font_env,
      target_vp,
    ) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  self.cache.set_page_resources(page_index, interp.referenced_resources)
  let next_window = build_page_window(
    interp.page_width,
    interp.page_height,
    interp.nodes,
    Some(target_vp),
  )
  let force_reset = !same_rot
  let next_gen = self.generation + 1UL
  let (frame, was_incremental) = if force_reset {
    (next_window.to_reset_frame(generation=next_gen, doc_version~), false)
  } else {
    match self.last_window {
      None =>
        (next_window.to_reset_frame(generation=next_gen, doc_version~), false)
      Some(prev) =>
        (
          @scene.diff_windowed_scene(
            prev,
            next_window,
            doc_version~,
            base_generation=self.generation,
            target_generation=next_gen,
          ),
          true,
        )
    }
  }
  let font_sig : PdfFontEnvSignature = {
    primary_family: font_env.primary_family,
    fallback_families: font_env.fallback_families,
    language: font_env.language,
    compat_mode: font_env.compat_mode,
    shaping_flags: font_env.shaping_flags,
    used_faces: interp.used_faces,
    missed_codepoints: interp.missed_codepoints,
    resolved_fonts: interp.resolved_fonts,
  }
  let result : PdfPagePreviewResult = {
    page_index,
    page_id: page_meta.page_id,
    page_width: interp.page_width,
    page_height: interp.page_height,
    rotation: interp.rotation,
    status: pdf_preview_status(interp.diagnostics),
    diagnostics: interp.diagnostics,
    scene_delta: frame,
    images: interp.images,
    referenced_resources: interp.referenced_resources,
    metrics: self.cache.metrics(),
    was_incremental,
  }
  self.has_published = true
  self.generation = next_gen
  self.last_container = Some(container)
  self.last_state = Some(state)
  self.last_source_version = Some(source_version)
  self.last_doc_id = doc_id
  self.last_doc_version = doc_version
  self.last_state_identity = state_identity
  self.last_page_index = page_index
  self.last_rotation = interp.rotation
  self.last_viewport = Some(target_vp)
  self.last_font_sig = Some(font_sig)
  self.last_window = Some(next_window)
  self.last_result = Some(result)
  Ok(result)
}

///|
/// Statelessly project one visible PDF page as a full `Reset` frame for exact
/// node-by-node parity verification against incremental projections.
pub fn project_pdf_page_cold(
  container : @pdf_reader.PdfContainer,
  state : @pdf_model.PdfState,
  page_index : Int32,
  font_env : @fonts.LayoutFontEnv,
  doc_version~ : UInt64 = 1UL,
  viewport? : @scene.ViewportSpec,
  budget~ : PdfPreviewBudget = PdfPreviewBudget::default(),
) -> Result[PdfPagePreviewResult, String] {
  if container.security().is_encrypted || state.security().is_encrypted {
    return Err("encrypted_pdf_unsupported")
  }
  if viewport is Some(vp) && !vp.is_valid() {
    return Err("invalid_viewport")
  }
  let cache = PdfResourceCache::new(budget~)
  let page_meta = match state.page_at(page_index) {
    Some(m) => m
    None => return Err("page_index_out_of_range: \{page_index}")
  }
  let rotation = (page_meta.effective_rotate % 360 + 360) % 360
  let box = match page_meta.crop_box {
    Some(cb) => cb
    None => page_meta.media_box
  }
  let (expected_w, expected_h, _) = page_viewport_transform(box, rotation)
  let target_vp : @scene.ViewportSpec = match viewport {
    Some(v) => v
    None =>
      {
        scroll_x: 0.0,
        scroll_y: 0.0,
        width: expected_w,
        height: expected_h,
        zoom: 1.0,
        prefetch_margin: 0.0,
      }
  }
  let interp = match
    interpret_visible_page(
      container, page_meta, rotation, cache, font_env, target_vp,
    ) {
    Ok(r) => r
    Err(e) => return Err(e)
  }
  cache.set_page_resources(page_index, interp.referenced_resources)
  let window = build_page_window(
    interp.page_width,
    interp.page_height,
    interp.nodes,
    Some(target_vp),
  )
  let frame = window.to_reset_frame(generation=1UL, doc_version~)
  Ok({
    page_index,
    page_id: page_meta.page_id,
    page_width: interp.page_width,
    page_height: interp.page_height,
    rotation: interp.rotation,
    status: pdf_preview_status(interp.diagnostics),
    diagnostics: interp.diagnostics,
    scene_delta: frame,
    images: interp.images,
    referenced_resources: interp.referenced_resources,
    metrics: cache.metrics(),
    was_incremental: false,
  })
}
