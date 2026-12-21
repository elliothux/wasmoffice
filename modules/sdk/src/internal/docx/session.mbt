///|
/// Shared internal DOCX session core used by both `wasmoffice/sdk/docx` and `wasmoffice/sdk/host`.
struct DocxCore {
  mut session : @model.Session?
  probe : @layout.TextProbe
  owns_probe : Bool
  mut closed : Bool
}

///|
pub fn DocxCore::create(
  budget? : @proto.ArchiveBudget,
  native_budget? : @archive.Budget,
  probe? : @layout.TextProbe,
) -> DocxCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => @common.archive_budget_from_protocol(value)
    (None, None) => @common.default_archive_budget()
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  {
    session: Some(@model.Session::create(effective)),
    probe: resolved_probe,
    owns_probe,
    closed: false,
  }
}

///|
pub fn DocxCore::open(
  bytes : Bytes,
  budget? : @proto.ArchiveBudget,
  native_budget? : @archive.Budget,
  password? : String,
  probe? : @layout.TextProbe,
) -> DocxCore raise @failure.Failure {
  let effective = match (native_budget, budget) {
    (Some(value), _) => value
    (None, Some(value)) => @common.archive_budget_from_protocol(value)
    (None, None) => @common.default_archive_budget()
  }
  let opened = match password {
    Some(secret) => @model.Session::open(bytes, effective, password=secret)
    None => @model.Session::open(bytes, effective)
  }
  let (resolved_probe, owns_probe) = match probe {
    Some(existing) => (existing, false)
    None => (@layout.TextProbe::new(), true)
  }
  { session: Some(opened), probe: resolved_probe, owns_probe, closed: false, }
}

///|
pub fn DocxCore::from_model(
  session : @model.Session,
  probe : @layout.TextProbe,
) -> DocxCore {
  { session: Some(session), probe, owns_probe: false, closed: false, }
}

///|
pub fn DocxCore::model(
  self : DocxCore,
) -> @model.Session raise @failure.Failure {
  @common.ensure_open(self.closed)
  guard self.session is Some(session) else {
    @failure.reject("closed-session", "Session is closed")
  }
  session
}

///|
pub fn DocxCore::add_font(
  self : DocxCore,
  bytes : Bytes,
  identity : String,
) -> Int32 raise @failure.Failure {
  @common.ensure_open(self.closed)
  self.probe.add_font(bytes, identity)
}

///|
pub fn DocxCore::revision(self : DocxCore) -> Int32 raise @failure.Failure {
  self.model().current_revision()
}

///|
pub fn DocxCore::query(self : DocxCore) -> Json raise @failure.Failure {
  self.model().query()
}

///|
pub fn DocxCore::extract_text(self : DocxCore) -> String raise @failure.Failure {
  let query = self.model().query()
  guard query is { "texts": Array(items), .. } else {
    @failure.reject("invalid-operation", "Document text query is unavailable")
  }
  let paragraphs : Array[String] = []
  let mut current_paragraph = -1
  let current = StringBuilder()
  for item in items {
    guard item is { "paragraph": Number(p, ..), "text": String(text), .. } else {
      continue
    }
    let paragraph = p.to_int()
    if current_paragraph >= 0 && paragraph != current_paragraph {
      paragraphs.push(current.to_string())
      current.reset()
    }
    current_paragraph = paragraph
    current.write_string(text)
  }
  if current_paragraph >= 0 {
    paragraphs.push(current.to_string())
  }
  paragraphs.join("\n")
}

///|
pub fn DocxCore::replace_range_at_start(
  self : DocxCore,
  text : String,
) -> Int32 raise @failure.Failure {
  let session = self.model()
  let revision = session.current_revision()
  let flow = session.flow()
  guard flow.paragraphs is [first, ..] else {
    @failure.reject("invalid-operation", "The document has no body paragraph")
  }
  let position : @model.Position = {
    paragraph: first.id,
    offset: 0,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
  let selection : @model.Selection = { anchor: position, focus: position, }
  ignore(session.replace_range(revision, selection, text))
  session.current_revision()
}

///|
pub fn DocxCore::replace_all_text(
  self : DocxCore,
  query : String,
  replacement : String,
  match_case~ : Bool = true,
  whole_word~ : Bool = false,
  revision? : Int32,
) -> (Int32, Json) raise @failure.Failure {
  guard !query.is_empty() else {
    @failure.reject("invalid-operation", "Search text must not be empty")
  }
  let session = self.model()
  let rev = match revision {
    Some(value) => value
    None => session.current_revision()
  }
  session.replace_all_counted(
    rev,
    query,
    @model.FindOptions::new(matchCase=match_case, wholeWord=whole_word),
    replacement,
  )
}

///|
pub fn DocxCore::fill_template(
  self : DocxCore,
  entries : Array[(String, String)],
  revision? : Int32,
) -> (Int32, Json) raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(value) => value
    None => session.current_revision()
  }
  session.fill_template(rev, entries)
}

///|
fn collect_docx_image_keys(
  session : @model.Session,
  flow : @layout.Flow,
) -> Array[String] raise @failure.Failure {
  let keys : Array[String] = []
  fn push_key(key : String) {
    if !keys.contains(key) {
      keys.push(key)
    }
  }
  fn retain(paragraph : @layout.Paragraph) {
    for span in paragraph.spans {
      if span.drawing is Some({ content: @layout.Metafile(file), .. }) {
        for key in file.image_keys() {
          push_key(key)
        }
      }
      if span.drawing is Some({ content: @layout.Picture(key, _), .. }) {
        push_key(key)
      }
    }
  }
  for paragraph in flow.paragraphs {
    retain(paragraph)
  }
  for
    story in flow.headers.values().to_array() + flow.footers.values().to_array() {
    for paragraph in story.all_paragraphs() {
      retain(paragraph)
    }
  }
  for table in flow.tables {
    for paragraph in table.paragraphs() {
      retain(paragraph)
    }
  }
  for section in flow.sectionBreaks {
    for
      story in section.headers.values().to_array() +
      section.footers.values().to_array() {
      for paragraph in story.all_paragraphs() {
        retain(paragraph)
      }
    }
  }
  for note in flow.notes {
    for paragraph in note.content {
      retain(paragraph)
    }
  }
  for key in session.watermark_images() {
    push_key(key)
  }
  keys
}

///|
pub fn DocxCore::export_pdf(
  self : DocxCore,
  profile~ : Map[String, String] = Map([]),
  output_bytes~ : Int32 = @common.DefaultExportPdfBytes,
  images? : @layout.Images,
) -> Bytes raise @failure.Failure {
  let session = self.model()
  session.check_idle()
  let active_images = match images {
    Some(existing) => existing
    None => @layout.Images::new()
  }
  let flow = session.flow(retain_text=true)
  let keys = collect_docx_image_keys(session, flow)
  active_images.retain(keys)
  for key in keys {
    let missing = try {
      ignore(active_images.get(key))
      false
    } catch {
      @failure.Failure(code="missing-image", ..) => true
      error => raise error
    }
    if missing {
      let source = session.image_bytes(key) catch { _ => b"" }
      if !source.is_empty() && active_images.add_source(key, source) is Some(_) {
        continue
      }
      ignore(session.prepare_image(key, active_images))
    }
  }
  let raw_layout = @layout.paginate(
    self.probe,
    flow,
    profile,
    active_images,
    source_versions=true,
    share_geometry=true,
  )
  let layout = session.review_bars(raw_layout)
  let positioned = session.pdf_positioned(layout, self.probe)
  for page in positioned.pages {
    for primitive in page.primitives {
      if primitive is Image(image, _) &&
        active_images.get(image.key).rgba.is_empty() {
        @failure.reject(
          "missing-image",
          "PDF export requires image pixels",
          part=image.key,
        )
      }
    }
  }
  @pdf.write(
    positioned,
    self.probe,
    active_images,
    output_bytes,
    image_smoothing=false,
  )
}

///|
pub fn DocxCore::undo(
  self : DocxCore,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(value) => value
    None => session.current_revision()
  }
  session.undo_edit(rev)
}

///|
pub fn DocxCore::redo(
  self : DocxCore,
  revision? : Int32,
) -> Json raise @failure.Failure {
  let session = self.model()
  let rev = match revision {
    Some(value) => value
    None => session.current_revision()
  }
  session.redo_edit(rev)
}

///|
pub fn DocxCore::save(self : DocxCore) -> Bytes raise @failure.Failure {
  self.model().save()
}

///|
pub fn DocxCore::close(self : DocxCore) -> Unit {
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
