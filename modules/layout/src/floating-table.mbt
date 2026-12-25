///|
#derive(ToJson)
pub(all) struct TablePosition {
  horizontal : DrawingAxis
  vertical : DrawingAxis
  distance : CellMargins
  allowOverlap : Bool
}

///|
pub fn TablePosition::validate(
  self : TablePosition,
) -> Unit raise @failure.Failure {
  for (axis, horizontal) in [(self.horizontal, true), (self.vertical, false)] {
    let reference = match axis {
      Offset(reference, offset) => {
        guard offset.abs() <= 14400 else {
          @failure.reject("invalid-table", "Invalid floating table offset")
        }
        reference
      }
      Aligned(reference, align) => {
        guard (if horizontal {
          ["left", "center", "right", "inside", "outside"]
        } else {
          ["top", "center", "bottom"]
        }).contains(align) else {
          @failure.reject(
            "unsupported-layout", "Unsupported floating table alignment",
          )
        }
        reference
      }
    }
    guard ["page", "text", "margin"].contains(reference) else {
      @failure.reject(
        "unsupported-layout", "Unsupported floating table reference",
      )
    }
  }
  guard [
    self.distance.top,
    self.distance.right,
    self.distance.bottom,
    self.distance.left,
  ].all(value => value >= 0 && value <= 14400) else {
    @failure.reject("invalid-table", "Invalid floating table text distance")
  }
}

///|
fn TablePosition::left(
  self : TablePosition,
  sheet : PageSetup,
  column : PageSetup,
  physical : Int32,
  width : Double,
  inset : Double,
) -> Double {
  let axis = match self.horizontal {
    Aligned(reference, "inside" | "outside" as align) =>
      DrawingAxis::Aligned(
        reference,
        if (physical % 2 == 0) == (align == "inside") {
          "left"
        } else {
          "right"
        },
      )
    axis => axis
  }
  let adjustment = if axis is Offset(_, _) { inset } else { 0.0 }
  (axis.position(
    (0, sheet.width),
    (sheet.left, sheet.width - sheet.left - sheet.right),
    (column.left, column.width - column.left - column.right),
    width,
  ) -
  adjustment)
  .max(0)
  .min((sheet.width - width).max(0))
}

///|
fn Pagination::floating_table(
  self : Pagination,
  source : Table,
  position : TablePosition,
  cache : ParagraphCache,
  probe : TextProbe,
  profile : Map[String, String],
  images : Images,
  additive : Bool,
) -> Unit raise @failure.Failure {
  position.validate()
  guard !source
    .paragraphs()
    .any(p => {
      p.frame is Some(_) ||
      paragraph_has_break(p) ||
      p.spans.any(span => span.field.has_prefix("NOTE:"))
    }) else {
    @failure.reject(
      "unsupported-layout", "Floating table cell frames, breaks, or notes require anchored cell flow",
    )
  }
  if source.rows[0][0].get(0) is Some({ pageBreakBefore: true, .. }) &&
    !self.pages.last().unwrap().lines.is_empty() {
    self.sheet_break()
  }
  let columns = self.columns.count
  let initial = self.pages.length() - 1
  let physical = initial / columns
  let sheet = self.sheet_setup(physical)
  let table = { ..source, align: "left", indent: 0.0, }.fit_widths(
    probe,
    profile,
    self.page.width - self.page.left - self.page.right,
  )
  let inset = if table.legacyCellAlignment {
    table.cell_insets(0, 0).left
  } else {
    0.0
  }
  let table = { ..table, autoFit: false, legacyCellAlignment: false, }
  let width = table.widths.fold(init=0.0, (sum, cell) => sum + cell)
  guard width > 0 && width <= sheet.width else {
    @failure.reject("layout-overflow", "Floating table is wider than its page")
  }
  let aligned = position.vertical is Aligned(_, "center" | "bottom")
  let physical_obstacles = self.anchoredDrawings.get(physical).unwrap_or([])
  let height = if aligned ||
    !position.allowOverlap ||
    physical_obstacles.any(item => !item.allowOverlap) {
    let (_, height, _) = table.measure_nested(
      cache,
      probe,
      { width, height: 14400, top: 0, right: 0, bottom: 0, left: 0, },
      profile,
      additive,
    )
    height.min(sheet.height - sheet.top - sheet.bottom)
  } else {
    0.0
  }
  let x = position.left(sheet, self.page, physical, width, inset)
  let y = position.vertical
    .position(
      (0, sheet.height),
      (sheet.top, sheet.height - sheet.top - sheet.bottom),
      (self.y + self.after + self.gap, 0),
      if aligned {
        height
      } else {
        0.0
      },
    )
    .max(0)
  let first_height = table.start_height(
    cache,
    probe,
    {
      width,
      height: sheet.height,
      top: sheet.top,
      right: 0,
      bottom: sheet.bottom,
      left: 0,
    },
    profile,
    additive,
  )
  let obstacle : Border = { x, y, width, height: first_height.max(height), }
  let (start, dx, dy) = self.anchor_slot(
    initial,
    obstacle,
    position.allowOverlap,
  )
  let first_page = start / columns
  fn local_page(index : Int32) -> PageSetup {
    let page = self.sheet_setup(index)
    { ..page, width, left: 0, right: 0, }
  }
  let setups = self.pageSetups[first_page:].map(page => {
    ..page,
    width,
    left: 0,
    right: 0,
  })
  let fallback = (first_page + 1).max(self.pageSetups.length())
  let local_odd = if (fallback - first_page) % 2 == 1 {
    fallback
  } else {
    fallback + 1
  }
  let local_even = if local_odd == fallback { fallback + 1 } else { fallback }
  let area = Pagination::new(local_page(first_page), pageSetups=setups, setups=[
    local_page(first_page),
    local_page(local_odd),
    local_page(local_even),
  ])
  area.y = y + dy
  for row = 0; row < table.rows.length(); {
    let end = table.row_group_end(row)
    area.table_rows(cache, probe, table, row, end, profile, images, additive)
    continue end + 1
  }
  for index, content in area.pages {
    guard !content.cellAreas.is_empty() else { continue }
    let physical = first_page + index
    let slot = if index == 0 {
      start
    } else {
      physical * columns + start % columns
    }
    let sheet = self.sheet_setup(physical)
    let left = if index == 0 {
      x + dx
    } else {
      position.left(sheet, self.page_at(slot), physical, width, inset)
    }
    let (top, bottom) = content.cellAreas.fold(init=(sheet.height, 0.0), (
      bounds,
      cell,
    ) => (bounds.0.min(cell.y), bounds.1.max(cell.y + cell.height)))
    self.update_frame_wrap({
      page: physical,
      paragraph: table.id,
      start: -2,
      left: left - position.distance.left,
      right: left + width + position.distance.right,
      top: top - position.distance.top,
      bottom: bottom + position.distance.bottom,
      wrapping: "square",
      side: "bothSides",
      contour: [],
      distance: position.distance,
    })
    self.anchoredDrawings
    .get_or_init(physical, () => [])
    .push({
      bounds: { x: left, y: top, width, height: bottom - top, },
      allowOverlap: position.allowOverlap,
    })
    guard content.lines.length() <= 32768 - self.count else {
      @failure.reject("limit-exceeded", "Floating table line budget exceeded")
    }
    self.count += content.lines.length()
    let fragment = table_decoration(sheet.width, sheet.height)
    fragment.lines.append(content.lines.map(line => line.shifted(left, 0)))
    fragment.append_decoration(content, left, 0)
    if self.pages.get(slot) is Some(page) {
      page.lines.append(fragment.lines)
      page.append_decoration(fragment, 0, 0)
    } else {
      self.floatingTablePages.get_or_init(slot, () => []).push(fragment)
    }
  }
}

///|
fn Pagination::finish_floating_tables(
  self : Pagination,
) -> Unit raise @failure.Failure {
  let slots = self.floatingTablePages.keys().collect()
  slots.sort()
  for slot in slots {
    while slot >= self.pages.length() {
      self.next_page()
    }
    let page = self.pages[slot]
    for fragment in self.floatingTablePages[slot] {
      page.lines.append(fragment.lines)
      page.append_decoration(fragment, 0, 0)
    }
  }
  self.floatingTablePages.clear()
}
