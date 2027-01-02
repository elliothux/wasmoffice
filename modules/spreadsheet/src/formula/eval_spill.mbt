///|
fn CalcWorkbook::clear_spill_owned_by(
  self : CalcWorkbook,
  anchor : CellKey,
  rev : UInt64,
  keep_region : SpillRegion?,
) -> Unit {
  let prev = match self.spill_regions.get(anchor) {
    Some(r) => r
    None => return
  }
  for dr in 0..<prev.rows {
    for dc in 0..<prev.cols {
      if dr == 0 && dc == 0 {
        continue
      }
      let ck = CellKey::{
        sheet_id: anchor.sheet_id,
        row: anchor.row + dr,
        col: anchor.col + dc,
      }
      let inside_new = match keep_region {
        Some(nr) =>
          ck.row >= anchor.row &&
          ck.row < anchor.row + nr.rows &&
          ck.col >= anchor.col &&
          ck.col < anchor.col + nr.cols
        None => false
      }
      if !inside_new && self.spill_owner.get(ck) == Some(anchor) {
        self.spill_owner.remove(ck)
        self.record_cleared_spill(ck)
        ignore(
          self.write_grid_cell(
            ck.sheet_id,
            ck.row,
            ck.col,
            Empty,
            record_touched=false,
          ),
        )
        self.notify_cell_facet(ck, DepFacet::Value, rev)
      }
    }
  }
}

///|

///|
priv enum SpillCommitOutcome {
  Committed(@store.CellValue)
  NonArray(@store.CellValue)
}

///|
fn CalcWorkbook::finalize_formula_commit(
  self : CalcWorkbook,
  key : CellKey,
  entry : FormulaEntry,
  next_val : @store.CellValue,
  deps : Array[FacetDep],
  rev : UInt64,
  stats_eval : Array[Int32],
) -> Unit {
  let old_val = entry.cached_value
  entry.read_deps = deps
  self.dep_index.replace_node_deps(entry.node_id, deps)
  entry.cached_value = next_val
  self.clear_formula_dirty(key, entry)
  entry.force_eval = false
  entry.verified_at = rev
  entry.eval_count += 1
  stats_eval[0] += 1
  self.last_evaluated_coords.push(self.queue_item_of(key))
  ignore(
    self.write_grid_cell(
      key.sheet_id,
      key.row,
      key.col,
      next_val,
      record_touched=false,
    ),
  )
  if !same_cell_value(old_val, next_val) {
    entry.changed_at = rev
    self.notify_cell_facet(key, DepFacet::Value, rev)
  }
}

///|
fn CalcWorkbook::commit_non_array_result(
  self : CalcWorkbook,
  key : CellKey,
  entry : FormulaEntry,
  next_val : @store.CellValue,
  deps : Array[FacetDep],
  rev : UInt64,
  stats_eval : Array[Int32],
) -> Unit {
  if self.spill_regions.contains(key) {
    self.clear_spill_owned_by(key, rev, None)
    self.remove_spill_region(key)
    self.notify_cell_facet(key, DepFacet::SpillShape, rev)
    self.notify_cell_facet(key, DepFacet::SpillValues, rev)
    stats_eval[2] += 1
  }
  entry.spill_footprint = []
  self.finalize_formula_commit(key, entry, next_val, deps, rev, stats_eval)
}

///|
fn CalcWorkbook::apply_spill_result(
  self : CalcWorkbook,
  anchor : CellKey,
  entry : FormulaEntry,
  rows : Int32,
  cols : Int32,
  values : ReadOnlyArray[@store.CellValue],
  deps : Array[FacetDep],
  rev : UInt64,
  stats_eval : Array[Int32],
  cancel? : @base.CancellationToken,
) -> SpillCommitOutcome raise @base.CoreError {
  if rows < 1 || cols < 1 {
    self.last_array_visited_coords_val = 0L
    return NonArray(@store.CellValue::Error("#CALC!"))
  }
  let area = match checked_mul_nonneg_i64(rows.to_int64(), cols.to_int64()) {
    Some(a) => a
    None => {
      let err = @base.BudgetExceeded(
        kind="dynamic_array_area_overflow",
        actual=2_147_483_647,
        limit=clamp_i64_to_i32(
          self.dynamic_array_budget_val.max_cells_per_array,
        ),
      )
      self.last_array_visited_coords_val = 0L
      self.last_array_error_val = Some(err)
      raise err
    }
  }
  let existing_total = self.current_total_array_cells(
    excluding_anchor=Some(anchor),
  )
  self.run_array_guard(() => {
    ignore(
      self.dynamic_array_budget_val.check_area(area, existing_total~, cancel?),
    )
  })
  let footprint : Array[CellKey] = []
  let mut obstructed = anchor.row.to_int64() + rows.to_int64() - 1L >
    @store.MAX_ROW.to_int64() ||
    anchor.col.to_int64() + cols.to_int64() - 1L > @store.MAX_COL.to_int64()
  let mut visited = 0L
  if !obstructed {
    for dr in 0..<rows {
      for dc in 0..<cols {
        if dr == 0 && dc == 0 {
          continue
        }
        match cancel {
          Some(tok) if (visited & 4095L) == 0L =>
            self.run_array_guard(() => tok.check())
          _ => ()
        }
        visited += 1L
        let r = anchor.row + dr
        let c = anchor.col + dc
        let ck = CellKey::{ sheet_id: anchor.sheet_id, row: r, col: c, }
        footprint.push(ck)
        let f_rev = self.get_facet_rev(
          DepTarget::Cell(sheet_id=ck.sheet_id, row=ck.row, col=ck.col),
          DepFacet::Value,
        )
        deps.push(FacetDep::{
          target: DepTarget::Cell(sheet_id=ck.sheet_id, row=ck.row, col=ck.col),
          facet: DepFacet::Value,
          rev: f_rev,
        })
        if self.formulas.contains(ck) {
          obstructed = true
        } else {
          match self.raw_grid_value(ck.sheet_id, ck.row, ck.col) {
            Empty => ()
            _ =>
              if self.spill_owner.get(ck) != Some(anchor) {
                obstructed = true
              }
          }
        }
      }
    }
  }
  self.last_array_visited_coords_val = visited
  let old_region = self.spill_regions.get(anchor)
  if obstructed {
    return NonArray(@store.CellValue::Error("#SPILL!"))
  }
  entry.spill_footprint = footprint
  let next_region = SpillRegion::{
    anchor: make_coord(anchor.row, anchor.col),
    rows,
    cols,
    values,
  }
  let shape_changed = match old_region {
    None => true
    Some(old) => old.rows != rows || old.cols != cols
  }
  let vals_changed = match old_region {
    None => true
    Some(old) => old.values != values
  }
  self.clear_spill_owned_by(anchor, rev, Some(next_region))
  self.put_spill_region(anchor, next_region)
  for dr in 0..<rows {
    for dc in 0..<cols {
      if dr == 0 && dc == 0 {
        continue
      }
      let ck = CellKey::{
        sheet_id: anchor.sheet_id,
        row: anchor.row + dr,
        col: anchor.col + dc,
      }
      let v = values[dr * cols + dc]
      let prev_v = self.raw_grid_value(ck.sheet_id, ck.row, ck.col)
      self.spill_owner[ck] = anchor
      if !(v is Empty) {
        self.unrecord_cleared_spill(ck)
      }
      ignore(
        self.write_grid_cell(
          ck.sheet_id,
          ck.row,
          ck.col,
          v,
          record_touched=false,
        ),
      )
      if !same_cell_value(prev_v, v) {
        self.notify_cell_facet(ck, DepFacet::Value, rev)
      }
    }
  }
  if shape_changed {
    self.notify_cell_facet(anchor, DepFacet::SpillShape, rev)
  }
  if vals_changed {
    self.notify_cell_facet(anchor, DepFacet::SpillValues, rev)
  }
  if shape_changed || vals_changed {
    stats_eval[2] += 1
  }
  let top_left = if values.is_empty() {
    @store.CellValue::Empty
  } else {
    values[0]
  }
  Committed(top_left)
}

///|
fn CalcWorkbook::deps_still_fresh(
  self : CalcWorkbook,
  deps : Array[FacetDep],
) -> Bool {
  for d in deps {
    match d.target {
      Range(..) => continue
      _ => if self.get_facet_rev(d.target, d.facet) != d.rev { return false }
    }
  }
  true
}

///|
fn CalcWorkbook::ensure_fresh(
  self : CalcWorkbook,
  key : CellKey,
  visiting : Map[CellKey, Bool],
  stats_eval : Array[Int32],
  cancel? : @base.CancellationToken,
  abort_on_array_error~ : Bool = false,
) -> Unit {
  let entry = match self.formulas.get(key) {
    Some(e) => e
    None => return
  }
  if !entry.dirty {
    return
  }
  if visiting.contains(key) {
    let old_val = entry.cached_value
    let cycle_val = @store.CellValue::Error("#REF!")
    entry.cached_value = cycle_val
    self.clear_formula_dirty(key, entry)
    entry.force_eval = false
    self.last_touched_formula_count += 1
    if !same_cell_value(old_val, cycle_val) {
      let r = self.next_rev()
      entry.changed_at = r
      self.bump_cell_facet(key, DepFacet::Value, r)
    }
    return
  }
  visiting[key] = true
  // First verify upstream formula dependencies so early cutoff sees fresh revs.
  let upstream : Array[CellKey] = []
  for d in entry.read_deps {
    match d.target {
      Cell(sheet_id~, row~, col~) =>
        if d.facet != DepFacet::FormulaSource {
          let uk = CellKey::{ sheet_id, row, col, }
          if uk != key && self.formulas.contains(uk) {
            upstream.push(uk)
          }
        }
      Range(sheet_id~, r1~, c1~, r2~, c2~) =>
        if !self.dirty_formula_set.is_empty() {
          let target_name = self.sheet_name_of(sheet_id)
          self.dirty_formula_set.each((pair, _) => {
            if @store.eq_sheet_name(pair.0, target_name) &&
              pair.1.row >= r1 &&
              pair.1.row <= r2 &&
              pair.1.col >= c1 &&
              pair.1.col <= c2 {
              let fk = CellKey::{ sheet_id, row: pair.1.row, col: pair.1.col, }
              if fk != key {
                upstream.push(fk)
              }
            }
          })
        }
      _ => ()
    }
  }
  for uk in upstream {
    self.ensure_fresh(uk, visiting, stats_eval, cancel?, abort_on_array_error~)
    if abort_on_array_error && self.last_array_error_val is Some(_) {
      visiting.remove(key)
      return
    }
  }
  self.last_touched_formula_count += 1
  if !entry.force_eval && self.deps_still_fresh(entry.read_deps) {
    self.clear_formula_dirty(key, entry)
    entry.verified_at = self.rev
    stats_eval[1] += 1
    visiting.remove(key)
    return
  }
  if entry.preserve_external && !(entry.capability is Computable) {
    let rev = self.next_rev()
    match entry.capability {
      UnsupportedFunction(_) => {
        let old_val = entry.cached_value
        entry.needs_external_recalc = true
        self.needs_external_recalc_set[self.queue_item_of(key)] = true
        entry.cached_value = @store.CellValue::Empty
        self.clear_formula_dirty(key, entry)
        entry.force_eval = false
        entry.verified_at = rev
        ignore(
          self.write_grid_cell(
            key.sheet_id,
            key.row,
            key.col,
            @store.CellValue::Empty,
            record_touched=false,
          ),
        )
        if !same_cell_value(old_val, @store.CellValue::Empty) {
          entry.changed_at = rev
          self.notify_cell_facet(key, DepFacet::Value, rev)
        }
      }
      UnresolvedDeps(_) => {
        self.clear_formula_dirty(key, entry)
        entry.force_eval = false
        entry.verified_at = rev
      }
      Computable => ()
    }
    visiting.remove(key)
    return
  }
  let (ast, dr, dc) = self.formula_ast_of(entry)
  let ctx = EvalCtx::{
    wb: self,
    sheet_id: key.sheet_id,
    dr,
    dc,
    deps: [],
    visiting,
    stats_eval,
    current_anchor: Some(key),
    cancel,
    visiting_names: [],
    array_error: None,
  }
  let result = ctx.eval_expr(ast)
  let rev = self.next_rev()
  match ctx.array_error {
    Some(err) => {
      self.last_array_visited_coords_val = 0L
      self.last_array_error_val = Some(err)
      if !abort_on_array_error {
        self.commit_non_array_result(
          key,
          entry,
          @store.CellValue::Error("#NUM!"),
          ctx.deps,
          rev,
          stats_eval,
        )
      }
      visiting.remove(key)
      return
    }
    None => ()
  }
  match result {
    Scalar(v) =>
      self.commit_non_array_result(key, entry, v, ctx.deps, rev, stats_eval)
    Array(rows~, cols~, values~) =>
      match
        (self.apply_spill_result(
          key,
          entry,
          rows,
          cols,
          values,
          ctx.deps,
          rev,
          stats_eval,
          cancel?,
        ) catch {
          err => {
            self.last_array_visited_coords_val = 0L
            self.last_array_error_val = Some(err)
            if !abort_on_array_error {
              self.commit_non_array_result(
                key,
                entry,
                @store.CellValue::Error("#NUM!"),
                ctx.deps,
                rev,
                stats_eval,
              )
            }
            visiting.remove(key)
            return
          }
        }) {
        Committed(new_val) =>
          self.finalize_formula_commit(
            key,
            entry,
            new_val,
            ctx.deps,
            rev,
            stats_eval,
          )
        NonArray(non_array_val) =>
          self.commit_non_array_result(
            key,
            entry,
            non_array_val,
            ctx.deps,
            rev,
            stats_eval,
          )
      }
  }
  visiting.remove(key)
}

///|
/// Incrementally recalculate dirty formulas strictly by draining
/// `dirty_formula_queue` using 8-facet Salsa early cutoff, then refresh dirty
/// chart series bindings.
pub fn CalcWorkbook::recalculate(self : CalcWorkbook) -> CalcStats {
  self.recalculate_impl(abort_on_array_error=false)
}

///|
/// Atomically recalculate dirty formulas while enforcing `DynamicArrayBudget` and
/// optional `CancellationToken`. Rolls back workbook state on error and records
/// `last_array_visited_coords() == 0L` and `last_array_error() == Some(err)`.
pub fn CalcWorkbook::recalculate_checked(
  self : CalcWorkbook,
  cancel? : @base.CancellationToken,
) -> CalcStats raise @base.CoreError {
  match cancel {
    Some(tok) => self.run_array_guard(() => tok.check())
    None => ()
  }
  let snap = self.snapshot()
  let stats = self.recalculate_impl(cancel?, abort_on_array_error=true)
  match self.last_array_error_val {
    Some(err) => {
      self.restore(snap)
      self.last_array_visited_coords_val = 0L
      self.last_array_error_val = Some(err)
      raise err
    }
    None => stats
  }
}

///|
fn CalcWorkbook::recalculate_impl(
  self : CalcWorkbook,
  cancel? : @base.CancellationToken,
  abort_on_array_error~ : Bool,
) -> CalcStats {
  let alloc_before = self.aggregates_reg.allocation_count()
  let stats_eval : Array[Int32] = [0, 0, 0]
  self.last_evaluated_coords = []
  self.last_touched_formula_count = 0
  self.last_array_error_val = None
  let max_steps = self.dirty_formula_queue.length() * 64 + 4096
  let mut head = 0
  let mut steps = 0
  let mut touched_state = false
  let visiting : Map[CellKey, Bool] = Map([])
  while head < self.dirty_formula_queue.length() && steps < max_steps {
    if abort_on_array_error {
      match cancel {
        Some(tok) =>
          tok.check() catch {
            err => {
              self.last_array_visited_coords_val = 0L
              self.last_array_error_val = Some(err)
              break
            }
          }
        None => ()
      }
    }
    let item = self.dirty_formula_queue[head]
    head += 1
    if !self.dirty_formula_set.contains(item) {
      continue
    }
    let sid = match self.find_sheet_id(item.0) {
      Some(id) => id
      None => {
        self.dirty_formula_set.remove(item)
        touched_state = true
        continue
      }
    }
    let key = CellKey::{ sheet_id: sid, row: item.1.row, col: item.1.col, }
    match self.formulas.get(key) {
      Some(entry) =>
        if entry.dirty {
          self.ensure_fresh(
            key,
            visiting,
            stats_eval,
            cancel?,
            abort_on_array_error~,
          )
          touched_state = true
          if abort_on_array_error && self.last_array_error_val is Some(_) {
            break
          }
          steps += 1
        } else {
          self.dirty_formula_set.remove(item)
          touched_state = true
        }
      None => {
        self.dirty_formula_set.remove(item)
        touched_state = true
      }
    }
  }
  if head >= self.dirty_formula_queue.length() {
    self.dirty_formula_queue.clear()
  } else {
    let remaining : Array[(String, @store.CellCoord)] = []
    for i in head..<self.dirty_formula_queue.length() {
      let item = self.dirty_formula_queue[i]
      if self.dirty_formula_set.contains(item) {
        remaining.push(item)
      }
    }
    self.dirty_formula_queue = remaining
  }
  let mut dirty_charts = 0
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
      dirty_charts += 1
    }
  }
  if touched_state || dirty_charts > 0 {
    self.bump_read_epoch()
  }
  let stats = CalcStats::{
    evaluated_cells: stats_eval[0],
    early_cutoffs: stats_eval[1],
    touched_subscriptions: self.aggregates_reg.last_edit_touched_subscriptions(),
    aggregate_allocations: self.aggregates_reg.allocation_count() - alloc_before,
    spill_updates: stats_eval[2],
    dirty_charts,
  }
  self.last_stats_val = stats
  stats
}

///|
/// Independent cold oracle: evaluate all formulas from scratch on a clean clone
/// with empty aggregate and Salsa caches, without mutating `self`.
pub fn CalcWorkbook::recalculate_cold(
  self : CalcWorkbook,
) -> Map[(String, @store.CellCoord), @store.CellValue] {
  let cold = CalcWorkbook::new(max_accumulators=0)
  cold.env = CalcEnv::{
    mode: CalcMode::Manual,
    date_system: self.env.date_system,
    env_revision: self.env.env_revision,
  }
  let id_to_name : Map[Int32, String] = Map([])
  for s in self.sheets {
    let mut clean_grid = s.grid
    self.spill_owner.each((ck, _) => {
      if ck.sheet_id == s.id {
        clean_grid = clean_grid.clear_cell(ck.row, ck.col)
      }
    })
    let nid = cold.add_sheet(s.name, grid=clean_grid)
    id_to_name[nid] = s.name
  }
  cold.hidden_rows = clone_hidden_map(self.hidden_rows)
  cold.hidden_cols = clone_hidden_map(self.hidden_cols)
  cold.tables = clone_tables_map(self.tables)
  cold.defined_names = clone_defined_names_map(self.defined_names)
  self.shared_groups.each((gid, g) => {
    cold.shared_groups[gid] = clone_shared_group(g)
  })
  self.shared_group_at.each((k, gid) => cold.shared_group_at[k] = gid)
  cold.next_group_id = self.next_group_id
  self.formulas.each((k, entry) => {
    let node_id = cold.next_node_id
    cold.next_node_id += 1
    let is_ext = entry.preserve_external && !(entry.capability is Computable)
    let fresh = FormulaEntry::{
      node_id,
      kind: entry.kind,
      cached_value: if is_ext && !entry.needs_external_recalc {
        entry.cached_value
      } else {
        @store.CellValue::Empty
      },
      read_deps: [],
      changed_at: 0UL,
      verified_at: 0UL,
      dirty: false,
      force_eval: !is_ext,
      eval_count: 0,
      spill_footprint: [],
      capability: entry.capability,
      preserve_external: entry.preserve_external,
      needs_external_recalc: entry.needs_external_recalc,
    }
    cold.formulas[k] = fresh
    cold.node_to_key[node_id] = k
    cold.track_sheet_formula(k)
    if !is_ext {
      cold.mark_formula_dirty(k, fresh)
    }
  })
  ignore(cold.recalculate())
  let out : Map[(String, @store.CellCoord), @store.CellValue] = Map([])
  cold.formulas.each((k, entry) => {
    match id_to_name.get(k.sheet_id) {
      Some(name) => out[(name, make_coord(k.row, k.col))] = entry.cached_value
      None => ()
    }
  })
  cold.spill_regions.each((anchor, reg) => {
    match id_to_name.get(anchor.sheet_id) {
      None => ()
      Some(name) =>
        for dr in 0..<reg.rows {
          for dc in 0..<reg.cols {
            let ck = make_coord(anchor.row + dr, anchor.col + dc)
            out[(name, ck)] = reg.values[dr * reg.cols + dc]
          }
        }
    }
  })
  out
}
