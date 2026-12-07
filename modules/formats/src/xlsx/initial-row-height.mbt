///|
priv struct MeasuredRows {
  document : @xml.Document
  calculation : Calculation
  probe : @layout.TextProbe
  fonts : Int32
  profile : Map[String, String]
  heights : Map[Int32, Double]
  dimensions : Dimensions
  cells : Int32
  units : Int32
  formula_work : Int32
}

///|
fn Session::measured_row_entry(
  self : Session,
  sheet : Sheet,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> MeasuredRows? {
  guard self.measured_rows.get(sheet.id) is Some(entry) &&
    self.calculation is Some(calculation) &&
    physical_equal(entry.document, sheet.document) &&
    physical_equal(entry.calculation, calculation) &&
    physical_equal(entry.probe, probe) &&
    entry.fonts == (probe.font_info().length() catch { _ => -1 }) &&
    entry.profile == profile else {
    return None
  }
  Some(entry)
}

///|
fn Session::initial_row_dimensions(
  self : Session,
  sheet : Sheet,
  dimensions : Dimensions,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Dimensions raise @failure.Failure {
  let dimensions = {
    ..dimensions,
    rows: {
      ..dimensions.rows,
      default_size: self.default_row_height(sheet, probe, profile),
    },
  }
  let rows : Array[Int32] = []
  // Non-custom heights are caches; measure them with the current font profile.
  for row, cached in sheet.dimensions.automatic_rows {
    if (cached || sheet.cell_columns.contains(row)) &&
      dimensions.rows.size(row) > 0 {
      rows.push(row)
    }
  }
  if rows.is_empty() {
    return dimensions
  }
  guard self.calculation is Some(calculation) else { return dimensions }
  let work : FitWork = {
    axes: 0,
    cells: 0,
    units: 0,
    formulas: self.formula_work(),
  }
  let sizes = self.fit_sizes(
    sheet,
    self.sheets,
    self.sheet_index(sheet.id),
    calculation,
    self.styles,
    rows,
    probe,
    profile,
    work,
    rows=true,
    reading=true,
  ) catch {
    // Unsupported source keeps its cached geometry and existing cell diagnostics.
    @failure.Failure(code="protected-content", ..) => return dimensions
    error => raise error
  }
  let fitted = dimensions.with_measured_rows(sizes)
  self.measured_rows[sheet.id] = {
    document: sheet.document,
    calculation,
    probe,
    fonts: probe.font_info().length(),
    profile,
    heights: sizes,
    dimensions: fitted,
    cells: work.cells,
    units: work.units,
    formula_work: 1048576 - work.formulas.remaining,
  }
  fitted
}

///|
fn Dimensions::with_measured_rows(
  dimensions : Dimensions,
  sizes : Map[Int32, Double],
) -> Dimensions raise @failure.Failure {
  let spans = dimensions.rows.spans.filter(span => !sizes.contains(span.first))
  // Initial layout only retains runs whose height differs from the sheet default.
  let rows = sizes.keys().collect()
  rows.sort()
  let fitted : Array[AxisSpan] = []
  for row in rows {
    let size = sizes[row]
    if size == dimensions.rows.default_size {
      continue
    }
    if fitted.last() is Some(previous) &&
      previous.last + 1 == row &&
      previous.size == size {
      fitted[fitted.length() - 1] = { ..previous, last: row, }
    } else {
      guard fitted.length() < FitAxisLimit else {
        @failure.reject(
          "limit-exceeded", "Automatic row heights exceed 4096 ranges",
        )
      }
      fitted.push({ first: row, last: row, size, })
    }
  }
  spans.append(fitted)
  spans.sort_by((a, b) => a.first.compare(b.first))
  { ..dimensions, rows: { ..dimensions.rows, spans, }, }
}

///|
fn Session::carry_measured_rows(
  self : Session,
  before : Sheet,
  after : Sheet,
  calculation : Calculation,
  context : (@layout.TextProbe, Map[String, String])?,
  sizes : Map[Int32, Double],
  work : FitWork,
  retained : Map[String, MeasuredRows],
) -> Unit {
  guard context is Some((probe, profile)) &&
    self.measured_row_entry(before, probe, profile) is Some(entry) &&
    before.dimensions.columns == after.dimensions.columns &&
    before.dimensions.base_column_width == after.dimensions.base_column_width &&
    before.view.formulas == after.view.formulas &&
    before.dimensions.rows.default_size == after.dimensions.rows.default_size &&
    (Some(after.document.children(after.document.nodes()[0].id)) catch {
      _ => None
    })
    is Some(children) &&
    !children.any(node => {
      node.name is ("conditionalFormatting" | "extLst" | "tableParts")
    }) else {
    return
  }
  let cells = entry.cells + work.cells
  let units = entry.units + work.units
  let formula_work = entry.formula_work + 1048576 - work.formulas.remaining
  if cells > 4096 || units > 262144 || formula_work > 1048576 {
    return
  }
  let heights = entry.heights.copy()
  for row, size in sizes {
    if after.dimensions.rows.size(row) > 0 &&
      after.dimensions.automatic_rows.contains(row) {
      heights[row] = size
    } else {
      heights.remove(row)
    }
  }
  let dimensions = {
    ..after.dimensions,
    columns: entry.dimensions.columns,
    rows: {
      ..after.dimensions.rows,
      default_size: entry.dimensions.rows.default_size,
    },
  }.with_measured_rows(heights) catch {
    // A cache miss preserves the cold viewport's error ordering.
    _ => return
  }
  retained[after.id] = {
    ..entry,
    document: after.document,
    calculation,
    dimensions,
    heights,
    cells,
    units,
    formula_work,
  }
}
