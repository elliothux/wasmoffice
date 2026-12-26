///|
const MaxSparseOverlayBytes : Int64 = 8388608L

///|
fn preview_sparse_history_maps(
  sheet : Sheet,
  entry : History,
  redo : Bool,
) -> (
  @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
  @sorted_map.SortedMap[(Int32, Int32), Value],
) {
  let next_edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit] = @sorted_map.SortedMap([],
  )
  for k, v in sheet.sparse_edits {
    next_edits[k] = v
  }
  let deltas = if redo {
    entry.sparse_deltas
  } else {
    entry.sparse_deltas.rev()
  }
  for delta in deltas {
    let coord = (delta.address.row, delta.address.column)
    let target = if redo { delta.after_edit } else { delta.before_edit }
    match target {
      Some(edit) => next_edits[coord] = edit
      None => next_edits.remove(coord)
    }
  }
  let next_caches : @sorted_map.SortedMap[(Int32, Int32), Value] = @sorted_map.SortedMap([],
  )
  for k, v in sheet.sparse_cache_edits {
    next_caches[k] = v
  }
  for delta in entry.sparse_cache_deltas {
    if delta.sheet_id == sheet.id {
      let coord = (delta.address.row, delta.address.column)
      let target = if redo { delta.after_cache } else { delta.before_cache }
      match target {
        Some(v) => next_caches[coord] = v
        None => next_caches.remove(coord)
      }
    }
  }
  (next_edits, next_caches)
}

///|
fn Session::try_replace_sparse(
  self : Session,
  index : Int32,
  sheet : String,
  range : String,
  values : Array[Array[String]],
  literal : Bool,
  accept_warnings : Bool,
) -> Json? raise @failure.Failure {
  let parsed = Range::parse(range)
  let all_plain = values.all(row => {
    row.all(text => literal || !text.has_prefix("="))
  })
  let count = (parsed.bottom - parsed.top + 1).to_int64() *
    (parsed.right - parsed.left + 1).to_int64()
  guard all_plain &&
    count <= RectangularEditCells.to_int64() &&
    values.length() == parsed.bottom - parsed.top + 1 &&
    values.all(row => row.length() == parsed.right - parsed.left + 1) else {
    return None
  }
  let audit = self.ensure_sparse_audit(index)
  // P2 #19: Full-check workbooks (e.g. shared formulas, dynamic arrays) go straight to ordinary transaction.
  if audit.requires_full_check {
    return None
  }
  let current = self.sheets[index]
  let target = if count == 1L {
    let merged = current.cell_range({ row: parsed.top, column: parsed.left, })
    {
      top: merged.top,
      bottom: merged.top,
      left: merged.left,
      right: merged.left,
    }
  } else {
    guard !current.merges.any(merge => merge.intersects(parsed)) else {
      @failure.reject(
        "protected-content", "Rectangular writes cannot intersect merged cells",
      )
    }
    parsed
  }
  // Batch-read raw baseline cells, row styles, and byte lengths across the rectangle in one pass.
  let raw_baseline = match self.row_blocks {
    Some(blocks) if blocks.part == current.id &&
      blocks.baseline_cache is Some((rev, wv, rng, cached)) &&
      rev == self.revision &&
      wv == blocks.window_version &&
      rng == target => cached
    _ => {
      let read = self.read_sparse_rect_raw(
        index,
        target,
        max_cells=RectangularEditCells,
        collect_row_meta=true,
      )
      if self.row_blocks is Some(blocks) && blocks.part == current.id {
        blocks.baseline_cache = Some(
          (self.revision, blocks.window_version, target, read),
        )
      }
      read
    }
  }
  let refreshed = self.sheets[index]
  let baseline = overlay_sparse_rect(refreshed, target, raw_baseline.cells)
  let mut units = 0
  let updates : Map[String, CellContent] = Map([])
  for r, fields in values {
    for c, text in fields {
      let address : Address = { row: target.top + r, column: target.left + c, }
      let coord = (address.row, address.column)
      let base_cell = baseline.get(coord)
      let resolved_style = match base_cell {
        Some(cell) => cell.style
        None =>
          match raw_baseline.row_styles.get(address.row) {
            Some(rs) => rs
            None => refreshed.style_at(address)
          }
      }
      let reason = self.cell_edit_reason(
        refreshed,
        address,
        style=Some(resolved_style),
      )
      guard reason.is_empty() else {
        @failure.reject("protected-content", reason)
      }
      if base_cell is Some({ read_only: cell_reason, .. }) &&
        !cell_reason.is_empty() {
        @failure.reject("protected-content", cell_reason)
      }
      guard text.length() <= RectangularEditTextUnits - units else {
        @failure.reject("limit-exceeded", "Edit input exceeds UTF-16 budget")
      }
      units += text.length()
      let (value, _) = parsed_cell_input(text, literal)
      let key = address.name()
      let has_formula = base_cell.bind(cell => cell.formula) is Some(_)
      let prev_val = base_cell.map(cell => cell.value).unwrap_or(Blank)
      if has_formula || prev_val != value.value {
        updates[key] = value
      }
    }
  }
  if updates.is_empty() {
    return Some(
      self.query_with_prefetched(
        sheet=Some(sheet),
        range=Some(target.name()),
        prefetched=Some(
          (baseline, raw_baseline.row_styles, raw_baseline.hidden_rows),
        ),
      ),
    )
  }
  if self.commit_sparse_cells(
      index, audit, raw_baseline, baseline, updates, target, accept_warnings,
    ) {
    let post_cells = overlay_sparse_rect(
      self.sheets[index],
      target,
      raw_baseline.cells,
    )
    return Some(
      self.query_with_prefetched(
        sheet=Some(sheet),
        range=Some(target.name()),
        prefetched=Some(
          (post_cells, raw_baseline.row_styles, raw_baseline.hidden_rows),
        ),
      ),
    )
  }
  None
}

///|
fn Session::commit_sparse_cells(
  self : Session,
  sheet_index : Int32,
  audit : SparseAudit,
  raw_baseline : SparseRectResult,
  baseline : Map[(Int32, Int32), Cell],
  updates : Map[String, CellContent],
  target : Range,
  accept_warnings : Bool,
) -> Bool raise @failure.Failure {
  let saved_sheet = self.sheets[sheet_index]
  let sparse_deltas : Array[SparseHistoryDelta] = []
  let changed_coords : Array[(Int32, Int32)] = []
  let next_edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit] = @sorted_map.SortedMap([],
  )
  for k, v in saved_sheet.sparse_edits {
    next_edits[k] = v
  }
  for key, content in updates {
    let address = Address::parse(key)
    let coord = (address.row, address.column)
    let base_cell = baseline.get(coord)
    let resolved_style = match base_cell {
      Some(cell) => cell.style
      None =>
        match raw_baseline.row_styles.get(address.row) {
          Some(rs) => rs
          None => saved_sheet.style_at(address)
        }
    }
    let reason = self.cell_edit_reason(
      saved_sheet,
      address,
      style=Some(resolved_style),
    )
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    // Reject formula/array/shared cells on the sparse sheet so full transaction owns them.
    if base_cell.bind(c => c.formula) is Some(_) {
      return false
    }
    let before_edit = saved_sheet.sparse_edits.get(coord)
    let before_value = base_cell.map(c => c.value).unwrap_or(Blank)
    let style = match before_edit {
      Some(edit) => edit.style()
      None => resolved_style
    }
    let original_shared = match before_edit {
      Some(edit) => edit.is_shared_override()
      None => base_cell.bind(c => c.shared) is Some(_)
    }
    let after_edit : SparseCellEdit? = match content.value {
      Blank =>
        if raw_baseline.cells.contains(coord) {
          Some(Cleared(style~, original_shared~))
        } else {
          None
        }
      value => Some(Written(value~, style~, original_shared~))
    }
    match after_edit {
      Some(edit) => next_edits[coord] = edit
      None => next_edits.remove(coord)
    }
    sparse_deltas.push({
      sheet_id: saved_sheet.id,
      address,
      before_edit,
      after_edit,
      before_value,
      after_value: content.value,
      existed_in_raw: raw_baseline.cells.contains(coord),
      row_existed_in_raw: raw_baseline.existing_rows.contains(address.row),
    })
    changed_coords.push(coord)
  }
  if sparse_deltas.is_empty() {
    return true
  }
  let cur_deltas : Array[(Int32, Int32, Value)] = sparse_deltas.map(d => {
    (d.address.row, d.address.column, d.after_value)
  })
  cur_deltas.sort_by((a, b) => (a.0, a.1).compare((b.0, b.1)))
  if self.row_blocks is Some(blocks) && blocks.part == saved_sheet.id {
    if blocks.candidate_rev != self.revision ||
      blocks.candidate_deltas != cur_deltas {
      blocks.agg_scan = None
      blocks.agg_cache.clear()
      blocks.rect_scan = None
      blocks.budget_scan = None
      blocks.candidate_rev = self.revision
      blocks.candidate_deltas = cur_deltas
      blocks.candidate_point_work = 0
      if saved_sheet.sparse_audit is Some(a) {
        a.point_cache.clear()
        a.unsupported_points.clear()
        blocks.audit_resident_bytes = sparse_audit_bytes(a, saved_sheet)
      }
    }
  }
  // Prepare candidate sheet without mutating `self.sheets` beyond the isolated eval/validation block.
  let candidate_sheet = { ..saved_sheet, sparse_edits: next_edits, }
  let overlay_cells : Map[String, Cell] = Map([])
  for name, cell in saved_sheet.cells.iter2() {
    overlay_cells[name] = cell
  }
  let overlay_cols : Map[Int32, Array[Int32]] = Map([])
  for row, cols in saved_sheet.cell_columns {
    overlay_cols[row] = cols.copy()
  }
  let (win_min, win_max) = match self.row_blocks {
    Some(blocks) if blocks.part == saved_sheet.id =>
      window_row_bounds(blocks, blocks.installed_span)
    _ => (1, WorksheetRows)
  }
  for delta in sparse_deltas {
    if delta.address.row < win_min || delta.address.row > win_max {
      continue
    }
    let key = delta.address.name()
    match delta.after_edit {
      Some(Cleared(style~, ..)) => {
        overlay_cells[key] = make_cleared_cell(delta.address, style)
        let cols = overlay_cols.get_or_init(delta.address.row, () => [])
        if !cols.contains(delta.address.column) {
          cols.push(delta.address.column)
          cols.sort()
        }
      }
      Some(Written(..) as edit) => {
        overlay_cells[key] = make_sparse_cell(delta.address, edit)
        let cols = overlay_cols.get_or_init(delta.address.row, () => [])
        if !cols.contains(delta.address.column) {
          cols.push(delta.address.column)
          cols.sort()
        }
      }
      None => {
        overlay_cells.remove(key)
        if overlay_cols.get(delta.address.row) is Some(cols) {
          if cols.search(delta.address.column) is Some(i) {
            ignore(cols.remove(i))
          }
        }
      }
    }
  }
  let candidate_overlay = {
    ..candidate_sheet,
    cells: CellGrid::from_cells(overlay_cells),
    cell_columns: overlay_cols,
  }
  let candidate_sheets = self.sheets.copy()
  candidate_sheets[sheet_index] = candidate_overlay
  let clear_scans = () => {
    audit.point_cache.clear()
    audit.unsupported_points.clear()
    if self.row_blocks is Some(blocks) && blocks.part == saved_sheet.id {
      blocks.agg_scan = None
      blocks.agg_cache.clear()
      blocks.rect_scan = None
      blocks.area_cache = None
      blocks.baseline_cache = None
      blocks.frozen_heights_cache = None
      blocks.budget_scan = None
      blocks.candidate_rev = -1
      blocks.candidate_deltas.clear()
      blocks.candidate_point_work = 0
      blocks.audit_resident_bytes = sparse_audit_bytes(audit, saved_sheet)
      blocks.record_metrics()
    }
  }
  let eval = {
    self.sheets[sheet_index] = candidate_overlay
    errdefer {
      self.sheets[sheet_index] = saved_sheet
    }
    let result = self.sparse_evaluate(sheet_index, audit, changed_coords) catch {
      @failure.Failure(code="source-range-required", ..) as err => raise err
      err => {
        clear_scans()
        raise err
      }
    }
    self.sheets[sheet_index] = saved_sheet
    result
  }
  let (cache_deltas, other_updates) = match eval {
    Ok(result) => result
    Err(_) => {
      clear_scans()
      return false
    }
  }
  // Build candidate values for validation on the candidate view.
  let candidate_values : Map[(Int32, Address), Value] = Map([])
  for delta in sparse_deltas {
    candidate_values[(sheet_index, delta.address)] = delta.after_value
  }
  for delta in cache_deltas {
    if delta.sheet_index == sheet_index {
      if delta.after_cache is Some(v) {
        candidate_values[(sheet_index, delta.address)] = v
      }
    }
  }
  for other_idx, other_map in other_updates {
    for addr_key, content in other_map {
      candidate_values[(other_idx, Address::parse(addr_key))] = content.value
    }
  }
  let has_out_of_window = saved_sheet.has_validation_markup &&
    sparse_deltas.any(d => d.address.row < win_min || d.address.row > win_max)
  let validation_sheets = if has_out_of_window {
    let val_cells : Map[String, Cell] = Map([])
    for name, cell in overlay_cells {
      val_cells[name] = cell
    }
    let val_cols : Map[Int32, Array[Int32]] = Map([])
    for row, cols in overlay_cols {
      val_cols[row] = cols.copy()
    }
    for delta in sparse_deltas {
      if delta.address.row >= win_min && delta.address.row <= win_max {
        continue
      }
      let key = delta.address.name()
      match delta.after_edit {
        Some(Cleared(style~, ..)) => {
          val_cells[key] = make_cleared_cell(delta.address, style)
          let cols = val_cols.get_or_init(delta.address.row, () => [])
          if !cols.contains(delta.address.column) {
            cols.push(delta.address.column)
            cols.sort()
          }
        }
        Some(Written(..) as edit) => {
          val_cells[key] = make_sparse_cell(delta.address, edit)
          let cols = val_cols.get_or_init(delta.address.row, () => [])
          if !cols.contains(delta.address.column) {
            cols.push(delta.address.column)
            cols.sort()
          }
        }
        None => {
          val_cells.remove(key)
          if val_cols.get(delta.address.row) is Some(cols) {
            if cols.search(delta.address.column) is Some(i) {
              ignore(cols.remove(i))
            }
          }
        }
      }
    }
    let val_sheets = candidate_sheets.copy()
    val_sheets[sheet_index] = {
      ..candidate_overlay,
      cells: CellGrid::from_cells(val_cells),
      cell_columns: val_cols,
    }
    val_sheets
  } else {
    candidate_sheets
  }
  let valid = self.validate_sparse_inputs(
    sheet_index, sparse_deltas, validation_sheets, candidate_values, accept_warnings,
  ) catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    err => {
      clear_scans()
      raise err
    }
  }
  if !valid {
    clear_scans()
    return false
  }
  // Apply sparse formula cache updates onto the candidate sparse sheet.
  let next_caches : @sorted_map.SortedMap[(Int32, Int32), Value] = @sorted_map.SortedMap([],
  )
  for k, v in saved_sheet.sparse_cache_edits {
    next_caches[k] = v
  }
  for delta in cache_deltas {
    if delta.sheet_index == sheet_index {
      let coord = (delta.address.row, delta.address.column)
      match delta.after_cache {
        Some(v) => next_caches[coord] = v
        None => next_caches.remove(coord)
      }
    }
  }
  for coord, cached in next_caches {
    if coord.0 < win_min || coord.0 > win_max {
      continue
    }
    let key = Address::{ row: coord.0, column: coord.1, }.name()
    if overlay_cells.get(key) is Some(cell) {
      overlay_cells[key] = { ..cell, value: cached, }
    }
  }
  let touched_rows : Set[Int32] = Set([])
  for delta in sparse_deltas {
    touched_rows.insert(delta.address.row)
  }
  for delta in cache_deltas {
    if delta.sheet_index == sheet_index {
      touched_rows.insert(delta.address.row)
    }
  }
  self.validate_merged_row_budgets(
    saved_sheet, next_edits, next_caches, touched_rows,
  ) catch {
    @failure.Failure(code="source-range-required", ..) as err => raise err
    err => {
      clear_scans()
      raise err
    }
  }
  // Apply cross-sheet cached value updates onto non-sparse sheets via normal XML edits.
  let edits : Array[(String, @xml.Edit)] = []
  let next_sheets = self.sheets.copy()
  for other_idx, other_values in other_updates {
    let other = next_sheets[other_idx]
    let (doc, edit) = other.prepare(other_values)
    edits.push((other.id, edit))
    next_sheets[other_idx] = other.read_cell_updates(
      doc,
      other_values,
      self.strings,
      self.styles.length(),
      cells_only=true,
    )
  }
  let final_sparse = {
    ..candidate_sheet,
    sparse_cache_edits: next_caches,
    cells: CellGrid::from_cells(overlay_cells),
    cell_columns: overlay_cols,
  }
  guard sparse_overlay_bytes(next_edits, next_caches) <= MaxSparseOverlayBytes else {
    clear_scans()
    @failure.reject(
      "limit-exceeded", "Sparse edit memory budget exceeded; save before making additional edits",
    )
  }
  next_sheets[sheet_index] = final_sparse
  let before_selection = self.selection_snapshot()
  let after_selection = self.selection_after_edit(
    (saved_sheet.id, target),
    false,
  )
  let mut sparse_payload = 0L
  for delta in sparse_deltas {
    sparse_payload += value_history_bytes(delta.before_value) +
      value_history_bytes(delta.after_value) +
      delta.before_edit.map(e => value_history_bytes(e.value())).unwrap_or(0L) +
      delta.after_edit.map(e => value_history_bytes(e.value())).unwrap_or(0L) +
      64L
  }
  for delta in cache_deltas {
    sparse_payload += delta.before_cache.map(value_history_bytes).unwrap_or(0L) +
      delta.after_cache.map(value_history_bytes).unwrap_or(0L) +
      48L
  }
  let payload = edits
    .iter()
    .fold(init=0L, (sum, entry) => sum + entry.1.payload_bytes()) +
    sparse_payload +
    before_selection.history_bytes() +
    after_selection.history_bytes()
  guard payload <= 4194304L else {
    clear_scans()
    @failure.reject("limit-exceeded", "Edit exceeds history payload budget")
  }
  let saved_props = Tree::worksheet_properties(saved_sheet.document)
  let raw_dim_ref = saved_props
    .one(saved_props.sheet_root().id, "dimension")
    .bind(node => node.attribute("ref"))
  let before_dimension = merged_dimension_ref(
    raw_dim_ref,
    saved_sheet.sparse_edits,
  )
  let after_dimension = merged_dimension_ref(raw_dim_ref, next_edits)
  let entry : History = {
    before_content_revision: self.content_revision,
    after_content_revision: self.revision + 1,
    view_only: false,
    before_volatile: Map([]),
    after_volatile: Map([]),
    before_external: self.external_bindings,
    after_external: self.external_bindings,
    edits,
    created: None,
    created_parts: Map([]),
    deleted: None,
    removed: Map([]),
    removed_media: Map([]),
    before_removed: self.removed.copy(),
    after_removed: self.removed.copy(),
    added_media: Map([]),
    bytes: payload.to_int(),
    before: before_selection,
    after: after_selection,
    before_picture: self.drawing_selection,
    after_picture: None,
    sparse_deltas,
    sparse_cache_deltas: cache_deltas,
    before_dimension,
    after_dimension,
    materialized_edits: None,
  }
  let (next_calc, next_ro) = if self.calculation is Some(_) {
    errdefer clear_scans()
    self.calculate_for_sheets(next_sheets)
  } else {
    (None, "")
  }
  self.record_history(entry)
  self.sheets = next_sheets
  if self.row_blocks is Some(blocks) && blocks.part == saved_sheet.id {
    let was_synced = blocks.installed_version == blocks.window_version
    blocks.window_version += 1
    if was_synced {
      blocks.installed_version = blocks.window_version
    }
    blocks.rect_scan = None
    blocks.area_cache = None
    blocks.viewport_state = None
    blocks.baseline_cache = None
    blocks.frozen_heights_cache = None
    blocks.agg_scan = None
    blocks.agg_cache.clear()
    blocks.budget_scan = None
    blocks.materialize_fallback = None
    blocks.candidate_rev = -1
    blocks.candidate_deltas.clear()
    blocks.candidate_point_work = 0
    audit.point_cache.clear()
    audit.unsupported_points.clear()
    blocks.audit_resident_bytes = sparse_audit_bytes(audit, final_sparse)
    blocks.record_metrics()
  }
  self.materialize = None
  if self.calculation is Some(_) {
    self.calculation = next_calc
    if !next_ro.is_empty() && self.read_only.is_empty() {
      self.read_only = next_ro
    }
  }
  self.restore_selection(after_selection)
  self.drawing_selection = None
  self.grid = None
  self.read_cache = None
  self.revision += 1
  self.content_revision = self.revision
  true
}

///|
fn merged_dimension_ref(
  base_ref : String?,
  edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit],
) -> String? raise @failure.Failure {
  guard base_ref is Some(ref_str) else { return None }
  let mut range = Range::parse(ref_str)
  for coord, edit in edits {
    if edit is Written(..) {
      range = {
        top: range.top.min(coord.0),
        left: range.left.min(coord.1),
        bottom: range.bottom.max(coord.0),
        right: range.right.max(coord.1),
      }
    }
  }
  Some(range.name())
}

///|
fn validate_non_sparse_selection_budget(
  target_cells : CellGrid,
  target_range : Range,
  prior_areas : Array[Range],
  all_areas : Array[Range],
) -> Unit raise @failure.Failure {
  let area = (target_range.bottom - target_range.top + 1).to_int64() *
    (target_range.right - target_range.left + 1).to_int64()
  if area > (target_cells.length() / 16).min(256).to_int64() {
    let mut matched = 0
    for cell in target_cells.values() {
      if target_range.contains(cell.address) {
        guard matched < 4096 else {
          @failure.reject(
            "limit-exceeded", "Query exceeds 4096 cells; request a smaller rectangle",
          )
        }
        matched += 1
      }
    }
  }
  if !prior_areas.is_empty() {
    let allowed : Set[(Int32, Int32)]? = bounded_area_cells(
      all_areas,
      CellFragmentCells,
    ).map(addrs => {
      let s : Set[(Int32, Int32)] = Set([])
      for a in addrs {
        s.insert((a.row, a.column))
      }
      s
    })
    let mut seen = 0
    for cell in target_cells.values() {
      let coord = (cell.address.row, cell.address.column)
      let in_selection = match allowed {
        Some(allow_set) => allow_set.contains(coord)
        None => all_areas.any(a => a.contains(cell.address))
      }
      if in_selection {
        guard seen < 4096 else {
          @failure.reject(
            "limit-exceeded", "Statistics selection exceeds 4096 cells",
          )
        }
        seen += 1
      }
    }
  }
}

///|
fn Session::finish_history_transition(
  self : Session,
  entry : History,
  redo : Bool,
  source : Array[History],
  target : Array[History],
  target_sel : SelectionSnapshot,
) -> Unit {
  self.restore_selection(target_sel)
  self.drawing_selection = if redo {
    entry.after_picture
  } else {
    entry.before_picture
  }
  self.grid = None
  self.materialize = None
  ignore(source.pop())
  target.push(entry)
  self.content_revision = if redo {
    entry.after_content_revision
  } else {
    entry.before_content_revision
  }
  self.revision += 1
}

///|
fn Session::prepare_materialized_sparse_history(
  self : Session,
  entry : History,
  redo : Bool,
) -> (Array[Sheet], Calculation, (Array[(String, @xml.Edit, Bool)], Int64)?) raise @failure.Failure {
  let target_sheet_id = entry.sparse_deltas[0].sheet_id
  guard self.sheets.search_by(s => s.id == target_sheet_id) is Some(sheet_index) else {
    @failure.reject("invalid-sheet", "Sparse history worksheet is missing")
  }
  let sheet = self.sheets[sheet_index]
  let sheets = self.sheets.copy()
  if entry.materialized_edits is Some((was_redo, saved_edits)) {
    let same_dir = redo == was_redo
    let ordered = if same_dir { saved_edits } else { saved_edits.rev() }
    let updated_docs : Map[Int32, @xml.Document] = Map([])
    for (part, edit, orig_forward) in ordered {
      guard sheets.search_by(s => s.id == part) is Some(idx) else { continue }
      let base_doc = updated_docs.get(idx).unwrap_or(sheets[idx].document)
      let eff_forward = if same_dir { orig_forward } else { !orig_forward }
      updated_docs[idx] = base_doc.apply(edit, forward=eff_forward)
    }
    for idx, doc in updated_docs {
      let s = sheets[idx]
      sheets[idx] = Sheet::read(
        s.id,
        s.name,
        s.state,
        doc,
        self.strings,
        self.styles.length(),
      )
    }
    let calc = self.calculate(sheets, None, [], self.workbook)
    return (sheets, calc, None)
  }
  let recorded : Array[(String, @xml.Edit, Bool)] = []
  let mut added_bytes = 0L
  for (part, edit) in (if redo { entry.edits } else { entry.edits.rev() }) {
    guard sheets.search_by(s => s.id == part) is Some(idx) else { continue }
    let other = sheets[idx]
    let doc = other.document.apply(edit, forward=redo)
    sheets[idx] = Sheet::read(
      other.id,
      other.name,
      other.state,
      doc,
      self.strings,
      self.styles.length(),
    )
    recorded.push((part, edit, redo))
  }
  let updates : Map[String, CellContent] = Map([])
  let styles : Map[String, Int32] = Map([])
  let deletions : Set[String] = Set([])
  let row_deletions : Set[Int32] = Set([])
  let deltas = if redo {
    entry.sparse_deltas
  } else {
    entry.sparse_deltas.rev()
  }
  for delta in deltas {
    let name = delta.address.name()
    let target_edit = if redo { delta.after_edit } else { delta.before_edit }
    if target_edit is None && !delta.existed_in_raw {
      updates.remove(name)
      styles.remove(name)
      deletions.insert(name)
      if !delta.row_existed_in_raw {
        row_deletions.insert(delta.address.row)
      }
    } else {
      deletions.remove(name)
      row_deletions.remove(delta.address.row)
      let value = if redo { delta.after_value } else { delta.before_value }
      updates[name] = { value, formula: None, keep_shared: false, }
      if target_edit is Some(e) && e.style() > 0 {
        styles[name] = e.style()
      }
    }
  }
  let dimension_ref = if redo {
    entry.after_dimension
  } else {
    entry.before_dimension
  }
  let mut remaining_budget = 4194304L - entry.bytes.to_int64()
  guard remaining_budget >= 0L else {
    @failure.reject(
      "limit-exceeded", "Materialized history edit exceeds history payload budget",
    )
  }
  let (next_doc, xml_edit) = sheet.prepare(
    updates,
    styles~,
    deletions~,
    row_deletions~,
    dimension_ref~,
    max_payload_bytes=Some(remaining_budget),
  )
  let xml_bytes = xml_edit.payload_bytes()
  remaining_budget -= xml_bytes
  guard remaining_budget >= 0L else {
    @failure.reject(
      "limit-exceeded", "Materialized history edit exceeds history payload budget",
    )
  }
  sheets[sheet_index] = Sheet::read(
    sheet.id,
    sheet.name,
    sheet.state,
    next_doc,
    self.strings,
    self.styles.length(),
  )
  recorded.push((sheet.id, xml_edit, true))
  added_bytes += xml_bytes
  let calc = self.calculate(sheets, None, [], self.workbook)
  let allowed_cache : Set[(Int32, Address)] = Set([])
  for cd in entry.sparse_cache_deltas {
    if cd.sheet_id == target_sheet_id {
      allowed_cache.insert((sheet_index, cd.address))
    }
  }
  let cache_xml_edits = if allowed_cache.is_empty() {
    []
  } else {
    self.cache_edits(
      sheets,
      calc,
      style_count=self.styles.length(),
      allowed_cells=Some(allowed_cache),
      max_payload_bytes=Some(remaining_budget),
    )
  }
  for (cpart, cedit) in cache_xml_edits {
    recorded.push((cpart, cedit, true))
    added_bytes += cedit.payload_bytes()
  }
  (sheets, calc, Some((recorded, added_bytes)))
}

///|
fn Session::apply_sparse_history(
  self : Session,
  entry : History,
  redo : Bool,
) -> Unit raise @failure.Failure {
  let target_sheet_id = entry.sparse_deltas[0].sheet_id
  guard self.sheets.search_by(s => s.id == target_sheet_id) is Some(sheet_index) else {
    @failure.reject("invalid-sheet", "Sparse history worksheet is missing")
  }
  let sheet = self.sheets[sheet_index]
  let sheets = self.sheets.copy()
  // Apply any cross-sheet XML edits stored alongside the sparse transaction.
  for (part, edit) in (if redo { entry.edits } else { entry.edits.rev() }) {
    guard sheets.search_by(s => s.id == part) is Some(idx) else { continue }
    let other = sheets[idx]
    let doc = other.document.apply(edit, forward=redo)
    sheets[idx] = Sheet::read(
      other.id,
      other.name,
      other.state,
      doc,
      self.strings,
      self.styles.length(),
    )
  }
  if self.is_sparse_sheet(sheet.id) {
    let (next_edits, next_caches) = preview_sparse_history_maps(
      sheet, entry, redo,
    )
    let updated : Sheet = {
      ..sheet,
      sparse_edits: next_edits,
      sparse_cache_edits: next_caches,
    }
    let (rebuilt_sheet, built_span) = match self.row_blocks {
      Some(blocks) if blocks.part == sheet.id && blocks.prefix_done => {
        let (built, span) = self.build_row_window_sheet(
          updated,
          blocks,
          full=false,
        )
        (built, Some(span))
      }
      _ => (updated, None)
    }
    sheets[sheet_index] = rebuilt_sheet
    let (next_calc, next_ro) = if self.calculation is Some(_) {
      self.calculate_for_sheets(sheets)
    } else {
      (None, "")
    }
    if sheet.sparse_audit is Some(audit) {
      audit.point_cache.clear()
      audit.unsupported_points.clear()
    }
    self.sheets = sheets
    if self.row_blocks is Some(blocks) && blocks.part == sheet.id {
      blocks.window_version += 1
      blocks.rect_scan = None
      blocks.area_cache = None
      blocks.viewport_state = None
      blocks.baseline_cache = None
      blocks.frozen_heights_cache = None
      blocks.agg_scan = None
      blocks.agg_cache.clear()
      blocks.budget_scan = None
      blocks.materialize_fallback = None
      blocks.candidate_rev = -1
      blocks.candidate_deltas.clear()
      blocks.candidate_point_work = 0
      if built_span is Some(span) {
        blocks.installed_span = span
        blocks.installed_version = blocks.window_version
      }
      if rebuilt_sheet.sparse_audit is Some(audit) {
        blocks.audit_resident_bytes = sparse_audit_bytes(audit, rebuilt_sheet)
      }
      blocks.record_metrics()
    }
    self.materialize = None
    if self.calculation is Some(_) {
      self.calculation = next_calc
      if !next_ro.is_empty() && self.read_only.is_empty() {
        self.read_only = next_ro
      }
    }
  } else {
    let (mat_sheets, calc, _) = self.prepare_materialized_sparse_history(
      entry, redo,
    )
    self.sheets = mat_sheets
    self.calculation = Some(calc)
  }
}
