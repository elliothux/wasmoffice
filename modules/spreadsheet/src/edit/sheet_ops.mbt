///|
/// Transactional worksheet management (`add_sheet`, `rename_sheet`, `copy_sheet`,
/// `delete_sheet`, `move_sheet`, `reorder_sheet`), `copy_range`, and physical
/// storage compaction for `WorkbookSession`.

///|
fn is_sheet_or_range_op(op : CellEditOp) -> Bool {
  match op {
    AddSheet(..)
    | RenameSheet(..)
    | CopySheet(..)
    | DeleteSheet(..)
    | MoveSheet(..)
    | CopyRange(..) => true
    _ => false
  }
}

///|
fn sheet_or_range_op_name(op : CellEditOp) -> String {
  match op {
    AddSheet(name~, ..) => name
    RenameSheet(new_name~, ..) => new_name
    CopySheet(new_name~, ..) => new_name
    DeleteSheet(name~) => name
    CopyRange(dst_sheet~, ..) => dst_sheet
    _ => ""
  }
}

///|
fn encode_sheet_or_range_digest(sheet_index : Int32, op : CellEditOp) -> String {
  match op {
    AddSheet(name~, sheet_id~, part_path~, ..) =>
      "s=\{sheet_index}|add_sh:\{sheet_id}:\{name.length()}:\{name}:\{part_path}"
    RenameSheet(old_name~, new_name~) =>
      "s=\{sheet_index}|ren_sh:\{old_name.length()}:\{old_name}:\{new_name.length()}:\{new_name}"
    CopySheet(src_name~, new_name~, sheet_id~, part_path~, ..) =>
      "s=\{sheet_index}|cp_sh:\{sheet_id}:\{src_name}:\{new_name}:\{part_path}"
    DeleteSheet(name~) => "s=\{sheet_index}|del_sh:\{name.length()}:\{name}"
    MoveSheet(from_index~, to_index~) =>
      "s=\{sheet_index}|mov_sh:\{from_index}:\{to_index}"
    CopyRange(src_sheet~, src_range~, dst_sheet~, dst_top_left~) =>
      "s=\{sheet_index}|cp_rng:\{src_sheet}:\{src_range.to_ref()}:\{dst_sheet}:\{dst_top_left.to_a1()}"
    _ => "s=\{sheet_index}|noop"
  }
}

///|
fn require_workbook_editable(
  state : @store.WorkbookState,
  permissions : @base.PermissionSet,
) -> Unit raise @base.CoreError {
  permissions.require(
    @base.Permission::EditContent,
    detail="workbook structure edit requires EditContent permission",
  )
  guard !state.signed else {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="signed workbook cannot be edited without breaking digital signatures",
    )
  }
  guard !state.workbook_protected else {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="protected workbook structure cannot be modified",
    )
  }
}

///|
fn merge_contained_in(
  inner : @store.MergeRange,
  outer : @store.MergeRange,
) -> Bool {
  inner.start.row >= outer.start.row &&
  inner.end.row <= outer.end.row &&
  inner.start.col >= outer.start.col &&
  inner.end.col <= outer.end.col
}

///|
fn merge_overlaps(a : @store.MergeRange, b : @store.MergeRange) -> Bool {
  a.start.row <= b.end.row &&
  a.end.row >= b.start.row &&
  a.start.col <= b.end.col &&
  a.end.col >= b.start.col
}

///|
fn is_meaningful_cell_record(rec : @store.CellRecord) -> Bool {
  !(rec.value is @store.CellValue::Empty) ||
  rec.formula is Some(_) ||
  rec.style_index is Some(_) ||
  !rec.locked
}

///|
fn copy_cell_bytes(
  value : @store.CellValue,
  shifted_formula : String?,
  max_bytes : Int32,
) -> Int32 raise @base.CoreError {
  match shifted_formula {
    Some(expr) =>
      if expr.length() > MAX_UTF16_STRING_CHARS {
        raise @base.BudgetExceeded(
          kind="bytes",
          actual=2147483647,
          limit=max_bytes,
        )
      } else {
        expr.length() * 2
      }
    None =>
      match value {
        Text(s) =>
          if s.length() > MAX_UTF16_STRING_CHARS {
            raise @base.BudgetExceeded(
              kind="bytes",
              actual=2147483647,
              limit=max_bytes,
            )
          } else {
            s.length() * 2
          }
        Error(e) =>
          if e.length() > MAX_UTF16_STRING_CHARS {
            raise @base.BudgetExceeded(
              kind="bytes",
              actual=2147483647,
              limit=max_bytes,
            )
          } else {
            e.length() * 2
          }
        Number(_) => 8
        Bool(_) => 1
        Empty => 0
      }
  }
}

///|
fn apply_copy_range_detailed(
  state : @store.WorkbookState,
  src_sheet_name : String,
  src_range : @store.MergeRange,
  dst_sheet_name : String,
  dst_top_left : @store.CellCoord,
  permissions : @base.PermissionSet,
  allow_derived_edit : Bool,
  metrics : @store.GuardLookupMetrics,
  budget_usage : @base.BudgetUsage?,
) -> EditCommitDetail raise @base.CoreError {
  permissions.require(
    @base.Permission::EditContent,
    detail="copy_range requires EditContent permission",
  )
  guard !state.signed else {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="signed workbook cannot be edited without breaking digital signatures",
    )
  }
  if budget_usage is Some(usage) {
    usage.check_ops(1)
  }
  guard state.find_sheet(src_sheet_name) is Some((_, src_sheet)) else {
    raise @base.InvalidTarget(
      reason="source worksheet not found: \{src_sheet_name}",
    )
  }
  guard src_sheet.is_loaded() else {
    raise @base.InvalidTarget(
      reason="source worksheet not loaded: \{src_sheet.name}",
    )
  }
  guard state.find_sheet(dst_sheet_name) is Some((dst_idx, dst_sheet)) else {
    raise @base.InvalidTarget(
      reason="destination worksheet not found: \{dst_sheet_name}",
    )
  }
  guard dst_sheet.is_loaded() else {
    raise @base.InvalidTarget(
      reason="destination worksheet not loaded: \{dst_sheet.name}",
    )
  }
  let dr = dst_top_left.row - src_range.start.row
  let dc = dst_top_left.col - src_range.start.col
  let height = src_range.end.row - src_range.start.row
  let width = src_range.end.col - src_range.start.col
  let dst_end_row_i64 = dst_top_left.row.to_int64() + height.to_int64()
  let dst_end_col_i64 = dst_top_left.col.to_int64() + width.to_int64()
  if dst_end_row_i64 > @store.MAX_ROW.to_int64() ||
    dst_end_col_i64 > @store.MAX_COL.to_int64() {
    raise @base.OutOfBounds(
      index=if dst_end_row_i64 > @store.MAX_ROW.to_int64() {
        @store.MAX_ROW + 1
      } else {
        @store.MAX_COL + 1
      },
      len=if dst_end_row_i64 > @store.MAX_ROW.to_int64() {
        @store.MAX_ROW
      } else {
        @store.MAX_COL
      },
    )
  }
  let dst_rect = @store.MergeRange::new(
    dst_top_left,
    @store.CellCoord::new(
      row=dst_end_row_i64.to_int(),
      col=dst_end_col_i64.to_int(),
    ),
  )
  let dst_area = (height.to_int64() + 1L) * (width.to_int64() + 1L)
  // O(1) sparse protection fast-reject when the sheet cannot hold dst_area unlocked cells.
  if dst_sheet.is_protected() {
    if dst_sheet.populated_cell_upper_bound() is Some(upper) && upper < dst_area {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="protected sheet: range \{dst_sheet.name}!\{dst_rect.to_ref()} contains locked cells",
      )
    }
  }
  // Collect ONLY populated destination records inside dst_rect sparsely.
  let dst_records : Array[(@store.CellCoord, @store.CellRecord)] = []
  let dst_by_coord : Map[@store.CellCoord, @store.CellRecord] = Map([])
  let mut unlocked_in_dst : Int64 = 0L
  let mut first_locked_dst : @store.CellCoord? = None
  dst_sheet.for_each_range(
    dst_rect.start.row,
    dst_rect.start.col,
    dst_rect.end.row,
    dst_rect.end.col,
    (coord, rec) => {
      dst_records.push((coord, rec))
      dst_by_coord[coord] = rec
      if dst_sheet.is_protected() {
        if rec.locked {
          if first_locked_dst is None {
            first_locked_dst = Some(coord)
          }
        } else {
          unlocked_in_dst += 1L
        }
      }
    },
  )
  if dst_sheet.is_protected() {
    if first_locked_dst is Some(c) {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="protected sheet: cell \{dst_sheet.name}!\{c.to_a1()} is locked",
      )
    }
    if unlocked_in_dst < dst_area {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="protected sheet: range \{dst_sheet.name}!\{dst_rect.to_ref()} contains locked cells",
      )
    }
  }
  // Intersect ONLY merge_ranges (O(#merges)).
  for mr in dst_sheet.merge_ranges() {
    if merge_overlaps(mr, dst_rect) && !merge_contained_in(mr, dst_rect) {
      raise @base.UnsupportedConstruct(
        reason="copy_range_partial_merge_overlap: destination overlaps merge \{mr.to_ref()}",
      )
    }
  }
  for mr in src_sheet.merge_ranges() {
    if merge_overlaps(mr, src_range) && !merge_contained_in(mr, src_range) {
      raise @base.UnsupportedConstruct(
        reason="copy_range_partial_merge_overlap: source intersects merge \{mr.to_ref()}",
      )
    }
  }
  // Collect ONLY populated source records from immutable pre-edit src_sheet (overlap-safe).
  let populated_src : Array[(@store.CellCoord, @store.CellRecord)] = []
  let written_dst_coords : Map[@store.CellCoord, Bool] = Map([])
  src_sheet.for_each_range(
    src_range.start.row,
    src_range.start.col,
    src_range.end.row,
    src_range.end.col,
    (scoord, srec) => {
      if is_meaningful_cell_record(srec) {
        let dcoord = @store.CellCoord::new(
          row=scoord.row + dr,
          col=scoord.col + dc,
        ) catch {
          _ => return
        }
        populated_src.push((dcoord, srec))
        written_dst_coords[dcoord] = true
      }
    },
  )
  populated_src.sort_by((a, b) => Compare::compare(a.0, b.0))
  let dst_to_clear : Array[(@store.CellCoord, @store.CellRecord)] = []
  for pair in dst_records {
    let (dcoord, drec) = pair
    if !written_dst_coords.contains(dcoord) && is_meaningful_cell_record(drec) {
      dst_to_clear.push((dcoord, drec))
    }
  }
  dst_to_clear.sort_by((a, b) => Compare::compare(a.0, b.0))
  // Check formula/derived-cache guards ONLY on affected coordinates.
  if !allow_derived_edit {
    for pair in populated_src {
      let dcoord = pair.0
      check_formula_guards(
        state,
        dst_sheet,
        dcoord,
        dst_by_coord.get(dcoord),
        metrics,
      )
    }
    for pair in dst_to_clear {
      let (dcoord, drec) = pair
      check_formula_guards(state, dst_sheet, dcoord, Some(drec), metrics)
    }
  }
  // Pre-mutation budget accounting & enforcement on exact touched cells and bytes.
  let touched_cells_i64 = populated_src.length().to_int64() +
    dst_to_clear.length().to_int64()
  let touched_cells = if touched_cells_i64 > 2147483647L {
    2147483647
  } else {
    touched_cells_i64.to_int()
  }
  let max_bytes = match budget_usage {
    Some(usage) => {
      usage.check_ops(1)
      usage.check_nodes(touched_cells)
      usage.budget().max_bytes()
    }
    None => DEFAULT_MAX_BYTES
  }
  let staged_records : Array[@store.CellRecord] = Array(
    capacity=populated_src.length() + dst_to_clear.length(),
  )
  let mut estimated_bytes = 0
  for pair in populated_src {
    let (dcoord, srec) = pair
    let (next_formula, shifted_expr_opt) : (@store.FormulaCell?, String?) = match
      srec.formula {
      Some(fc) => {
        let (shifted_expr, _) = @store.shift_formula_relative(fc.expr, dr, dc)
        (
          Some(
            @store.FormulaCell::from_xml(
              expr=shifted_expr,
              raw_f_xml="",
              cached_value=srec.value,
            ),
          ),
          Some(shifted_expr),
        )
      }
      None => (None, None)
    }
    let next_value = if next_formula is Some(_) {
      @store.CellValue::Empty
    } else {
      srec.value
    }
    let cell_bytes = copy_cell_bytes(next_value, shifted_expr_opt, max_bytes)
    estimated_bytes = checked_add_i32_budget(
      estimated_bytes, cell_bytes, max_bytes,
    )
    if budget_usage is Some(usage) {
      usage.check_bytes(estimated_bytes)
    }
    staged_records.push(
      @store.CellRecord::new(
        coord=dcoord,
        value=next_value,
        raw_number_text=srec.raw_number_text,
        formula=next_formula,
        style_index=srec.style_index,
        shared_string_index=None,
        locked=srec.locked,
        dirty=true,
      ),
    )
  }
  for pair in dst_to_clear {
    staged_records.push(
      @store.CellRecord::new(
        coord=pair.0,
        value=@store.CellValue::Empty,
        style_index=None,
        dirty=true,
      ),
    )
  }
  if budget_usage is Some(usage) {
    usage.check_ops(1)
    usage.check_nodes(touched_cells)
    usage.check_bytes(estimated_bytes)
  }
  let next_merges : Array[@store.MergeRange] = []
  for mr in dst_sheet.merge_ranges() {
    if !merge_contained_in(mr, dst_rect) {
      next_merges.push(mr)
    }
  }
  for mr in src_sheet.merge_ranges() {
    if merge_contained_in(mr, src_range) {
      next_merges.push(
        @store.MergeRange::new(
          @store.CellCoord::new(row=mr.start.row + dr, col=mr.start.col + dc),
          @store.CellCoord::new(row=mr.end.row + dr, col=mr.end.col + dc),
        ),
      )
    }
  }
  let mut next_dst = dst_sheet
  for drec in staged_records {
    next_dst = next_dst.with_cell(drec, dirty=true)
  }
  let next_merges_ro = ReadOnlyArray::from_array(next_merges)
  if next_merges_ro != dst_sheet.merge_ranges() {
    next_dst = next_dst.with_merge_ranges(next_merges_ro)
  }
  EditCommitDetail::{
    next_state: state.with_sheet_at(dst_idx, next_dst),
    sheet_index: dst_idx,
    coord: dst_top_left,
    prev_style: None,
    prev_record: None,
    deleted_cells: ReadOnlyArray::from_array([]),
    nodes_delta: touched_cells,
    bytes_delta: estimated_bytes,
  }
}

///|
fn apply_sheet_or_range_detailed(
  state : @store.WorkbookState,
  op : CellEditOp,
  permissions : @base.PermissionSet,
  allow_derived_edit : Bool,
  metrics : @store.GuardLookupMetrics,
  budget_usage : @base.BudgetUsage?,
) -> EditCommitDetail raise @base.CoreError {
  match op {
    AddSheet(name~, sheet_id~, node_id~, part_path~) => {
      require_workbook_editable(state, permissions)
      if budget_usage is Some(usage) {
        usage.check_ops(1)
      }
      let fresh = @store.SheetState::empty_loaded(
        id=node_id,
        sheet_id~,
        name~,
        part_path~,
      )
      let next_state = state.with_sheet_added(fresh)
      EditCommitDetail::{
        next_state,
        sheet_index: next_state.sheet_count() - 1,
        coord: @store.CellCoord::new(row=1, col=1),
        prev_style: None,
        prev_record: None,
        deleted_cells: ReadOnlyArray::from_array([]),
        nodes_delta: 0,
        bytes_delta: 0,
      }
    }
    RenameSheet(old_name~, new_name~) => {
      require_workbook_editable(state, permissions)
      if budget_usage is Some(usage) {
        usage.check_ops(1)
      }
      guard state.find_sheet(old_name) is Some((idx, _)) else {
        raise @base.InvalidTarget(reason="worksheet not found: \{old_name}")
      }
      let next_state = state.with_sheet_renamed(idx, new_name)
      EditCommitDetail::{
        next_state,
        sheet_index: idx,
        coord: @store.CellCoord::new(row=1, col=1),
        prev_style: None,
        prev_record: None,
        deleted_cells: ReadOnlyArray::from_array([]),
        nodes_delta: 0,
        bytes_delta: 0,
      }
    }
    CopySheet(src_name~, new_name~, sheet_id~, node_id~, part_path~) => {
      require_workbook_editable(state, permissions)
      if budget_usage is Some(usage) {
        usage.check_ops(1)
      }
      guard state.find_sheet(src_name) is Some((_, src_sheet)) else {
        raise @base.InvalidTarget(reason="worksheet not found: \{src_name}")
      }
      guard src_sheet.is_loaded() else {
        raise @base.InvalidTarget(
          reason="source worksheet not loaded before copy: \{src_sheet.name}",
        )
      }
      let cloned = src_sheet.clone_as(
        id=node_id,
        sheet_id~,
        name=new_name,
        part_path~,
      )
      let next_state = state.with_sheet_added(cloned)
      EditCommitDetail::{
        next_state,
        sheet_index: next_state.sheet_count() - 1,
        coord: @store.CellCoord::new(row=1, col=1),
        prev_style: None,
        prev_record: None,
        deleted_cells: ReadOnlyArray::from_array([]),
        nodes_delta: 0,
        bytes_delta: 0,
      }
    }
    DeleteSheet(name~) => {
      require_workbook_editable(state, permissions)
      if budget_usage is Some(usage) {
        usage.check_ops(1)
      }
      guard state.find_sheet(name) is Some((idx, _)) else {
        raise @base.InvalidTarget(reason="worksheet not found: \{name}")
      }
      let (next_state, _) = state.with_sheet_deleted(idx)
      EditCommitDetail::{
        next_state,
        sheet_index: idx,
        coord: @store.CellCoord::new(row=1, col=1),
        prev_style: None,
        prev_record: None,
        deleted_cells: ReadOnlyArray::from_array([]),
        nodes_delta: 0,
        bytes_delta: 0,
      }
    }
    MoveSheet(from_index~, to_index~) => {
      require_workbook_editable(state, permissions)
      if budget_usage is Some(usage) {
        usage.check_ops(1)
      }
      let next_state = state.with_sheet_moved(from_index, to_index)
      EditCommitDetail::{
        next_state,
        sheet_index: to_index,
        coord: @store.CellCoord::new(row=1, col=1),
        prev_style: None,
        prev_record: None,
        deleted_cells: ReadOnlyArray::from_array([]),
        nodes_delta: 0,
        bytes_delta: 0,
      }
    }
    CopyRange(src_sheet~, src_range~, dst_sheet~, dst_top_left~) =>
      apply_copy_range_detailed(
        state, src_sheet, src_range, dst_sheet, dst_top_left, permissions, allow_derived_edit,
        metrics, budget_usage,
      )
    _ => raise @base.InvalidTarget(reason="unexpected non-sheet operation")
  }
}

///|
/// Add an empty worksheet atomically.
pub fn WorkbookSession::add_sheet(
  self : WorkbookSession,
  name~ : String,
  sheet_id~ : Int32,
  node_id~ : @base.NodeId,
  part_path~ : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    AddSheet(name~, sheet_id~, node_id~, part_path~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit=true,
  )
}

///|
/// Rename a worksheet atomically, rewriting cross-sheet formula refs across loaded sheets.
pub fn WorkbookSession::rename_sheet(
  self : WorkbookSession,
  old_name~ : String,
  new_name~ : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    RenameSheet(old_name~, new_name~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit=true,
  )
}

///|
/// Clone an existing loaded worksheet atomically into a fresh sheet entry.
pub fn WorkbookSession::copy_sheet(
  self : WorkbookSession,
  src_name~ : String,
  new_name~ : String,
  sheet_id~ : Int32,
  node_id~ : @base.NodeId,
  part_path~ : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    CopySheet(src_name~, new_name~, sheet_id~, node_id~, part_path~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit=true,
  )
}

///|
/// Delete a worksheet atomically (rejecting the last sheet and rewriting refs to `#REF!`).
pub fn WorkbookSession::delete_sheet(
  self : WorkbookSession,
  name~ : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    DeleteSheet(name~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit=true,
  )
}

///|
/// Move a worksheet from `from_index` to `to_index` atomically.
pub fn WorkbookSession::move_sheet(
  self : WorkbookSession,
  from_index~ : Int32,
  to_index~ : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    MoveSheet(from_index~, to_index~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit=true,
  )
}

///|
/// Copy values, shifted formulas, styles, and contained merges from `src_range` to `dst_top_left`.
pub fn WorkbookSession::copy_range(
  self : WorkbookSession,
  src_sheet~ : String,
  src_range~ : @store.MergeRange,
  dst_sheet~ : String,
  dst_top_left~ : @store.CellCoord,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel? : @base.CancellationToken,
  allow_derived_edit~ : Bool = false,
) -> @store.WorkbookState raise @base.CoreError {
  self.apply_edit(
    CopyRange(src_sheet~, src_range~, dst_sheet~, dst_top_left~),
    permissions~,
    budget?,
    cancel?,
    allow_derived_edit~,
  )
}

///|
/// Physically compact sparse/dense strip storage across all worksheets in-place
/// without changing logical cell values, formulas, history, or revision identity.
pub fn WorkbookSession::compact_storage(
  self : WorkbookSession,
) -> @store.CompactionStats raise @base.CoreError {
  self.state().compact_storage_inplace()
}
