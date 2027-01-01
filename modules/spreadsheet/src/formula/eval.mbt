///|
fn CalcWorkbook::detach_formula_at(
  self : CalcWorkbook,
  key : CellKey,
  rev : UInt64,
) -> Unit {
  if self.spill_regions.contains(key) {
    self.clear_spill_owned_by(key, rev, None)
    self.spill_regions.remove(key)
    self.notify_cell_facet(key, DepFacet::SpillShape, rev)
    self.notify_cell_facet(key, DepFacet::SpillValues, rev)
  }
  match self.formulas.get(key) {
    Some(entry) => {
      self.clear_formula_dirty(key, entry)
      self.untrack_sheet_formula(key)
      let item = self.queue_item_of(key)
      self.untrack_cross_sheet_refs(key, item.0, item.1)
      self.needs_external_recalc_set.remove(item)
      self.unresolved_formula_set.remove(item)
      self.dep_index.clear_node(entry.node_id)
      self.node_to_key.remove(entry.node_id)
      self.formulas.remove(key)
    }
    None => ()
  }
  match self.shared_group_at.get(key) {
    Some(gid) =>
      match self.shared_groups.get(gid) {
        Some(g) => g.exceptions[make_coord(key.row, key.col)] = true
        None => ()
      }
    None => ()
  }
}

///|
fn CalcWorkbook::ensure_sheet(self : CalcWorkbook, sheet : String) -> Int32 {
  match self.find_sheet_id(sheet) {
    Some(id) => id
    None => self.add_sheet(sheet)
  }
}

///|
/// Set a literal value at `(sheet, coord)`, removing any formula or spill ownership.
pub fn CalcWorkbook::set_value(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
  val : @store.CellValue,
) -> Unit {
  let sid = self.ensure_sheet(sheet)
  let key = CellKey::{ sheet_id: sid, row: coord.row, col: coord.col, }
  let rev = self.next_rev()
  let had_formula = self.formulas.contains(key)
  if had_formula {
    self.detach_formula_at(key, rev)
    self.notify_cell_facet(key, DepFacet::FormulaSource, rev)
  }
  if self.spill_owner.contains(key) {
    self.spill_owner.remove(key)
  }
  if !(val is Empty) {
    self.unrecord_cleared_spill(key)
  }
  let prev = self.raw_grid_value(sid, coord.row, coord.col)
  ignore(self.write_grid_cell(sid, coord.row, coord.col, val))
  if !same_cell_value(prev, val) {
    self.notify_cell_facet(key, DepFacet::Value, rev)
  }
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
}

///|
/// Clear the cell at `(sheet, coord)`.
pub fn CalcWorkbook::clear_cell(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
) -> Unit {
  self.set_value(sheet, coord, @store.CellValue::Empty)
}

///|
/// Set a direct formula at `(sheet, coord)` (marking shared-group exceptions in O(1)).
/// When `is_initial_from_file` is true or `initial_cached_value` is provided,
/// unsupported functions keep their initial cached value and static dependency edges
/// until a precedent changes, when `needs_external_recalc` is raised.
pub fn CalcWorkbook::set_formula(
  self : CalcWorkbook,
  sheet : String,
  coord : @store.CellCoord,
  formula_text : String,
  initial_cached_value? : @store.CellValue,
  is_initial_from_file~ : Bool = false,
) -> Result[Unit, String] {
  let trimmed = formula_text.trim().to_owned()
  let raw = if trimmed.has_prefix("=") { trimmed } else { "=" + trimmed }
  let (ast, parse_ok, capability) = match parse_formula(raw) {
    Ok(e) => {
      let cap = classify_formula(raw)
      (e, true, cap)
    }
    Err(msg) =>
      if is_initial_from_file || initial_cached_value is Some(_) {
        (Expr::Error("#VALUE!"), false, FormulaCapability::UnresolvedDeps(msg))
      } else {
        return Err(msg)
      }
  }
  let preserve_external = !(capability is Computable) &&
    (is_initial_from_file || initial_cached_value is Some(_))
  let sid = self.ensure_sheet(sheet)
  let canon_sheet = self.sheet_name_of(sid)
  let key = CellKey::{ sheet_id: sid, row: coord.row, col: coord.col, }
  let item = (canon_sheet, coord)
  let rev = self.next_rev()
  if self.spill_owner.contains(key) {
    self.spill_owner.remove(key)
  }
  self.unrecord_cleared_spill(key)
  match self.shared_group_at.get(key) {
    Some(gid) =>
      match self.shared_groups.get(gid) {
        Some(g) => g.exceptions[coord] = true
        None => ()
      }
    None => ()
  }
  self.needs_external_recalc_set.remove(item)
  self.unresolved_formula_set.remove(item)
  if self.is_omit_formula_fault(canon_sheet, coord) {
    let entry = match self.formulas.get(key) {
      Some(existing) => {
        self.clear_formula_dirty(key, existing)
        self.dep_index.clear_node(existing.node_id)
        self.node_to_key.remove(existing.node_id)
        existing.kind = FormulaKind::Direct(raw~, ast~)
        existing.cached_value = @store.CellValue::Empty
        existing.read_deps = []
        existing.force_eval = false
        existing.capability = capability
        existing.preserve_external = preserve_external
        existing.needs_external_recalc = false
        existing
      }
      None => {
        let node_id = self.next_node_id
        self.next_node_id += 1
        let created = FormulaEntry::{
          node_id,
          kind: FormulaKind::Direct(raw~, ast~),
          cached_value: @store.CellValue::Empty,
          read_deps: [],
          changed_at: rev,
          verified_at: 0UL,
          dirty: false,
          force_eval: false,
          eval_count: 0,
          spill_footprint: [],
          capability,
          preserve_external,
          needs_external_recalc: false,
        }
        self.formulas[key] = created
        created
      }
    }
    self.track_sheet_formula(key)
    self.untrack_cross_sheet_refs(key, canon_sheet, coord)
    if entry.capability is UnresolvedDeps(_) {
      self.unresolved_formula_set[item] = true
    }
    return Ok(())
  }
  let entry = match self.formulas.get(key) {
    Some(existing) => {
      existing.kind = FormulaKind::Direct(raw~, ast~)
      existing.capability = capability
      existing.preserve_external = preserve_external
      existing.needs_external_recalc = false
      self.node_to_key[existing.node_id] = key
      existing
    }
    None => {
      let node_id = self.next_node_id
      self.next_node_id += 1
      let created = FormulaEntry::{
        node_id,
        kind: FormulaKind::Direct(raw~, ast~),
        cached_value: @store.CellValue::Empty,
        read_deps: [],
        changed_at: rev,
        verified_at: 0UL,
        dirty: false,
        force_eval: false,
        eval_count: 0,
        spill_footprint: [],
        capability,
        preserve_external,
        needs_external_recalc: false,
      }
      self.formulas[key] = created
      self.node_to_key[node_id] = key
      created
    }
  }
  self.track_sheet_formula(key)
  if parse_ok {
    self.track_cross_sheet_refs(key, canon_sheet, coord, ast)
  } else {
    self.untrack_cross_sheet_refs(key, canon_sheet, coord)
  }
  if capability is UnresolvedDeps(_) {
    self.unresolved_formula_set[item] = true
  }
  if preserve_external {
    let init_val = match initial_cached_value {
      Some(v) => v
      None => @store.CellValue::Empty
    }
    entry.cached_value = init_val
    entry.needs_external_recalc = false
    entry.force_eval = false
    self.clear_formula_dirty(key, entry)
    if initial_cached_value is Some(v) {
      ignore(
        self.write_grid_cell(sid, coord.row, coord.col, v, record_touched=false),
      )
    }
    if parse_ok {
      let deps = self.extract_static_deps(sid, ast, 0, 0)
      entry.read_deps = deps
      self.dep_index.replace_node_deps(entry.node_id, deps)
    } else {
      entry.read_deps = []
      self.dep_index.clear_node(entry.node_id)
    }
    self.notify_cell_facet(key, DepFacet::FormulaSource, rev)
    self.mark_downstream_maybe_dirty(key)
    if self.env.mode == CalcMode::Automatic {
      ignore(self.recalculate())
    }
    return Ok(())
  }
  if initial_cached_value is Some(v) {
    entry.cached_value = v
  }
  self.notify_cell_facet(key, DepFacet::FormulaSource, rev)
  self.mark_downstream_maybe_dirty(key)
  self.mark_formula_dirty(key, entry)
  entry.force_eval = true
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
  Ok(())
}

///|
/// Bind a rectangular range to a single compiled `SharedFormulaTemplate`.
pub fn CalcWorkbook::set_shared_formula(
  self : CalcWorkbook,
  sheet : String,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  master_formula : String,
) -> Result[Unit, String] {
  let template = match SharedFormulaTemplate::compile(master_formula) {
    Ok(t) => t
    Err(msg) => return Err(msg)
  }
  let capability = classify_formula(template.raw_master)
  let lo_r = r1.min(r2)
  let hi_r = r1.max(r2)
  let lo_c = c1.min(c2)
  let hi_c = c1.max(c2)
  let sid = self.ensure_sheet(sheet)
  let canon_sheet = self.sheet_name_of(sid)
  let gid = self.next_group_id
  self.next_group_id += 1
  let master_coord = make_coord(lo_r, lo_c)
  self.shared_groups[gid] = SharedFormulaGroup::{
    master_coord,
    range: CellRange::{ start: master_coord, end: make_coord(hi_r, hi_c), },
    template,
    exceptions: Map([]),
  }
  let rev = self.next_rev()
  for r in lo_r..<=hi_r {
    for c in lo_c..<=hi_c {
      let coord = make_coord(r, c)
      let key = CellKey::{ sheet_id: sid, row: r, col: c, }
      let item = (canon_sheet, coord)
      let dr = r - lo_r
      let dc = c - lo_c
      self.unrecord_cleared_spill(key)
      self.needs_external_recalc_set.remove(item)
      self.unresolved_formula_set.remove(item)
      if self.is_omit_formula_fault(canon_sheet, coord) {
        match self.formulas.get(key) {
          Some(existing) => {
            self.clear_formula_dirty(key, existing)
            self.dep_index.clear_node(existing.node_id)
            self.node_to_key.remove(existing.node_id)
            existing.kind = FormulaKind::Shared(group_id=gid, dr~, dc~)
            existing.cached_value = @store.CellValue::Empty
            existing.read_deps = []
            existing.force_eval = false
            existing.capability = capability
            existing.preserve_external = false
            existing.needs_external_recalc = false
          }
          None => {
            let node_id = self.next_node_id
            self.next_node_id += 1
            self.formulas[key] = FormulaEntry::{
              node_id,
              kind: FormulaKind::Shared(group_id=gid, dr~, dc~),
              cached_value: @store.CellValue::Empty,
              read_deps: [],
              changed_at: rev,
              verified_at: 0UL,
              dirty: false,
              force_eval: false,
              eval_count: 0,
              spill_footprint: [],
              capability,
              preserve_external: false,
              needs_external_recalc: false,
            }
          }
        }
        self.shared_group_at[key] = gid
        self.track_sheet_formula(key)
        self.untrack_cross_sheet_refs(key, canon_sheet, coord)
        if capability is UnresolvedDeps(_) {
          self.unresolved_formula_set[item] = true
        }
        continue
      }
      let entry = match self.formulas.get(key) {
        Some(existing) => {
          existing.kind = FormulaKind::Shared(group_id=gid, dr~, dc~)
          existing.capability = capability
          existing.preserve_external = false
          existing.needs_external_recalc = false
          self.node_to_key[existing.node_id] = key
          existing
        }
        None => {
          let node_id = self.next_node_id
          self.next_node_id += 1
          let created = FormulaEntry::{
            node_id,
            kind: FormulaKind::Shared(group_id=gid, dr~, dc~),
            cached_value: @store.CellValue::Empty,
            read_deps: [],
            changed_at: rev,
            verified_at: 0UL,
            dirty: false,
            force_eval: false,
            eval_count: 0,
            spill_footprint: [],
            capability,
            preserve_external: false,
            needs_external_recalc: false,
          }
          self.formulas[key] = created
          self.node_to_key[node_id] = key
          created
        }
      }
      self.shared_group_at[key] = gid
      self.track_sheet_formula(key)
      self.track_cross_sheet_refs(key, canon_sheet, coord, template.ast)
      if capability is UnresolvedDeps(_) {
        self.unresolved_formula_set[item] = true
      }
      self.notify_cell_facet(key, DepFacet::FormulaSource, rev)
      self.mark_downstream_maybe_dirty(key)
      self.mark_formula_dirty(key, entry)
      entry.force_eval = true
    }
  }
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
  Ok(())
}

///|
/// Set calculation mode (`Manual -> Automatic` immediately recalculates dirty nodes).
pub fn CalcWorkbook::set_calc_mode(
  self : CalcWorkbook,
  mode : CalcMode,
) -> Unit {
  if self.env.mode == mode {
    return
  }
  self.env = CalcEnv::{
    mode,
    date_system: self.env.date_system,
    env_revision: self.env.env_revision,
  }
  if mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
}

///|
/// Change the workbook date system, invalidating `CalcEnv`-dependent formulas.
pub fn CalcWorkbook::set_date_system(
  self : CalcWorkbook,
  ds : DateSystem,
) -> Unit {
  if self.env.date_system == ds {
    return
  }
  let rev = self.next_rev()
  self.env = CalcEnv::{
    mode: self.env.mode,
    date_system: ds,
    env_revision: rev,
  }
  let env_listeners = self.dep_index.env_deps.copy()
  for nid in env_listeners {
    match self.node_to_key.get(nid) {
      Some(fk) =>
        match self.formulas.get(fk) {
          Some(fe) => fe.force_eval = true
          None => ()
        }
      None => ()
    }
  }
  self.propagate_dirty_from(env_listeners)
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
}

///|
/// Toggle row visibility, firing the `Visibility` facet only on actual change.
pub fn CalcWorkbook::set_row_hidden(
  self : CalcWorkbook,
  sheet : String,
  row : Int32,
  hidden : Bool,
) -> Unit {
  let sid = self.ensure_sheet(sheet)
  let map = match self.hidden_rows.get(sid) {
    Some(m) => m
    None => {
      let created : Map[Int32, Bool] = Map([])
      self.hidden_rows[sid] = created
      created
    }
  }
  let prev = map.get(row) == Some(true)
  if prev == hidden {
    return
  }
  if hidden {
    map[row] = true
  } else {
    map.remove(row)
  }
  let rev = self.next_rev()
  self.visibility_rev[sid] = rev
  match self.dep_index.sheet_vis_deps.get(sid) {
    Some(ids) => {
      let listeners = ids.copy()
      for nid in listeners {
        match self.node_to_key.get(nid) {
          Some(fk) =>
            match self.formulas.get(fk) {
              Some(fe) => fe.force_eval = true
              None => ()
            }
          None => ()
        }
      }
      self.propagate_dirty_from(listeners)
    }
    None => ()
  }
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
}

///|
fn remap_hidden_map(
  src : Map[Int32, Bool]?,
  t : AxisTransform,
  is_row : Bool,
) -> Map[Int32, Bool] {
  let out : Map[Int32, Bool] = Map([])
  match src {
    None => out
    Some(m) => {
      m.each((idx, hidden) => {
        if hidden {
          let (mapped, _) = transform_point_index(idx, t, is_row)
          match mapped {
            Some(next) => out[next] = true
            None => ()
          }
        }
      })
      out
    }
  }
}

///|
fn CalcWorkbook::apply_axis_transform(
  self : CalcWorkbook,
  sheet_id : Int32,
  sheet_name : String,
  t : AxisTransform,
) -> Unit {
  ignore(self.apply_axis_transform_delta(sheet_id, sheet_name, t))
}

///|
fn shift_instantiated_ast(expr : Expr, dr : Int32, dc : Int32) -> (Expr, Bool) {
  match expr {
    EmptyArg | Number(_) | Text(_) | Bool(_) | Error(_) => (expr, false)
    CellRef(sheet~, coord~) =>
      match coord.resolve(dr, dc) {
        Some((r, c)) =>
          (
            CellRef(sheet~, coord=RefCoord::{
              row: r,
              col: c,
              abs_row: coord.abs_row,
              abs_col: coord.abs_col,
            }),
            true,
          )
        None => (Error("#REF!"), true)
      }
    SpillRef(sheet~, anchor~) =>
      match anchor.resolve(dr, dc) {
        Some((r, c)) =>
          (
            SpillRef(sheet~, anchor=RefCoord::{
              row: r,
              col: c,
              abs_row: anchor.abs_row,
              abs_col: anchor.abs_col,
            }),
            true,
          )
        None => (Error("#REF!"), true)
      }
    RangeRef(sheet~, start~, end~) =>
      match (start.resolve(dr, dc), end.resolve(dr, dc)) {
        (Some(s), Some(e)) =>
          (
            RangeRef(
              sheet~,
              start=RefCoord::{
                row: s.0,
                col: s.1,
                abs_row: start.abs_row,
                abs_col: start.abs_col,
              },
              end=RefCoord::{
                row: e.0,
                col: e.1,
                abs_row: end.abs_row,
                abs_col: end.abs_col,
              },
            ),
            true,
          )
        _ => (Error("#REF!"), true)
      }
    RefUnion(items) => {
      let out : Array[Expr] = []
      let mut changed = false
      for item in items {
        let (ni, ic) = shift_instantiated_ast(item, dr, dc)
        out.push(ni)
        if ic {
          changed = true
        }
      }
      (RefUnion(out), changed)
    }
    Unary(op~, expr~) => {
      let (n, c) = shift_instantiated_ast(expr, dr, dc)
      (Unary(op~, expr=n), c)
    }
    Binary(op~, left~, right~) => {
      let (l, lc) = shift_instantiated_ast(left, dr, dc)
      let (r, rc) = shift_instantiated_ast(right, dr, dc)
      (Binary(op~, left=l, right=r), lc || rc)
    }
    Call(name~, args~) => {
      let out : Array[Expr] = []
      let mut changed = false
      for a in args {
        let (na, ac) = shift_instantiated_ast(a, dr, dc)
        out.push(na)
        if ac {
          changed = true
        }
      }
      (Call(name~, args=ReadOnlyArray::from_array(out)), changed)
    }
  }
}

///|
/// Insert `count` rows at 1-based row `at`, shifting references and rebuilding indices.
pub fn CalcWorkbook::insert_rows(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform(sid, sheet, AxisTransform::InsertRows(at~, count~))
}

///|
/// Delete `count` rows starting at 1-based row `at`, turning deleted refs into `#REF!`.
pub fn CalcWorkbook::delete_rows(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform(sid, sheet, AxisTransform::DeleteRows(at~, count~))
}

///|
/// Move `count` rows starting at `from` so the block begins at `to`.
pub fn CalcWorkbook::move_rows(
  self : CalcWorkbook,
  sheet : String,
  from : Int32,
  count : Int32,
  to : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform(
    sid,
    sheet,
    AxisTransform::MoveRows(from~, count~, to~),
  )
}

///|
/// Insert `count` columns at 1-based column `at`.
pub fn CalcWorkbook::insert_cols(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform(sid, sheet, AxisTransform::InsertCols(at~, count~))
}

///|
/// Delete `count` columns starting at 1-based column `at`.
pub fn CalcWorkbook::delete_cols(
  self : CalcWorkbook,
  sheet : String,
  at : Int32,
  count : Int32,
) -> Unit {
  if count <= 0 {
    return
  }
  let sid = self.ensure_sheet(sheet)
  self.apply_axis_transform(sid, sheet, AxisTransform::DeleteCols(at~, count~))
}
