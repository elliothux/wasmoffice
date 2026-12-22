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
fn Session::selected_area_endpoints(
  self : Session,
) -> Array[QuerySelectionEndpoint] raise @failure.Failure {
  let endpoints : Array[QuerySelectionEndpoint] = []
  for index, area in self.prior_areas {
    let (anchor, focus) = if index < self.prior_endpoints.length() {
      self.prior_endpoints[index]
    } else {
      (
        ({ row: area.top, column: area.left, } : Address),
        ({ row: area.bottom, column: area.right, } : Address),
      )
    }
    endpoints.push({ anchor: anchor.name(), focus: focus.name(), })
  }
  endpoints.push({ anchor: self.anchor.name(), focus: self.focus.name(), })
  endpoints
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
fn Session::select_exact(
  self : Session,
  revision : Int32,
  sheet : String,
  raw_areas : Array[String],
  exact_anchor : String?,
  exact_focus : String?,
  exact_endpoints : Array[(String, String)]?,
) -> Json raise @failure.Failure {
  guard !raw_areas.is_empty() else {
    @failure.reject("invalid-address", "exactAreas must be non-empty")
  }
  guard raw_areas.length() <= 256 else {
    @failure.reject("limit-exceeded", "Selection exceeds 256 areas")
  }
  guard exact_anchor is Some(anchor_text) && exact_focus is Some(focus_text) else {
    @failure.reject(
      "invalid-address", "exactAreas requires exactAnchor and exactFocus",
    )
  }
  let areas : Array[Range] = []
  let mut max_bottom = 1
  for text in raw_areas {
    let parsed = Range::parse(text)
    if parsed.bottom > max_bottom {
      max_bottom = parsed.bottom
    }
    areas.push(parsed)
  }
  let anchor = Address::parse(anchor_text)
  let focus = Address::parse(focus_text)
  self.pump_rows(Some(max_bottom))
  self.check_revision(revision, complete=false)
  let index = self.sheet_index(sheet)
  let target_sheet = self.sheets[index]
  guard target_sheet.state == "visible" else {
    @failure.reject(
      "invalid-sheet", "Show a hidden worksheet before selecting it",
    )
  }
  let row_limit = target_sheet.dimensions.rows.limit
  let col_limit = target_sheet.dimensions.columns.limit
  for area in areas {
    guard area.top >= 1 &&
      area.bottom <= row_limit &&
      area.left >= 1 &&
      area.right <= col_limit else {
      @failure.reject(
        "invalid-address", "Selection area exceeds worksheet bounds",
      )
    }
  }
  let active_index = areas.length() - 1
  let active_area = areas[active_index]
  guard anchor.row >= 1 &&
    anchor.row <= row_limit &&
    anchor.column >= 1 &&
    anchor.column <= col_limit &&
    focus.row >= 1 &&
    focus.row <= row_limit &&
    focus.column >= 1 &&
    focus.column <= col_limit &&
    active_area.contains(anchor) &&
    active_area.contains(focus) else {
    @failure.reject(
      "invalid-address", "exactAnchor and exactFocus must lie inside the active area",
    )
  }
  let prior_areas = areas[0:active_index].to_owned()
  let prior_endpoints = match exact_endpoints {
    Some(items) => {
      guard items.length() == areas.length() else {
        @failure.reject(
          "invalid-address", "exactEndpoints length must match exactAreas",
        )
      }
      let parsed_prior : Array[(Address, Address)] = []
      for i, item in items {
        let ep_anchor = Address::parse(item.0)
        let ep_focus = Address::parse(item.1)
        let area = areas[i]
        guard ep_anchor.row >= 1 &&
          ep_anchor.row <= row_limit &&
          ep_anchor.column >= 1 &&
          ep_anchor.column <= col_limit &&
          ep_focus.row >= 1 &&
          ep_focus.row <= row_limit &&
          ep_focus.column >= 1 &&
          ep_focus.column <= col_limit &&
          area.contains(ep_anchor) &&
          area.contains(ep_focus) else {
          @failure.reject(
            "invalid-address", "exactEndpoints must lie inside their corresponding exactAreas",
          )
        }
        if i == active_index {
          guard ep_anchor == anchor && ep_focus == focus else {
            @failure.reject(
              "invalid-address", "Last exactEndpoints entry must match exactAnchor and exactFocus",
            )
          }
        } else {
          parsed_prior.push((ep_anchor, ep_focus))
        }
      }
      parsed_prior
    }
    None =>
      prior_areas.map(area => {
        (
          ({ row: area.top, column: area.left, } : Address),
          ({ row: area.bottom, column: area.right, } : Address),
        )
      })
  }
  let next : SelectionSnapshot = {
    active: (sheet, active_area),
    prior_areas,
    prior_endpoints,
    anchor,
    focus,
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
pub fn Session::select(
  self : Session,
  revision : Int32,
  sheet : String,
  range : String,
  extend_selection~ : Bool = false,
  append_selection~ : Bool = false,
  exact_areas? : Array[String],
  exact_anchor? : String,
  exact_focus? : String,
  exact_endpoints? : Array[(String, String)],
) -> Json raise @failure.Failure {
  self.check()
  guard revision == self.revision else {
    @failure.reject("revision-conflict", "Workbook revision changed")
  }
  match exact_areas {
    Some(areas) => {
      guard !extend_selection && !append_selection else {
        @failure.reject(
          "invalid-operation", "exactAreas cannot be combined with extend or append",
        )
      }
      return self.select_exact(
        revision, sheet, areas, exact_anchor, exact_focus, exact_endpoints,
      )
    }
    None =>
      if exact_anchor is Some(_) ||
        exact_focus is Some(_) ||
        exact_endpoints is Some(_) {
        @failure.reject(
          "invalid-operation", "exactAnchor, exactFocus, and exactEndpoints require exactAreas",
        )
      }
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
  self.check_revision(revision, complete=false)
  let sheet_idx = self.sheet_index(self.selection.0)
  let sheet = self.sheets[sheet_idx]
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
  let mut value = if horizontal {
    focus.column.max(1).min(sheet.dimensions.columns.limit)
  } else {
    focus.row.max(1).min(sheet.dimensions.rows.limit)
  }
  let skip_hidden = (axis : Axis, start : Int32) => {
    let mut cur = start
    while axis.size(cur) == 0 {
      let next = if axis.spans
        .iter()
        .find_first(span => {
          span.first <= cur && cur <= span.last && span.size == 0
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
          (if step > 0 { span.first > cur } else { span.last < cur })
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
        cur + step
      }
      if next < 1 || next > axis.limit {
        return None
      }
      cur = next
    }
    Some(cur)
  }
  if horizontal {
    guard skip_hidden(sheet.dimensions.columns, value) is Some(next) else {
      return self.query()
    }
    value = next
  } else {
    let current_window_version = match self.row_blocks {
      Some(blocks) if blocks.part == sheet.id => blocks.window_version
      _ => 0
    }
    let matching_grid = match self.grid {
      Some(grid) if grid.revision == self.revision &&
        grid.window_version == current_window_version &&
        grid.sheet == sheet.id => Some(grid)
      _ => None
    }
    let mut row_axis = match matching_grid {
      Some(grid) => grid.dimensions.rows
      None => sheet.dimensions.rows
    }
    if self.row_blocks is Some(blocks) &&
      blocks.part == sheet.id &&
      blocks.zero_height {
      row_axis = dimensions_with_axis_spans(
          { ..sheet.dimensions, rows: row_axis, },
          blocks.visible_row_spans,
        ).rows
    }
    let sparse = self.is_sparse_sheet(sheet.id)
    let mut found = false
    for _probe in 0..<64 {
      guard skip_hidden(row_axis, value) is Some(next) else {
        return self.query()
      }
      value = next
      if !sparse ||
        self.sparse_range_resident(sheet.id, {
          top: value,
          bottom: value,
          left: 1,
          right: 1,
        }) ||
        (matching_grid is Some(g) && g.visible_cells.any(a => a.row == value)) {
        found = true
        break
      }
      let probe_range : Range = if step > 0 {
        {
          top: value,
          bottom: (value + 63).min(row_axis.limit),
          left: 1,
          right: 1,
        }
      } else {
        { top: (value - 63).max(1), bottom: value, left: 1, right: 1, }
      }
      let raw = self.read_sparse_rect_raw(
        sheet_idx,
        probe_range,
        max_cells=1,
        wanted_coords=Some(Set([])),
        collect_row_meta=true,
        cache_tag=8,
      )
      if raw.hidden_rows.contains(value) {
        let hidden_map : Map[Int32, Double] = Map([])
        for r in raw.hidden_rows {
          hidden_map[r] = 0.0
        }
        row_axis = dimensions_with_row_heights(
            { ..sheet.dimensions, rows: row_axis, },
            hidden_map,
          ).rows
        continue
      }
      found = true
      break
    }
    if !found && row_axis.size(value) == 0 {
      @failure.reject(
        "limit-exceeded", "Navigation skipped too many non-resident hidden rows",
      )
    }
  }
  focus = if horizontal {
    { ..focus, column: value, }
  } else {
    { ..focus, row: value, }
  }
  self.select(revision, sheet.id, focus.name(), extend_selection~)
}
