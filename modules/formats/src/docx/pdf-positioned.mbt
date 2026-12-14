///|
/// Projects the DOCX preview for PDF, preserving its painted glyph coordinates and links.
pub fn Session::pdf_positioned(
  self : Session,
  layout : @layout.Layout,
  probe : @layout.TextProbe,
) -> @layout.PositionedDocument raise @failure.Failure {
  let positioned = self.page_positioned(layout, probe)
  {
    ..positioned,
    links: self.page_links(layout),
    pages: positioned.pages.map(page => {
      ..page,
      primitives: page.primitives
      .iter()
      .flat_map(primitive => {
        if primitive is @layout.Text(line) {
          pdf_text_segments(pdf_trailing_spaces(line))
          .iter()
          .map(segment => @layout.PositionedPrimitive::Text(segment))
        } else {
          [primitive].iter()
        }
      })
      .to_array(),
    }),
  }
}

///|
fn pdf_text_segments(
  line : @layout.PositionedText,
) -> Array[@layout.PositionedText] {
  guard line.text.contains("\t") &&
    line.runs.any(run => run.text == "\t" && run.glyphs.is_empty()) &&
    line.runs.map(run => run.text).join("") == line.text else {
    return [line]
  }
  // A tab positions the next run without painting a glyph. A single ActualText
  // span would turn the gap between the two runs into part of one word's bounds.
  let segments : Array[@layout.PositionedText] = []
  let mut first = 0
  for index in 0..<=line.runs.length() {
    if index < line.runs.length() {
      let run = line.runs[index]
      if run.text != "\t" || !run.glyphs.is_empty() {
        continue
      }
    }
    if first < index {
      let runs = line.runs[first:index].to_owned()
      segments.push({ text: runs.map(run => run.text).join(""), runs, })
    }
    first = index + 1
  }
  segments
}

///|
fn pdf_trailing_spaces(line : @layout.PositionedText) -> @layout.PositionedText {
  guard line.text.has_suffix(" ") else { return line }
  let mut visible = line.text.length()
  while visible > 0 && line.text[visible - 1] == ' ' {
    visible -= 1
  }
  let mut end = line.text.length()
  for index = line.runs.length() - 1; index >= 0; index = index - 1 {
    let run = line.runs[index]
    let start = end - run.text.length()
    // ActualText would extend a Poppler word to invisible trailing advances.
    // Only trim when the positioned runs identify that logical suffix.
    guard start >= 0 && line.text[start:end] == run.text else { return line }
    if start < visible {
      let length = visible - start
      let runs = line.runs[:index + 1].to_owned()
      runs[index] = {
        ..run,
        text: run.text[:length].to_owned(),
        glyphs: run.glyphs.filter(glyph => glyph.cluster < length),
      }
      return { text: line.text[:visible].to_owned(), runs, }
    }
    end = start
  }
  if visible == 0 && end == 0 {
    { text: "", runs: [], }
  } else {
    line
  }
}
