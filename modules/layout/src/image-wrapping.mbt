///|
#derive(ToJson, Eq)
priv struct WrappingRect {
  page : Int32
  paragraph : Int32
  start : Int32
  left : Double
  top : Double
  right : Double
  bottom : Double
  wrapping : String
  side : String
  contour : Array[(Double, Double)]
  distance : CellMargins
}

///|
fn Pagination::update_frame_wrap(
  self : Pagination,
  rect : WrappingRect,
) -> Unit {
  self.frameWrapping.push(rect)
  if self.wrapping.search_by(prior => {
      prior.page == rect.page &&
      prior.paragraph == rect.paragraph &&
      prior.start == rect.start
    })
    is Some(index) {
    self.wrapping[index] = rect
  } else {
    self.wrapping.push(rect)
  }
}

///|
fn WrappingRect::new(
  page : Int32,
  paragraph : Int32,
  image : PlacedDrawingFrame,
  anchor : DrawingAnchor,
) -> WrappingRect {
  let contour = anchor.polygon.map(p => p.placed(image)).unwrap_or([])
  let (left, top, right, bottom) = if contour.is_empty() {
    let (left, top, right, bottom) = image.effectExtent
    (
      image.x - left,
      image.y - top,
      image.x + image.width + right,
      image.y + image.height + bottom,
    )
  } else {
    let (x, y) = contour[0]
    contour.fold(init=(x, y, x, y), (bounds, point) => {
      (
        bounds.0.min(point.0),
        bounds.1.min(point.1),
        bounds.2.max(point.0),
        bounds.3.max(point.1),
      )
    })
  }
  {
    page,
    paragraph,
    start: image.start,
    left: left - anchor.distance.left,
    top: top - anchor.distance.top,
    right: right + anchor.distance.right,
    bottom: bottom + anchor.distance.bottom,
    wrapping: anchor.wrapping,
    side: anchor.wrapSide,
    contour,
    distance: anchor.distance,
  }
}

///|
fn wrapping_rects(
  pages : Array[PageFrame],
  columns : Int32,
) -> Array[WrappingRect] {
  let result = []
  for page, frame in pages {
    for line in frame.lines {
      for image in line.drawings {
        if image.anchor is Some(anchor) && anchor.wrapping != "none" {
          result.push(
            WrappingRect::new(page / columns, line.paragraph, image, anchor),
          )
        }
      }
    }
  }
  result.sort_by((a, b) => {
    if a.page != b.page {
      a.page.compare(b.page)
    } else if a.paragraph != b.paragraph {
      a.paragraph.compare(b.paragraph)
    } else {
      a.start.compare(b.start)
    }
  })
  result
}

///|
fn Pagination::wrapping_floor(
  self : Pagination,
  page : Int32,
  y : Double,
  height : Double,
  square~ : Bool = true,
) -> Double {
  let frame = self.page_at(page)
  let mut result = y
  for _ in 0..<=self.wrapping.length() {
    let before = result
    for rect in self.wrapping {
      if (square || !fragmented_wrap(rect.wrapping)) &&
        rect.page == page / self.columns.count &&
        (if fragmented_wrap(rect.wrapping) {
          // Match text wrapping: a boundary contact leaves no width to exclude.
          rect.left.max(frame.left) < rect.right.min(frame.width - frame.right)
        } else {
          rect.left <= frame.width - frame.right && rect.right >= frame.left
        }) &&
        result + height > rect.top + 0.0000001 &&
        result < rect.bottom - 0.0000001 {
        result = rect.bottom
      }
    }
    if result == before {
      break
    }
  }
  result
}

///|
fn Pagination::avoid_wrapping(
  self : Pagination,
  height : Double,
  square~ : Bool = true,
) -> Unit {
  self.y = self.wrapping_floor(self.pages.length() - 1, self.y, height, square~)
}

///|
fn Pagination::detach_wrapping_images(
  self : Pagination,
  line : Line,
  images : Images,
) -> Line raise @failure.Failure {
  let wrapped = line.drawings.filter(image => {
    image.anchor is Some(anchor) && anchor.wrapping != "none"
  })
  if wrapped.is_empty() {
    return line
  }
  for image in wrapped {
    let identity = (line.paragraph, image.start)
    if self.placedWrapping.contains(identity) {
      continue
    }
    // The source anchor stays on its page when exclusion pushes its following text onward.
    self.place(
      {
        ..line,
        text: "",
        start: image.start,
        end: image.start + 1,
        width: 0,
        caretOnly: true,
        runs: [],
        marker: [],
        markerImage: None,
        markerText: "",
        bars: [],
        drawings: [image],
        carets: [
          { offset: image.start, before: image.x, after: image.x, },
          { offset: image.start + 1, before: image.x, after: image.x, },
        ],
      },
      self.page.left,
      self.y,
      images,
    )
    self.placedWrapping[identity] = ()
  }
  {
    ..line,
    drawings: line.drawings.filter(image => {
      image.anchor is None || image.anchor.unwrap().wrapping == "none"
    }),
  }
}
