///|
pub(all) struct DrawingTextBoxProperties {
  insets : Array[Double]
  anchor : String
  wrap : Bool
  clip : Bool
  direction : String?
}

///|
pub impl ToJson for DrawingTextBoxProperties with fn to_json(self) {
  let fields : Map[String, Json] = {
    "insets": Json(self.insets),
    "anchor": Json(self.anchor),
    "wrap": Json(self.wrap),
    "clip": Json(self.clip),
  }
  if self.direction is Some(direction) {
    fields["direction"] = Json(direction)
  }
  Json::object(fields)
}

///|
pub extend DrawingTextBoxProperties with ToJson::{to_json}

///|
pub struct DrawingTextBox {
  paragraphs : Array[Paragraph]
  insets : Array[Double]
  anchor : String
  wrap : Bool
  clip : Bool
  lines : Array[Line]
  bottomBorders : Map[Int32, (Double, BorderStyle)]
  borders : Array[TableStroke]
  flowFrames : Array[(Double, Double)]
  direction : String?
}

///|
/// WordprocessingShape text uses the document paragraph shaper and native styles.
/// Insets are top, right, bottom and left, in points.
/// `flowFrames` contains preceding text areas followed by this frame's text area.
pub fn DrawingTextBox::new(
  paragraphs : Array[Paragraph],
  insets : Array[Double],
  anchor : String,
  wrap : Bool,
  clip : Bool,
  bottomBorders~ : Map[Int32, (Double, BorderStyle)] = Map([]),
  flowFrames~ : Array[(Double, Double)] = [],
  direction? : String,
) -> DrawingTextBox {
  {
    paragraphs,
    insets,
    anchor,
    wrap,
    clip,
    lines: [],
    bottomBorders,
    borders: [],
    flowFrames,
    direction,
  }
}

///|
pub fn DrawingTextBox::paragraphs(self : DrawingTextBox) -> Array[Paragraph] {
  self.paragraphs
}

///|
pub fn DrawingTextBox::linked(self : DrawingTextBox) -> Bool {
  !self.flowFrames.is_empty()
}

///|
/// Returns the native text area settings; insets are top, right, bottom and left in points.
pub fn DrawingTextBox::properties(
  self : DrawingTextBox,
) -> DrawingTextBoxProperties {
  {
    insets: self.insets,
    anchor: self.anchor,
    wrap: self.wrap,
    clip: self.clip,
    direction: self.direction,
  }
}

///|
pub impl ToJson for DrawingTextBox with fn to_json(self) {
  let fields : Map[String, Json] = {
    "paragraphs": Json(self.paragraphs),
    "insets": Json(self.insets),
    "anchor": Json(self.anchor),
    "wrap": Json(self.wrap),
    "clip": Json(self.clip),
    "bottomBorders": Json(self.bottomBorders),
    "flowFrames": Json(self.flowFrames),
  }
  if self.direction is Some(direction) {
    fields["direction"] = Json(direction)
  }
  Json::object(fields)
}

///|
pub extend DrawingTextBox with ToJson::{to_json}

///|
fn DrawingTextBox::copy(self : DrawingTextBox) -> DrawingTextBox {
  { ..self, lines: self.lines.map(line => line.copy_geometry()), }
}

///|
fn DrawingTextBox::validate(
  self : DrawingTextBox,
) -> Unit raise @failure.Failure {
  guard self.insets.length() == 4 &&
    self.insets.all(v => !v.is_nan() && !v.is_inf() && v >= 0 && v <= 14400) &&
    ["t", "ctr", "b"].contains(self.anchor) &&
    self.direction is (None | Some("vert" | "eaVert")) &&
    self.paragraphs.length() > 0 &&
    self.paragraphs.length() <= 256 else {
    @failure.reject("invalid-drawing", "Invalid text box body")
  }
  guard self.bottomBorders.length() <= self.paragraphs.length() &&
    self.bottomBorders
    .iter()
    .all(entry => {
      let (id, (space, edge)) = entry
      self.paragraphs.any(p => p.id == id) &&
      !space.is_nan() &&
      !space.is_inf() &&
      space >= 0 &&
      space <= 31 &&
      edge.style == "single" &&
      edge.width > 0 &&
      edge.width <= 12 &&
      edge.color.length() == 6 &&
      edge.color.iter().all(c => c.is_ascii_hexdigit())
    }) else {
    @failure.reject("invalid-drawing", "Invalid text box paragraph border")
  }
  guard self.flowFrames.is_empty() ||
    (
      self.flowFrames.length() <= 64 &&
      self.wrap &&
      self.anchor == "t" &&
      self.clip &&
      self.bottomBorders.is_empty() &&
      self.flowFrames.all(area => {
        [area.0, area.1].all(v => {
          !v.is_nan() && !v.is_inf() && v > 0 && v <= 14400
        })
      })
    ) else {
    @failure.reject("invalid-drawing", "Invalid linked text box areas")
  }
  let mut units = 0
  for paragraph in self.paragraphs {
    guard paragraph.spans.all(span => span.drawing is None) &&
      paragraph.marker is None else {
      @failure.reject(
        "unsupported-layout", "Nested drawings and lists require text box support",
      )
    }
    for span in paragraph.spans {
      if !span.field.is_empty() {
        ignore(PageNumbering::new().field_text(span.field, 0, 1))
      }
    }
    units += paragraph.spans
      .iter()
      .fold(init=0, (sum, span) => sum + span.text.length())
    guard units <= 32767 else {
      @failure.reject("limit-exceeded", "Text box exceeds text budget")
    }
  }
}

///|
fn DrawingFrame::prepare_text(
  self : DrawingFrame,
  probe : TextProbe,
  profile : Map[String, String],
  linked_limit~ : Double? = None,
) -> DrawingFrame raise @failure.Failure {
  if self.content is Math(formula) {
    return formula.prepare(probe, profile)
  }
  if self.content is Chart(chart) {
    return chart.prepare(self, probe, profile)
  }
  if self.content is Metafile(file) {
    return file.prepare_preview(self, probe, profile)
  }
  guard self.content is TextBox(shape, text) else { return self }
  if !text.flowFrames.is_empty() {
    return self.prepare_linked_text(probe, profile)
  }
  let physical = self.text_box_rect(shape, text)
  let vertical = text.direction.map(_ => {
    vertical_text_matrix(physical.x + physical.width, physical.y)
  })
  let area : Border = if vertical is Some(_) {
    { x: 0, y: 0, width: physical.height, height: physical.width, }
  } else {
    physical
  }
  let left = area.x
  let top = area.y
  let width = area.width
  let lines : Array[Line] = []
  let borders : Array[TableStroke] = []
  let cache = ParagraphCache::new(probe, profile)
  let mut y = top
  let mut after = 0.0
  let mut gap = 0.0
  let mut terminal = 0.0
  let mut full = false
  for paragraph in text.paragraphs {
    paragraph.validate_spacing(14400)
    let measured = cache.lines(probe, paragraph, profile, width, wrap=text.wrap)
    y += after.max(paragraph.before) + gap
    for index, item in measured {
      let line = item.spaced(paragraph.line, index == 0)
      if linked_limit is Some(limit) && y + line.height > limit + 0.000001 {
        full = true
        break
      }
      lines.push({
        ..line,
        x: line.x + left,
        y,
        areaX: left,
        areaWidth: width,
        runs: line.runs.map(run => {
          ..run,
          x: run.x + line.x + left,
          baseline: run.baseline + y,
        }),
        bars: line.bars.map(x => x + left),
        carets: line.carets.map(c => {
          ..c,
          before: c.before + line.x + left,
          after: c.after + line.x + left,
        }),
      })
      y += line.height
      gap = paragraph.line.gap(item.textHeight)
    }
    if full {
      break
    }
    if text.bottomBorders.get(paragraph.id) is Some((space, edge)) {
      // ONLYOFFICE Paragraph.drawBorders extends horizontal edges by 0.5 mm.
      let extension = 36.0 / 25.4
      borders.push({
        rect: {
          x: left + paragraph.left - extension,
          y: y + space + edge.width / 2,
          width: width - paragraph.left - paragraph.right + extension * 2,
          height: 0,
        },
        color: edge.color,
        width: edge.width,
        diagonal: None,
      })
      y += space + edge.width
    }
    after = paragraph.after
    terminal = paragraph.line.terminal_gap(paragraph.nominalSize)
  }
  y += after + terminal
  let spare = (area.y + area.height - y).max(0)
  let offset = if text.anchor == "b" {
    spare
  } else if text.anchor == "ctr" {
    spare / 2
  } else {
    0.0
  }
  {
    ..self,
    content: TextBox(shape, {
      ..text,
      borders: borders.map(border => {
        ..border,
        rect: {
          let rect = { ..border.rect, y: border.rect.y + offset, }
          vertical.map(matrix => matrix.rectangle(rect)).unwrap_or(rect)
        },
      }),
      lines: lines.map(line => {
        ..line,
        y: line.y + offset,
        vertical,
        runs: line.runs.map(run => { ..run, baseline: run.baseline + offset, }),
      }),
    }),
  }
}

///|
/// Returns the preset-adjusted text area in local frame points.
pub fn DrawingFrame::text_box_rect(
  self : DrawingFrame,
  shape : BasicShape,
  text : DrawingTextBox,
) -> Border raise @failure.Failure {
  // ONLYOFFICE applies the preset text rectangle before DrawingML body insets.
  let inset = if shape.preset == "ellipse" {
    (1.0 - 0.7071067811865476) / 2
  } else {
    0.0
  }
  let left = text.insets[3] + self.width * inset
  let right = text.insets[1] + self.width * inset
  let top = text.insets[0] + self.height * inset
  let bottom = text.insets[2] + self.height * inset
  let width = self.width - left - right
  guard width > 0 && self.height > top + bottom else {
    @failure.reject("layout-overflow", "Text box has no usable text area")
  }
  { x: left, y: top, width, height: self.height - top - bottom, }
}
