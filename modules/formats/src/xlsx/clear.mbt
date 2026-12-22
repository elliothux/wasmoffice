///|
/// Clears contents, formats, or all supported cell data in one history entry.
pub fn Session::clear(
  self : Session,
  revision : Int32,
  mode~ : String = "contents",
) -> Json raise @failure.Failure {
  if mode == "contents" {
    self.check_revision(
      revision,
      complete=!self.is_sparse_sheet(self.selection.0),
    )
    return self.clear_contents(revision)
  }
  self.check_revision(revision)
  guard ["contents", "formats", "all"].contains(mode) else {
    @failure.reject("invalid-operation", "Unknown cell clearing mode")
  }
  let (id, selected) = self.selection
  let index = self.sheet_index(id)
  let current = self.sheets[index]
  let target = current.merge_target(selected)
  let areas = self.selected_areas().map(area => current.merge_target(area))
  let multiple = areas.length() > 1
  let addresses = self.format_edit_addresses(
    current, areas, "Clear selection exceeds cell budget",
  )
  guard !multiple ||
    !current.merges.any(merge => areas.any(area => area.intersects(merge))) else {
    @failure.reject(
      "protected-content", "Multi-area clearing cannot change merged regions",
    )
  }
  let reason = sparkline_reason(current, self.sheets)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let (normal, styles, style_edits) = self.normal_style()
  guard styles[normal].diagnostic.is_empty() else {
    @failure.reject("protected-content", styles[normal].diagnostic)
  }
  let all = mode == "all"
  let updates : Map[String, CellContent] = Map([])
  let indices : Map[String, Int32] = Map([])
  let changed : Array[(Int32, Range)] = []
  for address in addresses {
    let key = address.name()
    let content = current.cells
      .get(key)
      .map(cell => cell.value != Blank || cell.formula is Some(_))
      .unwrap_or(false)
    if current.style_at(address) != normal || (all && content) {
      updates[key] = { value: Blank, formula: None, keep_shared: false, }
      indices[key] = normal
      if all && content {
        changed.push(
          (
            index,
            {
              top: address.row,
              bottom: address.row,
              left: address.column,
              right: address.column,
            },
          ),
        )
      }
    }
  }
  let mut document = current.document
  let edits : Array[(String, @xml.Edit)] = []
  if !updates.is_empty() {
    if all {
      current.expand_shared_updates(updates)
    }
    let (next, edit) = current.prepare(
      updates,
      styles=indices,
      preserve_values=!all,
    )
    document = next
    edits.push((id, edit))
  }
  for area in areas {
    let rules = clear_rules(
      document,
      area,
      all,
      sparklines=true,
      selected_cells=if multiple { Some(addresses) } else { None },
    )
    if !rules.is_empty() {
      let (next, edit) = document.edit_source(rules)
      document = next
      edits.push((id, edit))
    }
  }
  let selected_cell = (address : Address) => {
    areas.any(area => area.contains(address))
  }
  if all && current.sparklines.items.any(item => selected_cell(item.cell)) {
    let candidate = Sheet::read(
      id,
      current.name,
      current.state,
      document,
      self.strings,
      styles.length(),
    )
    let changes = candidate.sparkline_changes(
      candidate.sparklines.items.filter(item => !selected_cell(item.cell)),
    )
    let (next, edit) = document.edit_source(changes)
    document = next
    edits.push((id, edit))
  }
  let parts = self.parts.copy()
  if all {
    let threads = self.read_sheet_threads(current)
    self.check_thread_fallbacks(current, threads)
    if self.read_sheet_notes(current, allow_threads=true) is Some(notes) {
      let addresses : Map[String, Address?] = Map([])
      for note in notes.entries {
        if selected_cell(note.address) {
          addresses[note.address.name()] = None
        }
      }
      update_note_addresses(notes, addresses, parts, edits, threaded=true)
      update_thread_addresses(threads, addresses, parts, edits)
    }
  }
  if edits.is_empty() {
    return self.query()
  }
  for (path, document, edit) in style_edits {
    parts[path] = document
    edits.push((path, edit))
  }
  let sheets = self.sheets.copy()
  sheets[index] = Sheet::read(
    id,
    current.name,
    current.state,
    document,
    self.strings,
    styles.length(),
  )
  let calculation = if changed.is_empty() {
    self.calculation.unwrap()
  } else {
    self.calculate(sheets, self.calculation, changed, self.workbook)
  }
  if !changed.is_empty() {
    edits.append(
      self.cache_edits(sheets, calculation, style_count=styles.length()),
    )
  }
  if all {
    let comments = { ..self, sheets, parts, }
    comments.check_thread_fallbacks(
      sheets[index],
      comments.read_sheet_threads(sheets[index]),
    )
  }
  self.commit(
    sheets,
    self.workbook,
    calculation,
    edits,
    if multiple {
      self.selection
    } else {
      (id, target)
    },
    preserve_selection=multiple,
    parts~,
  )
  self.query()
}
