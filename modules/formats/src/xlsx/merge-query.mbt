///|
fn Sheet::merge_target(self : Sheet, range : Range) -> Range {
  if range.top == range.bottom && range.left == range.right {
    self.cell_range({ row: range.top, column: range.left, })
  } else {
    range
  }
}

///|
fn check_merge_markup(tree : Tree) -> Unit raise @failure.Failure {
  if tree.one(tree.root("worksheet").id, "mergeCells") is Some(container) {
    guard container.attributes
      .iter()
      .all(attribute => attribute.uri.is_empty() && attribute.name == "count") &&
      tree.children
      .get(container.id)
      .unwrap_or([])
      .all(node => {
        node.uri == spreadsheet_uri &&
        node.name == "mergeCell" &&
        node.attributes
        .iter()
        .all(attribute => attribute.uri.is_empty() && attribute.name == "ref") &&
        tree.children.get(node.id).unwrap_or([]).is_empty()
      }) else {
      @failure.reject(
        "protected-content", "Unknown merge metadata requires merge editing support",
      )
    }
  }
}

///|
fn Session::unmerge_reason(
  self : Session,
  sheet : Sheet,
  target : Range,
  tree? : Tree,
) -> String {
  if !self.read_only.is_empty() {
    return self.read_only
  }
  if sheet.locked {
    return "Worksheet is protected"
  }
  if (target.bottom - target.top + 1).to_int64() *
    (target.right - target.left + 1).to_int64() >
    4096L {
    return "Merge editing exceeds 4096 cells"
  }
  try {
    check_merge_markup(tree.unwrap_or_else(() => Tree::new(sheet.document)))
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Session::merge_reason(
  self : Session,
  sheet : Sheet,
  range : Range,
  tree? : Tree,
) -> String {
  let reason = self.unmerge_reason(sheet, range, tree?)
  if !reason.is_empty() {
    return reason
  }
  let reason = self.format_reason(sheet, range)
  if !reason.is_empty() {
    return reason
  }
  if range.top == range.bottom && range.left == range.right {
    return "Select two or more cells to merge"
  }
  try {
    let tree = tree.unwrap_or_else(() => Tree::new(sheet.document))
    // shortcut: Non-anchor links and table cells need ownership support before merging.
    for node in tree.children.get(tree.root("worksheet").id).unwrap_or([]) {
      if node.uri != spreadsheet_uri ||
        (
          ["extLst", "tableParts", "pivotTableParts"].contains(node.name) &&
          !tree.children.get(node.id).unwrap_or([]).is_empty()
        ) {
        return "Worksheet resources require merge editing support"
      }
      if node.name == "hyperlinks" {
        for link in tree.all(node.id, "hyperlink") {
          let linked = Range::parse(link.attribute("ref").unwrap_or(""))
          if linked.intersects(range) &&
            !(linked.top == range.top &&
            linked.bottom == range.top &&
            linked.left == range.left &&
            linked.right == range.left) {
            return "Non-anchor hyperlinks require merge ownership support"
          }
        }
      }
    }
    ignore(self.read_sheet_notes(sheet, allow_threads=true))
    self.check_thread_fallbacks(sheet, self.read_sheet_threads(sheet))
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Sheet::merge_discarded_cells(
  self : Sheet,
  target : Range,
  selected? : Array[Cell],
) -> Array[Cell] raise @failure.Failure {
  let occupied = (cell : Cell) => cell.value != Blank || cell.formula is Some(_)
  let anchor = Address::{ row: target.top, column: target.left, }
  if selected is Some(cells) {
    return cells.filter(cell => cell.address != anchor && occupied(cell))
  }
  let discarded : Array[Cell] = []
  for row in target.top..<=target.bottom {
    for column in target.left..<=target.right {
      let address = Address::{ row, column, }
      if address != anchor &&
        self.cells.get(address.name()) is Some(cell) &&
        occupied(cell) {
        discarded.push(cell)
      }
    }
  }
  discarded
}

///|
fn merge_overlap_reason(sheet : Sheet, targets : Array[Range]) -> String {
  if targets.is_empty() || targets.length() > 256 {
    return "Select 1 to 256 merge ranges"
  }
  let mut cells = 0L
  for index, target in targets {
    cells += (target.bottom - target.top + 1).to_int64() *
      (target.right - target.left + 1).to_int64()
    for previous in 0..<index {
      if targets[previous].intersects(target) {
        return "Merge ranges must not overlap"
      }
    }
  }
  if targets.length() > 1 && cells > 4096L {
    return "Merge editing exceeds 4096 cells"
  }
  for merge in sheet.merges {
    let mut found = false
    for target in targets {
      if merge.intersects(target) {
        if found {
          return "Merge ranges intersect the same merged cell"
        }
        found = true
      }
    }
  }
  ""
}

///|
fn Session::merging(
  self : Session,
  sheet : Sheet,
  range : Range,
  selected : Array[Cell],
  tree : Tree,
  prior : Array[Range],
) -> QueryMerging raise @failure.Failure {
  let targets = (prior + [range]).map(range => sheet.merge_target(range))
  let target = targets[targets.length() - 1]
  let overlap = merge_overlap_reason(sheet, targets)
  let mut merge_reason = overlap
  let mut unmerge_reason = overlap
  let mut merged = false
  let mut discarded = 0
  let mut discarded_notes = 0
  if overlap.is_empty() {
    let notes = self.read_sheet_notes(sheet, allow_threads=true) catch {
      @failure.Failure(..) => None
    }
    let mut count = sheet.merges.length()
    for area in targets {
      if merge_reason.is_empty() {
        merge_reason = self.merge_reason(sheet, area, tree~)
      }
      if unmerge_reason.is_empty() {
        unmerge_reason = self.unmerge_reason(sheet, area, tree~)
      }
      let affected = sheet.merges.filter(merge => merge.intersects(area))
      merged = merged || !affected.is_empty()
      if affected.length() == 1 && affected[0] == area {
        continue
      }
      count += 1 - affected.length()
      if merge_reason.is_empty() {
        let selected = if targets.length() == 1 && area == range {
          Some(selected)
        } else {
          None
        }
        discarded += sheet.merge_discarded_cells(area, selected?).length()
        discarded_notes += notes.map(n => n.merge_discarded(area)).unwrap_or(0)
      }
    }
    if merge_reason.is_empty() && count > 1024 {
      merge_reason = "Merged range count exceeds budget"
    }
  }
  {
    range: target.name(),
    ranges: targets.map(area => area.name()),
    merged,
    discarded,
    discardedNotes: discarded_notes,
    mergeReason: merge_reason,
    unmergeReason: unmerge_reason,
  }
}
