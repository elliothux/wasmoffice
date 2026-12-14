///|
priv struct PointDependents {
  positions : Map[(Int32, Address), Int32]
  parents : Map[(Int32, Address), Array[Int32]]
}

///|
fn Expression::supports_point_recalculation(self : Expression) -> Bool {
  match self {
    Constant(_) | Reference(_, _, None) => true
    Unary("#", _) => false
    Unary(_, value) => value.supports_point_recalculation()
    Binary(_, left, right) =>
      left.supports_point_recalculation() &&
      right.supports_point_recalculation()
    _ => false
  }
}

///|
fn Range::point(self : Range) -> Address? {
  if self.top == self.bottom && self.left == self.right {
    Some({ row: self.top, column: self.left, })
  } else {
    None
  }
}

///|
fn Calculation::point_dependents(self : Calculation) -> PointDependents? {
  guard !self.manual &&
    self.circular_cells.is_empty() &&
    self.uncomputed.is_empty() &&
    self.hyperlinks.is_empty() &&
    self.expressions
    .values()
    .all(expression => expression.supports_point_recalculation()) else {
    return None
  }
  let positions = Map([])
  let parents : Map[(Int32, Address), Array[Int32]] = Map([])
  for index, key in self.order {
    positions[key] = index
    for dependency in self.dependencies[key] {
      guard dependency.range.point() is Some(address) else { return None }
      let dependency = (dependency.sheet, address)
      if parents.get(dependency) is Some(items) {
        items.push(index)
      } else {
        parents[dependency] = [index]
      }
    }
  }
  Some({ positions, parents, })
}

///|
fn Calculation::calculate_points(
  self : Calculation,
  graph : PointDependents,
  sheets : Array[Sheet],
  changed : Array[(Int32, Address)],
  work : FormulaWork,
) -> Calculation raise @failure.Failure {
  let affected : Array[Int32] = []
  let seen : Set[Int32] = Set([])
  fn mark(index : Int32) -> Unit {
    if !seen.contains(index) {
      seen.insert(index)
      affected.push(index)
    }
  }
  for key in changed {
    if graph.positions.get(key) is Some(index) {
      mark(index)
    }
    graph.parents.get(key).unwrap_or([]).each(mark)
  }
  let mut i = 0
  while i < affected.length() {
    let key = self.order[affected[i]]
    graph.parents.get(key).unwrap_or([]).each(mark)
    i += 1
  }
  affected.sort()
  let values = if affected.is_empty() {
    self.values
  } else {
    self.values.copy()
  }
  let changed_values = []
  for index in affected {
    let key = self.order[index]
    // A single-address check spends one unit for the first matching point.
    work.spend()
    work.origin = key.1
    let value = formula_result(
      self.expressions[key].evaluate(sheets, key.0, values, work, 0),
    )
    if value != self.values[key] {
      values[key] = value
      changed_values.push(key)
    }
  }
  { ..self, values, changed_values, }
}
