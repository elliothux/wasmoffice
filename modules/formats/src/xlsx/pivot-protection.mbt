///|
fn Session::maintain_pivots(
  self : Session,
  sheets : Array[Sheet],
  workbook : @xml.Document,
  calculation : Calculation,
  parts : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
  edited : Array[String],
  moved : Map[String, Range],
  removed~ : Array[String],
  cell_only~ : Bool = false,
) -> Unit raise @failure.Failure {
  let pivots = self.pivot_locations()
  if pivots.is_empty() {
    return
  }
  let mut work = 0
  let maintained : Set[String] = Set([])
  let tables = if pivots.any(pivot => pivot.sourceTable is Some(_)) {
    self.table_definitions(sheets, workbook, parts, removed~)
  } else {
    []
  }
  for pivot in pivots {
    if edited.contains(pivot.part) {
      continue
    }
    let before = self.sheets[self.sheet_index(pivot.sheet)]
    guard sheets.iter().find_first(sheet => sheet.id == pivot.sheet)
      is Some(after) else {
      @failure.reject(
        "protected-content", "Pivot worksheet removal requires pivot resource maintenance",
      )
    }
    if !edited.contains(pivot.part) {
      let destination = moved.get(pivot.part).unwrap_or(pivot.range)
      guard destination.right - destination.left ==
        pivot.range.right - pivot.range.left &&
        destination.bottom - destination.top ==
        pivot.range.bottom - pivot.range.top else {
        @failure.reject(
          "protected-content", "Pivot result moves must preserve their complete rectangle",
        )
      }
      let rows = destination.top - pivot.range.top
      let columns = destination.left - pivot.range.left
      let keys : Map[String, Bool] = Map([])
      work += before.cells.length() + after.cells.length()
      guard work <= 1048576 else {
        @failure.reject(
          "limit-exceeded", "Pivot edit inspection exceeds budget",
        )
      }
      if cell_only &&
        rows == 0 &&
        columns == 0 &&
        after.cells.changed_existing(before.cells) is Some(cells) {
        for cell in cells {
          if destination.contains(cell.address) {
            keys[cell.address.name()] = true
          }
        }
      } else {
        for
          (sheet, range, row_delta, column_delta) in [
            (before, pivot.range, 0, 0),
            (after, destination, rows, columns),
          ] {
          for _, cell in sheet.cells {
            if range.contains(cell.address) {
              keys[Address::{
                row: cell.address.row - row_delta,
                column: cell.address.column - column_delta,
              }.name()] = true
            }
          }
        }
      }
      for key in keys.keys() {
        let old = before.cells.get(key)
        let address = Address::parse(key)
        let next = after.cells.get(
          Address::{
            row: address.row + rows,
            column: address.column + columns,
          }.name(),
        )
        guard old.map(c => c.value).unwrap_or(Blank) ==
          next.map(c => c.value).unwrap_or(Blank) &&
          old.bind(c => c.formula) == next.bind(c => c.formula) else {
          @failure.reject(
            "protected-content", "Pivot result cells require a pivot command",
          )
        }
      }
    }
    let mut changed = false
    if pivot.sourceTable is Some(name) && !maintained.contains(name.to_upper()) {
      maintained.insert(name.to_upper())
      changed = self.maintain_pivot_table_source(
        pivot, sheets, tables, parts, edits,
      )
    }
    if pivot.sourceSheet is Some(source) && pivot.source is Some(range) {
      let old_index = self.sheet_index(source)
      guard sheets.search_by(sheet => sheet.id == source) is Some(next_index) else {
        @failure.reject(
          "protected-content", "Pivot source removal requires reference maintenance",
        )
      }
      let old_sheet = self.sheets[old_index]
      let next_sheet = sheets[next_index]
      let keys : Map[String, Bool] = Map([])
      work += old_sheet.cells.length() + next_sheet.cells.length()
      guard work <= 1048576 else {
        @failure.reject(
          "limit-exceeded", "Pivot source inspection exceeds budget",
        )
      }
      if cell_only &&
        old_index == next_index &&
        self.calculation is Some(previous) &&
        calculation.point_dependents is Some(_) &&
        physical_equal(calculation.order, previous.order) &&
        physical_equal(old_sheet.row_styles, next_sheet.row_styles) &&
        physical_equal(old_sheet.column_styles, next_sheet.column_styles) &&
        next_sheet.cells.changed_existing(old_sheet.cells) is Some(cells) {
        for cell in cells {
          if range.contains(cell.address) {
            keys[cell.address.name()] = true
          }
        }
        for (index, address) in calculation.changed_values {
          if index == next_index && range.contains(address) {
            keys[address.name()] = true
          }
        }
      } else {
        for sheet in [old_sheet, next_sheet] {
          for key, cell in sheet.cells {
            if range.contains(cell.address) {
              keys[key] = true
            }
          }
        }
      }
      for key in keys.keys() {
        let address = Address::parse(key)
        let old = self.calculation
          .bind(calc => calc.values.get((old_index, address)))
          .unwrap_or(
            old_sheet.cells.get(key).map(cell => cell.value).unwrap_or(Blank),
          )
        let next = calculation.values
          .get((next_index, address))
          .unwrap_or(
            next_sheet.cells.get(key).map(cell => cell.value).unwrap_or(Blank),
          )
        if old != next ||
          old_sheet.style_at(address) != next_sheet.style_at(address) {
          changed = true
          break
        }
      }
    }
    if pivot.sourceSheet is None || pivot.source is None {
      if pivot.sourceSheet is None && pivot.source is Some(_) {
        ignore(
          self.pivot_settings(
            pivot,
            shared=true,
            source_sheet=Some(pivot.sheet),
          ),
        )
        continue
      }
      for original in self.sheets {
        guard sheets.iter().find_first(sheet => sheet.id == original.id)
          is Some(candidate) else {
          @failure.reject(
            "protected-content", "Extended pivot source requires reference maintenance",
          )
        }
        for sheet in [original, candidate] {
          for key, _ in sheet.cells {
            work += 1
            guard work <= 1048576 else {
              @failure.reject(
                "limit-exceeded", "Pivot source inspection exceeds budget",
              )
            }
            let before = original.cells.get(key)
            let after = candidate.cells.get(key)
            guard before.map(cell => cell.value).unwrap_or(Blank) ==
              after.map(cell => cell.value).unwrap_or(Blank) &&
              before.bind(cell => cell.formula) ==
              after.bind(cell => cell.formula) &&
              original.style_at(Address::parse(key)) ==
              candidate.style_at(Address::parse(key)) else {
              @failure.reject(
                "protected-content", "Extended pivot source requires reference-aware cell editing",
              )
            }
          }
        }
      }
    }
    if changed {
      let original = parts
        .get(pivot.cache)
        .unwrap_or_else(() => self.part_xml(pivot.cache))
      let changes = metadata_changes(original.nodes()[0], [("invalid", "1")])
      if !changes.is_empty() {
        let (document, edit) = original.edit_source(changes)
        parts[pivot.cache] = document
        edits.push((pivot.cache, edit))
      }
    }
  }
}
