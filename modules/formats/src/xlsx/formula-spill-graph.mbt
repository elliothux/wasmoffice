///|
fn Calculation::graph_dependencies(
  self : Calculation,
  key : (Int32, Address),
) -> Array[Dependency] {
  if self.spill_edges.get(key) is Some(spills) {
    return self.dependencies[key] + spills
  }
  self.dependencies[key]
}

///|
fn Calculation::order_for_spills(
  self : Calculation,
  formulas : Map[Int32, Array[(Address, Int32)]],
  owners : Map[(Int32, Address), Address],
  work : FormulaWork,
) -> Unit raise @failure.Failure {
  let by_sheet : Map[Int32, Array[(Address, Int32)]] = Map([])
  for (sheet, address), anchor in owners {
    work.spend()
    if address == anchor {
      continue
    }
    if by_sheet.get(sheet) is Some(items) {
      items.push((address, items.length()))
    } else {
      by_sheet[sheet] = [(address, 0)]
    }
  }
  for items in by_sheet.values() {
    items.sort_by((a, b) => (a.0.row, a.0.column).compare((b.0.row, b.0.column)))
  }
  if !by_sheet.is_empty() {
    for key, dependencies in self.dependencies {
      let added : Set[(Int32, Address)] = Set([])
      for dependency in dependencies {
        let shadows = match dependency.range.point() {
          Some(address) => [address]
          None => dependency.formulas(by_sheet, work)
        }
        for address in shadows {
          guard owners.get((dependency.sheet, address)) is Some(anchor) else {
            continue
          }
          if dependency.range.contains(anchor) ||
            added.contains((dependency.sheet, anchor)) {
            continue
          }
          work.spend()
          added.insert((dependency.sheet, anchor))
          let edge : Dependency = {
            sheet: dependency.sheet,
            range: anchor.singleton(),
          }
          if self.spill_edges.get(key) is Some(items) {
            items.push(edge)
          } else {
            self.spill_edges[key] = [edge]
          }
        }
      }
    }
  }
  if self.iteration.iterate {
    self.order_iterative(formulas, work)
  } else {
    let marks = Map([])
    for key in self.sources.keys() {
      self.visit(key, formulas, marks, work, 0)
    }
  }
  self.protect_dependencies(formulas, work)
}

///|
fn Calculation::calculate_spills(
  self : Calculation,
  sheets : Array[Sheet],
  previous : Calculation?,
  changed : Array[(Int32, Range)],
  work : FormulaWork,
  restored_volatile : Map[(Int32, Address), VolatileResult],
  force : Bool,
) -> Calculation raise @failure.Failure {
  let caches = self.spill_cache_owners(previous, changed, work)
  let mut state = self.evaluate_changed(
    sheets,
    previous,
    changed,
    work,
    restored_volatile,
    force,
    cached_spills=caches,
  )
  if work.names.scratch.udf_eval is Some(eval) && !eval.round_calls.is_empty() {
    return state
  }
  let mut hints = previous.map(p => p.spills.arrays).unwrap_or(Map([]))
  if hints.is_empty() && state.spills.arrays.is_empty() {
    return state
  }
  let changes = state.changed_values.copy()
  for _ in 0..<8 {
    let next = state.spills.arrays
    let all_keys = Set::from_array(
      hints.keys().to_array() + next.keys().to_array(),
    )
    let invalid = []
    for (sheet, address) as key in all_keys {
      let a = hints.get(key).map(array => array.footprint(address))
      let b = next.get(key).map(array => array.footprint(address))
      if a != b {
        for range in [a, b] {
          if range is Some(range) {
            invalid.push((sheet, range))
          }
        }
      }
    }
    if invalid.is_empty() {
      return { ..state, changed_values: changes, }
    }
    let formulas : Map[Int32, Array[(Address, Int32)]] = Map([])
    for (index, address) in state.sources.keys() {
      if formulas.get(index) is Some(items) {
        items.push((address, items.length()))
      } else {
        formulas[index] = [(address, 0)]
      }
    }
    for items in formulas.values() {
      items.sort_by((a, b) => {
        (a.0.row, a.0.column).compare((b.0.row, b.0.column))
      })
    }
    let pass = {
      ..state,
      order: [],
      spills: SpillState::new(),
      spill_edges: Map([]),
      components: Map([]),
      circular_cells: Set([]),
      iteration_exhausted: Set([]),
      guarded_ranges: Map([]),
      changed_values: [],
      values: Map([]),
      hyperlinks: state.hyperlinks.copy(),
      point_dependents: None,
    }
    pass.order_for_spills(formulas, state.spills.owners, work)
    work.names.scratch.spills.clear()
    state = pass.evaluate_changed(
      sheets,
      Some(state),
      invalid,
      work,
      state.volatile_values(sheets),
      false,
      cached_spills=caches,
    )
    changes.append(state.changed_values)
    hints = next
  }
  @failure.reject("limit-exceeded", "Dynamic array shapes did not stabilize")
}
