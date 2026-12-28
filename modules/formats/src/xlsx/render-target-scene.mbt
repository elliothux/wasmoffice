///|
fn make_font_sub(
  requested : String,
  resolved : String,
  reason : String,
) -> Json {
  {
    "requested": Json(requested),
    "resolved": Json(resolved),
    "reason": Json(reason),
  }
}

///|
fn make_no_probe_subs(
  normal_font : String,
  requested_fonts : Array[String],
  reason : String,
) -> Array[Json] {
  let subs : Array[Json] = []
  let seen : Set[String] = Set([])
  for fk in [normal_font, ..requested_fonts] {
    if !seen.contains(fk) {
      seen.insert(fk)
      subs.push(make_font_sub(fk, "metric-fallback", reason))
    }
  }
  subs
}

///|
fn check_render_dimensions(
  raw_width : Double,
  raw_height : Double,
  sheet_id : String,
) -> (Double, Double) raise @failure.Failure {
  let max_dim = PrintPageMaxPoints.to_double()
  guard !raw_width.is_nan() &&
    !raw_width.is_inf() &&
    !raw_height.is_nan() &&
    !raw_height.is_inf() &&
    raw_width <= max_dim &&
    raw_height <= max_dim else {
    @failure.reject(
      "limit-exceeded",
      "Render target dimensions exceed maximum \{PrintPageMaxPoints} pt",
      part=sheet_id,
    )
  }
  (raw_width.max(1.0), raw_height.max(1.0))
}

///|
fn Session::register_render_picture_part(
  self : Session,
  part : String,
  key : String,
  images : @layout.Images,
  degradations : Array[String],
  raw_bytes_by_key? : Map[String, Int32],
) -> Unit raise @failure.Failure {
  if images.contains(key) {
    return
  }
  let source = self.picture_bytes(part) catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    @failure.Failure(message~, ..) => {
      degradations.push("missing-image:" + part + ":" + message)
      images.add_unavailable(key)
      return
    }
  }
  if !source.is_empty() && images.add_source(key, source) is Some(_) {
    return
  }
  if @image.raster_display_dimensions(source, exif_orientation=true)
    is Some((raw_w, raw_h)) {
    let (fw, fh) = @image.fit_raster_dimensions(
      raw_w,
      raw_h,
      @layout.ImageDimension,
      @layout.ImageBytes / 4,
    )
    if images.add_header(key, fw, fh, source~) is Some(_) {
      let scratch = raw_w.to_int64() * raw_h.to_int64() * 4L -
        fw.to_int64() * fh.to_int64() * 4L
      if scratch > 0L && raw_bytes_by_key is Some(map) {
        map[key] = scratch.min(2147483647L).to_int()
      }
      return
    }
  }
  if @image.decode_plain_raster(source, exif_orientation=true)
    is Some((width, height, pixels)) {
    images.add(key, width, height, pixels)
    return
  }
  degradations.push("unavailable-image:" + part)
  images.add_unavailable(key)
}

///|
fn Session::prepare_render_pictures(
  self : Session,
  primitives : Array[@layout.PositionedPrimitive],
  images : @layout.Images,
  degradations : Array[String],
  raw_bytes_by_key? : Map[String, Int32],
) -> Unit raise @failure.Failure {
  let prefix = "xlsxPicture:"
  for primitive in primitives {
    if primitive is Image(img, _) && !images.contains(img.key) {
      if img.key.has_prefix(prefix) {
        let part = img.key[prefix.length():].to_owned()
        self.register_render_picture_part(
          part,
          img.key,
          images,
          degradations,
          raw_bytes_by_key?,
        )
      } else {
        degradations.push("missing-image:" + img.key)
        images.add_unavailable(img.key)
      }
    }
  }
}

///|

///|
fn Session::sheet_merges_complete(self : Session, sheet_id : String) -> Bool {
  match self.row_blocks {
    Some(blocks) if blocks.part == sheet_id =>
      blocks.complete || blocks.tail_meta_doc is Some(_)
    _ => true
  }
}

///|
fn Session::sparse_metadata_doc(self : Session, sheet : Sheet) -> @xml.Document {
  if self.row_blocks is Some(blocks) &&
    blocks.part == sheet.id &&
    sheet.deferred {
    if blocks.meta_doc is Some(doc) {
      return doc
    }
    if blocks.tail_meta_doc is Some(doc) {
      return doc
    }
  }
  sheet.document
}

///|
fn Session::sheet_metadata_node(
  self : Session,
  sheet : Sheet,
  tags : Array[String],
  name : String,
) -> @xml.Node? raise @failure.Failure {
  let primary = Tree::sheet_metadata(sheet.document, tags)
  if primary.one(primary.sheet_root().id, name) is Some(node) {
    return Some(node)
  }
  if self.row_blocks is Some(blocks) && blocks.part == sheet.id {
    if blocks.meta_doc is Some(doc) && !physical_equal(doc, sheet.document) {
      let tree = Tree::sheet_metadata(doc, tags)
      if tree.one(tree.sheet_root().id, name) is Some(node) {
        return Some(node)
      }
    }
    if blocks.tail_meta_doc is Some(doc) && !physical_equal(doc, sheet.document) {
      let tree = Tree::sheet_metadata(doc, tags)
      if tree.one(tree.sheet_root().id, name) is Some(node) {
        return Some(node)
      }
    }
  }
  None
}

///|
fn finish_render_scene(
  session : Session,
  target : Json,
  revision : Int32,
  width : Double,
  height : Double,
  e : Double,
  f : Double,
  transparent : Bool,
  font_subs : Array[Json],
  degradations : Array[String],
  primitives : Array[@layout.PositionedPrimitive],
  fonts : Array[@layout.FontInfo],
  images_opt : @layout.Images?,
  probe? : @layout.TextProbe,
  trailing_metadata_complete? : Bool,
) -> (Json, Bytes) raise @failure.Failure {
  let images = match images_opt {
    Some(store) => store
    None => @layout.Images::new()
  }
  // A-01 / B-01: Pre-register referenced worksheet pictures in the session image store.
  let raw_bytes_by_key : Map[String, Int32] = Map([])
  session.prepare_render_pictures(
    primitives,
    images,
    degradations,
    raw_bytes_by_key~,
  )
  let document : @layout.PositionedDocument = {
    links: [],
    pages: [{ width, height, primitives, }],
    fonts,
  }
  // A-15 / B-11: Leave unstyled background transparent when requested.
  let regions = document.drawing(
    images,
    clear=!transparent,
    stroke_raster=CoverageStroke,
    glyph_raster=CoverageGlyphs,
    probe?,
  )
  let scene = @layout.flat_scene(regions, wide=true)
  let image_ids = document.drawing_images(images)
  @layout.append_bitmap_glyph_images(image_ids, regions)
  let image_dims : Array[Json] = []
  for id in image_ids {
    if id.has_prefix("bmp:") {
      if probe.bind(p => p.bitmap_glyph_dimensions(id)) is Some((w, h)) {
        image_dims.push({ "key": Json(id), "width": Json(w), "height": Json(h) })
      }
    } else if !id.has_prefix("unavailable:") &&
      images.get_by_identity(id) is Some(resource) &&
      resource.width > 0 &&
      resource.height > 0 {
      let mut out_w = resource.width
      let mut out_h = resource.height
      let mut scratch = images
        .source_key(id)
        .bind(k => raw_bytes_by_key.get(k))
        .unwrap_or(0)
      if scratch == 0 &&
        resource.rgba.is_empty() &&
        (
          resource.width > @layout.ImageDimension ||
          resource.height > @layout.ImageDimension ||
          resource.width.to_int64() * resource.height.to_int64() >
          (@layout.ImageBytes / 4).to_int64()
        ) {
        let (fw, fh) = @image.fit_raster_dimensions(
          resource.width,
          resource.height,
          @layout.ImageDimension,
          @layout.ImageBytes / 4,
        )
        out_w = fw
        out_h = fh
        let extra = (resource.width.to_int64() * resource.height.to_int64() * 4L -
        fw.to_int64() * fh.to_int64() * 4L).max(0L)
        scratch = extra.min(2147483647L).to_int()
      }
      let entry : Map[String, Json] = {
        "key": Json(id),
        "width": Json(out_w),
        "height": Json(out_h),
      }
      if scratch > 0 {
        entry["rawBytes"] = Json(scratch)
      }
      image_dims.push(Json::object(entry))
    }
  }
  let meta_fields : Map[String, Json] = {
    "target": target,
    "revision": Json(revision),
    "width": Json(width),
    "height": Json(height),
    "transform": {
      "a": Json(1.0),
      "b": Json(0.0),
      "c": Json(0.0),
      "d": Json(1.0),
      "e": Json(e),
      "f": Json(f),
    },
    "transparent": Json(transparent),
    "fontSubstitutions": Json::array(font_subs),
    "degradations": Json(degradations),
    "images": Json(image_ids),
    "imageDimensions": Json::array(image_dims),
  }
  if trailing_metadata_complete is Some(complete) {
    meta_fields["trailingMetadataComplete"] = Json(complete)
  }
  (Json::object(meta_fields), scene)
}

///|
fn probe_has_font(probe : @layout.TextProbe, id : String) -> Bool {
  try {
    ignore(probe.font_index(id))
    true
  } catch {
    _ => false
  }
}

///|
fn Session::resolve_render_fonts(
  self : Session,
  requested_fonts : Array[String],
  strict_fonts : Bool,
) -> ((@layout.TextProbe, Map[String, String])?, Array[Json], Array[String]) raise @failure.Failure {
  guard self.font_context is Some((probe, profile)) else {
    if strict_fonts {
      @failure.reject(
        "missing-font", "Font context is required in strict_fonts mode",
      )
    }
    return (
      None,
      make_no_probe_subs(self.normal_font, requested_fonts, "no-font-context"),
      ["missing-font-context"],
    )
  }
  let infos = probe.font_info()
  if infos.is_empty() {
    if strict_fonts {
      @failure.reject(
        "missing-font", "No font faces loaded in strict_fonts mode",
      )
    }
    return (
      None,
      make_no_probe_subs(self.normal_font, requested_fonts, "empty-font-probe"),
      ["missing-font-context"],
    )
  }
  let fallback_id = infos[0].identity
  let eff_profile = profile.copy()
  let subs : Array[Json] = []
  let seen : Set[String] = Set([])
  let check_one = fn(fk : String) -> Unit raise @failure.Failure {
    if seen.contains(fk) {
      return
    }
    seen.insert(fk)
    match profile.get(fk) {
      Some(id) =>
        if !probe_has_font(probe, id) {
          if strict_fonts {
            @failure.reject(
              "missing-font",
              "Mapped font face is not loaded: " + id,
            )
          }
          eff_profile[fk] = fallback_id
          subs.push(make_font_sub(fk, fallback_id, "missing-mapped-face"))
        }
      None =>
        match probe.resolve_font_identity(fk) {
          Some(id) => {
            if strict_fonts {
              let loaded_family = match
                (Some(probe.font_index(id)) catch { _ => None }) {
                Some(idx) => probe.font_family(idx) catch { _ => "" }
                None => ""
              }
              let base_family = fk
                .split("|")
                .next()
                .map(v => v.to_owned())
                .unwrap_or(fk)
              if id != fk &&
                (
                  loaded_family.is_empty() ||
                  loaded_family.to_lower() != base_family.to_lower()
                ) {
                @failure.reject(
                  "missing-font",
                  "Missing exact font mapping in strict_fonts mode: " + fk,
                )
              }
            }
            if probe_has_font(probe, id) {
              subs.push(make_font_sub(fk, id, "profile-fallback"))
            } else {
              eff_profile[fk] = fallback_id
              eff_profile["*"] = fallback_id
              subs.push(make_font_sub(fk, fallback_id, "probe-fallback"))
            }
          }
          None => {
            if strict_fonts {
              @failure.reject(
                "missing-font",
                "Missing font profile mapping: " + fk,
              )
            }
            eff_profile[fk] = fallback_id
            if !eff_profile.contains("*") {
              eff_profile["*"] = fallback_id
            }
            subs.push(make_font_sub(fk, fallback_id, "probe-fallback"))
          }
        }
    }
  }
  check_one(self.normal_font)
  check_one(self.styles[0].font)
  for fk in requested_fonts {
    check_one(fk)
  }
  (Some((probe, eff_profile)), subs, [])
}

///|
fn Session::render_chart_target(
  self : Session,
  current : Sheet,
  sheet_id : String,
  range : String?,
  transparent : Bool,
  strict_fonts : Bool,
  images : @layout.Images?,
) -> (Json, Bytes) raise @failure.Failure {
  if range is Some(_) {
    @failure.reject(
      "invalid-address",
      "Chart sheets do not support cell ranges",
      part=sheet_id,
    )
  }
  let (font_res, font_subs, degradations) = self.resolve_render_fonts(
    [],
    strict_fonts,
  )
  let dimensions = match font_res {
    Some((probe, eff_profile)) =>
      self.resolved_dimensions(current, probe, eff_profile)
    None => current.dimensions.resolved(7.0, current.view.formulas)
  }
  let objects = self.sheet_objects(current, dimensions) catch {
    @failure.Failure(code="limit-exceeded" | "source-range-required", ..) as err =>
      raise err
    @failure.Failure(message~, ..) => {
      degradations.push("unrendered-objects:" + message)
      []
    }
  }
  let visible_objects = objects.filter(o => o.visible)
  let mut raw_width = 640.0
  let mut raw_height = 400.0
  for obj in visible_objects {
    raw_width = raw_width.max(obj.rect.x + obj.rect.width)
    raw_height = raw_height.max(obj.rect.y + obj.rect.height)
  }
  // A-16: Reject dimensions exceeding engine cap instead of silently clamping.
  let (width, height) = check_render_dimensions(raw_width, raw_height, sheet_id)
  let region_clip : @layout.Border = { x: 0.0, y: 0.0, width, height, }
  let primitives : Array[@layout.PositionedPrimitive] = []
  if !transparent {
    primitives.push(
      Rectangle({ x: 0.0, y: 0.0, width, height, color: "ffffff", }),
    )
  }
  primitives.push(Clip(region_clip))
  if font_res is Some((probe, eff_profile)) {
    let chart_tiles = if visible_objects.any(o => o.chart is Some(_)) {
      Some(
        self.chart_tiles(current.id, probe, eff_profile, None, visible_objects),
      )
    } else {
      None
    }
    for obj in visible_objects {
      obj.paint(
        primitives,
        obj.rect,
        probe,
        eff_profile,
        view=true,
        chart_tiles~,
      )
    }
  } else if !visible_objects.is_empty() {
    degradations.push("objects-skipped-missing-fonts")
  }
  primitives.push(Restore)
  let fonts = match font_res {
    Some((probe, _)) => probe.font_info()
    None => []
  }
  let target_json : Json = {
    "kind": Json("sheet"),
    "sheetId": Json(sheet_id),
    "range": Json::null(),
    "thumbnail": Json(true),
  }
  finish_render_scene(
    self,
    target_json,
    self.revision,
    width,
    height,
    0.0,
    0.0,
    transparent,
    font_subs,
    degradations,
    primitives,
    fonts,
    images,
    trailing_metadata_complete=true,
  )
}
