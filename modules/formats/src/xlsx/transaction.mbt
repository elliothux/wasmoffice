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
  removed_media~ : Map[String, Bytes] = Map([]),
  media~ : Map[String, Bytes] = self.media,
  added_media~ : Map[String, Bytes] = Map([]),
  drawing_selection~ : (String, String)? = None,
  preserve_selection~ : Bool = false,
  table_edits~ : Array[String] = [],
  pivot_edits~ : Array[String] = [],
  pivot_moves~ : Map[String, Range] = Map([]),
  recalculate~ : Bool = false,
  external_bindings~ : Map[String, ExternalWorkbook] = self.external_bindings,
  external_history_bytes~ : Int64 = 0L,
  chart_inputs_changed~ : Bool = true,
  cell_changes~ : Array[(Int32, Range)]? = None,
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
  let before_removed = self.removed.copy()
  let removed_parts = self.removed.filter(name => {
    !parts.contains(name) && !media.contains(name)
  })
  for name in removed.keys() {
    if self.opc.names.contains(name.to_lower()) && !removed_parts.contains(name) {
      removed_parts.push(name)
    }
  }
  for name in removed_media.keys() {
    if self.opc.names.contains(name.to_lower()) && !removed_parts.contains(name) {
      removed_parts.push(name)
    }
  }
  let context = { ..self, removed: removed_parts, }
  let direct_edits = edits.length()
  self.maintain_pivots(
    sheets,
    workbook,
    calculation,
    parts,
    edits,
    pivot_edits,
    pivot_moves,
    removed=context.removed,
    cell_only=cell_changes is Some(_),
  )
  let chart_bindings = if !chart_inputs_changed {
    None
  } else if !recalculate &&
    edits.length() == direct_edits &&
    cell_changes is Some(changed) &&
    self.chart_bindings is Some(bindings) &&
    !chart_sources_changed(bindings, changed, calculation.changed_values) {
    Some(bindings)
  } else {
    Some(
      context.maintain_charts(
        sheets,
        workbook,
        calculation,
        parts,
        edits,
        media,
        recalculate~,
      ),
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
  if !styles_unchanged ||
    (
      !physical_equal(sheets, self.sheets) &&
      (
        cell_changes is None ||
        edits.any(entry => !sheets.any(sheet => sheet.id == entry.0))
      )
    ) {
    ignore(self.font_keys(styles~, tables=calculation.names.tables, parts~))
  }
  guard sheets.all(sheet => sheet.highest_cell_style < styles.length()) else {
    @failure.reject("malformed-xlsx", "Cell style is outside candidate styles")
  }
  let after_volatile = calculation.volatile_values(sheets)
  if !after_volatile.is_empty() {
    // Metadata edits can also recalculate volatile formulas.
    edits.append(
      self.cache_edits(sheets, calculation, style_count=styles.length()),
    )
  }
  let measured_rows : Map[String, MeasuredRows] = Map([])
  context.reflow_dimensions(
    sheets,
    calculation,
    styles,
    edits,
    font_context,
    fit_work,
    parts,
    workbook,
    fit_default_columns,
    retained?=if cell_changes is Some(_) &&
      styles_unchanged &&
      calculation.names.tables.is_empty() &&
      calculation.point_dependents is Some(_) {
      Some(measured_rows)
    } else {
      None
    },
  )
  let drawings = {
    ..context,
    workbook,
    media,
    styles,
    measured_rows,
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
  let media_bytes = added_media
    .values()
    .fold(init=0L, (sum, bytes) => sum + bytes.length().to_int64())
  let history_limit = 4194304 + ImageInputBytes
  let retained = payload + media_bytes + external_history_bytes
  guard retained <= history_limit.to_int64() else {
    @failure.reject("limit-exceeded", "Edit exceeds media history budget")
  }
  self.check_partial_calculation(sheets, calculation)
  self.validate(sheets, workbook~, parts~, removed=removed_parts, media~)
  let previous_reads = if cell_changes is Some(_) &&
    created is None &&
    deleted is None &&
    sheets.length() == self.sheets.length() &&
    sheets.iter2().iter().all(pair => pair.1.id == self.sheets[pair.0].id) {
    Some(self.read_cache())
  } else {
    None
  }
  let entry : History = {
    before_content_revision: self.content_revision,
    after_content_revision: self.revision + 1,
    view_only: false,
    before_volatile,
    after_volatile,
    before_external: self.external_bindings,
    after_external: external_bindings,
    edits,
    created,
    created_parts,
    deleted,
    removed,
    removed_media,
    before_removed,
    after_removed: removed_parts.copy(),
    added_media,
    bytes: retained.to_int(),
    before: before_selection,
    after: after_selection,
    before_picture: self.drawing_selection,
    after_picture: drawing_selection,
    sparse_deltas: [],
    sparse_cache_deltas: [],
    before_dimension: None,
    after_dimension: None,
    materialized_edits: None,
  }
  self.record_history(entry)
  self.workbook = workbook
  self.parts = parts
  self.media = media
  self.removed = removed_parts
  self.sheets = sheets
  self.styles = styles
  self.calculation = Some(calculation)
  self.external_bindings = external_bindings
  self.measured_rows = measured_rows
  self.chart_bindings = chart_bindings
  self.font_context = font_context
  self.restore_selection(after_selection)
  self.drawing_selection = drawing_selection
  self.grid = None
  self.udf.pending = None
  self.revision += 1
  self.content_revision = self.revision
  if previous_reads is Some(previous) {
    self.retain_cell_read_cache(previous)
  }
}

///|
fn Session::record_history(self : Session, entry : History) -> Unit {
  for item in self.redo {
    self.history_bytes -= item.bytes
  }
  self.redo.clear()
  if self.capture_batch_history {
    self.history.push(entry)
    let next_bytes = self.history_bytes.to_int64() + entry.bytes.to_int64()
    self.history_bytes = next_bytes.min(2147483647L).to_int()
    return
  }
  let limit = 4194304 + ImageInputBytes
  while self.history.length() >= 100 || entry.bytes > limit - self.history_bytes {
    self.history_bytes -= self.history.remove(0).bytes
  }
  self.history.push(entry)
  self.history_bytes += entry.bytes
}

///|
fn Session::trim_history_to_budget(
  self : Session,
  keep_last_history : Bool,
) -> Unit {
  let limit = 4194304 + ImageInputBytes
  let min_history = if keep_last_history { 1 } else { 0 }
  let min_redo = if keep_last_history { 0 } else { 1 }
  while self.history_bytes > limit && self.history.length() > min_history {
    self.history_bytes -= self.history.remove(0).bytes
  }
  while self.history_bytes > limit && self.redo.length() > min_redo {
    self.history_bytes -= self.redo.remove(0).bytes
  }
}

///|
fn chart_sources_changed(
  bindings : Array[(Int32, Range)],
  cells : Array[(Int32, Range)],
  formulas : Array[(Int32, Address)],
) -> Bool {
  bindings.any(binding => {
    let (sheet, range) = binding
    cells.any(cell => cell.0 == sheet && range.intersects(cell.1)) ||
    formulas.any(formula => formula.0 == sheet && range.contains(formula.1))
  })
}
