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
