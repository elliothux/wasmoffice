///|
fn find_pptx_options(options : @proto.PptxFindOptions) -> @model.FindOptions {
  @model.FindOptions::new(
    matchCase=options.matchCase.unwrap_or(false),
    wholeWord=options.wholeWord.unwrap_or(false),
    all=options.all.unwrap_or(true),
  )
}

///|
let search_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "findPptx": (_context, session, input) => {
    guard input is { "options": Object(fields), .. } &&
      fields.keys().all(key => ["matchCase", "wholeWord", "all"].contains(key)) else {
      @failure.reject(
        "invalid-operation", "Invalid presentation search options",
      )
    }
    let command : @proto.FindPptxRequest = @common.request(input)
    session.find(
      command.revision.value,
      command.slide,
      command.text,
      find_pptx_options(command.options),
    )
  },
  "replaceAllPptx": (context, _session, input) => {
    let command : @proto.ReplaceAllPptxRequest = @common.request(input)
    guard context.pptx is Some(host) else {
      @failure.reject("session-required", "Open a PPTX presentation first")
    }
    let profile = match command.profile {
      Some(p) => p.value
      None => Map([])
    }
    let (replacements, state) = host.replace_all_text(
      command.text,
      command.replacement,
      slide?=command.slide,
      match_case=command.matchCase.unwrap_or(true),
      whole_word=command.wholeWord.unwrap_or(false),
      profile~,
      revision=command.revision.value,
    )
    { "replacements": replacements, "state": state }
  },
  "replacePptxMatches": (context, session, input) => {
    guard input is { "options": Object(fields), .. } &&
      fields.keys().all(key => ["matchCase", "wholeWord", "all"].contains(key)) else {
      @failure.reject(
        "invalid-operation", "Invalid presentation search options",
      )
    }
    let command : @proto.ReplacePptxMatchesRequest = @common.request(input)
    let index = command.index
      .bind(value => value.value)
      .map(value => value.value)
    session.replace_matches(
      command.revision.value,
      command.slide,
      command.text,
      find_pptx_options(command.options),
      command.replacement,
      index,
      context.probe,
      command.profile.value,
    )
  },
}
