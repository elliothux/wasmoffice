///|
priv struct Dependency {
  sheet : Int32
  range : Range
}

///|
priv struct FormulaWork {
  random : @random.Rand?
  mut remaining : Int32
  date1904 : Bool
  calendar_date : (Int32, Int32, Int32)?
  mut origin : Address
  names : NamedDefinitions
}

///|
fn Session::formula_work(
  self : Session,
  origin~ : Address = { row: 1, column: 1, },
  names~ : NamedDefinitions = self.formula_names(),
  random~ : @random.Rand? = None,
) -> FormulaWork {
  {
    random,
    remaining: 1048576,
    date1904: self.date1904,
    calendar_date: self.calendar_date,
    origin,
    names,
  }
}

///|
fn FormulaWork::spend(
  self : FormulaWork,
  amount~ : Int32 = 1,
) -> Unit raise @failure.Failure {
  guard amount >= 0 && self.remaining >= amount else {
    @failure.reject(
      "limit-exceeded", "Formula calculation work budget exceeded",
    )
  }
  self.remaining -= amount
}

///|
priv struct Calculation {
  manual : Bool
  calendar_date : (Int32, Int32, Int32)?
  graph_work : Int32
  names : NamedDefinitions
  sources : Map[(Int32, Address), String]
  expressions : Map[(Int32, Address), Expression]
  volatile_cells : Array[(Int32, Address)]
  dependencies : Map[(Int32, Address), Array[Dependency]]
  point_dependents : PointDependents?
  values : Map[(Int32, Address), Value]
  changed_values : Array[(Int32, Address)]
  hyperlinks : Map[(Int32, Address), String?]
  order : Array[(Int32, Address)]
  uncomputed : Map[(Int32, Address), String]
  guarded_ranges : Map[Int32, Array[Range]]
  mut protected_visibility : Bool
}

///|
fn referenced_sheet(
  sheets : Array[Sheet],
  current : Int32,
  name : String?,
) -> Int32 raise @failure.Failure {
  guard name is Some(name) else { return current }
  for index, sheet in sheets {
    if sheet.name.to_lower() == name.to_lower() {
      return index
    }
  }
  @failure.reject("invalid-address", "Unknown worksheet in formula: " + name)
}

///|
fn Expression::dependencies(
  self : Expression,
  sheets : Array[Sheet],
  current : Int32,
  work : FormulaWork,
  output : Array[Dependency],
  depth : Int32,
  hyperlink~ : Ref[Bool]? = None,
  uncomputed~ : Ref[String?]? = None,
) -> Unit raise @failure.Failure {
  work.spend()
  guard depth <= 64 && output.length() < 4096 else {
    @failure.reject(
      "limit-exceeded", "Formula reference or expression depth exceeded",
    )
  }
  match self {
    Named(_, _) | Structured(_, _) =>
      self
      .resolve_names(sheets, current, work.origin, work)
      .dependencies(
        sheets,
        current,
        work,
        output,
        depth + 1,
        hyperlink~,
        uncomputed~,
      )
    Constant(_) => ()
    Reference(name, first, last) => {
      let last = last.unwrap_or(first)
      output.push({
        sheet: referenced_sheet(sheets, current, name),
        range: first.range(last),
      })
    }
    Unary(_, value) =>
      value.dependencies(
        sheets,
        current,
        work,
        output,
        depth + 1,
        hyperlink~,
        uncomputed~,
      )
    Binary(_, left, right) => {
      left.dependencies(
        sheets,
        current,
        work,
        output,
        depth + 1,
        hyperlink~,
        uncomputed~,
      )
      right.dependencies(
        sheets,
        current,
        work,
        output,
        depth + 1,
        hyperlink~,
        uncomputed~,
      )
    }
    Function(name, args) => {
      if name == "HYPERLINK" && hyperlink is Some(hyperlink) {
        hyperlink.val = true
      }
      if name == "TODAY" && work.calendar_date is None {
        guard uncomputed is Some(reason) else {
          @failure.reject("unsupported-formula", today_date_required)
        }
        reason.val = Some(today_date_required)
      }
      if ![
          "SUM", "AVERAGE", "MIN", "MAX", "COUNT", "IF", "AND", "OR", "XOR", "NOT",
          "IFERROR", "IFNA", "ISBLANK", "ISNUMBER", "ISTEXT", "ABS", "INT", "MOD",
          "ROUND", "ROUNDUP", "ROUNDDOWN", "LEN", "LEFT", "RIGHT", "MID", "TRIM",
          "UPPER", "LOWER", "CONCAT", "CONCATENATE", "TEXTJOIN", "FIND", "SEARCH",
          "SUBSTITUTE", "EXACT", "REPT", "TEXT", "DATE", "YEAR", "MONTH", "DAY",
          "TIME", "HOUR", "MINUTE", "SECOND", "DAYS", "WEEKDAY", "WEEKNUM", "ISOWEEKNUM",
          "COUNTA", "COUNTBLANK", "COUNTIF", "COUNTIFS", "SUMIF", "SUMIFS", "AVERAGEIF",
          "AVERAGEIFS", "MINIFS", "MAXIFS", "INDEX", "MATCH", "VLOOKUP", "HLOOKUP",
          "XLOOKUP", "ROW", "COLUMN", "ROWS", "COLUMNS", "SUBTOTAL", "SQRT", "POWER",
          "PRODUCT", "MEDIAN", "SUMSQ", "DEVSQ", "VAR", "VAR.S", "PI", "SIN", "COS",
          "TAN", "RADIANS", "DEGREES", "VARP", "VAR.P", "STDEV", "STDEV.S", "STDEVP",
          "STDEV.P", "MODE", "MODE.SNGL", "LARGE", "SMALL", "SUMPRODUCT", "HYPERLINK",
          "ACOS", "ASIN", "ATAN", "ATAN2", "EXP", "LN", "LOG", "LOG10", "SINH", "COSH",
          "TANH", "ACOSH", "ASINH", "ATANH", "SIGN", "CEILING.MATH", "FLOOR.MATH",
          "CEILING.PRECISE", "FLOOR.PRECISE", "CEILING", "FLOOR", "TRUNC", "GCD",
          "LCM", "FACT", "FACTDOUBLE", "COMBIN", "COMBINA", "MROUND", "QUOTIENT",
          "MULTINOMIAL", "SERIESSUM", "SUMX2MY2", "SUMX2PY2", "SUMXMY2", "MDETERM",
          "RAND", "TODAY",
        ].contains(name) {
        guard uncomputed is Some(reason) && isolated_math_function(name) else {
          @failure.reject(
            "unsupported-formula",
            "Unsupported function: " + name,
          )
        }
        reason.val = Some("Unsupported function: " + name)
      }
      for index, arg in args {
        if ["ROW", "COLUMN", "ROWS", "COLUMNS"].contains(name) &&
          arg is Reference(_, _, _) {
          ignore(arg.aggregate_range(sheets, current))
          continue
        }
        if index == 2 &&
          (name == "SUMIF" || name == "AVERAGEIF") &&
          args[0].aggregate_range(sheets, current) is Some(base) &&
          arg.aggregate_range(sheets, current) is Some(target) &&
          target.fit(base.bounds) is Some(target) {
          guard output.length() < 4096 else {
            @failure.reject(
              "limit-exceeded", "Formula reference budget exceeded",
            )
          }
          work.spend()
          output.push({ sheet: target.sheet, range: target.bounds, })
          continue
        }
        arg.dependencies(
          sheets,
          current,
          work,
          output,
          depth + 1,
          hyperlink~,
          uncomputed~,
        )
      }
    }
  }
}

///|
fn Calculation::visit(
  self : Calculation,
  key : (Int32, Address),
  formulas : Map[Int32, Array[(Address, Int32)]],
  marks : Map[(Int32, Address), Int32],
  work : FormulaWork,
  depth : Int32,
) -> Unit raise @failure.Failure {
  work.spend()
  guard depth <= 256 else {
    @failure.reject("limit-exceeded", "Formula dependency depth exceeded")
  }
  match marks.get(key) {
    Some(2) => return
    Some(1) =>
      @failure.reject(
        "circular-reference", "Workbook contains a circular formula dependency",
      )
    _ => ()
  }
  marks[key] = 1
  for dependency in self.dependencies[key] {
    for address in dependency.formulas(formulas, work) {
      let candidate = (dependency.sheet, address)
      self.visit(candidate, formulas, marks, work, depth + 1)
      if self.uncomputed.contains(candidate) && !self.uncomputed.contains(key) {
        self.uncomputed[key] = "Uncalculated dependency: " + address.name()
      }
    }
  }
  marks[key] = 2
  self.order.push(key)
}

///|
fn Calculation::build(
  session : Session,
  sheets : Array[Sheet],
  previous : Calculation?,
  changed : Array[(Int32, Range)],
  workbook : @xml.Document,
  tables~ : Array[StructuredTable],
  restored_volatile~ : Map[(Int32, Address), (Value, String?)] = Map([]),
  force~ : Bool = false,
  reuse_graph~ : Bool = false,
) -> Calculation raise @failure.Failure {
  let tree = Tree::new(workbook)
  let manual = tree
    .one(tree.root("workbook").id, "calcPr")
    .bind(node => node.attribute("calcMode")) ==
    Some("manual")
  let definitions = read_named_definitions(workbook, sheets.length())
  for table in tables {
    guard !table.filtering || table.filter is Some(_) else {
      @failure.reject(
        "unsupported-formula", "Table filtering requires calculation support",
      )
    }
    guard !definitions.sources.contains((-1, table.name.to_upper())) else {
      @failure.reject(
        "malformed-xlsx", "Table name conflicts with a workbook defined name",
      )
    }
  }
  let names = { ..definitions, tables, }
  let previous = if previous is Some(previous) && previous.names.same(names) {
    Some(previous)
  } else {
    None
  }
  let work = session.formula_work(names~, random=session.random)
  let cell_work = sheets.fold(init=0, (sum, sheet) => sum + sheet.cells.length())
  if reuse_graph &&
    previous is Some(graph) &&
    graph.manual == manual &&
    graph.calendar_date == work.calendar_date {
    work.spend(amount=cell_work + graph.graph_work)
    if !force &&
      restored_volatile.is_empty() &&
      graph.point_dependents is Some(dependents) {
      let points = changed.filter_map(pair => {
        pair.1.point().map(address => (pair.0, address))
      })
      if points.length() == changed.length() {
        return graph.calculate_points(dependents, sheets, points, work)
      }
    }
    let calculation = {
      ..graph,
      values: Map([]),
      changed_values: [],
      hyperlinks: Map::from_array(
        graph.hyperlinks.keys().map(key => (key, None)).to_array(),
      ),
    }
    return calculation.evaluate_changed(
      sheets, previous, changed, work, restored_volatile, force,
    )
  }
  let calculation : Calculation = {
    manual,
    calendar_date: work.calendar_date,
    graph_work: 0,
    names,
    sources: Map([]),
    expressions: Map([]),
    volatile_cells: [],
    dependencies: Map([]),
    point_dependents: None,
    values: Map([]),
    changed_values: [],
    hyperlinks: Map([]),
    order: [],
    uncomputed: Map([]),
    guarded_ranges: Map([]),
    protected_visibility: false,
  }
  let work_limit = work.remaining
  let mut source_work = 0
  let formulas : Map[Int32, Array[(Address, Int32)]] = Map([])
  let mut references = 0
  let mut tokens = 0
  for index, sheet in sheets {
    for cell in sheet.cells.values() {
      work.spend()
      if cell.formula is Some(source) {
        guard !cell.read_only.has_prefix("Unsupported formula") else {
          @failure.reject("unsupported-formula", cell.read_only)
        }
        let key = (index, cell.address)
        let expression = if previous is Some(previous) &&
          previous.sources.get(key) == Some(source) {
          previous.expressions[key]
        } else {
          let before = work.remaining
          let expression = parse_formula(source).resolve_names(
            sheets,
            index,
            cell.address,
            work,
          )
          source_work += before - work.remaining
          expression
        }
        tokens += source.length()
        guard tokens <= 1048576 else {
          @failure.reject(
            "limit-exceeded", "Workbook formula source budget exceeded",
          )
        }
        let dependencies : Array[Dependency] = []
        let hyperlink = Ref(false)
        let uncomputed : Ref[String?] = Ref(None)
        expression.dependencies(
          sheets,
          index,
          work,
          dependencies,
          0,
          hyperlink=Some(hyperlink),
          uncomputed=Some(uncomputed),
        )
        if uncomputed.val is Some(reason) {
          calculation.uncomputed[key] = reason
        }
        if hyperlink.val {
          calculation.hyperlinks[key] = None
        }
        references += dependencies.length()
        guard references <= 32768 else {
          @failure.reject(
            "limit-exceeded", "Workbook formula reference budget exceeded",
          )
        }
        calculation.sources[key] = source
        calculation.expressions[key] = expression
        if expression.contains_volatile() {
          calculation.volatile_cells.push(key)
        }
        calculation.dependencies[key] = dependencies
        if formulas.get(index) is Some(items) {
          items.push((cell.address, items.length()))
        } else {
          formulas[index] = [(cell.address, 0)]
        }
      }
    }
  }
  for items in formulas.values() {
    items.sort_by((a, b) => (a.0.row, a.0.column).compare((b.0.row, b.0.column)))
  }
  let marks : Map[(Int32, Address), Int32] = Map([])
  for key in calculation.sources.keys() {
    calculation.visit(key, formulas, marks, work, 0)
  }
  calculation.protect_dependencies(formulas, work)
  let calculation = {
    ..calculation,
    point_dependents: calculation.point_dependents(),
    graph_work: work_limit - work.remaining - cell_work - source_work,
  }
  calculation.evaluate_changed(
    sheets, previous, changed, work, restored_volatile, force,
  )
}

///|
fn Calculation::evaluate_changed(
  calculation : Calculation,
  sheets : Array[Sheet],
  previous : Calculation?,
  changed : Array[(Int32, Range)],
  work : FormulaWork,
  restored_volatile : Map[(Int32, Address), (Value, String?)],
  force : Bool,
) -> Calculation raise @failure.Failure {
  let manual = calculation.manual
  let missing_calendar = work.calendar_date is None &&
    calculation.uncomputed.values().any(reason => reason == today_date_required)
  let invalid = FormulaChanges::new(changed)
  let mut link_units = 0
  for key in calculation.order {
    let (sheet, address) = key
    work.origin = address
    let is_volatile = calculation.expressions[key].contains_volatile()
    // Keep volatile inputs of a cached TODAY formula consistent with its saved result.
    let frozen = missing_calendar &&
      is_volatile &&
      calculation.protects(sheet, address)
    let affected = ((!manual || force) && is_volatile && !frozen) ||
      calculation.dependencies[key].any(dependency => {
        invalid.intersects(dependency.sheet, dependency.range, work)
      }) ||
      invalid.intersects(
        sheet,
        {
          top: address.row,
          bottom: address.row,
          left: address.column,
          right: address.column,
        },
        work,
      )
    let hyperlink : Ref[String?] = Ref(None)
    if calculation.uncomputed.get(key) is Some(reason) {
      guard !force &&
        !affected &&
        (
          previous is None ||
          previous.bind(p => p.sources.get(key)) == calculation.sources.get(key)
        ) else {
        @failure.reject("unsupported-formula", reason)
      }
      if previous.bind(item => item.uncomputed.get(key)) != Some(reason) {
        calculation.changed_values.push(key)
      }
      continue
    }
    let value = if restored_volatile.get(key) is Some((value, target)) &&
      (manual || is_volatile) {
      hyperlink.val = target
      value
    } else if frozen {
      sheets[sheet].cells[address.name()].value
    } else if manual &&
      !force &&
      !previous
      .map(p => p.sources.get(key) != calculation.sources.get(key))
      .unwrap_or(false) {
      // Manual workbooks retain cached results until calculation or formula entry.
      if calculation.hyperlinks.contains(key) && !is_volatile {
        ignore(
          calculation.expressions[key].evaluate(
            sheets,
            key.0,
            calculation.values,
            work,
            0,
            hyperlink=Some(hyperlink),
          ),
        )
      } else {
        hyperlink.val = previous.bind(p => {
          p.hyperlinks.get(key).bind(target => target)
        })
      }
      sheets[sheet].cells[address.name()].value
    } else if !force &&
      previous is Some(previous) &&
      !affected &&
      previous.sources.get(key) == calculation.sources.get(key) &&
      previous.values.get(key) is Some(value) {
      hyperlink.val = previous.hyperlinks.get(key).bind(value => value)
      value
    } else {
      calculation.expressions[key].evaluate(
        sheets,
        key.0,
        calculation.values,
        work,
        0,
        hyperlink=Some(hyperlink),
      )
    }
    let value = formula_result(value)
    calculation.values[key] = value
    if previous.bind(item => item.values.get(key)) != Some(value) {
      calculation.changed_values.push(key)
    }
    if calculation.hyperlinks.contains(key) {
      let target = if value is Error(_) { None } else { hyperlink.val }
      link_units += target.map(t => t.length()).unwrap_or(0)
      guard link_units <= 1048576 else {
        @failure.reject(
          "limit-exceeded", "Formula hyperlink targets exceed the text budget",
        )
      }
      calculation.hyperlinks[key] = target
    }
    if affected {
      invalid.add_cell(sheet, address.row, address.column)
    }
  }
  calculation
}
