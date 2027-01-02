///|
/// Public worksheet management (`add_sheet`, `rename_sheet`, `copy_sheet`,
/// `delete_sheet`, `reorder_sheet`, `move_sheet`), `copy_range`, atomic batch,
/// and physical storage compaction APIs for `XlsxSession`.

///|
fn XlsxSession::allocate_new_sheet_ids(
  self : XlsxSession,
) -> (Int32, @base.NodeId, String) raise @base.CoreError {
  let state = self.session.state()
  let sheet_id = self.container.next_sheet_id(state)
  let node_id = @base.NodeId::new(self.next_sheet_node_id)
  self.next_sheet_node_id += 1UL
  let part_path = self.container.allocate_sheet_part_path(state, sheet_id)
  (sheet_id, node_id, part_path)
}

///|
fn XlsxSession::ensure_all_sheets_loaded(
  self : XlsxSession,
) -> Unit raise @base.CoreError {
  let state = self.session.state()
  for i in 0..<state.sheet_count() {
    let sh = state.sheet_at(i)
    if !sh.is_loaded() {
      let (loaded_sheet, newly_loaded_sst) = self.container.load_sheet(sh)
      if newly_loaded_sst is Some(entries) {
        self.session.hydrate_loaded_shared_strings(entries)
      }
      self.session.hydrate_loaded_sheet(i, loaded_sheet)
    }
  }
}

///|
fn parse_a1_range_strict(
  raw : String,
) -> @store.MergeRange raise @base.CoreError {
  let trimmed = raw.trim().to_owned()
  if trimmed.is_empty() {
    raise @base.InvalidTarget(reason="range reference must not be empty")
  }
  match trimmed.find(":") {
    Some(colon) => {
      let a = @store.CellCoord::parse_a1(trimmed[:colon].trim().to_owned())
      let b = @store.CellCoord::parse_a1(trimmed[colon + 1:].trim().to_owned())
      @store.MergeRange::new(a, b)
    }
    None => {
      let a = @store.CellCoord::parse_a1(trimmed)
      @store.MergeRange::new(a, a)
    }
  }
}

///|
/// Add an empty worksheet named `name` transactionally.
pub fn XlsxSession::add_sheet(
  self : XlsxSession,
  name : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let eff_budget = self.effective_budget(budget)
  let (sheet_id, node_id, part_path) = self.allocate_new_sheet_ids()
  ignore(
    self.session.add_sheet(
      name~,
      sheet_id~,
      node_id~,
      part_path~,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  if self.calc_engine is Some(engine) {
    engine.sync_add_sheet(name, undo_depth=self.session.undo_depth())
  }
  self.sync_coordinator()
}

///|
/// Rename `old_name` to `new_name`, rewriting cross-sheet formulas, `<definedName>`s,
/// and chart `<c:f>` formulas transactionally.
pub fn XlsxSession::rename_sheet(
  self : XlsxSession,
  old_name : String,
  new_name : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let eff_budget = self.effective_budget(budget)
  self.ensure_all_sheets_loaded()
  let (_, src_sheet) = self.ensure_sheet_loaded(old_name)
  let canon_old = src_sheet.name
  ignore(
    self.session.rename_sheet(
      old_name=canon_old,
      new_name~,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  if self.calc_engine is Some(engine) {
    engine.sync_rename_sheet(
      canon_old,
      new_name,
      undo_depth=self.session.undo_depth(),
    )
  }
  self.sync_coordinator()
}

///|
/// Clone `source_name` (cells, formulas, merges, styles, and row/column metadata)
/// into a fresh independent worksheet named `new_name`.
pub fn XlsxSession::copy_sheet(
  self : XlsxSession,
  source_name : String,
  new_name : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let eff_budget = self.effective_budget(budget)
  let (_, src_sheet) = self.ensure_sheet_loaded(source_name)
  let canon_src = src_sheet.name
  let (sheet_id, node_id, part_path) = self.allocate_new_sheet_ids()
  ignore(
    self.session.copy_sheet(
      src_name=canon_src,
      new_name~,
      sheet_id~,
      node_id~,
      part_path~,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  self.container.register_copied_sheet_template(src_sheet, part_path)
  if self.calc_engine is Some(engine) {
    engine.sync_copy_sheet(
      canon_src,
      new_name,
      undo_depth=self.session.undo_depth(),
    )
  }
  self.sync_coordinator()
}

///|
/// Delete worksheet `name`, rejecting the last sheet and rewriting cross-sheet refs to `#REF!`.
pub fn XlsxSession::delete_sheet(
  self : XlsxSession,
  name : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let eff_budget = self.effective_budget(budget)
  self.ensure_all_sheets_loaded()
  let (_, target_sheet) = self.ensure_sheet_loaded(name)
  let canon_name = target_sheet.name
  ignore(
    self.session.delete_sheet(
      name=canon_name,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  if self.calc_engine is Some(engine) {
    engine.sync_delete_sheet(canon_name, undo_depth=self.session.undo_depth())
  }
  self.sync_coordinator()
}

///|
/// Move worksheet at `from_index` to `to_index`, preserving identities and formulas.
pub fn XlsxSession::move_sheet(
  self : XlsxSession,
  from_index : Int32,
  to_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let eff_budget = self.effective_budget(budget)
  ignore(
    self.session.move_sheet(
      from_index~,
      to_index~,
      permissions~,
      budget?=eff_budget,
      cancel?,
    ),
  )
  if self.calc_engine is Some(engine) {
    engine.sync_move_sheet(
      from_index,
      to_index,
      undo_depth=self.session.undo_depth(),
    )
  }
  self.sync_coordinator()
}

///|
/// Move worksheet `name` to zero-based index `new_index`.
pub fn XlsxSession::reorder_sheet(
  self : XlsxSession,
  name : String,
  new_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  let state = self.session.state()
  guard state.find_sheet(name) is Some((from_index, _)) else {
    raise @base.InvalidTarget(reason="worksheet not found: \{name}")
  }
  self.move_sheet(from_index, new_index, permissions~, budget?, cancel?)
}

///|
/// Copy values, relatively shifted formulas (preserving `$` anchors), styles, and
/// contained merge regions from `src_sheet!src_range` to `dst_sheet!dst_top_left`.
pub fn XlsxSession::copy_range(
  self : XlsxSession,
  src_sheet : String,
  src_range : String,
  dst_sheet : String,
  dst_top_left : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  if cancel is Some(tok) {
    tok.check()
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="copy_range requires EditContent permission",
  )
  let eff_budget = self.effective_budget(budget)
  let parsed_range = parse_a1_range_strict(src_range)
  let parsed_dst = @store.CellCoord::parse_a1(dst_top_left)
  let (_, src_sh) = self.ensure_sheet_loaded(src_sheet)
  self.prepare_for_edit(dst_sheet)
  let (_, dst_sh) = self.ensure_sheet_loaded(dst_sheet)
  let allow_derived = self.calc_engine is Some(_)
  if self.calc_engine is Some(engine) {
    engine.check_unresolved_formula_guard(
      self.session.state(),
      dst_sh.name,
      None,
    )
  }
  let next_state = self.session.copy_range(
    src_sheet=src_sh.name,
    src_range=parsed_range,
    dst_sheet=dst_sh.name,
    dst_top_left=parsed_dst,
    permissions~,
    budget?=eff_budget,
    cancel?,
    allow_derived_edit=allow_derived,
  )
  if self.calc_engine is Some(engine) {
    engine.sync_copy_range(
      src_sh.name,
      parsed_range,
      dst_sh.name,
      parsed_dst,
      next_state,
      undo_depth=self.session.undo_depth(),
    )
  }
  self.sync_coordinator()
}

///|
/// Apply a batch of cell edits atomically on `sheet_name`.
/// Any failure (including a locked cell on a protected sheet) rolls back the entire batch.
pub fn XlsxSession::apply_atomic_batch(
  self : XlsxSession,
  sheet_name : String,
  ops : ReadOnlyArray[(@store.CellCoord, @edit.XlsxBatchOp)],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> Unit raise @base.CoreError {
  self.ensure_open()
  if cancel is Some(tok) {
    tok.check()
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook batch edit requires EditContent permission",
  )
  let eff_budget = self.effective_budget(budget)
  self.prepare_for_edit(sheet_name)
  let (_, target_sheet) = self.ensure_sheet_loaded(sheet_name)
  let sname = target_sheet.name
  let allow_derived = self.calc_engine is Some(_)
  if self.calc_engine is Some(engine) {
    engine.check_unresolved_formula_guard(self.session.state(), sname, None)
    for item in ops {
      if item.1 is SetFormula(expr~, ..) {
        ignore(@spxlsx.XlsxCalcEngine::validate_formula_expr(expr))
      }
    }
  }
  ignore(
    self.session.apply_atomic_batch(
      sheet_name=sname,
      ops,
      permissions~,
      budget?=eff_budget,
      cancel?,
      allow_derived_edit=allow_derived,
    ),
  )
  if self.calc_engine is Some(engine) {
    let coords : Array[@store.CellCoord] = []
    for item in ops {
      coords.push(item.0)
    }
    engine.sync_batch_from_state(
      sname,
      ReadOnlyArray::from_array(coords),
      self.session.state(),
      undo_depth=self.session.undo_depth(),
    )
  }
  self.sync_coordinator()
}

///|
/// Compact tombstoned/sparse physical storage chunks across worksheets without
/// changing live cell values, `SUM`/Kulisch34 results, formulas, history, or identity.
pub fn XlsxSession::compact_storage(
  self : XlsxSession,
) -> @store.CompactionStats raise @base.CoreError {
  self.ensure_open()
  let st_stats = self.session.compact_storage()
  let calc_stats = match self.calc_engine {
    Some(engine) => engine.compact_storage()
    None => @store.CompactionStats::empty()
  }
  st_stats.add(calc_stats)
}
