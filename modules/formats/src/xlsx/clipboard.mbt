///|
pub fn Session::paste(
  self : Session,
  revision : Int32,
  text : String,
  accept_warnings~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let rows = @delimited.parse_tsv(text)
  let target : Range = {
    top: self.selection.1.top,
    left: self.selection.1.left,
    bottom: self.selection.1.top + rows.length() - 1,
    right: self.selection.1.left + rows[0].length() - 1,
  }
  guard target.bottom <= WorksheetRows && target.right <= WorksheetColumns else {
    @failure.reject(
      "invalid-address", "Clipboard rectangle exceeds worksheet bounds",
    )
  }
  let values = rows.map(row => {
    row.map(text => {
      if text.has_prefix("=") || text.has_prefix("'") {
        "'" + text
      } else {
        text
      }
    })
  })
  self.replace(
    revision,
    self.selection.0,
    target.name(),
    values,
    accept_warnings~,
  )
}

///|
fn Session::clear_contents(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let areas = self.selected_areas()
  if areas.length() > 1 {
    let (id, _) = self.selection
    let index = self.sheet_index(id)
    let sheet = self.sheets[index]
    let targets = areas.map(area => {
      if area.top == area.bottom && area.left == area.right {
        let merged = sheet.merge_target(area)
        return {
          top: merged.top,
          bottom: merged.top,
          left: merged.left,
          right: merged.left,
        }
      }
      guard !sheet.merges.any(merge => merge.intersects(area)) else {
        @failure.reject(
          "protected-content", "Rectangular writes cannot intersect merged cells",
        )
      }
      area
    })
    guard bounded_area_cells(targets, RectangularEditCells) is Some(addresses) else {
      @failure.reject("limit-exceeded", "Clear selection exceeds cell budget")
    }
    let blank = cell_content("", false)
    let updates : Map[String, CellContent] = Map([])
    for address in addresses {
      let reason = self.cell_edit_reason(sheet, address)
      guard reason.is_empty() else {
        @failure.reject("protected-content", reason)
      }
      let key = address.name()
      if sheet.cells.get(key) is Some(cell) &&
        (cell.value != Blank || cell.formula is Some(_)) {
        updates[key] = blank
      }
    }
    if updates.is_empty() {
      return self.query()
    }
    return self.commit_cells(
      Map([(index, updates)]),
      self.selection,
      preserve_selection=true,
    )
  }
  let range = self.selection.1
  let height = range.bottom - range.top + 1
  let width = range.right - range.left + 1
  guard height.to_int64() * width.to_int64() <= RectangularEditCells.to_int64() else {
    @failure.reject("limit-exceeded", "Clear rectangle exceeds budget")
  }
  self.replace(
    revision,
    self.selection.0,
    range.name(),
    Array::makei(height, _ => Array::make(width, "")),
  )
}

///|
pub fn Session::copy(
  self : Session,
  revision : Int32,
) -> String raise @failure.Failure {
  self.check_revision(revision)
  let range = self.selection.1
  guard (range.bottom - range.top + 1).to_int64() *
    (range.right - range.left + 1).to_int64() <=
    4096L else {
    @failure.reject("limit-exceeded", "Copy rectangle exceeds budget")
  }
  let index = self.sheet_index(self.selection.0)
  let sheet = self.sheets[index]
  let lines : Array[String] = []
  let mut units = 0
  for row in range.top..<=range.bottom {
    let fields : Array[String] = []
    for column in range.left..<=range.right {
      let address : Address = { row, column, }
      let merge = sheet.cell_range(address)
      let text = if merge.top != row || merge.left != column {
        ""
      } else {
        let key = address.name()
        let cell = sheet.cells.get(key)
        let value = self.calculation
          .bind(calculation => calculation.values.get((index, address)))
          .unwrap_or(cell.map(cell => cell.value).unwrap_or(Blank))
        if cell.bind(cell => cell.formula) is Some(_) && value == Blank {
          "Not calculated"
        } else {
          formatted(
            value,
            self.styles[sheet.style_at(address)].format,
            self.date1904,
          )
        }
      }
      let text = @delimited.quote_field(text)
      units += text.length() + 1
      guard units <= 1048576 else {
        @failure.reject("limit-exceeded", "Copied text exceeds budget")
      }
      fields.push(text)
    }
    lines.push(fields.join("\t"))
  }
  lines.join("\n")
}
