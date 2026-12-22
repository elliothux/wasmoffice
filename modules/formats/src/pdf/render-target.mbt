///|
fn render_target_rect_json(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Json {
  { "x": x, "y": y, "width": w, "height": h }
}

///|
fn collect_font_substitutions(diagnostics : Array[String]) -> Array[Json] {
  let subs : Array[Json] = []
  let seen : Map[String, Bool] = Map([])
  for diag in diagnostics {
    if seen.contains(diag) {
      continue
    }
    let sub_prefix = "Explicit font substitution: "
    let missing_prefix = "Font cannot be displayed without a supported embedded or explicit substitute font: "
    if diag.has_prefix(sub_prefix) {
      seen[diag] = true
      let font = diag[sub_prefix.length():].to_owned()
      subs.push({ "font": font, "kind": "substituted", "message": diag })
    } else if diag.has_prefix(missing_prefix) {
      seen[diag] = true
      let font = diag[missing_prefix.length():].to_owned()
      subs.push({ "font": font, "kind": "missing", "message": diag })
    } else if diag.contains("glyph") ||
      diag.contains("font") ||
      diag.contains("Font") {
      seen[diag] = true
      subs.push({ "font": "", "kind": "missing-glyph", "message": diag })
    }
  }
  subs
}

///|
fn strip_background_fill(
  commands : Array[@layout.DrawCommand],
  nodes : Array[@layout.SceneSpan],
  page_width : Double,
  page_height : Double,
) -> (Array[@layout.DrawCommand], Array[@layout.SceneSpan]) {
  let mut removed = -1
  for index, command in commands {
    if index <= 1 &&
      command
      is FillRect(
        { x: 0.0, y: 0.0, width, height, color: "ffffff", },
        screen_fractional=false,
      ) &&
      width == page_width &&
      height == page_height {
      removed = index
      break
    }
  }
  if removed < 0 {
    return (commands, nodes)
  }
  let next_commands : Array[@layout.DrawCommand] = []
  for index, command in commands {
    if index != removed {
      next_commands.push(command)
    }
  }
  let next_nodes : Array[@layout.SceneSpan] = []
  for span in nodes {
    let start = if span.start > removed { span.start - 1 } else { span.start }
    let end = if span.end > removed { span.end - 1 } else { span.end }
    if end > start {
      next_nodes.push({ nodeId: span.nodeId, start, end, })
    }
  }
  (next_commands, next_nodes)
}

///|
/// Render one 1-based page (or post-rotation top-left logical rect) to a flat scene
/// without mutating active page, selection, revision, views, or history.
pub fn PdfSession::render_target(
  self : PdfSession,
  page_1based : Int32,
  rect? : (Double, Double, Double, Double),
  transparent~ : Bool = false,
  strict_fonts~ : Bool = false,
  probe? : @layout.TextProbe,
  profile~ : Map[String, String] = Map([]),
  images? : @layout.Images,
  max_image_bytes? : Int32,
  max_scene_bytes? : Int32,
  defer_flate_decode~ : Bool = false,
) -> (Json, Bytes) raise @failure.Failure {
  self.check(self.revision)
  if max_image_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxImageBytes must be non-negative")
  }
  if max_scene_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxSceneBytes must be non-negative")
  }
  guard page_1based >= 1 && page_1based <= self.pages.length() else {
    @failure.reject(
      "invalid-page",
      "PDF page index \{page_1based} is out of range 1..\{self.pages.length()}",
    )
  }
  let page = self.pages[page_1based - 1]
  let clipped : (Double, Double, Double, Double)? = match rect {
    Some((rx, ry, rw, rh)) => {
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
          "invalid-target", "PDF render target rectangle requires finite coordinates and positive dimensions",
        )
      }
      let ix0 = rx.max(0.0)
      let iy0 = ry.max(0.0)
      let ix1 = (rx + rw).min(page.width)
      let iy1 = (ry + rh).min(page.height)
      let iw = ix1 - ix0
      let ih = iy1 - iy0
      guard iw > 0 && ih > 0 else {
        @failure.reject(
          "empty-target", "PDF render target rectangle does not intersect page bounds",
        )
      }
      Some((ix0, iy0, iw, ih))
    }
    None => None
  }
  let (supplied, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  defer (if owns_probe { supplied.close() })
  let (images_store, owns_images) = if defer_flate_decode {
    (@layout.Images::new(), true)
  } else {
    match images {
      Some(existing) => (existing, false)
      None => (@layout.Images::new(), true)
    }
  }
  let display = self.build_display(
    page.id,
    supplied,
    profile,
    images_store,
    max_image_bytes?=max_image_bytes.map(v => v.to_int64()),
    defer_flate_decode~,
  )
  let mut retained = false
  defer (if !retained {
    display.probe.close()
    if owns_images {
      images_store.clear()
    }
  })
  let font_substitutions = collect_font_substitutions(display.diagnostics)
  if strict_fonts && !font_substitutions.is_empty() {
    @failure.reject(
      "missing-font",
      "Strict font mode rejected substituted or missing PDF font on page \{page_1based}",
    )
  }
  let degradations : Array[String] = display.diagnostics.copy()
  if !display.displayComplete &&
    !degradations.contains("Page display rendering is incomplete") {
    degradations.push("Page display rendering is incomplete")
  }
  if !display.textComplete &&
    !degradations.contains("Page Unicode mapping is incomplete") {
    degradations.push("Page Unicode mapping is incomplete")
  }
  let base_commands = display.region.commands.copy()
  let base_nodes = display.region.nodes.copy()
  let (commands, nodes) = if transparent {
    strip_background_fill(base_commands, base_nodes, page.width, page.height)
  } else {
    (base_commands, base_nodes)
  }
  let (
    target_width,
    target_height,
    target_transform,
    final_commands,
    final_nodes,
  ) = match clipped {
    Some((ix0, iy0, iw, ih)) => {
      let wrapped : Array[@layout.DrawCommand] = [
        @layout.ClipRect({ x: 0, y: 0, width: iw, height: ih, }),
        @layout.Transform({ a: 1, b: 0, c: 0, d: 1, e: -ix0, f: -iy0, }),
      ]
      wrapped.append(commands)
      wrapped.push(@layout.Restore)
      wrapped.push(@layout.Restore)
      let shifted_nodes = nodes.map(span => {
        (
          { nodeId: span.nodeId, start: span.start + 2, end: span.end + 2, } :
          @layout.SceneSpan)
      })
      (
        iw,
        ih,
        ({ a: 1, b: 0, c: 0, d: 1, e: -ix0, f: -iy0, } : @layout.Matrix),
        wrapped,
        shifted_nodes,
      )
    }
    None =>
      (page.width, page.height, @layout.Matrix::identity(), commands, nodes)
  }
  let target_region : @layout.DrawingRegion = {
    width: target_width,
    height: target_height,
    strokeRaster: CoverageStroke,
    glyphRaster: CoverageGlyphs,
    commands: final_commands,
    nodes: final_nodes,
  }
  if max_scene_bytes is Some(limit) &&
    @layout.min_flat_scene_bytes([target_region], wide=true) > limit.to_int64() {
    @failure.reject(
      "limit-exceeded", "PDF render scene exceeds maxSceneBytes budget",
    )
  }
  let scene = @layout.flat_scene([target_region], wide=true)
  if max_scene_bytes is Some(limit) &&
    scene.length().to_int64() > limit.to_int64() {
    @failure.reject(
      "limit-exceeded", "PDF render scene exceeds maxSceneBytes budget",
    )
  }
  let (mx, my, mr, mt) = rectangle(page.media)
  let (cx, cy, cr, ct) = rectangle(page.crop)
  let crop_box = [cx.max(mx), cy.max(my), cr.min(mr), ct.min(mt)]
  let images_meta : Array[Json] = []
  for key in display.images {
    if display.jpeg.get(key) is Some(jpeg) {
      let (w, h) = jpeg.display_size()
      images_meta.push({
        "key": key,
        "width": w,
        "height": h,
        "encoding": "jpeg",
        "rawBytes": jpeg.raw_bytes().min(2147483647L).to_int(),
      })
    } else if display.flateImages.get(key) is Some(flate) {
      let (w, h) = flate.preview.unwrap_or((flate.width, flate.height))
      images_meta.push({
        "key": key,
        "width": w,
        "height": h,
        "encoding": "flate",
        "rawBytes": flate.raw_bytes().min(2147483647L).to_int(),
      })
    } else if display.deferredImages.get(key) is Some(deferred) {
      let (w, h) = deferred.display_size()
      images_meta.push({
        "key": key,
        "width": w,
        "height": h,
        "encoding": deferred.encoding,
        "rawBytes": deferred.raw_bytes().min(2147483647L).to_int(),
      })
    } else {
      let info : Json = try display.resources.get(key) catch {
        _ =>
          (
            {
              "key": key,
              "width": 0,
              "height": 0,
              "encoding": "unknown",
              "rawBytes": 0,
            } : Json)
      } noraise {
        img =>
          (
            {
              "key": key,
              "width": img.width,
              "height": img.height,
              "encoding": "rgba",
              "rawBytes": 0,
            } : Json)
      }
      images_meta.push(info)
    }
  }
  let mut retained_layout_id : Int32? = None
  if defer_flate_decode &&
    (
      !display.flateImages.is_empty() ||
      !display.jpeg.is_empty() ||
      !display.deferredImages.is_empty() ||
      !display.images.is_empty()
    ) {
    guard pdf_layout_serial.val < 2147483647 else {
      @failure.reject("limit-exceeded", "PDF drawing identity exhausted")
    }
    guard self.views.length() < 9 else {
      @failure.reject(
        "limit-exceeded", "Release PDF views before retaining more than nine pages",
      )
    }
    let id = pdf_layout_serial.val + 1
    self.views[id] = { ..display, id, temporary: true, }
    pdf_layout_serial.val = id
    retained = true
    retained_layout_id = Some(id)
  }
  let meta_fields : Map[String, Json] = {
    "target": {
      "kind": "page",
      "page": page_1based,
      "pageId": page.id,
      "rect": match clipped {
        Some((ix0, iy0, iw, ih)) => render_target_rect_json(ix0, iy0, iw, ih)
        None => Json::null()
      },
    },
    "revision": self.revision,
    "width": target_width,
    "height": target_height,
    "cropBox": crop_box,
    "rotation": page.rotate,
    "transform": ToJson::to_json(target_transform),
    "displayMatrix": ToJson::to_json(page.matrix),
    "transparent": transparent,
    "fontSubstitutions": font_substitutions,
    "degradations": degradations,
    "images": images_meta,
    "outlines": ToJson::to_json(display.outlines),
  }
  if retained_layout_id is Some(id) {
    meta_fields["layoutId"] = Json(id)
  }
  (Json::object(meta_fields), scene)
}
