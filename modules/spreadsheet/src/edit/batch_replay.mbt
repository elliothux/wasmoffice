///|
/// Production candidate rebase, atomic batch execution, tamper-evident log
/// export, and deterministic replay verification for `WorkbookSession`.

///|
/// Typed cell edit executed inside `WorkbookSession::apply_atomic_batch` or
/// `WorkbookSession::apply_candidate_cell_edit`.
#derive(Debug, Eq)
pub(all) enum XlsxBatchOp {
  SetNumber(Double)
  SetString(String)
  SetBool(Bool)
  ClearCell
  SetFormula(expr~ : String, cached_value~ : @store.CellValue)
}

///|
fn batch_op_to_cell_edit(
  sheet_name : String,
  coord : @store.CellCoord,
  op : XlsxBatchOp,
) -> CellEditOp {
  match op {
    SetNumber(value) => SetNumber(sheet_name~, coord~, value~)
    SetString(value) => SetString(sheet_name~, coord~, value~)
    SetBool(value) => SetBool(sheet_name~, coord~, value~)
    ClearCell => ClearCell(sheet_name~, coord~)
    SetFormula(expr~, cached_value~) =>
      SetFormula(sheet_name~, coord~, expr~, cached_value~)
  }
}

///|
fn checked_add_i32_budget(
  total : Int32,
  delta : Int32,
  max_bytes : Int32,
) -> Int32 raise @base.CoreError {
  if total > 0x7fffffff - delta {
    raise @base.BudgetExceeded(kind="bytes", actual=0x7fffffff, limit=max_bytes)
  }
  total + delta
}

///|
fn batch_bytes_delta(
  sheet_name : String,
  ops : ReadOnlyArray[(@store.CellCoord, XlsxBatchOp)],
  max_bytes : Int32,
) -> Int32 raise @base.CoreError {
  let mut total = 0
  for item in ops {
    let delta = op_bytes_delta(
      batch_op_to_cell_edit(sheet_name, item.0, item.1),
      max_bytes,
    )
    total = checked_add_i32_budget(total, delta, max_bytes)
  }
  total
}

///|
fn apply_batch_detailed(
  state : @store.WorkbookState,
  sheet_name : String,
  ops : ReadOnlyArray[(@store.CellCoord, XlsxBatchOp)],
  permissions : @base.PermissionSet,
  allow_derived_edit : Bool,
  metrics : @store.GuardLookupMetrics,
) -> (EditCommitDetail, String, Int32) raise @base.CoreError {
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook batch edit requires EditContent permission",
  )
  guard state.find_sheet(sheet_name) is Some((sheet_idx, target_sheet)) else {
    raise @base.InvalidTarget(reason="worksheet not found: \{sheet_name}")
  }
  guard target_sheet.is_loaded() else {
    raise @base.InvalidTarget(
      reason="worksheet not loaded before edit: \{target_sheet.name}",
    )
  }
  let mut cur_state = state
  let mut nodes_delta = 0
  let mut bytes_delta = 0
  let digest = StringBuilder()
  digest.write_string("batch|s=\{sheet_idx}|n=\{ops.length()}")
  for item in ops {
    let (coord, bop) = item
    let single_op = batch_op_to_cell_edit(target_sheet.name, coord, bop)
    let detail = apply_cell_edit_detailed(
      cur_state, single_op, permissions, allow_derived_edit, metrics,
    )
    cur_state = detail.next_state
    nodes_delta += detail.nodes_delta
    bytes_delta = checked_add_i32_budget(
      bytes_delta,
      detail.bytes_delta,
      DEFAULT_MAX_BYTES,
    )
    let step_digest = encode_edit_delta_digest(
      detail.sheet_index,
      detail.coord,
      single_op,
      detail.prev_style,
    )
    digest.write_string("|\{step_digest.length()}:\{step_digest}")
  }
  let detail = EditCommitDetail::{
    next_state: cur_state,
    sheet_index: sheet_idx,
    coord: @store.CellCoord::new(row=1, col=1),
    prev_style: None,
    prev_record: None,
    deleted_cells: ReadOnlyArray::from_array([]),
    nodes_delta,
    bytes_delta,
  }
  (detail, digest.to_string(), nodes_delta)
}

///|
priv struct WbDigestHasher {
  mut h : UInt64
}

///|
fn WbDigestHasher::new() -> WbDigestHasher {
  { h: 0xcbf29ce484222325UL, }
}

///|
fn WbDigestHasher::write_u64(self : WbDigestHasher, v : UInt64) -> Unit {
  let mut x = v
  for _ in 0..<8 {
    self.h = (self.h ^ (x & 0xffUL)) * 0x100000001b3UL
    x = x >> 8
  }
}

///|
fn WbDigestHasher::write_int(self : WbDigestHasher, v : Int32) -> Unit {
  self.write_u64(v.to_uint64())
}

///|
fn WbDigestHasher::write_bool(self : WbDigestHasher, v : Bool) -> Unit {
  self.write_u64(if v { 1UL } else { 0UL })
}

///|
fn WbDigestHasher::write_string(self : WbDigestHasher, s : String) -> Unit {
  self.write_int(s.length())
  for i in 0..<s.length() {
    self.write_u64(s.code_unit_at(i).to_uint64())
  }
}

///|
fn WbDigestHasher::write_opt_string(self : WbDigestHasher, s : String?) -> Unit {
  match s {
    None => self.write_bool(false)
    Some(v) => {
      self.write_bool(true)
      self.write_string(v)
    }
  }
}

///|
fn WbDigestHasher::write_opt_int(self : WbDigestHasher, v : Int32?) -> Unit {
  match v {
    None => self.write_bool(false)
    Some(n) => {
      self.write_bool(true)
      self.write_int(n)
    }
  }
}

///|
fn WbDigestHasher::write_value(
  self : WbDigestHasher,
  v : @store.CellValue,
) -> Unit {
  match v {
    Empty => self.write_int(0)
    Number(n) => {
      self.write_int(1)
      self.write_u64(n.reinterpret_as_uint64())
    }
    Text(s) => {
      self.write_int(2)
      self.write_string(s)
    }
    Bool(b) => {
      self.write_int(3)
      self.write_bool(b)
    }
    Error(e) => {
      self.write_int(4)
      self.write_string(e)
    }
  }
}

///|
fn WbDigestHasher::write_record(
  self : WbDigestHasher,
  rec : @store.CellRecord,
) -> Unit {
  self.write_int(rec.coord.row)
  self.write_int(rec.coord.col)
  self.write_value(rec.value)
  self.write_opt_string(rec.raw_number_text)
  self.write_opt_int(rec.style_index)
  self.write_opt_int(rec.shared_string_index)
  self.write_bool(rec.locked)
  self.write_bool(rec.dirty)
  match rec.formula {
    None => self.write_bool(false)
    Some(fc) => {
      self.write_bool(true)
      self.write_string(fc.expr)
      self.write_string(fc.raw_f_xml)
      self.write_value(fc.cached_value)
      self.write_bool(fc.conservative_volatile_or_unresolved)
      self.write_opt_string(fc.formula_type)
      self.write_opt_string(fc.array_ref)
    }
  }
}

///|
fn WbDigestHasher::write_batch_op(
  self : WbDigestHasher,
  op : XlsxBatchOp,
) -> Unit {
  match op {
    SetNumber(n) => {
      self.write_int(1)
      self.write_u64(n.reinterpret_as_uint64())
    }
    SetString(s) => {
      self.write_int(2)
      self.write_string(s)
    }
    SetBool(b) => {
      self.write_int(3)
      self.write_bool(b)
    }
    ClearCell => self.write_int(4)
    SetFormula(expr~, cached_value~) => {
      self.write_int(5)
      self.write_string(expr)
      self.write_value(cached_value)
    }
  }
}

///|
fn compute_workbook_change_digest(change : WorkbookChange) -> UInt64 {
  let h = WbDigestHasher::new()
  h.write_string("wb-change-v1")
  h.write_int(change.sheet_index)
  match change.op {
    SetNumber(sheet_name~, coord~, value~) => {
      h.write_int(1)
      h.write_string(sheet_name)
      h.write_int(coord.row)
      h.write_int(coord.col)
      h.write_u64(value.reinterpret_as_uint64())
    }
    SetString(sheet_name~, coord~, value~) => {
      h.write_int(2)
      h.write_string(sheet_name)
      h.write_int(coord.row)
      h.write_int(coord.col)
      h.write_string(value)
    }
    SetBool(sheet_name~, coord~, value~) => {
      h.write_int(3)
      h.write_string(sheet_name)
      h.write_int(coord.row)
      h.write_int(coord.col)
      h.write_bool(value)
    }
    ClearCell(sheet_name~, coord~) => {
      h.write_int(4)
      h.write_string(sheet_name)
      h.write_int(coord.row)
      h.write_int(coord.col)
    }
    SetFormula(sheet_name~, coord~, expr~, cached_value~) => {
      h.write_int(5)
      h.write_string(sheet_name)
      h.write_int(coord.row)
      h.write_int(coord.col)
      h.write_string(expr)
      h.write_value(cached_value)
    }
    InsertRows(sheet_name~, at~, count~) => {
      h.write_int(6)
      h.write_string(sheet_name)
      h.write_int(at)
      h.write_int(count)
    }
    DeleteRows(sheet_name~, at~, count~) => {
      h.write_int(7)
      h.write_string(sheet_name)
      h.write_int(at)
      h.write_int(count)
    }
    MoveRows(sheet_name~, from~, count~, to~) => {
      h.write_int(8)
      h.write_string(sheet_name)
      h.write_int(from)
      h.write_int(count)
      h.write_int(to)
    }
    InsertCols(sheet_name~, at~, count~) => {
      h.write_int(9)
      h.write_string(sheet_name)
      h.write_int(at)
      h.write_int(count)
    }
    DeleteCols(sheet_name~, at~, count~) => {
      h.write_int(10)
      h.write_string(sheet_name)
      h.write_int(at)
      h.write_int(count)
    }
    MoveCols(sheet_name~, from~, count~, to~) => {
      h.write_int(11)
      h.write_string(sheet_name)
      h.write_int(from)
      h.write_int(count)
      h.write_int(to)
    }
    AddSheet(name~, sheet_id~, node_id~, part_path~) => {
      h.write_int(13)
      h.write_string(name)
      h.write_int(sheet_id)
      h.write_u64(node_id.value())
      h.write_string(part_path)
    }
    RenameSheet(old_name~, new_name~) => {
      h.write_int(14)
      h.write_string(old_name)
      h.write_string(new_name)
    }
    CopySheet(src_name~, new_name~, sheet_id~, node_id~, part_path~) => {
      h.write_int(15)
      h.write_string(src_name)
      h.write_string(new_name)
      h.write_int(sheet_id)
      h.write_u64(node_id.value())
      h.write_string(part_path)
    }
    DeleteSheet(name~) => {
      h.write_int(16)
      h.write_string(name)
    }
    MoveSheet(from_index~, to_index~) => {
      h.write_int(17)
      h.write_int(from_index)
      h.write_int(to_index)
    }
    CopyRange(src_sheet~, src_range~, dst_sheet~, dst_top_left~) => {
      h.write_int(18)
      h.write_string(src_sheet)
      h.write_int(src_range.start.row)
      h.write_int(src_range.start.col)
      h.write_int(src_range.end.row)
      h.write_int(src_range.end.col)
      h.write_string(dst_sheet)
      h.write_int(dst_top_left.row)
      h.write_int(dst_top_left.col)
    }
    Batch(sheet_name~, ops~) => {
      h.write_int(12)
      h.write_string(sheet_name)
      h.write_int(ops.length())
      for item in ops {
        h.write_int(item.0.row)
        h.write_int(item.0.col)
        h.write_batch_op(item.1)
      }
    }
  }
  match change.prev_record {
    None => h.write_bool(false)
    Some(rec) => {
      h.write_bool(true)
      h.write_record(rec)
    }
  }
  h.write_int(change.deleted_cells.length())
  for rec in change.deleted_cells {
    h.write_record(rec)
  }
  h.h
}

///|
fn change_conflicts_cell(
  change : WorkbookChange,
  sheet_name : String,
  coord : @store.CellCoord,
) -> Bool {
  if is_structural_op(change.op) {
    return @store.eq_sheet_name(structural_op_sheet_name(change.op), sheet_name)
  }
  if is_sheet_or_range_op(change.op) {
    return true
  }
  match change.op {
    Batch(sheet_name=op_sheet, ops~) => {
      if !@store.eq_sheet_name(op_sheet, sheet_name) {
        return false
      }
      for item in ops {
        if item.0 == coord {
          return true
        }
      }
      false
    }
    SetNumber(sheet_name=op_sheet, coord=op_coord, ..)
    | SetString(sheet_name=op_sheet, coord=op_coord, ..)
    | SetBool(sheet_name=op_sheet, coord=op_coord, ..)
    | ClearCell(sheet_name=op_sheet, coord=op_coord)
    | SetFormula(sheet_name=op_sheet, coord=op_coord, ..) =>
      @store.eq_sheet_name(op_sheet, sheet_name) && op_coord == coord
    _ => false
  }
}

///|
/// Optimistically apply a single cell edit produced against `expected_base`.
///
/// Rebases onto the current head only when `expected_base` lies on the active
/// linear undo history and no intervening commit touched `(sheet_name, coord)`
/// or performed a structural edit on `sheet_name`.
/// Returns `(new_state_identity, rebased)`.
pub fn WorkbookSession::apply_candidate_cell_edit(
  self : WorkbookSession,
  expected_base~ : @transaction.StateIdentity,
  sheet_name~ : String,
  coord~ : @store.CellCoord,
  op : XlsxBatchOp,
  expected_base_version? : @base.VersionId,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> (@transaction.StateIdentity, Bool) raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  let active_budget = match budget {
    Some(b) => b
    None => default_edit_budget()
  }
  let cell_op = batch_op_to_cell_edit(sheet_name, coord, op)
  let metrics = @store.GuardLookupMetrics::new()
  errdefer {
    self.last_guard_checked_formulas = metrics.checked_formulas
    self.last_guard_index_candidates = metrics.index_candidates
  }
  let (outcome, rebased) = self.domain.commit_candidate(
    expected_base~,
    expected_base_version?,
    can_rebase=intervening => {
      for ch in intervening {
        if change_conflicts_cell(ch, sheet_name, coord) {
          return false
        }
      }
      true
    },
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget=active_budget,
    cancel=active_cancel,
    (prev_state, _next_content_rev, usage, _tok) => {
      usage.check_ops(1)
      let detail = apply_cell_edit_detailed(
        prev_state,
        cell_op,
        permissions,
        allow_derived_edit,
        metrics,
        budget_usage=Some(usage),
      )
      let digest = encode_edit_delta_digest(
        detail.sheet_index,
        detail.coord,
        cell_op,
        detail.prev_style,
      )
      let change = WorkbookChange::{
        op: cell_op,
        sheet_index: detail.sheet_index,
        prev_record: detail.prev_record,
        deleted_cells: detail.deleted_cells,
      }
      @transaction.DomainDraft::new(
        next_state=detail.next_state,
        change~,
        semantic_delta_digest=digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=detail.nodes_delta,
        bytes_delta=detail.bytes_delta,
        resources_delta=0,
      )
    },
  )
  self.last_guard_checked_formulas = metrics.checked_formulas
  self.last_guard_index_candidates = metrics.index_candidates
  self.undo_changes.push(outcome.change())
  self.redo_changes.clear()
  (outcome.target_state_identity(), rebased)
}

///|
/// Atomically validate and commit all cell edits in `ops` on `sheet_name`.
///
/// Any failing operation rolls back the entire batch with zero partial state
/// change and unchanged `StateIdentity`, `VersionId`, and undo/redo stacks.
pub fn WorkbookSession::apply_atomic_batch(
  self : WorkbookSession,
  sheet_name~ : String,
  ops : ReadOnlyArray[(@store.CellCoord, XlsxBatchOp)],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @transaction.StateIdentity raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  let active_budget = match budget {
    Some(b) => b
    None => default_edit_budget()
  }
  if ops.is_empty() {
    active_cancel.check()
    return self.domain.snapshot().state_identity()
  }
  let metrics = @store.GuardLookupMetrics::new()
  errdefer {
    self.last_guard_checked_formulas = metrics.checked_formulas
    self.last_guard_index_candidates = metrics.index_candidates
  }
  let outcome = self.domain.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget=active_budget,
    cancel=active_cancel,
    (prev_state, _next_content_rev, usage, _tok) => {
      usage.check_ops(ops.length())
      let bytes_delta = batch_bytes_delta(
        sheet_name,
        ops,
        active_budget.max_bytes(),
      )
      usage.check_bytes(bytes_delta)
      let (detail, digest, nodes_delta) = apply_batch_detailed(
        prev_state, sheet_name, ops, permissions, allow_derived_edit, metrics,
      )
      usage.check_nodes(nodes_delta)
      let change = WorkbookChange::{
        op: CellEditOp::Batch(sheet_name~, ops~),
        sheet_index: detail.sheet_index,
        prev_record: None,
        deleted_cells: ReadOnlyArray::from_array([]),
      }
      @transaction.DomainDraft::new(
        next_state=detail.next_state,
        change~,
        semantic_delta_digest=digest,
        mutates_content=true,
        ops_used=ops.length(),
        nodes_delta~,
        bytes_delta~,
        resources_delta=0,
      )
    },
  )
  self.last_guard_checked_formulas = metrics.checked_formulas
  self.last_guard_index_candidates = metrics.index_candidates
  self.undo_changes.push(outcome.change())
  self.redo_changes.clear()
  outcome.target_state_identity()
}

///|
/// Export the active linear transaction log from baseline to head.
pub fn WorkbookSession::export_tx_log(
  self : WorkbookSession,
) -> @transaction.DomainTxLog[WorkbookChange] raise @base.CoreError {
  self.domain.export_tx_log(op_digest=compute_workbook_change_digest)
}

///|
/// Deterministically replay `log` from `(baseline, baseline_id)` and verify
/// baseline, contiguous sequence numbers, entry digests, and chained identities.
pub fn WorkbookSession::replay_and_verify(
  baseline : @store.WorkbookState,
  baseline_id : @transaction.StateIdentity,
  log : @transaction.DomainTxLog[WorkbookChange],
  expected_head_id? : @transaction.StateIdentity,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  allow_derived_edit~ : Bool = false,
) -> (@store.WorkbookState, @transaction.StateIdentity) raise @base.CoreError {
  @transaction.DomainSession::verify_and_replay(
    baseline,
    baseline_id,
    log,
    (state, change, _next_content_rev) => {
      let metrics = @store.GuardLookupMetrics::new()
      match change.op {
        Batch(sheet_name~, ops~) => {
          let (detail, digest, _) = apply_batch_detailed(
            state, sheet_name, ops, permissions, allow_derived_edit, metrics,
          )
          (detail.next_state, digest, true)
        }
        op => {
          let detail = apply_cell_edit_detailed(
            state, op, permissions, allow_derived_edit, metrics,
          )
          let digest = encode_edit_delta_digest(
            detail.sheet_index,
            detail.coord,
            op,
            detail.prev_style,
          )
          (detail.next_state, digest, true)
        }
      }
    },
    op_digest=compute_workbook_change_digest,
    expected_head_id?,
  )
}
