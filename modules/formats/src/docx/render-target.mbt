///|
#derive(ToJson)
priv struct RenderFontSubstitution {
  requested : String
  resolved : String
  reason : String
}

///|
#derive(ToJson)
priv struct RenderDegradation {
  kind : String
  message : String
}

///|
fn valid_render_number(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf() && value.abs() <= 1000000000.0
}

///|
fn validate_render_rect(
  rect : (Double, Double, Double, Double)?,
) -> Unit raise @failure.Failure {
  guard rect is Some((x, y, width, height)) else { return }
  guard valid_render_number(x) &&
    valid_render_number(y) &&
    valid_render_number(width) &&
    valid_render_number(height) &&
    width > 0.0 &&
    height > 0.0 else {
    @failure.reject(
      "invalid-operation", "Render rect requires finite positive width and height",
    )
  }
}

///|
fn resolve_render_fonts(
  flow : @layout.Flow,
  profile : Map[String, String],
  probe : @layout.TextProbe,
  strict_fonts : Bool,
) -> Array[RenderFontSubstitution] raise @failure.Failure {
  ignore(profile)
  let substitutions : Array[RenderFontSubstitution] = []
  let seen : Set[String] = Set([])
  for font_key in collect_flow_fonts(flow) {
    let resolved = match probe.resolve_font_identity(font_key) {
      Some(identity) => identity
      None =>
        @failure.reject(
          "missing-font",
          "Missing font profile mapping: " + font_key,
        )
    }
    let idx = probe.font_index(resolved)
    let loaded_family = probe.font_family(idx) catch { _ => "" }
    let base_family = font_key
      .split("|")
      .next()
      .map(v => v.to_owned())
      .unwrap_or(font_key)
    let is_fallback = resolved != font_key &&
      (
        loaded_family.is_empty() ||
        loaded_family.to_lower() != base_family.to_lower()
      )
    if is_fallback && !seen.contains(font_key) {
      seen.insert(font_key)
      substitutions.push({
        requested: font_key,
        resolved,
        reason: "wildcard-fallback",
      })
    }
  }
  if strict_fonts && !substitutions.is_empty() {
    @failure.reject(
      "missing-font",
      "Strict font mode rejects substituted font: " + substitutions[0].requested,
    )
  }
  substitutions
}

///|
fn prepare_render_image_headers(
  session : Session,
  flow : @layout.Flow,
  images : @layout.Images,
  degradations : Array[RenderDegradation],
  raw_bytes_by_key? : Map[String, Int32],
) -> Unit raise @failure.Failure {
  for key in collect_flow_image_keys(session, flow) {
    if images.contains(key) {
      continue
    }
    let source = session.image_bytes(key) catch {
      @failure.Failure(message~, ..) => {
        degradations.push({ kind: "missing-image", message, })
        images.add_unavailable(key)
        continue
      }
    }
    if !source.is_empty() && images.add_source(key, source) is Some(_) {
      continue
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
        continue
      }
    }
    if !session.prepare_image(key, images) {
      degradations.push({
        kind: "unavailable-image",
        message: "Image could not be decoded for layout: " + key,
      })
      images.add_unavailable(key)
    }
  }
}

///|
/// Renders a single 1-based page (optionally clipped/translated to `rect`) into a `FlatSceneBuffer`
/// without mutating session revision, selection, active page, or history.
pub fn Session::render_target(
  self : Session,
  page_1based : Int32,
  profile~ : Map[String, String] = Map([]),
  rect? : (Double, Double, Double, Double),
  transparent~ : Bool = false,
  strict_fonts~ : Bool = false,
  probe? : @layout.TextProbe,
  images? : @layout.Images,
) -> (Json, Bytes) raise @failure.Failure {
  let document = self.document()
  guard page_1based >= 1 else {
    @failure.reject("invalid-operation", "Page number must be 1-based and >= 1")
  }
  validate_render_rect(rect)
  let flow = if self.flow_cache is Some(cache) &&
    cache.flow.revision == self.revision &&
    physical_equal(cache.document, document) &&
    physical_equal(cache.parts, self.parts) &&
    physical_equal(cache.media, self.media) {
    cache.flow
  } else {
    let (parts, _, _) = self.note_transition(document, self.parts)
    { ..self, parts, }.flow_from(document, review=true)
  }
  let (render_probe, owns_probe) = match probe {
    Some(existing) => (existing.fork_render_resources(), true)
    None => (@layout.TextProbe::new(), true)
  }
  defer (if owns_probe {
    if probe is Some(existing) {
      existing.merge_pending_requests(render_probe)
    }
    render_probe.close()
  })
  let substitutions = resolve_render_fonts(
    flow, profile, render_probe, strict_fonts,
  )
  let active_images = match images {
    Some(existing) => existing
    None => @layout.Images::new()
  }
  let degradations : Array[RenderDegradation] = []
  let raw_bytes_by_key : Map[String, Int32] = Map([])
  prepare_render_image_headers(
    self,
    flow,
    active_images,
    degradations,
    raw_bytes_by_key~,
  )
  let raw_layout = @layout.paginate(
    render_probe,
    flow,
    profile,
    active_images,
    source_versions=true,
    share_geometry=true,
  )
  let layout = self.review_bars(raw_layout)
  let page_count = layout.pages.length()
  guard page_1based <= page_count else {
    @failure.reject(
      "invalid-operation",
      "Requested page \{page_1based} exceeds pageCount \{page_count}",
    )
  }
  for diag in layout.diagnostics {
    degradations.push({ kind: "layout-diagnostic", message: diag, })
  }
  let page_index = page_1based - 1
  let positioned = self.page_positioned(
    layout,
    render_probe,
    window=Some(Set([page_index])),
  )
  let target_page = positioned.pages[page_index]
  let single_doc : @layout.PositionedDocument = {
    pages: [target_page],
    fonts: positioned.fonts,
    links: [],
  }
  let (region, transform, images_out) : (
    @layout.DrawingRegion,
    @layout.Matrix,
    Array[String],
  ) = match rect {
    Some((rx, ry, rw, rh)) => {
      let ix0 = rx.max(0.0)
      let iy0 = ry.max(0.0)
      let ix1 = (rx + rw).min(target_page.width)
      let iy1 = (ry + rh).min(target_page.height)
      let iw = (ix1 - ix0).max(0.0)
      let ih = (iy1 - iy0).max(0.0)
      if iw <= 0.0 || ih <= 0.0 {
        degradations.push({
          kind: "empty-intersection",
          message: "Requested rect does not intersect page bounds",
        })
        let empty_region : @layout.DrawingRegion = {
          width: 0.0,
          height: 0.0,
          strokeRaster: @layout.FractionalStroke,
          glyphRaster: @layout.FractionalGlyphs,
          commands: [],
          nodes: [],
        }
        let transform : @layout.Matrix = {
          a: 1.0,
          b: 0.0,
          c: 0.0,
          d: 1.0,
          e: -rx,
          f: -ry,
        }
        (empty_region, transform, [])
      } else {
        let base_region = single_doc.drawing(
            active_images,
            clear=!transparent,
            stroke_raster=@layout.FractionalStroke,
            probe=render_probe,
          )[0]
        let transform : @layout.Matrix = {
          a: 1.0,
          b: 0.0,
          c: 0.0,
          d: 1.0,
          e: -ix0,
          f: -iy0,
        }
        let commands : Array[@layout.DrawCommand] = [
          @layout.ClipRect({ x: 0.0, y: 0.0, width: iw, height: ih, }),
          @layout.Transform(transform),
          ..base_region.commands,
          @layout.Restore,
          @layout.Restore,
        ]
        let clipped_region : @layout.DrawingRegion = {
          width: iw,
          height: ih,
          strokeRaster: base_region.strokeRaster,
          glyphRaster: base_region.glyphRaster,
          commands,
          nodes: [],
        }
        let images_out = single_doc.drawing_images(active_images)
        @layout.append_bitmap_glyph_images(images_out, [clipped_region])
        (clipped_region, transform, images_out)
      }
    }
    None => {
      let base_region = single_doc.drawing(
          active_images,
          clear=!transparent,
          stroke_raster=@layout.FractionalStroke,
          probe=render_probe,
        )[0]
      let images_out = single_doc.drawing_images(active_images)
      @layout.append_bitmap_glyph_images(images_out, [base_region])
      (base_region, @layout.Matrix::identity(), images_out)
    }
  }
  if probe is Some(existing) {
    let bmp_keys = @layout.drawing_bitmap_glyph_keys([region])
    if !bmp_keys.is_empty() {
      existing.sync_bitmap_cache_from(render_probe, bmp_keys)
    }
  }
  let scene_bytes = @layout.flat_scene([region], wide=true)
  let image_dims : Array[Json] = []
  for id in images_out {
    if id.has_prefix("bmp:") {
      if render_probe.bitmap_glyph_dimensions(id) is Some((w, h)) {
        image_dims.push({ "key": Json(id), "width": Json(w), "height": Json(h) })
      }
    } else if !id.has_prefix("unavailable:") &&
      active_images.get_by_identity(id) is Some(resource) &&
      resource.width > 0 &&
      resource.height > 0 {
      let mut out_w = resource.width
      let mut out_h = resource.height
      let mut scratch = active_images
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
  let target_json : Json = {
    "kind": "page",
    "page": page_1based,
    "rect": match rect {
      Some((x, y, w, h)) => { "x": x, "y": y, "width": w, "height": h }
      None => Json::null()
    },
  }
  let meta : Json = {
    "target": target_json,
    "revision": self.revision,
    "pageCount": page_count,
    "width": region.width,
    "height": region.height,
    "transform": transform,
    "transparent": transparent,
    "fontSubstitutions": substitutions,
    "degradations": degradations,
    "images": images_out,
    "imageDimensions": image_dims,
  }
  (meta, scene_bytes)
}
