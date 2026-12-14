///|
pub const PivotCacheFields : Int32 = 80

///|
#derive(ToJson, Eq)
pub struct PivotCalculatedField {
  field : Int32
  name : String
  formula : String
}

///|
pub extend PivotCalculatedField with ToJson::{to_json}

///|
fn pivot_calculated_fields(
  tree : Tree,
) -> Array[PivotCalculatedField] raise @failure.Failure {
  let fields = tree.all(tree.one(0, "cacheFields").unwrap().id, "cacheField")
  fields
  .mapi((index, node) => {
    if node.attribute("formula") is Some(formula) {
      Some(PivotCalculatedField::{
        field: index,
        name: decode_text(node.attribute("name").unwrap_or("")),
        formula: decode_text(formula),
      })
    } else {
      None
    }
  })
  .filter_map(field => field)
}

///|
fn PivotCache::install_derived(
  self : PivotCache,
  calculated : Array[PivotCalculatedField],
  discrete : Array[PivotDiscreteGroup],
) -> PivotCache raise @failure.Failure {
  guard self.headers.length() + calculated.length() + discrete.length() <=
    PivotCacheFields else {
    @failure.reject("limit-exceeded", "Pivot cache fields exceed budget")
  }
  if calculated.is_empty() && discrete.is_empty() {
    return self
  }
  let derived : Array[(Int32, String, PivotDiscreteGroup?)] = calculated.map(field => {
      (field.field, field.name, None)
    }) +
    discrete.map(group => (group.field, group.name, Some(group)))
  derived.sort_by((a, b) => a.0.compare(b.0))
  let headers = self.headers.copy()
  let items = self.items.copy()
  let styles = self.styles.copy()
  let mut groups = self.groups
  let mut axes = self.axes
  let mut previous = -1
  for (index, name, group) in derived {
    guard index >= self.source_width &&
      index <= headers.length() &&
      previous < index &&
      !name.trim().is_empty() &&
      name.length() <= PivotValueNameUnits &&
      @xml.valid_text(name) &&
      !headers.any(existing => existing.to_upper() == name.to_upper()) else {
      @failure.reject(
        "invalid-operation", "Invalid or duplicate derived pivot field",
      )
    }
    previous = index
    headers.insert(index, name)
    items.insert(index, [])
    styles.insert(index, [])
    let shift = (at : Int32) => if at >= index { at + 1 } else { at }
    groups = Map::from_array(
      groups.iter().map(pair => (shift(pair.0), pair.1)).collect(),
    )
    axes = axes.map((_, fields) => fields.map(shift))
    if group is Some(group) {
      guard group.base < self.source_width else {
        @failure.reject(
          "protected-content", "Discrete pivot source field is unavailable",
        )
      }
      groups[index] = group.build(items[group.base])
    }
  }
  { ..self, headers, items, styles, groups, axes, calculated, }
}

///|
fn pivot_field_symbol(field : Int32) -> String {
  "_PIVOTFIELD_" + field.to_string()
}

///|
fn pivot_calculated_expression(
  source : String,
  headers : Array[String],
) -> Expression raise @failure.Failure {
  let source = source.trim().to_owned()
  let source = if source.has_prefix("=") {
    source[1:].to_owned()
  } else {
    source
  }
  let tokens = formula_tokens(source)
  let names = Map::from_array(
    headers.mapi((field, name) => (name.to_upper(), field)),
  )
  for index, token in tokens {
    tokens[index] = match token {
      Quoted(name, true) =>
        Word(
          names
          .get(name.to_upper())
          .map(pivot_field_symbol)
          .unwrap_or("_PIVOTFIELD_UNKNOWN"),
        )
      Word(name) if !(tokens.get(index + 1) is Some(Operator("("))) =>
        match names.get(name.to_upper()) {
          Some(field) => Word(pivot_field_symbol(field))
          None => token
        }
      _ => token
    }
  }
  let parser = FormulaParser::{ tokens, cursor: 0, }
  let expression = parser.expression(1, 0)
  guard parser.tokens[parser.cursor] is End else {
    @failure.reject(
      "formula-syntax", "Unexpected calculated pivot formula token",
    )
  }
  expression
}

///|
priv struct PivotMeasures {
  values : Array[PivotValue]
  fields : Array[Int32]
  physical : Map[String, Int32]
  formulas : Map[String, Expression]
}

///|
fn PivotCache::measures(
  self : PivotCache,
  settings : PivotSettings,
) -> PivotMeasures raise @failure.Failure {
  let fields = settings.values.map(value => {
    if value.field < self.source_width || self.groups.contains(value.field) {
      value.field
    } else {
      guard self.calculated.any(item => item.field == value.field) else {
        @failure.reject("invalid-operation", "Pivot value field is unavailable")
      }
      -1
    }
  })
  let physical : Map[String, Int32] = Map([])
  let formulas : Map[String, Expression] = Map([])
  if fields.contains(-1) {
    for field in self.calculated {
      let expression = pivot_calculated_expression(field.formula, self.headers) catch {
        @failure.Failure(..) => Constant(Error("#NAME?"))
      }
      formulas[pivot_field_symbol(field.field)] = expression
    }
    for field in 0..<self.source_width {
      let symbol = pivot_field_symbol(field)
      if formulas.values().any(expr => expr.pivot_uses(symbol)) {
        physical[symbol] = fields.length()
        fields.push(field)
      }
    }
  }
  { values: settings.values, fields, physical, formulas, }
}

///|
fn Expression::pivot_uses(self : Expression, symbol : String) -> Bool {
  match self {
    Named(None, name) => name.to_upper() == symbol
    Unary(_, operand) => operand.pivot_uses(symbol)
    Binary(_, left, right) =>
      left.pivot_uses(symbol) || right.pivot_uses(symbol)
    Function(_, args) => args.any(arg => arg.pivot_uses(symbol))
    _ => false
  }
}

///|
fn PivotMeasures::statistics(self : PivotMeasures) -> Array[PivotStatistic] {
  self.fields.map(_ => PivotStatistic::new())
}

///|
fn PivotMeasures::add_record(
  self : PivotMeasures,
  cache : PivotCache,
  stats : Array[PivotStatistic],
  record : Array[Int32],
) -> Unit {
  for at, field in self.fields {
    if field >= 0 && field < cache.source_width {
      stats[at].add(cache.items[field][record[field]])
    } else if field >= cache.source_width {
      match cache.groups.get(field) {
        Some(group) =>
          stats[at].add(group.items[group.indices[record[group.base()]]])
        None => ()
      }
    }
  }
}

///|
priv struct PivotEvaluation {
  measures : PivotMeasures
  stats : Array[PivotStatistic]
  memo : Map[String, Value]
  evaluating : Set[String]
  mut remaining : Int32
}

///|
fn PivotEvaluation::evaluate(
  self : PivotEvaluation,
  expr : Expression,
) -> Value {
  self.remaining -= 1
  if self.remaining < 0 {
    return Error("#NUM!")
  }
  match expr {
    Constant(value) => value
    Named(None, name) => self.field(name.to_upper())
    Unary(op, value) =>
      match numeric_value(self.evaluate(value)) {
        Number(number) =>
          if op == "-" {
            Number(-number)
          } else if op == "%" {
            Number(number / 100)
          } else {
            Number(number)
          }
        value => value
      }
    Binary(op, a, b) => scalar_operator(op, self.evaluate(a), self.evaluate(b))
    Function("IF", args) =>
      match logical_value(self.evaluate(args[0])) {
        Boolean(true) => self.evaluate(args[1])
        Boolean(false) =>
          args.get(2).map(arg => self.evaluate(arg)).unwrap_or(Boolean(false))
        value => value
      }
    Function("IFERROR", args) => {
      let value = self.evaluate(args[0])
      if value is Error(_) {
        self.evaluate(args[1])
      } else {
        value
      }
    }
    Function("ABS", args) =>
      match numeric_value(self.evaluate(args[0])) {
        Number(number) => Number(number.abs())
        value => value
      }
    Function("SUM" | "AVERAGE" | "MIN" | "MAX" | "PRODUCT" as name, args) => {
      let result = PivotStatistic::new()
      for value in args {
        result.add(self.evaluate(value))
      }
      result.value(name.to_lower())
    }
    _ => Error("#NAME?")
  }
}

///|
fn PivotEvaluation::field(self : PivotEvaluation, name : String) -> Value {
  if self.memo.get(name) is Some(value) {
    return value
  }
  if self.measures.physical.get(name) is Some(slot) {
    return match self.stats[slot].value("sum") {
      Blank => Number(0)
      value => value
    }
  }
  guard self.measures.formulas.get(name) is Some(formula) else {
    return Error("#NAME?")
  }
  if self.evaluating.contains(name) {
    return Error("#REF!")
  }
  self.evaluating.insert(name)
  let result = self.evaluate(formula)
  self.evaluating.remove(name)
  self.memo[name] = result
  result
}

///|
fn PivotMeasures::finish(
  self : PivotMeasures,
  stats : Array[PivotStatistic],
) -> Array[Value] {
  if self.formulas.is_empty() {
    return self.values.mapi((at, value) => stats[at].value(value.aggregate))
  }
  let evaluation : PivotEvaluation = {
    measures: self,
    stats,
    memo: Map([]),
    evaluating: Set([]),
    remaining: 4096,
  }
  self.values.mapi((at, value) => {
    if self.fields[at] < 0 {
      evaluation.field(pivot_field_symbol(value.field))
    } else {
      stats[at].value(value.aggregate)
    }
  })
}

///|
pub fn Session::set_pivot_calculated_field(
  self : Session,
  revision : Int32,
  sheet : String,
  part : String,
  name : String,
  formula : String,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let pivots = self.pivot_locations()
  guard pivots
    .iter()
    .find_first(pivot => pivot.sheet == sheet && pivot.part == part)
    is Some(pivot) else {
    @failure.reject(
      "invalid-operation", "Pivot is outside the selected worksheet",
    )
  }
  let shared = pivots.any(peer => peer.cache == pivot.cache && peer.part != part)
  let (settings, _) = self.pivot_settings(pivot, native=true, shared~)
  let tree = Tree::new(self.part_xml(pivot.cache))
  let fields = tree.all(tree.one(0, "cacheFields").unwrap().id, "cacheField")
  let headers = fields.map(field => {
    decode_text(field.attribute("name").unwrap_or(""))
  })
  let calculated = pivot_calculated_fields(tree)
  let label = name.trim().to_owned()
  let formula = formula.trim().to_owned()
  let formula = if formula.has_prefix("=") {
    formula[1:].to_owned()
  } else {
    formula
  }
  guard !label.is_empty() &&
    label.length() <= PivotValueNameUnits &&
    !formula.is_empty() &&
    formula.length() <= FormulaSourceUnits &&
    @xml.valid_text(label) &&
    @xml.valid_text(formula) else {
    @failure.reject(
      "invalid-operation", "Calculated pivot field name or formula is invalid",
    )
  }
  let settings = if calculated.search_by(field => {
      field.name.to_upper() == label.to_upper()
    })
    is Some(at) {
    calculated[at] = { ..calculated[at], formula, }
    ignore(pivot_calculated_expression(formula, headers))
    settings
  } else {
    guard !headers.any(header => header.to_upper() == label.to_upper()) &&
      settings.values.length() < PivotFieldsPerRole else {
      @failure.reject(
        "invalid-operation", "Calculated pivot field name or data slot is unavailable",
      )
    }
    let field = fields.length()
    let names = headers + settings.values.map(value => value.name) + [label]
    let caption = pivot_field_name(label + " Result", names)
    ignore(pivot_calculated_expression(formula, headers + [label]))
    calculated.push({ field, name: label, formula, })
    {
      ..settings,
      values: settings.values +
      [
        {
          field,
          name: caption,
          aggregate: "sum",
          baseField: None,
          baseItem: None,
          showDataAs: "normal",
        },
      ],
    }
  }
  if self.refresh_shared_pivot(
      revision,
      sheet,
      part,
      replacement=Some(settings),
      calculated_update=Some(calculated),
    ) {
    return self.pivots(self.revision, sheet)
  }
  self.protect_slicer_cache(sheet, part)
  if self.prepare_pivot(
      revision,
      sheet,
      part,
      Some(settings),
      calculated=Some(calculated),
    )
    is Some((plan, range)) {
    self.commit(
      plan.sheets,
      self.workbook,
      plan.calculation,
      plan.edits,
      if self.sheets[self.sheet_index(sheet)].state == "visible" {
        (sheet, range)
      } else {
        self.selection
      },
      parts=plan.parts,
      created_parts=plan.created_parts,
      pivot_edits=[part],
    )
  }
  self.pivots(self.revision, sheet)
}
