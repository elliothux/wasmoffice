///|
/// O(log P + K) windowed scene projector from `@docx.PaginationOutput` to
/// `@scene.WindowedScene` / WOSC v2 `SceneFrame` deltas.
/// Never scans all `P` pages; only visible pages plus `prefetch_margin` are visited.

///|
let docx_page_bg : @scene.Rgba8 = {
  r: b'\xFF',
  g: b'\xFF',
  b: b'\xFF',
  a: b'\xFF',
}

///|
let docx_page_border : @scene.Rgba8 = {
  r: b'\xD0',
  g: b'\xD5',
  b: b'\xDD',
  a: b'\xFF',
}

///|
let docx_float_border : @scene.Rgba8 = {
  r: b'\x98',
  g: b'\xA2',
  b: b'\xB3',
  a: b'\xFF',
}

///|
let docx_table_border : @scene.Rgba8 = {
  r: b'\xB8',
  g: b'\xC0',
  b: b'\xCC',
  a: b'\xFF',
}

///|
let docx_rule_color : @scene.Rgba8 = {
  r: b'\x47',
  g: b'\x54',
  b: b'\x67',
  a: b'\xFF',
}

///|
let docx_text_color : @scene.Rgba8 = {
  r: b'\x10',
  g: b'\x18',
  b: b'\x28',
  a: b'\xFF',
}

///|
/// Page geometry parameters used by `DocxWindowProjector` to map viewport Y
/// ranges directly to page indices in O(1).
#derive(Eq, Debug)
pub(all) struct DocxPageViewSpec {
  page_width : Double
  page_height : Double
  page_gap : Double
}

///|
pub fn DocxPageViewSpec::default() -> DocxPageViewSpec {
  { page_width: 612.0, page_height: 792.0, page_gap: 16.0, }
}

///|
pub fn DocxPageViewSpec::from_section(
  section : SectionLayoutSpec,
  page_gap~ : Double = 16.0,
) -> DocxPageViewSpec {
  {
    page_width: section.page_width,
    page_height: section.page_height,
    page_gap: page_gap.max(0.0),
  }
}

///|
/// Stateful windowed projector tracking only the previous visible window so it
/// can emit compact WOSC v2 deltas and 0-content-byte overlay updates.
pub struct DocxWindowProjector {
  spec : DocxPageViewSpec
  mut prev_window : @scene.WindowedScene?
  mut generation : UInt64
  mut last_visited_pages : Int32
  mut last_built_content_nodes : Int32
  mut last_doc_version : UInt64
  mut last_page_count : Int32
  mut last_viewport : @scene.ViewportSpec?
  mut prev_output : PaginationOutput?
  mut last_overlays : ReadOnlyArray[@scene.OverlayItem]
}

///|
pub fn DocxWindowProjector::new(
  spec~ : DocxPageViewSpec = DocxPageViewSpec::default(),
) -> DocxWindowProjector {
  {
    spec,
    prev_window: None,
    generation: 0UL,
    last_visited_pages: 0,
    last_built_content_nodes: 0,
    last_doc_version: 0UL,
    last_page_count: 0,
    last_viewport: None,
    prev_output: None,
    last_overlays: [],
  }
}

///|
pub fn DocxWindowProjector::current_generation(
  self : DocxWindowProjector,
) -> UInt64 {
  self.generation
}

///|
pub fn DocxWindowProjector::last_visited_pages(
  self : DocxWindowProjector,
) -> Int32 {
  self.last_visited_pages
}

///|
pub fn DocxWindowProjector::last_built_content_nodes(
  self : DocxWindowProjector,
) -> Int32 {
  self.last_built_content_nodes
}

///|
pub fn DocxWindowProjector::reset(self : DocxWindowProjector) -> Unit {
  self.prev_window = None
  self.generation = 0UL
  self.last_visited_pages = 0
  self.last_built_content_nodes = 0
  self.last_doc_version = 0UL
  self.last_page_count = 0
  self.last_viewport = None
  self.prev_output = None
  self.last_overlays = []
}

///|
fn make_docx_node_id(region_id : UInt64, slot : Int32) -> UInt64 {
  (region_id << 32) | slot.reinterpret_as_uint().to_uint64()
}

///|
fn saturating_add_budget(a : Int32, b : Int32) -> Int32 {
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
fn visible_page_range(
  spec : DocxPageViewSpec,
  total_pages : Int32,
  viewport : @scene.ViewportSpec,
) -> (Int32, Int32) {
  if total_pages <= 0 || viewport.width <= 0.0 || viewport.height <= 0.0 {
    return (0, -1)
  }
  let stride = spec.page_height + spec.page_gap
  if stride <= 0.0 || !@scene.is_finite_double(stride) {
    return (0, -1)
  }
  let rect = viewport.prefetch_rect()
  // Check horizontal overlap with the page column [0, page_width].
  if rect.x + rect.w <= 0.0 || rect.x >= spec.page_width {
    return (0, -1)
  }
  let y_lo = rect.y
  let y_hi = rect.y + rect.h
  if y_hi <= 0.0 {
    return (0, -1)
  }
  let raw_first = (y_lo / stride).floor()
  let first = if raw_first < 0.0 {
    0
  } else if raw_first >= total_pages.to_double() {
    return (0, -1)
  } else {
    raw_first.to_int()
  }
  let raw_last = ((y_hi - 1.0e-9) / stride).floor()
  let last = if raw_last < 0.0 {
    return (0, -1)
  } else if raw_last >= (total_pages - 1).to_double() {
    total_pages - 1
  } else {
    raw_last.to_int()
  }
  // Refine boundaries to skip pure gap space above `first` or below `last`.
  let mut lo = first
  while lo <= last && lo.to_double() * stride + spec.page_height <= y_lo {
    lo += 1
  }
  let mut hi = last
  while hi >= lo && hi.to_double() * stride >= y_hi {
    hi -= 1
  }
  (lo, hi)
}

///|
fn emit_placed_line_nodes(
  placed : PlacedLine,
  page_y : Double,
  region_id : UInt64,
  next_slot : Ref[Int32],
  out : Array[@scene.DrawNode],
  page_resources : Map[@scene.ResourceRef, Bool],
) -> Unit {
  let abs_y = page_y + placed.y
  match placed.kind {
    TableHeader | TableCell => {
      let rect : @scene.Rect = {
        x: placed.x,
        y: abs_y,
        w: placed.width,
        h: placed.height,
      }
      let slot = next_slot.val
      next_slot.val += 1
      out.push({
        id: make_docx_node_id(region_id, slot),
        region_id,
        spatial_id: 1U,
        clip_id: 0U,
        style_id: 0U,
        z_order: 2,
        bounds: rect,
        resource_refs: [],
        op: @scene.StrokeRect(
          rect~,
          stroke_w=0.5,
          color=docx_table_border,
          raster_mode=@scene.Integer,
        ),
      })
    }
    _ => ()
  }
  let glyphs = placed.line.glyphs
  if glyphs.is_empty() {
    return
  }
  let font_size = (placed.line.ascent + placed.line.descent).max(1.0)
  let baseline_y = abs_y + placed.line.ascent
  let mut idx = 0
  while idx < glyphs.length() {
    let face_id = glyphs[idx].face_id
    let face_ver = glyphs[idx].face_version
    let run : Array[@scene.GlyphPos] = []
    let mut min_x = placed.x + glyphs[idx].x
    let mut max_x = min_x + glyphs[idx].advance.max(0.0)
    while idx < glyphs.length() &&
          glyphs[idx].face_id == face_id &&
          glyphs[idx].face_version == face_ver {
      let g = glyphs[idx]
      let gx = placed.x + g.x
      let gy = baseline_y + g.y
      if gx < min_x {
        min_x = gx
      }
      let right = gx + g.advance.max(0.0)
      if right > max_x {
        max_x = right
      }
      run.push({ glyph_id: g.glyph_id, x: gx, y: gy, })
      idx += 1
    }
    let res_ref = @scene.ResourceRef::new(face_id, face_ver, @scene.FontFace)
    page_resources[res_ref] = true
    let bounds : @scene.Rect = {
      x: min_x,
      y: abs_y,
      w: (max_x - min_x).max(0.0),
      h: placed.height.max(1.0),
    }
    let slot = next_slot.val
    next_slot.val += 1
    out.push({
      id: make_docx_node_id(region_id, slot),
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 10,
      bounds,
      resource_refs: [res_ref],
      op: @scene.Glyphs(
        face_id~,
        face_ver~,
        font_size~,
        color=docx_text_color,
        integer_snap=true,
        glyphs=ReadOnlyArray::from_array(run),
      ),
    })
  }
}

///|
fn project_single_page(
  page : PageLayout,
  page_idx : Int32,
  spec : DocxPageViewSpec,
  budget : @scene.WindowBudget,
) -> Result[(Array[@scene.DrawNode], Array[@scene.ResourceRef], Int32), String] {
  let region_id = (page_idx + 1).to_uint64()
  let page_y = page_idx.to_double() * (spec.page_height + spec.page_gap)
  let page_rect : @scene.Rect = {
    x: 0.0,
    y: page_y,
    w: spec.page_width,
    h: spec.page_height,
  }
  let nodes : Array[@scene.DrawNode] = []
  let resources : Map[@scene.ResourceRef, Bool] = Map([])
  let next_slot : Ref[Int32] = { val: 0, }
  let bg_slot = next_slot.val
  next_slot.val += 1
  nodes.push({
    id: make_docx_node_id(region_id, bg_slot),
    region_id,
    spatial_id: 1U,
    clip_id: 0U,
    style_id: 0U,
    z_order: 0,
    bounds: page_rect,
    resource_refs: [],
    op: @scene.FillRect(rect=page_rect, color=docx_page_bg),
  })
  let border_slot = next_slot.val
  next_slot.val += 1
  nodes.push({
    id: make_docx_node_id(region_id, border_slot),
    region_id,
    spatial_id: 1U,
    clip_id: 0U,
    style_id: 0U,
    z_order: 1,
    bounds: page_rect,
    resource_refs: [],
    op: @scene.StrokeRect(
      rect=page_rect,
      stroke_w=1.0,
      color=docx_page_border,
      raster_mode=@scene.Integer,
    ),
  })
  for fl in page.floats {
    let frect : @scene.Rect = {
      x: fl.x,
      y: page_y + fl.y,
      w: fl.width,
      h: fl.height,
    }
    let slot = next_slot.val
    next_slot.val += 1
    nodes.push({
      id: make_docx_node_id(region_id, slot),
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 2,
      bounds: frect,
      resource_refs: [],
      op: @scene.StrokeRect(
        rect=frect,
        stroke_w=0.75,
        color=docx_float_border,
        raster_mode=@scene.Integer,
      ),
    })
  }
  if !page.footnote_lines.is_empty() {
    let first_fn = page.footnote_lines[0]
    let rule_y = page_y + first_fn.y - 4.0
    let rule_w = 144.0.min((spec.page_width - first_fn.x).max(0.0))
    let slot = next_slot.val
    next_slot.val += 1
    nodes.push({
      id: make_docx_node_id(region_id, slot),
      region_id,
      spatial_id: 1U,
      clip_id: 0U,
      style_id: 0U,
      z_order: 3,
      bounds: { x: first_fn.x, y: rule_y, w: rule_w, h: 1.0, },
      resource_refs: [],
      op: @scene.TextRule(
        x0=first_fn.x,
        y0=rule_y,
        x1=first_fn.x + rule_w,
        y1=rule_y,
        thickness=0.75,
        color=docx_rule_color,
        integer_snap=true,
      ),
    })
  }
  for l in page.header_lines {
    emit_placed_line_nodes(l, page_y, region_id, next_slot, nodes, resources)
  }
  for l in page.body_lines {
    emit_placed_line_nodes(l, page_y, region_id, next_slot, nodes, resources)
  }
  for l in page.footnote_lines {
    emit_placed_line_nodes(l, page_y, region_id, next_slot, nodes, resources)
  }
  for l in page.footer_lines {
    emit_placed_line_nodes(l, page_y, region_id, next_slot, nodes, resources)
  }
  let mut page_bytes = 0
  for node in nodes {
    page_bytes = saturating_add_budget(
      page_bytes,
      @scene.estimate_node_bytes(node),
    )
  }
  let res_list : Array[@scene.ResourceRef] = []
  resources.each((r, _) => res_list.push(r))
  if (
      budget.max_resident_nodes > 0 &&
      nodes.length() > budget.max_resident_nodes
    ) ||
    (
      budget.max_resident_resources > 0 &&
      res_list.length() > budget.max_resident_resources
    ) ||
    (budget.max_resident_bytes > 0 && page_bytes > budget.max_resident_bytes) {
    return Err(
      "single_page_over_budget: page=\{page.page_number} nodes=\{nodes.length()}/\{budget.max_resident_nodes} resources=\{res_list.length()}/\{budget.max_resident_resources} bytes=\{page_bytes}/\{budget.max_resident_bytes}",
    )
  }
  Ok((nodes, res_list, page_bytes))
}

///|
fn build_docx_window(
  spec : DocxPageViewSpec,
  output : PaginationOutput,
  viewport : @scene.ViewportSpec,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  budget : @scene.WindowBudget,
) -> Result[(@scene.WindowedScene, Int32), String] {
  if !viewport.is_valid() {
    return Err("invalid_viewport")
  }
  let (first_page, last_page) = visible_page_range(
    spec,
    output.page_count(),
    viewport,
  )
  let spatials : Map[UInt32, @scene.Mat2D] = Map([])
  spatials[1U] = viewport.to_spatial_matrix()
  let clips : Map[UInt32, @scene.ClipSpec] = Map([])
  let styles : Map[UInt32, @scene.StyleSpec] = Map([])
  let nodes : Map[UInt64, @scene.DrawNode] = Map([])
  let window_resources : Map[@scene.ResourceRef, Bool] = Map([])
  let mut visited = 0
  if first_page <= last_page {
    for page_idx in first_page..<=last_page {
      visited += 1
      let page = output.page_at(page_idx) catch {
        err => return Err("page_lookup_failed: \{Repr(err)}")
      }
      let (page_nodes, page_res, _) = match
        project_single_page(page, page_idx, spec, budget) {
        Err(e) => return Err(e)
        Ok(v) => v
      }
      for n in page_nodes {
        nodes[n.id] = n
      }
      for r in page_res {
        window_resources[r] = true
      }
    }
  }
  let screen_overlays : Array[@scene.OverlayItem] = Array(
    capacity=overlays.length(),
  )
  for ov in overlays {
    screen_overlays.push(ov.transform_by_viewport(viewport))
  }
  let window = @scene.WindowedScene::new(
    viewport,
    spatials,
    clips,
    styles,
    nodes,
    ReadOnlyArray::from_array(screen_overlays),
  )
  if budget.max_resident_nodes > 0 &&
    window.nodes.length() > budget.max_resident_nodes {
    return Err(
      "window_over_budget: nodes=\{window.nodes.length()}/\{budget.max_resident_nodes}",
    )
  }
  if budget.max_resident_resources > 0 &&
    window_resources.length() > budget.max_resident_resources {
    return Err(
      "window_over_budget: resources=\{window_resources.length()}/\{budget.max_resident_resources}",
    )
  }
  if budget.max_resident_bytes > 0 &&
    window.estimated_bytes > budget.max_resident_bytes {
    return Err(
      "window_over_budget: bytes=\{window.estimated_bytes}/\{budget.max_resident_bytes}",
    )
  }
  Ok((window, visited))
}

///|
fn transform_overlays(
  overlays : ReadOnlyArray[@scene.OverlayItem],
  viewport : @scene.ViewportSpec,
) -> ReadOnlyArray[@scene.OverlayItem] {
  let screen_overlays : Array[@scene.OverlayItem] = Array(
    capacity=overlays.length(),
  )
  for ov in overlays {
    screen_overlays.push(ov.transform_by_viewport(viewport))
  }
  ReadOnlyArray::from_array(screen_overlays)
}

///|
fn check_window_budget_for_prev(
  prev : @scene.WindowedScene,
  budget : @scene.WindowBudget,
) -> Bool {
  if budget.max_resident_nodes > 0 &&
    prev.nodes.length() > budget.max_resident_nodes {
    return false
  }
  if budget.max_resident_resources > 0 &&
    prev.required_resources.length() > budget.max_resident_resources {
    return false
  }
  if budget.max_resident_bytes > 0 &&
    prev.estimated_bytes > budget.max_resident_bytes {
    return false
  }
  true
}

///|
fn DocxWindowProjector::emit_overlay_only_frame(
  self : DocxWindowProjector,
  viewport : @scene.ViewportSpec,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  doc_version : UInt64,
  budget : @scene.WindowBudget,
) -> Result[@scene.SceneFrame, String] {
  let screen_overlays = transform_overlays(overlays, viewport)
  let ops : ReadOnlyArray[@scene.SceneDeltaOp] = if self.last_overlays ==
    screen_overlays {
    []
  } else {
    [@scene.UpdateOverlay(screen_overlays)]
  }
  if budget.max_ops_per_frame > 0 && ops.length() > budget.max_ops_per_frame {
    return Err(
      "ops_per_frame_over_budget: ops=\{ops.length()}/\{budget.max_ops_per_frame}",
    )
  }
  let next_gen = self.generation + 1UL
  let frame = @scene.Delta(
    base_generation=self.generation,
    target_generation=next_gen,
    doc_version~,
    required_resources=[],
    ops~,
  )
  self.last_visited_pages = 0
  self.last_built_content_nodes = 0
  self.last_overlays = screen_overlays
  self.generation = next_gen
  Ok(frame)
}

///|
/// Projects only volatile document-space overlays against the last published
/// viewport without inspecting pages or building content draw nodes.
///
/// Fails without advancing `generation` or cached window state if no window
/// has been published yet, if `doc_version` mismatches, or if `budget` rejects
/// the delta frame.
pub fn DocxWindowProjector::project_overlays_only(
  self : DocxWindowProjector,
  overlays : ReadOnlyArray[@scene.OverlayItem],
  doc_version~ : UInt64,
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  guard self.prev_window is Some(_) && self.last_viewport is Some(vp) else {
    return Err("no_published_window")
  }
  if doc_version != self.last_doc_version {
    return Err(
      "doc_version_mismatch: published=\{self.last_doc_version}, got=\{doc_version}",
    )
  }
  self.emit_overlay_only_frame(vp, overlays, doc_version, budget)
}

///|
/// Projects the visible viewport window incrementally against the previous
/// projected window, emitting a `Reset` on first call or a compact `Delta`
/// thereafter. When `viewport`, `doc_version`, and visible layout identity are
/// unchanged, emits an overlay-only delta without rebuilding page draw nodes.
/// Overlays are supplied in document coordinates and mapped via `viewport`.
pub fn DocxWindowProjector::project_window(
  self : DocxWindowProjector,
  output : PaginationOutput,
  viewport : @scene.ViewportSpec,
  doc_version~ : UInt64,
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  if !viewport.is_valid() {
    return Err("invalid_viewport")
  }
  let page_count = output.page_count()
  if self.prev_window is Some(prev) &&
    self.prev_output is Some(prev_out) &&
    physical_equal(prev_out, output) &&
    self.last_viewport == Some(viewport) &&
    self.last_doc_version == doc_version &&
    self.last_page_count == page_count &&
    check_window_budget_for_prev(prev, budget) {
    return self.emit_overlay_only_frame(viewport, overlays, doc_version, budget)
  }
  let (next_window, visited) = match
    build_docx_window(self.spec, output, viewport, overlays, budget) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let next_gen = self.generation + 1UL
  let frame = match self.prev_window {
    None => next_window.to_reset_frame(generation=next_gen, doc_version~)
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
      @scene.diff_windowed_scene(
        prev_synced,
        next_window,
        doc_version~,
        base_generation=self.generation,
        target_generation=next_gen,
      )
    }
  }
  if budget.max_ops_per_frame > 0 &&
    frame.ops().length() > budget.max_ops_per_frame {
    return Err(
      "ops_per_frame_over_budget: ops=\{frame.ops().length()}/\{budget.max_ops_per_frame}",
    )
  }
  self.last_visited_pages = visited
  self.last_built_content_nodes = next_window.nodes.length()
  self.last_doc_version = doc_version
  self.last_page_count = page_count
  self.last_viewport = Some(viewport)
  self.prev_output = Some(output)
  self.last_overlays = next_window.overlays
  self.prev_window = Some(next_window)
  self.generation = next_gen
  Ok(frame)
}

///|
/// Statelessly projects the full visible window as a `Reset` frame for
/// node-by-node parity checks against delta replay.
pub fn DocxWindowProjector::project_full_window(
  self : DocxWindowProjector,
  output : PaginationOutput,
  viewport : @scene.ViewportSpec,
  doc_version~ : UInt64,
  overlays~ : ReadOnlyArray[@scene.OverlayItem] = [],
  budget~ : @scene.WindowBudget = @scene.WindowBudget::default(),
) -> Result[@scene.SceneFrame, String] {
  let (window, _) = match
    build_docx_window(self.spec, output, viewport, overlays, budget) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  Ok(window.to_reset_frame(generation=1UL, doc_version~))
}
