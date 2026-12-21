///|
/// Shared internal PPTX session core used by both `wasmoffice/sdk/pptx` and `wasmoffice/sdk/host`.
struct PptxCore {
  mut session : @model.Session?
  probe : @layout.TextProbe
  owns_probe : Bool
  mut closed : Bool
}

///|
pub fn PptxCore::create(
  budget? : @proto.ArchiveBudget,
  native_budget? : @archive.Budget,
  date_time? : String,
  probe? : @layout.TextProbe,
) -> PptxCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => @common.archive_budget_from_protocol(value)
    (None, None) => @common.default_pptx_archive_budget()
  }
  let session = match date_time {
    Some(value) => @model.Session::create(effective, date_time=value)
    None => @model.Session::create(effective)
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  { session: Some(session), probe: resolved_probe, owns_probe, closed: false, }
}

///|
pub fn PptxCore::open(
  bytes : Bytes,
  budget? : @proto.ArchiveBudget,
  native_budget? : @archive.Budget,
  date_time? : String,
  probe? : @layout.TextProbe,
) -> PptxCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => @common.archive_budget_from_protocol(value)
    (None, None) => @common.default_pptx_archive_budget()
  }
  let session = match date_time {
    Some(value) => @model.Session::open(bytes, effective, date_time=value)
    None => @model.Session::open(bytes, effective)
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  { session: Some(session), probe: resolved_probe, owns_probe, closed: false, }
}

///|
pub fn PptxCore::from_model(
  session : @model.Session,
  probe : @layout.TextProbe,
) -> PptxCore {
  { session: Some(session), probe, owns_probe: false, closed: false, }
}

///|
pub fn PptxCore::model(
  self : PptxCore,
) -> @model.Session raise @failure.Failure {
  @common.ensure_open(self.closed)
  guard self.session is Some(session) else {
    @failure.reject("closed-session", "Session is closed")
  }
  session
}

///|
pub fn PptxCore::add_font(
  self : PptxCore,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  @common.ensure_open(self.closed)
  self.probe.add_font(bytes, identity)
}

///|
pub fn PptxCore::revision(self : PptxCore) -> Int32 raise @failure.Failure {
  self.model().current_revision()
}

///|
pub fn PptxCore::query(self : PptxCore) -> Json raise @failure.Failure {
  self.model().query()
}

///|
pub fn PptxCore::slides(self : PptxCore) -> Json raise @failure.Failure {
  let query = self.model().query()
  guard query
    is {
      "slide": String(active_slide),
      "slides": Array(slides),
      "objects": Array(objects),
      ..
    } else {
    @failure.reject("invalid-operation", "Presentation query is unavailable")
  }
  let active_objects : Array[Json] = []
  for obj in objects {
    if obj is { "id": id, "kind": kind, "name": name, "text": text, .. } {
      active_objects.push({ "id": id, "kind": kind, "name": name, "text": text })
    }
  }
  let out : Array[Json] = []
  for idx in 0..<slides.length() {
    if slides[idx] is { "id": String(id), "hidden": hidden, "title": title, .. } {
      let objs : Array[Json] = if id == active_slide {
        active_objects
      } else {
        []
      }
      out.push({
        "id": id,
        "index": idx,
        "hidden": hidden,
        "title": title,
        "objects": Json(objs),
      })
    }
  }
  Json(out)
}

///|
pub fn PptxCore::add_slide(self : PptxCore) -> Json raise @failure.Failure {
  let session = self.model()
  let query = session.query()
  guard query is { "slide": String(slide), .. } else {
    @failure.reject("invalid-operation", "Presentation has no active slide")
  }
  session.edit_slides(
    session.current_revision(),
    slide,
    @model.AddSlide,
    probe=self.probe,
    profile=Map([]),
  )
}

///|
pub fn PptxCore::replace_all_text(
  self : PptxCore,
  text : String,
  replacement : String,
  slide? : String,
  match_case~ : Bool = true,
  whole_word~ : Bool = false,
  profile~ : Map[String, String] = Map([]),
  revision? : Int32,
) -> (Int32, Json) raise @failure.Failure {
  guard !text.is_empty() else {
    @failure.reject("invalid-operation", "Search text must not be empty")
  }
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  let target_slide = match slide {
    Some(id) => id
    None => {
      let query = session.query()
      guard query is { "slide": String(active), .. } else {
        @failure.reject("invalid-operation", "Presentation has no active slide")
      }
      active
    }
  }
  let opts = @model.FindOptions::new(
    matchCase=match_case,
    wholeWord=whole_word,
    all=slide is None,
  )
  let found = session.find(rev, target_slide, text, opts)
  let replacements = match found {
    { "matches": Array(matches), .. } => matches.length()
    _ => 0
  }
  let state = session.replace_matches(
    rev,
    target_slide,
    text,
    opts,
    replacement,
    None,
    self.probe,
    profile,
  )
  (replacements, state)
}

///|
pub fn PptxCore::replace_image(
  self : PptxCore,
  slide : String,
  object : String,
  bytes : Bytes,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.replace_object_image(rev, slide, object, bytes)
}

///|
pub fn PptxCore::prepare_pdf_image(
  self : PptxCore,
  key : (String, Bool),
  images : @layout.Images,
  output_bytes : Int32,
) -> @pdf.PdfEncodedImage raise @failure.Failure {
  let session = self.model()
  let source = match session.decode_image_for_export(key.0) {
    Some(image) => image
    None => images.get(key.0)
  }
  if source.rgba.is_empty() {
    @failure.reject(
      "missing-image",
      "PDF export requires image pixels",
      part=key.0,
    )
  }
  @pdf.encode_image_for_pdf(source, output_bytes, white_transparent_rgb=key.1)
}

///|
pub fn PptxCore::export_pdf(
  self : PptxCore,
  all~ : Bool = true,
  hidden~ : Bool = false,
  profile~ : Map[String, String] = Map([]),
  output_bytes~ : Int32 = @common.DefaultExportPdfBytes,
  revision? : Int32,
  paper? : @model.PrintPaper,
  images? : @layout.Images,
) -> Bytes raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  let active_images = match images {
    Some(existing) => existing
    None => @layout.Images::new()
  }
  let document = session.print_layout(
    rev,
    all,
    hidden,
    self.probe,
    profile,
    paper?,
  )
  let image_keys = @pdf.collect_document_images(
    document,
    white_transparent_rgb=true,
  )
  let encoded : Map[(String, Bool), @pdf.PdfEncodedImage] = Map([])
  let mut encoded_bytes = 0
  for key in image_keys {
    let item = self.prepare_pdf_image(key, active_images, output_bytes)
    guard encoded_bytes + item.encoded_bytes <= output_bytes else {
      @failure.reject("limit-exceeded", "PDF images exceed output budget")
    }
    encoded[key] = item
    encoded_bytes += item.encoded_bytes
  }
  @pdf.write(
    document,
    self.probe,
    active_images,
    output_bytes,
    white_transparent_rgb=true,
    encoded_images=encoded,
  )
}

///|
pub fn PptxCore::undo(
  self : PptxCore,
  redo~ : Bool = false,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.undo(rev, redo~)
}

///|
pub fn PptxCore::redo(
  self : PptxCore,
  revision? : Int32,
) -> Json raise @failure.Failure {
  self.undo(redo=true, revision?)
}

///|
pub fn PptxCore::save(
  self : PptxCore,
  revision? : Int32,
) -> Bytes raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(v) => v
    None => session.current_revision()
  }
  session.save(rev)
}

///|
pub fn PptxCore::close(self : PptxCore) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.owns_probe {
    self.probe.close()
  }
  if self.session is Some(session) {
    session.close()
  }
  self.session = None
}
