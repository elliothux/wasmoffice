///|
fn pdf_skipped_operator(
  context : ContentContext,
  origin : PdfSourceOrigin?,
  ranges : Array[(Int32, Int32)]?,
  index : Int32,
  resources : @syntax.PdfObject,
) -> String {
  match source_location(origin, ranges, index, resources) {
    Some(location) =>
      "Page \{context.page.id}: skipped PDF operator in stream \{location.number} at byte \{location.start}"
    None => "Page \{context.page.id}: skipped PDF content operator \{index}"
  }
}

///|
fn ContentContext::finish_content_scope(
  context : ContentContext,
  state : GraphicsState,
  initial_clips : Int32,
  stack : Array[GraphicsState],
  marked_start : Int32,
  source_start : Int32,
) -> Unit raise @failure.Failure {
  let mut state = state
  let unclosed_marks = context.marked.length() > marked_start
  if !stack.is_empty() || unclosed_marks {
    guard context.extraction is None &&
      context.marked[marked_start:]
      .iter()
      .all(mark => mark.visible && mark.replacement is None) else {
      @failure.reject("invalid-pdf", "Unbalanced PDF content state")
    }
    for index in source_start..<context.sources.length() {
      let source = context.sources[index]
      if source.reason.is_empty() {
        context.sources[index] = {
          ..source,
          reason: "Source PDF content required state recovery",
        }
      }
    }
    if unclosed_marks {
      context.recover_content(
        "Recovered unclosed PDF marked content",
        paint_preserved=true,
      )
      context.marked.truncate(marked_start)
    }
    if !stack.is_empty() {
      context.recover_content(
        "Recovered unclosed PDF graphics state",
        paint_preserved=true,
      )
      while stack.pop() is Some(saved) {
        for _ in 0..<(state.clips - saved.clips + 1) {
          context.restore()
        }
        state = saved
      }
    }
  }
  for _ in initial_clips..<state.clips {
    context.restore()
  }
}

///|
fn ContentContext::recover_content(
  self : ContentContext,
  diagnostic : String,
  paint_preserved~ : Bool,
) -> Unit {
  self.displayComplete = self.displayComplete && paint_preserved
  self.textComplete = false
  if self.diagnostics.length() < 256 && !self.diagnostics.contains(diagnostic) {
    self.diagnostics.push(diagnostic)
  }
  self.session.record_content_recovery(diagnostic)
}

///|
fn PdfSession::record_content_recovery(
  self : PdfSession,
  diagnostic : String,
) -> Unit {
  if self.recoveryDiagnostics.length() < 256 &&
    !self.recoveryDiagnostics.contains(diagnostic) {
    self.recoveryDiagnostics.push(diagnostic)
  }
  if self.readOnlyReason.is_empty() {
    self.readOnlyReason = PdfRecoveredSourceReason
  }
}
