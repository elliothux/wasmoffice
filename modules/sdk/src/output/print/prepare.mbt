///|
/// Print job validation, page selection, geometry layout, and font print-license enforcement
/// for `OP-OUT-001`.

///|
fn normalize_pdf_rotation(deg : Int32) -> Int32 raise @base.CoreError {
  if deg % 90 != 0 {
    raise @base.InvalidTarget(
      reason="pdf_rotation must be a multiple of 90 degrees, got \{deg}",
    )
  }
  let m = deg % 360
  if m < 0 {
    m + 360
  } else {
    m
  }
}

///|
fn resolve_paper_dimensions(
  paper_size : PrintPaperSize,
  orientation : PrintOrientation,
) -> (Double, Double) raise @base.CoreError {
  let (raw_w, raw_h) = paper_size.dimensions_pt()
  if !@scene.is_finite_double(raw_w) ||
    !@scene.is_finite_double(raw_h) ||
    raw_w <= 0.0 ||
    raw_h <= 0.0 {
    raise @base.InvalidTarget(
      reason="paper dimensions must be finite and > 0, got \{raw_w}x\{raw_h}",
    )
  }
  let min_dim = raw_w.min(raw_h)
  let max_dim = raw_w.max(raw_h)
  match orientation {
    Portrait => (min_dim, max_dim)
    Landscape => (max_dim, min_dim)
  }
}

///|
fn validate_config(
  config : PrintJobConfig,
) -> (Double, Double, Int32) raise @base.CoreError {
  let (paper_w, paper_h) = resolve_paper_dimensions(
    config.paper_size,
    config.orientation,
  )
  if !@scene.is_finite_double(config.margin_pt) || config.margin_pt < 0.0 {
    raise @base.InvalidTarget(
      reason="margin_pt must be finite and >= 0, got \{config.margin_pt}",
    )
  }
  if config.margin_pt * 2.0 >= paper_w || config.margin_pt * 2.0 >= paper_h {
    raise @base.InvalidTarget(
      reason="margin_pt (\{config.margin_pt}) leaves no printable area on \{paper_w}x\{paper_h} pt paper",
    )
  }
  match config.scale {
    ActualSize | FitToPage => ()
    Percent(pct) =>
      if !@scene.is_finite_double(pct) || pct <= 0.0 {
        raise @base.InvalidTarget(
          reason="scale Percent must be finite and > 0, got \{pct}",
        )
      }
  }
  match config.worksheet_print_area {
    Some(area) =>
      if !area.is_finite() || area.w <= 0.0 || area.h <= 0.0 {
        raise @base.InvalidTarget(
          reason="worksheet_print_area must be finite with width and height > 0",
        )
      }
    None => ()
  }
  match config.slide_dimensions {
    Some((sw, sh)) =>
      if !@scene.is_finite_double(sw) ||
        !@scene.is_finite_double(sh) ||
        sw <= 0.0 ||
        sh <= 0.0 {
        raise @base.InvalidTarget(
          reason="slide_dimensions must be finite and > 0, got \{sw}x\{sh}",
        )
      }
    None => ()
  }
  let rot = match config.pdf_rotation {
    Some(deg) => normalize_pdf_rotation(deg)
    None => 0
  }
  (paper_w, paper_h, rot)
}

///|
fn select_page_indices(
  page_range : PrintPageRange,
  total_pages : Int32,
) -> Array[Int32] raise @base.CoreError {
  if total_pages <= 0 {
    raise @base.InvalidTarget(
      reason="print job requires at least one source page",
    )
  }
  let indices : Array[Int32] = []
  match page_range {
    All =>
      for i in 0..<total_pages {
        indices.push(i)
      }
    Range(start_page~, end_page~) => {
      if start_page < 1 || end_page < start_page || end_page > total_pages {
        raise @base.OutOfBounds(index=end_page, len=total_pages)
      }
      for p in start_page..<=end_page {
        indices.push(p - 1)
      }
    }
    Explicit(pages) => {
      if pages.length() == 0 {
        raise @base.InvalidTarget(
          reason="explicit print page range must not be empty",
        )
      }
      for p in pages {
        if p < 1 || p > total_pages {
          raise @base.OutOfBounds(index=p, len=total_pages)
        }
        indices.push(p - 1)
      }
    }
  }
  indices
}

///|
fn rotation_matrix_y_down(
  source_w : Double,
  source_h : Double,
  rot_deg : Int32,
) -> @scene.Mat2D {
  match rot_deg {
    90 => { a: 0.0, b: 1.0, c: -1.0, d: 0.0, e: source_h, f: 0.0, }
    180 => { a: -1.0, b: 0.0, c: 0.0, d: -1.0, e: source_w, f: source_h, }
    270 => { a: 0.0, b: -1.0, c: 1.0, d: 0.0, e: 0.0, f: source_w, }
    _ => @scene.Mat2D::identity()
  }
}

///|
fn compute_page_layout(
  page : PrintPageSource,
  output_page_number : Int32,
  paper_w : Double,
  paper_h : Double,
  rot_deg : Int32,
  config : PrintJobConfig,
) -> PrintPageLayout raise @base.CoreError {
  if !@scene.is_finite_double(page.source_width_pt) ||
    !@scene.is_finite_double(page.source_height_pt) ||
    page.source_width_pt <= 0.0 ||
    page.source_height_pt <= 0.0 {
    raise @base.InvalidTarget(
      reason="page \{page.page_index} source dimensions must be finite and > 0",
    )
  }
  let (base_w, base_h) = match config.slide_dimensions {
    Some(dims) => dims
    None => (page.source_width_pt, page.source_height_pt)
  }
  let source_rect : @scene.Rect = match config.worksheet_print_area {
    Some(area) => area
    None => { x: 0.0, y: 0.0, w: base_w, h: base_h, }
  }
  let (rot_w, rot_h) = if rot_deg == 90 || rot_deg == 270 {
    (source_rect.h, source_rect.w)
  } else {
    (source_rect.w, source_rect.h)
  }
  let content_rect : @scene.Rect = {
    x: config.margin_pt,
    y: config.margin_pt,
    w: paper_w - config.margin_pt * 2.0,
    h: paper_h - config.margin_pt * 2.0,
  }
  let scale_factor = match config.scale {
    ActualSize => 1.0
    Percent(pct) => pct / 100.0
    FitToPage => (content_rect.w / rot_w).min(content_rect.h / rot_h)
  }
  let scaled_w = rot_w * scale_factor
  let scaled_h = rot_h * scale_factor
  let offset_x_pt = content_rect.x + (content_rect.w - scaled_w) * 0.5
  let offset_y_pt = content_rect.y + (content_rect.h - scaled_h) * 0.5
  let rot_mat = rotation_matrix_y_down(source_rect.w, source_rect.h, rot_deg)
  let transform = @scene.Mat2D::translate(offset_x_pt, offset_y_pt)
    .multiply(@scene.Mat2D::scale(scale_factor, scale_factor))
    .multiply(rot_mat)
    .multiply(@scene.Mat2D::translate(-source_rect.x, -source_rect.y))
  {
    source_page_index: page.page_index,
    output_page_number,
    paper_width_pt: paper_w,
    paper_height_pt: paper_h,
    content_rect,
    source_rect,
    pdf_rotation_deg: rot_deg,
    scale_factor,
    offset_x_pt,
    offset_y_pt,
    transform,
  }
}

///|
fn make_wrapper_node(
  id : UInt64,
  z_order : Int32,
  bounds : @scene.Rect,
  op : @scene.DrawOp,
) -> @scene.DrawNode {
  {
    id,
    region_id: 0UL,
    spatial_id: 0U,
    clip_id: 0U,
    style_id: 0U,
    z_order,
    bounds,
    resource_refs: [],
    op,
  }
}

///|
fn wrap_page_nodes(
  layout : PrintPageLayout,
  source_nodes : ReadOnlyArray[@scene.DrawNode],
  crop_to_source_rect : Bool,
) -> ReadOnlyArray[@scene.DrawNode] {
  let mut max_id = 0UL
  let mut min_z = 0
  let mut max_z = 0
  for i in 0..<source_nodes.length() {
    let node = source_nodes[i]
    if node.id > max_id {
      max_id = node.id
    }
    if i == 0 || node.z_order < min_z {
      min_z = node.z_order
    }
    if i == 0 || node.z_order > max_z {
      max_z = node.z_order
    }
  }
  let open_z = if min_z > -2147483648 { min_z - 1 } else { min_z }
  let close_z = if max_z < 2147483647 { max_z + 1 } else { max_z }
  let mut next_id = max_id + 1UL
  let paper_bounds : @scene.Rect = {
    x: 0.0,
    y: 0.0,
    w: layout.paper_width_pt,
    h: layout.paper_height_pt,
  }
  let out : Array[@scene.DrawNode] = Array(
    capacity=source_nodes.length() + (if crop_to_source_rect { 6 } else { 4 }),
  )
  out.push(
    make_wrapper_node(
      next_id,
      open_z,
      layout.content_rect,
      @scene.ClipRect(rect=layout.content_rect),
    ),
  )
  next_id += 1UL
  out.push(
    make_wrapper_node(
      next_id,
      open_z,
      paper_bounds,
      @scene.Transform(matrix=layout.transform),
    ),
  )
  next_id += 1UL
  if crop_to_source_rect {
    out.push(
      make_wrapper_node(
        next_id,
        open_z,
        layout.source_rect,
        @scene.ClipRect(rect=layout.source_rect),
      ),
    )
    next_id += 1UL
  }
  for node in source_nodes {
    out.push(node)
  }
  if crop_to_source_rect {
    out.push(
      make_wrapper_node(next_id, close_z, layout.source_rect, @scene.Restore),
    )
    next_id += 1UL
  }
  out.push(make_wrapper_node(next_id, close_z, paper_bounds, @scene.Restore))
  next_id += 1UL
  out.push(
    make_wrapper_node(next_id, close_z, layout.content_rect, @scene.Restore),
  )
  ReadOnlyArray::from_array(out)
}

///|
fn build_licenses_by_family(
  licenses : ReadOnlyArray[OutputFontLicense],
) -> Map[String, OutputFontLicense] {
  let by_family : Map[String, OutputFontLicense] = Map([])
  for lic in licenses {
    let key = @fonts.normalize_family_name(lic.family)
    if key.is_empty() {
      continue
    }
    match by_family.get(key) {
      Some(existing) => by_family[key] = existing.intersect(lic)
      None => by_family[key] = lic
    }
  }
  by_family
}

///|
fn check_page_font_print_licenses(
  nodes : ReadOnlyArray[@scene.DrawNode],
  licenses : Map[UInt64, OutputFontLicense],
  licenses_by_family : Map[String, OutputFontLicense],
  font_env : @fonts.LayoutFontEnv?,
) -> Unit raise @base.CoreError {
  for node in nodes {
    match node.op {
      @scene.Glyphs(face_id~, ..) =>
        match licenses.get(face_id) {
          Some(lic) =>
            if !lic.print_allowed {
              raise @base.PermissionDenied(
                permission=@base.Permission::ExportResources,
                detail="font_print_not_licensed: \{lic.family} (face_id=\{face_id})",
              )
            }
          None =>
            match font_env {
              Some(env) =>
                match env.get_face(face_id) {
                  Some(face) => {
                    let key = @fonts.normalize_family_name(face.family)
                    match licenses_by_family.get(key) {
                      Some(lic) =>
                        if !lic.print_allowed {
                          raise @base.PermissionDenied(
                            permission=@base.Permission::ExportResources,
                            detail="font_print_not_licensed: \{face.family} (face_id=\{face_id})",
                          )
                        }
                      None => ()
                    }
                  }
                  None => ()
                }
              None => ()
            }
        }
      _ => ()
    }
  }
}

///|
/// Prepares selected pages for printing using pure geometry and license checks.
///
/// Validates `config`, page range, image assets, font print permissions, and `cancel`
/// before returning any output. On error or cancellation, zero partial pages are returned.
pub fn prepare_print_job(
  pages : ReadOnlyArray[PrintPageSource],
  config : PrintJobConfig,
  font_env : @fonts.LayoutFontEnv?,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> PrintJobOutput raise @base.CoreError {
  cancel.check()
  let (paper_w, paper_h, rot_deg) = validate_config(config)
  let selected_indices = select_page_indices(config.page_range, pages.length())
  let license_map : Map[UInt64, OutputFontLicense] = Map([])
  for lic in config.font_licenses {
    match license_map.get(lic.face_id) {
      Some(existing) => license_map[lic.face_id] = existing.intersect(lic)
      None => license_map[lic.face_id] = lic
    }
  }
  let licenses_by_family = build_licenses_by_family(config.font_licenses)
  let crop_to_source = config.worksheet_print_area is Some(_)
  let prepared_pages : Array[PreparedPrintPage] = Array(
    capacity=selected_indices.length(),
  )
  let mut total_draw_ops = 0
  for i in 0..<selected_indices.length() {
    cancel.check()
    let src_idx = selected_indices[i]
    let page = pages[src_idx]
    for node in page.scene_nodes {
      if !node.op.is_finite() || !node.bounds.is_finite() {
        raise @base.InvalidTarget(
          reason="page \{page.page_index} contains non-finite geometry in node \{node.id}",
        )
      }
    }
    check_page_font_print_licenses(
      page.scene_nodes,
      license_map,
      licenses_by_family,
      font_env,
    )
    for asset in page.images {
      asset.validate()
    }
    let layout = compute_page_layout(
      page,
      i + 1,
      paper_w,
      paper_h,
      rot_deg,
      config,
    )
    let wrapped_nodes = wrap_page_nodes(
      layout,
      page.scene_nodes,
      crop_to_source,
    )
    total_draw_ops += wrapped_nodes.length()
    prepared_pages.push({
      layout,
      scene_nodes: wrapped_nodes,
      font_glyph_unicode: page.font_glyph_unicode,
      images: page.images,
    })
  }
  cancel.check()
  {
    pages: ReadOnlyArray::from_array(prepared_pages),
    total_source_pages: pages.length(),
    selected_pages: prepared_pages.length(),
    total_draw_ops,
  }
}
