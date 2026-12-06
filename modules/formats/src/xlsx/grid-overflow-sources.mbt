///|
/// Find the nearest blocking logical column strictly outside boundary, within the pane.
fn Sheet::overflow_blocker(
  self : Sheet,
  row : Int32,
  boundary : Int32,
  toward_lower : Bool,
  work : FormulaWork,
  first~ : Int32 = 1,
  last~ : Int32 = WorksheetColumns,
) -> Int32? raise @failure.Failure {
  let first = if toward_lower { first } else { first.max(boundary + 1) }
  let last = if toward_lower { last.min(boundary - 1) } else { last }
  guard first <= last else { return None }
  let mut nearest = if toward_lower { first - 1 } else { last + 1 }
  work.spend(amount=self.merges.length())
  for range in self.merges {
    if row >= range.top &&
      row <= range.bottom &&
      range.right >= first &&
      range.left <= last {
      nearest = if toward_lower {
        nearest.max(range.right.min(last))
      } else {
        nearest.min(range.left.max(first))
      }
    }
  }
  if self.cell_columns.get(row) is Some(columns) {
    let edge = if toward_lower { last } else { first }
    let index = match columns.binary_search(edge) {
      Ok(index) => index
      Err(index) => if toward_lower { index - 1 } else { index }
    }
    let step = if toward_lower { -1 } else { 1 }
    for i = index; i >= 0 && i < columns.length(); i = i + step {
      let column = columns[i]
      if (toward_lower && column <= nearest) ||
        (!toward_lower && column >= nearest) {
        break
      }
      work.spend()
      let address : Address = { row, column, }
      if self.cells[address.name()].blocks_text_overflow() {
        return Some(column)
      }
    }
  }
  if nearest >= first && nearest <= last {
    Some(nearest)
  } else {
    None
  }
}

///|
fn Session::screen_overflow_source(
  self : Session,
  sheet : Sheet,
  index : Int32,
  row : Int32,
  edge : Int32,
  toward_lower : Bool,
  columns : Axis,
  first : Int32,
  last : Int32,
  conditional : ConditionalRules,
  values : Map[(Int32, Address), Value],
  work : FormulaWork,
) -> Int32? raise @failure.Failure {
  guard sheet.cell_columns.get(row) is Some(occupied) &&
    (if toward_lower {
      edge > first && occupied[0] < edge
    } else {
      edge < last && occupied[occupied.length() - 1] > edge
    }) else {
    return None
  }
  let edge_address : Address = { row, column: edge, }
  work.spend()
  if sheet.cells
    .get(edge_address.name())
    .map(Cell::blocks_text_overflow)
    .unwrap_or(false) {
    return None
  }
  let boundary = if toward_lower { edge + 1 } else { edge - 1 }
  guard sheet.overflow_blocker(row, boundary, toward_lower, work, first~, last~)
    is Some(column) &&
    column != edge else {
    return None
  }
  let address : Address = { row, column, }
  guard columns.size(column) > 0 &&
    sheet.cells.get(address.name()) is Some(cell) &&
    !sheet.merges.any(range => range.contains(address)) else {
    return None
  }
  let value = values.get((index, address)).unwrap_or(cell.value)
  guard value is Text(text) && !text.is_empty() else { return None }
  let style = conditional.applied(
    self.styles[cell.style],
    address,
    self.sheets,
    index,
    values,
    work,
  )
  guard !style.wrap && !style.shrink && style.rotation == 0 else { return None }
  let alignment = style.text_alignment(value, false)
  let inward = if toward_lower != sheet.view.rtl { "left" } else { "right" }
  if alignment == inward || alignment == "center" {
    Some(column)
  } else {
    None
  }
}
