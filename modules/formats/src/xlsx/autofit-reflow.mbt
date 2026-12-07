///|
fn CellStyle::measurement_key(
  self : CellStyle,
) -> (String, Double, Bool, String, String, Int32, String, Bool) {
  (
    self.font,
    self.size,
    self.wrap,
    self.format,
    self.script,
    self.indent,
    self.horizontal,
    self.shrink,
  )
}

///|
fn intervals_intersect(
  spans : Array[(Int32, Int32)],
  first : Int32,
  last : Int32,
) -> Bool {
  for low = 0, high = spans.length(); low < high; {
    let middle = low + (high - low) / 2
    if spans[middle].1 < first {
      continue middle + 1, high
    } else {
      continue low, middle
    }
  } nobreak {
    low < spans.length() && spans[low].0 <= last
  }
}

///|
fn changed_merge_rows(
  before : Array[Range],
  after : Array[Range],
) -> Array[(Int32, Int32)] {
  let intervals : Array[(Int32, Int32)] = []
  for range in before {
    if !after.contains(range) {
      intervals.push((range.top, range.bottom))
    }
  }
  for range in after {
    if !before.contains(range) {
      intervals.push((range.top, range.bottom))
    }
  }
  intervals.sort_by((a, b) => a.0.compare(b.0))
  let result : Array[(Int32, Int32)] = []
  for (first, last) in intervals {
    if result.last() is Some((start, end)) && first <= end + 1 {
      result[result.length() - 1] = (start, end.max(last))
    } else {
      result.push((first, last))
    }
  }
  result
}

///|
fn Sheet::rows_affected_by_width(
  self : Sheet,
  columns : Array[(Int32, Int32)],
  automatic : Map[Int32, Bool],
  rows : Map[Int32, Bool],
) -> Unit {
  if columns.is_empty() {
    return
  }
  for cell in self.cells.values() {
    let range = self.cell_range(cell.address)
    if automatic.contains(cell.address.row) &&
      intervals_intersect(columns, range.left, range.right) {
      rows[cell.address.row] = true
    }
  }
}

///|
fn Sheet::apply_fitted_sizes(
  self : Sheet,
  sizes : Map[Int32, Double],
  edits : Array[(String, @xml.Edit)],
  strings : Array[(String, Bool)],
  styles : Int32,
  rows~ : Bool,
  best_fit~ : Bool = true,
) -> Sheet raise @failure.Failure {
  if sizes.is_empty() {
    return self
  }
  let changes = self.fitted_changes(sizes, rows~, best_fit~)
  if changes.is_empty() {
    return self
  }
  let existing_rows = rows && sizes.keys().all(row => self.rows.contains(row))
  let (document, edit) = self.document.edit_source(
    changes,
    defer_source=existing_rows,
  )
  if !existing_rows && document.source() == self.document.source() {
    return self
  }
  let sheet = if existing_rows {
    let tree = Tree::rows(document, self.data, metadata=true)
    let dimensions = read_dimensions(
      tree,
      tree.root("worksheet"),
      tree.nodes[self.data],
    )
    { ..self, document, dimensions, }
  } else {
    Sheet::read(self.id, self.name, self.state, document, strings, styles)
  }
  edits.push((self.id, edit))
  sheet
}

///|
fn Session::grow_default_columns(
  self : Session,
  sheets : Array[Sheet],
  index : Int32,
  cells : Array[String],
  calculation : Calculation,
  styles : Array[CellStyle],
  edits : Array[(String, @xml.Edit)],
  probe : @layout.TextProbe,
  profile : Map[String, String],
  work : FitWork,
) -> Sheet raise @failure.Failure {
  let sheet = sheets[index]
  guard self.dimension_reason(sheet).is_empty() && !sheet.view.formulas else {
    return sheet
  }
  let columns : Set[Int32] = Set([])
  let changed : Map[(Int32, Int32), Bool] = Map([])
  for name in cells {
    let address = Address::parse(name)
    if sheet.dimensions.rows.size(address.row) == 0 ||
      sheet.dimensions.columns.spans.any(span => {
        span.first <= address.column && address.column <= span.last
      }) ||
      sheet.merges.any(range => range.contains(address)) {
      continue
    }
    columns.insert(address.column)
    changed[(address.row, address.column)] = true
  }
  if columns.is_empty() {
    return sheet
  }
  let sizes = self.fit_sizes(
    sheet,
    sheets,
    index,
    calculation,
    styles,
    columns.to_array(),
    probe,
    profile,
    work,
    rows=false,
    grow_default=true,
    changed=Some(changed),
  ) catch {
    @failure.Failure(code="protected-content" | "missing-font", ..) =>
      return sheet
    error => raise error
  }
  // A one-time expansion is not a request to keep the column in AutoFit mode.
  sheet.apply_fitted_sizes(
    sizes,
    edits,
    self.strings,
    styles.length(),
    rows=false,
    best_fit=false,
  )
}

///|
fn Session::reflow_dimensions(
  self : Session,
  sheets : Array[Sheet],
  calculation : Calculation,
  styles : Array[CellStyle],
  edits : Array[(String, @xml.Edit)],
  context : (@layout.TextProbe, Map[String, String])?,
  work : FitWork,
  parts : Map[String, @xml.Document],
  workbook : @xml.Document,
  fit_default_columns : (Int32, Array[String])?,
  retained? : Map[String, MeasuredRows],
) -> Unit raise @failure.Failure {
  let view = {
    ..self,
    sheets,
    workbook,
    parts,
    calculation: Some(calculation),
  }
  if fit_default_columns is Some((index, cells)) &&
    context is Some((probe, profile)) {
    sheets[index] = view.grow_default_columns(
      sheets, index, cells, calculation, styles, edits, probe, profile, work,
    )
  }
  let old : Map[String, (Int32, Sheet)] = Map([])
  for index, sheet in self.sheets {
    old[sheet.id] = (index, sheet)
  }
  let original_work = { ..work.formulas, names: self.formula_names(), }
  for index, candidate in sheets {
    let automatic_rows : Map[Int32, Bool] = Map([])
    for row, cached in candidate.dimensions.automatic_rows {
      // An absent height remains a valid automatic declaration for data-only edits.
      if cached || context is Some(_) {
        automatic_rows[row] = true
      }
    }
    let automatic_columns = candidate.dimensions.automatic_columns
    if automatic_rows.is_empty() && automatic_columns.is_empty() {
      continue
    }
    let rows : Map[Int32, Bool] = Map([])
    let columns : Map[Int32, Bool] = Map([])
    let changed_cells : Map[(Int32, Int32), Bool] = Map([])
    let mark = fn(address : Address, value : Value) {
      changed_cells[(address.row, address.column)] = true
      if automatic_rows.contains(address.row) {
        rows[address.row] = true
      }
      if value != Blank &&
        !(value is Text(_)) &&
        automatic_columns.any(span => {
          span.0 <= address.column && address.column <= span.1
        }) {
        columns[address.column] = true
      }
    }
    let previous = old.get(candidate.id)
    let conditional = self.conditional_rules(
      candidate,
      index,
      sheets,
      work.formulas,
      parts~,
    )
    let old_conditional = previous.map(entry => {
      original_work.remaining = work.formulas.remaining
      let rules = self.conditional_rules(
        entry.1,
        entry.0,
        self.sheets,
        original_work,
      )
      work.formulas.remaining = original_work.remaining
      rules
    })
    let affected = if retained is Some(_) &&
      previous is Some((old_index, before)) &&
      old_index == index &&
      self.calculation is Some(old_calculation) &&
      physical_equal(calculation.order, old_calculation.order) &&
      conditional.has_no_fit_styles() &&
      old_conditional.unwrap().has_no_fit_styles() &&
      physical_equal(candidate.row_styles, before.row_styles) &&
      physical_equal(candidate.column_styles, before.column_styles) &&
      candidate.cells.changed_existing(before.cells) is Some(cells) &&
      cells.all(cell => {
        cell.read_only != "Rich text cell is read-only" &&
        before.cells.at_address(cell.address).read_only !=
        "Rich text cell is read-only"
      }) {
      let selected : Map[String, Cell] = Map([])
      for cell in cells {
        selected[cell.address.name()] = cell
      }
      for (sheet, address) in calculation.changed_values {
        if sheet == index {
          selected[address.name()] = candidate.cells.at_address(address)
        }
      }
      Some(selected)
    } else {
      None
    }
    let (rich_before, rich_after) = if affected is None {
      (
        previous.map(entry => entry.1.rich_layout_sources()).unwrap_or(Map([])),
        candidate.rich_layout_sources(),
      )
    } else {
      (Map([]), Map([]))
    }
    let cells = affected
      .map(cells => cells.iter2())
      .unwrap_or_else(() => candidate.cells.iter2())
    for name, cell in cells {
      let value = calculation.values
        .get((index, cell.address))
        .unwrap_or(cell.value)
      let before = previous.bind(entry => entry.1.cells.get(name))
      if previous is Some((old_index, old_sheet)) &&
        (before is Some(_) || (value == Blank && cell.formula is None)) {
        let original = self.calculation
          .bind(item => item.values.get((old_index, cell.address)))
          .unwrap_or_else(() => {
            before.map(entry => entry.value).unwrap_or(Blank)
          })
        original_work.remaining = work.formulas.remaining
        let original_style = old_conditional
          .unwrap()
          .applied(
            self.styles[old_sheet.style_at(cell.address)],
            cell.address,
            self.sheets,
            old_index,
            self.calculation.map(c => c.values).unwrap_or(Map([])),
            original_work,
          )
        work.formulas.remaining = original_work.remaining
        let candidate_style = conditional.applied(
          styles[candidate.style_at(cell.address)],
          cell.address,
          sheets,
          index,
          calculation.values,
          work.formulas,
        )
        // Materializing a blank may add font height, an icon, or a cell to an across-cell text run.
        let same_presence_for_fit = before is Some(_) ||
          (
            candidate_style.font == self.normal_font &&
            candidate_style.size == self.normal_size &&
            candidate_style.icon is None &&
            !(candidate_style.horizontal is ("centerContinuous" | "fill")) &&
            candidate_style.diagnostic.is_empty()
          )
        if same_presence_for_fit &&
          original == value &&
          rich_before.get(name) == rich_after.get(name) &&
          before.bind(entry => entry.formula) == cell.formula &&
          original_style.measurement_key() == candidate_style.measurement_key() &&
          original_style.diagnostic == candidate_style.diagnostic {
          continue
        }
      }
      mark(cell.address, value)
    }
    if previous is Some((_, previous)) {
      if affected is None {
        for name, cell in previous.cells {
          if !candidate.cells.contains(name) {
            mark(cell.address, Blank)
          }
        }
      }
      candidate.rows_affected_by_width(
        previous.dimensions.columns.changed_ranges(candidate.dimensions.columns),
        automatic_rows,
        rows,
      )
      if previous.merges != candidate.merges {
        let changed = changed_merge_rows(previous.merges, candidate.merges)
        for row in automatic_rows.keys() {
          if intervals_intersect(changed, row, row) {
            rows[row] = true
          }
        }
      }
    }
    if rows.is_empty() && columns.is_empty() {
      if retained is Some(retained) && previous is Some((_, before)) {
        self.carry_measured_rows(
          before,
          candidate,
          calculation,
          context,
          Map([]),
          work,
          retained,
        )
      }
      continue
    }
    guard context is Some((probe, profile)) else {
      @failure.reject(
        "missing-font", "Measure automatic dimensions with an explicit font profile before editing",
      )
    }
    let mut current = candidate
    if !columns.is_empty() {
      let sizes = view.fit_sizes(
        current,
        sheets,
        index,
        calculation,
        styles,
        columns.keys().to_array(),
        probe,
        profile,
        work,
        rows=false,
        grow=true,
        // Existing best-fit width already covers unchanged cells and must not shrink.
        changed=Some(changed_cells),
        parts~,
      )
      let changed : Map[Int32, Double] = Map([])
      for axis, size in sizes {
        if size != current.dimensions.columns.size(axis) {
          changed[axis] = size
        }
      }
      current = current.apply_fitted_sizes(
        changed,
        edits,
        self.strings,
        styles.length(),
        rows=false,
      )
      if !changed.is_empty() {
        current.rows_affected_by_width(
          candidate.dimensions.columns.changed_ranges(
            current.dimensions.columns,
          ),
          automatic_rows,
          rows,
        )
      }
    }
    let sizes = if !rows.is_empty() {
      view.fit_sizes(
        current,
        sheets,
        index,
        calculation,
        styles,
        rows.keys().to_array(),
        probe,
        profile,
        work,
        rows=true,
        parts~,
      )
    } else {
      Map([])
    }
    if !rows.is_empty() {
      current = current.apply_fitted_sizes(
        sizes,
        edits,
        self.strings,
        styles.length(),
        rows=true,
      )
    }
    if retained is Some(retained) && previous is Some((_, before)) {
      self.carry_measured_rows(
        before, current, calculation, context, sizes, work, retained,
      )
    }
    sheets[index] = current
  }
}

///|
fn ConditionalRules::has_no_fit_styles(self : ConditionalRules) -> Bool {
  self.reason.is_empty() &&
  self.rules.is_empty() &&
  self.table_styles.reason.is_empty() &&
  self.table_styles.tables.is_empty() &&
  self.table_styles.pivots.is_empty()
}
