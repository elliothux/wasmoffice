///|
#derive(Eq)
pub(all) struct LineNumbering {
  start : Int32
  countBy : Int32
  distance : Double?
  restart : String
}

///|
pub extend LineNumbering with ToJson::{to_json}

///|
pub impl ToJson for LineNumbering with fn to_json(self) {
  {
    "start": self.start,
    "countBy": self.countBy,
    "distance": self.distance.map(value => Json(value)).unwrap_or(Json::null()),
    "restart": self.restart,
  }
}

///|
pub fn LineNumbering::valid(self : LineNumbering) -> Bool {
  self.start >= 0 &&
  self.countBy > 0 &&
  self.distance
  .map(v => v >= 0 && v <= 1584 && v * 20 == (v * 20).round())
  .unwrap_or(true) &&
  ["newPage", "newSection", "continuous"].contains(self.restart)
}

///|
priv struct BodyLineNumbering {
  section : Int32
  options : LineNumbering
  gap : Double
}

///|
fn Flow::number_lines(
  self : Flow,
  probe : TextProbe,
  pages : Array[PageFrame],
) -> Array[PageFrame] raise @failure.Failure {
  if self.lineNumbering is None &&
    self.sectionBreaks.all(section => section.lineNumbering is None) {
    return pages
  }
  let by_paragraph : Map[Int32, BodyLineNumbering] = Map([])
  let mut section = 0
  let mut options = self.lineNumbering
  let mut columns = self.columns.count
  for index, p in self.paragraphs {
    while self.sectionBreaks.get(section) is Some(next) &&
          next.beforeParagraph == index {
      options = next.lineNumbering
      columns = next.columns.count
      section += 1
    }
    if options is Some(options) && !p.suppressLineNumbers && p.frame is None {
      guard options.start >= 0 && options.countBy > 0 else {
        @failure.reject("invalid-style", "Invalid line numbering")
      }
      by_paragraph[p.id] = {
        section,
        options,
        gap: options.distance.unwrap_or(if columns > 1 { 9 } else { 18 }),
      }
    }
  }
  let mut last_section = -1
  let mut last_page = -1
  let mut ordinal = 0L
  let labels : Map[(Int32, String, Int64), ShapeBatch] = Map([])
  pages.mapi((index, page) => {
    let mut lines = None
    for i, line in page.lines {
      guard by_paragraph.get(line.paragraph) is Some(numbering) &&
        !line.caretOnly &&
        !line.repeated else {
        continue
      }
      let options = numbering.options
      if (options.restart == "newPage" && index != last_page) ||
        (options.restart == "newSection" && numbering.section != last_section) {
        ordinal = 0
      }
      ordinal += 1
      last_section = numbering.section
      last_page = index
      let number = options.start.to_int64() + ordinal
      if number % options.countBy.to_int64() == 0 {
        let base = line.runs.get(0)
        let font = base
          .bind(run => run.glyphs.get(0))
          .map(glyph => glyph.font)
          .unwrap_or(0)
        let language = base
          .bind(run => run.bidi.get(0))
          .map(run => run.language)
          .unwrap_or("und")
        let label = probe.line_number_label(labels, font, number, language~)
        let placed : PlacedRun = {
          start: line.start,
          sources: [],
          color: "000000",
          size: 10,
          text: label.text,
          glyphs: label.glyphs,
          bidi: label.runs,
          x: line.areaX - numbering.gap - label.width,
          baseline: base
          .map(run => run.baseline + run.rise)
          .unwrap_or(line.y + line.height * 0.8),
          nominalSize: 10,
          rise: 0,
          decorations: [],
        }
        let output = lines.unwrap_or_else(() => page.lines.copy())
        output[i] = { ..line, lineNumber: Some(placed), }
        lines = Some(output)
      }
    }
    match lines {
      Some(lines) => { ..page, lines, }
      None => page
    }
  })
}

///|
fn TextProbe::line_number_label(
  self : TextProbe,
  labels : Map[(Int32, String, Int64), ShapeBatch],
  font : Int32,
  number : Int64,
  language~ : String = "und",
) -> ShapeBatch raise @failure.Failure {
  if labels.get((font, language, number)) is Some(label) {
    return label
  }
  let label = self.shape(number.to_string(), 10, language, primary=font, base=0)
  guard label.diagnostics.is_empty() else {
    @failure.reject("missing-glyph", "Line numbering requires decimal glyphs")
  }
  if labels.length() < 1024 {
    labels[(font, language, number)] = label
  }
  label
}
