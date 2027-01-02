///|
/// Worksheet management (`rename_sheet`, `delete_sheet`, `copy_sheet`, `move_sheet`),
/// semantically invariant storage compaction, and `CalcWorkbookSnapshot`.

///|
/// Immutable snapshot of a `CalcWorkbook` for undo/redo restoration.
struct CalcWorkbookSnapshot {
  next_sheet_id : Int32
  next_node_id : Int32
  next_group_id : Int32
  rev : UInt64
  env : CalcEnv
  sheets : Array[SheetEntry]
  formulas : Map[CellKey, FormulaEntry]
  node_to_key : Map[Int32, CellKey]
  shared_groups : Map[Int32, SharedFormulaGroup]
  shared_group_at : Map[CellKey, Int32]
  spill_regions : Map[CellKey, SpillRegion]
  spill_regions_by_sheet : Map[Int32, Map[CellKey, SpillRegion]]
  spill_row_buckets : Map[Int32, Map[Int32, Map[CellKey, SpillRegion]]]
  spill_tall_by_sheet : Map[Int32, Map[CellKey, SpillRegion]]
  total_spill_cells : Int64
  spill_owner : Map[CellKey, CellKey]
  hidden_rows : Map[Int32, Map[Int32, Bool]]
  hidden_cols : Map[Int32, Map[Int32, Bool]]
  value_rev : Map[CellKey, UInt64]
  formula_source_rev : Map[CellKey, UInt64]
  spill_shape_rev : Map[CellKey, UInt64]
  spill_values_rev : Map[CellKey, UInt64]
  ref_identity_rev : Map[CellKey, UInt64]
  visibility_rev : Map[Int32, UInt64]
  structure_rev : Map[Int32, UInt64]
  aggregates : AggregateRegistrySnapshot
  dep_index : HybridDepIndex
  chart_bindings : Array[ChartBindingState]
  dirty_chart_parts_set : Map[String, Int32]
  last_stats : CalcStats
  dirty_formula_queue : Array[(String, @store.CellCoord)]
  dirty_formula_set : Map[(String, @store.CellCoord), Bool]
  sheet_formula_map : Map[String, Map[@store.CellCoord, Bool]]
  cross_sheet_dependents : Map[String, Map[(String, @store.CellCoord), Bool]]
  formula_cross_sheets : Map[CellKey, Array[String]]
  invalidated_chart_series : Map[(String, Int32), Bool]
  structural_dirty : Map[Int32, StructuralDirtyBounds]
  needs_external_recalc_set : Map[(String, @store.CellCoord), Bool]
  unresolved_formula_set : Map[(String, @store.CellCoord), Bool]
  cleared_spills : Map[Int32, Map[@store.CellCoord, Bool]]
  last_evaluated_coords : Array[(String, @store.CellCoord)]
  last_touched_formula_count : Int32
  last_structural_visited_formulas : Int32
  last_structural_metrics : StructuralTransformMetrics
  dynamic_array_budget : DynamicArrayBudget
  last_array_visited_coords : Int64
  last_array_error : @base.CoreError?
  tables : Map[String, TableDef]
  defined_names : Map[(String, String), DefinedNameEntry]
}

///|
fn rekey_sheet_coord_set(
  src : Map[(String, @store.CellCoord), Bool],
  old_name : String,
  new_name : String?,
) -> Map[(String, @store.CellCoord), Bool] {
  let out : Map[(String, @store.CellCoord), Bool] = Map([])
  src.each((pair, v) => {
    if @store.eq_sheet_name(pair.0, old_name) {
      if new_name is Some(target) {
        out[(target, pair.1)] = v
      }
    } else {
      out[pair] = v
    }
  })
  out
}

///|
fn rekey_sheet_coord_queue(
  src : Array[(String, @store.CellCoord)],
  old_name : String,
  new_name : String?,
) -> Array[(String, @store.CellCoord)] {
  let out : Array[(String, @store.CellCoord)] = []
  for pair in src {
    if @store.eq_sheet_name(pair.0, old_name) {
      if new_name is Some(target) {
        out.push((target, pair.1))
      }
    } else {
      out.push(pair)
    }
  }
  out
}

///|
fn rekey_sheet_formula_map(
  src : Map[String, Map[@store.CellCoord, Bool]],
  old_name : String,
  new_name : String?,
) -> Map[String, Map[@store.CellCoord, Bool]] {
  let old_key = old_name.to_lower()
  let out : Map[String, Map[@store.CellCoord, Bool]] = Map([])
  src.each((k, v) => {
    if k == old_key {
      if new_name is Some(target) {
        out[target.to_lower()] = v
      }
    } else {
      out[k] = v
    }
  })
  out
}

///|
fn rekey_cross_sheet_dependents(
  src : Map[String, Map[(String, @store.CellCoord), Bool]],
  old_name : String,
  new_name : String?,
) -> Map[String, Map[(String, @store.CellCoord), Bool]] {
  let old_key = old_name.to_lower()
  let out : Map[String, Map[(String, @store.CellCoord), Bool]] = Map([])
  src.each((target_key, deps) => {
    let next_target = if target_key == old_key {
      match new_name {
        Some(t) => t.to_lower()
        None => return
      }
    } else {
      target_key
    }
    let next_deps : Map[(String, @store.CellCoord), Bool] = Map([])
    deps.each((pair, v) => {
      if @store.eq_sheet_name(pair.0, old_name) {
        if new_name is Some(t) {
          next_deps[(t, pair.1)] = v
        }
      } else {
        next_deps[pair] = v
      }
    })
    if !next_deps.is_empty() {
      out[next_target] = next_deps
    }
  })
  out
}

///|
fn CalcWorkbook::rewrite_formulas_for_sheet_event(
  self : CalcWorkbook,
  old_name : String,
  new_name : String?,
  deleted_sid : Int32?,
  lookup_key : String,
  changed_defined_names : Map[(String, String), Bool],
) -> Array[(String, @store.CellCoord, String)] {
  let rewritten : Array[(String, @store.CellCoord, String)] = []
  let seen : Map[CellKey, Bool] = Map([])
  let keys : Array[CellKey] = []
  if self.cross_sheet_dependents.get(lookup_key) is Some(deps) {
    deps.each((pair, _) => {
      if self.find_sheet_id(pair.0) is Some(sid) {
        let ck = CellKey::{ sheet_id: sid, row: pair.1.row, col: pair.1.col, }
        if deleted_sid != Some(sid) && !seen.contains(ck) {
          seen[ck] = true
          keys.push(ck)
        }
      }
    })
  }
  // Include intra-sheet formulas on a renamed sheet for explicit `Old!A1` or
  // sheet-scoped `<definedName>` references.
  if deleted_sid is None {
    if self.sheet_formula_map.get(lookup_key) is Some(coords) &&
      self.find_sheet_id(lookup_key) is Some(sid) {
      coords.each((coord, _) => {
        let ck = CellKey::{ sheet_id: sid, row: coord.row, col: coord.col, }
        if !seen.contains(ck) {
          seen[ck] = true
          keys.push(ck)
        }
      })
    }
  }
  for k in keys {
    if deleted_sid == Some(k.sheet_id) {
      continue
    }
    guard self.formulas.get(k) is Some(fe) else { continue }
    let (base_ast, dr, dc) = self.formula_ast_of(fe)
    let inst_ast = if dr != 0 || dc != 0 {
      let (s, _) = shift_instantiated_ast(base_ast, dr, dc)
      s
    } else {
      base_ast
    }
    let (next_ast, changed) = inst_ast.rewrite_sheet_ref(old_name, new_name)
    let formula_sheet = self.sheet_name_of(k.sheet_id)
    let coord = make_coord(k.row, k.col)
    if !changed {
      if self.ast_uses_defined_names(
          k.sheet_id,
          inst_ast,
          changed_defined_names,
          [],
        ) {
        self.track_cross_sheet_refs(k, formula_sheet, coord, inst_ast)
        self.mark_formula_dirty(k, fe)
        fe.force_eval = true
      }
      continue
    }
    let old_raw = self.formula_text_of(fe)
    let (next_raw, _) = @store.rewrite_formula_sheet_refs(
      old_raw, old_name, new_name,
    )
    let final_raw = if next_raw.has_prefix("=") {
      next_raw
    } else {
      "=" + next_raw
    }
    if self.shared_group_at.get(k) is Some(gid) {
      self.shared_group_at.remove(k)
      if self.shared_groups.get(gid) is Some(g) {
        g.exceptions[coord] = true
      }
    }
    fe.kind = FormulaKind::Direct(raw=final_raw, ast=next_ast)
    self.track_cross_sheet_refs(k, formula_sheet, coord, next_ast)
    self.mark_formula_dirty(k, fe)
    fe.force_eval = true
    rewritten.push((formula_sheet, coord, final_raw))
  }
  rewritten
}

///|
/// Rename a worksheet inside `CalcWorkbook`, rewriting cross-sheet formula ASTs,
/// table definitions, chart bindings, and tracking indexes.
/// Returns `(sheet_name, coord, new_raw_expr)` for all rewritten formulas.
pub fn CalcWorkbook::rename_sheet(
  self : CalcWorkbook,
  old_name : String,
  new_name : String,
) -> Array[(String, @store.CellCoord, String)] {
  guard self.find_sheet_id(old_name) is Some(sid) else { return [] }
  let canon_old = self.sheet_name_of(sid)
  if canon_old == new_name {
    return []
  }
  let next_sheets : Array[SheetEntry] = []
  for entry in self.sheets {
    if entry.id == sid {
      next_sheets.push(SheetEntry::{
        id: entry.id,
        name: new_name,
        grid: entry.grid,
      })
    } else {
      next_sheets.push(entry)
    }
  }
  self.sheets = next_sheets
  self.tables.each((_, td) => {
    if @store.eq_sheet_name(td.sheet_name, canon_old) {
      self.tables[td.name.to_lower()] = TableDef::{
        ..td,
        sheet_name: new_name,
      }
    }
  })
  for cb in self.chart_bindings {
    if cb.sheet_id == sid ||
      @store.eq_sheet_name(cb.binding.sheet_name, canon_old) {
      cb.binding = ChartSeriesBinding::{ ..cb.binding, sheet_name: new_name, }
    }
  }
  self.sheet_formula_map = rekey_sheet_formula_map(
    self.sheet_formula_map,
    canon_old,
    Some(new_name),
  )
  self.cross_sheet_dependents = rekey_cross_sheet_dependents(
    self.cross_sheet_dependents,
    canon_old,
    Some(new_name),
  )
  self.dirty_formula_set = rekey_sheet_coord_set(
    self.dirty_formula_set,
    canon_old,
    Some(new_name),
  )
  self.dirty_formula_queue = rekey_sheet_coord_queue(
    self.dirty_formula_queue,
    canon_old,
    Some(new_name),
  )
  self.needs_external_recalc_set = rekey_sheet_coord_set(
    self.needs_external_recalc_set,
    canon_old,
    Some(new_name),
  )
  self.unresolved_formula_set = rekey_sheet_coord_set(
    self.unresolved_formula_set,
    canon_old,
    Some(new_name),
  )
  self.last_evaluated_coords = rekey_sheet_coord_queue(
    self.last_evaluated_coords,
    canon_old,
    Some(new_name),
  )
  let changed_defined_names = self.rewrite_defined_names_for_sheet_event(
    canon_old,
    Some(new_name),
  )
  let rewritten = self.rewrite_formulas_for_sheet_event(
    canon_old,
    Some(new_name),
    None,
    new_name.to_lower(),
    changed_defined_names,
  )
  let rev = self.next_rev()
  self.structure_rev[sid] = rev
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
  rewritten
}

///|
/// Delete a worksheet inside `CalcWorkbook`, removing its formulas/spills/tables,
/// invalidating its chart bindings, and rewriting cross-sheet references to `#REF!`.
pub fn CalcWorkbook::delete_sheet(
  self : CalcWorkbook,
  name : String,
) -> Array[(String, @store.CellCoord, String)] {
  guard self.find_sheet_id(name) is Some(sid) else { return [] }
  let canon_name = self.sheet_name_of(sid)
  let changed_defined_names = self.rewrite_defined_names_for_sheet_event(
    canon_name,
    None,
  )
  let rewritten = self.rewrite_formulas_for_sheet_event(
    canon_name,
    None,
    Some(sid),
    canon_name.to_lower(),
    changed_defined_names,
  )
  let rev = self.next_rev()
  let remove_keys : Array[CellKey] = []
  self.formulas.each((k, _) => if k.sheet_id == sid { remove_keys.push(k) })
  for k in remove_keys {
    self.detach_formula_at(k, rev)
  }
  self.spill_regions_by_sheet.remove(sid)
  self.spill_row_buckets.remove(sid)
  self.spill_tall_by_sheet.remove(sid)
  self.hidden_rows.remove(sid)
  self.hidden_cols.remove(sid)
  self.cleared_spills.remove(sid)
  self.structural_dirty.remove(sid)
  self.visibility_rev.remove(sid)
  self.structure_rev.remove(sid)
  let next_sheets : Array[SheetEntry] = []
  for entry in self.sheets {
    if entry.id != sid {
      next_sheets.push(entry)
    }
  }
  self.sheets = next_sheets
  let drop_tables : Array[String] = []
  self.tables.each((k, td) => {
    if @store.eq_sheet_name(td.sheet_name, canon_name) {
      drop_tables.push(k)
    }
  })
  for k in drop_tables {
    self.tables.remove(k)
  }
  for cb in self.chart_bindings {
    if cb.sheet_id == sid ||
      @store.eq_sheet_name(cb.binding.sheet_name, canon_name) {
      self.invalidated_chart_series[(
        cb.binding.chart_part,
        cb.binding.series_index,
      )] = true
      cb.cached_values = ReadOnlyArray::from_array([])
      self.set_chart_binding_dirty(cb, true)
    }
  }
  self.sheet_formula_map = rekey_sheet_formula_map(
    self.sheet_formula_map,
    canon_name,
    None,
  )
  self.cross_sheet_dependents = rekey_cross_sheet_dependents(
    self.cross_sheet_dependents,
    canon_name,
    None,
  )
  self.dirty_formula_set = rekey_sheet_coord_set(
    self.dirty_formula_set,
    canon_name,
    None,
  )
  self.dirty_formula_queue = rekey_sheet_coord_queue(
    self.dirty_formula_queue,
    canon_name,
    None,
  )
  self.needs_external_recalc_set = rekey_sheet_coord_set(
    self.needs_external_recalc_set,
    canon_name,
    None,
  )
  self.unresolved_formula_set = rekey_sheet_coord_set(
    self.unresolved_formula_set,
    canon_name,
    None,
  )
  self.last_evaluated_coords = rekey_sheet_coord_queue(
    self.last_evaluated_coords,
    canon_name,
    None,
  )
  self.bump_read_epoch()
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
  rewritten
}

///|
/// Clone all literal values and formulas from `src_name` into a fresh sheet `new_name`.
pub fn CalcWorkbook::copy_sheet(
  self : CalcWorkbook,
  src_name : String,
  new_name : String,
) -> Int32 {
  guard self.find_sheet_id(src_name) is Some(src_sid) else {
    return self.add_sheet(new_name)
  }
  let src_entry = self.sheet_entry_by_id(src_sid).unwrap()
  let mut cloned_grid = @store.SheetGrid::empty()
  @store.LiveSpanCursor::for_each_range(
    src_entry.grid,
    1,
    1,
    @store.MAX_ROW,
    @store.MAX_COL,
    cell => {
      let ck = CellKey::{ sheet_id: src_sid, row: cell.row, col: cell.col, }
      if !self.formulas.contains(ck) && !self.spill_owner.contains(ck) {
        let (next_g, _) = cloned_grid.set_cell(cell.row, cell.col, cell.record)
        cloned_grid = next_g
      }
    },
  )
  let new_sid = self.add_sheet(new_name, grid=cloned_grid)
  let saved_mode = self.env.mode
  self.env = CalcEnv::{ ..self.env, mode: CalcMode::Manual, }
  let src_formulas : Array[(@store.CellCoord, String, @store.CellValue)] = []
  self.formulas.each((k, fe) => {
    if k.sheet_id == src_sid {
      src_formulas.push(
        (make_coord(k.row, k.col), self.formula_text_of(fe), fe.cached_value),
      )
    }
  })
  src_formulas.sort_by((a, b) => Compare::compare(a.0, b.0))
  for item in src_formulas {
    ignore(
      self.set_formula(new_name, item.0, item.1, initial_cached_value=item.2),
    )
  }
  self.env = CalcEnv::{ ..self.env, mode: saved_mode, }
  if saved_mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
  new_sid
}

///|
/// Reorder `self.sheets` from `from_index` to `to_index`.
pub fn CalcWorkbook::move_sheet(
  self : CalcWorkbook,
  from_index : Int32,
  to_index : Int32,
) -> Unit {
  if from_index < 0 ||
    from_index >= self.sheets.length() ||
    to_index < 0 ||
    to_index >= self.sheets.length() ||
    from_index == to_index {
    return
  }
  let entry = self.sheets.remove(from_index)
  self.sheets.insert(to_index, entry)
  self.bump_read_epoch()
}

///|
/// Physically compact every worksheet's `SheetGrid` in-place while keeping all
/// live values, formulas, spills, and calculation revisions 100% invariant.
pub fn CalcWorkbook::compact_storage(
  self : CalcWorkbook,
) -> @store.CompactionStats {
  let mut total = @store.CompactionStats::empty()
  for entry in self.sheets {
    let (compacted, st) = entry.grid.compact()
    entry.grid = compacted
    total = total.add(st)
  }
  total
}
