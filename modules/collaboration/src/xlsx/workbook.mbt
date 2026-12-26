///|
/// Unified collaborative XLSX workbook combining stable SheetIds, sparse AVL
/// axis trees, formula AST binding/evaluation, MV-Register conflict tracking,
/// Excel grid limit guard, and 32 MiB collaboration index budget guard.

///|
/// Table span bound to stable endpoint AxisIds (checked during insert-undo).
#derive(Eq, Debug)
pub(all) struct TableSpan {
  table_id : String
  sheet_id : String
  author_id : String
  start_row_id : AxisId
  end_row_id : AxisId
  start_col_id : AxisId
  end_col_id : AxisId
}

///|
/// Immutable cell content write operation bound to stable `CellKey` and `FormulaAst`.
#derive(Eq, Debug)
pub(all) struct CellWriteOp {
  id : @crdt.OpId
  lamport : UInt64
  author_id : String
  observed_ids : Array[String]
  cell : CellKey
  content : CellContent
  is_agent_batch : Bool
  executor_id : String?
  approver_id : String?
  batch_id : String
}

///|
/// Immutable per-key cell style write operation.
#derive(Eq, Debug)
pub(all) struct StyleWriteOp {
  id : @crdt.OpId
  lamport : UInt64
  author_id : String
  cell : CellKey
  prop_key : String
  value : String
  batch_id : String
}

///|
/// Explicit conflict resolution operation requiring ALL active candidate IDs.
#derive(Eq, Debug)
pub(all) struct ConflictResolveOp {
  id : @crdt.OpId
  lamport : UInt64
  author_id : String
  observed_candidate_ids : Array[String]
  cell : CellKey
  chosen_content : CellContent
  batch_id : String
}

///|
/// Outcome of personal `undo_op` / `redo_op`.
#derive(Eq, Debug)
pub(all) enum UndoResult {
  Applied(tx_id~ : String, detail~ : String)
  Refused(
    tx_id~ : String,
    reason~ : String,
    target~ : String,
    peer_author_id~ : String,
  )
  NotFound(tx_id~ : String)
}

///|
/// Stored history record enabling personal undo/redo with provenance.
pub(all) struct TxUndoRecord {
  tx_id : String
  author_id : String
  is_agent_batch : Bool
  executor_id : String?
  approver_id : String?
  batch_id : String
  action : TxUndoAction
  mut undone : Bool
}

///|
pub(all) enum TxUndoAction {
  InsertAxis(
    sheet_id~ : String,
    axis~ : AxisKind,
    op_id_key~ : String,
    count~ : Int32,
  )
  DeleteAxis(sheet_id~ : String, axis~ : AxisKind, targets~ : Array[AxisId])
  CellWrite(cell~ : CellKey, op_key~ : String, candidate~ : CellCandidate)
}

///|
/// State owned by one worksheet inside `XlsxCollabWorkbook`.
pub struct SheetState {
  meta : SheetMeta
  mut rows : AxisTree
  mut cols : AxisTree
  row_ops : Array[AxisOp]
  col_ops : Array[AxisOp]
  row_op_keys : Map[String, AxisOp]
  col_op_keys : Map[String, AxisOp]
  /// Maps `axis_id_key` -> list of authors holding an active delete tombstone.
  row_tombstones : Map[String, Array[String]]
  col_tombstones : Map[String, Array[String]]
  /// Maps `cell_key` -> `(CellKey, CellRegister)`.
  cells : Map[String, (CellKey, CellRegister)]
  /// Maps `cell_key` -> `(CellKey, CellStyleMap)`.
  styles : Map[String, (CellKey, CellStyleMap)]
  tables : Array[TableSpan]
  /// Counts rejected grid-limit operations (for diagnostics).
  mut grid_rejects : Int32
}

///|
fn SheetState::axis_tree(self : SheetState, axis : AxisKind) -> AxisTree {
  match axis {
    Row => self.rows
    Column => self.cols
  }
}

///|
fn SheetState::set_axis_tree(
  self : SheetState,
  axis : AxisKind,
  tree : AxisTree,
) -> Unit {
  match axis {
    Row => self.rows = tree
    Column => self.cols = tree
  }
}

///|
fn SheetState::axis_ops(self : SheetState, axis : AxisKind) -> Array[AxisOp] {
  match axis {
    Row => self.row_ops
    Column => self.col_ops
  }
}

///|
fn SheetState::axis_op_map(
  self : SheetState,
  axis : AxisKind,
) -> Map[String, AxisOp] {
  match axis {
    Row => self.row_op_keys
    Column => self.col_op_keys
  }
}

///|
fn SheetState::tombstones(
  self : SheetState,
  axis : AxisKind,
) -> Map[String, Array[String]] {
  match axis {
    Row => self.row_tombstones
    Column => self.col_tombstones
  }
}

///|
fn SheetState::estimated_bytes(self : SheetState) -> Int64 {
  let mut total = 128L +
    estimate_string_bytes(self.meta.id) +
    estimate_string_bytes(self.meta.name) +
    self.rows.estimated_bytes() +
    self.cols.estimated_bytes()
  for k, pair in self.cells {
    total = total + estimate_string_bytes(k) + pair.1.estimated_bytes()
  }
  for k, pair in self.styles {
    total = total + estimate_string_bytes(k) + pair.1.estimated_bytes()
  }
  total = total + self.tables.length().to_int64() * 128L
  total = total + self.row_tombstones.length().to_int64() * 64L
  total = total + self.col_tombstones.length().to_int64() * 64L
  total
}

///|
/// Collaborative XLSX workbook engine implementing P48.
pub struct XlsxCollabWorkbook {
  replica_id : String
  generation : String
  max_index_bytes : Int64
  sheets : Map[String, SheetState]
  sheet_order : Array[String]
  dep_index : DependencyIndex
  applied_cell_ops : Map[String, CellWriteOp]
  applied_style_ops : Map[String, StyleWriteOp]
  tx_history : Map[String, TxUndoRecord]
  mut local_counter : UInt64
  mut max_lamport : UInt64
  mut cached_index_bytes : Int64
}

///|
pub fn XlsxCollabWorkbook::new(
  replica_id : String,
  generation~ : String = "g1",
  max_index_bytes~ : Int64 = DefaultMaxIndexBytes,
) -> XlsxCollabWorkbook {
  {
    replica_id,
    generation,
    max_index_bytes,
    sheets: Map([]),
    sheet_order: [],
    dep_index: DependencyIndex::new(),
    applied_cell_ops: Map([]),
    applied_style_ops: Map([]),
    tx_history: Map([]),
    local_counter: 0UL,
    max_lamport: 0UL,
    cached_index_bytes: 0L,
  }
}

///|
fn XlsxCollabWorkbook::next_op_id(self : XlsxCollabWorkbook) -> @crdt.OpId {
  self.local_counter = self.local_counter + 1UL
  { replica_id: self.replica_id, counter: self.local_counter, step: 0U, }
}

///|
fn XlsxCollabWorkbook::next_lamport(self : XlsxCollabWorkbook) -> UInt64 {
  self.max_lamport = self.max_lamport + 1UL
  self.max_lamport
}

///|
fn XlsxCollabWorkbook::observe_lamport(
  self : XlsxCollabWorkbook,
  lamport : UInt64,
) -> Unit {
  if lamport > self.max_lamport {
    self.max_lamport = lamport
  }
}

///|
/// Recomputes and caches the total collaboration index byte estimate.
pub fn XlsxCollabWorkbook::estimated_index_bytes(
  self : XlsxCollabWorkbook,
) -> Int64 {
  let mut total = 128L + self.dep_index.estimated_bytes()
  for _, sh in self.sheets {
    total = total + sh.estimated_bytes()
  }
  self.cached_index_bytes = total
  total
}

///|
fn XlsxCollabWorkbook::ensure_budget_for(
  self : XlsxCollabWorkbook,
  delta_bytes : Int64,
) -> Unit raise XlsxCollabError {
  let cur = self.cached_index_bytes
  guard cur + delta_bytes <= self.max_index_bytes else {
    raise XlsxCollabError(
      code=LimitExceeded,
      message="Collaboration index memory budget exceeded (limit \{self.max_index_bytes} bytes)",
    )
  }
}

///|
/// Adds an initial or newly created worksheet.
/// - Initial sheets bind `sheet_id` to workbook relationship ID (preserved across rename/reorder).
/// - New sheets should pass their creation `op_id`.
pub fn XlsxCollabWorkbook::add_sheet(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  name : String,
  initial_rows~ : Int32 = ExcelMaxRows,
  initial_cols~ : Int32 = ExcelMaxCols,
  origin_op? : String,
) -> Unit raise XlsxCollabError {
  guard !self.sheets.contains(sheet_id) else {
    raise XlsxCollabError(
      code=Conflict,
      message="Sheet id '\{sheet_id}' already exists",
    )
  }
  guard initial_rows >= 0 && initial_rows <= ExcelMaxRows else {
    raise XlsxCollabError(
      code=LimitExceeded,
      message="Initial rows exceed Excel limit \{ExcelMaxRows}",
    )
  }
  guard initial_cols >= 0 && initial_cols <= ExcelMaxCols else {
    raise XlsxCollabError(
      code=LimitExceeded,
      message="Initial cols exceed Excel limit \{ExcelMaxCols}",
    )
  }
  let row_seed = self.generation + ":" + sheet_id + ":row"
  let col_seed = self.generation + ":" + sheet_id + ":col"
  let rows = AxisTree::new(row_seed, initial_rows, ExcelMaxRows)
  let cols = AxisTree::new(col_seed, initial_cols, ExcelMaxCols)
  let est = 128L + rows.estimated_bytes() + cols.estimated_bytes()
  self.ensure_budget_for(est)
  let order = self.sheet_order.length()
  let state : SheetState = {
    meta: { id: sheet_id, name, order, origin_op, },
    rows,
    cols,
    row_ops: [],
    col_ops: [],
    row_op_keys: Map([]),
    col_op_keys: Map([]),
    row_tombstones: Map([]),
    col_tombstones: Map([]),
    cells: Map([]),
    styles: Map([]),
    tables: [],
    grid_rejects: 0,
  }
  self.sheets[sheet_id] = state
  self.sheet_order.push(sheet_id)
  let _ = self.estimated_index_bytes()
}

///|
/// Renames a sheet while keeping its immutable `sheet_id`.
pub fn XlsxCollabWorkbook::rename_sheet(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  new_name : String,
) -> Unit raise XlsxCollabError {
  guard self.sheets.get(sheet_id) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{sheet_id}'",
    )
  }
  sh.meta.name = new_name
}

///|
/// Reorders a sheet in tab order while preserving its `sheet_id`.
pub fn XlsxCollabWorkbook::reorder_sheet(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  new_index : Int32,
) -> Unit raise XlsxCollabError {
  guard self.sheets.contains(sheet_id) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{sheet_id}'",
    )
  }
  let mut cur_idx = -1
  for i in 0..<self.sheet_order.length() {
    if self.sheet_order[i] == sheet_id {
      cur_idx = i
      break
    }
  }
  if cur_idx == -1 {
    return
  }
  let _ = self.sheet_order.remove(cur_idx)
  let clamped = if new_index < 0 {
    0
  } else if new_index > self.sheet_order.length() {
    self.sheet_order.length()
  } else {
    new_index
  }
  self.sheet_order.insert(clamped, sheet_id)
  for i in 0..<self.sheet_order.length() {
    let sid = self.sheet_order[i]
    self.sheets.get(sid).unwrap().meta.order = i
  }
}

///|
/// Looks up a sheet's immutable ID by its current display name.
pub fn XlsxCollabWorkbook::sheet_id_by_name(
  self : XlsxCollabWorkbook,
  name : String,
) -> String? {
  for sid, sh in self.sheets {
    if sh.meta.name == name {
      return Some(sid)
    }
  }
  None
}

///|
/// Returns the current display name of `sheet_id`.
pub fn XlsxCollabWorkbook::sheet_name(
  self : XlsxCollabWorkbook,
  sheet_id : String,
) -> String? {
  match self.sheets.get(sheet_id) {
    Some(sh) => Some(sh.meta.name)
    None => None
  }
}

///|
pub fn XlsxCollabWorkbook::sheet_order_ids(
  self : XlsxCollabWorkbook,
) -> Array[String] {
  self.sheet_order.copy()
}

///|
pub fn XlsxCollabWorkbook::axis_tree(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  axis : AxisKind,
) -> AxisTree? {
  match self.sheets.get(sheet_id) {
    Some(sh) => Some(sh.axis_tree(axis))
    None => None
  }
}

///|
pub fn XlsxCollabWorkbook::axis_segment_count(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  axis : AxisKind,
) -> Int32 {
  match self.axis_tree(sheet_id, axis) {
    Some(t) => t.segment_count()
    None => 0
  }
}

///|
/// Resolves `(sheet_id, row_rank, col_rank)` into a `CellKey`.
pub fn XlsxCollabWorkbook::cell_key_at(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  row_rank : Int32,
  col_rank : Int32,
) -> CellKey? {
  match self.sheets.get(sheet_id) {
    Some(sh) =>
      match (sh.rows.rank_to_id(row_rank), sh.cols.rank_to_id(col_rank)) {
        (Some(rid), Some(cid)) =>
          Some({ sheet: sheet_id, row: rid, column: cid, })
        _ => None
      }
    None => None
  }
}

///|
/// Resolves an A1 address on `sheet_id` into its current stable `CellKey`.
pub fn XlsxCollabWorkbook::cell_key_from_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
) -> CellKey? {
  match parse_a1_addr(addr) {
    Some((r, c, _, _)) => self.cell_key_at(sheet_id, r, c)
    None => None
  }
}

///|
/// Formats a stable `CellKey` as its current A1 address (or `None` if row/col deleted).
pub fn XlsxCollabWorkbook::cell_key_to_a1(
  self : XlsxCollabWorkbook,
  ck : CellKey,
) -> String? {
  match self.sheets.get(ck.sheet) {
    Some(sh) =>
      match (sh.rows.id_to_rank(ck.row), sh.cols.id_to_rank(ck.column)) {
        (Some(r), Some(c)) => Some(format_a1_addr(r, c))
        _ => None
      }
    None => None
  }
}

///|
/// Registers a table span so peer insert-undo refuses destructive removal.
pub fn XlsxCollabWorkbook::add_table_span(
  self : XlsxCollabWorkbook,
  table : TableSpan,
) -> Unit raise XlsxCollabError {
  guard self.sheets.get(table.sheet_id) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{table.sheet_id}'",
    )
  }
  sh.tables.push(table)
  let _ = self.estimated_index_bytes()
}

///|
/// Validates Excel fixed grid bounds before inserting `count` items before `insert_raw`.
/// Rejects if any occupied cell, styled cell, formula reference, or table span would be
/// pushed to visible rank `>= axis.max_limit()`.
fn XlsxCollabWorkbook::check_grid_limit_for_insert(
  self : XlsxCollabWorkbook,
  sh : SheetState,
  axis : AxisKind,
  insert_raw : Int32,
  count : Int32,
) -> Unit raise XlsxCollabError {
  let limit = axis.max_limit()
  let tree = sh.axis_tree(axis)
  guard tree.total_len().to_int64() + count.to_int64() <= 2_147_483_647L else {
    raise XlsxCollabError(
      code=LimitExceeded,
      message="Axis total length overflows Int32",
    )
  }
  let check_id = fn(id : AxisId) -> Unit raise XlsxCollabError {
    match tree.id_to_raw_pos(id) {
      Some((raw_pos, false)) =>
        if raw_pos >= insert_raw {
          match tree.id_to_rank(id) {
            Some(vis_rank) =>
              if vis_rank.to_int64() + count.to_int64() >= limit.to_int64() {
                sh.grid_rejects = sh.grid_rejects + 1
                raise XlsxCollabError(
                  code=LimitExceeded,
                  message="Insert would push occupied \{axis.as_str()} past Excel limit \{limit}",
                )
              }
            None => ()
          }
        }
      _ => ()
    }
  }
  for _, pair in sh.cells {
    let ck = pair.0
    if !pair.1.is_empty() {
      match axis {
        Row => check_id(ck.row)
        Column => check_id(ck.column)
      }
    }
  }
  for _, pair in sh.styles {
    let ck = pair.0
    match axis {
      Row => check_id(ck.row)
      Column => check_id(ck.column)
    }
  }
  for tbl in sh.tables {
    match axis {
      Row => {
        check_id(tbl.start_row_id)
        check_id(tbl.end_row_id)
      }
      Column => {
        check_id(tbl.start_col_id)
        check_id(tbl.end_col_id)
      }
    }
  }
  // Check all formulas referencing this sheet (including cross-sheet refs).
  for _, other_sh in self.sheets {
    for _, pair in other_sh.cells {
      let host_sid = other_sh.meta.id
      for cand in pair.1.candidates {
        match cand.content {
          Formula(ast) =>
            for tok in ast.tokens {
              match tok {
                CellRef(r) => {
                  let sid = match r.sheet_id {
                    Some(id) => id
                    None => host_sid
                  }
                  if sid == sh.meta.id {
                    match axis {
                      Row => check_id(r.row_id)
                      Column => check_id(r.col_id)
                    }
                  }
                }
                RangeRef(r) => {
                  let sid = match r.sheet_id {
                    Some(id) => id
                    None => host_sid
                  }
                  if sid == sh.meta.id {
                    match axis {
                      Row => {
                        check_id(r.start_row_id)
                        check_id(r.end_row_id)
                      }
                      Column => {
                        check_id(r.start_col_id)
                        check_id(r.end_col_id)
                      }
                    }
                  }
                }
                _ => ()
              }
            }
          _ => ()
        }
      }
    }
  }
}

///|
fn XlsxCollabWorkbook::rebuild_axis_from_ops(
  self : XlsxCollabWorkbook,
  sh : SheetState,
  axis : AxisKind,
) -> Unit {
  let old = sh.axis_tree(axis)
  let rebuilt = AxisTree::new(old.seed, old.initial_count, old.max_limit)
  let ordered = compute_axis_causal_order(sh.axis_ops(axis))
  let tombs = sh.tombstones(axis)
  for op in ordered {
    match op {
      Insert(ins) => {
        let pos = rebuilt.resolve_insert_raw_pos(ins.left, ins.right)
        rebuilt.insert_run_before_raw(
          pos,
          Insert(op_id=ins.id.key(), offset=0),
          ins.count,
        )
      }
      Delete(del) =>
        for t in del.targets {
          let active = match tombs.get(t.key()) {
            Some(authors) => !authors.is_empty()
            None => false
          }
          if active {
            let _ = rebuilt.set_id_hidden(t, true)
          }
        }
    }
  }
  sh.set_axis_tree(axis, rebuilt)
  let _ = self.estimated_index_bytes()
}

///|
/// Submits an immutable `AxisOp` (insert run or delete).
/// Handles idempotent resends, grid-limit checks, 32 MiB budget guard, fast-path
/// incremental AVL updates, and late-arrival prefix replay.
/// Returns `true` if newly applied, `false` if duplicate resend.
pub fn XlsxCollabWorkbook::submit_axis_op(
  self : XlsxCollabWorkbook,
  op : AxisOp,
) -> Bool raise XlsxCollabError {
  let sheet_id = op.sheet()
  let axis = op.axis()
  guard self.sheets.get(sheet_id) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{sheet_id}'",
    )
  }
  let op_key = op.op_id().key()
  let op_map = sh.axis_op_map(axis)
  match op_map.get(op_key) {
    Some(existing) =>
      if existing == op {
        return false
      } else {
        raise XlsxCollabError(
          code=Conflict,
          message="Conflicting duplicate axis op '\{op_key}'",
        )
      }
    None => ()
  }
  // Memory budget guard before mutating state.
  let est_delta = match op {
    Insert(_) => 256L
    Delete(d) => 64L + d.targets.length().to_int64() * 64L
  }
  self.ensure_budget_for(est_delta)
  let tree = sh.axis_tree(axis)
  let ops = sh.axis_ops(axis)
  // Determine whether this op appends at the tail of causal order (fast path).
  let is_tail = if ops.is_empty() {
    true
  } else {
    let last = ops[ops.length() - 1]
    @crdt.compare_causal_key(
      op.lamport(),
      op.op_id(),
      last.lamport(),
      last.op_id(),
    ) >
    0
  }
  match op {
    Insert(ins) => {
      guard ins.count > 0 && ins.count <= axis.max_limit() else {
        raise XlsxCollabError(
          code=LimitExceeded,
          message="Insert count must be in 1..\{axis.max_limit()}",
        )
      }
      let pos = tree.resolve_insert_raw_pos(ins.left, ins.right)
      self.check_grid_limit_for_insert(sh, axis, pos, ins.count)
      self.observe_lamport(ins.lamport)
      ops.push(op)
      op_map[op_key] = op
      if is_tail {
        tree.insert_run_before_raw(
          pos,
          Insert(op_id=op_key, offset=0),
          ins.count,
        )
      } else {
        self.rebuild_axis_from_ops(sh, axis)
      }
      if ins.author_id == self.replica_id || !self.tx_history.contains(op_key) {
        self.tx_history[op_key] = {
          tx_id: op_key,
          author_id: ins.author_id,
          is_agent_batch: ins.is_agent_batch,
          executor_id: ins.executor_id,
          approver_id: ins.approver_id,
          batch_id: ins.batch_id,
          action: InsertAxis(
            sheet_id~,
            axis~,
            op_id_key=op_key,
            count=ins.count,
          ),
          undone: false,
        }
      }
    }
    Delete(del) => {
      self.observe_lamport(del.lamport)
      ops.push(op)
      op_map[op_key] = op
      let tombs = sh.tombstones(axis)
      for t in del.targets {
        let tk = t.key()
        match tombs.get(tk) {
          Some(authors) =>
            if !authors.contains(del.author_id) {
              authors.push(del.author_id)
            }
          None => tombs[tk] = [del.author_id]
        }
        let _ = tree.set_id_hidden(t, true)
      }
      if !is_tail {
        self.rebuild_axis_from_ops(sh, axis)
      }
      if !self.tx_history.contains(op_key) {
        self.tx_history[op_key] = {
          tx_id: op_key,
          author_id: del.author_id,
          is_agent_batch: del.is_agent_batch,
          executor_id: del.executor_id,
          approver_id: del.approver_id,
          batch_id: del.batch_id,
          action: DeleteAxis(sheet_id~, axis~, targets=del.targets.copy()),
          undone: false,
        }
      }
    }
  }
  let _ = self.estimated_index_bytes()
  true
}

///|
/// Verifies step-by-step segment parity between the indexed AVL `AxisTree`
/// and the reference linear replay for `(sheet_id, axis)`.
pub fn XlsxCollabWorkbook::verify_axis_parity(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  axis : AxisKind,
) -> Bool {
  match self.sheets.get(sheet_id) {
    Some(sh) => {
      let tree = sh.axis_tree(axis)
      let ref_axis = replay_axis_reference(
        tree.seed,
        tree.initial_count,
        sh.axis_ops(axis),
        sh.tombstones(axis),
      )
      axis_tree_matches_reference(tree, ref_axis)
    }
    None => false
  }
}
