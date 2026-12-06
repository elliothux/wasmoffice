///|
fn Session::commit(
  self : Session,
  sheets : Array[Sheet],
  workbook : @xml.Document,
  calculation : Calculation,
  edits : Array[(String, @xml.Edit)],
  after : (String, Range),
  parts~ : Map[String, @xml.Document] = self.parts,
  created~ : Sheet? = None,
  created_parts~ : Map[String, @xml.Document] = Map([]),
  deleted~ : Sheet? = None,
  removed~ : Map[String, @xml.Document] = Map([]),
  media~ : Map[String, Bytes] = self.media,
  added_media~ : Map[String, Bytes] = Map([]),
  drawing_selection~ : (String, String)? = None,
  preserve_selection~ : Bool = false,
  table_edits~ : Array[String] = [],
  pivot_edits~ : Array[String] = [],
  pivot_moves~ : Map[String, Range] = Map([]),
  recalculate~ : Bool = false,
  chart_inputs_changed~ : Bool = true,
  font_context~ : (@layout.TextProbe, Map[String, String])? = self.font_context,
  fit_default_columns~ : (Int32, Array[String])? = None,
  fit_work~ : FitWork = {
    axes: 0,
    cells: 0,
    units: 0,
    formulas: self.formula_work(names=calculation.names),
  },
) -> Unit raise @failure.Failure {
  guard self.workbook.nodes()[0].uri != strict_spreadsheet_uri else {
    @failure.reject("protected-content", self.read_only)
  }
  let parts = parts.copy()
  let removed_parts = self.removed.copy()
  for name in removed.keys() {
    if self.opc.names.contains(name.to_lower()) {
      removed_parts.push(name)
    }
  }
  let context = { ..self, removed: removed_parts, }
  self.maintain_pivots(
    sheets,
    workbook,
    calculation,
    parts,
    edits,
    pivot_edits,
    pivot_moves,
    removed=context.removed,
  )
  if chart_inputs_changed {
    context.maintain_charts(
      sheets,
      workbook,
      calculation,
      parts,
      edits,
      media,
      recalculate~,
    )
  }
  self.protect_table_cells(sheets, calculation.names.tables, edited=table_edits)
  guard self.revision < 2147483647 else {
    @failure.reject("limit-exceeded", "Workbook revision exhausted")
  }
  let styles_unchanged = (match
      (parts.get("xl/styles.xml"), self.parts.get("xl/styles.xml")) {
      (None, None) => true
      (Some(a), Some(b)) => physical_equal(a, b)
      _ => false
    }) &&
    !created_parts.contains("xl/styles.xml") &&
    !removed.contains("xl/styles.xml")
  let styles = if styles_unchanged {
    self.styles
  } else {
    self.styles_from_parts(parts)
  }
  if !styles_unchanged || !physical_equal(sheets, self.sheets) {
    ignore(self.font_keys(styles~, tables=calculation.names.tables, parts~))
    guard sheets.all(sheet => {
      sheet.cells.values().all(cell => cell.style < styles.length())
    }) else {
      @failure.reject(
        "malformed-xlsx", "Cell style is outside candidate styles",
      )
    }
  }
  let after_volatile = calculation.volatile_values(sheets)
  if !after_volatile.is_empty() {
    // Metadata edits can also recalculate volatile formulas.
    edits.append(
      self.cache_edits(sheets, calculation, style_count=styles.length()),
    )
  }
  context.reflow_dimensions(
    sheets, calculation, styles, edits, font_context, fit_work, parts, workbook,
    fit_default_columns,
  )
  let drawings = {
    ..context,
    workbook,
    media,
    styles,
    calculation: Some(calculation),
  }
  drawings.reflow_pictures(self, sheets, parts, edits, font_context)
  let payload = edits
    .iter()
    .fold(init=0L, (sum, entry) => sum + entry.1.payload_bytes()) +
    created
    .map(sheet => sheet.document.source().length().to_int64() * 2)
    .unwrap_or(0L) +
    created_parts
    .values()
    .fold(init=0L, (sum, document) => {
      sum + document.source().length().to_int64() * 2
    }) +
    added_media
    .values()
    .fold(init=0L, (sum, bytes) => sum + bytes.length().to_int64()) +
    removed
    .values()
    .fold(init=0L, (sum, document) => {
      sum + document.source().length().to_int64() * 2
    })
  let before_volatile = self.calculation
    .map(c => c.volatile_values(self.sheets))
    .unwrap_or(Map([]))
  let before_selection = self.selection_snapshot()
  let after_selection = self.selection_after_edit(after, preserve_selection)
  let payload = payload +
    volatile_history_bytes(before_volatile) +
    volatile_history_bytes(after_volatile) +
    before_selection.history_bytes() +
    after_selection.history_bytes()
  guard payload <= 4194304 else {
    @failure.reject("limit-exceeded", "Edit exceeds history payload budget")
  }
  self.check_partial_calculation(sheets, calculation)
  self.validate(sheets, workbook~, parts~, removed=removed_parts, media~)
  for item in self.redo {
    self.history_bytes -= item.bytes
  }
  self.redo.clear()
  let entry : History = {
    before_content_revision: self.content_revision,
    after_content_revision: self.revision + 1,
    before_volatile,
    after_volatile,
    edits,
    created,
    created_parts,
    deleted,
    removed,
    added_media,
    bytes: payload.to_int(),
    before: before_selection,
    after: after_selection,
    before_picture: self.drawing_selection,
    after_picture: drawing_selection,
  }
  while self.history.length() >= 100 ||
        entry.bytes > 4194304 - self.history_bytes {
    self.history_bytes -= self.history.remove(0).bytes
  }
  self.history.push(entry)
  self.history_bytes += entry.bytes
  self.workbook = workbook
  self.parts = parts
  self.media = media
  self.removed = removed_parts
  self.sheets = sheets
  self.styles = styles
  self.calculation = Some(calculation)
  self.font_context = font_context
  self.restore_selection(after_selection)
  self.drawing_selection = drawing_selection
  self.grid = None
  self.revision += 1
  self.content_revision = self.revision
}
