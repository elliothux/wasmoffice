///|
priv struct PdfContentCheck {
  mut graphics : Int32
  mut marked : Int32
  mut compatibility : Int32
  mut position : Int32
  mut damage : Int32?
}

///|
fn PdfContentCheck::new() -> PdfContentCheck {
  { graphics: 0, marked: 0, compatibility: 0, position: 0, damage: None, }
}

///|
fn PdfContentCheck::accept(
  self : PdfContentCheck,
  op : @content.PdfContentOp,
) -> Unit {
  if self.damage is Some(_) {
    return
  }
  match op {
    Op_q => self.graphics += 1
    Op_Q => self.graphics -= 1
    Op_BMC(_) | Op_BDC(_, _) => self.marked += 1
    Op_EMC => self.marked -= 1
    Op_BX => self.compatibility += 1
    Op_EX => self.compatibility -= 1
    Op_Unknown(_) if self.compatibility == 0 =>
      self.damage = Some(self.position)
    _ => ()
  }
  if self.graphics < 0 || self.marked < 0 || self.compatibility < 0 {
    self.damage = Some(self.position)
  }
  self.position += 1
}

///|
fn PdfContentCheck::finish(self : PdfContentCheck) -> Int32? {
  if self.damage is Some(_) {
    return self.damage
  }
  if self.graphics != 0 || self.marked != 0 || self.compatibility != 0 {
    Some(self.position)
  } else {
    None
  }
}

///|
fn pdf_content_requires_recovery(bytes : Bytes) -> Int32? raise {
  let ops = @pdflite.pdf_parse_content_ops_from_view(bytes)
  let check = PdfContentCheck::new()
  for op in ops {
    @pdfcore.sdk_check(1)
    check.accept(op)
    if check.damage is Some(_) {
      break
    }
  }
  check.finish()
}

///|
fn PdfSession::check_source_write(
  self : PdfSession,
) -> Unit raise @failure.Failure {
  if self.readOnlyReason.is_empty() && !self.sourceWritesChecked {
    let damage = pdf_bound(self.budget, () => self.find_content_recovery())
    if damage is Some(diagnostic) {
      self.record_content_recovery(diagnostic)
    }
    self.sourceWritesChecked = true
  }
  guard self.readOnlyReason.is_empty() else {
    @failure.reject("protected-content", self.readOnlyReason)
  }
}

///|
fn PdfSession::find_content_recovery(self : PdfSession) -> String? raise {
  let document = self.document
  for page in self.pages {
    let object = resolve(document, @syntax.PdfIndirect(page.number))
    let contents = raw(object, "Contents")
    let (bytes, origin) = page_source(document, contents) catch {
      @failure.Failure(code="unsupported-pdf", ..) => continue
      error => raise error
    }
    if pdf_content_requires_recovery(bytes) is Some(index) {
      let (_, ranges) = @pdflite.pdf_parse_content_ops_with_ranges(bytes)
      let diagnostic = match
        source_location(Some(origin), ranges, index, page.resources) {
        Some(location) =>
          "Page \{page.id}: damaged PDF operator in stream \{location.number} at byte \{location.start}"
        None => "Page \{page.id}: unbalanced PDF content at operator \{index}"
      }
      return Some(diagnostic)
    }
  }
  for (number, _, object) in document.parsed_object_entries() {
    @pdfcore.sdk_check(1)
    if object is PdfStreamObject(_) && is_name(raw(object, "Subtype"), "Form") {
      let bytes = stream_bytes(document, object) catch {
        @failure.Failure(code="unsupported-pdf", ..) => continue
        error => raise error
      }
      if pdf_content_requires_recovery(bytes) is Some(index) {
        return Some(
          "PDF Form stream \{number}: damaged content at operator \{index}",
        )
      }
    }
  }
  None
}
