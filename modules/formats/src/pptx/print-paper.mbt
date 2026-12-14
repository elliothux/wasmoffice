///|
#derive(Eq)
pub(all) struct PrintPaper {
  mode : String
  per_page : Int32
  vertical_order : Bool
  width : Double
  height : Double
  margin : Double
}

///|
pub extend PrintPaper with Eq::{equal, not_equal}

///|
fn PrintPaper::validate(self : PrintPaper) -> Unit raise @failure.Failure {
  guard (
      (self.mode == "handout" && [1, 2, 3, 4, 6, 9].contains(self.per_page)) ||
      (self.mode == "notes" && self.per_page == 1)
    ) &&
    self.width >= 144 &&
    self.width <= 14400 &&
    self.height >= 144 &&
    self.height <= 14400 &&
    self.margin >= 0 &&
    self.width - self.margin * 2 >= 108 &&
    self.height - self.margin * 2 >= 108 else {
    @failure.reject("invalid-operation", "Invalid presentation paper layout")
  }
}

///|
priv struct PrintPlacement {
  page : Int32
  area : @layout.Border
  scale : Double
  rules : @layout.Border?
  notes : Array[@layout.PositionedPrimitive]
}

///|
fn print_fit(
  cell : @layout.Border,
  width : Double,
  height : Double,
) -> (@layout.Border, Double) {
  let scale = (cell.width / width).min(cell.height / height)
  let w = width * scale
  let h = height * scale
  (
    {
      x: cell.x + (cell.width - w) / 2,
      y: cell.y + (cell.height - h) / 2,
      width: w,
      height: h,
    },
    scale,
  )
}

///|
fn PrintPaper::handout_placement(
  self : PrintPaper,
  index : Int32,
  width : Double,
  height : Double,
) -> PrintPlacement {
  let landscape = self.width > self.height
  let (cols, rows) = match self.per_page {
    1 => (1, 1)
    2 => if landscape { (2, 1) } else { (1, 2) }
    3 => (1, 3)
    4 => (2, 2)
    6 => if landscape { (3, 2) } else { (2, 3) }
    _ => (3, 3)
  }
  let slot = index % self.per_page
  let (col, row) = if self.vertical_order {
    (slot / rows, slot % rows)
  } else {
    (slot % cols, slot / cols)
  }
  let gap = 12.0
  let w = (self.width - 2 * self.margin - (cols - 1).to_double() * gap) /
    cols.to_double()
  let h = (self.height - 2 * self.margin - (rows - 1).to_double() * gap) /
    rows.to_double()
  let cell : @layout.Border = {
    x: self.margin + col.to_double() * (w + gap),
    y: self.margin + row.to_double() * (h + gap),
    width: if self.per_page == 3 {
      (w - gap) / 2
    } else {
      w
    },
    height: h,
  }
  let (area, scale) = print_fit(cell, width, height)
  {
    page: index / self.per_page,
    area,
    scale,
    rules: if self.per_page == 3 {
      Some({ ..cell, x: cell.x + cell.width + gap, })
    } else {
      None
    },
    notes: [],
  }
}

///|
fn print_notes_lines(
  text : String,
  width : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Array[@layout.Line] raise @failure.Failure {
  let lines : Array[@layout.Line] = []
  if text.is_empty() {
    return lines
  }
  for paragraph in text.split("\n") {
    let paragraph : @layout.Paragraph = {
      id: 0,
      container: 0,
      nominalSize: 11,
      frame: None,
      spans: [
        {
          node: 0,
          text: paragraph.to_owned().replace_all(old="\u2028", new="\n"),
          style: @layout.TextStyle::new("Arial", 11, "000000"),
          drawing: None,
          field: "",
        },
      ],
      defaultTab: 36,
      tabs: [],
      decimalSymbol: ".",
      expandSoftBreak: false,
      before: 0,
      after: 0,
      line: @layout.Auto(240),
      lineGrid: None,
      eastAsian: None,
      left: 0,
      right: 0,
      first: 0,
      align: "left",
      rtl: false,
      marker: None,
      pageBreakBefore: false,
      keepLines: false,
      keepNext: false,
      widowControl: false,
      suppressLineNumbers: false,
      readOnlyReason: "",
    }
    lines.append(probe.paragraph_lines(paragraph, profile, width, true))
  }
  lines
}

///|
fn PrintPaper::notes_placement(
  self : PrintPaper,
  first_page : Int32,
  width : Double,
  height : Double,
  lines : Array[@layout.Line],
  pages : Array[@layout.PositionedPage],
  probe : @layout.TextProbe,
) -> PrintPlacement raise @failure.Failure {
  let inner_w = self.width - self.margin * 2
  let inner_h = self.height - self.margin * 2
  let (area, scale) = print_fit(
    { x: self.margin, y: self.margin, width: inner_w, height: inner_h * 0.45, },
    width,
    height,
  )
  let fonts = probe.font_info()
  let notes : Array[@layout.PositionedPrimitive] = []
  let bottom = self.height - self.margin
  let mut y = self.margin + inner_h * 0.45 + 12
  let mut overflow = false
  for line in lines {
    if y + line.height > bottom && y > self.margin {
      overflow = true
      y = self.margin
      guard pages.length() < 4096 else {
        @failure.reject("limit-exceeded", "Notes PDF exceeds 4096 pages")
      }
      pages.push({ width: self.width, height: self.height, primitives: [], })
    }
    let target = if overflow { pages.last().unwrap().primitives } else { notes }
    target.push(
      @layout.Transform({
        ..@layout.Matrix::identity(),
        e: self.margin,
        f: y - line.y,
      }),
    )
    target.append(line.positioned(fonts, inner_w))
    target.push(@layout.Restore)
    y += line.height
  }
  { page: first_page, area, scale, rules: None, notes, }
}

///|
fn PrintPlacement::paint(
  self : PrintPlacement,
  source : @layout.PositionedPage,
  target : @layout.PositionedPage,
) -> Unit {
  let area = self.area
  target.primitives.push(@layout.Clip(area))
  target.primitives.push(
    @layout.Transform({
      a: self.scale,
      b: 0,
      c: 0,
      d: self.scale,
      e: area.x,
      f: area.y,
    }),
  )
  target.primitives.append(source.primitives)
  target.primitives.push(@layout.Restore)
  target.primitives.push(@layout.Restore)
  if self.rules is Some(rules) {
    let count = (rules.height / 14).floor().to_int()
    for row in 1..<count {
      target.primitives.push(
        @layout.Rectangle({
          x: rules.x,
          y: rules.y + row.to_double() * 14,
          width: rules.width,
          height: 0.5,
          color: "B0B0B0",
        }),
      )
    }
  }
  target.primitives.append(self.notes)
}
