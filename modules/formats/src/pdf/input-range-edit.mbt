///|
priv struct PdfRangeValidation {
  numbers : Array[Int32]
  mut object_index : Int32
  mut page_index : Int32
  mut content : PdfRangeContentCheck?
}

///|
fn PdfSession::edit_original(
  self : PdfSession,
  number : Int32,
) -> @syntax.PdfObject {
  if self.ranged is Some(source) {
    return source.rotations
      .get(number)
      .unwrap_or(
        source.reader.page_index_objects.get(number).unwrap_or(@syntax.PdfNull),
      )
  }
  self.document.lookup_object_or_null(number)
}

///|
fn PdfSession::apply_edit(
  self : PdfSession,
  changes : Array[ObjectChange],
  trailer : @syntax.PdfObject,
  forward : Bool,
) -> Unit {
  if self.ranged is Some(source) {
    for change in changes {
      let value = if forward { Some(change.after) } else { change.before }
      match value {
        Some(value) if source.reader.page_index_objects.get(change.number) !=
          Some(value) => source.rotations[change.number] = value
        _ => source.rotations.remove(change.number)
      }
    }
  } else {
    apply_object_patch(self.document, changes, trailer, forward)
  }
}

///|
fn check_range_reference_tokens(
  tokens : Array[@syntax.PdfLexeme],
) -> Unit raise @pdfcore.PdfError {
  for index, token in tokens {
    if token is LexR {
      guard index >= 2 &&
        tokens[index - 1] is LexInt(0) &&
        tokens[index - 2] is LexInt(number) &&
        number > 0 else {
        raise @pdfcore.PdfError::SoftError(
          "Invalid or nonzero-generation PDF reference",
        )
      }
    }
  }
}

///|
fn check_range_signature(value : @syntax.PdfObject) -> Unit raise {
  @pdfcore.sdk_check(1)
  match value {
    PdfDictionary(entries) => {
      guard !is_name(raw(value, "Type"), "Sig") &&
        !is_name(raw(value, "FT"), "Sig") &&
        raw(value, "ByteRange") == @syntax.PdfNull &&
        raw(value, "DocMDP") == @syntax.PdfNull &&
        raw(value, "Perms") == @syntax.PdfNull else {
        @failure.reject(
          "protected-content", "Signed or certified PDF cannot be rotated",
        )
      }
      let keys : Set[Bytes] = Set([])
      for (name, child) in entries {
        let key = name.bytes()
        guard !keys.contains(key) else {
          @failure.reject(
            "invalid-pdf", "Duplicate keys in PDF source dictionary",
          )
        }
        keys.insert(key)
        check_range_signature(child)
      }
    }
    PdfArray(items) =>
      for item in items {
        check_range_signature(item)
      }
    PdfStreamObject(stream) => check_range_signature(stream.dictionary)
    PdfNameObject(name) if name == pdf_name("Sig") ||
      name == pdf_name("DocMDP") ||
      name == pdf_name("FieldMDP") =>
      @failure.reject(
        "protected-content", "Signed or certified PDF cannot be rotated",
      )
    _ => ()
  }
}

///|
fn PdfRangeDocument::check_rotation(
  self : PdfRangeDocument,
  session : PdfSession,
) -> Unit raise @failure.Failure {
  if self.validated {
    return
  }
  guard self.protection.is_empty() else {
    @failure.reject("protected-content", self.protection)
  }
  let reader = self.reader
  let validation = self.validation.unwrap_or_else(() => {
    let numbers = []
    for number, entry in reader.entries {
      if entry.in_use {
        numbers.push(number)
      }
    }
    numbers.sort_by_key(number => {
      let entry = reader.entries[number]
      match entry.object_stream {
        Some(reference) =>
          reader.entries
          .get(reference.object_stream_number)
          .map(e => e.offset)
          .unwrap_or(0)
        None => entry.offset
      }
    })
    let progress = { numbers, object_index: 0, page_index: 0, content: None, }
    self.validation = Some(progress)
    progress
  })
  let done = self.validate_rotation_batch(session, validation) catch {
    @failure.Failure(code="source-range-required", ..) as error => raise error
    @failure.Failure(message~, ..) => {
      self.protection = "PDF range edit is protected: " + message
      self.validation = None
      @failure.reject("protected-content", self.protection)
    }
  }
  if !done {
    @failure.reject("pdf-work-pending", "PDF source validation is in progress")
  }
  self.validation = None
  self.validated = true
}

///|
fn PdfRangeDocument::validate_rotation_batch(
  self : PdfRangeDocument,
  session : PdfSession,
  validation : PdfRangeValidation,
) -> Bool raise @failure.Failure {
  let reader = self.reader
  let document = session.document
  if validation.object_index == 0 && validation.page_index == 0 {
    let (major, _) = document.version()
    let trailer = document.trailer_dict()
    let catalog = reader.page_index_objects[document.root()]
    let version = raw(catalog, "Version")
    guard reader.writable_index &&
      major == 1 &&
      (
        version == @syntax.PdfNull ||
        ["1.0", "1.1", "1.2", "1.3", "1.4", "1.5", "1.6", "1.7"].any(name => {
          is_name(version, name)
        })
      ) &&
      raw(trailer, "Encrypt") == @syntax.PdfNull &&
      (reader.revisions == 1 || reader.uses_linearized_hint()) else {
      @failure.reject(
        "protected-content", "PDF version or security settings protect editing",
      )
    }
    pdf_bound(reader.budget, () => {
      validate_value(number => session.generations.contains(number), trailer, 0)
      check_range_signature(trailer)
    })
  }
  let end = (validation.object_index + 32).min(validation.numbers.length())
  while validation.object_index < end {
    let number = validation.numbers[validation.object_index]
    if validation.content is None {
      validation.content = pdf_bound(reader.budget, () => {
        let entry = reader.entries[number]
        guard entry.generation == 0 else {
          @failure.reject(
            "protected-content", "Nonzero PDF object generations protect range editing",
          )
        }
        let value = reader.read_object_value(number, Map([]), strict=true)
        self.check_page_ownership(number, value)
        check_range_signature(value)
        if value is PdfStreamObject(_) && is_name(raw(value, "Subtype"), "Form") {
          let bytes = stream_bytes(document, value)
          Some(range_content_check(bytes, "PDF Form \{number}"))
        } else {
          None
        }
      })
    }
    if !validation.finish_content(reader.budget) {
      return false
    }
    validation.object_index += 1
  }
  if end < validation.numbers.length() {
    return false
  }
  let end = (validation.page_index + 4).min(session.pages.length())
  while validation.page_index < end {
    let page = session.pages[validation.page_index]
    let value = reader.page_index_objects[page.number]
    if validation.content is None {
      validation.content = Some(
        self.with_objects(document, "check-rotation:" + page.id, check_source => {
          pdf_bound(reader.budget, () => {
            let (bytes, _) = page_source(document, raw(value, "Contents"))
            check_source()
            range_content_check(bytes, "PDF page \{page.id}")
          })
        }),
      )
    }
    if !validation.finish_content(reader.budget) {
      return false
    }
    validation.page_index += 1
  }
  end == session.pages.length()
}

///|
fn PdfRangeDocument::check_page_ownership(
  self : PdfRangeDocument,
  number : Int32,
  value : @syntax.PdfObject,
) -> Unit raise {
  if !is_name(raw(value, "Type"), "Pages") {
    return
  }
  let index = self.reader.page_index_objects
  let kids = match raw(value, "Kids") {
    PdfIndirect(kids) => index.get(kids).unwrap_or(@syntax.PdfNull)
    kids => kids
  }
  guard kids is PdfArray(items) else {
    @failure.reject("invalid-pdf", "Invalid PDF page children")
  }
  for child in items {
    guard child is PdfIndirect(id) &&
      index.get(id) is Some(page) &&
      raw(page, "Parent") == @syntax.PdfIndirect(number) else {
      @failure.reject("invalid-pdf", "PDF page tree ownership is inconsistent")
    }
  }
}

///|
priv struct PdfRangeContentCheck {
  cursor : @pdflite.PdfContentCursor
  label : String
  check : PdfContentCheck
  mut steps : Int32
  mut decoded : Int32
}

///|
fn range_content_check(bytes : Bytes, label : String) -> PdfRangeContentCheck {
  {
    cursor: @pdflite.sdk_pdf_content_cursor(bytes, None),
    label,
    check: PdfContentCheck::new(),
    steps: @pdfcore.sdk_remaining_work(),
    decoded: @pdfcore.sdk_remaining_decoded(),
  }
}

///|
fn PdfRangeValidation::finish_content(
  self : PdfRangeValidation,
  budget : PdfBudget,
) -> Bool raise @failure.Failure {
  guard self.content is Some(content) else { return true }
  let budget = {
    ..budget,
    steps: content.steps,
    decodedBytes: content.decoded,
  }
  let complete = pdf_bound(budget, () => {
    let complete = content.cursor.step(8192, op => {
      @pdfcore.sdk_check(1)
      content.check.accept(op)
    })
    content.steps = @pdfcore.sdk_remaining_work()
    content.decoded = @pdfcore.sdk_remaining_decoded()
    let damage = if complete {
      content.check.finish()
    } else {
      content.check.damage
    }
    guard damage is None else {
      @failure.reject(
        "invalid-pdf",
        content.label + " contains damaged content",
      )
    }
    complete
  })
  if complete {
    self.content = None
  }
  complete
}
