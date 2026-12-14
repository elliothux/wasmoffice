///|
fn table_border_pattern(style : String) -> Array[Double] {
  match style {
    "dashed" => [16, 5]
    "dotted" => [1, 2]
    "dashSmallGap" => [6, 2]
    "dotDash" => [16, 5, 5, 5]
    "dotDotDash" => [16, 5, 5, 5, 5, 5]
    _ => []
  }
}

///|
fn Table::paint_row_diagonals(
  self : Table,
  page : PageFrame,
  row : Int32,
  x : Double,
  y : Double,
  heights : ArrayView[Double],
  first : Double,
  last : Double,
) -> Unit raise @failure.Failure {
  guard self.borders.diagonal is Some(grid) else { return }
  let mut left = x
  for column, (right, leftward) in grid[row] {
    let width = self.cell_width(row, column)
    let count = self.rowSpans[row][column]
    if count > 0 &&
      count <= heights.length() &&
      (right is Some(_) || leftward is Some(_)) {
      let height = heights[:count].fold(init=0.0, (sum, height) => sum + height)
      page.paint_cell_diagonals(
        (right, leftward),
        { x: left, y, width, height, },
        first,
        last,
      )
    }
    left += width
  }
}

///|
fn PageFrame::paint_cell_diagonals(
  self : PageFrame,
  edges : (BorderStyle?, BorderStyle?),
  clip : Border,
  first : Double,
  last : Double,
) -> Unit raise @failure.Failure {
  for (descending, edge) in [(true, edges.0), (false, edges.1)] {
    guard edge is Some(edge) && edge.width > 0 && first < last else { continue }
    let left = clip.x + (if descending { first } else { 1 - last }) * clip.width
    let width = (last - first) * clip.width
    let length = (width * width + clip.height * clip.height).sqrt()
    let dashed = table_border_pattern(edge.style).map(value => {
      value * edge.width
    })
    let offsets = if edge.style == "double" {
      [-edge.width, edge.width]
    } else {
      [0.0]
    }
    guard self.borders.length() <= 65536 - offsets.length() else {
      @failure.reject("limit-exceeded", "Table diagonal stroke budget exceeded")
    }
    for offset in offsets {
      let stroke : TableStroke = {
        rect: {
          x: left + offset * clip.height / length,
          y: clip.y +
          (if descending { -1.0 } else { 1.0 }) * offset * width / length,
          width,
          height: clip.height,
        },
        color: edge.color,
        width: edge.width,
        diagonal: Some((descending, dashed, clip)),
      }
      if stroke.clipped(clip) is Some(stroke) {
        self.borders.push(stroke)
      }
    }
  }
}

///|
fn TableStroke::clipped(self : TableStroke, clip : Border) -> TableStroke? {
  guard self.diagonal is Some((descending, dash, cell)) else {
    return self.rect.intersect(clip).map(rect => { ..self, rect, })
  }
  guard cell.intersect(clip) is Some(clip) else { return None }
  let rect = self.rect
  guard rect.width > 0 && rect.height > 0 else { return None }
  let left = ((clip.x - rect.x) / rect.width).max(0)
  let right = ((clip.x + clip.width - rect.x) / rect.width).min(1)
  let first = ((clip.y - rect.y) / rect.height).max(
    if descending {
      left
    } else {
      1 - right
    },
  )
  let last = ((clip.y + clip.height - rect.y) / rect.height).min(
    if descending {
      right
    } else {
      1 - left
    },
  )
  guard first < last else { return None }
  Some({
    ..self,
    diagonal: Some((descending, dash, clip)),
    rect: {
      x: rect.x + (if descending { first } else { 1 - last }) * rect.width,
      y: rect.y + first * rect.height,
      width: (last - first) * rect.width,
      height: (last - first) * rect.height,
    },
  })
}

///|
fn TableStroke::shifted(
  self : TableStroke,
  x : Double,
  y : Double,
) -> TableStroke {
  let rect = self.rect
  {
    ..self,
    rect: { ..rect, x: rect.x + x, y: rect.y + y, },
    diagonal: self.diagonal.map(diagonal => {
      let (descending, dash, clip) = diagonal
      (descending, dash, { ..clip, x: clip.x + x, y: clip.y + y, })
    }),
  }
}

///|
fn TableStroke::paint(
  self : TableStroke,
  out : Array[PositionedPrimitive],
) -> Unit {
  guard self.diagonal is Some((descending, dash, clip)) else {
    out.push(Stroke(self.rect, self.color, self.width))
    return
  }
  let r = self.rect
  let a = if descending { r.x } else { r.x + r.width }
  let b = if descending { r.x + r.width } else { r.x }
  out.push(Clip(clip))
  out.push(
    Path([Move(a, r.y), Line(b, r.y + r.height)], "", self.color, self.width, {
      ..PathStyle::solid(),
      dash,
    }),
  )
  out.push(Restore)
}
