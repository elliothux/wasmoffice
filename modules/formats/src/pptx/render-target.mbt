///|
fn Session::slide_has_animations(self : Session, slide : Slide) -> Bool {
  ignore(self)
  let has_timing = (slide.tree.one(
      slide.tree.root("sld").id,
      "timing",
      uri=presentation_uri,
    ) catch {
      _ => None
    })
    is Some(_)
  has_timing
}

///|
fn strip_transparent_backdrop(
  primitives : Array[@layout.PositionedPrimitive],
  background : BackgroundFill,
  width : Double,
  height : Double,
) -> Array[@layout.PositionedPrimitive] {
  let strip_solid = background == Solid("ffffff")
  let strip_underfill = match background {
    Linear(stops, _, _) => stops.any(stop => stop.opacity != 1)
    _ => false
  }
  if !strip_solid && !strip_underfill {
    return primitives
  }
  let out : Array[@layout.PositionedPrimitive] = Array(
    capacity=primitives.length(),
  )
  let mut in_background = false
  let mut stripped = false
  for primitive in primitives {
    match primitive {
      SceneBoundary("background") => {
        in_background = true
        out.push(primitive)
      }
      SceneBoundary(_) => {
        in_background = false
        out.push(primitive)
      }
      Rectangle(fill) if in_background &&
        !stripped &&
        fill.x == 0 &&
        fill.y == 0 &&
        fill.width == width &&
        fill.height == height &&
        fill.color.to_lower() == "ffffff" => stripped = true
      _ => out.push(primitive)
    }
  }
  out
}

///|
fn render_degradation(
  code : String,
  part : String,
  object_id : String,
  message : String,
) -> Json {
  { "code": code, "part": part, "object": object_id, "message": message }
}

///|
fn raster_effect_variant(key : String) -> String {
  let (effects, _) = raster_effect_parts(key)
  if effects.is_empty() {
    ""
  } else {
    "recolor:\{effects}:"
  }
}

///|
/// B-02: Register image header dimensions without eagerly decoding full RGBA pixels.
fn Session::register_render_image_header(
  self : Session,
  slide : Slide,
  key : String,
  images : @layout.Images,
  target_part : String,
  degradations : Array[Json],
  raw_bytes_by_key : Map[String, Int32],
) -> Unit raise @failure.Failure {
  if images.contains(key) {
    return
  }
  if slide.shadow(key) is Some(shadow) {
    let (width, height) = shadow_dimensions(shadow.image.unwrap(), shadow)
    if images.add_header(key, width, height, identity=key) is Some(_) {
      return
    }
    images.add_unavailable(key)
    degradations.push(
      render_degradation(
        "missing-image", target_part, "", "Shadow image dimensions exceed budget",
      ),
    )
    return
  }
  let source = self.image_bytes(key, preview=target_part) catch {
    @failure.Failure(
      code="invalid-image"
      | "unsupported-image"
      | "missing-image"
      | "limit-exceeded",
      message~,
      ..
    ) => {
      images.add_unavailable(key)
      degradations.push(
        render_degradation("missing-image", target_part, "", message),
      )
      return
    }
    error => raise error
  }
  let variant = raster_effect_variant(key)
  if !source.is_empty() && images.add_source(key, source, variant~) is Some(_) {
    return
  }
  if @image.tiff_rgb_dimensions(source) is Some((width, height)) {
    let part = raster_source_key(key)
    if !self.media.contains(part) && self.opc.names.contains(part.to_lower()) {
      self.cache.tiff_sizes[part] = Some((width, height))
    }
    let (fw, fh) = @image.fit_raster_dimensions(
      width,
      height,
      @layout.ImageDimension,
      @layout.ImageBytes / 4,
    )
    if images.add_header(key, fw, fh, source~, variant~) is Some(_) {
      let scratch = width.to_int64() * height.to_int64() * 4L -
        fw.to_int64() * fh.to_int64() * 4L
      if scratch > 0L {
        raw_bytes_by_key[key] = scratch.min(2147483647L).to_int()
      }
      return
    }
  }
  if @image.raster_display_dimensions(source, exif_orientation=true)
    is Some((raw_w, raw_h)) {
    let (fw, fh) = @image.fit_raster_dimensions(
      raw_w,
      raw_h,
      @layout.ImageDimension,
      @layout.ImageBytes / 4,
    )
    if images.add_header(key, fw, fh, source~, variant~) is Some(_) {
      let scratch = raw_w.to_int64() * raw_h.to_int64() * 4L -
        fw.to_int64() * fh.to_int64() * 4L
      if scratch > 0L {
        raw_bytes_by_key[key] = scratch.min(2147483647L).to_int()
      }
      return
    }
  }
  images.add_unavailable(key)
  degradations.push(
    render_degradation(
      "missing-image",
      target_part,
      "",
      "Image header could not be inspected without decoding: " + key,
    ),
  )
}

///|
/// Returns the 1-based index of the first visible slide, or None if all slides are hidden.
pub fn Session::first_visible_slide_index(self : Session) -> Int32? {
  if self.closed {
    return None
  }
  for index, slide in self.slides {
    if !slide.hidden {
      return Some(index + 1)
    }
  }
  None
}

///|
/// Renders one static slide frame (and optional logical-point crop) to flat scene bytes
/// without mutating active slide, selection, revision, or history.
pub fn Session::render_target(
  self : Session,
  slide_1based : Int32,
  rect? : (Double, Double, Double, Double),
  allow_hidden~ : Bool = false,
  transparent~ : Bool = false,
  strict_fonts~ : Bool = false,
  probe? : @layout.TextProbe,
  profile? : Map[String, String],
  images? : @layout.Images,
) -> (Json, Bytes) raise @failure.Failure {
  self.check()
  let slide_count = self.slides.length()
  guard slide_1based >= 1 && slide_1based <= slide_count else {
    @failure.reject(
      "invalid-slide",
      "Slide index \{slide_1based} outside 1..\{slide_count}",
    )
  }
  let target_part = self.slides[slide_1based - 1].tree.part
  let slide = self.source_slide(target_part)
  guard !slide.hidden || allow_hidden else {
    @failure.reject(
      "hidden-target",
      "Target slide \{slide_1based} is hidden",
      part=target_part,
    )
  }
  let mut clip_left = 0.0
  let mut clip_top = 0.0
  let mut out_width = self.width
  let mut out_height = self.height
  let mut empty_intersection = false
  let mut rect_json : Json? = None
  if rect is Some((rx, ry, rw, rh)) {
    guard !rx.is_nan() &&
      !rx.is_inf() &&
      !ry.is_nan() &&
      !ry.is_inf() &&
      !rw.is_nan() &&
      !rw.is_inf() &&
      !rh.is_nan() &&
      !rh.is_inf() &&
      rw > 0 &&
      rh > 0 else {
      @failure.reject(
        "invalid-operation", "Target rect requires finite coordinates and positive width and height",
      )
    }
    rect_json = Some({ "x": rx, "y": ry, "width": rw, "height": rh })
    clip_left = rx.max(0.0)
    clip_top = ry.max(0.0)
    let right = (rx + rw).min(self.width)
    let bottom = (ry + rh).min(self.height)
    out_width = right - clip_left
    out_height = bottom - clip_top
    if out_width <= 0 || out_height <= 0 {
      empty_intersection = true
      clip_left = rx
      clip_top = ry
      out_width = 0.0
      out_height = 0.0
    }
  }
  let owns_probe = probe is None
  let effective_probe = match probe {
    Some(p) => p
    None => @layout.TextProbe::new()
  }
  defer (if owns_probe { effective_probe.close() })
  let base_profile = profile.unwrap_or(Map([]))
  let render_profile = base_profile.copy()
  let loaded_fonts = effective_probe.font_info()
  let font_keys = slide_font_keys([slide])
  let font_substitutions : Array[Json] = []
  let degradations : Array[Json] = []
  let mut has_unloaded_font = false
  for key in font_keys {
    let base_family = key
      .split("|")
      .next()
      .map(v => v.to_owned())
      .unwrap_or(key)
    match effective_probe.resolve_font_identity(key) {
      Some(identity) => {
        let resolved_idx : Int32? = Some(effective_probe.font_index(identity)) catch {
          _ => None
        }
        match resolved_idx {
          Some(idx) => {
            let loaded_family = effective_probe.font_family(idx) catch {
              _ => ""
            }
            let exact = base_profile.get(key) is Some(_)
            let family_mismatch = !loaded_family.is_empty() &&
              loaded_family.to_lower() != base_family.to_lower()
            if !exact && (loaded_family.is_empty() || family_mismatch) {
              font_substitutions.push({
                "requested": key,
                "resolved": identity,
                "reason": "Profile wildcard fallback",
              })
            } else if exact && family_mismatch {
              font_substitutions.push({
                "requested": key,
                "resolved": identity,
                "reason": "Substituted font family: " + loaded_family,
              })
            }
          }
          None => {
            let fallback_id = loaded_fonts.get(0).map(f => f.identity)
            if fallback_id is Some(id) {
              render_profile[key] = id
            } else {
              has_unloaded_font = true
            }
            font_substitutions.push({
              "requested": key,
              "resolved": nullable_json(fallback_id),
              "reason": "Font identity is not loaded in probe: " + identity,
            })
          }
        }
      }
      None => {
        let mut matched : String? = None
        for idx in 0..<loaded_fonts.length() {
          let info = loaded_fonts[idx]
          let loaded_family = effective_probe.font_family(idx) catch { _ => "" }
          if info.identity == key ||
            (
              !loaded_family.is_empty() &&
              loaded_family.to_lower() == base_family.to_lower()
            ) {
            matched = Some(info.identity)
            break
          }
        }
        match matched {
          Some(id) => render_profile[key] = id
          None => {
            let fallback_id = loaded_fonts.get(0).map(f => f.identity)
            if fallback_id is Some(id) {
              render_profile[key] = id
            } else {
              has_unloaded_font = true
            }
            font_substitutions.push({
              "requested": key,
              "resolved": nullable_json(fallback_id),
              "reason": if fallback_id is Some(_) {
                "Fallback to loaded probe font"
              } else {
                "No font loaded for requested font key"
              },
            })
          }
        }
      }
    }
  }
  if strict_fonts && !font_substitutions.is_empty() {
    @failure.reject(
      "missing-font",
      "Strict font mode rejected substituted or missing fonts",
      part=target_part,
    )
  }
  if !font_substitutions.is_empty() {
    degradations.push(
      render_degradation(
        "font-substitution", target_part, "", "One or more fonts were substituted or unavailable",
      ),
    )
  }
  let target_json : Json = match rect_json {
    Some(r) =>
      {
        "kind": "slide",
        "slide": slide_1based,
        "part": target_part,
        "hidden": slide.hidden,
        "rect": r,
      }
    None =>
      {
        "kind": "slide",
        "slide": slide_1based,
        "part": target_part,
        "hidden": slide.hidden,
      }
  }
  let transform_json : Json = {
    "a": 1.0,
    "b": 0.0,
    "c": 0.0,
    "d": 1.0,
    "e": -clip_left,
    "f": -clip_top,
  }
  if empty_intersection {
    let empty_region : @layout.DrawingRegion = {
      width: 0.0,
      height: 0.0,
      strokeRaster: FractionalStroke,
      glyphRaster: FractionalGlyphs,
      commands: [],
      nodes: [],
    }
    let scene = @layout.flat_scene([empty_region], wide=false)
    degradations.push(
      render_degradation(
        "empty-intersection", target_part, "", "Target rect has empty intersection with slide bounds",
      ),
    )
    let meta : Json = {
      "target": target_json,
      "revision": self.revision,
      "slideCount": slide_count,
      "width": 0.0,
      "height": 0.0,
      "transform": transform_json,
      "transparent": transparent,
      "fontSubstitutions": Json::array(font_substitutions),
      "degradations": Json::array(degradations),
      "images": Json::array([]),
      "imageDimensions": Json::array([]),
    }
    return (meta, scene)
  }
  let effective_images = match images {
    Some(img) => img
    None => @layout.Images::new()
  }
  let visible_keys = slide.image_keys(visible_only=true)
  let raw_bytes_by_key : Map[String, Int32] = Map([])
  for key in visible_keys {
    self.register_render_image_header(
      slide, key, effective_images, target_part, degradations, raw_bytes_by_key,
    )
  }
  let render_slide = if has_unloaded_font {
    degradations.push(
      render_degradation(
        "missing-font", target_part, "", "Text and chart glyphs omitted because no font is loaded in probe",
      ),
    )
    {
      ..slide,
      objects: slide.objects.map(obj => {
        if obj.paragraphs.is_empty() && obj.table is None && obj.chart is None {
          obj
        } else {
          { ..obj, paragraphs: [], table: None, chart: None, }
        }
      }),
    }
  } else {
    slide
  }
  let mut has_media = false
  for obj in slide.objects {
    if !obj.hidden && obj.media is Some(_) {
      has_media = true
    }
    if !obj.hidden && (obj.kind == "unsupported" || obj.missing_drawable()) {
      degradations.push(
        render_degradation(
          "unsupported-object",
          target_part,
          obj.id,
          if obj.diagnostic.is_empty() {
            "Unsupported or unresolved object in target frame"
          } else {
            obj.diagnostic
          },
        ),
      )
    }
  }
  if has_media {
    degradations.push(
      render_degradation(
        "static-media", target_part, "", "Media objects render as static poster frames",
      ),
    )
  }
  if self.slide_has_animations(slide) {
    degradations.push(
      render_degradation(
        "static-animations", target_part, "", "Slide animations are omitted in static frame rendering",
      ),
    )
  }
  for msg in slide.diagnostics {
    degradations.push(
      render_degradation(
        if slide.approximations.contains(msg) {
          "approximation"
        } else {
          "diagnostic"
        },
        target_part,
        "",
        msg,
      ),
    )
  }
  let mut scene_bytes = b""
  let bmp_keys : Array[String] = []
  if rect is None && !transparent && !has_unloaded_font {
    let batch = self.preview_slide_drawing(
      render_slide,
      self.revision,
      effective_probe,
      render_profile,
      effective_images,
      keys=visible_keys,
      save_scene=bytes => {
        scene_bytes = bytes
        0
      },
    )
    if batch is { "images": Array(entries), .. } {
      for entry in entries {
        if entry is String(key) &&
          key.has_prefix("bmp:") &&
          !bmp_keys.contains(key) {
          bmp_keys.push(key)
        }
      }
    }
  } else {
    let render_approximations = Set([])
    let (page, _, diagnostics) = paint_slide(
      render_slide,
      self.width,
      self.height,
      effective_probe,
      render_profile,
      self.tile_sizes(render_slide),
      missing_glyphs=true,
      render_approximations~,
    )
    for msg in diagnostics {
      if !slide.diagnostics.contains(msg) {
        degradations.push(
          render_degradation(
            if render_approximations.contains(msg) {
              "approximation"
            } else {
              "diagnostic"
            },
            target_part,
            "",
            msg,
          ),
        )
      }
    }
    let primitives = if transparent {
      strip_transparent_backdrop(
        page.primitives,
        render_slide.background,
        self.width,
        self.height,
      )
    } else {
      page.primitives
    }
    let final_page : @layout.PositionedPage = if rect is Some(_) {
      {
        width: out_width,
        height: out_height,
        primitives: [
          Transform({
            a: 1.0,
            b: 0.0,
            c: 0.0,
            d: 1.0,
            e: -clip_left,
            f: -clip_top,
          }),
          ..primitives,
          Restore,
        ],
      }
    } else {
      { width: self.width, height: self.height, primitives, }
    }
    guard final_page.primitives.length() <= 1048576 else {
      @failure.reject(
        "limit-exceeded", "Slide preview primitives exceed budget",
      )
    }
    let document : @layout.PositionedDocument = {
      pages: [final_page],
      fonts: effective_probe.font_info(),
      links: [],
    }
    let regions = document.drawing(
      effective_images,
      clear=!transparent,
      glyph_raster=FractionalGlyphs,
      probe=effective_probe,
    )
    for key in @layout.drawing_bitmap_glyph_keys(regions) {
      if !bmp_keys.contains(key) {
        bmp_keys.push(key)
      }
    }
    scene_bytes = @layout.flat_scene(regions, wide=false)
  }
  let image_identities : Array[String] = []
  let image_dimensions : Array[Json] = []
  for key in visible_keys {
    let resource = effective_images.get(key)
    let identity = resource.identity
    if !image_identities.contains(identity) {
      image_identities.push(identity)
      if !identity.has_prefix("unavailable:") &&
        resource.width > 0 &&
        resource.height > 0 {
        let mut out_w = resource.width
        let mut out_h = resource.height
        let mut scratch = raw_bytes_by_key.get(key).unwrap_or(0)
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
          let extra = (resource.width.to_int64() *
          resource.height.to_int64() *
          4L -
          fw.to_int64() * fh.to_int64() * 4L).max(0L)
          scratch = extra.min(2147483647L).to_int()
        }
        let entry : Map[String, Json] = {
          "key": Json(identity),
          "width": Json(out_w),
          "height": Json(out_h),
        }
        if scratch > 0 {
          entry["rawBytes"] = Json(scratch)
        }
        image_dimensions.push(Json::object(entry))
      }
    }
  }
  for key in bmp_keys {
    if !image_identities.contains(key) {
      image_identities.push(key)
      if effective_probe.bitmap_glyph_dimensions(key) is Some((w, h)) {
        image_dimensions.push({
          "key": Json(key),
          "width": Json(w),
          "height": Json(h),
        })
      }
    }
  }
  let meta : Json = {
    "target": target_json,
    "revision": self.revision,
    "slideCount": slide_count,
    "width": out_width,
    "height": out_height,
    "transform": transform_json,
    "transparent": transparent,
    "fontSubstitutions": Json::array(font_substitutions),
    "degradations": Json::array(degradations),
    "images": Json::array(image_identities.map(id => Json(id))),
    "imageDimensions": Json::array(image_dimensions),
  }
  (meta, scene_bytes)
}
