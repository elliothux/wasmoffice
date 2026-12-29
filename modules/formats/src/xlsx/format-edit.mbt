///|
fn Session::format_area_reason(
  self : Session,
  sheet : Sheet,
  range : Range,
) -> String {
  if sheet.is_chart() {
    return "Chart sheets have no cell formatting"
  }
  if !self.read_only.is_empty() {
    return self.read_only
  }
  if sheet.locked {
    return "Worksheet is protected"
  }
  if (range.bottom - range.top + 1).to_int64() *
    (range.right - range.left + 1).to_int64() >
    CellFragmentCells.to_int64() {
    return "Formatting exceeds \{CellFragmentCells} cells"
  }
  for merge in sheet.merges {
    if merge.intersects(range) && !range.covers(merge) {
      return "Formatting must include complete merged cells"
    }
  }
  ""
}

///|
fn Session::format_cell_reason(
  self : Session,
  sheet : Sheet,
  address : Address,
  allow_rich~ : Bool = false,
) -> String {
  try {
    if sheet.cells.get(address.name()) is Some(cell) {
      if !cell.read_only.is_empty() &&
        !(allow_rich && cell.read_only == rich_cell_reason) {
        return cell.read_only
      }
      return self.styles[cell.style].diagnostic
    }
    self.styles[sheet.style_at(address)].diagnostic
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Session::format_reason(
  self : Session,
  sheet : Sheet,
  range : Range,
  allow_rich~ : Bool = false,
) -> String {
  let reason = self.format_area_reason(sheet, range)
  if !reason.is_empty() {
    return reason
  }
  for row in range.top..<=range.bottom {
    for column in range.left..<=range.right {
      let address : Address = { row, column, }
      let reason = self.format_cell_reason(sheet, address, allow_rich~)
      if !reason.is_empty() {
        return reason
      }
    }
  }
  ""
}

///|
fn Session::areas_format_reason(
  self : Session,
  sheet : Sheet,
  areas : Array[Range],
  addresses : Array[Address],
) -> String {
  for area in areas {
    let reason = self.format_area_reason(sheet, area)
    if !reason.is_empty() {
      return reason
    }
  }
  for address in addresses {
    let reason = self.format_cell_reason(sheet, address)
    if !reason.is_empty() {
      return reason
    }
  }
  ""
}

///|
fn Session::format_edit_addresses(
  self : Session,
  sheet : Sheet,
  areas : Array[Range],
  budget_message : String,
) -> Array[Address] raise @failure.Failure {
  if areas.length() == 1 {
    let reason = self.format_reason(sheet, areas[0])
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
  }
  guard bounded_area_cells(areas, CellFragmentCells) is Some(addresses) else {
    @failure.reject("limit-exceeded", budget_message)
  }
  if areas.length() > 1 {
    let reason = self.areas_format_reason(sheet, areas, addresses)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
  }
  addresses
}

///|
fn Session::new_styles_part(
  self : Session,
) -> (String, Array[(String, @xml.Document, @xml.Edit)]) raise @failure.Failure {
  let directory = self.main.split("/").map(v => v.to_owned()).to_array()
  ignore(directory.pop())
  let prefix = if directory.is_empty() { "" } else { directory.join("/") + "/" }
  let links = self.relationships()
  let mut index = 0
  let mut part = ""
  let mut id = ""
  while true {
    part = prefix +
      "styles" +
      (if index == 0 { "" } else { index.to_string() }) +
      ".xml"
    id = "odStyles\{index}"
    if !self.opc.names.contains(part.to_lower()) &&
      !self.parts.contains(part) &&
      !links.iter().any(link => link.owner == self.main && link.id == id) {
      break
    }
    index += 1
    guard index <= self.budget.entries else {
      @failure.reject("limit-exceeded", "Cell style identity budget exceeded")
    }
  }
  let edits : Array[(String, @xml.Document, @xml.Edit)] = []
  for
    (path, markup) in [
      (
        workbook_relations(self.main),
        "<od:Relationship xmlns:od=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{id}\" Type=\"\{relationship_uri}styles\" Target=\"/\{escaped_attribute(part)}\"/>",
      ),
      (
        "[Content_Types].xml",
        "<od:Override xmlns:od=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{escaped_attribute(part)}\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>",
      ),
    ] {
    let document = self.part_xml(path)
    let (updated, edit) = document.edit_source([
      insertion(document.nodes()[0], markup),
    ])
    edits.push((path, updated, edit))
  }
  (part, edits)
}

///|
/// Applies only the specified cell properties, keeping values and shared source styles intact.
pub fn Session::format_cells(
  self : Session,
  revision : Int32,
  patch : CellFormat,
) -> Json raise @failure.Failure {
  let sheet = self.sheets[self.sheet_index(self.selection.0)]
  let target = sheet.merge_target(self.selection.1)
  let areas = self.selected_areas()
  let borders = [patch.left, patch.right, patch.top, patch.bottom].any(edge => {
    edge is Some(_)
  })
  if areas.length() > 1 {
    return self.format_pattern(
      revision,
      [[patch]],
      target,
      areas=areas.map(area => sheet.merge_target(area)),
      merged_borders=borders,
    )
  }
  if borders && sheet.merges.any(range => range.intersects(target)) {
    self.check_revision(revision)
    let reason = self.format_reason(sheet, target)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    let pattern : Array[Array[CellFormat]] = []
    for row in target.top..<=target.bottom {
      let line : Array[CellFormat] = []
      for column in target.left..<=target.right {
        let address : Address = { row, column, }
        line.push(patch.for_merged_cell(address, sheet.cell_range(address)))
      }
      pattern.push(line)
    }
    self.format_pattern(revision, pattern, target)
  } else {
    self.format_pattern(revision, [[patch]], target)
  }
}

///|
fn Session::format_pattern(
  self : Session,
  revision : Int32,
  pattern : Array[Array[CellFormat]],
  target : Range,
  merges~ : Array[Range]? = None,
  areas~ : Array[Range] = [target],
  merged_borders~ : Bool = false,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let patches : Array[CellFormat] = []
  let positions : Array[Int32] = []
  let pool : Map[CellFormat, Int32] = Map([])
  for row in pattern {
    for patch in row {
      patch.validate()
      let id = if pool.get(patch) is Some(id) {
        id
      } else {
        let id = patches.length()
        patches.push(patch)
        pool[patch] = id
        id
      }
      positions.push(id)
    }
  }
  let sheet = self.selection.0
  let index = self.sheet_index(sheet)
  let current = self.sheets[index]
  let addresses = self.format_edit_addresses(
    current, areas, "Formatting selection exceeds cell budget",
  )
  let multiple = areas.length() > 1
  let originals : Map[String, (Int32, Int32)] = Map([])
  let table_styles = self.table_styles(
    current,
    self.formula_work(origin=self.focus),
    self.parts,
  )
  guard table_styles.reason.is_empty() ||
    !table_styles.tables.any(table => {
      areas.any(area => table.range.intersects(area))
    }) else {
    @failure.reject("protected-content", table_styles.reason)
  }
  for address in addresses {
    let style = current.style_at(address)
    let id = if multiple {
      positions[0]
    } else {
      positions[(address.row - target.top) %
      pattern.length() *
      pattern[0].length() +
      (address.column - target.left) % pattern[0].length()]
    }
    let patch = if merged_borders {
      patches[id].for_merged_cell(address, current.cell_range(address))
    } else {
      patches[id]
    }
    let base = table_styles.applied(self.styles[style], current, address)
    let changed = {
      ..patch.applied(base),
      border_priority: base.border_priority,
    }
    let changed_borders = changed.borders.copy()
    for side, edge in [patch.left, patch.right, patch.top, patch.bottom] {
      if edge is Some({ style: "none", .. }) &&
        self.styles[style].borders[side].style == "none" {
        changed_borders[side] = base.borders[side]
      }
    }
    let changed = { ..changed, borders: changed_borders, }
    if changed != base {
      if changed.font != base.font && self.font_context is Some(probe) {
        let identity = match probe.resolve_font_identity(changed.font) {
          Some(identity) => identity
          None =>
            @failure.reject(
              "missing-font",
              "Missing font profile mapping: " + changed.font,
            )
        }
        ignore(probe.font_index(identity))
      }
      let patch = if table_styles.reason.is_empty() &&
        table_styles.tables.any(table => {
          table.style == Some("TableStyleMedium2") &&
          table.range.contains(address)
        }) {
        patch.for_table(base)
      } else {
        patch
      }
      let id = if pool.get(patch) is Some(id) {
        id
      } else {
        let id = patches.length()
        patches.push(patch)
        pool[patch] = id
        id
      }
      originals[address.name()] = (style, id)
    }
  }
  if originals.is_empty() && merges.unwrap_or(current.merges) == current.merges {
    return if multiple || target.name() == self.selection.1.name() {
      self.query()
    } else {
      self.select(revision, sheet, target.name())
    }
  }
  let plan = if originals.is_empty() {
    None
  } else {
    Some(self.derive_formats(originals, patches))
  }
  let updates : Map[String, CellContent] = Map([])
  for name in originals.keys() {
    updates[name] = { value: Blank, formula: None, keep_shared: true, }
  }
  let edits = plan.map(plan => plan.edits.copy()).unwrap_or([])
  let mut document = current.document
  if plan is Some(plan) {
    let (next, edit) = current.prepare(
      updates,
      styles=plan.indices,
      preserve_values=true,
    )
    document = next
    edits.push((current.id, edit))
  }
  if merges is Some(ranges) && ranges != current.merges {
    let (next, edit) = fill_merge_changes(document, ranges)
    document = next
    edits.push((current.id, edit))
  }
  let styles = plan.map(plan => plan.styles).unwrap_or(self.styles)
  let sheets = self.sheets.copy()
  sheets[index] = Sheet::read(
    current.id,
    current.name,
    current.state,
    document,
    self.strings,
    styles.length(),
  )
  self.commit(
    sheets,
    self.workbook,
    self.calculation.unwrap(),
    edits,
    if multiple {
      self.selection
    } else {
      (sheet, target)
    },
    preserve_selection=multiple,
    parts=plan.map(plan => plan.parts).unwrap_or(self.parts),
    created_parts=plan.map(plan => plan.created_parts).unwrap_or(Map([])),
  )
  self.query()
}
