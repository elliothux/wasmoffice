///|
priv struct PdfParsedPageContent {
  origin : PdfSourceOrigin
  ops : Array[@content.PdfContentOp]
  ranges : Array[(Int32, Int32)]
  cursor : @pdflite.PdfContentCursor
  mut steps : Int32
  mut decoded : Int32
  mut complete : Bool
}

///|
fn PdfRangeDocument::prepare_content(
  self : PdfRangeDocument,
  session : PdfSession,
  page : SourcePage,
  collect_source : Bool,
) -> PdfParsedPageContent? raise @failure.Failure {
  let key = (session.revision, page.id, collect_source)
  if self.content_key != Some(key) {
    self.content = None
    self.content_key = Some(key)
  }
  let parsed = if self.content is Some(parsed) {
    parsed
  } else {
    let candidate = self.with_objects(session.document, "content:" + page.id, check_source => {
      pdf_bound(session.budget, () => {
        let object = session.edit_original(page.number)
        let (bytes, origin) = page_source(
          session.document,
          raw(object, "Contents"),
        )
        check_source()
        let ranges : Array[(Int32, Int32)] = []
        let cursor = @pdflite.sdk_pdf_content_cursor(
          bytes,
          if collect_source {
            Some(ranges)
          } else {
            None
          },
        )
        {
          origin,
          ranges,
          cursor,
          ops: [],
          complete: false,
          steps: @pdfcore.sdk_remaining_work(),
          decoded: @pdfcore.sdk_remaining_decoded(),
        }
      })
    })
    self.content = Some(candidate)
    candidate
  }
  if !parsed.complete {
    let budget = {
      ..session.budget,
      steps: parsed.steps,
      decodedBytes: parsed.decoded,
    }
    pdf_bound(budget, () => {
      parsed.complete = parsed.cursor.step(8192, op => {
        guard parsed.ops.length() < 1048576 else {
          ignore(@pdfcore.sdk_allow(-1))
          raise @pdfcore.PdfError::ContentOperatorExpected
        }
        parsed.ops.push(op)
      })
      parsed.steps = @pdfcore.sdk_remaining_work()
      parsed.decoded = @pdfcore.sdk_remaining_decoded()
    }) catch {
      @failure.Failure(code="invalid-pdf", ..) => {
        self.content = None
        return None
      }
      error => raise error
    }
    if !parsed.complete {
      @failure.reject(
        "pdf-work-pending", "PDF page content parsing is in progress",
      )
    }
  }
  Some(parsed)
}
