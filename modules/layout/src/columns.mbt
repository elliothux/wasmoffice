///|
pub const PageColumnCount : Int32 = 12

///|
#derive(ToJson)
pub(all) struct Column {
  width : Double
  gap : Double
}

///|
pub extend Column with ToJson::{to_json}

///|
#derive(ToJson)
pub(all) struct Columns {
  count : Int32
  gap : Double
  separator : Bool
  custom : Array[Column]
}

///|
pub extend Columns with ToJson::{to_json}

///|
pub fn Columns::new(
  count~ : Int32 = 1,
  gap~ : Double = 36,
  separator~ : Bool = false,
  custom~ : Array[Column] = [],
) -> Columns {
  { count, gap, separator, custom, }
}

///|
fn Columns::frame(
  self : Columns,
  page : PageSetup,
  index : Int32,
) -> (Double, Double) {
  let full = page.width - page.left - page.right
  if self.custom.is_empty() {
    let width = (full - self.gap * (self.count - 1).to_double()) /
      self.count.to_double()
    return (page.left + index.to_double() * (width + self.gap), width)
  }
  let left = self.custom[:index]
    .iter()
    .fold(init=page.left, (left, column) => left + column.width + column.gap)
  (
    left,
    if index == self.count - 1 {
      page.width - page.right - left
    } else {
      self.custom[index].width
    },
  )
}

///|
pub fn Columns::width(
  self : Columns,
  page : PageSetup,
) -> Double raise @failure.Failure {
  guard self.count >= 1 &&
    self.count <= PageColumnCount &&
    !self.gap.is_nan() &&
    !self.gap.is_inf() &&
    self.gap >= 0 &&
    self.gap <= 14400 &&
    (self.custom.is_empty() || self.custom.length() == self.count) &&
    self.custom.all(column => {
      !column.width.is_nan() &&
      !column.width.is_inf() &&
      column.width >= 12 &&
      column.width <= 14400 &&
      !column.gap.is_nan() &&
      !column.gap.is_inf() &&
      column.gap >= 0 &&
      column.gap <= 14400 &&
      column.width * 20 == (column.width * 20).round() &&
      column.gap * 20 == (column.gap * 20).round()
    }) else {
    @failure.reject("invalid-style", "Invalid page columns")
  }
  let width = Array::makei(self.count, index => self.frame(page, index).1).fold(
    init=14400.0,
    (width, candidate) => width.min(candidate),
  )
  guard width >= 12 else {
    @failure.reject(
      "layout-overflow", "Columns require at least 12pt of text width",
    )
  }
  width
}

///|
pub fn Columns::width_at(
  self : Columns,
  page : PageSetup,
  x : Double,
) -> Double raise @failure.Failure {
  ignore(self.width(page))
  guard !x.is_nan() && !x.is_inf() else {
    @failure.reject("invalid-position", "Invalid column coordinate")
  }
  for index in 0..<self.count {
    let (left, width) = self.frame(page, index)
    if x >= left &&
      (x < left + width || (index == self.count - 1 && x == left + width)) {
      return width
    }
  }
  @failure.reject("invalid-position", "Position is outside column content")
}

///|
fn Pagination::sheet_break(self : Pagination) -> Unit raise @failure.Failure {
  self.next_page()
  while self.pages.length() % self.columns.count != 1 % self.columns.count {
    self.next_page()
  }
}

///|
fn Pagination::finish_columns(
  self : Pagination,
  notes : Array[Array[Line]],
) -> Unit {
  if self.columns.count == 1 {
    return
  }
  let frames = self.pages.copy()
  self.pages.clear()
  for index, frame in frames {
    if index % self.columns.count == 0 {
      self.pages.push(frame)
    } else {
      let page = self.pages.last().unwrap()
      page.lines.append(frame.lines)
      page.borders.append(frame.borders)
      page.fills.append(frame.fills)
      page.cellAreas.append(frame.cellAreas)
      if self.columns.separator &&
        (
          !frame.lines.is_empty() ||
          !frame.cellAreas.is_empty() ||
          !notes[index].is_empty()
        ) {
        let setup = self.page_at(index)
        page.fills.push({
          x: setup.left -
          (if self.columns.custom.is_empty() {
            self.columns.gap
          } else {
            self.columns.custom[index % self.columns.count - 1].gap
          }) /
          2 -
          0.375,
          y: setup.top,
          width: 0.75,
          height: setup.height - setup.top - setup.bottom,
          color: "000000",
        })
      }
    }
  }
}

///|
fn column_body(
  probe : TextProbe,
  flow : Flow,
  cache : ParagraphCache,
  profile : Map[String, String],
  images : Images,
  setups : Array[PageSetup],
  page_setups : Array[PageSetup],
  previous : PaginationCache?,
  pendingNotes~ : Array[NoteLine] = [],
  endnotes~ : Array[Note]? = None,
  flushFootnotes~ : Bool = true,
  continuation~ : SectionContinuation? = None,
) -> (Pagination, Array[Array[Line]], Int32, Int32, PaginationCache?) raise @failure.Failure {
  let columns = flow.columns
  let note_references = note_references(probe, flow, cache, profile, images)
  ignore(columns.width(flow.page))
  for setup in setups + page_setups {
    ignore(columns.width(setup))
  }
  let inherited_wraps = continuation
    .map(state => wrapping_rects([state.frame], 1))
    .unwrap_or([])
  let mut wraps = !inherited_wraps.is_empty() ||
    flow.tables.any(table => table.position is Some(_))
  let mut avoid_overlap = continuation
    .map(state => {
      !state.empty &&
      state.frame.lines.any(line => {
        line.drawings.any(image => {
          image.anchor is Some(anchor) && !anchor.allowOverlap
        })
      })
    })
    .unwrap_or(false) ||
    flow.tables.any(table => table.position is Some({ allowOverlap: false, .. }))
  for paragraph in flow.paragraphs {
    wraps = wraps || paragraph.frame is Some(_)
    for span in paragraph.spans {
      if span.drawing is Some({ anchor: Some(anchor), .. }) {
        wraps = wraps || anchor.wrapping != "none"
        avoid_overlap = avoid_overlap || !anchor.allowOverlap
      }
    }
    if wraps && avoid_overlap {
      break
    }
  }
  let run = fn(balance : (Int32, Double)?) raise @failure.Failure {
    let mut wrapping = if wraps {
      previous
      .map(old => {
        let pages = old.pages.copy()
        for placement in old.anchors {
          if placement.overflow is Some(line) {
            while placement.slot >= pages.length() {
              pages.push(table_decoration(0, 0))
            }
            let frame = pages[placement.slot]
            pages[placement.slot] = { ..frame, lines: [..frame.lines, line], }
          }
        }
        wrapping_rects(pages, columns.count)
      })
      .unwrap_or(inherited_wraps)
    } else {
      []
    }
    for _ in 0..<8 {
      let pagination = Pagination::new(
        setups[0],
        setups~,
        pageSetups=page_setups,
        columns~,
        balance~,
        anchorPage=Some(flow.page),
        wrapping=wrapping.copy(),
        avoidAnchorOverlap=avoid_overlap,
        noteReferences=note_references,
        noteReflow=Some((pending, page) => {
          reflow_notes(probe, flow, pending, page, cache, profile, images)
        }),
        pendingNotes~,
        continuation~,
      )
      if !pendingNotes.is_empty() {
        let pending = reflow_notes(
          probe,
          flow,
          pendingNotes,
          pagination.page,
          cache,
          profile,
          images,
        )
        pagination.notePending.clear()
        pagination.notePending.append(pending)
      }
      let (reflowed, reused, next) = pagination.body(
        probe,
        { ..flow, page: pagination.page, },
        cache,
        profile,
        images,
        previous,
      )
      pagination.finish_floating_tables()
      let notes = pagination.finish_notes(
        flow,
        cache,
        probe,
        profile,
        images,
        endnotes~,
        flushFootnotes~,
      )
      pagination.finish_anchor_overflow()
      while notes.length() < pagination.pages.length() {
        notes.push([])
      }
      if !wraps {
        return (pagination, notes, reflowed, reused, next)
      }
      let current = wrapping_rects(pagination.pages, columns.count) +
        pagination.frameWrapping
      if current == wrapping {
        return (pagination, notes, reflowed, reused, next)
      }
      wrapping = current
    }
    @failure.reject(
      "layout-overflow", "Floating image wrapping did not converge within eight passes",
    )
  }
  let initial = run(None)
  if columns.count == 1 {
    return initial
  }
  let last = (initial.0.pages.length() - 1) / columns.count
  let pending_units = initial.0.notePending[initial.0.noteCursor:]
    .iter()
    .fold(init=0, (sum, item) => sum + item.line.end - item.line.start)
  let setup = initial.0.page_at(last * columns.count)
  let mut low = 1
  let mut high = ((setup.height - setup.top - setup.bottom) * 20)
    .ceil()
    .to_int()
  let mut best = initial
  for _ in 0..<20 {
    if low >= high {
      break
    }
    let middle = low + (high - low) / 2
    let trial = try run(Some((last, middle.to_double() / 20))) catch {
      @failure.Failure(code="layout-overflow", ..) => None
      error => raise error
    } noraise {
      value => Some(value)
    }
    if trial is Some(value) &&
      value.0.pages.length() <= (last + 1) * columns.count &&
      value.0.notePending[value.0.noteCursor:]
      .iter()
      .fold(init=0, (sum, item) => sum + item.line.end - item.line.start) <=
      pending_units {
      best = value
      high = middle
    } else {
      low = middle + 1
    }
  }
  let (pagination, notes, reflowed, reused, next) = best
  let reused = if reflowed == 0 {
    (pagination.pages.length() + columns.count - 1) / columns.count
  } else {
    reused / columns.count
  }
  (
    pagination,
    notes,
    (pagination.pages.length() + columns.count - 1) / columns.count - reused,
    reused,
    next,
  )
}
