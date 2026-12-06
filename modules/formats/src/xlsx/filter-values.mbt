///|
fn Session::filter_rules(
  self : Session,
  index : Int32,
  work : FormulaWork,
) -> ConditionalRules raise @failure.Failure {
  let rules = self.read_conditional_rules(index, work)
  guard rules.reason.is_empty() else {
    @failure.reject("protected-content", rules.reason)
  }
  rules
}

///|
fn Session::filter_raw(
  self : Session,
  sheet : Int32,
  row : Int32,
  column : Int32,
) -> Value raise @failure.Failure {
  let current = self.sheets[sheet]
  let address : Address = { row, column, }
  let name = address.name()
  let cell = current.cells.get(name)
  if cell.bind(c => c.formula) is Some(_) {
    self.calculation
    .bind(c => c.values.get((sheet, address)))
    .unwrap_or_error(
      @failure.Failure(
        code="unsupported-formula",
        part=current.id,
        offset=-1,
        message="Filtering requires current formula values",
      ),
    )
  } else {
    cell.map(c => c.value).unwrap_or(Blank)
  }
}

///|
fn Session::filter_cell(
  self : Session,
  sheet : Int32,
  row : Int32,
  column : Int32,
  rules : ConditionalRules,
  work : FormulaWork,
) -> (String, Bool) raise @failure.Failure {
  let current = self.sheets[sheet]
  let address : Address = { row, column, }
  let value = self.filter_raw(sheet, row, column)
  let style = rules.applied(
    self.styles[current.style_at(address)],
    address,
    self.sheets,
    sheet,
    self.calculation.map(c => c.values).unwrap_or(Map([])),
    work,
  )
  guard style.diagnostic.is_empty() else {
    @failure.reject("protected-content", style.diagnostic)
  }
  (
    formatted(value, style.format, self.date1904).trim().to_owned(),
    value is Number(_) &&
    ["date", "datetime"].contains(series_calendar_kind(style.format)),
  )
}

///|
fn filter_normalized(
  text : String,
  work : FormulaWork,
) -> String raise @failure.Failure {
  work.spend(amount=text.length() + 1)
  guard formula_case(text.trim().to_owned(), false, work) is Text(value) else {
    @failure.reject("limit-exceeded", "Filter key exceeds normalization budget")
  }
  value
}

///|
fn Session::filtered_rows(
  self : Session,
  sheet : Int32,
  settings : FilterSettings,
) -> Array[Int32] raise @failure.Failure {
  let range = filter_settings(settings)
  let work : FormulaWork = self.formula_work(origin={
    row: range.top,
    column: range.left,
  })
  let rules = self.filter_rules(sheet, work)
  let rich = self.rich_text_colors(
    sheet,
    self.sheets[sheet].cells
    .values()
    .filter(cell => {
      cell.address.row > range.top &&
      range.contains(cell.address) &&
      settings.columns.any(column => {
        column.column == cell.address.column &&
        (
          column.rule is Color(_, cell_color=false) ||
          column.rule is ColorStyle(_, cell_color=false)
        )
      })
    })
    .map(cell => cell.address)
    .to_array(),
    work,
  )
  let normalized = settings.columns.map(column => {
    self.prepare_filter(sheet, range, column, work)
  })
  let hidden : Array[Int32] = []
  for row in (range.top + 1)..<=range.bottom {
    for i, column in settings.columns {
      let (value, date) = self.filter_cell(
        sheet,
        row,
        column.column,
        rules,
        work,
      )
      let matched = if normalized[i] is Color(color, cell_color~) {
        self.cell_color_matches(
          sheet,
          { row, column: column.column, },
          color,
          cell_color,
          rules,
          rich,
          work,
        )
      } else if normalized[i] is Icon(set, id) {
        self.cell_icon_matches(
          sheet,
          { row, column: column.column, },
          set,
          id,
          rules,
          work,
        )
      } else {
        normalized[i].matches(
          self.filter_raw(sheet, row, column.column),
          value,
          date,
          work,
        )
      }
      if !matched {
        hidden.push(row)
        break
      }
    }
  }
  hidden
}

///|
fn Session::filter_query(
  self : Session,
  index : Int32,
  table~ : StructuredTable? = None,
  states~ : Map[String, AutoFilterState]? = None,
  failure~ : String = "",
  work~ : FormulaWork? = None,
  tree? : Tree,
) -> QueryFilter {
  let current = self.sheets[index]
  let reason = self.dimension_reason(current)
  try {
    guard failure.is_empty() else {
      @failure.reject("protected-content", failure)
    }
    if table is Some(table) {
      guard table.reason.is_empty() && table.style_reason.is_empty() else {
        @failure.reject(
          "protected-content",
          if table.reason.is_empty() {
            table.style_reason
          } else {
            table.reason
          },
        )
      }
      guard table.headers == 1 &&
        table.range.bottom - table.totals > table.range.top else {
        @failure.reject(
          "protected-content", "Table filtering requires a header and data",
        )
      }
    }
    let states = states.unwrap_or_else(() => {
      match tree {
        Some(tree) => self.sheet_filters(current, self.parts, tree~)
        None => self.sheet_filters(current, self.parts)
      }
    })
    guard states.get(table.map(table => table.part).unwrap_or(current.id))
      is Some(state) else {
      return { range: "", columns: [], catalog: [], reason, }
    }
    let catalog : Array[QueryFilterColumn] = []
    let mut units = 0
    let work : FormulaWork = work.unwrap_or_else(() => {
      self.formula_work(origin={
        row: state.bounds.top,
        column: state.bounds.left,
      })
    })
    let rules = self.filter_rules(index, work)
    for column in state.bounds.left..<=state.bounds.right {
      let criterion = state.settings.columns
        .iter()
        .find_first(c => c.column == column)
      let selected : Map[String, Bool] = Map([])
      let values : Map[String, Int32] = Map([])
      let labels : Map[String, String] = Map([])
      if criterion is Some({ rule: Values(allowed, ..), .. }) {
        for value in allowed {
          let key = filter_normalized(value, work)
          selected[key] = true
          labels[key] = value
          values[key] = 0
        }
      }
      let mut blanks = 0
      for row in (state.bounds.top + 1)..<=state.bounds.bottom {
        let (value, _) = self.filter_cell(index, row, column, rules, work)
        work.spend(amount=value.length() + 1)
        units += value.length()
        guard units <= 1048576 else {
          @failure.reject(
            "limit-exceeded", "Filter catalog exceeds text budget",
          )
        }
        if value.is_empty() {
          blanks += 1
        } else {
          let key = filter_normalized(value, work)
          if !labels.contains(key) {
            labels[key] = value
          }
          values[key] = values.get(key).unwrap_or(0) + 1
        }
      }
      let ordered = values.keys().to_array()
      ordered.sort_by((a, b) => labels[a][:].lexical_compare(labels[b][:]))
      let (title, _) = self.filter_cell(
        index,
        state.bounds.top,
        column,
        rules,
        work,
      )
      units += title.length()
      guard units <= 1048576 else {
        @failure.reject("limit-exceeded", "Filter catalog exceeds text budget")
      }
      catalog.push({
        column,
        title,
        blank: blanks,
        blankSelected: criterion
        .map(c => {
          match c.rule {
            Values(_, blank~) => blank
            Dates(_, blank~, ..) => blank
            Custom(_, ..)
            | Rank(_, ..)
            | Average(..)
            | Calendar(_, _)
            | Relative(_, _)
            | Color(_, ..)
            | Icon(_, _)
            | ColorStyle(_, ..) => true
          }
        })
        .unwrap_or(true),
        values: ordered.map(value => {
          value: labels[value],
          count: values[value],
          selected: criterion is None ||
          !(criterion is Some({ rule: Values(_, ..), .. })) ||
          selected.contains(value),
        }),
      })
    }
    {
      range: state.settings.range,
      columns: state.settings.columns.map(c => self.filter_column_json(c)),
      catalog,
      reason,
    }
  } catch {
    @failure.Failure(message~, ..) =>
      { range: "", columns: [], catalog: [], reason: message, }
  }
}
