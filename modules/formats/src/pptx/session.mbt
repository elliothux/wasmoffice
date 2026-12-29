///|
pub const SlideCountLimit : Int32 = 256

///|
struct Session {
  opc : @opc.Package
  source_checkpoint : () -> Unit raise @failure.Failure
  mut defer_query : Bool
  mut main : Tree
  mut parts : Map[String, @xml.Document]
  mut media : Map[String, Bytes]
  external_media : Map[String, ExternalMedia]
  mut removed : Array[String]
  mut slide_sequence : Int64
  mut layout_sequence : Int64
  mut master_sequence : Int64
  cache : SourceCache
  budget : @archive.Budget
  mut width : Double
  mut height : Double
  mut slides : Array[Slide]
  mut last_slide : String
  mut source_view : Slide?
  mut selection : Selection
  mut revision : Int32
  mut content_revision : Int32
  history : Array[History]
  redo : Array[History]
  mut history_bytes : Int32
  capture_batch_history : Bool
  mut input_group : Int32?
  mut candidate : Candidate?
  mut relationship_snapshot : RelationshipSnapshot?
  mut slide_stats : Map[String, SlideStats]
  mut paint_cache : SlidePaintCache?
  mut object_queries : ObjectQueries?
  mut theme_query : ThemeQuery?
  mut view : View?
  mut sequence : Int32
  mut media_sequence : Int32
  mut object_sequence : Int64
  mut closed : Bool
  mut date_time : DateTime?
  mut showing : ShowState?
  mut show_drawing : ShowDrawing?
}

///|
pub fn Session::open(
  bytes : Bytes,
  budget : @archive.Budget,
  date_time? : String,
) -> Session raise @failure.Failure {
  Session::from_package(@opc.Package::open(bytes, budget), budget, date_time~)
}

///|
/// Opens a presentation from a stable byte source that supports exact ranges.
pub fn Session::open_reader(
  size : Int64,
  read_at : (Int64, Int32) -> BytesView raise @failure.Failure,
  budget : @archive.Budget,
  date_time? : String,
) -> Session raise @failure.Failure {
  Session::from_package(
    @opc.Package::open_reader(size, read_at, budget),
    budget,
    date_time~,
  )
}

///|
fn Session::from_package(
  opc : @opc.Package,
  budget : @archive.Budget,
  date_time~ : String? = None,
) -> Session raise @failure.Failure {
  errdefer opc.close()
  PresentationReader::open(opc, budget, date_time?).finish()
}

///|
struct PresentationReader {
  opc : @opc.Package
  budget : @archive.Budget
  date_time : DateTime?
  main : Tree
  cache : SourceCache
  width : Double
  height : Double
  targets : Array[String]
  slides : Array[Slide]
  metafiles : Map[String, @layout.Metafile]
  mut object_count : Int32
  mut finished : Bool
}

///|
/// Reads the presentation manifest before loading individual slides.
pub fn PresentationReader::open(
  opc : @opc.Package,
  budget : @archive.Budget,
  date_time? : String,
) -> PresentationReader raise @failure.Failure {
  let date_time = date_time.map(read_date_time)
  guard !opc.signed else {
    @failure.reject("unsupported-pptx", "Signed presentations are unsupported")
  }
  for rel in opc.relationships() {
    guard !rel.kind.has_prefix("http://purl.oclc.org/ooxml/") else {
      @failure.reject("unsupported-pptx", "Strict OOXML is unsupported")
    }
  }
  let main_part = relation(opc, "", "officeDocument").unwrap_or_error(
    @failure.Failure(
      code="malformed-pptx",
      part="",
      offset=-1,
      message="Missing presentation relationship",
    ),
  )
  guard opc.content_type(main_part) ==
    Some(
      "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml",
    ) else {
    @failure.reject("unsupported-pptx", "Only Transitional PPTX is supported")
  }
  let cache = SourceCache::new()
  let main = load_tree(opc, cache, main_part)
  let root = main.root("presentation")
  let (width, height) = presentation_size(main)
  let targets : Array[String] = []
  let ids : Map[String, Bool] = Map([])
  let paths : Map[String, Bool] = Map([])
  let list = main.required(root.id, "sldIdLst", uri=presentation_uri)
  for node in main.all(list.id, "sldId", uri=presentation_uri) {
    let id = source_identity(node.attribute("id").unwrap_or(""))
    ignore(number(id, 256, 2147483647))
    let link = node.attribute("id", uri=relationship_uri).unwrap_or("")
    let rel = opc
      .relationships()
      .iter()
      .find_first(rel => rel.owner == main_part && rel.id == link)
    guard !ids.contains(id) &&
      rel is Some(rel) &&
      !rel.external &&
      rel.kind == relationship_uri + "/slide" &&
      !paths.contains(rel.target) &&
      opc.content_type(rel.target) ==
      Some(
        "application/vnd.openxmlformats-officedocument.presentationml.slide+xml",
      ) else {
      @failure.reject(
        "malformed-pptx", "Invalid slide identity or relationship",
      )
    }
    guard targets.length() < SlideCountLimit else {
      @failure.reject("limit-exceeded", "Slides exceed \{SlideCountLimit}")
    }
    targets.push(rel.target)
    paths[rel.target] = true
    ids[id] = true
  }
  guard !targets.is_empty() else {
    @failure.reject("malformed-pptx", "Presentation has no slides")
  }
  {
    opc,
    budget,
    date_time,
    main,
    cache,
    width,
    height,
    targets,
    slides: [],
    metafiles: Map([]),
    object_count: 0,
    finished: false,
  }
}

///|
/// Loads slides from the current cursor. A failed source read leaves earlier
/// slides intact. The checkpoint also guards later source views and selections
/// against publishing partial results from the same reader.
pub fn PresentationReader::finish(
  self : PresentationReader,
  checkpoint~ : () -> Unit raise @failure.Failure = () => (),
) -> Session raise @failure.Failure {
  guard !self.finished else {
    @failure.reject("invalid-operation", "Presentation reader already finished")
  }
  let {
    opc,
    budget,
    date_time,
    main,
    cache,
    width,
    height,
    targets,
    slides,
    ..
  } = self
  // Resume the exact TIFF lookup that suspended this slide before reparsing its XML.
  if cache.pending_tiff is Some(key) {
    ignore(cache.embedded_tiff_size(opc, key, Map([])))
  }
  for index in slides.length()..<targets.length() {
    let target = targets[index]
    let slide = read_slide(
      opc,
      main,
      cache,
      load_tree(opc, cache, target),
      index~,
      date_time~,
      metafiles=self.metafiles,
      media=Map([]),
    ) catch {
      @failure.Failure(code~, part="", offset~, message~) =>
        @failure.reject(code, message, part=target, offset~)
      @failure.Failure(..) as error => raise error
    }
    checkpoint()
    guard slide.objects.length() <= 16384 - self.object_count else {
      @failure.reject("limit-exceeded", "Presentation objects exceed 16384")
    }
    self.object_count += slide.objects.length()
    slides.push(slide)
  }
  let session : Session = {
    opc,
    source_checkpoint: checkpoint,
    defer_query: false,
    main,
    parts: Map([]),
    media: Map([]),
    external_media: Map([]),
    removed: [],
    slide_sequence: 256L,
    layout_sequence: 2147483648L,
    master_sequence: 2147483648L,
    cache,
    budget,
    width,
    height,
    slides,
    last_slide: slides[0].tree.part,
    source_view: None,
    selection: {
      slide: slides[0].tree.part,
      object: "",
      objects: [],
      mode: "object",
      anchor: 0,
      focus: 0,
    },
    revision: 0,
    content_revision: 0,
    history: [],
    redo: [],
    history_bytes: 0,
    capture_batch_history: false,
    input_group: None,
    candidate: None,
    relationship_snapshot: None,
    slide_stats: Map([]),
    paint_cache: None,
    object_queries: None,
    theme_query: None,
    view: None,
    sequence: 0,
    media_sequence: 0,
    object_sequence: 1,
    closed: false,
    date_time,
    showing: None,
    show_drawing: None,
  }
  session.validate_slides(main, slides)
  checkpoint()
  self.metafiles.clear()
  self.finished = true
  session
}

///|
fn Session::check(self : Session) -> Unit raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "PPTX session is closed")
  }
}

///|
pub fn Session::check_idle(self : Session) -> Unit raise @failure.Failure {
  self.check_candidate_idle()
  guard self.showing is None else {
    @failure.reject("active-show", "End the slideshow before editing")
  }
}

///|
fn Session::check_candidate_idle(self : Session) -> Unit raise @failure.Failure {
  self.check()
  guard self.candidate is None else {
    @failure.reject(
      "active-gesture", "Complete or cancel composition or drag first",
    )
  }
}

///|
fn Session::gesture(
  self : Session,
  revision : Int32,
  id : Int32,
) -> Candidate raise @failure.Failure {
  self.check_revision(revision)
  guard self.candidate is Some(candidate) &&
    candidate.id == id &&
    candidate.revision == revision else {
    @failure.reject("stale-gesture", "Gesture identity changed")
  }
  candidate
}

///|
fn Session::check_revision(
  self : Session,
  revision : Int32,
) -> Unit raise @failure.Failure {
  self.check()
  guard revision == self.revision else {
    @failure.reject("revision-conflict", "Presentation revision changed")
  }
}

///|
fn Session::index(
  self : Session,
  slide : String,
) -> Int32 raise @failure.Failure {
  self.check()
  for index, item in self.slides {
    if item.tree.part == slide {
      return index
    }
  }
  @failure.reject("invalid-slide", "Unknown slide identity")
}

///|
fn Session::current(self : Session) -> Slide raise @failure.Failure {
  self.check()
  self.candidate
  .map(item => item.slide)
  .unwrap_or_else(() => self.source_slide(self.selection.slide))
}

///|
fn Slide::object(self : Slide, id : String) -> Object raise @failure.Failure {
  self
  .find_object(id)
  .unwrap_or_error(
    @failure.Failure(
      code="invalid-object",
      part=self.tree.part,
      offset=-1,
      message="Unknown object identity",
    ),
  )
}

///|
#derive(ToJson)
priv struct QueryBackground {
  value : Json
  explicit : Bool
  reason : String
}

///|
fn Slide::query_summary(self : Slide) -> Json {
  { "id": self.tree.part, "hidden": self.hidden, "title": self.title() }
}

///|
#derive(ToJson)
priv struct QueryState {
  revision : Int32
  contentRevision : Int32
  editView : EditViewQuery
  guides : Json
  snapping : SnappingQuery
  formatting : Json
  paragraph : Json
  table : Json
  groupReason : String
  ungroupReason : String
  slideOrderReason : String
  slideSizeReason : String
  slideVisibilityReason : String
  sections : SlideCollectionQuery[QuerySection]
  notes : NotesQuery
  transition : QueryTransition
  animations : SlideCollectionQuery[SlideAnimation]
  customShows : SlideCollectionQuery[CustomShow]
  showSettings : ShowSettingsQuery
  footer : QueryFooter
  firstSlideNumber : Double
  comments : Json
  textHyperlink : Json
  slideLayout : SlideLayoutQuery
  themeColors : Array[ThemeColorSlot]
  themeFonts : Array[ThemeFontSlot]
  background : QueryBackground
  width : Double
  height : Double
  slide : String
  slides : Json
  objects : Json
  mediaPlayback : MediaPlaybackQuery
  fontKeys : Array[String]
  imageKeys : Array[String]
  selection : Selection
  transformFrame : Json
  canUndo : Bool
  canRedo : Bool
  historyBytes : Int32
  candidateId : Json
  readOnlyReason : String
  diagnostics : Array[String]
  approximations : Array[String]
}

///|
pub fn Session::current_revision(
  self : Session,
) -> Int32 raise @failure.Failure {
  self.check()
  self.revision
}

///|
pub fn Session::query(self : Session) -> Json raise @failure.Failure {
  if self.defer_query {
    Json::null()
  } else {
    self.query_state(compact_drag=false)
  }
}

///|
/// Apply a ranged edit whose readback is requested as a separate operation.
pub fn Session::edit_without_query(
  self : Session,
  apply : () -> Json raise @failure.Failure,
) -> Json raise @failure.Failure {
  let previous = self.defer_query
  self.defer_query = true
  defer {
    self.defer_query = previous
  }
  let result = apply()
  (self.source_checkpoint)()
  result
}

///|
fn Session::query_state(
  self : Session,
  compact_drag~ : Bool,
) -> Json raise @failure.Failure {
  let current = self.current()
  let relationship_source = self.relationship_source(self.parts)
  let links = relationship_source.links
  let deletion_reason = self.deletion_group_reason()
  let visibility_page_reason = self.object_visibility_page_reason(current)
  let fonts = self.cached_font_keys(current)
  let theme = self.query_theme()
  let visibility_reason = self.slide_visibility_reason()
  let selection = self.candidate
    .map(item => item.selection)
    .unwrap_or(self.selection)
  let objects = if compact_drag {
    let source = self.source_slide(current.tree.part)
    let changed : Array[Object] = []
    for index, object in current.objects {
      // Include the selection and any objects replaced by the preview.
      if selection.objects.contains(object.id) ||
        !(source.objects.get(index) is Some(original) &&
        physical_equal(original, object)) {
        changed.push(object)
      }
    }
    changed
  } else {
    current.objects
  }
  let result : QueryState = {
    revision: self.revision,
    contentRevision: self.content_revision,
    editView: self.edit_view_query(current),
    guides: self.guides_query(),
    snapping: self.snapping_query(),
    formatting: self.formatting_query(),
    paragraph: self.paragraph_query(),
    table: nullable_json(self.table_query()),
    groupReason: self.group_edit_reason(false),
    ungroupReason: self.group_edit_reason(true),
    slideOrderReason: self.slide_order_reason(reason=visibility_reason),
    slideSizeReason: self.slide_size_reason(
      visibility_reason, relationship_source,
    ),
    slideVisibilityReason: visibility_reason,
    sections: self.section_query(),
    notes: self.notes_query(current.tree.part),
    transition: self.transition_query(current),
    animations: self.animation_query(current),
    customShows: self.custom_show_query(),
    showSettings: self.show_settings_query(),
    footer: self.footer_query(current),
    firstSlideNumber: presentation_first_number(self.main),
    comments: self.comments_query(current.tree.part, links),
    textHyperlink: self.text_hyperlink_query(links),
    slideLayout: self.layout_query(current),
    themeColors: theme.colors,
    themeFonts: theme.fonts,
    background: {
      value: current.background.to_json(),
      explicit: current.tree.one(
        current.tree.required(
          current.tree.document.nodes()[0].id,
          "cSld",
          uri=presentation_uri,
        ).id,
        "bg",
        uri=presentation_uri,
      )
      is Some(_),
      reason: self.background_reason(current),
    },
    width: self.width,
    height: self.height,
    slide: self.selection.slide,
    slides: Json::array(
      self.slides.map(slide => {
        match self.slide_stats.get(slide.tree.part) {
          Some(stats) if physical_equal(stats.slide, slide) => stats.summary
          _ => slide.query_summary()
        }
      }),
    ),
    objects: Json::array(
      self.query_objects(
        current, objects, links, deletion_reason, visibility_page_reason, compact_drag,
      ),
    ),
    mediaPlayback: self.media_playback_query(),
    fontKeys: fonts,
    imageKeys: self.image_keys(false, false),
    selection,
    transformFrame: current.transform_frame(selection),
    canUndo: !self.history.is_empty(),
    canRedo: !self.redo.is_empty(),
    historyBytes: self.history_bytes +
    [..self.history, ..self.redo].fold(init=0, (sum, entry) => {
      sum + entry.media_bytes
    }),
    candidateId: self.candidate
    .map(item => Json(item.id))
    .unwrap_or(Json::null()),
    readOnlyReason: current.read_only,
    diagnostics: current.diagnostics,
    approximations: current.diagnostics.filter(message => {
      current.approximations.contains(message)
    }),
  }
  let json = ToJson::to_json(result)
  if compact_drag && json is Object(fields) {
    fields["changedObjects"] = fields["objects"]
    ignore(fields.remove("objects"))
  }
  json
}

///|
pub const ObjectSelectionCount : Int32 = 256

///|
fn Object::text_selection_reason(self : Object) -> String {
  if self.text_reason.is_empty() && self.paragraphs.is_empty() {
    "Object has no text frame"
  } else {
    self.text_reason
  }
}

///|
pub fn Session::select(
  self : Session,
  revision : Int32,
  slide : String,
  object : String,
  mode : String,
  anchor : Int32,
  focus : Int32,
  objects~ : Array[String]? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  let previous_source = self.source_view
  let previous_slide = self.last_slide
  let previous_selection = self.selection
  let previous_view = self.view
  errdefer {
    self.source_view = previous_source
    self.last_slide = previous_slide
    self.selection = previous_selection
    self.view = previous_view
  }
  let current = self.source_slide(slide)
  if slide != self.selection.slide &&
    !self.slides.any(item => item.tree.part == slide) {
    guard current.objects.length() <= 4096 else {
      @failure.reject("limit-exceeded", "Source view objects exceed 4096")
    }
    self.validate(current)
  }
  guard ["object", "text"].contains(mode) else {
    @failure.reject("invalid-operation", "Unknown selection mode")
  }
  let objects = objects.unwrap_or(if object.is_empty() { [] } else { [object] })
  guard objects.length() <= ObjectSelectionCount else {
    @failure.reject("limit-exceeded", "Selection exceeds 256 objects")
  }
  let seen : Map[String, Bool] = Map([])
  for id in objects {
    guard !id.is_empty() && !seen.contains(id) else {
      @failure.reject(
        "invalid-object", "Selection contains duplicate or empty identities",
      )
    }
    guard !current.object(id).hidden else {
      @failure.reject("hidden-object", "This object is hidden")
    }
    seen[id] = true
  }
  guard (objects.is_empty() && object.is_empty()) || seen.contains(object) else {
    @failure.reject(
      "invalid-object", "Active object must belong to the selection",
    )
  }
  guard mode != "text" || objects.length() == 1 else {
    @failure.reject("invalid-object", "Text mode requires exactly one object")
  }
  if !object.is_empty() {
    let target = current.object(object)
    if mode == "text" {
      let reason = target.text_selection_reason()
      guard reason.is_empty() else {
        @failure.reject("protected-content", reason)
      }
      let boundaries = @layout.grapheme_boundaries(target.text())
      guard boundaries.contains(anchor) && boundaries.contains(focus) else {
        @failure.reject(
          "invalid-position", "Selection must use grapheme boundaries",
        )
      }
    }
  } else {
    guard mode == "object" else {
      @failure.reject("invalid-object", "Text mode requires an object")
    }
  }
  if self.slides.any(item => item.tree.part == slide) {
    if self.last_slide != slide {
      self.source_view = None
    }
    self.last_slide = slide
  }
  self.selection = {
    slide,
    object,
    objects: objects.copy(),
    mode,
    anchor,
    focus,
  }
  if self.view.map(view => view.slide != slide).unwrap_or(false) {
    self.view = None
  }
  let result = self.query()
  (self.source_checkpoint)()
  self.input_group = None
  result
}

///|
pub fn Session::image_bytes(
  self : Session,
  key : String,
  preview? : String,
) -> Bytes raise @failure.Failure {
  self.check()
  if preview is Some(part) {
    let slide = self.source_slide(part)
    guard slide.image_keys().contains(key) else {
      @failure.reject("invalid-image", "Unknown slide preview image")
    }
    if slide.shadow(key) is Some(shadow) {
      return shadow.png(self)
    }
    return self.image_content(key)
  }
  guard self.slides.any(slide => slide.image_keys().contains(key)) ||
    self.current().image_keys().contains(key) else {
    @failure.reject("invalid-image", "Unknown presentation image")
  }
  self.image_content(key)
}

///|
/// Prepare an embedded raster or return its source for the host decoder.
pub fn Session::prepare_image(
  self : Session,
  key : String,
  images : @layout.Images,
  preview? : String,
  batch? : Array[String],
  max_bytes? : Int32,
) -> (Bytes, @layout.ImageResource?) raise @failure.Failure {
  if preview is None && images.contains(key) && !images.get(key).rgba.is_empty() {
    let existing = images.get(key)
    if max_bytes is Some(limit) &&
      existing.rgba.length().to_int64() > limit.to_int64() {
      @failure.reject(
        "limit-exceeded",
        "Decoded image exceeds maxBytes budget",
        part=key,
      )
    }
    return (b"", Some(existing))
  }
  self.check()
  if self.find_shadow(key, preview) is Some(shadow) {
    let (sw, sh) = shadow_dimensions(shadow.image.unwrap(), shadow)
    if max_bytes is Some(limit) &&
      (limit < 0 || sw.to_int64() * sh.to_int64() * 4L > limit.to_int64()) {
      @failure.reject(
        "limit-exceeded",
        "Decoded image exceeds maxBytes budget",
        part=key,
      )
    }
    let (width, height, rgba) = shadow.raster(self)
    if max_bytes is Some(limit) &&
      (limit < 0 || rgba.length().to_int64() > limit.to_int64()) {
      @failure.reject(
        "limit-exceeded",
        "Decoded image exceeds maxBytes budget",
        part=key,
      )
    }
    let image = self.register_image(
      images,
      key,
      width,
      height,
      rgba,
      preview=preview is Some(_),
      batch?,
    )
    return (b"", Some(image))
  }
  let source = self.image_bytes(key, preview?)
  if max_bytes is Some(limit) {
    @image.check_decoded_byte_budget(source, limit, key)
  }
  let decoded = self.decode_native_image(key, source, () => {
    let count = match preview {
      Some(part) =>
        self.source_slide(part).image_keys(visible_only=true).length()
      None => batch.map(keys => keys.length()).unwrap_or(1)
    }
    let frame_pixels = if preview is Some(_) {
      512 * 512
    } else {
      @layout.ImageBytes / 4
    }
    (frame_pixels / count.max(1)).max(64 * 64)
  })
  guard decoded is Some((width, height, pixels)) else { return (source, None) }
  let image = self.register_image(
    images,
    key,
    width,
    height,
    apply_raster_effects(key, pixels),
    preview=preview is Some(_),
    batch?,
  )
  (source, Some(image))
}

///|
/// Decode an embedded presentation image to RGBA8 in pure MoonBit for headless
/// rendering, applying lenient EXIF orientation and fitting within core limits.
pub fn Session::decode_image_rgba(
  self : Session,
  key : String,
  max_bytes? : Int32,
) -> (Int32, Int32, Bytes) raise @failure.Failure {
  if max_bytes is Some(limit) && limit < 0 {
    @failure.reject("invalid-operation", "maxBytes must be non-negative")
  }
  self.check()
  if self.find_shadow(key, None) is Some(shadow) {
    let (sw, sh) = shadow_dimensions(shadow.image.unwrap(), shadow)
    if max_bytes is Some(limit) &&
      sw.to_int64() * sh.to_int64() * 4L > limit.to_int64() {
      @failure.reject(
        "limit-exceeded",
        "Decoded image exceeds maxBytes budget",
        part=key,
      )
    }
    let (width, height, rgba) = shadow.raster(self)
    if max_bytes is Some(limit) && rgba.length().to_int64() > limit.to_int64() {
      @failure.reject(
        "limit-exceeded",
        "Decoded image exceeds maxBytes budget",
        part=key,
      )
    }
    return (width, height, rgba)
  }
  let source = self.image_bytes(key)
  if max_bytes is Some(limit) {
    @image.check_decoded_byte_budget(source, limit, key)
  }
  guard @image.decode_raster(
      source,
      exif_orientation=true,
      max_dim=@layout.ImageDimension,
      max_pixels=@layout.ImageBytes / 4,
    )
    is Some((width, height, pixels)) else {
    @failure.reject(
      "unsupported-image",
      "Image cannot be decoded to RGBA",
      part=key,
    )
  }
  let rgba = apply_raster_effects(key, pixels)
  if max_bytes is Some(limit) && rgba.length().to_int64() > limit.to_int64() {
    @failure.reject(
      "limit-exceeded",
      "Decoded image exceeds maxBytes budget",
      part=key,
    )
  }
  (width, height, rgba)
}

///|
/// Validate and decode a cached `bmp:` glyph PNG from `probe` to RGBA8 under `FontBudget` and `max_bytes`.
pub fn decode_bitmap_glyph_rgba(
  probe : @layout.TextProbe,
  key : String,
  max_bytes? : Int32,
) -> (Int32, Int32, Bytes) raise @failure.Failure {
  @image.decode_bitmap_glyph_rgba(probe, key, max_bytes?)
}

///|
pub fn Session::close(self : Session) -> Unit {
  self.closed = true
  self.relationship_snapshot = None
  self.slide_stats.clear()
  self.paint_cache = None
  self.theme_query = None
  self.slides.clear()
  self.input_group = None
  self.history.clear()
  self.redo.clear()
  self.cache.trees.clear()
  self.cache.table_styles = None
  self.cache.table_style_link = None
  self.cache.tiff_sizes.clear()
  self.parts.clear()
  self.media.clear()
  self.external_media.clear()
  self.removed.clear()
  self.candidate = None
  self.source_view = None
  self.showing = None
  self.show_drawing = None
  self.view = None
  self.history_bytes = 0
  self.opc.close()
}
