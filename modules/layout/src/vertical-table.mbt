///|
fn Table::vertical_cell(self : Table, row : Int32, column : Int32) -> Bool {
  self.verticalCells
  .bind(rows => rows.get(row))
  .bind(cells => cells.get(column))
  .unwrap_or(false)
}

///|
fn Table::measure_vertical_cell(
  self : Table,
  cache : ParagraphCache,
  probe : TextProbe,
  page : PageSetup,
  profile : Map[String, String],
  row : Int32,
  column : Int32,
  additive : Bool,
) -> (Array[(Line, Double, Line)], Double) raise @failure.Failure {
  guard !self.nestedTables.any(child => {
    child.row == row && child.column == column
  }) else {
    @failure.reject(
      "unsupported-layout", "Nested tables in vertical cells require vertical grid support",
    )
  }
  let top = self.row_top_margin(row) + self.border_width(row)
  let insets = self.cell_insets(row, column)
  let width = self.cell_width(row, column) - insets.left - insets.right
  let span = self.rowSpans[row][column]
  let exact = self.exactHeights[row + span - 1]
  let authored = self.heights[row:row + span].fold(init=0.0, (sum, height) => {
    sum + height
  })
  let limit = if exact {
    authored
  } else {
    page.height - page.top - page.bottom - self.border_width(row + span)
  }
  let length = (limit - top - insets.bottom).max(0.05)
  let mut block = 0.0
  let mut after = 0.0
  let mut gap = 0.0
  let mut required = 0.0
  let lines : Array[(Line, Double, Line)] = []
  for paragraph in self.rows[row][column] {
    let source = { ..paragraph, lineGrid: None, }
    let measured = cache.lines(probe, source, profile, length, inTable=true)
    block += gap +
      (if additive {
        after + paragraph.before
      } else {
        after.max(paragraph.before)
      })
    for index, item in measured {
      let line = item.spaced(paragraph.line, index == 0)
      guard line.y >= 0 && line.drawings.is_empty() else {
        @failure.reject(
          "unsupported-layout", "Vertical cells require ordinary text",
        )
      }
      let vertical = vertical_text_matrix(width - block, 0)
      let projected = { ..line, vertical: Some(vertical), }
      lines.push((projected, top, projected))
      required = required.max(line.x + line.width)
      block += line.height
      gap = paragraph.line.gap(item.textHeight)
    }
    after = paragraph.after
  }
  (lines, top + required.min(length) + insets.bottom)
}
