///|
fn find_cell_insert_para_rank(
  state : @model.DocumentState,
  tbl : @model.TableModel,
  row_idx : Int32,
  cell_idx : Int32,
  extra_inserted : Int32,
) -> Int32 {
  let row = tbl.rows[row_idx]
  for ci in cell_idx..<row.cells.length() {
    for pid in row.cells[ci].paragraph_ids {
      if state.locate_paragraph(pid) is Some(rank) {
        return rank + extra_inserted
      }
    }
  }
  let mut ci = cell_idx - 1
  while ci >= 0 {
    let pids = row.cells[ci].paragraph_ids
    let mut pi = pids.length() - 1
    while pi >= 0 {
      if state.locate_paragraph(pids[pi]) is Some(rank) {
        return rank + 1 + extra_inserted
      }
      pi -= 1
    }
    ci -= 1
  }
  find_row_insert_para_rank(state, tbl, row_idx) + extra_inserted
}

///|
fn apply_insert_table_col_to_state(
  state : @model.DocumentState,
  table_id : @base.NodeId,
  col_index : Int32,
  width_twips : Int32,
  next_content_rev : @base.ContentRevision,
  next_node_id_ref : Ref[UInt64],
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.table_by_id(table_id) is Some(tbl) else {
    raise @base.InvalidTarget(reason="table not found: \{table_id.value()}")
  }
  let col_count = tbl.grid_cols_twips.length()
  guard col_index >= 0 && col_index <= col_count else {
    raise @base.OutOfBounds(index=col_index, len=col_count + 1)
  }
  guard width_twips > 0 else {
    raise @base.InvalidTarget(
      reason="width_twips must be > 0, got \{width_twips}",
    )
  }
  let next_cols : Array[Int32] = Array(capacity=col_count + 1)
  for ci in 0..<col_count {
    if ci == col_index {
      next_cols.push(width_twips)
    }
    next_cols.push(tbl.grid_cols_twips[ci])
  }
  if col_index == col_count {
    next_cols.push(width_twips)
  }
  let mut next_id = next_node_id_ref.val
  let mut next_seq = state.paragraphs()
  let (dp0, dc0) = state.dirty_state()
  let mut dp = dp0
  let mut dc = dc0
  let new_para_ids : Array[@base.NodeId] = []
  let next_rows : Array[@model.TableRowModel] = Array(
    capacity=tbl.rows.length(),
  )
  let mut extra_inserted = 0
  for ri in 0..<tbl.rows.length() {
    let row = tbl.rows[ri]
    let next_cells : Array[@model.TableCellModel] = []
    let mut g = 0
    let mut inserted = false
    for ci in 0..<row.cells.length() {
      let cell = row.cells[ci]
      if !inserted && g == col_index {
        let pid = @base.NodeId::new(next_id)
        next_id += 1UL
        new_para_ids.push(pid)
        let p = make_empty_cell_para(pid, next_content_rev)
        let rank = find_cell_insert_para_rank(
          state, tbl, ri, ci, extra_inserted,
        )
        next_seq = next_seq.insert_at(
          rank,
          @sequence.SeqEntry::new(
            pid,
            @base.NodeRev::new(next_content_rev.value() + 1UL),
            0,
            p,
          ),
        )
        extra_inserted += 1
        let (ndp, ndc) = @model.mark_dirty_pair(dp, dc, pid)
        dp = ndp
        dc = ndc
        next_cells.push(
          @model.TableCellModel::new(
            grid_span=1,
            v_merge=@model.MergeNone,
            paragraph_ids=ReadOnlyArray::from_array([pid]),
            text="",
            xml_node_id=-1,
            template_tc_xml_node_id=-1,
            width_delta_twips=width_twips,
          ),
        )
        next_cells.push(cell)
        inserted = true
      } else if !inserted && g < col_index && col_index < g + cell.grid_span {
        next_cells.push(
          @model.TableCellModel::new(
            grid_span=cell.grid_span + 1,
            v_merge=cell.v_merge,
            paragraph_ids=cell.paragraph_ids,
            text=cell.text,
            xml_node_id=cell.xml_node_id,
            template_tc_xml_node_id=cell.template_tc_xml_node_id,
            width_delta_twips=cell.width_delta_twips + width_twips,
          ),
        )
        inserted = true
      } else {
        next_cells.push(cell)
      }
      g += cell.grid_span
    }
    if !inserted {
      let pid = @base.NodeId::new(next_id)
      next_id += 1UL
      new_para_ids.push(pid)
      let p = make_empty_cell_para(pid, next_content_rev)
      let rank = find_cell_insert_para_rank(
        state,
        tbl,
        ri,
        row.cells.length(),
        extra_inserted,
      )
      next_seq = next_seq.insert_at(
        rank,
        @sequence.SeqEntry::new(
          pid,
          @base.NodeRev::new(next_content_rev.value() + 1UL),
          0,
          p,
        ),
      )
      extra_inserted += 1
      let (ndp, ndc) = @model.mark_dirty_pair(dp, dc, pid)
      dp = ndp
      dc = ndc
      next_cells.push(
        @model.TableCellModel::new(
          grid_span=1,
          v_merge=@model.MergeNone,
          paragraph_ids=ReadOnlyArray::from_array([pid]),
          text="",
          xml_node_id=-1,
          template_tc_xml_node_id=-1,
          width_delta_twips=width_twips,
        ),
      )
    }
    next_rows.push({
      is_header: row.is_header,
      cells: ReadOnlyArray::from_array(next_cells),
      xml_node_id: row.xml_node_id,
    })
  }
  next_node_id_ref.val = next_id
  let updated_tbl : @model.TableModel = {
    ..tbl,
    grid_cols_twips: ReadOnlyArray::from_array(next_cols),
    rows: ReadOnlyArray::from_array(next_rows),
    revision: next_content_rev.value() + 1UL,
    struct_dirty: true,
  }
  let next_tables = replace_table_in_array(state.tables(), updated_tbl)
  let next_snap = update_snapshot_table(state.layout_snapshot(), updated_tbl)
  let ro_new_ids = ReadOnlyArray::from_array(new_para_ids)
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ro_new_ids,
    dirty_paragraphs=dp,
    dirty_count=dc,
    layout_snapshot=next_snap,
    tables=next_tables,
    has_structural_edits=true,
  )
  let h = DigestHasher::new()
  h.write_string("doc-insert-tbl-col-v1")
  h.write_u64(table_id.value())
  h.write_int(col_index)
  h.write_int(width_twips)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
fn apply_delete_table_col_to_state(
  state : @model.DocumentState,
  table_id : @base.NodeId,
  col_index : Int32,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.table_by_id(table_id) is Some(tbl) else {
    raise @base.InvalidTarget(reason="table not found: \{table_id.value()}")
  }
  let col_count = tbl.grid_cols_twips.length()
  guard col_index >= 0 && col_index < col_count else {
    raise @base.OutOfBounds(index=col_index, len=col_count)
  }
  guard col_count > 1 else {
    raise @base.UnsupportedConstruct(
      reason="cannot delete the last remaining column of a table",
    )
  }
  let next_cols : Array[Int32] = Array(capacity=col_count - 1)
  for ci in 0..<col_count {
    if ci != col_index {
      next_cols.push(tbl.grid_cols_twips[ci])
    }
  }
  let removed_width = tbl.grid_cols_twips[col_index]
  let removed_ids : Array[@base.NodeId] = []
  let removed_map : Map[UInt64, Bool] = Map([])
  let removed_comment_ids : Map[String, Bool] = Map([])
  let mut deleted_xml_ids = state.deleted_para_xml_ids()
  let next_rows : Array[@model.TableRowModel] = Array(
    capacity=tbl.rows.length(),
  )
  for row in tbl.rows {
    let next_cells : Array[@model.TableCellModel] = []
    let mut g = 0
    for cell in row.cells {
      if g <= col_index && col_index < g + cell.grid_span {
        if cell.grid_span > 1 {
          next_cells.push(
            @model.TableCellModel::new(
              grid_span=cell.grid_span - 1,
              v_merge=cell.v_merge,
              paragraph_ids=cell.paragraph_ids,
              text=cell.text,
              xml_node_id=cell.xml_node_id,
              template_tc_xml_node_id=cell.template_tc_xml_node_id,
              width_delta_twips=cell.width_delta_twips - removed_width,
            ),
          )
        } else {
          check_cell_paragraphs_deletable(state, cell.paragraph_ids)
          for pid in cell.paragraph_ids {
            removed_ids.push(pid)
            removed_map[pid.value()] = true
            if state.paragraph_by_id(pid) is Some(rp) {
              if rp.xml_node_id >= 0 {
                deleted_xml_ids = deleted_xml_ids.insert(rp.xml_node_id, true)
              }
              for a in rp.anchors {
                collect_comment_id_from_anchor(a, removed_comment_ids)
              }
            }
          }
        }
      } else {
        next_cells.push(cell)
      }
      g += cell.grid_span
    }
    next_rows.push({
      is_header: row.is_header,
      cells: ReadOnlyArray::from_array(next_cells),
      xml_node_id: row.xml_node_id,
    })
  }
  let (dp0, dc0) = state.dirty_state()
  let (next_seq, dp, dc) = remove_para_ids_from_seq(
    state.paragraphs(),
    removed_ids,
    dp0,
    dc0,
  )
  let next_revs : Array[@model.RevisionModel] = []
  for rev in state.revisions() {
    if !removed_map.contains(rev.paragraph_id.value()) {
      next_revs.push(rev)
    }
  }
  let (next_added_comments, next_deleted_comment_ids) = prune_orphaned_comments(
    state, next_seq, removed_comment_ids,
  )
  let updated_tbl : @model.TableModel = {
    ..tbl,
    grid_cols_twips: ReadOnlyArray::from_array(next_cols),
    rows: ReadOnlyArray::from_array(next_rows),
    revision: next_content_rev.value() + 1UL,
    struct_dirty: true,
  }
  let next_tables = replace_table_in_array(state.tables(), updated_tbl)
  let next_snap = update_snapshot_table(
    remove_paras_from_snapshot(state.layout_snapshot(), removed_map),
    updated_tbl,
  )
  let next_state = state.with_structural_transition(
    paragraphs=next_seq,
    content_rev=next_content_rev,
    last_changed_paragraph_ids=ReadOnlyArray::from_array([]),
    dirty_paragraphs=dp,
    dirty_count=dc,
    layout_snapshot=next_snap,
    tables=next_tables,
    revisions=ReadOnlyArray::from_array(next_revs),
    added_comments=next_added_comments,
    deleted_comment_ids=next_deleted_comment_ids,
    deleted_para_xml_ids=deleted_xml_ids,
    has_structural_edits=true,
  )
  let h = DigestHasher::new()
  h.write_string("doc-delete-tbl-col-v1")
  h.write_u64(table_id.value())
  h.write_int(col_index)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
/// extending `<w:gridSpan>` when inserting inside a horizontal merge.
pub fn insert_table_col(
  session : DocumentSession,
  table_id : @base.NodeId,
  col_index : Int32,
  width_twips~ : Int32 = 1440,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let id_start = session.next_node_id
  let next_id_ref = Ref(id_start)
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_insert_table_col_to_state(
        state, table_id, col_index, width_twips, next_content_rev, next_id_ref,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=InsertTableCol(table_id~, col_index~, width_twips~, id_start~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.next_node_id = next_id_ref.val
  session.last_changed_ids = outcome
    .snapshot()
    .state()
    .last_changed_paragraph_ids()
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}

///|
/// Atomically delete grid column `col_index`, shrinking `<w:gridSpan>` on
/// horizontally merged cells and dropping single-column cells.
pub fn delete_table_col(
  session : DocumentSession,
  table_id : @base.NodeId,
  col_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.DocumentState raise @base.CoreError {
  let outcome = session.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_delete_table_col_to_state(
        state, table_id, col_index, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=DeleteTableCol(table_id~, col_index~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=true,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  session.last_changed_ids = ReadOnlyArray::from_array([])
  session.last_layout_change = FullResync
  outcome.snapshot().state()
}
