///|
fn PdfSession::page(
  self : PdfSession,
  id : String,
) -> SourcePage raise @failure.Failure {
  self.check(self.revision)
  for page in self.pages {
    if page.id == id {
      return page
    }
  }
  @failure.reject("invalid-page", "Unknown PDF page: " + id)
}

///|
fn PdfSession::build_display(
  self : PdfSession,
  id : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  extract~ : Bool = false,
  search_only~ : Bool = false,
  retain_base~ : Bool = false,
  max_image_bytes? : Int64,
  defer_flate_decode~ : Bool = false,
) -> PageDisplay raise @failure.Failure {
  if self.ranged is Some(source) {
    let parsed = source.prepare_content(self, self.page(id), !search_only) catch {
      @failure.Failure(code="invalid-pdf" | "unsupported-pdf", ..) => None
      error => raise error
    }
    let remaining = match parsed {
      Some(parsed) =>
        { ..self.budget, steps: parsed.steps, decodedBytes: parsed.decoded, }
      None => self.budget
    }
    let result = source.with_objects(
      self.document,
      id,
      check_source => {
        self.interpret_display(
          id,
          supplied,
          profile,
          images,
          extract~,
          search_only~,
          check_source~,
          parsed~,
          max_image_bytes?,
          defer_flate_decode~,
        )
      },
      budget=remaining,
    )
    source.content = None
    return result
  }
  self.interpret_display(
    id,
    supplied,
    profile,
    images,
    extract~,
    search_only~,
    retain_base~,
    max_image_bytes?,
    defer_flate_decode~,
  )
}

///|
fn PdfSession::interpret_display(
  self : PdfSession,
  id : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  extract~ : Bool,
  search_only~ : Bool = false,
  retain_base~ : Bool = false,
  check_source~ : () -> Unit raise @failure.Failure = () => (),
  parsed~ : PdfParsedPageContent? = None,
  max_image_bytes? : Int64,
  defer_flate_decode~ : Bool = false,
) -> PageDisplay raise @failure.Failure {
  let page = self.page(id)
  let cacheable = retain_base &&
    !extract &&
    !search_only &&
    !defer_flate_decode &&
    !self.ocrLayers.contains(id) &&
    !@pdfcore.sdk_active()
  if cacheable &&
    self.baseDisplay is Some(base) &&
    base.matches(page, supplied, profile) {
    let context = base.context.fork_base(page, supplied, profile)
    let (steps, decodedBytes) = base.headroom
    let budget = { ..self.budget, steps, decodedBytes, }
    let display = Some(
      pdf_bound(budget, () => {
        context.finish_page_display(base.state, check_source)
      }),
    ) catch {
      _ => None
    }
    if display is Some(display) &&
      display.displayComplete &&
      display.diagnostics == base.context.diagnostics {
      return display
    }
    context.probe.close()
  }
  let probe = @layout.TextProbe::new(embedded_faces=true)
  errdefer probe.close()
  let next_base : Ref[(ContentContext, GraphicsState)?] = Ref(None)
  errdefer (if next_base.val is Some((context, _)) { context.probe.close() })
  let headroom : Ref[(Int32, Int32)?] = Ref(None)
  let display = pdf_bound(
    self.budget,
    () => {
      let context : ContentContext = {
        extraction: if extract {
          Some(PdfExtractionData::new())
        } else {
          None
        },
        searchOnly: search_only,
        sources: [],
        collectSource: !search_only,
        session: self,
        page,
        probe,
        supplied,
        profile,
        images,
        commands: [],
        diagnostics: [],
        spans: [],
        chunks: [],
        units: 0,
        textComplete: true,
        displayComplete: true,
        fonts: Map([]),
        nativeOutlines: Map([]),
        strokeGlyphs: Map([]),
        nativeOutlineBytes: Ref(0),
        preparedStrokePoints: Ref(0),
        colors: Map([]),
        optional: None,
        imageKeys: [],
        jpeg: Map([]),
        flateImages: Map([]),
        deferredImages: Map([]),
        forms: Map([]),
        marked: [],
        nesting: 0,
        max_image_bytes,
        decoded_image_bytes: 0L,
        defer_flate_decode,
      }
      let state : GraphicsState = {
        matrix: page.matrix,
        fill: "000000",
        stroke: "000000",
        width: 1,
        style: @layout.DrawStyle::default(),
        text: @pdflite.pdf_content_initial_text_state(),
        font: None,
        clips: 0,
        fillSpace: GrayColor,
        strokeSpace: GrayColor,
        softMask: None,
        fillPattern: None,
      }
      context.scope(
        @layout.ClipRect({ x: 0, y: 0, width: page.width, height: page.height, }),
      )
      context.commands.push(
        @layout.FillRect(
          {
            x: 0,
            y: 0,
            width: page.width,
            height: page.height,
            color: "ffffff",
          },
          screen_fractional=false,
        ),
      )
      let object = resolve(self.document, @syntax.PdfIndirect(page.number))
      check_source()
      try {
        let grouped = page_transparency_group(context, object, page.resources)
        let start = context.commands.length()
        let (bytes, origin) = if parsed is Some(parsed) {
          (b"", parsed.origin)
        } else {
          page_source(self.document, raw(object, "Contents"))
        }
        interpret(
          context,
          bytes,
          page.resources,
          id,
          state,
          0,
          origin=Some(origin),
          parsed~,
        )
        if grouped {
          @pdfcore.sdk_check(context.commands.length() - start)
          let commands = context.commands[start:].to_owned()
          input_layer_budget(commands, 1)
          context.commands.truncate(start)
          context.commands.push(@layout.Layer(1, commands))
        }
      } catch {
        @failure.Failure(code="limit-exceeded", ..) as error => raise error
        @failure.Failure(message~, ..) => {
          context.diagnostics.push(message)
          context.textComplete = false
          context.displayComplete = false
          context.commands.clear()
          context.imageKeys.clear()
          context.jpeg.clear()
          context.flateImages.clear()
          context.deferredImages.clear()
          images.clear()
          context.commands.push(
            @layout.FillRect(
              {
                x: 0,
                y: 0,
                width: page.width,
                height: page.height,
                color: "ffffff",
              },
              screen_fractional=false,
            ),
          )
          context.nesting = 0
        }
        @pdfcore.PdfError::FlateOutputLimitExceeded(_) =>
          @failure.reject("limit-exceeded", "PDF page stream exceeds budget")
        _ => {
          context.diagnostics.push("Malformed PDF page content")
          context.textComplete = false
          context.displayComplete = false
          context.commands.clear()
          context.imageKeys.clear()
          context.jpeg.clear()
          context.flateImages.clear()
          context.deferredImages.clear()
          images.clear()
          context.commands.push(
            @layout.FillRect(
              {
                x: 0,
                y: 0,
                width: page.width,
                height: page.height,
                color: "ffffff",
              },
              screen_fractional=false,
            ),
          )
          context.nesting = 0
        }
      }
      while context.nesting > 0 {
        context.restore()
      }
      context.marked.clear()
      context.collectSource = false
      self.append_ocr_spans(page, context)
      if search_only {
        return {
          response: None,
          extraction: None,
          sources: [],
          profile: profile.copy(),
          supplied_fonts: "",
          resources: images,
          imageBytes: 0,
          page: id,
          id: self.layoutId + 1,
          revision: self.revision,
          region: {
            width: page.width,
            height: page.height,
            strokeRaster: CoverageStroke,
            glyphRaster: CoverageGlyphs,
            commands: [],
            nodes: [],
          },
          text: context.chunks.join(""),
          spans: context.spans,
          annotationHits: [],
          textComplete: context.textComplete,
          displayComplete: context.displayComplete,
          diagnostics: context.diagnostics,
          images: [],
          jpeg: Map([]),
          flateImages: Map([]),
          deferredImages: Map([]),
          temporary: false,
          probe,
          outlines: [],
        }
      }
      if cacheable && context.displayComplete {
        next_base.val = Some(
          (context.fork_base(page, supplied, profile), state),
        )
      }
      context.finish_page_display(state, check_source)
    },
    headroom=if cacheable { Some(headroom) } else { None },
  )
  if next_base.val is Some((context, state)) {
    if headroom.val is Some(headroom) &&
      page_display_dependencies(self.document, page) is Some(dependencies) {
      self.clear_base_display()
      self.baseDisplay = Some({
        context,
        state,
        supplied_fonts: display.supplied_fonts,
        dependencies,
        headroom,
      })
    } else {
      context.probe.close()
    }
  }
  display
}

///|
fn ContentContext::finish_page_display(
  context : ContentContext,
  state : GraphicsState,
  check_source : () -> Unit raise @failure.Failure,
) -> PageDisplay raise {
  let bodySpans = context.spans.copy()
  let bodyText = context.chunks.join("")
  let bodyComplete = context.textComplete
  let page = context.page
  let probe = context.probe
  let nodes : Array[@layout.SceneSpan] = []
  let page_content_end = context.commands.length()
  if page_content_end > 0 {
    nodes.push({ nodeId: "page-content", start: 0, end: page_content_end, })
  }
  let appearances = render_appearances(context, state, nodes)
  check_source()
  let failed_images : Set[String] = Set([])
  let imageBytes = context.fit_image_budget(failed_images)
  let annotationHits = appearances
    .iter()
    .filter_map(fn(appearance) {
      let (hit, start, end) = appearance
      if !failed_images.is_empty() &&
        context.commands[start:end]
        .iter()
        .any(command => annotation_uses_failed_image(command, failed_images)) {
        None
      } else {
        Some(hit)
      }
    })
    .to_array()
  let outlines : Map[String, @layout.Outline] = Map([])
  for outline in probe.outline_resources() {
    outlines[outline.key] = outline
  }
  for (_, outline) in context.nativeOutlines {
    outlines[outline.key] = outline
  }
  let outlines = outlines.iter().map(pair => pair.1).to_array()
  guard outlines.fold(init=0L, (sum, item) => {
      sum + item.path.length().to_int64()
    }) <=
    8388608 else {
    @failure.reject("limit-exceeded", "PDF page outlines exceed budget")
  }
  @layout.annotate_gradient_clips(context.commands, device=true)
  {
    response: None,
    extraction: context.extraction,
    sources: context.sources,
    profile: context.profile.copy(),
    supplied_fonts: Json(context.supplied.font_info()).stringify(),
    resources: context.images,
    imageBytes,
    page: page.id,
    id: context.session.layoutId + 1,
    revision: context.session.revision,
    region: {
      width: page.width,
      height: page.height,
      strokeRaster: CoverageStroke,
      glyphRaster: CoverageGlyphs,
      commands: context.commands,
      nodes,
    },
    text: bodyText,
    spans: bodySpans,
    annotationHits,
    textComplete: bodyComplete,
    displayComplete: context.displayComplete,
    diagnostics: context.diagnostics,
    images: context.imageKeys.filter(key => !failed_images.contains(key)),
    jpeg: context.jpeg,
    flateImages: context.flateImages,
    deferredImages: context.deferredImages,
    temporary: false,
    probe,
    outlines,
  }
}

///|
/// Retain a bounded page view; background rendering preserves active selection.
fn PdfSession::retain_display(
  self : PdfSession,
  revision : Int32,
  page : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  activate~ : Bool = true,
  reuse~ : Bool = false,
) -> (PageDisplay, Bool) raise @failure.Failure {
  self.check(revision)
  let fonts = Json(supplied.font_info()).stringify()
  let cached = self.views
    .values()
    .find_first(view => {
      !view.temporary &&
      view.page == page &&
      view.revision == revision &&
      view.supplied_fonts == fonts &&
      profile.length() == view.profile.length() &&
      profile.iter().all(pair => view.profile.get(pair.0) == Some(pair.1))
    })
  if reuse {
    if cached is Some(view) {
      if activate {
        self.display = Some(view)
        self.current = page
        self.selection = (0, 0)
      }
      return (view, true)
    }
  }
  let temporary = @layout.Images::new()
  guard pdf_layout_serial.val < 2147483647 else {
    @failure.reject("limit-exceeded", "PDF drawing identity exhausted")
  }
  let candidate = cached.unwrap_or_else(() => {
    self.build_display(page, supplied, profile, temporary, retain_base=true)
  })
  errdefer (if cached is None { candidate.probe.close() })
  let mut retained : Int64 = candidate.imageBytes.to_int64()
  let mut count = 1
  let mut previous : Int32? = None
  for id, view in self.views {
    if view.page == page {
      previous = Some(id)
    } else {
      retained += view.imageBytes.to_int64()
      count += 1
    }
  }
  guard count <= 9 && (activate || retained <= 16777216) else {
    @failure.reject(
      "limit-exceeded", "Release PDF views before retaining more than nine pages or 16 MiB of images",
    )
  }
  let display = { ..candidate, id: pdf_layout_serial.val + 1, }
  if previous is Some(id) {
    if cached is None {
      self.views[id].probe.close()
    }
    self.views.remove(id)
  }
  self.views[display.id] = display
  if self.searchCache.length() < self.budget.pages {
    self.searchCache[page] = text_result(display)
  }
  self.layoutId = display.id
  pdf_layout_serial.val = display.id
  if activate {
    self.display = Some(display)
    self.current = page
    self.selection = (0, 0)
  } else if self.display is Some(active) && active.page == page {
    self.display = Some(display)
  }
  images.clear()
  for key in display.images {
    if !display.jpeg.contains(key) &&
      !display.flateImages.contains(key) &&
      !display.deferredImages.contains(key) {
      let image = display.resources.get(key)
      images.add(key, image.width, image.height, image.rgba)
    }
  }
  (display, false)
}

///|
fn display_content(display : PageDisplay) -> (PdfDisplayContent, Json, Bytes) {
  if display.response is Some(response) {
    return response
  }
  let content : PdfDisplayContent = {
    revision: display.revision,
    page: display.page,
    images: display.images,
    text: display.text,
    spans: display.spans.map(TextSpan::display_span),
    textComplete: display.textComplete,
    displayComplete: display.displayComplete,
    diagnostics: display.diagnostics,
  }
  let response = (
    content,
    Json(display.outlines),
    @layout.flat_scene([display.region], wide=true),
  )
  display.response = Some(response)
  response
}

///|
/// Serialize page content once; layout identity and reuse status remain per-call.
pub fn PdfSession::render_response(
  self : PdfSession,
  revision : Int32,
  page : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  images : @layout.Images,
  activate~ : Bool = true,
  reuse~ : Bool = false,
  save_scene~ : (Bytes) -> Int32,
  outline_delta? : (Json) -> String,
) -> String raise @failure.Failure {
  let (display, reused) = self.retain_display(
    revision,
    page,
    supplied,
    profile,
    images,
    activate~,
    reuse~,
  )
  let (content, outlines, scene) = display_content(display)
  self.encode_display(
    display.id,
    reused,
    save_scene(scene),
    content,
    outlines,
    outline_delta?,
  )
}

///|
fn PdfSession::encode_display(
  self : PdfSession,
  id : Int32,
  reused : Bool,
  scene_slot : Int32,
  content : PdfDisplayContent,
  outlines : Json,
  outline_delta? : (Json) -> String,
) -> String {
  let body = match self.encodedDisplay {
    Some((previous, body)) if physical_equal(previous, content) => body
    _ => {
      self.encodedDisplay = None
      let encoded = Json(content).stringify()
      let body = encoded[1:].to_owned()
      // One cached string, at most 8 MiB even with UTF-16 storage; larger pages still render.
      if body.length() <= 4194304 {
        self.encodedDisplay = Some((content, body))
      }
      body
    }
  }
  let outlines = match outline_delta {
    Some(encode) => encode(outlines)
    None => outlines.stringify()
  }
  let read_only = Json(self.readOnlyReason).stringify()
  "{\"id\":\{id},\"reused\":\{reused},\"sceneSlot\":\{scene_slot},\"readOnlyReason\":\{read_only},\"outlines\":" +
  outlines +
  "," +
  body
}

///|
fn PdfSession::current_display(
  self : PdfSession,
  id : Int32,
) -> PageDisplay raise @failure.Failure {
  self.check(self.revision)
  guard self.views.get(id) is Some(display) &&
    display.id == id &&
    display.revision == self.revision else {
    @failure.reject("stale-layout", "PDF geometry requires the displayed page")
  }
  display
}

///|
/// Extract in content order without changing the displayed page or its selection.
pub fn PdfSession::extract(
  self : PdfSession,
  revision : Int32,
  page : String,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> PdfText raise @failure.Failure {
  self.check(revision)
  if self.display is Some(display) &&
    display.page == page &&
    display.revision == revision {
    return text_result(display)
  }
  let display = self.build_display(
    page,
    supplied,
    profile,
    @layout.Images::new(),
  )
  let result = text_result(display)
  display.probe.close()
  result
}

///|
fn text_result(display : PageDisplay) -> PdfText {
  {
    page: display.page,
    revision: display.revision,
    text: display.text,
    spans: display.spans,
    complete: display.textComplete,
    diagnostics: display.diagnostics,
  }
}

///|
pub fn PdfSession::select_text(
  self : PdfSession,
  layout_id : Int32,
  anchor : Int32,
  focus : Int32,
) -> PdfSelection raise @failure.Failure {
  let display = self.current_display(layout_id)
  guard anchor >= 0 &&
    focus >= 0 &&
    anchor <= display.text.length() &&
    focus <= display.text.length() else {
    @failure.reject("invalid-selection", "PDF selection is outside page text")
  }
  for offset in [anchor, focus] {
    guard offset == 0 ||
      offset == display.text.length() ||
      !(display.text[offset - 1].to_int() >= 0xd800 &&
      display.text[offset - 1].to_int() <= 0xdbff &&
      display.text[offset].to_int() >= 0xdc00 &&
      display.text[offset].to_int() <= 0xdfff) else {
      @failure.reject(
        "invalid-selection", "PDF selection splits a surrogate pair",
      )
    }
  }
  self.selection = (anchor, focus)
  self.textRange = None
  self.display = Some(display)
  self.current = display.page
  let start = anchor.min(focus)
  let end = anchor.max(focus)
  {
    page: display.page,
    layoutId: layout_id,
    revision: self.revision,
    anchor,
    focus,
    quads: display.spans
    .filter(span => span.cropVisible && span.start < end && span.end > start)
    .map(span => span.quad),
  }
}

///|
pub fn PdfSession::selected_text(
  self : PdfSession,
  layout_id : Int32,
) -> String raise @failure.Failure {
  let display = self.current_display(layout_id)
  let (a, b) = self.selection
  let start = a.min(b)
  let end = a.max(b)
  visible_text(display, start, end)
}

///|
pub fn PdfSession::hit(
  self : PdfSession,
  layout_id : Int32,
  x : Double,
  y : Double,
) -> PdfHit raise @failure.Failure {
  let display = self.current_display(layout_id)
  guard !x.is_nan() && !y.is_nan() && !x.is_inf() && !y.is_inf() else {
    @failure.reject("invalid-position", "PDF hit requires finite coordinates")
  }
  let mut best : (TextSpan, Double, Double)? = None
  for span in display.spans {
    if !span.cropVisible || span.end <= span.start {
      continue
    }
    let q = span.quad
    let a = q[6] - q[0]
    let b = q[7] - q[1]
    let c = q[2] - q[0]
    let d = q[3] - q[1]
    let determinant = a * d - b * c
    if determinant.abs() < 0.000000001 {
      continue
    }
    let px = x - q[0]
    let py = y - q[1]
    let u = (d * px - c * py) / determinant
    let v = (-b * px + a * py) / determinant
    let distance = (u - u.max(0).min(1)).abs() + (v - v.max(0).min(1)).abs()
    if best is None || distance < best.unwrap().1 {
      best = Some((span, distance, u))
    }
  }
  let offset = match best {
    Some((span, _, u)) => if u < 0.5 { span.start } else { span.end }
    None => 0
  }
  let mut annotation = None
  if x >= 0 && y >= 0 && x <= display.region.width && y <= display.region.height {
    let hits = display.annotationHits
    for i = hits.length() - 1; i >= 0; i = i - 1 {
      let hit = hits[i]
      let rect = hit.bounds
      if x >= rect.x &&
        x <= rect.x + rect.width &&
        y >= rect.y &&
        y <= rect.y + rect.height {
        annotation = Some(hit.id)
        break
      }
    }
  }
  {
    page: display.page,
    layoutId: layout_id,
    revision: self.revision,
    offset,
    annotation,
  }
}

///|
/// Release a page view and reject subsequent geometry or image requests for it.
pub fn PdfSession::release_view(self : PdfSession, id : Int32) -> Unit {
  if self.views.get(id) is Some(view) {
    view.probe.close()
    view.resources.clear()
    self.views.remove(id)
    self.encodedDisplay = None
    if self.display is Some(active) && active.id == id {
      self.display = None
      self.selection = (0, 0)
    }
  }
}

///|
pub fn PdfSession::permissions(self : PdfSession) -> PdfPermissions {
  self.permissions
}
