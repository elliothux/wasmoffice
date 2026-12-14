///|
fn same_source_call(a : PdfSourceLocation, b : PdfSourceLocation) -> Bool {
  a.number == b.number &&
  a.rootIndex == b.rootIndex &&
  a.path.length() == b.path.length() &&
  a.path
  .iter()
  .zip(b.path.iter())
  .all(pair => {
    let (a, b) = pair
    a.number == b.number && a.start == b.start && a.child == b.child
  })
}

///|
fn source_text_show(op : @content.PdfContentOp) -> Bool {
  op is (Op_Tj(_) | Op_TJ(_))
}

///|
fn ContentContext::add_source_text(
  self : ContentContext,
  next : PdfSourceObject,
  position : @content.PdfContentOp?,
) -> Unit raise @failure.Failure {
  guard self.sources.last() is Some(first) &&
    first.textRun is Some(run) &&
    next.textRun is Some(next_run) &&
    first.location is Some(origin) &&
    next.location is Some(location) &&
    run.lastOperator + 2 == next_run.lastOperator &&
    position is Some(Op_Tm(_) | Op_Td(_, _) | Op_Tstar) &&
    source_text_show(first.op) &&
    source_text_show(next.op) &&
    same_source_call(origin, location) &&
    first.reason.is_empty() &&
    next.reason.is_empty() &&
    geometry_matrix(first.matrix) == geometry_matrix(next.matrix) &&
    first.spans.all(span => span.mapped && span.cropVisible) &&
    next.spans.all(span => span.mapped && span.cropVisible) &&
    next.before.font == first.before.font &&
    next.before.font_size == first.before.font_size &&
    next.before.text_matrix == next.before.line_matrix &&
    first.before.text_matrix == first.before.line_matrix &&
    run.lineCount < 64 else {
    self.sources.push(next)
    return
  }
  let relative = matrix(first.before.text_matrix)
    .inverse()
    .then(matrix(next.before.text_matrix))
  let step = relative.f / run.lineCount.to_double()
  let em = first.before.font_size
  guard (relative.a - 1).abs() < 0.000001 &&
    (relative.d - 1).abs() < 0.000001 &&
    relative.b.abs() < 0.000001 &&
    relative.c.abs() < 0.000001 &&
    relative.e.abs() < 0.01 &&
    step <= -em * 0.8 &&
    step >= -em * 2.5 &&
    (run.lineCount == 1 || (step - run.lineStep).abs() < 0.01) else {
    self.sources.push(next)
    return
  }
  first.spans.append(next.spans)
  self.sources[self.sources.length() - 1] = {
    ..first,
    location: Some({ ..origin, end: location.end, }),
    after: next.after,
    textRun: Some({ ..next_run, lineCount: run.lineCount + 1, lineStep: step, }),
  }
}
