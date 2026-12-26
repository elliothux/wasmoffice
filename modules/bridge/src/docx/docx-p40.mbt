///|
let p40_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "prepareDocxProofingScope": (_context, session, input) => {
    let command : @proto.PrepareDocxProofingScopeRequest = @common.request(
      input,
    )
    let paragraph_ids = command.paragraphIds.map(ids => ids.map(v => v.value))
    let max_paragraphs = command.maxParagraphs
      .map(v => v.value)
      .unwrap_or(@model.ProofingMaxParagraphs)
    let max_chars = command.maxChars
      .map(v => v.value)
      .unwrap_or(@model.ProofingMaxChars)
    session.prepare_proofing_scope(
      command.revision.value,
      request_id=command.requestId,
      use_selection=command.selection.unwrap_or(false),
      paragraph_ids~,
      language=command.language,
      max_paragraphs~,
      max_chars~,
    )
  },
  "validateDocxProofingSuggestions": (_context, session, input) => {
    let command : @proto.ValidateDocxProofingSuggestionsRequest = @common.request(
      input,
    )
    let fragments : Array[@model.ProofingFragmentAnchor] = command.fragments.map(anchor => {
        fragmentId: anchor.fragmentId,
        paragraphId: anchor.paragraphId.value,
        segments: anchor.segments.map(seg => {
          fragmentStartUtf16: seg.fragmentStartUtf16.value,
          fragmentEndUtf16: seg.fragmentEndUtf16.value,
          paragraphStartUtf16: seg.paragraphStartUtf16.value,
          paragraphEndUtf16: seg.paragraphEndUtf16.value,
        }),
      },
    )
    let suggestions : Array[@model.ProofingSuggestionInput] = command.suggestions.map(item => {
        id: item.id,
        fragmentId: item.fragmentId,
        startUtf16: item.startUtf16.value,
        endUtf16: item.endUtf16.value,
        originalText: item.originalText,
        replacement: item.replacement,
        kind: item.kind,
        message: item.message,
      },
    )
    session.validate_proofing_suggestions(
      command.revision.value,
      fragments,
      suggestions,
      request_id=command.requestId,
    )
  },
  "applyDocxProofingSuggestion": (context, session, input) => {
    let command : @proto.ApplyDocxProofingSuggestionRequest = @common.request(
      input,
    )
    let revision = command.revision.value
    let result = session.apply_proofing_suggestion(
      revision,
      command.paragraphId.value,
      command.startUtf16.value,
      command.endUtf16.value,
      command.originalText,
      command.replacement,
      track_author=command.trackAuthor,
      track_date=command.trackDate,
    )
    context.clear_edit_layout(result, previous=revision)
  },
  "insertDocxProviderCitation": (context, session, input) => {
    let command : @proto.InsertDocxProviderCitationRequest = @common.request(
      input,
    )
    let revision = command.revision.value
    let entry : @model.ProviderCitationInput = {
      sourceId: command.sourceId,
      tag: command.tag,
      kind: command.kind,
      author: command.author,
      title: command.title,
      year: command.year,
      publisher: command.publisher,
      url: command.url,
      displayText: command.displayText,
      allowStaticFallback: command.allowStaticFallback.unwrap_or(false),
    }
    let result = session.insert_provider_citation(
      revision,
      entry,
      probe=context.probe,
      profile=command.profile.value,
      images=context.images,
    )
    if result is Object(obj) && obj.get("state") is Some(state) {
      ignore(context.clear_edit_layout(state, previous=revision))
    }
    result
  },
}
