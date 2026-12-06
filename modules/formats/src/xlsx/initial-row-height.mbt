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
  let spans = dimensions.rows.spans.filter(span => !sizes.contains(span.first))
  // Initial layout only retains runs whose height differs from the sheet default.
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
