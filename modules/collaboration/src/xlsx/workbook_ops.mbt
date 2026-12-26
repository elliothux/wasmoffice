///|
/// High-level workbook operations: op capture at author view, MV-Register cell
/// writes, conflict resolution, formula evaluation, dependency closure invalidation,
/// personal undo/redo with peer dependency guards, and canonical state digests.

///|
/// Builds an `InsertRunOp` inserting `count` rows/cols immediately before 0-based `visible_rank`
/// (or at the end sentinel when `visible_rank >= visible_len`).
pub fn XlsxCollabWorkbook::make_insert_run_op(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  axis : AxisKind,
  before_rank : Int32,
  count : Int32,
  author_id~ : String = self.replica_id,
  is_agent_batch~ : Bool = false,
  executor_id? : String,
  approver_id? : String,
  batch_id? : String,
) -> AxisOp raise XlsxCollabError {
  guard self.sheets.get(sheet_id) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{sheet_id}'",
    )
  }
  guard before_rank >= 0 else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Insert rank must be non-negative, got \{before_rank}",
    )
  }
  let tree = sh.axis_tree(axis)
  let right = if before_rank < tree.visible_len() {
    tree.rank_to_id(before_rank)
  } else {
    None
  }
  let left = if before_rank > 0 {
    tree.rank_to_id(before_rank - 1)
  } else {
    None
  }
  let id = self.next_op_id()
  let lamport = self.next_lamport()
  let preds : Array[@crdt.OpId] = []
  let ops = sh.axis_ops(axis)
  if !ops.is_empty() {
    preds.push(ops[ops.length() - 1].op_id())
  }
  let bid = match batch_id {
    Some(b) => b
    None => id.key()
  }
  Insert({
    id,
    lamport,
    preds,
    sheet: sheet_id,
    axis,
    left,
    right,
    count,
    author_id,
    is_agent_batch,
    executor_id,
    approver_id,
    batch_id: bid,
  })
}

///|
/// Builds a `DeleteAxisOp` hiding `count` visible rows/cols starting at 0-based `start_rank`.
pub fn XlsxCollabWorkbook::make_delete_axis_op(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  axis : AxisKind,
  start_rank : Int32,
  count : Int32,
  author_id~ : String = self.replica_id,
  is_agent_batch~ : Bool = false,
  executor_id? : String,
  approver_id? : String,
  batch_id? : String,
) -> AxisOp raise XlsxCollabError {
  guard self.sheets.get(sheet_id) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{sheet_id}'",
    )
  }
  let tree = sh.axis_tree(axis)
  let targets : Array[AxisId] = []
  for i in 0..<count {
    match tree.rank_to_id(start_rank + i) {
      Some(aid) => targets.push(aid)
      None => ()
    }
  }
  let id = self.next_op_id()
  let lamport = self.next_lamport()
  let preds : Array[@crdt.OpId] = []
  let ops = sh.axis_ops(axis)
  if !ops.is_empty() {
    preds.push(ops[ops.length() - 1].op_id())
  }
  let bid = match batch_id {
    Some(b) => b
    None => id.key()
  }
  Delete({
    id,
    lamport,
    preds,
    sheet: sheet_id,
    axis,
    targets,
    author_id,
    is_agent_batch,
    executor_id,
    approver_id,
    batch_id: bid,
  })
}

///|
/// Captures a cell content write at THIS replica's current view, binding A1
/// targets and formula references to immutable `AxisId`s and `SheetId`s.
pub fn XlsxCollabWorkbook::capture_cell_write_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
  content : CellContent,
  author_id~ : String = self.replica_id,
  is_agent_batch~ : Bool = false,
  executor_id? : String,
  approver_id? : String,
  batch_id? : String,
) -> CellWriteOp raise XlsxCollabError {
  guard self.cell_key_from_a1(sheet_id, addr) is Some(ck) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Invalid or hidden A1 address '\{addr}' on sheet '\{sheet_id}'",
    )
  }
  let sh = self.sheets.get(sheet_id).unwrap()
  let observed = match sh.cells.get(ck.key()) {
    Some(pair) => pair.1.candidate_ids()
    None => []
  }
  let id = self.next_op_id()
  let lamport = self.next_lamport()
  let bid = match batch_id {
    Some(b) => b
    None => id.key()
  }
  {
    id,
    lamport,
    author_id,
    observed_ids: observed,
    cell: ck,
    content,
    is_agent_batch,
    executor_id,
    approver_id,
    batch_id: bid,
  }
}

///|
/// Captures a formula write, parsing and binding references in THIS replica's current view.
pub fn XlsxCollabWorkbook::capture_formula_write_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
  formula : String,
  author_id~ : String = self.replica_id,
  is_agent_batch~ : Bool = false,
  executor_id? : String,
  approver_id? : String,
  batch_id? : String,
) -> CellWriteOp raise XlsxCollabError {
  let ast = parse_and_bind_formula(
    formula,
    sheet_id,
    name => self.sheet_id_by_name(name),
    (sid, ax) => self.axis_tree(sid, ax),
  )
  self.capture_cell_write_a1(
    sheet_id,
    addr,
    Formula(ast),
    author_id~,
    is_agent_batch~,
    executor_id?,
    approver_id?,
    batch_id?,
  )
}

///|
/// Captures a copy-filled formula: shifts relative coordinates in THIS replica's
/// author view first, then binds the shifted references to target `AxisId`s.
pub fn XlsxCollabWorkbook::capture_copy_fill_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  dest_addr : String,
  source_formula : String,
  row_delta : Int32,
  col_delta : Int32,
  author_id~ : String = self.replica_id,
) -> CellWriteOp raise XlsxCollabError {
  let ast = copy_fill_shift_and_bind(
    source_formula,
    sheet_id,
    row_delta,
    col_delta,
    name => self.sheet_id_by_name(name),
    (sid, ax) => self.axis_tree(sid, ax),
  )
  self.capture_cell_write_a1(sheet_id, dest_addr, Formula(ast), author_id~)
}

///|
/// Applies an immutable `CellWriteOp` idempotently using MV-Register semantics.
/// Returns `true` if newly applied, `false` if duplicate resend.
pub fn XlsxCollabWorkbook::apply_cell_write_op(
  self : XlsxCollabWorkbook,
  op : CellWriteOp,
) -> Bool raise XlsxCollabError {
  let op_key = op.id.key()
  if self.applied_cell_ops.get(op_key) is Some(existing) {
    if existing == op {
      return false
    }
    raise XlsxCollabError(
      code=Conflict,
      message="Conflicting duplicate cell op '\{op_key}'",
    )
  }
  guard self.sheets.get(op.cell.sheet) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{op.cell.sheet}'",
    )
  }
  self.ensure_budget_for(128L + op.content.estimated_bytes())
  self.observe_lamport(op.lamport)
  let ckey = op.cell.key()
  let reg = match sh.cells.get(ckey) {
    Some(pair) => pair.1
    None => {
      let r = CellRegister::new()
      sh.cells[ckey] = (op.cell, r)
      r
    }
  }
  let cand : CellCandidate = {
    id: op.id,
    lamport: op.lamport,
    author_id: op.author_id,
    content: op.content,
    provenance: [op_key],
  }
  reg.apply_write(op.observed_ids, cand)
  // Update dependency index from the deterministic display content.
  match reg.display_content() {
    Formula(ast) => self.dep_index.set_formula(ckey, op.cell.sheet, ast)
    _ => self.dep_index.remove_formula(ckey)
  }
  self.applied_cell_ops[op_key] = op
  self.tx_history[op_key] = {
    tx_id: op_key,
    author_id: op.author_id,
    is_agent_batch: op.is_agent_batch,
    executor_id: op.executor_id,
    approver_id: op.approver_id,
    batch_id: op.batch_id,
    action: CellWrite(cell=op.cell, op_key~, candidate=cand),
    undone: false,
  }
  let _ = self.estimated_index_bytes()
  true
}

///|
/// Explicitly resolves a cell conflict. Fails with `Conflict` if any active
/// candidate ID is missing from `op.observed_candidate_ids`.
pub fn XlsxCollabWorkbook::apply_conflict_resolve_op(
  self : XlsxCollabWorkbook,
  op : ConflictResolveOp,
) -> Unit raise XlsxCollabError {
  guard self.sheets.get(op.cell.sheet) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{op.cell.sheet}'",
    )
  }
  let ckey = op.cell.key()
  guard sh.cells.get(ckey) is Some(pair) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="No register exists for cell '\{ckey}'",
    )
  }
  self.observe_lamport(op.lamport)
  let op_key = op.id.key()
  let cand : CellCandidate = {
    id: op.id,
    lamport: op.lamport,
    author_id: op.author_id,
    content: op.chosen_content,
    provenance: [op_key],
  }
  pair.1.resolve_conflict(op.observed_candidate_ids, cand)
  match pair.1.display_content() {
    Formula(ast) => self.dep_index.set_formula(ckey, op.cell.sheet, ast)
    _ => self.dep_index.remove_formula(ckey)
  }
  let _ = self.estimated_index_bytes()
}

///|
/// Applies an independent per-key style write operation.
pub fn XlsxCollabWorkbook::apply_style_write_op(
  self : XlsxCollabWorkbook,
  op : StyleWriteOp,
) -> Bool raise XlsxCollabError {
  let op_key = op.id.key()
  if self.applied_style_ops.get(op_key) is Some(existing) {
    if existing == op {
      return false
    }
    raise XlsxCollabError(
      code=Conflict,
      message="Conflicting duplicate style op '\{op_key}'",
    )
  }
  guard self.sheets.get(op.cell.sheet) is Some(sh) else {
    raise XlsxCollabError(
      code=Unsupported,
      message="Unknown sheet '\{op.cell.sheet}'",
    )
  }
  self.ensure_budget_for(128L + estimate_string_bytes(op.value))
  self.observe_lamport(op.lamport)
  let ckey = op.cell.key()
  let sm = match sh.styles.get(ckey) {
    Some(pair) => pair.1
    None => {
      let m = CellStyleMap::new()
      sh.styles[ckey] = (op.cell, m)
      m
    }
  }
  let _ = sm.set_property(op.prop_key, {
    id: op.id,
    lamport: op.lamport,
    author_id: op.author_id,
    value: op.value,
  })
  self.applied_style_ops[op_key] = op
  let _ = self.estimated_index_bytes()
  true
}

///|
/// Returns a style property value at `addr` on `sheet_id`.
pub fn XlsxCollabWorkbook::get_style_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
  prop_key : String,
) -> String? {
  match self.cell_key_from_a1(sheet_id, addr) {
    Some(ck) =>
      match self.sheets.get(sheet_id) {
        Some(sh) =>
          match sh.styles.get(ck.key()) {
            Some(pair) => pair.1.get_property(prop_key)
            None => None
          }
        None => None
      }
    None => None
  }
}

///|
/// Returns all cells currently carrying unresolved MV-Register conflicts.
pub fn XlsxCollabWorkbook::blocking_conflicts(
  self : XlsxCollabWorkbook,
) -> Array[CellConflictInfo] {
  let out : Array[CellConflictInfo] = []
  for _, sh in self.sheets {
    for _, pair in sh.cells {
      let (ck, reg) = pair
      if reg.has_conflict() {
        let disp = reg.display_candidate().unwrap()
        out.push({
          cell: ck,
          candidate_ids: reg.candidate_ids(),
          display_candidate_id: disp.id.key(),
          distinct_values: reg.distinct_value_count(),
        })
      }
    }
  }
  out.sort_by((a, b) => a.cell.key().compare(b.cell.key()))
  out
}

///|
/// True iff any cell has an unresolved concurrent content conflict blocking save.
pub fn XlsxCollabWorkbook::has_blocking_conflicts(
  self : XlsxCollabWorkbook,
) -> Bool {
  for _, sh in self.sheets {
    for _, pair in sh.cells {
      if pair.1.has_conflict() {
        return true
      }
    }
  }
  false
}

///|
/// Returns active candidate IDs for the cell at `addr` on `sheet_id`.
pub fn XlsxCollabWorkbook::cell_candidate_ids_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
) -> Array[String] {
  match self.cell_key_from_a1(sheet_id, addr) {
    Some(ck) =>
      match self.sheets.get(sheet_id) {
        Some(sh) =>
          match sh.cells.get(ck.key()) {
            Some(pair) => pair.1.candidate_ids()
            None => []
          }
        None => []
      }
    None => []
  }
}

///|
/// Returns the serialized formula text at `addr` on `sheet_id` in the current view.
pub fn XlsxCollabWorkbook::formula_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
) -> String? {
  match self.cell_key_from_a1(sheet_id, addr) {
    Some(ck) =>
      match self.sheets.get(sheet_id) {
        Some(sh) =>
          match sh.cells.get(ck.key()) {
            Some(pair) =>
              match pair.1.display_content() {
                Formula(ast) =>
                  Some(
                    serialize_formula_ast(
                      ast,
                      sheet_id,
                      sid => self.sheet_name(sid),
                      (sid, ax) => self.axis_tree(sid, ax),
                    ),
                  )
                _ => None
              }
            None => None
          }
        None => None
      }
    None => None
  }
}

///|
fn XlsxCollabWorkbook::eval_cell_inner(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  row_id : AxisId,
  col_id : AxisId,
  visiting : Map[String, Bool],
) -> EvalValue {
  let ck : CellKey = { sheet: sheet_id, row: row_id, column: col_id, }
  let ckey = ck.key()
  if visiting.contains(ckey) {
    return Err("#CYCLE!")
  }
  match self.sheets.get(sheet_id) {
    Some(sh) =>
      match sh.cells.get(ckey) {
        Some(pair) =>
          match pair.1.display_content() {
            Empty => Empty
            Number(n) => Num(n)
            Text(s) => Text(s)
            Bool(b) => Bool(b)
            Error(e) => Err(e)
            Formula(ast) => {
              visiting[ckey] = true
              let val = eval_formula_ast(
                ast,
                sheet_id,
                (sid, ax) => self.axis_tree(sid, ax),
                (sid, r, c) => self.eval_cell_inner(sid, r, c, visiting),
              )
              visiting.remove(ckey)
              val
            }
          }
        None => Empty
      }
    None => Err("#REF!")
  }
}

///|
/// Evaluates a cell identified by stable `(sheet_id, row_id, col_id)`.
pub fn XlsxCollabWorkbook::eval_cell(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  row_id : AxisId,
  col_id : AxisId,
) -> EvalValue {
  let visiting : Map[String, Bool] = Map([])
  self.eval_cell_inner(sheet_id, row_id, col_id, visiting)
}

///|
/// Evaluates the cell currently located at `addr` on `sheet_id`.
pub fn XlsxCollabWorkbook::eval_a1(
  self : XlsxCollabWorkbook,
  sheet_id : String,
  addr : String,
) -> EvalValue {
  match self.cell_key_from_a1(sheet_id, addr) {
    Some(ck) => self.eval_cell(ck.sheet, ck.row, ck.column)
    None => Err("#REF!")
  }
}

///|
/// Returns the invalidated transitive closure of formula cell keys affected by
/// `changed_cells` or `changed_sheets`.
pub fn XlsxCollabWorkbook::invalidated_formula_closure(
  self : XlsxCollabWorkbook,
  changed_cells : Array[CellKey],
  changed_sheets : Array[String],
) -> Array[String] {
  self.dep_index.invalidate_closure(changed_cells, changed_sheets, (sid, ax) => {
    self.axis_tree(sid, ax)
  })
}

///|
/// Personal undo for `tx_id` owned by `author_id`.
/// - Refuses plain human undo targeting an agent batch.
/// - Content undo removes ONLY the author's candidate contribution.
/// - Row/col insert undo checks peer cells, formula refs, and table spans; refuses on dependency.
/// - Delete undo clears ONLY the author's tombstone.
pub fn XlsxCollabWorkbook::undo_op(
  self : XlsxCollabWorkbook,
  author_id : String,
  tx_id : String,
) -> UndoResult {
  guard self.tx_history.get(tx_id) is Some(rec) else { return NotFound(tx_id~) }
  if rec.is_agent_batch && rec.author_id != author_id {
    return Refused(
      tx_id~,
      reason="Cannot undo agent batch with plain human undo",
      target=rec.batch_id,
      peer_author_id=rec.author_id,
    )
  }
  if rec.author_id != author_id {
    return Refused(
      tx_id~,
      reason="Transaction belongs to a different author",
      target=tx_id,
      peer_author_id=rec.author_id,
    )
  }
  if rec.undone {
    return Refused(
      tx_id~,
      reason="Transaction already undone",
      target=tx_id,
      peer_author_id=author_id,
    )
  }
  match rec.action {
    CellWrite(cell~, op_key~, ..) =>
      match self.sheets.get(cell.sheet) {
        Some(sh) =>
          match sh.cells.get(cell.key()) {
            Some(pair) => {
              let removed = pair.1.remove_author_op(author_id, op_key)
              if !removed {
                return Refused(
                  tx_id~,
                  reason="Author contribution is no longer active",
                  target=cell.key(),
                  peer_author_id=author_id,
                )
              }
              match pair.1.display_content() {
                Formula(ast) =>
                  self.dep_index.set_formula(cell.key(), cell.sheet, ast)
                _ => self.dep_index.remove_formula(cell.key())
              }
              rec.undone = true
              Applied(tx_id~, detail="removed author cell contribution")
            }
            None => NotFound(tx_id~)
          }
        None => NotFound(tx_id~)
      }
    InsertAxis(sheet_id~, axis~, op_id_key~, count~) => {
      guard self.sheets.get(sheet_id) is Some(sh) else {
        return NotFound(tx_id~)
      }
      // Check peer dependencies across all inserted AxisIds before mutating anything.
      for off in 0..<count {
        let aid = AxisId::Insert(op_id=op_id_key, offset=off)
        // 1. Peer cells placed on this row/col.
        for _, pair in sh.cells {
          let (ck, reg) = pair
          let matches_axis = match axis {
            Row => ck.row == aid
            Column => ck.column == aid
          }
          if matches_axis && !reg.is_empty() {
            for cand in reg.candidates {
              if cand.author_id != author_id {
                return Refused(
                  tx_id~,
                  reason="Peer cell depends on inserted \{axis.as_str()}",
                  target=aid.key(),
                  peer_author_id=cand.author_id,
                )
              }
            }
          }
        }
        // 2. Peer formula references targeting or spanning this row/col.
        for _, other_sh in self.sheets {
          for _, pair in other_sh.cells {
            for cand in pair.1.candidates {
              if cand.author_id != author_id {
                match cand.content {
                  Formula(ast) =>
                    if formula_references_axis_id(
                        ast,
                        other_sh.meta.id,
                        sheet_id,
                        axis,
                        aid,
                        (sid, ax) => self.axis_tree(sid, ax),
                      ) {
                      return Refused(
                        tx_id~,
                        reason="Peer formula references inserted \{axis.as_str()}",
                        target=aid.key(),
                        peer_author_id=cand.author_id,
                      )
                    }
                  _ => ()
                }
              }
            }
          }
        }
        // 3. Table spans overlapping this row/col.
        let tree = sh.axis_tree(axis)
        for tbl in sh.tables {
          let (s_id, e_id) = match axis {
            Row => (tbl.start_row_id, tbl.end_row_id)
            Column => (tbl.start_col_id, tbl.end_col_id)
          }
          match
            (
              tree.id_to_raw_pos(s_id),
              tree.id_to_raw_pos(e_id),
              tree.id_to_raw_pos(aid),
            ) {
            (Some((p0, _)), Some((p1, _)), Some((pt, _))) => {
              let lo = if p0 <= p1 { p0 } else { p1 }
              let hi = if p0 <= p1 { p1 } else { p0 }
              if pt >= lo && pt <= hi && tbl.author_id != author_id {
                return Refused(
                  tx_id~,
                  reason="Peer table span depends on inserted \{axis.as_str()}",
                  target=tbl.table_id,
                  peer_author_id=tbl.author_id,
                )
              }
            }
            _ => ()
          }
        }
      }
      // Safe to hide author's inserted IDs via author tombstone.
      let tombs = sh.tombstones(axis)
      let tree = sh.axis_tree(axis)
      for off in 0..<count {
        let aid = AxisId::Insert(op_id=op_id_key, offset=off)
        let tk = aid.key()
        match tombs.get(tk) {
          Some(authors) =>
            if !authors.contains(author_id) {
              authors.push(author_id)
            }
          None => tombs[tk] = [author_id]
        }
        let _ = tree.set_id_hidden(aid, true)
      }
      rec.undone = true
      Applied(tx_id~, detail="hid author-inserted axis run")
    }
    DeleteAxis(sheet_id~, axis~, targets~) => {
      guard self.sheets.get(sheet_id) is Some(sh) else {
        return NotFound(tx_id~)
      }
      let tombs = sh.tombstones(axis)
      let tree = sh.axis_tree(axis)
      for t in targets {
        let tk = t.key()
        match tombs.get(tk) {
          Some(authors) => {
            let kept : Array[String] = []
            for a in authors {
              if a != author_id {
                kept.push(a)
              }
            }
            if kept.is_empty() {
              tombs.remove(tk)
              let _ = tree.set_id_hidden(t, false)
            } else {
              tombs[tk] = kept
            }
          }
          None => ()
        }
      }
      rec.undone = true
      Applied(tx_id~, detail="cleared author tombstone(s)")
    }
  }
}

///|
/// Personal redo for a previously undone transaction owned by `author_id`.
pub fn XlsxCollabWorkbook::redo_op(
  self : XlsxCollabWorkbook,
  author_id : String,
  tx_id : String,
) -> UndoResult {
  guard self.tx_history.get(tx_id) is Some(rec) else { return NotFound(tx_id~) }
  if rec.author_id != author_id {
    return Refused(
      tx_id~,
      reason="Transaction belongs to a different author",
      target=tx_id,
      peer_author_id=rec.author_id,
    )
  }
  if !rec.undone {
    return Refused(
      tx_id~,
      reason="Transaction is not currently undone",
      target=tx_id,
      peer_author_id=author_id,
    )
  }
  match rec.action {
    CellWrite(cell~, candidate~, ..) =>
      match self.sheets.get(cell.sheet) {
        Some(sh) => {
          let ckey = cell.key()
          let reg = match sh.cells.get(ckey) {
            Some(pair) => pair.1
            None => {
              let r = CellRegister::new()
              sh.cells[ckey] = (cell, r)
              r
            }
          }
          reg.insert_candidate(candidate)
          match reg.display_content() {
            Formula(ast) => self.dep_index.set_formula(ckey, cell.sheet, ast)
            _ => self.dep_index.remove_formula(ckey)
          }
          rec.undone = false
          Applied(tx_id~, detail="re-applied author cell contribution")
        }
        None => NotFound(tx_id~)
      }
    InsertAxis(sheet_id~, axis~, op_id_key~, count~) => {
      guard self.sheets.get(sheet_id) is Some(sh) else {
        return NotFound(tx_id~)
      }
      let tombs = sh.tombstones(axis)
      let tree = sh.axis_tree(axis)
      for off in 0..<count {
        let aid = AxisId::Insert(op_id=op_id_key, offset=off)
        let tk = aid.key()
        match tombs.get(tk) {
          Some(authors) => {
            let kept : Array[String] = []
            for a in authors {
              if a != author_id {
                kept.push(a)
              }
            }
            if kept.is_empty() {
              tombs.remove(tk)
              let _ = tree.set_id_hidden(aid, false)
            } else {
              tombs[tk] = kept
            }
          }
          None => ()
        }
      }
      rec.undone = false
      Applied(tx_id~, detail="restored author-inserted axis run")
    }
    DeleteAxis(sheet_id~, axis~, targets~) => {
      guard self.sheets.get(sheet_id) is Some(sh) else {
        return NotFound(tx_id~)
      }
      let tombs = sh.tombstones(axis)
      let tree = sh.axis_tree(axis)
      for t in targets {
        let tk = t.key()
        match tombs.get(tk) {
          Some(authors) =>
            if !authors.contains(author_id) {
              authors.push(author_id)
            }
          None => tombs[tk] = [author_id]
        }
        let _ = tree.set_id_hidden(t, true)
      }
      rec.undone = false
      Applied(tx_id~, detail="re-applied author tombstone(s)")
    }
  }
}

///|
/// Produces a deterministic canonical digest of the entire workbook state
/// (sheet order, names, axis segments, cell candidates/conflicts, formulas, styles).
pub fn XlsxCollabWorkbook::state_digest(self : XlsxCollabWorkbook) -> String {
  let sb = StringBuilder()
  for sid in self.sheet_order {
    let sh = self.sheets.get(sid).unwrap()
    sb.write_string("SHEET(")
    sb.write_string(sid)
    sb.write_char(',')
    sb.write_string(sh.meta.name)
    sb.write_string(")\nROWS:")
    for seg in sh.rows.segments_in_order() {
      sb.write_string(seg.id_start.key())
      sb.write_char('/')
      sb.write_string(seg.length.to_string())
      sb.write_string(if seg.hidden { "H;" } else { "V;" })
    }
    sb.write_string("\nCOLS:")
    for seg in sh.cols.segments_in_order() {
      sb.write_string(seg.id_start.key())
      sb.write_char('/')
      sb.write_string(seg.length.to_string())
      sb.write_string(if seg.hidden { "H;" } else { "V;" })
    }
    sb.write_string("\nCELLS:")
    let ckeys : Array[String] = []
    for k, _ in sh.cells {
      ckeys.push(k)
    }
    ckeys.sort()
    for ck in ckeys {
      let reg = sh.cells.get(ck).unwrap().1
      sb.write_string(ck)
      sb.write_char('=')
      sb.write_string(reg.display_content().canonical_key())
      sb.write_string(if reg.has_conflict() { "!" } else { "" })
      sb.write_char('[')
      let cids = reg.candidate_ids()
      for i in 0..<cids.length() {
        if i > 0 {
          sb.write_char(',')
        }
        sb.write_string(cids[i])
      }
      sb.write_string("];")
    }
    sb.write_string("\nSTYLES:")
    let skeys : Array[String] = []
    for k, _ in sh.styles {
      skeys.push(k)
    }
    skeys.sort()
    for sk in skeys {
      let sm = sh.styles.get(sk).unwrap().1
      sb.write_string(sk)
      sb.write_char(':')
      sb.write_string(sm.canonical_digest())
      sb.write_char(';')
    }
    sb.write_char('\n')
  }
  sb.to_string()
}
