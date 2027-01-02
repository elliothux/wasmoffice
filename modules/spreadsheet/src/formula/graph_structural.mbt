///|
/// Per-sheet and cross-sheet formula indexing, chart series structural shifting
/// and dirty-part refcounting, and targeted structural axis transforms with undo deltas.

///|
/// Breakdown of formula counts recorded by the most recent structural transform.
#derive(Debug, Eq)
pub struct StructuralTransformMetrics {
  target_sheet_formulas : Int32
  cross_sheet_candidates : Int32
  rewritten_formulas : Int32
}

///|
fn empty_structural_transform_metrics() -> StructuralTransformMetrics {
  StructuralTransformMetrics::{
    target_sheet_formulas: 0,
    cross_sheet_candidates: 0,
    rewritten_formulas: 0,
  }
}

///|
/// Undo delta captured from a targeted structural axis transform.
/// Contains only formulas on `target_sheet` or cross-sheet dependents that were
/// deleted or rewritten, plus chart bindings referencing `target_sheet`.
pub struct AxisTransformUndoDelta {
  affected_formulas : Array[(String, @store.CellCoord, String)]
  affected_charts : Array[(ChartSeriesBinding, Bool)]
  affected_defined_names : Array[((String, String), DefinedNameEntry)]
  visited_formula_count : Int32
  target_sheet_formulas : Int32
  cross_sheet_candidates : Int32
  rewritten_formulas : Int32
}

///|
fn empty_axis_undo_delta() -> AxisTransformUndoDelta {
  AxisTransformUndoDelta::{
    affected_formulas: [],
    affected_charts: [],
    affected_defined_names: [],
    visited_formula_count: 0,
    target_sheet_formulas: 0,
    cross_sheet_candidates: 0,
    rewritten_formulas: 0,
  }
}

///|
fn clone_dirty_chart_parts_set(src : Map[String, Int32]) -> Map[String, Int32] {
  let out : Map[String, Int32] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn CalcWorkbook::set_chart_binding_dirty(
  self : CalcWorkbook,
  cb : ChartBindingState,
  dirty : Bool,
) -> Unit {
  if cb.dirty == dirty {
    return
  }
  cb.dirty = dirty
  let part = cb.binding.chart_part
  let prev = self.dirty_chart_parts_set.get(part).unwrap_or(0)
  if dirty {
    self.dirty_chart_parts_set[part] = prev + 1
  } else if prev <= 1 {
    self.dirty_chart_parts_set.remove(part)
  } else {
    self.dirty_chart_parts_set[part] = prev - 1
  }
}

///|
fn clone_rev_map(src : Map[CellKey, UInt64]) -> Map[CellKey, UInt64] {
  let out : Map[CellKey, UInt64] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_sheet_rev_map(src : Map[Int32, UInt64]) -> Map[Int32, UInt64] {
  let out : Map[Int32, UInt64] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn clone_hidden_map(
  src : Map[Int32, Map[Int32, Bool]],
) -> Map[Int32, Map[Int32, Bool]] {
  let out : Map[Int32, Map[Int32, Bool]] = Map([])
  src.each((sid, rows) => {
    let copy_rows : Map[Int32, Bool] = Map([])
    rows.each((r, b) => copy_rows[r] = b)
    out[sid] = copy_rows
  })
  out
}

///|
fn clone_shared_group(g : SharedFormulaGroup) -> SharedFormulaGroup {
  let exceptions : Map[@store.CellCoord, Bool] = Map([])
  g.exceptions.each((k, v) => exceptions[k] = v)
  SharedFormulaGroup::{
    master_coord: g.master_coord,
    range: g.range,
    template: g.template,
    exceptions,
  }
}

///|
fn clone_string_coord_map(
  src : Map[String, Map[@store.CellCoord, Bool]],
) -> Map[String, Map[@store.CellCoord, Bool]] {
  let out : Map[String, Map[@store.CellCoord, Bool]] = Map([])
  src.each((k, coords) => {
    let copy_coords : Map[@store.CellCoord, Bool] = Map([])
    coords.each((c, v) => copy_coords[c] = v)
    out[k] = copy_coords
  })
  out
}

///|
fn clone_cross_sheet_dependents(
  src : Map[String, Map[(String, @store.CellCoord), Bool]],
) -> Map[String, Map[(String, @store.CellCoord), Bool]] {
  let out : Map[String, Map[(String, @store.CellCoord), Bool]] = Map([])
  src.each((k, deps) => {
    let copy_deps : Map[(String, @store.CellCoord), Bool] = Map([])
    deps.each((pair, v) => copy_deps[pair] = v)
    out[k] = copy_deps
  })
  out
}

///|
fn clone_formula_cross_sheets(
  src : Map[CellKey, Array[String]],
) -> Map[CellKey, Array[String]] {
  let out : Map[CellKey, Array[String]] = Map([])
  src.each((k, sheets) => out[k] = sheets.copy())
  out
}

///|
fn clone_chart_invalidated_map(
  src : Map[(String, Int32), Bool],
) -> Map[(String, Int32), Bool] {
  let out : Map[(String, Int32), Bool] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn collect_cross_sheet_names(
  expr : Expr,
  formula_sheet : String,
  tables : Map[String, TableDef],
  defined_names : Map[(String, String), DefinedNameEntry],
  out : Array[String],
  visiting_names : Array[String],
) -> Unit {
  match expr {
    EmptyArg | Number(_) | Text(_) | Bool(_) | Error(_) => ()
    StructuredRef(table~, ..) =>
      if tables.get(table.to_lower()) is Some(td) {
        if !@store.eq_sheet_name(td.sheet_name, formula_sheet) {
          push_unique_string(out, td.sheet_name.to_lower())
        }
      }
    NameRef(name) => {
      let name_key = name.to_lower()
      let sheet_key = formula_sheet.to_lower()
      let resolved = if !sheet_key.is_empty() &&
        defined_names.get((sheet_key, name_key)) is Some(entry) {
        Some(((sheet_key, name_key), entry))
      } else {
        match defined_names.get(("", name_key)) {
          Some(entry) => Some((("", name_key), entry))
          None => None
        }
      }
      if resolved is Some((key, entry)) && entry.ast is Some(dn_ast) {
        let vkey = defined_name_visit_key(key.0, key.1)
        if visiting_names.length() < 16 &&
          push_unique_visit(visiting_names, vkey) {
          if entry.def.local_sheet_name is Some(ls) &&
            !@store.eq_sheet_name(ls, formula_sheet) {
            push_unique_string(out, ls.to_lower())
          }
          collect_cross_sheet_names(
            dn_ast,
            entry.def.local_sheet_name.unwrap_or(formula_sheet),
            tables,
            defined_names,
            out,
            visiting_names,
          )
          ignore(visiting_names.pop())
        }
      }
    }
    CellRef(sheet~, ..) | RangeRef(sheet~, ..) | SpillRef(sheet~, ..) =>
      match sheet {
        Some(name) =>
          if !@store.eq_sheet_name(name, formula_sheet) {
            push_unique_string(out, name.to_lower())
          }
        None => ()
      }
    RefUnion(items) =>
      for item in items {
        collect_cross_sheet_names(
          item, formula_sheet, tables, defined_names, out, visiting_names,
        )
      }
    Unary(expr~, ..) =>
      collect_cross_sheet_names(
        expr, formula_sheet, tables, defined_names, out, visiting_names,
      )
    Binary(left~, right~, ..) => {
      collect_cross_sheet_names(
        left, formula_sheet, tables, defined_names, out, visiting_names,
      )
      collect_cross_sheet_names(
        right, formula_sheet, tables, defined_names, out, visiting_names,
      )
    }
    Call(args~, ..) =>
      for arg in args {
        collect_cross_sheet_names(
          arg, formula_sheet, tables, defined_names, out, visiting_names,
        )
      }
  }
}

///|
fn CalcWorkbook::untrack_cross_sheet_refs(
  self : CalcWorkbook,
  key : CellKey,
  formula_sheet : String,
  coord : @store.CellCoord,
) -> Unit {
  match self.formula_cross_sheets.get(key) {
    None => ()
    Some(targets) => {
      let item = (formula_sheet, coord)
      for target in targets {
        match self.cross_sheet_dependents.get(target) {
          Some(deps) => {
            deps.remove(item)
            if deps.is_empty() {
              self.cross_sheet_dependents.remove(target)
            }
          }
          None => ()
        }
      }
      self.formula_cross_sheets.remove(key)
    }
  }
}

///|
fn CalcWorkbook::track_cross_sheet_refs(
  self : CalcWorkbook,
  key : CellKey,
  formula_sheet : String,
  coord : @store.CellCoord,
  ast : Expr,
) -> Unit {
  self.untrack_cross_sheet_refs(key, formula_sheet, coord)
  let targets : Array[String] = []
  collect_cross_sheet_names(
    ast,
    formula_sheet,
    self.tables,
    self.defined_names,
    targets,
    [],
  )
  if targets.is_empty() {
    return
  }
  self.formula_cross_sheets[key] = targets
  let item = (formula_sheet, coord)
  for target in targets {
    let deps = match self.cross_sheet_dependents.get(target) {
      Some(existing) => existing
      None => {
        let created : Map[(String, @store.CellCoord), Bool] = Map([])
        self.cross_sheet_dependents[target] = created
        created
      }
    }
    deps[item] = true
  }
}

///|
/// Return the number of formulas visited by the most recent structural transform.
pub fn CalcWorkbook::last_structural_visited_formulas(
  self : CalcWorkbook,
) -> Int32 {
  self.last_structural_visited_formulas_val
}

///|
/// Return target-sheet, cross-sheet candidate, and rewritten formula counts from
/// the most recent structural transform.
pub fn CalcWorkbook::last_structural_metrics(
  self : CalcWorkbook,
) -> StructuralTransformMetrics {
  self.last_structural_metrics_val
}

///|
/// Return the current `ChartSeriesBinding` for `(chart_part, series_index)`, if registered.
pub fn CalcWorkbook::chart_binding(
  self : CalcWorkbook,
  chart_part : String,
  series_index : Int32,
) -> ChartSeriesBinding? {
  for cb in self.chart_bindings {
    if cb.binding.chart_part == chart_part &&
      cb.binding.series_index == series_index {
      return Some(cb.binding)
    }
  }
  None
}

///|
/// Return whether any active (non-invalidated) chart series binding on `sheet`
/// intersects rows `[r1, r2]`.
pub fn CalcWorkbook::has_chart_binding_in_rows(
  self : CalcWorkbook,
  sheet : String,
  r1 : Int32,
  r2 : Int32,
) -> Bool {
  if r1 > r2 {
    return false
  }
  for cb in self.chart_bindings {
    if self.is_chart_series_invalidated(
        cb.binding.chart_part,
        cb.binding.series_index,
      ) {
      continue
    }
    if @store.eq_sheet_name(cb.binding.sheet_name, sheet) &&
      cb.binding.range_r2 >= r1 &&
      cb.binding.range_r1 <= r2 {
      return true
    }
  }
  false
}

///|
/// Return whether any active (non-invalidated) chart series binding on `sheet`
/// intersects columns `[c1, c2]`.
pub fn CalcWorkbook::has_chart_binding_in_cols(
  self : CalcWorkbook,
  sheet : String,
  c1 : Int32,
  c2 : Int32,
) -> Bool {
  if c1 > c2 {
    return false
  }
  for cb in self.chart_bindings {
    if self.is_chart_series_invalidated(
        cb.binding.chart_part,
        cb.binding.series_index,
      ) {
      continue
    }
    if @store.eq_sheet_name(cb.binding.sheet_name, sheet) &&
      cb.binding.range_c2 >= c1 &&
      cb.binding.range_c1 <= c2 {
      return true
    }
  }
  false
}

///|
/// Return whether `(chart_part, series_index)` was invalidated by a structural deletion or overflow.
pub fn CalcWorkbook::is_chart_series_invalidated(
  self : CalcWorkbook,
  chart_part : String,
  series_index : Int32,
) -> Bool {
  self.invalidated_chart_series.get((chart_part, series_index)) == Some(true)
}

///|
/// Restore exact pre-transform chart series bindings and invalidation flags,
/// marking each restored chart part dirty.
pub fn CalcWorkbook::restore_chart_bindings(
  self : CalcWorkbook,
  bindings : Array[(ChartSeriesBinding, Bool)],
) -> Unit {
  if bindings.is_empty() {
    return
  }
  self.bump_read_epoch()
  for pair in bindings {
    let (prev_binding, was_invalidated) = pair
    let ck = (prev_binding.chart_part, prev_binding.series_index)
    if was_invalidated {
      self.invalidated_chart_series[ck] = true
    } else {
      self.invalidated_chart_series.remove(ck)
    }
    let mut found = false
    for cb in self.chart_bindings {
      if cb.binding.chart_part == prev_binding.chart_part &&
        cb.binding.series_index == prev_binding.series_index {
        cb.binding = prev_binding
        self.set_chart_binding_dirty(cb, true)
        if was_invalidated {
          cb.cached_values = ReadOnlyArray::from_array([])
        }
        found = true
        break
      }
    }
    if !found {
      let sid = self.ensure_sheet(prev_binding.sheet_name)
      let cb = ChartBindingState::{
        binding: prev_binding,
        sheet_id: sid,
        cached_values: ReadOnlyArray::from_array([]),
        dirty: false,
      }
      self.chart_bindings.push(cb)
      self.set_chart_binding_dirty(cb, true)
    }
  }
  if self.env.mode == CalcMode::Automatic {
    for cb in self.chart_bindings {
      if cb.dirty {
        if self.is_chart_series_invalidated(
            cb.binding.chart_part,
            cb.binding.series_index,
          ) {
          cb.cached_values = ReadOnlyArray::from_array([])
        } else {
          cb.cached_values = self.read_chart_values(cb.sheet_id, cb.binding)
        }
        self.set_chart_binding_dirty(cb, false)
      }
    }
  }
}

///|
priv struct StagedFormulaTransform {
  old_coord : @store.CellCoord
  formula_sheet : String
  old_raw : String
  next_key : CellKey?
  entry : FormulaEntry
  final_ast : Expr
  ref_changed : Bool
  moved : Bool
  shared_gid : Int32?
}

///|
/// Apply a structural axis transform targeting ONLY formulas on `sheet_name` and
/// cross-sheet formulas referencing `sheet_name`, without scanning unrelated sheets.
fn CalcWorkbook::apply_axis_transform_delta(
  self : CalcWorkbook,
  sheet_id : Int32,
  sheet_name : String,
  t : AxisTransform,
) -> AxisTransformUndoDelta {
  let entry = match self.sheet_entry_by_id(sheet_id) {
    Some(e) => e
    None => {
      self.last_structural_visited_formulas_val = 0
      self.last_structural_metrics_val = empty_structural_transform_metrics()
      return empty_axis_undo_delta()
    }
  }
  let rev = self.next_rev()
  let canon_target = entry.name.to_lower()
  // Collect ONLY formulas on target_sheet + cross-sheet dependents referencing target_sheet.
  let visited_keys : Array[CellKey] = []
  let visited_set : Map[CellKey, Bool] = Map([])
  match self.sheet_formula_map.get(canon_target) {
    Some(coords) =>
      coords.each((coord, _) => {
        let ck = CellKey::{ sheet_id, row: coord.row, col: coord.col, }
        if !visited_set.contains(ck) {
          visited_set[ck] = true
          visited_keys.push(ck)
        }
      })
    None => ()
  }
  match self.cross_sheet_dependents.get(canon_target) {
    Some(deps) =>
      deps.each((pair, _) => {
        match self.find_sheet_id(pair.0) {
          Some(dep_sid) => {
            let ck = CellKey::{
              sheet_id: dep_sid,
              row: pair.1.row,
              col: pair.1.col,
            }
            if !visited_set.contains(ck) {
              visited_set[ck] = true
              visited_keys.push(ck)
            }
          }
          None => ()
        }
      })
    None => ()
  }
  // Clear existing spills anchored by formulas on the mutated sheet before remap.
  for ck in visited_keys {
    if ck.sheet_id == sheet_id && self.spill_regions.contains(ck) {
      self.clear_spill_owned_by(ck, rev, None)
      self.remove_spill_region(ck)
    }
  }
  match t {
    InsertRows(at~, count~) => {
      let (next_grid, _) = entry.grid.insert_rows(at, count)
      entry.grid = next_grid.trim_empty_tail(@store.MAX_ROW, @store.MAX_COL)
    }
    DeleteRows(at~, count~) => {
      let (next_grid, _, _) = entry.grid.delete_rows(at, count)
      entry.grid = next_grid
    }
    MoveRows(from~, count~, to~) => {
      if from >= 1 && to >= 1 {
        let req_rows = (from + count - 1).max(to + count - 1)
        if entry.grid.row_axis.len() < req_rows {
          let (expanded, _) = entry.grid.insert_rows(
            entry.grid.row_axis.len() + 1,
            req_rows - entry.grid.row_axis.len(),
          )
          entry.grid = expanded
        }
      }
      let (next_grid, _) = entry.grid.move_rows(from, count, to)
      entry.grid = next_grid
    }
    InsertCols(at~, count~) => {
      let (next_grid, _) = entry.grid.insert_cols(at, count)
      entry.grid = next_grid.trim_empty_tail(@store.MAX_ROW, @store.MAX_COL)
    }
    DeleteCols(at~, count~) => {
      let (next_grid, _, _) = entry.grid.delete_cols(at, count)
      entry.grid = next_grid
    }
  }
  self.aggregates_reg.on_axis_changed(
    sheet_id,
    entry.grid.row_axis.generation(),
    entry.grid.col_axis.generation(),
  )
  self.hidden_rows[sheet_id] = remap_hidden_map(
    self.hidden_rows.get(sheet_id),
    t,
    true,
  )
  self.hidden_cols[sheet_id] = remap_hidden_map(
    self.hidden_cols.get(sheet_id),
    t,
    false,
  )
  // Phase 1: capture pre-transform state and detach ONLY visited formulas.
  let staged : Array[StagedFormulaTransform] = []
  let target_sheet_gids : Map[Int32, Bool] = Map([])
  let affected_formulas : Array[(String, @store.CellCoord, String)] = []
  let mut visited_count = 0
  let mut target_sheet_formulas = 0
  let mut cross_sheet_candidates = 0
  for k in visited_keys {
    let fe = match self.formulas.get(k) {
      Some(f) => f
      None => continue
    }
    visited_count += 1
    if k.sheet_id == sheet_id {
      target_sheet_formulas += 1
    } else {
      cross_sheet_candidates += 1
    }
    let formula_sheet = self.sheet_name_of(k.sheet_id)
    let old_coord = make_coord(k.row, k.col)
    let old_item = (formula_sheet, old_coord)
    let old_raw = self.formula_text_of(fe)
    let (base_ast, dr, dc) = self.formula_ast_of(fe)
    let shifted_raw_ast = if dr != 0 || dc != 0 {
      let (inst_ast, _) = shift_instantiated_ast(base_ast, dr, dc)
      inst_ast
    } else {
      base_ast
    }
    let next_key = if k.sheet_id == sheet_id {
      let (nr, _) = transform_point_index(k.row, t, true)
      let (nc, _) = transform_point_index(k.col, t, false)
      match (nr, nc) {
        (Some(r), Some(c)) =>
          Some(CellKey::{ sheet_id: k.sheet_id, row: r, col: c, })
        _ => None
      }
    } else {
      Some(k)
    }
    let (final_ast, ref_changed) = match next_key {
      Some(_) => shifted_raw_ast.transform_axis(formula_sheet, sheet_name, t)
      None => (shifted_raw_ast, false)
    }
    let moved = match next_key {
      Some(nk) => nk != k
      None => false
    }
    let shared_gid = match fe.kind {
      Shared(group_id~, ..) => Some(group_id)
      Direct(..) => None
    }
    // Detach old entries for this visited formula only.
    self.clear_formula_dirty(k, fe)
    self.untrack_sheet_formula(k)
    self.untrack_cross_sheet_refs(k, formula_sheet, old_coord)
    self.needs_external_recalc_set.remove(old_item)
    self.unresolved_formula_set.remove(old_item)
    self.dep_index.clear_node(fe.node_id)
    self.node_to_key.remove(fe.node_id)
    self.formulas.remove(k)
    match shared_gid {
      Some(gid) => {
        self.shared_group_at.remove(k)
        if k.sheet_id == sheet_id {
          target_sheet_gids[gid] = true
        } else {
          match self.shared_groups.get(gid) {
            Some(g) => g.exceptions[old_coord] = true
            None => ()
          }
        }
      }
      None => ()
    }
    staged.push(StagedFormulaTransform::{
      old_coord,
      formula_sheet,
      old_raw,
      next_key,
      entry: fe,
      final_ast,
      ref_changed,
      moved,
      shared_gid,
    })
  }
  target_sheet_gids.each((gid, _) => self.shared_groups.remove(gid))
  // Phase 2: reattach surviving formulas without colliding on shifted coordinates.
  let external_to_reindex : Array[(CellKey, FormulaEntry, Expr)] = []
  let mut rewritten_formulas = 0
  for st in staged {
    let next_key = match st.next_key {
      Some(nk) => nk
      None => {
        affected_formulas.push((st.formula_sheet, st.old_coord, st.old_raw))
        continue
      }
    }
    if st.ref_changed {
      rewritten_formulas += 1
      affected_formulas.push((st.formula_sheet, st.old_coord, st.old_raw))
    }
    let fe = st.entry
    let next_coord = make_coord(next_key.row, next_key.col)
    let next_item = (st.formula_sheet, next_coord)
    fe.kind = match (fe.kind, st.shared_gid) {
      (Direct(raw~, ..), None) =>
        if st.ref_changed {
          FormulaKind::Direct(
            raw=st.final_ast.to_formula_string(),
            ast=st.final_ast,
          )
        } else {
          FormulaKind::Direct(raw~, ast=st.final_ast)
        }
      _ =>
        FormulaKind::Direct(
          raw=st.final_ast.to_formula_string(),
          ast=st.final_ast,
        )
    }
    if fe.preserve_external && !(fe.capability is Computable) {
      match fe.capability {
        UnsupportedFunction(_) => {
          if st.ref_changed {
            fe.needs_external_recalc = true
            fe.cached_value = @store.CellValue::Empty
            ignore(
              self.write_grid_cell(
                next_key.sheet_id,
                next_key.row,
                next_key.col,
                @store.CellValue::Empty,
                record_touched=false,
              ),
            )
          }
          if fe.needs_external_recalc {
            self.needs_external_recalc_set[next_item] = true
          }
          fe.dirty = false
          fe.force_eval = false
          external_to_reindex.push((next_key, fe, st.final_ast))
        }
        UnresolvedDeps(_) => {
          self.unresolved_formula_set[next_item] = true
          fe.dirty = false
          fe.force_eval = false
        }
        Computable => ()
      }
    } else {
      if fe.capability is UnresolvedDeps(_) {
        self.unresolved_formula_set[next_item] = true
      }
      self.mark_formula_dirty(next_key, fe)
      fe.force_eval = true
    }
    self.formulas[next_key] = fe
    self.node_to_key[fe.node_id] = next_key
    self.track_sheet_formula(next_key)
    self.track_cross_sheet_refs(
      next_key,
      st.formula_sheet,
      next_coord,
      st.final_ast,
    )
    if st.moved {
      self.ref_identity_rev[next_key] = rev
    }
  }
  self.cleared_spills.remove(sheet_id)
  for pair in external_to_reindex {
    let (ek, efe, east) = pair
    let deps = self.extract_static_deps(ek.sheet_id, east, 0, 0)
    efe.read_deps = deps
    self.dep_index.replace_node_deps(efe.node_id, deps)
  }
  self.record_structural_dirty(sheet_id, t)
  self.structure_rev[sheet_id] = rev
  self.shift_tables_for_axis(sheet_name, t)
  let affected_defined_names = self.shift_defined_names_for_axis(sheet_name, t)
  // Shift chart series bindings on the mutated sheet and record undo state.
  let affected_charts : Array[(ChartSeriesBinding, Bool)] = []
  for cb in self.chart_bindings {
    if cb.sheet_id == sheet_id {
      let ck = (cb.binding.chart_part, cb.binding.series_index)
      let prev_invalidated = self.invalidated_chart_series.get(ck) == Some(true)
      affected_charts.push((cb.binding, prev_invalidated))
      if prev_invalidated {
        self.set_chart_binding_dirty(cb, true)
        cb.cached_values = ReadOnlyArray::from_array([])
        continue
      }
      let (rs, _) = transform_span(
        cb.binding.range_r1,
        cb.binding.range_r2,
        t,
        true,
      )
      let (cs, _) = transform_span(
        cb.binding.range_c1,
        cb.binding.range_c2,
        t,
        false,
      )
      match (rs, cs) {
        (Some((r1, r2)), Some((c1, c2))) => {
          cb.binding = ChartSeriesBinding::{
            chart_part: cb.binding.chart_part,
            series_index: cb.binding.series_index,
            sheet_name: cb.binding.sheet_name,
            range_r1: r1,
            range_c1: c1,
            range_r2: r2,
            range_c2: c2,
          }
          self.set_chart_binding_dirty(cb, true)
        }
        _ => {
          self.invalidated_chart_series[ck] = true
          cb.cached_values = ReadOnlyArray::from_array([])
          self.set_chart_binding_dirty(cb, true)
        }
      }
    }
  }
  self.last_structural_visited_formulas_val = visited_count
  self.last_structural_metrics_val = StructuralTransformMetrics::{
    target_sheet_formulas,
    cross_sheet_candidates,
    rewritten_formulas,
  }
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
  AxisTransformUndoDelta::{
    affected_formulas,
    affected_charts,
    affected_defined_names,
    visited_formula_count: visited_count,
    target_sheet_formulas,
    cross_sheet_candidates,
    rewritten_formulas,
  }
}

///|
/// Insert `count` rows at 1-based row `at`, returning a targeted undo delta.
pub fn CalcWorkbook::insert_rows_with_delta(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> AxisTransformUndoDelta {
  if count <= 0 {
    self.last_structural_visited_formulas_val = 0
    self.last_structural_metrics_val = empty_structural_transform_metrics()
    return empty_axis_undo_delta()
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform_delta(
    sid,
    sheet,
    AxisTransform::InsertRows(at~, count~),
  )
}

///|
/// Delete `count` rows starting at 1-based row `at`, returning a targeted undo delta.
pub fn CalcWorkbook::delete_rows_with_delta(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> AxisTransformUndoDelta {
  if count <= 0 {
    self.last_structural_visited_formulas_val = 0
    self.last_structural_metrics_val = empty_structural_transform_metrics()
    return empty_axis_undo_delta()
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform_delta(
    sid,
    sheet,
    AxisTransform::DeleteRows(at~, count~),
  )
}

///|
/// Move `count` rows starting at `from` so the block begins at `to`, returning a targeted undo delta.
pub fn CalcWorkbook::move_rows_with_delta(
  self : CalcWorkbook,
  sheet : String,
  from : Int32,
  count : Int32,
  to : Int32,
) -> AxisTransformUndoDelta {
  if count <= 0 {
    self.last_structural_visited_formulas_val = 0
    self.last_structural_metrics_val = empty_structural_transform_metrics()
    return empty_axis_undo_delta()
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform_delta(
    sid,
    sheet,
    AxisTransform::MoveRows(from~, count~, to~),
  )
}

///|
/// Insert `count` columns at 1-based column `at`, returning a targeted undo delta.
pub fn CalcWorkbook::insert_cols_with_delta(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> AxisTransformUndoDelta {
  if count <= 0 {
    self.last_structural_visited_formulas_val = 0
    self.last_structural_metrics_val = empty_structural_transform_metrics()
    return empty_axis_undo_delta()
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform_delta(
    sid,
    sheet,
    AxisTransform::InsertCols(at~, count~),
  )
}

///|
/// Delete `count` columns starting at 1-based column `at`, returning a targeted undo delta.
pub fn CalcWorkbook::delete_cols_with_delta(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> AxisTransformUndoDelta {
  if count <= 0 {
    self.last_structural_visited_formulas_val = 0
    self.last_structural_metrics_val = empty_structural_transform_metrics()
    return empty_axis_undo_delta()
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform_delta(
    sid,
    sheet,
    AxisTransform::DeleteCols(at~, count~),
  )
}
