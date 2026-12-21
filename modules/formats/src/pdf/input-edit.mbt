///|
priv struct PdfTransaction {
  session : PdfSession
  objects : Map[Int32, @syntax.PdfObject]
  mut next : Int32
  mut trailer : @syntax.PdfObject
}

///|
fn PdfSession::transaction(
  self : PdfSession,
  revision : Int32,
  range_rotation~ : Bool = false,
) -> PdfTransaction raise @failure.Failure {
  self.check(revision)
  if range_rotation && self.ranged is Some(source) {
    source.check_rotation(self)
  } else {
    self.check_source_write()
  }
  {
    session: self,
    objects: Map([]),
    next: self.nextObject,
    trailer: self.document.trailer_dict().deep_copy(),
  }
}

///|
fn PdfTransaction::object(
  self : PdfTransaction,
  number : Int32,
) -> @syntax.PdfObject {
  self.objects
  .get(number)
  .unwrap_or(self.session.edit_original(number))
  .deep_copy()
}

///|
fn PdfTransaction::add(
  self : PdfTransaction,
  value : @syntax.PdfObject,
) -> @syntax.PdfObject raise @failure.Failure {
  guard self.next <= self.session.budget.objectNumber &&
    self.session.generations.length() + self.next - self.session.nextObject <
    self.session.budget.objects else {
    @failure.reject("limit-exceeded", "New PDF object exceeds budget")
  }
  let id = self.next
  self.next += 1
  self.objects[id] = value
  @syntax.PdfIndirect(id)
}

///|
fn object_size(
  value : @syntax.PdfObject,
  depth : Int32,
  limit : Int64,
) -> Int64 raise @failure.Failure {
  guard depth < 64 else {
    @failure.reject("limit-exceeded", "PDF object depth exceeds budget")
  }
  let size : Int64 = match value {
    PdfReal(_) | PdfExactReal(_) => {
      let bytes = @pdflite.pdf_write_object(value) catch {
        _ => @failure.reject("invalid-pdf", "PDF real is not serializable")
      }
      @pdfcore.sdk_check(bytes.length()) catch {
        _ =>
          @failure.reject(
            "limit-exceeded", "PDF real serialization exceeds work budget",
          )
      }
      bytes.length().to_int64()
    }
    PdfString(bytes) => bytes.length().to_int64() * 4 + 2
    PdfNameObject(name) => name.bytes().length().to_int64() * 3 + 1
    PdfArray(items) => {
      let mut total : Int64 = 2
      for item in items {
        total += object_size(item, depth + 1, limit - total) + 1
      }
      total
    }
    PdfDictionary(entries) => {
      let mut total : Int64 = 4
      for (key, item) in entries {
        total += key.bytes().length().to_int64() * 3 + 2
        total += object_size(item, depth + 1, limit - total) + 1
      }
      total
    }
    PdfStreamObject(stream) => {
      let length = match stream.data {
        StreamGot(bytes) => bytes.length()
        StreamToGet(value) => value.length
      }
      object_size(stream.dictionary, depth + 1, limit) + length.to_int64() + 64
    }
    _ => 64
  }
  guard size <= limit else {
    @failure.reject("limit-exceeded", "PDF object or output exceeds budget")
  }
  size
}

///|
fn document_view(source : @pdflite.PdfDocument) -> @pdflite.PdfDocument {
  let view = @pdflite.pdf_document_empty()
  let (major, minor) = source.version()
  view.set_version(major, minor)
  view.set_root(source.root())
  view.set_trailer_dict(source.trailer_dict())
  for (number, generation, object) in source.parsed_object_entries() {
    view.add_object_given_number(number, object, generation~)
  }
  view
}

///|
fn PdfSession::edit_view(self : PdfSession) -> @pdflite.PdfDocument {
  self.editView.unwrap_or_else(() => {
    let view = document_view(self.document)
    if self.ranged is Some(source) {
      for number, value in source.reader.page_index_objects {
        view.add_object_given_number(number, value)
      }
    }
    view.sdk_clear_events()
    self.editView = Some(view)
    view
  })
}

///|
fn apply_object_patch(
  document : @pdflite.PdfDocument,
  changes : Array[ObjectChange],
  trailer : @syntax.PdfObject,
  forward : Bool,
) -> Unit {
  for change in changes {
    let value = if forward { Some(change.after) } else { change.before }
    if value is Some(value) {
      document.add_object_given_number(
        change.number,
        value,
        generation=change.generation,
      )
    } else {
      document.remove_object(change.number)
    }
  }
  document.set_trailer_dict(trailer)
  document.sdk_clear_events()
}

///|
fn PdfSession::candidate_pages(
  self : PdfSession,
  view : @pdflite.PdfDocument,
  changes : Array[ObjectChange],
  overlay_only : Bool,
) -> (Array[SourcePage], PageTreeDependencies) raise {
  if overlay_only &&
    self.page_dependencies.nodes > 0 &&
    changes.all(change => {
      !self.page_dependencies.objects.contains(change.number)
    }) {
    @pdfcore.sdk_check(self.page_dependencies.nodes)
    return (self.pages, self.page_dependencies)
  }
  let dependencies = PageTreeDependencies::new()
  let pages = read_pages(view, self.generations, self.budget, dependencies~)
  (pages, dependencies)
}

///|
fn PdfTransaction::commit(
  self : PdfTransaction,
  page : String,
  overlay_only~ : Bool = false,
) -> Json raise @failure.Failure {
  let session = self.session
  if self.objects.is_empty() {
    return session.query()
  }
  pdf_bound(session.budget, () => {
    let changes : Array[ObjectChange] = []
    let mut size : Int64 = 0
    for number, value in self.objects {
      let before = if session.generations.contains(number) {
        Some(session.edit_original(number))
      } else {
        None
      }
      if before is Some(original) && original == value {
        continue
      }
      size += object_size(value, 0, 8388608 - size)
      if before is Some(original) {
        size += object_size(original, 0, 8388608 - size)
      }
      changes.push({
        number,
        generation: session.generations.get(number).unwrap_or(0),
        before,
        after: value,
      })
    }
    if changes.is_empty() {
      return session.query()
    }
    let beforeTrailer = session.document.trailer_dict().deep_copy()
    let view = session.edit_view()
    apply_object_patch(view, changes, self.trailer, true)
    errdefer apply_object_patch(view, changes, beforeTrailer, false)
    let exists = number => {
      session.generations.contains(number) || self.objects.contains(number)
    }
    for change in changes {
      validate_value(exists, change.after, 0)
    }
    validate_value(exists, self.trailer, 0)
    let (pages, page_dependencies) = session.candidate_pages(
      view, changes, overlay_only,
    )
    guard pages.any(item => item.id == page) else {
      @failure.reject("invalid-page", "PDF transaction removed the active page")
    }
    let candidate : PdfSession = {
      ..session,
      document: view,
      pages,
      revision: session.revision + 1,
      current: page,
      stateId: session.nextState,
      display: None,
      overlayIndex: session.candidate_overlay_index(pages, changes),
    }
    let result = candidate.query()
    guard result is Object(fields) else {
      @failure.reject("invalid-pdf", "Invalid PDF candidate state")
    }
    // Only the checked candidate containers become visible at this point.
    session.apply_edit(changes, self.trailer, true)
    for change in changes {
      session.generations[change.number] = change.generation
    }
    for entry in session.redo {
      session.historyBytes -= entry.bytes
    }
    session.redo.clear()
    while session.undo.length() >= 100 ||
          session.historyBytes + size.to_int() > 8388608 {
      session.historyBytes -= session.undo.remove(0).bytes
    }
    session.undo.push({
      beforeTrailer,
      afterTrailer: self.trailer,
      changes,
      bytes: size.to_int(),
      beforePage: session.current,
      afterPage: page,
      beforeSelection: session.selection,
      beforeState: session.stateId,
      afterState: session.nextState,
      overlay_only,
    })
    session.historyBytes += size.to_int()
    session.stateId = session.nextState
    session.nextState += 1
    session.nextObject = self.next
    session.pages = pages
    session.page_dependencies = page_dependencies
    session.overlayIndex = candidate.overlayIndex
    session.current = page
    session.selection = (0, 0)
    session.revision += 1
    session.invalidate_after_edit(changes, overlay_only)
    fields["canUndo"] = Json(true)
    fields["canRedo"] = Json(false)
    fields["historyBytes"] = Json(session.historyBytes)
    result
  })
}

///|
pub fn PdfSession::invalidate(self : PdfSession) -> Unit {
  self.clear_base_display()
  self.invalidate_views()
}

///|
fn PdfSession::invalidate_views(self : PdfSession) -> Unit {
  self.textRange = None
  for _, display in self.views {
    display.probe.close()
  }
  self.views.clear()
  self.searchCache.clear()
  self.encodedDisplay = None
  self.display = None
}

///|
pub fn PdfSession::undo_edit(
  self : PdfSession,
  revision : Int32,
  redo : Bool,
) -> Json raise @failure.Failure {
  self.check(revision)
  let source = if redo { self.redo } else { self.undo }
  let target = if redo { self.undo } else { self.redo }
  if source.is_empty() {
    return self.query()
  }
  if self.ranged is None {
    self.check_source_write()
  }
  let entry = source[source.length() - 1]
  let view = self.edit_view()
  let trailer = if redo { entry.afterTrailer } else { entry.beforeTrailer }
  let previous = self.document.trailer_dict()
  apply_object_patch(view, entry.changes, trailer, redo)
  errdefer apply_object_patch(view, entry.changes, previous, !redo)
  let (pages, page_dependencies, overlayIndex, result) = pdf_bound(
    self.budget,
    () => {
      let (pages, page_dependencies) = self.candidate_pages(
        view,
        entry.changes,
        entry.overlay_only,
      )
      let candidate : PdfSession = {
        ..self,
        document: view,
        pages,
        revision: self.revision + 1,
        current: if redo {
          entry.afterPage
        } else {
          entry.beforePage
        },
        stateId: if redo {
          entry.afterState
        } else {
          entry.beforeState
        },
        display: None,
        overlayIndex: self.candidate_overlay_index(pages, entry.changes),
      }
      (pages, page_dependencies, candidate.overlayIndex, candidate.query())
    },
  )
  guard result is Object(fields) else {
    @failure.reject("invalid-pdf", "Invalid PDF history state")
  }
  self.apply_edit(entry.changes, trailer, redo)
  for change in entry.changes {
    if redo {
      self.generations[change.number] = change.generation
    } else if change.before is None {
      self.generations.remove(change.number)
    }
  }
  ignore(source.pop())
  target.push(entry)
  self.pages = pages
  self.page_dependencies = page_dependencies
  self.overlayIndex = overlayIndex
  self.current = if redo { entry.afterPage } else { entry.beforePage }
  self.selection = if redo { (0, 0) } else { entry.beforeSelection }
  self.stateId = if redo { entry.afterState } else { entry.beforeState }
  self.revision += 1
  self.invalidate_after_edit(entry.changes, entry.overlay_only)
  fields["canUndo"] = Json(!self.undo.is_empty())
  fields["canRedo"] = Json(!self.redo.is_empty())
  result
}

///|
pub fn PdfSession::save(
  self : PdfSession,
  revision : Int32,
  max_bytes? : Int32,
) -> Bytes raise @failure.Failure {
  self.check(revision)
  let limit = match max_bytes {
    Some(value) if value <= 0 =>
      @failure.reject("limit-exceeded", "PDF output limit must be positive")
    Some(value) if value < self.budget.outputBytes => value
    _ => self.budget.outputBytes
  }
  if self.ranged is Some(_) {
    let save = self.begin_range_save(revision)
    let total = save.source.size.to_int64() + save.suffix.length().to_int64()
    guard total <= limit.to_int64() && total <= PdfFileBytes.to_int64() else {
      @failure.reject("limit-exceeded", "Use streaming to save this PDF")
    }
    let original = save.source.original_bytes()
    return if save.suffix.is_empty() {
      original
    } else {
      original + save.suffix
    }
  }
  if self.stateId == 0 {
    guard self.original.length() <= limit else {
      @failure.reject("limit-exceeded", "PDF output exceeds budget")
    }
    return self.original
  }
  self.check_source_write()
  let effective_budget = { ..self.budget, outputBytes: limit, }
  pdf_bound(effective_budget, () => {
    write_source_pdf(
      self.source_write_view(),
      effective_budget,
      self.nextObject,
    )
  })
}

///|
fn PdfSession::source_write_view(
  self : PdfSession,
) -> @pdflite.PdfDocument raise {
  let document = document_view(self.document)
  document.set_version(1, 7)
  let mut trailer = document.trailer_dict().deep_copy()
  for
    key in [
      "Prev", "XRefStm", "W", "Index", "Type", "Length", "Filter", "DecodeParms",
    ] {
    trailer = trailer.remove_dict_entry(pdf_name(key))
  }
  document.set_trailer_dict(trailer)
  for (id, generation, value) in document.parsed_object_entries() {
    if raw(value, "Linearized") != @syntax.PdfNull {
      document.add_object_given_number(
        id,
        value.deep_copy().remove_dict_entry(pdf_name("Linearized")),
        generation~,
      )
    }
  }
  document
}

///|
fn check_source_output_size(
  document : @pdflite.PdfDocument,
  budget : PdfBudget,
  next_object : Int32,
) -> Unit raise @failure.Failure {
  let limit = budget.outputBytes.to_int64()
  let mut estimate : Int64 = 1024 + (next_object.to_int64() + 1) * 20
  estimate += object_size(document.trailer_dict(), 0, limit - estimate) + 64
  for (_, _, value) in document.parsed_object_entries() {
    estimate += object_size(value, 0, limit - estimate) + 128
  }
  guard estimate <= limit else {
    @failure.reject("limit-exceeded", "PDF output exceeds budget")
  }
}

///|
fn write_source_pdf(
  document : @pdflite.PdfDocument,
  budget : PdfBudget,
  next_object : Int32,
) -> Bytes raise {
  check_source_output_size(document, budget, next_object)
  let bytes = @pdflite.pdf_write_document(document)
  guard bytes.length() <= budget.outputBytes else {
    @failure.reject("limit-exceeded", "PDF output exceeds budget")
  }
  bytes
}
