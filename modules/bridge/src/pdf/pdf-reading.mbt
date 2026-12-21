///|
let reading_handlers : Map[
  String,
  (Context, @model.PdfSession, Json) -> String raise @failure.Failure,
] = {
  "queryPdf": (context, session, _input) => {
    context.domains.pdf(session.query()).stringify()
  },
  "pdfNavigation": (_context, session, input) => {
    let page = match input {
      { "page": String(page), .. } => Some(page)
      { "page": _, .. } =>
        @failure.reject("invalid-operation", "Invalid PDF navigation page")
      _ => None
    }
    ToJson::to_json(session.navigation(page~)).stringify()
  },
  "pdfMetadata": (_context, session, _input) => {
    ToJson::to_json(session.metadata()).stringify()
  },
  "extractPdfDocumentText": (context, _session, input) => {
    let command : @proto.ExtractPdfDocumentTextRequest = @common.request(input)
    guard context.pdf is Some(host) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    let profile = match command.profile {
      Some(p) => p.value
      None => Map([])
    }
    let text = host.extract_text(
      page?=command.page.map(p => p.value),
      page_id?=command.pageId,
      profile~,
      revision?=command.revision.map(r => r.value),
    )
    Json({ "text": text }).stringify()
  },
  "searchPdfDocument": (context, _session, input) => {
    let command : @proto.SearchPdfDocumentRequest = @common.request(input)
    guard context.pdf is Some(host) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    let profile = match command.profile {
      Some(p) => p.value
      None => Map([])
    }
    let hits = host.search(
      command.query,
      page?=command.page.map(p => p.value),
      page_id?=command.pageId,
      match_case=command.matchCase.unwrap_or(true),
      profile~,
      revision?=command.revision.map(r => r.value),
    )
    Json({ "hits": hits }).stringify()
  },
  "extractPdfText": (context, session, input) => {
    let command : @proto.ExtractPdfTextRequest = @common.request(input)
    let result = session.extract(
      command.revision.value,
      command.page,
      context.probe,
      command.profile.value,
    )
    ToJson::to_json(result).stringify()
  },
  "searchPdfPage": (context, session, input) => {
    let command : @proto.SearchPdfPageRequest = @common.request(input)
    let result = session.search(
      command.revision.value,
      command.page,
      command.query,
      context.probe,
      command.profile.value,
      match_case=command.matchCase.unwrap_or(true),
    )
    ToJson::to_json(result).stringify()
  },
  "selectPdfRange": (context, session, input) => {
    let command : @proto.SelectPdfRangeRequest = @common.request(input)
    let result = session.select_range(
      command.revision.value,
      command.anchorPage,
      command.anchor.value,
      command.focusPage,
      command.focus.value,
      context.probe,
      command.profile.value,
    )
    ToJson::to_json(result).stringify()
  },
  "selectedPdfRange": (context, session, input) => {
    let command : @proto.PdfRevisionProfileRequest = @common.request(input)
    let result = session.selected_range(
      command.revision.value,
      context.probe,
      command.profile.value,
    )
    ToJson::to_json(result).stringify()
  },
  "hitTestPdf": (_context, session, input) => {
    let command : @proto.HitTestPdfRequest = @common.request(input)
    let result = session.hit(
      command.layoutId.value,
      command.x.value,
      command.y.value,
    )
    ToJson::to_json(result).stringify()
  },
  "selectPdf": (_context, session, input) => {
    let command : @proto.SelectPdfRequest = @common.request(input)
    let result = session.select_text(
      command.layoutId.value,
      command.anchor.value,
      command.focus.value,
    )
    ToJson::to_json(result).stringify()
  },
  "selectedPdfText": (_context, session, input) => {
    let command : @common.LayoutIdRequest = @common.request(input)
    let result : @proto.SelectedPdfTextResult = {
      text: session.selected_text(command.layoutId.value),
    }
    ToJson::to_json(result).stringify()
  },
  "releasePdfView": (_context, session, input) => {
    let command : @common.LayoutIdRequest = @common.request(input)
    session.release_view(command.layoutId.value)
    session.query().stringify()
  },
  "beginPdfStream": (context, session, input) => {
    context.range_save = Some(
      session.begin_range_save(@common.request_revision(input)),
    )
    "null"
  },
  "pullPdfStream": (context, _session, _input) => {
    guard context.range_save is Some(save) else {
      @failure.reject("invalid-operation", "PDF save stream is unavailable")
    }
    let (offset, bytes, more) = save.pull()
    if !more {
      context.range_save = None
    }
    let result : Json = {
      "offset": offset.to_string(),
      "bytes": context.output.add(bytes),
      "more": more,
      "validated": !more,
    }
    result.stringify()
  },
  "savePdf": (context, session, input) => {
    let command : @proto.SavePdfRequest = @common.request(input)
    let revision = command.revision.value
    let max_bytes = command.maxBytes.map(v => v.value)
    let result : @proto.SavePdfResult = {
      revision,
      bytes: { slot: context.output.add(session.save(revision, max_bytes?)), },
    }
    ToJson::to_json(result).stringify()
  },
  "saveEncryptedPdf": (context, session, input) => {
    let command : @proto.SaveEncryptedPdfRequest = @common.request(input)
    let revision = command.revision.value
    let restrictions : Array[@model.PdfSaveRestriction] = command.restrictions.map(name => {
        @common.request(Json(name))
      },
    )
    let result : @proto.SavePdfResult = {
      revision,
      bytes: {
        slot: context.output.add(
          session.save_encrypted(
            revision,
            command.userPassword,
            command.ownerPassword,
            restrictions,
            context.inputs.read(
              command.bytes.slot,
              @model.PdfEncryptionEntropyBytes,
            ),
          ),
        ),
      },
    }
    ToJson::to_json(result).stringify()
  },
  "undoPdf": (context, _session, input) => {
    let revision = @common.request_revision(input)
    guard context.pdf is Some(host) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    host.undo(revision~).stringify()
  },
  "redoPdf": (context, _session, input) => {
    let revision = @common.request_revision(input)
    guard context.pdf is Some(host) else {
      @failure.reject("session-required", "Open a PDF first")
    }
    host.redo(revision~).stringify()
  },
  "addPdfNote": (_context, session, input) => {
    let command : @proto.AddPdfNoteRequest = @common.request(input)
    session
    .add_note(
      command.revision.value,
      command.page,
      command.x.value,
      command.y.value,
      command.text,
    )
    .stringify()
  },
  "highlightPdfText": (_context, session, input) => {
    let command : @proto.HighlightPdfTextRequest = @common.request(input)
    session
    .add_highlight(command.revision.value, command.layoutId.value)
    .stringify()
  },
}
