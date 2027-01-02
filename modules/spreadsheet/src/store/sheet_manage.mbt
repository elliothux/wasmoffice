///|
/// Worksheet management, name validation, cross-sheet formula rewriting,
/// workbook reference history, and semantically invariant storage compaction.

///|
/// Ordered workbook-level reference event replayed onto `<definedNames>` and
/// chart formulas on surgical save (and naturally reversed across undo/redo).
#derive(Debug, Eq)
pub(all) enum SheetRefEvent {
  Rename(from~ : String, to~ : String)
  Delete(name~ : String)
  Axis(sheet_name~ : String, op~ : SheetAxisOp)
}

///|
fn append_sheet_ref_event(
  log : ReadOnlyArray[SheetRefEvent],
  ev : SheetRefEvent,
) -> ReadOnlyArray[SheetRefEvent] {
  let next : Array[SheetRefEvent] = Array(capacity=log.length() + 1)
  for item in log {
    next.push(item)
  }
  next.push(ev)
  ReadOnlyArray::from_array(next)
}

///|
/// Validate an Excel worksheet name (`1..=31` UTF-16 code units, no `[]*?/\:`,
/// non-blank, and not starting or ending with `'`).
pub fn validate_sheet_name(name : String) -> Unit raise @base.CoreError {
  if name.is_empty() || name.trim().is_empty() {
    raise @base.InvalidTarget(reason="invalid sheet name: must not be empty")
  }
  if name.length() > 31 {
    raise @base.InvalidTarget(
      reason="invalid sheet name '\{name}': exceeds 31 characters",
    )
  }
  if name[0] == '\'' || name[name.length() - 1] == '\'' {
    raise @base.InvalidTarget(
      reason="invalid sheet name '\{name}': must not start or end with apostrophe",
    )
  }
  for i in 0..<name.length() {
    let cu = name[i]
    if cu == '[' ||
      cu == ']' ||
      cu == '*' ||
      cu == '?' ||
      cu == '/' ||
      cu == '\\' ||
      cu == ':' {
      raise @base.InvalidTarget(
        reason="invalid sheet name '\{name}': contains forbidden character",
      )
    }
  }
}

///|
/// Format a sheet reference prefix (`Sheet!` or `'My Sheet'!`, escaping `'` as `''`).
pub fn format_sheet_ref_prefix(name : String) -> String {
  let mut needs_quote = name.is_empty()
  if !needs_quote {
    let c0 = name[0]
    if is_ascii_digit_cu(c0) {
      needs_quote = true
    }
  }
  if !needs_quote {
    for i in 0..<name.length() {
      let cu = name[i]
      let ok = (cu >= 'A' && cu <= 'Z') ||
        (cu >= 'a' && cu <= 'z') ||
        (cu >= '0' && cu <= '9') ||
        cu == '_' ||
        cu == '.'
      if !ok {
        needs_quote = true
        break
      }
    }
  }
  if !needs_quote {
    "\{name}!"
  } else {
    let out = StringBuilder()
    out.write_char('\'')
    for i in 0..<name.length() {
      let cu = name[i]
      if cu == '\'' {
        out.write_string("''")
      } else {
        match name.get_char(i) {
          Some(ch) => out.write_char(ch)
          None => ()
        }
      }
    }
    out.write_string("'!")
    out.to_string()
  }
}

///|
fn consume_ref_after_sheet_bang(c : FormulaCursor) -> Unit {
  ignore(read_ref_token(c))
  if c.pos < c.len && c.src[c.pos] == '#' {
    c.pos += 1
    return
  }
  if c.pos < c.len && c.src[c.pos] == ':' {
    c.pos += 1
    if c.pos < c.len && c.src[c.pos] == '\'' {
      ignore(c.read_quoted_sheet())
    } else {
      let saved = c.pos
      while c.pos < c.len && is_ident_char_cu(c.src[c.pos]) {
        c.pos += 1
      }
      if c.pos < c.len && c.src[c.pos] == '!' {
        c.pos += 1
      } else {
        c.pos = saved
      }
    }
    ignore(read_ref_token(c))
    if c.pos < c.len && c.src[c.pos] == '#' {
      c.pos += 1
    }
  }
}

///|
/// Rewrite explicit sheet references matching `old_name` (case-insensitively) to
/// `new_name` (or `#REF!` when `new_name` is `None`). Preserves string literals,
/// `$` anchors, whitespace, structured table refs, and unknown functions.
pub fn rewrite_formula_sheet_refs(
  expr : String,
  old_name : String,
  new_name : String?,
) -> (String, Bool) {
  let c = FormulaCursor::{ src: expr, len: expr.length(), pos: 0, }
  let out = StringBuilder()
  let mut changed = false
  let mut copied_until = 0
  while c.pos < c.len {
    let cu = c.src[c.pos]
    if cu == '"' {
      c.skip_string_literal()
      continue
    }
    if cu == '\'' {
      let start = c.pos
      let (sheet_opt, bad) = c.read_quoted_sheet()
      if !bad {
        if sheet_opt is Some(sname) && eq_sheet_name(sname, old_name) {
          out.write_view(c.src[copied_until:start])
          changed = true
          match new_name {
            Some(target) => {
              out.write_string(format_sheet_ref_prefix(target))
              copied_until = c.pos
            }
            None => {
              consume_ref_after_sheet_bang(c)
              out.write_string("#REF!")
              copied_until = c.pos
            }
          }
          continue
        }
      }
      continue
    }
    if cu == '#' {
      skip_error_literal(c)
      continue
    }
    if is_ident_start_cu(cu) {
      let start = c.pos
      let tok = read_ref_token(c)
      if c.pos < c.len && c.src[c.pos] == '!' {
        let sname = tok.to_owned()
        c.pos += 1
        if eq_sheet_name(sname, old_name) {
          out.write_view(c.src[copied_until:start])
          changed = true
          match new_name {
            Some(target) => {
              out.write_string(format_sheet_ref_prefix(target))
              copied_until = c.pos
            }
            None => {
              consume_ref_after_sheet_bang(c)
              out.write_string("#REF!")
              copied_until = c.pos
            }
          }
          continue
        }
      }
      continue
    }
    c.pos += 1
  }
  if !changed {
    return (expr, false)
  }
  out.write_view(c.src[copied_until:c.len])
  (out.to_string(), true)
}

///|
fn rewrite_target_sheet_on_sheet(
  sheet : SheetState,
  old_name : String,
  new_name : String?,
) -> SheetState {
  let cur_index = sheet.formula_index()
  if !cur_index.references_sheet(old_name) {
    return sheet
  }
  let owners = cur_index.owners_for_sheet(old_name)
  let next_formulas_arr : Array[(CellCoord, FormulaCell)] = []
  let mut any_changed = false
  let mut next_dirty_coords = sheet.dirty_coords
  let mut next_edited = sheet.edited_cells
  let mut next_edited_count = sheet.edited_cell_count
  let mut next_overrides = sheet.formula_overrides
  let mut next_grid_opt = sheet.structural_grid.map(b => b.grid)
  let updated_map : Map[CellCoord, FormulaCell] = Map([])
  for coord in owners {
    if sheet.cell(coord) is Some(rec) && rec.formula is Some(fc) {
      let (next_expr, expr_changed) = rewrite_formula_sheet_refs(
        fc.expr,
        old_name,
        new_name,
      )
      let next_fc = match new_name {
        Some(target) => {
          let base = fc.with_renamed_sheet(old_name, target)
          if expr_changed {
            FormulaCell::{ ..base, expr: next_expr, raw_f_xml: "", }
          } else {
            base
          }
        }
        None =>
          if expr_changed {
            FormulaCell::from_xml(
              expr=next_expr,
              raw_f_xml="",
              cached_value=CellValue::Error("#REF!"),
              formula_type=fc.formula_type,
              array_ref=fc.array_ref,
            )
          } else {
            fc
          }
      }
      if next_fc != fc {
        any_changed = true
        updated_map[coord] = next_fc
        let next_val = if new_name is None && expr_changed {
          CellValue::Error("#REF!")
        } else {
          rec.value
        }
        let next_rec = CellRecord::{
          ..rec,
          value: next_val,
          formula: Some(next_fc),
          dirty: true,
        }
        match next_grid_opt {
          Some(g) => {
            let (g2, _) = g.set_cell(coord.row, coord.col, next_rec)
            next_grid_opt = Some(g2)
          }
          None => {
            if !next_edited.contains(coord) {
              next_edited_count += 1
            }
            next_edited = next_edited.insert(coord, next_rec)
            next_overrides = next_overrides.insert(coord, Some(next_fc))
          }
        }
        next_dirty_coords = next_dirty_coords.insert(coord, true)
      }
    }
  }
  if !any_changed {
    return sheet
  }
  for pair in sheet.formulas() {
    match updated_map.get(pair.0) {
      Some(nfc) => next_formulas_arr.push((pair.0, nfc))
      None => next_formulas_arr.push(pair)
    }
  }
  let next_index = SheetFormulaIndex::from_formulas(
    ReadOnlyArray::from_array(next_formulas_arr),
  )
  SheetState::{
    ..sheet,
    edited_cells: next_edited,
    edited_cell_count: next_edited_count,
    formula_overrides: next_overrides,
    dirty_coords: next_dirty_coords,
    dirty: true,
    local_formula_index: Some(next_index),
    structural_grid: next_grid_opt.map(g => GridBox::{ grid: g, }),
  }
}

///|
/// Rewrite cross-sheet formula references pointing to `deleted_name` into `#REF!`.
pub fn SheetState::with_deleted_target_sheet(
  self : SheetState,
  deleted_name : String,
) -> SheetState {
  rewrite_target_sheet_on_sheet(self, deleted_name, None)
}

///|
/// Replace merged ranges on this worksheet snapshot, marking the sheet dirty.
pub fn SheetState::with_merge_ranges(
  self : SheetState,
  merge_ranges : ReadOnlyArray[MergeRange],
) -> SheetState {
  match self.structural_grid {
    Some(box) => {
      let g = box.grid
      let next_g = SheetGrid::{
        config: g.config,
        row_axis: g.row_axis,
        col_axis: g.col_axis,
        next_row_id: g.next_row_id,
        next_col_id: g.next_col_id,
        columns: g.columns,
        merge_ranges,
        structural_revision: g.structural_revision,
      }
      SheetState::{
        ..self,
        dirty: true,
        structural_grid: Some(GridBox::{ grid: next_g, }),
      }
    }
    None => {
      let cells = self.effective_cells()
      let is_protected = self.is_protected()
      let baseline = LoadedSheetBaseline::new(
        cells,
        is_protected~,
        formulas=self.formulas(),
        merge_ranges~,
      )
      SheetState::{
        ..self,
        local_baseline: Some(baseline),
        source_cache: None,
        cache_index: -1,
        locally_loaded: true,
        edited_cells: @immut_hashmap.HashMap::empty(),
        edited_cell_count: 0,
        formula_overrides: @immut_hashmap.HashMap::empty(),
        dirty: true,
        local_formula_index: None,
        structural_grid: None,
      }
    }
  }
}

///|
/// Construct an empty loaded worksheet with no cells, formulas, or merges.
pub fn SheetState::empty_loaded(
  id~ : @base.NodeId,
  sheet_id~ : Int32,
  name~ : String,
  part_path~ : String,
) -> SheetState {
  let baseline = LoadedSheetBaseline::new(
    @immut_hashmap.HashMap::empty(),
    is_protected=false,
    formulas=ReadOnlyArray::from_array([]),
    merge_ranges=ReadOnlyArray::from_array([]),
  )
  SheetState::{
    id,
    sheet_id,
    name,
    part_path,
    local_baseline: Some(baseline),
    source_cache: None,
    cache_index: -1,
    locally_loaded: true,
    edited_cells: @immut_hashmap.HashMap::empty(),
    edited_cell_count: 0,
    formula_overrides: @immut_hashmap.HashMap::empty(),
    dirty_coords: @immut_hashmap.HashMap::empty(),
    dirty: true,
    local_formula_index: None,
    structural_grid: None,
    min_struct_row: None,
    min_struct_col: None,
    axis_op_log: SheetAxisOpLog::empty(),
  }
}

///|
/// Return a fresh `SheetState` carrying cloned cells, formulas, merges, and protection.
pub fn SheetState::clone_as(
  self : SheetState,
  id~ : @base.NodeId,
  sheet_id~ : Int32,
  name~ : String,
  part_path~ : String,
) -> SheetState {
  let cells = self.effective_cells()
  let mut cloned_cells = @immut_hashmap.HashMap::empty()
  cells.each((coord, rec) => {
    cloned_cells = cloned_cells.insert(coord, CellRecord::{
      ..rec,
      shared_string_index: None,
      dirty: true,
    })
  })
  let cloned_formulas = self.formulas()
  let cloned_merges = self.merge_ranges()
  let baseline = LoadedSheetBaseline::new(
    cloned_cells,
    is_protected=self.is_protected(),
    formulas=cloned_formulas,
    merge_ranges=cloned_merges,
  )
  SheetState::{
    id,
    sheet_id,
    name,
    part_path,
    local_baseline: Some(baseline),
    source_cache: None,
    cache_index: -1,
    locally_loaded: true,
    edited_cells: @immut_hashmap.HashMap::empty(),
    edited_cell_count: 0,
    formula_overrides: @immut_hashmap.HashMap::empty(),
    dirty_coords: @immut_hashmap.HashMap::empty(),
    dirty: true,
    local_formula_index: None,
    structural_grid: None,
    min_struct_row: None,
    min_struct_col: None,
    axis_op_log: SheetAxisOpLog::empty(),
  }
}

///|
/// Compact this sheet's physical `SheetGrid` in-place when materialized.
/// Logical cell contents, axis ordering, merges, and revisions stay identical.
pub fn SheetState::compact_storage_inplace(
  self : SheetState,
) -> CompactionStats {
  match self.structural_grid {
    Some(box) => {
      let (compacted, stats) = box.grid.compact()
      box.grid = compacted
      stats
    }
    None => CompactionStats::empty()
  }
}

///|
/// Return the ordered workbook-level reference rewrite/delete/axis events.
pub fn WorkbookState::sheet_ref_events(
  self : WorkbookState,
) -> ReadOnlyArray[SheetRefEvent] {
  self.sheet_ref_log
}

///|
/// Return a copy of `self` with an axis event recorded for `<definedName>` migration on save.
pub fn WorkbookState::with_sheet_axis_event(
  self : WorkbookState,
  sheet_name : String,
  op : SheetAxisOp,
) -> WorkbookState {
  WorkbookState::{
    ..self,
    sheet_ref_log: append_sheet_ref_event(
      self.sheet_ref_log,
      SheetRefEvent::Axis(sheet_name~, op~),
    ),
  }
}

///|
/// Compute the smallest positive unused `sheetId` across worksheets in `self`.
pub fn WorkbookState::next_sheet_id(self : WorkbookState) -> Int32 {
  let mut max_id = 0
  self.each_sheet((_, sheet) => {
    if sheet.sheet_id > max_id {
      max_id = sheet.sheet_id
    }
  })
  max_id + 1
}

///|
/// Append a new worksheet to this workbook state, validating name and ID uniqueness.
pub fn WorkbookState::with_sheet_added(
  self : WorkbookState,
  sheet : SheetState,
) -> WorkbookState raise @base.CoreError {
  validate_sheet_name(sheet.name)
  for i in 0..<self.sheet_count {
    if self.sheet_map.get(i) is Some(other) {
      if eq_sheet_name(other.name, sheet.name) {
        raise @base.InvalidTarget(
          reason="worksheet name already exists: \{sheet.name}",
        )
      }
      if other.sheet_id == sheet.sheet_id {
        raise @base.InvalidTarget(reason="duplicate sheetId: \{sheet.sheet_id}")
      }
    }
  }
  let next_cache = self.source_cache.fork()
  let mut next_map = bind_sheet_map_to_cache(
    self.sheet_count,
    self.sheet_map,
    next_cache,
  )
  let new_idx = self.sheet_count
  next_map = next_map.insert(
    new_idx,
    bind_sheet_to_cache(sheet, next_cache, new_idx),
  )
  WorkbookState::{
    source_cache: next_cache,
    sheet_count: self.sheet_count + 1,
    sheet_map: next_map,
    has_shared_strings_part: self.has_shared_strings_part,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
    sheet_ref_log: self.sheet_ref_log,
  }
}

///|
/// Delete worksheet at `index` (rejecting deletion of the last sheet), remapping
/// source-cache indices cleanly and rewriting cross-sheet formula refs to `#REF!`.
pub fn WorkbookState::with_sheet_deleted(
  self : WorkbookState,
  index : Int32,
) -> (WorkbookState, SheetState) raise @base.CoreError {
  guard index >= 0 && index < self.sheet_count else {
    raise @base.OutOfBounds(index~, len=self.sheet_count)
  }
  guard self.sheet_count > 1 else {
    raise @base.InvalidTarget(
      reason="cannot delete the last remaining worksheet",
    )
  }
  let deleted = self.sheet_at(index)
  let next_cache = WorkbookSourceCache::empty()
  next_cache.base_shared_strings = self.source_cache.base_shared_strings
  let filtered_deps : Array[DerivedDependency] = []
  for entry in self.derived_deps().entries {
    if !eq_sheet_name(entry.source_sheet, deleted.name) {
      filtered_deps.push(entry)
    }
  }
  if !filtered_deps.is_empty() {
    next_cache.derived_deps = Some(
      DerivedDependencyIndex::from_array(filtered_deps),
    )
  }
  let mut next_map = @immut_hashmap.HashMap::empty()
  let mut out_idx = 0
  for i in 0..<self.sheet_count {
    if i == index {
      continue
    }
    if self.sheet_map.get(i) is Some(sheet) {
      if self.source_cache.loaded_sheets.get(i) is Some(baseline) {
        next_cache.loaded_sheets[out_idx] = baseline
      }
      let updated = if sheet.is_loaded() {
        sheet.with_deleted_target_sheet(deleted.name)
      } else {
        sheet
      }
      next_map = next_map.insert(
        out_idx,
        bind_sheet_to_cache(updated, next_cache, out_idx),
      )
      out_idx += 1
    }
  }
  (
    WorkbookState::{
      source_cache: next_cache,
      sheet_count: out_idx,
      sheet_map: next_map,
      has_shared_strings_part: self.has_shared_strings_part,
      workbook_protected: self.workbook_protected,
      signed: self.signed,
      sheet_ref_log: append_sheet_ref_event(
        self.sheet_ref_log,
        SheetRefEvent::Delete(name=deleted.name),
      ),
    },
    deleted,
  )
}

///|
/// Reorder worksheet at `from_index` to `to_index`, preserving sheet identities,
/// formulas, and forked source-cache baseline alignment.
pub fn WorkbookState::with_sheet_moved(
  self : WorkbookState,
  from_index : Int32,
  to_index : Int32,
) -> WorkbookState raise @base.CoreError {
  guard from_index >= 0 && from_index < self.sheet_count else {
    raise @base.OutOfBounds(index=from_index, len=self.sheet_count)
  }
  guard to_index >= 0 && to_index < self.sheet_count else {
    raise @base.OutOfBounds(index=to_index, len=self.sheet_count)
  }
  if from_index == to_index {
    return self
  }
  let order : Array[Int32] = []
  for i in 0..<self.sheet_count {
    if i != from_index {
      order.push(i)
    }
  }
  order.insert(to_index, from_index)
  let next_cache = WorkbookSourceCache::empty()
  next_cache.base_shared_strings = self.source_cache.base_shared_strings
  next_cache.derived_deps = self.source_cache.derived_deps
  let mut next_map = @immut_hashmap.HashMap::empty()
  for new_idx in 0..<order.length() {
    let old_idx = order[new_idx]
    if self.source_cache.loaded_sheets.get(old_idx) is Some(baseline) {
      next_cache.loaded_sheets[new_idx] = baseline
    }
    if self.sheet_map.get(old_idx) is Some(sheet) {
      next_map = next_map.insert(
        new_idx,
        bind_sheet_to_cache(sheet, next_cache, new_idx),
      )
    }
  }
  WorkbookState::{
    source_cache: next_cache,
    sheet_count: self.sheet_count,
    sheet_map: next_map,
    has_shared_strings_part: self.has_shared_strings_part,
    workbook_protected: self.workbook_protected,
    signed: self.signed,
    sheet_ref_log: self.sheet_ref_log,
  }
}

///|
/// Compact physical `SheetGrid` storage across all worksheets in-place without
/// modifying any logical cell value, merge range, formula, or revision identity.
pub fn WorkbookState::compact_storage_inplace(
  self : WorkbookState,
) -> CompactionStats {
  let mut total = CompactionStats::empty()
  self.each_sheet((_, sheet) => {
    total = total.add(sheet.compact_storage_inplace())
  })
  total
}
