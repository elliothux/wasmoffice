///|
#derive(Eq, ToJson)
priv struct IterationSettings {
  iterate : Bool
  maxIterations : Int32
  maxChange : Double
}

///|
fn IterationSettings::default() -> IterationSettings {
  { iterate: false, maxIterations: 100, maxChange: 0.001, }
}

///|
fn IterationSettings::valid(self : IterationSettings) -> Bool {
  self.maxIterations >= 1 &&
  self.maxIterations <= 1000 &&
  self.maxChange > 0 &&
  !self.maxChange.is_inf() &&
  !self.maxChange.is_nan()
}

///|
fn IterationSettings::read(
  workbook : @xml.Document,
) -> IterationSettings raise @failure.Failure {
  let tree = Tree::new(workbook)
  guard tree.one(tree.root("workbook").id, "calcPr") is Some(node) else {
    return IterationSettings::default()
  }
  let result = {
    iterate: flag(node, "iterate"),
    maxIterations: node
    .attribute("iterateCount")
    .map(value => natural(value, 1000))
    .unwrap_or(100),
    maxChange: node.attribute("iterateDelta").map(number).unwrap_or(0.001),
  }
  guard result.valid() else {
    @failure.reject("malformed-xlsx", "Invalid workbook iteration settings")
  }
  result
}

///|
priv struct FormulaComponents {
  index : Map[(Int32, Address), Int32]
  low : Map[(Int32, Address), Int32]
  active : Set[(Int32, Address)]
  stack : Array[(Int32, Address)]
}

///|
fn FormulaComponents::visit(
  self : FormulaComponents,
  calculation : Calculation,
  key : (Int32, Address),
  formulas : Map[Int32, Array[(Address, Int32)]],
  work : FormulaWork,
  depth : Int32,
) -> Unit raise @failure.Failure {
  work.spend()
  guard depth <= 256 else {
    @failure.reject("limit-exceeded", "Formula dependency depth exceeded")
  }
  let index = self.index.length()
  self.index[key] = index
  self.low[key] = index
  self.active.insert(key)
  self.stack.push(key)
  let mut self_edge = false
  for dependency in calculation.graph_dependencies(key) {
    for address in dependency.formulas(formulas, work) {
      let next = (dependency.sheet, address)
      self_edge = self_edge || next == key
      if !self.index.contains(next) {
        self.visit(calculation, next, formulas, work, depth + 1)
        self.low[key] = self.low[key].min(self.low[next])
      } else if self.active.contains(next) {
        self.low[key] = self.low[key].min(self.index[next])
      }
      if calculation.uncomputed.contains(next) &&
        !calculation.uncomputed.contains(key) {
        calculation.uncomputed[key] = "Uncalculated dependency: " +
          address.name()
      }
    }
  }
  if self.low[key] != index {
    return
  }
  let component = []
  for ;; {
    let next = self.stack.pop().unwrap()
    self.active.remove(next)
    component.push(next)
    if next == key {
      break
    }
  }
  component.sort_by((a, b) => {
    (a.0, a.1.row, a.1.column).compare((b.0, b.1.row, b.1.column))
  })
  calculation.order.append(component)
  if component.length() > 1 || self_edge {
    calculation.components[component[0]] = component
    let blocked = component.any(cell => calculation.uncomputed.contains(cell))
    for cell in component {
      calculation.circular_cells.insert(cell)
      if blocked && !calculation.uncomputed.contains(cell) {
        calculation.uncomputed[cell] = "Uncalculated circular formula dependency"
      }
    }
  }
}

///|
fn Calculation::order_iterative(
  self : Calculation,
  formulas : Map[Int32, Array[(Address, Int32)]],
  work : FormulaWork,
) -> Unit raise @failure.Failure {
  let graph = FormulaComponents::{
    index: Map([]),
    low: Map([]),
    active: Set([]),
    stack: [],
  }
  for key in self.sources.keys() {
    if !graph.index.contains(key) {
      graph.visit(self, key, formulas, work, 0)
    }
  }
}

///|
fn Calculation::evaluate_component(
  self : Calculation,
  component : Array[(Int32, Address)],
  sheets : Array[Sheet],
  previous : Calculation?,
  invalid : FormulaChanges,
  work : FormulaWork,
  force : Bool,
) -> Unit raise @failure.Failure {
  let affected = component.any(key => {
    let (sheet, address) = key
    self
    .graph_dependencies(key)
    .any(dependency => {
      invalid.intersects(dependency.sheet, dependency.range, work)
    }) ||
    invalid.intersects(sheet, address.singleton(), work) ||
    previous.bind(p => p.sources.get(key)) != self.sources.get(key)
  })
  for (sheet, address) as key in component {
    work.spend()
    let cached = previous
      .bind(p => p.values.get(key))
      .unwrap_or(sheets[sheet].cells[address.name()].value)
    self.values[key] = formula_result(cached)
  }
  let hold_manual = self.manual &&
    previous
    .map(before => {
      component.all(key => before.sources.get(key) == self.sources.get(key))
    })
    .unwrap_or(true)
  if !force &&
    (
      hold_manual ||
      (
        previous is None &&
        component.all(key => sheets[key.0].cells[key.1.name()].value != Blank) &&
        !component.any(key => invalid.intersects(key.0, key.1.singleton(), work))
      ) ||
      (previous is Some(_) && !affected)
    ) {
    if previous is Some(before) &&
      before.components.get(component[0]) == Some(component) &&
      before.iteration_exhausted.contains(component[0]) {
      self.iteration_exhausted.insert(component[0])
    }
    return
  }
  guard component.all(key => !self.uncomputed.contains(key)) else {
    @failure.reject(
      "unsupported-formula", "Cannot iterate a circular component with unavailable formulas",
    )
  }
  if work.names.scratch.udf_registry is Some(reg) &&
    component.any(key => self.expressions[key].contains_any_udf(reg)) {
    @failure.reject(
      "circular-reference", "External UDF cannot participate in a circular dependency",
    )
  }
  let mut converged = false
  for _ in 0..<self.iteration.maxIterations {
    let mut close = true
    for (sheet, address) as key in component {
      work.origin = address
      let before = self.values[key]
      let value = formula_result(
        self.expressions[key].evaluate(sheets, sheet, self.values, work, 0),
      )
      self.values[key] = value
      close = close &&
        (match (before, value) {
          (Number(a), Number(b)) => (a - b).abs() <= self.iteration.maxChange
          _ => before == value
        })
    }
    if close {
      converged = true
      break
    }
  }
  if !converged {
    self.iteration_exhausted.insert(component[0])
  }
  for (sheet, address) as key in component {
    if self.values.get(key) != previous.bind(p => p.values.get(key)) {
      self.changed_values.push(key)
      invalid.add_cell(sheet, address.row, address.column)
    }
  }
}

///|
/// Set workbook-wide circular calculation options and recalculate atomically.
pub fn Session::set_iteration(
  self : Session,
  revision : Int32,
  iterate : Bool,
  max_iterations : Int32,
  max_change : Double,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard self.read_only.is_empty() else {
    @failure.reject("protected-content", self.read_only)
  }
  let settings = {
    iterate,
    maxIterations: max_iterations,
    maxChange: max_change,
  }
  guard settings.valid() else {
    @failure.reject(
      "invalid-operation", "Iterations must be 1–1000 and maximum change must be finite and positive",
    )
  }
  if settings == IterationSettings::read(self.workbook) {
    return self.query()
  }
  let tree = Tree::new(self.workbook)
  let root = tree.root("workbook")
  let iterate_flag = if iterate { "1" } else { "0" }
  let changes : Array[@xml.SourceChange] = if tree.one(root.id, "calcPr")
    is Some(node) {
    metadata_changes(node, [
      ("iterate", iterate_flag),
      ("iterateCount", max_iterations.to_string()),
      ("iterateDelta", max_change.to_string()),
    ])
  } else {
    let prefix = root.qualified[:root.qualified.length() - 8].to_owned()
    let content = "<\{prefix}calcPr iterate=\"\{iterate_flag}\" iterateCount=\"\{max_iterations}\" iterateDelta=\"\{max_change}\"/>"
    if tree.children
      .get(root.id)
      .unwrap_or([])
      .iter()
      .find_first(node => {
        [
          "oleSize", "customWorkbookViews", "pivotCaches", "smartTagPr", "smartTagTypes",
          "webPublishing", "fileRecoveryPr", "webPublishObjects", "extLst",
        ].contains(node.name)
      })
      is Some(next) {
      [
        {
          node: root.id,
          offset: next.start - root.start,
          length: 0,
          xml: content,
        },
      ]
    } else {
      [insertion(root, content)]
    }
  }
  let (workbook, edit) = self.workbook.edit_source(changes)
  let sheets = self.sheets.copy()
  let calculation = self.calculate(
    sheets,
    self.calculation,
    [],
    workbook,
    force=true,
  )
  let edits = [(self.main, edit)]
  edits.append(self.cache_edits(sheets, calculation))
  self.commit(
    sheets,
    workbook,
    calculation,
    edits,
    self.selection,
    preserve_selection=true,
  )
  self.query()
}
