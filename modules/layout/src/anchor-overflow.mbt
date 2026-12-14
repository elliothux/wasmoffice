///|
priv struct AnchorObstacle {
  bounds : Border
  allowOverlap : Bool
}

///|
priv struct AnchorPlacement {
  slot : Int32
  obstacle : AnchorObstacle
  wrap : WrappingRect?
  overflow : Line?
}

///|
fn AnchorPlacement::same_state(
  self : AnchorPlacement,
  other : AnchorPlacement,
) -> Bool {
  let a = self.obstacle.bounds
  let b = other.obstacle.bounds
  self.slot == other.slot &&
  (a.x, a.y, a.width, a.height) == (b.x, b.y, b.width, b.height) &&
  self.obstacle.allowOverlap == other.obstacle.allowOverlap &&
  self.wrap == other.wrap
}

///|
fn Pagination::restore_anchor(
  self : Pagination,
  placement : AnchorPlacement,
) -> Unit {
  self.anchorPlacements.push(placement)
  self.anchoredDrawings
  .get_or_init(placement.slot / self.columns.count, () => [])
  .push(placement.obstacle)
  if placement.wrap is Some(rect) {
    self.update_anchor_wrap(rect)
    self.placedWrapping[(rect.paragraph, rect.start)] = ()
  }
  if placement.overflow is Some(line) {
    self.overflowDrawings
    .get_or_init(placement.slot, () => [])
    .push(line.copy_geometry())
  }
}

///|
fn PlacedDrawingFrame::obstacle(
  self : PlacedDrawingFrame,
  anchor : DrawingAnchor,
) -> Border {
  let (left, top, right, bottom) = self.effectExtent
  let x = self.x - left
  let y = self.y - top
  let width = self.width + left + right
  let height = self.height + top + bottom
  let angle = anchor.polygon.map(p => p.angle).unwrap_or(0)
  if angle == 0 {
    return { x, y, width, height, }
  }
  let pose = centered_rotation(
    angle,
    self.x + self.width / 2,
    self.y + self.height / 2,
  )
  let points = [
    (x, y),
    (x + width, y),
    (x, y + height),
    (x + width, y + height),
  ].map(point => {
    (
      pose.a * point.0 + pose.c * point.1 + pose.e,
      pose.b * point.0 + pose.d * point.1 + pose.f,
    )
  })
  let (x, y) = points[0]
  let (x, y, right, bottom) = points.fold(init=(x, y, x, y), (bounds, point) => {
    (
      bounds.0.min(point.0),
      bounds.1.min(point.1),
      bounds.2.max(point.0),
      bounds.3.max(point.1),
    )
  })
  { x, y, width: right - x, height: bottom - y, }
}

///|
fn AnchorObstacle::blocks(
  self : AnchorObstacle,
  bounds : Border,
  allow_overlap : Bool,
) -> Bool {
  (!self.allowOverlap || !allow_overlap) &&
  self.bounds.intersect(bounds) is Some(overlap) &&
  overlap.width > 0 &&
  overlap.height > 0
}

///|
fn Pagination::anchor_slot(
  self : Pagination,
  ordinal : Int32,
  original : Border,
  allow_overlap : Bool,
) -> (Int32, Double, Double) raise @failure.Failure {
  let count = self.columns.count
  let prior = self.anchoredDrawings.get(ordinal / count).unwrap_or([])
  let setup = self.sheet_setup(ordinal / count)
  if !prior.any(item => item.blocks(original, allow_overlap)) &&
    (
      allow_overlap ||
      (
        original.x >= 0 &&
        original.x + original.width <= setup.width &&
        original.y >= 0 &&
        original.y + original.height <= setup.height
      )
    ) {
    return (ordinal, 0, 0)
  }
  let limit = (ordinal + 257 * count).min(1024 * count)
  for index in ordinal..<limit {
    let sheet = index / count
    let frame = self.page_at(index)
    let setup = self.sheet_setup(sheet)
    let full_width = original.width > frame.width - frame.left - frame.right
    if full_width && index != ordinal && index % count != 0 {
      continue
    }
    let (left, right) = if full_width {
      (setup.left, setup.width - setup.right)
    } else {
      (frame.left, frame.width - frame.right)
    }
    if right - left < original.width {
      continue
    }
    let x = if index == ordinal {
      original.x.max(left).min(right - original.width)
    } else {
      left
    }
    let mut y = if index == ordinal {
      original.y.max(frame.top)
    } else {
      frame.top
    }
    let obstacles = self.anchoredDrawings.get(sheet).unwrap_or([])
    for _ in 0..<=obstacles.length() {
      if y + original.height > frame.height - frame.bottom {
        break
      }
      let rect = { ..original, x, y, }
      let floor = obstacles.fold(init=y, (floor, item) => {
        if item.blocks(rect, allow_overlap) {
          floor.max(item.bounds.y + item.bounds.height)
        } else {
          floor
        }
      })
      if floor <= y {
        return (index, x - original.x, y - original.y)
      }
      y = floor
    }
  }
  @failure.reject(
    "layout-overflow", "No available page area for nonoverlapping drawing",
  )
}

///|
fn Pagination::place_anchor(
  self : Pagination,
  line : Line,
  target : Int32,
  image : PlacedDrawingFrame,
  anchor : DrawingAnchor,
) -> Unit raise @failure.Failure {
  if !self.avoidAnchorOverlap {
    if anchor.wrapping != "none" {
      self.update_anchor_wrap(
        WrappingRect::new(
          target / self.columns.count,
          line.paragraph,
          image,
          anchor,
        ),
      )
    }
    line.drawings.push(image)
    return
  }
  let bounds = image.obstacle(anchor)
  let (slot, dx, dy) = self.anchor_slot(target, bounds, anchor.allowOverlap)
  let placed = { ..image, x: image.x + dx, y: image.y + dy, }
  let wrap = if anchor.wrapping == "none" {
    None
  } else {
    Some(
      WrappingRect::new(
        slot / self.columns.count,
        line.paragraph,
        placed,
        anchor,
      ),
    )
  }
  let overflow = if slot == target {
    line.drawings.push(placed)
    None
  } else {
    self.count += 1
    guard self.count <= 32768 else {
      @failure.reject("limit-exceeded", "Line budget exceeded")
    }
    Some({
      ..line,
      x: placed.x,
      y: placed.y,
      text: "",
      start: placed.start,
      end: placed.start + 1,
      width: 0,
      caretOnly: true,
      runs: [],
      marker: [],
      markerImage: None,
      markerText: "",
      bars: [],
      drawings: [placed],
      carets: [],
    })
  }
  self.restore_anchor({
    slot,
    wrap,
    overflow,
    obstacle: {
      bounds: { ..bounds, x: bounds.x + dx, y: bounds.y + dy, },
      allowOverlap: anchor.allowOverlap,
    },
  })
}

///|
fn Pagination::update_anchor_wrap(
  self : Pagination,
  rect : WrappingRect,
) -> Unit {
  for index, prior in self.wrapping {
    if prior.paragraph == rect.paragraph && prior.start == rect.start {
      self.wrapping[index] = rect
      return
    }
  }
  self.wrapping.push(rect)
}

///|
fn Pagination::finish_anchor_overflow(self : Pagination) -> Unit {
  for slot, lines in self.overflowDrawings {
    while slot >= self.pages.length() {
      let page = self.page_at(self.pages.length())
      self.pages.push({
        width: page.width,
        height: page.height,
        lines: [],
        borders: [],
        fills: [],
        cellAreas: [],
        pageBorders: [],
      })
      self.page = page
      self.y = page.top
      self.after = 0
      self.gap = 0
    }
    self.pages[slot].lines.append(lines)
  }
}
