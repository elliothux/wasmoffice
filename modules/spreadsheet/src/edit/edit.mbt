///|
/// Atomic workbook cell editing with protection, merge, shared-string isolation,
/// formula/derived-cache guards, and `@transaction.DomainSession` semantics.

///|
const DEFAULT_MAX_OPS : Int32 = 65536

///|
const DEFAULT_MAX_NODES : Int32 = 65536

///|
const DEFAULT_MAX_BYTES : Int32 = 67108864

///|
const DEFAULT_MAX_RESOURCES : Int32 = 1024

///|
const MAX_UTF16_STRING_CHARS : Int32 = 1073741823

///|
/// Typed cell or structural worksheet mutation command.
#derive(Debug, Eq)
pub(all) enum CellEditOp {
  SetNumber(sheet_name~ : String, coord~ : @store.CellCoord, value~ : Double)
  SetString(sheet_name~ : String, coord~ : @store.CellCoord, value~ : String)
  SetBool(sheet_name~ : String, coord~ : @store.CellCoord, value~ : Bool)
  ClearCell(sheet_name~ : String, coord~ : @store.CellCoord)
  SetFormula(
    sheet_name~ : String,
    coord~ : @store.CellCoord,
    expr~ : String,
    cached_value~ : @store.CellValue,
  )
  InsertRows(sheet_name~ : String, at~ : Int32, count~ : Int32)
  DeleteRows(sheet_name~ : String, at~ : Int32, count~ : Int32)
  MoveRows(sheet_name~ : String, from~ : Int32, count~ : Int32, to~ : Int32)
  InsertCols(sheet_name~ : String, at~ : Int32, count~ : Int32)
  DeleteCols(sheet_name~ : String, at~ : Int32, count~ : Int32)
  MoveCols(sheet_name~ : String, from~ : Int32, count~ : Int32, to~ : Int32)
  AddSheet(
    name~ : String,
    sheet_id~ : Int32,
    node_id~ : @base.NodeId,
    part_path~ : String,
  )
  RenameSheet(old_name~ : String, new_name~ : String)
  CopySheet(
    src_name~ : String,
    new_name~ : String,
    sheet_id~ : Int32,
    node_id~ : @base.NodeId,
    part_path~ : String,
  )
  DeleteSheet(name~ : String)
  MoveSheet(from_index~ : Int32, to_index~ : Int32)
  CopyRange(
    src_sheet~ : String,
    src_range~ : @store.MergeRange,
    dst_sheet~ : String,
    dst_top_left~ : @store.CellCoord,
  )
  Batch(
    sheet_name~ : String,
    ops~ : ReadOnlyArray[(@store.CellCoord, XlsxBatchOp)],
  )
}

///|
/// Semantic delta and exact undo payload recorded for each committed workbook transaction.
#derive(Debug, Eq)
pub struct WorkbookChange {
  op : CellEditOp
  sheet_index : Int32
  prev_record : @store.CellRecord?
  deleted_cells : ReadOnlyArray[@store.CellRecord]
}

///|
priv struct EditCommitDetail {
  next_state : @store.WorkbookState
  sheet_index : Int32
  coord : @store.CellCoord
  prev_style : Int32?
  prev_record : @store.CellRecord?
  deleted_cells : ReadOnlyArray[@store.CellRecord]
  nodes_delta : Int32
  bytes_delta : Int32
}

///|
fn default_edit_budget() -> @base.Budget raise @base.CoreError {
  @base.Budget::new(
    max_ops=DEFAULT_MAX_OPS,
    max_nodes=DEFAULT_MAX_NODES,
    max_bytes=DEFAULT_MAX_BYTES,
    max_resources=DEFAULT_MAX_RESOURCES,
  )
}

///|
fn op_sheet_and_coord(
  op : CellEditOp,
) -> (String, @store.CellCoord) raise @base.CoreError {
  match op {
    SetNumber(sheet_name~, coord~, ..) => (sheet_name, coord)
    SetString(sheet_name~, coord~, ..) => (sheet_name, coord)
    SetBool(sheet_name~, coord~, ..) => (sheet_name, coord)
    ClearCell(sheet_name~, coord~) => (sheet_name, coord)
    SetFormula(sheet_name~, coord~, ..) => (sheet_name, coord)
    Batch(sheet_name~, ..) => (sheet_name, @store.CellCoord::new(row=1, col=1))
    _ =>
      if is_sheet_or_range_op(op) {
        (sheet_or_range_op_name(op), @store.CellCoord::new(row=1, col=1))
      } else {
        (structural_op_sheet_name(op), @store.CellCoord::new(row=1, col=1))
      }
  }
}

///|
fn encode_opt_int(value : Int32?) -> String {
  match value {
    Some(v) => "S(\{v})"
    None => "N"
  }
}

///|
fn encode_edit_delta_digest(
  sheet_index : Int32,
  coord : @store.CellCoord,
  op : CellEditOp,
  prev_style : Int32?,
) -> String {
  if is_structural_op(op) {
    return encode_structural_digest(sheet_index, op)
  }
  if is_sheet_or_range_op(op) {
    return encode_sheet_or_range_digest(sheet_index, op)
  }
  let val_enc = match op {
    SetNumber(value~, ..) => "num:\{value.reinterpret_as_uint64()}"
    SetString(value~, ..) => "str:\{value.length()}:\{value}"
    SetBool(value~, ..) => if value { "bool:1" } else { "bool:0" }
    ClearCell(..) => "empty"
    SetFormula(expr~, ..) => "fml:\{expr.length()}:\{expr}"
    Batch(ops~, ..) => "batch:\{ops.length()}"
    _ => "noop"
  }
  "s=\{sheet_index}|r=\{coord.row}|c=\{coord.col}|v=\{val_enc}|st=\{encode_opt_int(prev_style)}"
}

///|
fn op_bytes_delta(
  op : CellEditOp,
  max_bytes : Int32,
) -> Int32 raise @base.CoreError {
  match op {
    SetString(value~, ..) =>
      if value.length() > MAX_UTF16_STRING_CHARS {
        raise @base.BudgetExceeded(
          kind="bytes",
          actual=2147483647,
          limit=max_bytes,
        )
      } else {
        value.length() * 2
      }
    SetFormula(expr~, ..) =>
      if expr.length() > MAX_UTF16_STRING_CHARS {
        raise @base.BudgetExceeded(
          kind="bytes",
          actual=2147483647,
          limit=max_bytes,
        )
      } else {
        expr.length() * 2
      }
    SetNumber(..) => 8
    SetBool(..) => 1
    ClearCell(..) => 0
    Batch(sheet_name~, ops~) => batch_bytes_delta(sheet_name, ops, max_bytes)
    _ => 0
  }
}

///|
fn encode_cell_value_digest(value : @store.CellValue) -> String {
  match value {
    Empty => "E"
    Number(n) => "N:\{n.reinterpret_as_uint64()}"
    Text(s) => "T:\{s.length()}:\{s}"
    Bool(b) => if b { "B:1" } else { "B:0" }
    Error(e) => "R:\{e.length()}:\{e}"
  }
}

///|
fn initial_workbook_digest(state : @store.WorkbookState) -> String {
  let out = StringBuilder()
  let base_sst_len = state.base_shared_string_count()
  out.write_string("wb-v1|sc=\{state.sheet_count()}")
  out.write_string("|sst=\{base_sst_len}")
  out.write_string("|hsst=\{state.has_shared_strings_part}")
  out.write_string("|prot=\{state.workbook_protected}")
  out.write_string("|sig=\{state.signed}")
  for i in 0..<base_sst_len {
    if state.shared_string_at(i) is Some(entry) {
      out.write_string("|si:\{i}:\{entry.text.length()}:\{entry.text}")
    }
  }
  state.each_sheet((_, sheet) => {
    out.write_string(
      "|sh:\{sheet.sheet_id}:\{sheet.name.length()}:\{sheet.name}:\{sheet.part_path}:L=\{sheet.is_loaded()}:P=\{sheet.is_protected()}",
    )
    if sheet.is_loaded() {
      let merges : Array[@store.MergeRange] = []
      for mr in sheet.merge_ranges() {
        merges.push(mr)
      }
      merges.sort_by((a, b) => {
        let c = a.start.row.compare(b.start.row)
        if c != 0 {
          c
        } else {
          let c2 = a.start.col.compare(b.start.col)
          if c2 != 0 {
            c2
          } else {
            let c3 = a.end.row.compare(b.end.row)
            if c3 != 0 {
              c3
            } else {
              a.end.col.compare(b.end.col)
            }
          }
        }
      })
      for mr in merges {
        out.write_string("|mg:\{mr.to_ref()}")
      }
      let cells : Array[(@store.CellCoord, @store.CellRecord)] = []
      sheet.each_cell((coord, rec) => cells.push((coord, rec)))
      cells.sort_by((a, b) => {
        let c = a.0.row.compare(b.0.row)
        if c != 0 {
          c
        } else {
          a.0.col.compare(b.0.col)
        }
      })
      for pair in cells {
        let (coord, rec) = pair
        out.write_string(
          "|c:\{coord.row}:\{coord.col}:\{encode_cell_value_digest(rec.value)}",
        )
        if rec.raw_number_text is Some(rt) {
          out.write_string(":rt=\{rt.length()}:\{rt}")
        }
        if rec.style_index is Some(si) {
          out.write_string(":st=\{si}")
        }
        if rec.shared_string_index is Some(sidx) {
          out.write_string(":ss=\{sidx}")
        }
        out.write_string(":lk=\{rec.locked}:dy=\{rec.dirty}")
        if rec.formula is Some(fc) {
          out.write_string(
            ":f=\{fc.expr.length()}:\{fc.expr}:\{fc.raw_f_xml.length()}:\{fc.raw_f_xml}:\{fc.conservative_volatile_or_unresolved}",
          )
        }
      }
    }
  })
  out.to_string()
}

///|
fn check_formula_guards(
  state : @store.WorkbookState,
  target_sheet : @store.SheetState,
  coord : @store.CellCoord,
  existing : @store.CellRecord?,
  metrics : @store.GuardLookupMetrics,
) -> Unit raise @base.CoreError {
  let target_a1 = coord.to_a1()
  if existing is Some(rec) && rec.formula is Some(_) {
    raise @base.UnsupportedConstruct(
      reason="formula_recalc_not_delivered: cannot edit formula cell \{target_sheet.name}!\{target_a1} while calculation mode is disabled; enable calculation mode to recalculate formulas",
    )
  }
  for i in 0..<state.sheet_count() {
    let sheet = state.sheet_at(i)
    if !sheet.is_loaded() {
      continue
    }
    if sheet
      .formula_index()
      .find_blocker(
        owner_sheet_name=sheet.name,
        target_sheet=target_sheet.name,
        target_coord=coord,
        metrics~,
      )
      is Some(fcoord) {
      let fa1 = fcoord.to_a1()
      raise @base.UnsupportedConstruct(
        reason="formula_recalc_not_delivered: cell \{target_sheet.name}!\{target_a1} is referenced by formula at \{sheet.name}!\{fa1}; enable calculation mode to recalculate dependents",
      )
    }
  }
  match
    state
    .derived_deps()
    .find_blocker(target_sheet=target_sheet.name, target_coord=coord, metrics~) {
    Some(@store.DerivedDepKind::Formula(sheet~, coord=fcoord)) => {
      let fa1 = fcoord.to_a1()
      raise @base.UnsupportedConstruct(
        reason="formula_recalc_not_delivered: cell \{target_sheet.name}!\{target_a1} is referenced by formula at \{sheet}!\{fa1}; enable calculation mode to recalculate dependents",
      )
    }
    Some(@store.DerivedDepKind::Chart(part~, formula~)) =>
      raise @base.UnsupportedConstruct(
        reason="derived_cache_recalc_not_delivered: cell \{target_sheet.name}!\{target_a1} is referenced by chart \{part} (\{formula})",
      )
    Some(@store.DerivedDepKind::ExternalOrOpaqueDerived(part~, detail~)) =>
      raise @base.UnsupportedConstruct(
        reason="derived_cache_recalc_not_delivered: cell \{target_sheet.name}!\{target_a1} is referenced by derived part \{part} (\{detail})",
      )
    None => ()
  }
}

///|
fn apply_cell_edit_detailed(
  state : @store.WorkbookState,
  op : CellEditOp,
  permissions : @base.PermissionSet,
  allow_derived_edit : Bool,
  metrics : @store.GuardLookupMetrics,
  budget_usage~ : @base.BudgetUsage? = None,
) -> EditCommitDetail raise @base.CoreError {
  if is_structural_op(op) {
    if budget_usage is Some(usage) {
      usage.check_ops(1)
    }
    return apply_structural_edit_detailed(
      state, op, permissions, allow_derived_edit, metrics,
    )
  }
  if is_sheet_or_range_op(op) {
    return apply_sheet_or_range_detailed(
      state, op, permissions, allow_derived_edit, metrics, budget_usage,
    )
  }
  if op is Batch(sheet_name~, ops~) {
    let (detail, _, _) = apply_batch_detailed(
      state, sheet_name, ops, permissions, allow_derived_edit, metrics,
    )
    return detail
  }
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook cell edit requires EditContent permission",
  )
  if budget_usage is Some(usage) {
    usage.check_ops(1)
  }
  match op {
    SetNumber(value~, ..) =>
      if !is_valid_cell_number(value) {
        raise @base.InvalidTarget(
          reason="cell number must be finite (NaN and Infinity are rejected)",
        )
      }
    SetString(value~, ..) =>
      if !is_valid_xml_1_0_text(value) {
        raise @base.InvalidTarget(
          reason="cell string contains invalid XML 1.0 characters or lone surrogate",
        )
      }
    SetFormula(expr~, ..) =>
      if !is_valid_xml_1_0_text(expr) {
        raise @base.InvalidTarget(
          reason="formula text contains invalid XML 1.0 characters or lone surrogate",
        )
      }
    SetBool(..) | ClearCell(..) => ()
    _ => ()
  }
  let (sheet_name, coord) = op_sheet_and_coord(op)
  guard state.find_sheet(sheet_name) is Some((sheet_idx, target_sheet)) else {
    raise @base.InvalidTarget(reason="worksheet not found: \{sheet_name}")
  }
  guard target_sheet.is_loaded() else {
    raise @base.InvalidTarget(
      reason="worksheet not loaded before edit: \{target_sheet.name}",
    )
  }
  guard !state.signed else {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="signed workbook cannot be edited without breaking digital signatures",
    )
  }
  let existing = target_sheet.cell(coord)
  let prev_locked = match existing {
    Some(rec) => rec.locked
    None => true
  }
  if target_sheet.is_protected() && prev_locked {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="protected sheet: cell \{target_sheet.name}!\{coord.to_a1()} is locked",
    )
  }
  if target_sheet.find_non_master_merge(coord) is Some(mr) {
    let target_a1 = coord.to_a1()
    let ref_str = mr.to_ref()
    let master_a1 = mr.start.to_a1()
    raise @base.UnsupportedConstruct(
      reason="merged_cell_non_master: cell \{target_sheet.name}!\{target_a1} is inside merged range \{ref_str} (master \{master_a1})",
    )
  }
  if !allow_derived_edit && !(op is SetFormula(..)) {
    check_formula_guards(state, target_sheet, coord, existing, metrics)
  }
  let prev_style = match existing {
    Some(rec) => rec.style_index
    None => None
  }
  let (new_value, new_formula) = match op {
    SetNumber(value~, ..) => (@store.CellValue::Number(value), None)
    SetBool(value~, ..) => (@store.CellValue::Bool(value), None)
    ClearCell(..) => (@store.CellValue::Empty, None)
    SetString(value~, ..) => (@store.CellValue::Text(value), None)
    SetFormula(expr~, cached_value~, ..) => {
      let fc = @store.FormulaCell::from_xml(expr~, raw_f_xml="", cached_value~)
      (cached_value, Some(fc))
    }
    _ => (@store.CellValue::Empty, None)
  }
  let nodes_delta = if existing is None { 1 } else { 0 }
  let max_bytes = match budget_usage {
    Some(usage) => usage.budget().max_bytes()
    None => DEFAULT_MAX_BYTES
  }
  let bytes_delta = op_bytes_delta(op, max_bytes)
  if budget_usage is Some(usage) {
    usage.check_ops(1)
    usage.check_nodes(nodes_delta)
    usage.check_bytes(bytes_delta)
  }
  let next_record = @store.CellRecord::new(
    coord~,
    value=new_value,
    raw_number_text=None,
    formula=new_formula,
    style_index=prev_style,
    shared_string_index=None,
    locked=prev_locked,
    dirty=true,
  )
  let next_sheet = target_sheet.with_cell(next_record, dirty=true)
  let next_state = state.with_sheet_at(sheet_idx, next_sheet)
  EditCommitDetail::{
    next_state,
    sheet_index: sheet_idx,
    coord,
    prev_style,
    prev_record: existing,
    deleted_cells: ReadOnlyArray::from_array([]),
    nodes_delta,
    bytes_delta,
  }
}

///|
/// Apply a single cell or structural edit purely to an immutable `WorkbookState`.
///
/// Enforces permissions, finite numbers, valid XML 1.0 text, digital signature /
/// sheet protection locks, merged non-master rejection, undelivered formula and
/// derived-cache recalculation guards (unless `allow_derived_edit` is `true`),
/// and shared-string immutability.
pub fn apply_cell_edit(
  state : @store.WorkbookState,
  op : CellEditOp,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  apply_cell_edit_detailed(
    state,
    op,
    permissions,
    allow_derived_edit,
    @store.GuardLookupMetrics::new(),
  ).next_state
}

///|
/// Stateful workbook edit session backed by a single authoritative `@transaction.DomainSession`.
struct WorkbookSession {
  domain : @transaction.DomainSession[@store.WorkbookState, WorkbookChange]
  undo_changes : Array[WorkbookChange]
  redo_changes : Array[WorkbookChange]
  mut last_guard_checked_formulas : Int32
  mut last_guard_index_candidates : Int32
}

///|
/// Construct a new `WorkbookSession` from an initial `WorkbookState`.
pub fn WorkbookSession::new(
  doc_id~ : @base.DocumentId,
  origin_digest~ : String,
  initial_state~ : @store.WorkbookState,
) -> WorkbookSession raise @base.CoreError {
  let isolated_state = initial_state.fork_source_cache()
  let domain = @transaction.DomainSession::new(
    doc_id~,
    origin_digest~,
    initial_state=isolated_state,
    initial_state_digest=initial_workbook_digest(isolated_state),
  )
  WorkbookSession::{
    domain,
    undo_changes: [],
    redo_changes: [],
    last_guard_checked_formulas: 0,
    last_guard_index_candidates: 0,
  }
}

///|
/// Return the number of formula checks executed by the most recent edit's guard query.
pub fn WorkbookSession::last_guard_checked_formulas(
  self : WorkbookSession,
) -> Int32 {
  self.last_guard_checked_formulas
}

///|
/// Return the number of reverse-index candidates inspected by the most recent edit's guard query.
pub fn WorkbookSession::last_guard_index_candidates(
  self : WorkbookSession,
) -> Int32 {
  self.last_guard_index_candidates
}

///|
/// Return the current immutable `WorkbookState`.
pub fn WorkbookSession::state(
  self : WorkbookSession,
) -> @store.WorkbookState raise @base.CoreError {
  self.domain.state()
}

///|
/// Return the authoritative `@transaction.DomainSnapshot` tracking version and state identity.
pub fn WorkbookSession::snapshot(
  self : WorkbookSession,
) -> @transaction.DomainSnapshot[@store.WorkbookState] raise @base.CoreError {
  self.domain.snapshot()
}

///|
/// Return the current `@transaction.DomainSnapshot`, or `None` once closed.
pub fn WorkbookSession::try_snapshot(
  self : WorkbookSession,
) -> @transaction.DomainSnapshot[@store.WorkbookState]? {
  self.domain.try_snapshot()
}

///|
/// Return the current `VersionId`.
pub fn WorkbookSession::version_id(
  self : WorkbookSession,
) -> @base.VersionId raise @base.CoreError {
  self.domain.snapshot().version_id()
}

///|
/// Return the current `ContentRevision`.
pub fn WorkbookSession::content_revision(
  self : WorkbookSession,
) -> @base.ContentRevision raise @base.CoreError {
  self.domain.snapshot().content_revision()
}

///|
/// Return the current `StateIdentity`.
pub fn WorkbookSession::state_identity(
  self : WorkbookSession,
) -> @transaction.StateIdentity raise @base.CoreError {
  self.domain.snapshot().state_identity()
}

///|
/// Return whether the session has undo history.
pub fn WorkbookSession::can_undo(self : WorkbookSession) -> Bool {
  self.domain.can_undo()
}

///|
/// Return whether the session has redo history.
pub fn WorkbookSession::can_redo(self : WorkbookSession) -> Bool {
  self.domain.can_redo()
}

///|
/// Return whether this session has been closed.
pub fn WorkbookSession::is_closed(self : WorkbookSession) -> Bool {
  self.domain.is_closed()
}

///|
/// Return the number of committed transactions currently on the undo stack.
pub fn WorkbookSession::undo_depth(self : WorkbookSession) -> Int32 {
  self.domain.undo_depth()
}

///|
/// Close the session idempotently.
pub fn WorkbookSession::close(self : WorkbookSession) -> Unit {
  self.undo_changes.clear()
  self.redo_changes.clear()
  self.domain.close()
}

///|
/// Hydrate an unloaded worksheet baseline in O(1) via the shared monotonic source cache
/// without rewriting history or altering dirty flags, versions, content revisions, or state identities.
pub fn WorkbookSession::hydrate_loaded_sheet(
  self : WorkbookSession,
  sheet_index : Int32,
  loaded_sheet : @store.SheetState,
) -> Unit raise @base.CoreError {
  let st = self.domain.state()
  guard sheet_index >= 0 && sheet_index < st.sheet_count() else {
    raise @base.OutOfBounds(index=sheet_index, len=st.sheet_count())
  }
  if st.sheet_at(sheet_index).is_loaded() {
    return
  }
  if loaded_sheet.to_baseline() is Some(baseline) {
    st.hydrate_sheet_baseline(sheet_index, baseline)
  }
}

///|
/// Hydrate base shared strings in O(1) via the shared monotonic source cache
/// without rewriting history or altering dirty flags, versions, content revisions, or state identities.
pub fn WorkbookSession::hydrate_loaded_shared_strings(
  self : WorkbookSession,
  entries : ReadOnlyArray[@store.SharedStringEntry],
) -> Unit raise @base.CoreError {
  self.domain.state().hydrate_base_shared_strings(entries)
}

///|
/// Hydrate the derived dependency index in O(1) via the shared monotonic source cache
/// without rewriting history or altering dirty flags, versions, content revisions, or state identities.
pub fn WorkbookSession::hydrate_derived_deps(
  self : WorkbookSession,
  deps : @store.DerivedDependencyIndex,
) -> Unit raise @base.CoreError {
  self.domain.state().hydrate_derived_deps(deps)
}

///|
/// Validate and atomically commit one `CellEditOp` via the backing `@transaction.DomainSession`.
pub fn WorkbookSession::apply_edit(
  self : WorkbookSession,
  op : CellEditOp,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  let active_cancel = match cancel {
    Some(c) => c
    None => @base.CancellationToken::new()
  }
  let active_budget = match budget {
    Some(b) => b
    None => default_edit_budget()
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
      usage.check_ops(1)
      let detail = apply_cell_edit_detailed(
        prev_state,
        op,
        permissions,
        allow_derived_edit,
        metrics,
        budget_usage=Some(usage),
      )
      let digest = encode_edit_delta_digest(
        detail.sheet_index,
        detail.coord,
        op,
        detail.prev_style,
      )
      let change = WorkbookChange::{
        op,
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
  outcome.snapshot().state()
}

///|
/// Commit a numeric cell edit atomically.
pub fn WorkbookSession::set_cell_number(
  self : WorkbookSession,
  sheet_name : String,
  coord : @store.CellCoord,
  value : Double,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    SetNumber(sheet_name~, coord~, value~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a string cell edit atomically, deferring shared-string planning until save time.
pub fn WorkbookSession::set_cell_string(
  self : WorkbookSession,
  sheet_name : String,
  coord : @store.CellCoord,
  value : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    SetString(sheet_name~, coord~, value~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a boolean cell edit atomically.
pub fn WorkbookSession::set_cell_bool(
  self : WorkbookSession,
  sheet_name : String,
  coord : @store.CellCoord,
  value : Bool,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    SetBool(sheet_name~, coord~, value~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Clear a cell's value atomically while preserving its style index.
pub fn WorkbookSession::clear_cell(
  self : WorkbookSession,
  sheet_name : String,
  coord : @store.CellCoord,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    ClearCell(sheet_name~, coord~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Commit a formula cell edit atomically, recording the previous `CellRecord?` in `WorkbookChange`.
pub fn WorkbookSession::set_cell_formula(
  self : WorkbookSession,
  sheet_name : String,
  coord : @store.CellCoord,
  formula_expr : String,
  cached_value~ : @store.CellValue = @store.CellValue::Empty,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    SetFormula(sheet_name~, coord~, expr=formula_expr, cached_value~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit=true,
  )
}

///|
/// Undo the most recent edit, returning both the restored `WorkbookState` and its delta record.
pub fn WorkbookSession::undo_with_change(
  self : WorkbookSession,
) -> (@store.WorkbookState, WorkbookChange)? raise @base.CoreError {
  match self.domain.undo() {
    Some(snap) => {
      let change = self.undo_changes.pop().unwrap()
      self.redo_changes.push(change)
      Some((snap.state(), change))
    }
    None => None
  }
}

///|
/// Redo the most recently undone edit, returning both the restored `WorkbookState` and its delta record.
pub fn WorkbookSession::redo_with_change(
  self : WorkbookSession,
) -> (@store.WorkbookState, WorkbookChange)? raise @base.CoreError {
  match self.domain.redo() {
    Some(snap) => {
      let change = self.redo_changes.pop().unwrap()
      self.undo_changes.push(change)
      Some((snap.state(), change))
    }
    None => None
  }
}

///|
/// Undo the most recent edit, returning the restored `WorkbookState` if available.
pub fn WorkbookSession::undo(
  self : WorkbookSession,
) -> @store.WorkbookState? raise @base.CoreError {
  match self.undo_with_change() {
    Some((st, _)) => Some(st)
    None => None
  }
}

///|
/// Redo the most recently undone edit, returning the restored `WorkbookState` if available.
pub fn WorkbookSession::redo(
  self : WorkbookSession,
) -> @store.WorkbookState? raise @base.CoreError {
  match self.redo_with_change() {
    Some((st, _)) => Some(st)
    None => None
  }
}
