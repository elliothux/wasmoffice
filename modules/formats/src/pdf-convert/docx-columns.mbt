///|
priv struct WordBlock {
  x : Double
  y : Double
  right : Double
  bottom : Double
  kind : Int32
  index : Int32
}

///|
priv struct WordColumns {
  gutters : Array[(Double, Double)]
  bodyTop : Double
  bodyBottom : Double
  fontSize : Double
}

///|
fn candidate_word_columns(
  lines : Array[@pdf.PdfReadLine],
  seams : Array[Double],
  width : Double,
  fontSize : Double,
) -> (WordColumns, Double)? {
  let groups = Array::makei(seams.length() + 1, _ => [])
  for line in lines {
    let column = seams.iter().take_while(seam => seam + 2 <= line.x).count()
    if column == seams.length() || line.x + line.width <= seams[column] - 2 {
      groups[column].push(line)
    }
  }
  guard groups.iter().all(group => group.length() >= 2) else { return None }
  let mut top = 0.0
  let mut bottom = groups[0].last().unwrap().y
  let mut support = groups[0].length()
  let mut total = 0
  let extents = groups.map(group => {
    top = top.max(group[0].y)
    bottom = bottom.min(group.last().unwrap().y)
    support = support.min(group.length())
    total += group.length()
    (
      group.fold(init=width, (x, line) => x.min(line.x)),
      group.fold(init=0.0, (x, line) => x.max(line.x + line.width)),
    )
  })
  guard bottom - top > fontSize / 2 &&
    extents.iter().all(extent => extent.1 - extent.0 >= 24) else {
    return None
  }
  let gutters = Array::makei(seams.length(), index => {
    (extents[index].1, extents[index + 1].0)
  })
  guard gutters.iter().all(gutter => gutter.1 - gutter.0 >= 5) else {
    return None
  }
  let alignment = seams
    .iter()
    .fold(init=(0, 0.0), (state, seam) => {
      let (index, distance) = state
      let ideal = width * (index + 1).to_double() / groups.length().to_double()
      (index + 1, distance + (ideal - seam).abs())
    }).1
  let score = (support * groups.length()).to_double() * 20 +
    total.to_double() * 10 -
    alignment / 4
  Some(({ gutters, bodyTop: top, bodyBottom: bottom, fontSize, }, score))
}

///|
fn word_columns(page : Page) -> WordColumns? {
  let horizontal = page.lines.filter(line => line.rotation.abs() < 0.01)
  guard horizontal.length() >= 4 else { return None }
  let sizes = horizontal.map(line => line.runs[0].size)
  sizes.sort()
  let fontSize = sizes[sizes.length() / 2]
  let lines = horizontal.filter(line => {
    line.runs[0].size >= fontSize * 0.8 && line.runs[0].size <= fontSize * 1.2
  })
  let mut best : (WordColumns, Double)? = None
  fn consider(seams : Array[Double]) -> Unit {
    guard candidate_word_columns(lines, seams, page.width, fontSize)
      is Some(candidate) else {
      return
    }
    if best is Some(previous) && previous.1 >= candidate.1 {
      return
    }
    best = Some(candidate)
  }
  fn gutters(ideal : Double, low : Double, high : Double) -> Array[Double] {
    let candidates : Array[Double] = [page.width * ideal]
    let unique : Set[Int32] = Set([])
    for line in lines {
      let gap = line.x - 3
      if gap >= page.width * low &&
        gap <= page.width * high &&
        !unique.contains(gap.round().to_int()) {
        unique.insert(gap.round().to_int())
        candidates.push(gap)
      }
    }
    candidates.sort_by((a, b) => {
      (a - page.width * ideal).abs().compare((b - page.width * ideal).abs())
    })
    candidates[:16].to_owned()
  }
  for seam in gutters(0.5, 0.35, 0.65) {
    consider([seam])
  }
  if lines.length() >= 6 {
    let right_gutters = gutters(2.0 / 3, 0.56, 0.81)
    for left in gutters(1.0 / 3, 0.19, 0.44) {
      for right in right_gutters {
        consider([left, right])
      }
    }
  }
  best.map(candidate => candidate.0)
}

///|
fn WordColumns::side(
  self : WordColumns,
  item : WordBlock,
  page : Page,
) -> Int32 {
  if item.kind == 0 {
    let size = page.lines[item.index].runs[0].size
    if (item.y < self.bodyTop && size > self.fontSize * 1.2) ||
      (item.y > self.bodyBottom + self.fontSize && size < self.fontSize * 0.8) {
      return -1
    }
  }
  let mut column = 0
  for gutter in self.gutters {
    let seam = (gutter.0 + gutter.1) / 2
    if item.right <= seam - 2 {
      return column
    }
    if item.x < seam + 2 {
      return -1
    }
    column += 1
  }
  column
}

///|
fn WordColumns::layout(
  self : WordColumns,
  page : Page,
  width : Double,
) -> @layout.Columns {
  let custom : Array[@layout.Column] = []
  let mut start = 0.0
  for (left, right) in self.gutters {
    let gap = ((right - left).min(48) * width / page.width * 20).round() / 20
    let center = (left + right) / 2 * width / page.width
    let end = ((center - gap / 2) * 20).round() / 20
    custom.push({ width: end - start, gap, })
    start = end + gap
  }
  custom.push({ width: width - start, gap: 0, })
  @layout.Columns::new(count=custom.length(), gap=custom[0].gap, custom~)
}
