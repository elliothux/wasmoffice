///|
priv struct SelectionSnapshot {
  active : (String, Range)
  prior_areas : Array[Range]
  prior_endpoints : Array[(Address, Address)]
  anchor : Address
  focus : Address
}

///|
fn Session::selected_areas(self : Session) -> Array[Range] {
  self.prior_areas + [self.selection.1]
}

///|
fn Session::require_single_area(self : Session) -> Unit raise @failure.Failure {
  guard self.prior_areas.is_empty() else {
    @failure.reject(
      "invalid-operation", "Select one contiguous range for this operation",
    )
  }
}

///|
fn Session::selection_snapshot(self : Session) -> SelectionSnapshot {
  {
    active: self.selection,
    prior_areas: self.prior_areas,
    prior_endpoints: self.prior_endpoints,
    anchor: self.anchor,
    focus: self.focus,
  }
}

///|
fn Session::restore_selection(
  self : Session,
  selection : SelectionSnapshot,
) -> Unit {
  self.selection = selection.active
  self.prior_areas = selection.prior_areas
  self.prior_endpoints = selection.prior_endpoints
  self.anchor = selection.anchor
  self.focus = selection.focus
}

///|
fn SelectionSnapshot::history_bytes(self : SelectionSnapshot) -> Int64 {
  32L +
  2L * self.active.0.length().to_int64() +
  32L * self.prior_areas.length().to_int64()
}

///|
fn Session::selection_after_edit(
  self : Session,
  after : (String, Range),
  preserve : Bool,
) -> SelectionSnapshot {
  if after == self.selection {
    let snapshot = self.selection_snapshot()
    if preserve {
      return snapshot
    }
    return { ..snapshot, prior_areas: [], prior_endpoints: [], }
  }
  {
    active: after,
    prior_areas: [],
    prior_endpoints: [],
    anchor: { row: after.1.top, column: after.1.left, },
    focus: { row: after.1.bottom, column: after.1.right, },
  }
}

///|
fn selection_endpoints(
  text : String,
) -> (Address, Address) raise @failure.Failure {
  let parts = text.split(":").collect()
  guard parts.length() == 1 || parts.length() == 2 else {
    @failure.reject("invalid-address", "Expected one rectangular range")
  }
  let anchor = Address::parse(parts[0].to_owned())
  let focus = if parts.length() == 1 {
    anchor
  } else {
    Address::parse(parts[1].to_owned())
  }
  (anchor, focus)
}

///|
fn SelectionSnapshot::without_prior(
  self : SelectionSnapshot,
  index : Int32,
) -> SelectionSnapshot {
  let prior_areas = self.prior_areas.copy()
  let prior_endpoints = self.prior_endpoints.copy()
  ignore(prior_areas.remove(index))
  ignore(prior_endpoints.remove(index))
  { ..self, prior_areas, prior_endpoints, }
}

///|
fn SelectionSnapshot::area_under(
  self : SelectionSnapshot,
  point : Address,
) -> Int32? {
  let active_index = self.prior_areas.length()
  if self.active.1.contains(point) {
    return Some(active_index)
  }
  // When several older areas overlap, remove only the newest one under the click.
  for index = active_index - 1; index >= 0; index = index - 1 {
    if self.prior_areas[index].contains(point) {
      return Some(index)
    }
  }
  None
}

///|
fn SelectionSnapshot::toggle(
  self : SelectionSnapshot,
  next : SelectionSnapshot,
  point : Address?,
) -> SelectionSnapshot {
  let area = next.active.1
  let active_index = self.prior_areas.length()
  let exact = if area == self.active.1 {
    Some(active_index)
  } else {
    self.prior_areas.search_by(prior => prior == area)
  }
  let remove = if exact is Some(_) {
    exact
  } else if point is Some(point) {
    self.area_under(point)
  } else {
    None
  }
  match remove {
    None =>
      {
        ..next,
        prior_areas: self.prior_areas + [self.active.1],
        prior_endpoints: self.prior_endpoints + [(self.anchor, self.focus)],
      }
    Some(index) if index < active_index => self.without_prior(index)
    Some(_) if active_index > 0 => {
      let last = active_index - 1
      let (anchor, focus) = self.prior_endpoints[last]
      {
        ..self.without_prior(last),
        active: (self.active.0, self.prior_areas[last]),
        anchor,
        focus,
      }
    }
    _ => self
  }
}

///|
fn Sheet::selection_geometry_for(
  self : Sheet,
  grid : Grid,
  area : Range,
) -> SelectionGeometry {
  let first = self.cell_range({ row: area.top, column: area.left, })
  let last = self.cell_range({ row: area.bottom, column: area.right, })
  grid.range_geometry(
    {
      top: first.top,
      left: first.left,
      bottom: last.bottom,
      right: last.right,
    },
    self.frozen,
  )
}

///|
pub fn Session::select(
  self : Session,
  revision : Int32,
  sheet : String,
  range : String,
  extend_selection~ : Bool = false,
  append_selection~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check()
  guard revision == self.revision else {
    @failure.reject("revision-conflict", "Workbook revision changed")
  }
  let parsed = Range::parse(range)
  self.pump_rows(Some(parsed.bottom))
  self.check_revision(revision, complete=false)
  let index = self.sheet_index(sheet)
  guard self.sheets[index].state == "visible" else {
    @failure.reject(
      "invalid-sheet", "Show a hidden worksheet before selecting it",
    )
  }
  let (first, last) = selection_endpoints(range)
  let point = if first == last { Some(first) } else { None }
  let (first, focus) = if point is Some(address) {
    let merged = self.sheets[index].cell_range(address)
    let origin : Address = { row: merged.top, column: merged.left, }
    (origin, origin)
  } else {
    (first, last)
  }
  let anchor = if extend_selection {
    guard self.selection.0 == sheet && point is Some(_) else {
      @failure.reject(
        "invalid-address", "Extend to one cell on the active sheet",
      )
    }
    self.anchor
  } else {
    first
  }
  let mut selected : Range = {
    top: anchor.row.min(focus.row),
    bottom: anchor.row.max(focus.row),
    left: anchor.column.min(focus.column),
    right: anchor.column.max(focus.column),
  }
  if extend_selection {
    let merges = self.sheets[index].merges
    while true {
      let previous = selected
      for merge in merges {
        if selected.intersects(merge) && !selected.covers(merge) {
          selected = {
            top: selected.top.min(merge.top),
            bottom: selected.bottom.max(merge.bottom),
            left: selected.left.min(merge.left),
            right: selected.right.max(merge.right),
          }
        }
      }
      if selected == previous {
        break
      }
    }
  }
  let next : SelectionSnapshot = {
    active: (sheet, selected),
    prior_areas: [],
    prior_endpoints: [],
    anchor,
    focus,
  }
  let next = if extend_selection {
    let previous = self.selection_snapshot()
    let previous = if previous.prior_areas.search_by(area => area == selected)
      is Some(index) {
      previous.without_prior(index)
    } else {
      previous
    }
    {
      ..next,
      prior_areas: previous.prior_areas,
      prior_endpoints: previous.prior_endpoints,
    }
  } else if append_selection && self.selection.0 == sheet {
    self.selection_snapshot().toggle(next, point)
  } else {
    next
  }
  guard next.prior_areas.length() < 256 else {
    @failure.reject("limit-exceeded", "Selection exceeds 256 areas")
  }
  let candidate = {
    ..self,
    selection: next.active,
    prior_areas: next.prior_areas,
    prior_endpoints: next.prior_endpoints,
    anchor: next.anchor,
    focus: next.focus,
    drawing_selection: None,
  }
  let result = candidate.query()
  self.restore_selection(next)
  self.drawing_selection = None
  result
}

///|
pub fn Session::selection_geometry(
  self : Session,
  id : Int32,
) -> SelectionGeometry raise @failure.Failure {
  self.check()
  guard self.grid is Some(grid) &&
    grid.id == id &&
    grid.revision == self.revision &&
    grid.sheet == self.selection.0 else {
    @failure.reject("stale-layout", "Selection requires current grid geometry")
  }
  let sheet = self.sheets[self.sheet_index(grid.sheet)]
  if sheet.is_chart() {
    return { x: 0, y: 0, width: 0, height: 0, rects: [], spillRects: [], }
  }
  let spill_rects = self
    .query_spill(self.sheet_index(sheet.id), self.focus)
    .map(spill => sheet.selection_geometry_for(grid, spill.range).rects)
    .unwrap_or([])
  let active = {
    ..sheet.selection_geometry_for(grid, self.selection.1),
    spillRects: spill_rects,
  }
  if self.prior_areas.is_empty() {
    return active
  }
  let rects : Array[@layout.Border] = []
  for area in self.prior_areas {
    rects.append(sheet.selection_geometry_for(grid, area).rects)
  }
  rects.append(active.rects)
  { ..active, rects, }
}

///|
pub fn Session::navigate(
  self : Session,
  revision : Int32,
  direction : String,
  extend_selection : Bool,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let sheet = self.sheets[self.sheet_index(self.selection.0)]
  let merged = sheet.cell_range(self.focus)
  let mut focus = self.focus
  let mut step = 1
  match direction {
    "left" => {
      focus = { ..focus, column: merged.left - 1, }
      step = -1
    }
    "right" => focus = { ..focus, column: merged.right + 1, }
    "up" => {
      focus = { ..focus, row: merged.top - 1, }
      step = -1
    }
    "down" => focus = { ..focus, row: merged.bottom + 1, }
    "home" => focus = { ..focus, column: 1, }
    _ =>
      @failure.reject("invalid-operation", "Unknown grid navigation direction")
  }
  let horizontal = ["left", "right", "home"].contains(direction)
  let axis = if horizontal {
    sheet.dimensions.columns
  } else {
    sheet.dimensions.rows
  }
  let mut value = (if horizontal { focus.column } else { focus.row })
    .max(1)
    .min(axis.limit)
  while axis.size(value) == 0 {
    let next = if axis.spans
      .iter()
      .find_first(span => {
        span.first <= value && value <= span.last && span.size == 0
      })
      is Some(span) {
      if step > 0 {
        span.last + 1
      } else {
        span.first - 1
      }
    } else if axis.default_size == 0 {
      axis.spans
      .iter()
      .filter(span => {
        span.size > 0 &&
        (if step > 0 { span.first > value } else { span.last < value })
      })
      .map(span => if step > 0 { span.first } else { span.last })
      .fold(init=if step > 0 { axis.limit + 1 } else { 0 }, (a, b) => {
        if step > 0 {
          a.min(b)
        } else {
          a.max(b)
        }
      })
    } else {
      value + step
    }
    if next < 1 || next > axis.limit {
      return self.query()
    }
    value = next
  }
  focus = if horizontal {
    { ..focus, column: value, }
  } else {
    { ..focus, row: value, }
  }
  self.select(revision, sheet.id, focus.name(), extend_selection~)
}
