///|
fn Pagination::place_drop_cap(
  self : Pagination,
  frame : ParagraphFrame,
  cap : DropCap,
  paragraph : Paragraph,
  cache : ParagraphCache,
  probe : TextProbe,
  profile : Map[String, String],
  images : Images,
  additive : Bool,
) -> Unit raise @failure.Failure {
  guard !paragraph_has_break(paragraph) &&
    paragraph.spans.all(span => span.drawing is None && span.field.is_empty()) else {
    @failure.reject("unsupported-layout", "Drop caps require ordinary text")
  }
  let body_height = cap.bodyHeight.unwrap_or(paragraph.nominalSize * 1.15)
  let requested_height = frame.height.max(
    match paragraph.line {
      Exact(value) => value / 20
      _ => body_height * cap.lines.to_double()
    },
  )
  let body_size = cap.bodySize.unwrap_or(paragraph.nominalSize)
  let body_gap = if additive {
    self.after + cap.bodyBefore
  } else {
    self.after.max(cap.bodyBefore)
  }
  if self.y + body_gap + self.gap + requested_height >
    self.page.height - self.page.bottom &&
    self.y > self.page.top {
    self.next_page()
  }
  let height = requested_height.min(
    self.page.height - self.page.top - self.page.bottom,
  )
  let top = self.y +
    (if additive {
      self.after + cap.bodyBefore
    } else {
      self.after.max(cap.bodyBefore)
    }) +
    self.gap
  let available = self.page.width - self.page.left - self.page.right
  let largest_size = paragraph.spans.fold(init=0.0, (value, span) => {
    value.max(span.style.size)
  })
  let scale = if largest_size > 0 && largest_size <= body_size {
    (height / largest_size).max(1)
  } else {
    1.0
  }
  let projected : Paragraph = {
    ..paragraph,
    align: "left",
    line: Auto(240),
    first: 0,
    left: 0,
    right: 0,
    frame: None,
    lineGrid: None,
    eastAsian: paragraph.eastAsian.map(typography => {
      ..typography,
      characterGrid: None,
    }),
    spans: paragraph.spans.map(span => {
      ..span,
      style: { ..span.style, size: (span.style.size * scale).min(1024), },
    }),
  }
  let measured = cache.lines(probe, projected, profile, available, wrap=false)
  guard measured is [item] else {
    @failure.reject("layout-overflow", "Drop cap requires one source line")
  }
  let line = item.line
  let mut lower = 0.0
  let mut upper = 0.0
  let mut left = 0.0
  let mut right = line.width
  let mut first_ink = true
  for run in line.runs {
    for glyph in run.glyphs {
      if probe.source_glyph_bounds(glyph.font, glyph.id) is [x1, y1, x2, y2] {
        let edge = run.baseline + glyph.y
        let a = edge - glyph.scale * y2
        let b = edge - glyph.scale * y1
        upper = if first_ink { a } else { upper.min(a) }
        lower = if first_ink { b } else { lower.max(b) }
        left = left.min(run.x + glyph.x + glyph.scale * x1)
        right = right.max(run.x + glyph.x + glyph.scale * x2)
        first_ink = false
      }
    }
  }
  let width = frame.width.max(right - left).max(0.05)
  let margin = if cap.mode == "margin" {
    width + frame.horizontalSpace
  } else {
    0.0
  }
  let x = (self.page.left - margin + frame.x.unwrap_or(0)).max(0)
  let y = top + frame.y.unwrap_or(0)
  let dy = if first_ink {
    0.0
  } else {
    (height - body_height * 0.2 - cap.position - lower).max(-upper)
  }
  self.place(
    {
      ..line,
      height,
      areaWidth: width,
      clip: false,
      runs: line.runs.map(run => { ..run, baseline: run.baseline + dy, }),
    },
    x - left,
    y,
    images,
  )
  self.update_anchor_wrap({
    page: (self.pages.length() - 1) / self.columns.count,
    paragraph: paragraph.id,
    start: -1,
    left: x,
    right: x + width + frame.horizontalSpace,
    top: y - frame.verticalSpace,
    bottom: y + height + frame.verticalSpace,
    wrapping: "square",
    side: "bothSides",
    contour: [],
    distance: { top: 0, right: 0, bottom: 0, left: 0, },
  })
}
