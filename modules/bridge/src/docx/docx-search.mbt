///|
let search_handlers : Map[
  String,
  (Context, @model.Session, Json) -> Json raise @failure.Failure,
] = {
  "findDocx": (_context, session, input) => {
    guard input is { "options": Object(fields), .. } &&
      fields.length() <= 2 &&
      fields.keys().all(key => key == "matchCase" || key == "wholeWord") else {
      @failure.reject("invalid-operation", "Invalid literal search options")
    }
    let command : @proto.FindDocxRequest = @common.request(input)
    session.find(
      command.revision.value,
      command.text,
      @model.FindOptions::new(
        matchCase=command.options.get("matchCase").unwrap_or(false),
        wholeWord=command.options.get("wholeWord").unwrap_or(false),
      ),
    )
  },
  "replaceDocxMatches": (context, session, input) => {
    guard input is { "matches": Array(matches), .. } &&
      matches.length() <= @model.SearchMatchLimit else {
      @failure.reject(
        "invalid-operation",
        "Expected at most \{@model.SearchMatchLimit} replacement ranges",
      )
    }
    let command : @proto.ReplaceDocxMatchesRequest = @common.request(input)
    let revision = command.revision.value
    context.clear_edit_layout(
      session.replace_matches(
        revision,
        command.matches.map(selection_value),
        command.text,
      ),
      previous=revision,
    )
  },
  "extractDocxText": (context, _session, _input) => {
    guard context.docx is Some(host) else {
      @failure.reject("invalid-operation", "Open a DOCX session first")
    }
    { "text": host.extract_text() }
  },
  "replaceAllDocx": (context, _session, input) => {
    let command : @proto.ReplaceAllDocxRequest = @common.request(input)
    let revision = command.revision.value
    guard context.docx is Some(host) else {
      @failure.reject("invalid-operation", "Open a DOCX session first")
    }
    let (replacements, raw_state) = host.replace_all_text(
      command.query,
      command.replacement,
      match_case=command.matchCase.unwrap_or(true),
      whole_word=command.wholeWord.unwrap_or(false),
      revision~,
    )
    let state = context.clear_edit_layout(raw_state, previous=revision)
    { "replacements": replacements, "state": state }
  },
  "fillDocxTemplate": (context, _session, input) => {
    let command : @proto.FillDocxTemplateRequest = @common.request(input)
    let revision = command.revision.value
    let pairs = command.entries.map(item => (item.key, item.value))
    guard context.docx is Some(host) else {
      @failure.reject("invalid-operation", "Open a DOCX session first")
    }
    let (replacements, raw_state) = host.fill_template(pairs, revision~)
    let state = context.clear_edit_layout(raw_state, previous=revision)
    { "replacements": replacements, "state": state }
  },
}
