///|
priv struct PdfBaseDisplay {
  context : ContentContext
  state : GraphicsState
  supplied_fonts : String
  dependencies : Set[Int32]
  headroom : (Int32, Int32)
}

///|
fn PdfBaseDisplay::matches(
  self : PdfBaseDisplay,
  page : SourcePage,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> Bool raise @failure.Failure {
  self.context.page.id == page.id &&
  self.context.profile == profile &&
  self.supplied_fonts == Json(supplied.font_info()).stringify()
}

///|
fn ContentContext::fork_base(
  self : ContentContext,
  page : SourcePage,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
) -> ContentContext {
  {
    ..self,
    page,
    supplied,
    profile: profile.copy(),
    probe: self.probe.fork_render_resources(),
    images: self.images.copy(),
    sources: self.sources.copy(),
    commands: self.commands.copy(),
    diagnostics: self.diagnostics.copy(),
    spans: self.spans.copy(),
    chunks: self.chunks.copy(),
    fonts: self.fonts.copy(),
    nativeOutlines: self.nativeOutlines.copy(),
    strokeGlyphs: self.strokeGlyphs.copy(),
    nativeOutlineBytes: Ref(self.nativeOutlineBytes.val),
    preparedStrokePoints: Ref(self.preparedStrokePoints.val),
    colors: self.colors.copy(),
    optional: self.optional.map(states => states.copy()),
    imageKeys: self.imageKeys.copy(),
    jpeg: self.jpeg.copy(),
    flateImages: self.flateImages.copy(),
    deferredImages: self.deferredImages.copy(),
    forms: self.forms.copy(),
    marked: [],
  }
}

///|
fn page_display_dependencies(
  document : @pdflite.PdfDocument,
  page : SourcePage,
) -> Set[Int32]? {
  let dependencies : Set[Int32] = Set([page.number, document.root()])
  let catalog = document.lookup_object_or_null(document.root())
  let object = document.lookup_object_or_null(page.number)
  let pending : Array[@syntax.PdfObject] = [
    raw(object, "Contents"),
    raw(object, "Group"),
    raw(catalog, "OCProperties"),
    page.resources,
  ]
  for parent = raw(object, "Parent"); parent is PdfIndirect(id); {
    if dependencies.contains(id) || dependencies.length() >= 64 {
      return None
    }
    dependencies.insert(id)
    let ancestor = document.lookup_object_or_null(id)
    pending.push(raw(ancestor, "Resources"))
    continue raw(ancestor, "Parent")
  }
  pending.push(raw(object, "Resources"))
  // Decline to cache unusually large resource graphs. Validation remains unchanged.
  for _ in 0..<16384 {
    guard pending.pop() is Some(value) else { return Some(dependencies) }
    match value {
      PdfIndirect(number) =>
        if !dependencies.contains(number) {
          dependencies.insert(number)
          pending.push(document.lookup_object_or_null(number))
        }
      PdfArray(items) => pending.append(items)
      PdfDictionary(entries) =>
        for (_, value) in entries {
          pending.push(value)
        }
      PdfStreamObject(stream) => pending.push(stream.dictionary)
      _ => ()
    }
    if pending.length() > 16384 {
      return None
    }
  }
  None
}

///|
fn PdfSession::clear_base_display(self : PdfSession) -> Unit {
  if self.baseDisplay is Some(base) {
    base.context.probe.close()
    self.baseDisplay = None
  }
}

///|
fn PdfSession::invalidate_after_edit(
  self : PdfSession,
  changes : Array[ObjectChange],
  overlay_only : Bool,
) -> Unit {
  if !overlay_only ||
    (
      self.baseDisplay is Some(base) &&
      changes.any(change => base.dependencies.contains(change.number))
    ) {
    self.clear_base_display()
  }
  self.ocrLayers.clear()
  self.pendingSign = None
  self.invalidate_views()
}
