///|
priv struct GoalSample {
  input : Double
  output : Double
  error : Double
}

///|
fn goal_tolerance(target : Double) -> Double {
  1.0e-8 + target.abs() * 1.0e-10
}

///|
fn goal_sample(
  input : Double,
  evaluate : (Double) -> Double? raise @failure.Failure,
  desired : Double,
) -> GoalSample? raise @failure.Failure {
  guard !input.is_inf() && !input.is_nan() else { return None }
  let output = evaluate(input)
  guard output is Some(output) else { return None }
  let error = output - desired
  guard !error.is_inf() && !error.is_nan() else { return None }
  Some({ input, output, error, })
}

///|
#doc(hidden)
pub struct GoalSearch {
  priv session : Session
  priv revision : Int32
  priv target_key : (Int32, Address)
  priv target : Double
  priv variable : String
  priv evaluate : (Double) -> Double? raise @failure.Failure
  priv initial : GoalSample
  priv mut best : GoalSample
  priv mut previous : GoalSample
  priv mut lower : GoalSample?
  priv mut upper : GoalSample?
  priv mut width : Double
  priv mut iterations : Int32
  priv mut solution : GoalSample?
}

///|
#doc(hidden)
pub fn GoalSearch::step(self : GoalSearch) -> Bool raise @failure.Failure {
  if self.solution is Some(_) {
    return true
  }
  guard self.iterations < 48 else {
    @failure.reject("goal-seek-no-solution", "Goal Seek did not converge")
  }
  self.iterations += 1
  let best = self.best
  let previous = self.previous
  let guess = if self.lower is Some(a) && self.upper is Some(b) {
    let delta = b.input - a.input
    let ratio = a.error / (a.error - b.error)
    if ratio > 0.1 && ratio < 0.9 {
      a.input + ratio * delta
    } else {
      a.input / 2 + b.input / 2
    }
  } else if best.error != previous.error {
    let secant = best.input -
      best.error *
      ((best.input - previous.input) / (best.error - previous.error))
    if !secant.is_inf() &&
      !secant.is_nan() &&
      secant != best.input &&
      secant != previous.input {
      secant
    } else {
      self.initial.input +
      (if self.iterations % 2 == 0 { self.width } else { -self.width })
    }
  } else {
    self.initial.input +
    (if self.iterations % 2 == 0 { -self.width } else { self.width })
  }
  self.width *= 2
  guard goal_sample(guess, self.evaluate, self.target) is Some(sample) else {
    self.previous = best
    return false
  }
  if sample.error.abs() <= goal_tolerance(self.target) {
    self.solution = Some(sample)
    return true
  }
  if self.lower is Some(a) && self.upper is Some(b) {
    if (sample.error < 0) == (a.error < 0) {
      self.lower = Some(sample)
    } else if (sample.error < 0) == (b.error < 0) {
      self.upper = Some(sample)
    }
  } else if (sample.error < 0) != (best.error < 0) {
    if sample.input < best.input {
      self.lower = Some(sample)
      self.upper = Some(best)
    } else {
      self.lower = Some(best)
      self.upper = Some(sample)
    }
  }
  if sample.error.abs() < best.error.abs() {
    self.previous = best
    self.best = sample
  } else {
    self.previous = sample
  }
  false
}

///|
fn goal_dependency_is_volatile(
  calculation : Calculation,
  target : (Int32, Address),
  work : FormulaWork,
) -> Bool raise @failure.Failure {
  let tainted : Set[(Int32, Address)] = Set([])
  let changes = FormulaChanges::new([])
  let volatile_cells = Set::from_array(calculation.volatile_cells)
  for (sheet, address) as key in calculation.order {
    work.spend()
    if volatile_cells.contains(key) ||
      calculation
      .graph_dependencies(key)
      .any(dependency => {
        changes.intersects(dependency.sheet, dependency.range, work)
      }) {
      tainted.insert(key)
      changes.add_cell(sheet, address.row, address.column)
    }
    if key == target {
      return tainted.contains(key)
    }
  }
  false
}

///|
/// Solve a numeric formula by changing one editable input cell. A successful
/// change creates one history entry. Failed trials do not update the workbook.
pub fn Session::goal_seek(
  self : Session,
  revision : Int32,
  sheet : String,
  target_cell : String,
  target_value : Double,
  variable_cell : String,
) -> Json raise @failure.Failure {
  let search = self.begin_goal_seek(
    revision, sheet, target_cell, target_value, variable_cell,
  )
  while !search.step() {

  }
  search.commit()
}

///|
#doc(hidden)
pub fn Session::begin_goal_seek(
  self : Session,
  revision : Int32,
  sheet : String,
  target_cell : String,
  target_value : Double,
  variable_cell : String,
) -> GoalSearch raise @failure.Failure {
  self.check_revision(revision)
  let index = self.sheet_index(sheet)
  let current = self.sheets[index]
  let target = Address::parse(target_cell)
  let variable = Address::parse(variable_cell)
  let variable_cell = variable.name()
  let reason = self.cell_edit_reason(current, variable)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  guard !target_value.is_inf() &&
    !target_value.is_nan() &&
    target != variable &&
    !current.merges.any(range => range.contains(variable)) &&
    current.cells.get(target.name()).bind(cell => cell.formula) is Some(_) &&
    current.cells.get(variable_cell).bind(cell => cell.formula) is None &&
    self.calculation is Some(calculation) else {
    @failure.reject(
      "invalid-operation", "Goal Seek requires a formula cell and a separate editable input cell",
    )
  }
  let initial = match
    current.cells.get(variable_cell).map(cell => cell.value).unwrap_or(Blank) {
    Blank => 0.0
    Number(value) => value
    _ =>
      @failure.reject(
        "invalid-operation", "Goal Seek input must be a number or blank",
      )
  }
  let work = self.formula_work(names=calculation.names)
  let target_key = (index, target)
  let variable_key = (index, variable)
  guard !goal_dependency_is_volatile(calculation, target_key, work) else {
    @failure.reject(
      "invalid-operation", "Goal Seek target depends on a volatile formula",
    )
  }
  let changed = [(index, variable.singleton())]
  let retained = calculation.volatile_values(self.sheets)
  let evaluate = input => {
    work.names.scratch.spills.clear()
    let result = {
      ..calculation,
      manual: false,
      values: Map([(variable_key, Value::Number(input))]),
      spills: SpillState::new(),
      iteration_exhausted: Set([]),
      hyperlinks: calculation.hyperlinks.copy(),
      changed_values: [],
    }.evaluate_changed(
      self.sheets,
      Some(calculation),
      changed,
      work,
      retained,
      false,
    )
    match result.values.get(target_key) {
      Some(Number(value)) => Some(value)
      _ => None
    }
  }
  guard goal_sample(initial, evaluate, target_value) is Some(first) else {
    @failure.reject(
      "invalid-operation", "Goal Seek target formula must return a finite number",
    )
  }
  {
    session: self,
    revision,
    target_key,
    target: target_value,
    variable: variable_cell,
    evaluate,
    initial: first,
    best: first,
    previous: first,
    lower: None,
    upper: None,
    width: first.input.abs().max(1) * 0.01,
    iterations: 0,
    solution: if first.error.abs() <= goal_tolerance(target_value) {
      Some(first)
    } else {
      None
    },
  }
}

///|
#doc(hidden)
pub fn GoalSearch::commit(search : GoalSearch) -> Json raise @failure.Failure {
  let self = search.session
  self.check_revision(search.revision)
  guard search.solution is Some(solution) &&
    self.calculation is Some(calculation) else {
    @failure.reject("invalid-operation", "Goal Seek has no solution to commit")
  }
  let (index, _) = search.target_key
  let iterations = search.iterations
  if iterations > 0 {
    let plan = self.prepare_cells(
      Map([
        (
          index,
          Map([
            (
              search.variable,
              {
                value: Number(solution.input),
                formula: None,
                keep_shared: false,
              },
            ),
          ]),
        ),
      ]),
      force_calculation=calculation.manual,
    )
    guard plan.calculation.values.get(search.target_key)
      is Some(Number(reached)) &&
      (reached - search.target).abs() <= goal_tolerance(search.target) else {
      @failure.reject(
        "goal-seek-no-solution", "Goal Seek solution changed during recalculation",
      )
    }
    self.commit(
      plan.sheets,
      self.workbook,
      plan.calculation,
      plan.edits,
      self.selection,
      parts=plan.parts,
      preserve_selection=true,
      cell_changes=Some(plan.changed),
    )
  }
  {
    "solution": solution.input,
    "reached": solution.output,
    "iterations": iterations,
    "query": self.query(),
  }
}
