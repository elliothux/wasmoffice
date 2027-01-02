///|
/// Atomic table structural editing operations (`insert_table_row`,
/// `delete_table_row`, `insert_table_col`, `delete_table_col`) preserving
/// `<w:tblGrid>`, `<w:gridSpan>`, `<w:vMerge>`, `<w:tblHeader>`, and adjacent
/// body paragraphs while keeping `DocLayoutSnapshot` synchronized.

///|
fn replace_table_in_array(
  tables : ReadOnlyArray[@model.TableModel],
  updated : @model.TableModel,
) -> ReadOnlyArray[@model.TableModel] {
  let out : Array[@model.TableModel] = Array(capacity=tables.length())
  for tbl in tables {
    if tbl.id == updated.id {
      out.push(updated)
    } else {
      out.push(tbl)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn update_snapshot_table(
  snap : @model.DocLayoutSnapshot?,
  updated : @model.TableModel,
) -> @model.DocLayoutSnapshot? {
  match snap {
    None => None
    Some(s) => {
      let meta = updated.to_layout_meta()
      let blocks : Array[@model.DocBodyBlock] = Array(
        capacity=s.body_blocks.length(),
      )
      for blk in s.body_blocks {
        match blk {
          @model.TableBlock(existing) if existing.id == updated.id =>
            blocks.push(@model.TableBlock(meta))
          _ => blocks.push(blk)
        }
      }
      Some({ ..s, body_blocks: ReadOnlyArray::from_array(blocks), })
    }
  }
}

///|
fn cell_text_from_state(
  state : @model.DocumentState,
  para_ids : ReadOnlyArray[@base.NodeId],
) -> String {
  let buf = StringBuilder()
  let mut first = true
  for pid in para_ids {
    if state.paragraph_by_id(pid) is Some(p) {
      if !first {
        buf.write_char('\n')
      }
      buf.write_string(p.text)
      first = false
    }
  }
  buf.to_string()
}

///|
fn sync_table_cell_text_in_state(
  state : @model.DocumentState,
  changed_para_id : @base.NodeId,
  next_content_rev : @base.ContentRevision,
) -> @model.DocumentState {
  let tables = state.tables()
  if tables.is_empty() {
    return state
  }
  for tbl in tables {
    let mut found = false
    for row in tbl.rows {
      for cell in row.cells {
        for cpid in cell.paragraph_ids {
          if cpid == changed_para_id {
            found = true
            break
          }
        }
        if found {
          break
        }
      }
      if found {
        break
      }
    }
    if !found {
      continue
    }
    let next_rows : Array[@model.TableRowModel] = Array(
      capacity=tbl.rows.length(),
    )
    for row in tbl.rows {
      let next_cells : Array[@model.TableCellModel] = Array(
        capacity=row.cells.length(),
      )
      for cell in row.cells {
        let mut touches = false
        for cpid in cell.paragraph_ids {
          if cpid == changed_para_id {
            touches = true
            break
          }
        }
        if touches {
          next_cells.push(
            @model.TableCellModel::new(
              grid_span=cell.grid_span,
              v_merge=cell.v_merge,
              paragraph_ids=cell.paragraph_ids,
              text=cell_text_from_state(state, cell.paragraph_ids),
              xml_node_id=cell.xml_node_id,
              template_tc_xml_node_id=cell.template_tc_xml_node_id,
              width_delta_twips=cell.width_delta_twips,
            ),
          )
        } else {
          next_cells.push(cell)
        }
      }
      next_rows.push({
        is_header: row.is_header,
        cells: ReadOnlyArray::from_array(next_cells),
        xml_node_id: row.xml_node_id,
      })
    }
    let updated_tbl : @model.TableModel = {
      ..tbl,
      rows: ReadOnlyArray::from_array(next_rows),
      revision: next_content_rev.value() + 1UL,
    }
    let next_tables = replace_table_in_array(tables, updated_tbl)
    let next_snap = update_snapshot_table(state.layout_snapshot(), updated_tbl)
    return state.with_tables(next_tables, next_snap)
  }
  state
}

///|
fn sync_table_after_para_merge(
  state : @model.DocumentState,
  kept_para_id : @base.NodeId,
  removed_ids : Map[UInt64, Bool],
  next_content_rev : @base.ContentRevision,
) -> @model.DocumentState {
  let tables = state.tables()
  if tables.is_empty() {
    return state
  }
  for tbl in tables {
    let mut found = false
    for row in tbl.rows {
      for cell in row.cells {
        for cpid in cell.paragraph_ids {
          if cpid == kept_para_id || removed_ids.contains(cpid.value()) {
            found = true
            break
          }
        }
        if found {
          break
        }
      }
      if found {
        break
      }
    }
    if !found {
      continue
    }
    let next_rows : Array[@model.TableRowModel] = Array(
      capacity=tbl.rows.length(),
    )
    for row in tbl.rows {
      let next_cells : Array[@model.TableCellModel] = Array(
        capacity=row.cells.length(),
      )
      for cell in row.cells {
        let kept_pids : Array[@base.NodeId] = []
        let mut cell_changed = false
        for cpid in cell.paragraph_ids {
          if removed_ids.contains(cpid.value()) {
            cell_changed = true
          } else {
            if cpid == kept_para_id {
              cell_changed = true
            }
            kept_pids.push(cpid)
          }
        }
        if cell_changed {
          let ro_pids = ReadOnlyArray::from_array(kept_pids)
          next_cells.push(
            @model.TableCellModel::new(
              grid_span=cell.grid_span,
              v_merge=cell.v_merge,
              paragraph_ids=ro_pids,
              text=cell_text_from_state(state, ro_pids),
              xml_node_id=cell.xml_node_id,
              template_tc_xml_node_id=cell.template_tc_xml_node_id,
              width_delta_twips=cell.width_delta_twips,
            ),
          )
        } else {
          next_cells.push(cell)
        }
      }
      next_rows.push({
        is_header: row.is_header,
        cells: ReadOnlyArray::from_array(next_cells),
        xml_node_id: row.xml_node_id,
      })
    }
    let updated_tbl : @model.TableModel = {
      ..tbl,
      rows: ReadOnlyArray::from_array(next_rows),
      revision: next_content_rev.value() + 1UL,
    }
    let next_tables = replace_table_in_array(tables, updated_tbl)
    let next_snap = update_snapshot_table(state.layout_snapshot(), updated_tbl)
    return state.with_tables(next_tables, next_snap)
  }
  state
}

///|
fn check_cell_paragraphs_deletable(
  state : @model.DocumentState,
  para_ids : ReadOnlyArray[@base.NodeId],
) -> Unit raise @base.CoreError {
  for pid in para_ids {
    if state.paragraph_by_id(pid) is Some(p) {
      if p.readonly_reason is Some(reason) {
        raise @base.UnsupportedConstruct(
          reason="table cell paragraph is read-only: \{reason}",
        )
      }
      for span in p.protected_spans {
        if span.kind == @model.PermissionRange {
          raise @base.UnsupportedConstruct(
            reason="table cell paragraph is locked by w:permStart '\{span.label}'",
          )
        }
      }
    }
  }
}

///|
fn row_vmerge_at_col(
  row : @model.TableRowModel,
  col : Int32,
) -> @model.TableVMerge {
  let mut g = 0
  for cell in row.cells {
    if col >= g && col < g + cell.grid_span {
      return cell.v_merge
    }
    g += cell.grid_span
  }
  @model.MergeNone
}

///|
fn first_para_rank_of_row(
  state : @model.DocumentState,
  row : @model.TableRowModel,
) -> Int32? {
  for cell in row.cells {
    for pid in cell.paragraph_ids {
      if state.locate_paragraph(pid) is Some(rank) {
        return Some(rank)
      }
    }
  }
  None
}

///|
fn last_para_rank_of_row(
  state : @model.DocumentState,
  row : @model.TableRowModel,
) -> Int32? {
  let mut last : Int32? = None
  for cell in row.cells {
    for pid in cell.paragraph_ids {
      if state.locate_paragraph(pid) is Some(rank) {
        last = Some(rank)
      }
    }
  }
  last
}

///|
fn find_row_insert_para_rank(
  state : @model.DocumentState,
  tbl : @model.TableModel,
  row_index : Int32,
) -> Int32 {
  for ri in row_index..<tbl.rows.length() {
    if first_para_rank_of_row(state, tbl.rows[ri]) is Some(rank) {
      return rank
    }
  }
  let mut ri = row_index - 1
  while ri >= 0 {
    if last_para_rank_of_row(state, tbl.rows[ri]) is Some(rank) {
      return rank + 1
    }
    ri -= 1
  }
  state.paragraph_count()
}

///|
fn make_empty_cell_para(
  id : @base.NodeId,
  content_rev : @base.ContentRevision,
) -> @model.Paragraph raise @base.CoreError {
  @model.Paragraph::new(id~, content_rev~, text="", dirty=true)
}

///|
fn remove_para_ids_from_seq(
  seq : @sequence.PersistentSeq[@model.Paragraph],
  ids : Array[@base.NodeId],
  dirty_paragraphs : @model.DirtyParaMap,
  dirty_count : Int32,
) -> (@sequence.PersistentSeq[@model.Paragraph], @model.DirtyParaMap, Int32) raise @base.CoreError {
  let mut cur_seq = seq
  let mut dp = dirty_paragraphs
  let mut dc = dirty_count
  for pid in ids {
    if cur_seq.locate_by_id(pid) is Some(rank) {
      let (next_seq, _) = cur_seq.delete_at(rank)
      cur_seq = next_seq
    }
    let (ndp, ndc) = @model.unmark_dirty_pair(dp, dc, pid)
    dp = ndp
    dc = ndc
  }
  (cur_seq, dp, dc)
}

///|
fn apply_insert_table_row_to_state(
  state : @model.DocumentState,
  table_id : @base.NodeId,
  row_index : Int32,
  next_content_rev : @base.ContentRevision,
  next_node_id_ref : Ref[UInt64],
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.table_by_id(table_id) is Some(tbl) else {
    raise @base.InvalidTarget(reason="table not found: \{table_id.value()}")
  }
  let row_count = tbl.rows.length()
  guard row_index >= 0 && row_index <= row_count else {
    raise @base.OutOfBounds(index=row_index, len=row_count + 1)
  }
  guard row_count > 0 else {
    raise @base.InvalidTarget(reason="table has no template rows")
  }
  let template_idx = if row_index > 0 { row_index - 1 } else { 0 }
  let template_row = tbl.rows[template_idx]
  let is_header = if row_index < row_count {
    tbl.rows[row_index].is_header
  } else {
    false
  }
  let mut next_id = next_node_id_ref.val
  let new_cells : Array[@model.TableCellModel] = []
  let new_para_ids : Array[@base.NodeId] = []
  let new_paras : Array[@model.Paragraph] = []
  let mut grid_col = 0
  for cell in template_row.cells {
    let v_merge = if row_index > 0 && row_index < row_count {
      if row_vmerge_at_col(tbl.rows[row_index], grid_col) ==
        @model.MergeContinue {
        @model.MergeContinue
      } else {
        @model.MergeNone
      }
    } else {
      @model.MergeNone
    }
    let pid = @base.NodeId::new(next_id)
    next_id += 1UL
    new_para_ids.push(pid)
    new_paras.push(make_empty_cell_para(pid, next_content_rev))
    let tmpl_tc = if cell.xml_node_id >= 0 {
      cell.xml_node_id
    } else {
      cell.template_tc_xml_node_id
    }
    new_cells.push(
      @model.TableCellModel::new(
        grid_span=cell.grid_span,
        v_merge~,
        paragraph_ids=ReadOnlyArray::from_array([pid]),
        text="",
        xml_node_id=-1,
        template_tc_xml_node_id=tmpl_tc,
        width_delta_twips=cell.width_delta_twips,
      ),
    )
    grid_col += cell.grid_span
  }
  next_node_id_ref.val = next_id
  let insert_rank = find_row_insert_para_rank(state, tbl, row_index)
  let mut next_seq = state.paragraphs()
  let (dp0, dc0) = state.dirty_state()
  let mut dp = dp0
  let mut dc = dc0
  for i in 0..<new_paras.length() {
    let p = new_paras[i]
    let entry = @sequence.SeqEntry::new(
      p.id,
      @base.NodeRev::new(next_content_rev.value() + 1UL),
      0,
      p,
    )
    next_seq = next_seq.insert_at(insert_rank + i, entry)
    let (ndp, ndc) = @model.mark_dirty_pair(dp, dc, p.id)
    dp = ndp
    dc = ndc
  }
  let next_rows : Array[@model.TableRowModel] = Array(capacity=row_count + 1)
  for ri in 0..<row_count {
    if ri == row_index {
      next_rows.push({
        is_header,
        cells: ReadOnlyArray::from_array(new_cells),
        xml_node_id: -1,
      })
    }
    next_rows.push(tbl.rows[ri])
  }
  if row_index == row_count {
    next_rows.push({
      is_header,
      cells: ReadOnlyArray::from_array(new_cells),
      xml_node_id: -1,
    })
  }
  let updated_tbl : @model.TableModel = {
    ..tbl,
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
  h.write_string("doc-insert-tbl-row-v1")
  h.write_u64(table_id.value())
  h.write_int(row_index)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
fn apply_delete_table_row_to_state(
  state : @model.DocumentState,
  table_id : @base.NodeId,
  row_index : Int32,
  next_content_rev : @base.ContentRevision,
) -> DocStepResult raise @base.CoreError {
  check_document_mutable(state)
  guard state.table_by_id(table_id) is Some(tbl) else {
    raise @base.InvalidTarget(reason="table not found: \{table_id.value()}")
  }
  let row_count = tbl.rows.length()
  guard row_index >= 0 && row_index < row_count else {
    raise @base.OutOfBounds(index=row_index, len=row_count)
  }
  guard row_count > 1 else {
    raise @base.UnsupportedConstruct(
      reason="cannot delete the last remaining row of a table",
    )
  }
  let target_row = tbl.rows[row_index]
  let removed_ids : Array[@base.NodeId] = []
  let removed_map : Map[UInt64, Bool] = Map([])
  let removed_comment_ids : Map[String, Bool] = Map([])
  let mut deleted_xml_ids = state.deleted_para_xml_ids()
  let restart_cols : Map[Int32, Bool] = Map([])
  let mut col_cursor = 0
  for cell in target_row.cells {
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
    if cell.v_merge == @model.MergeRestart {
      for g in col_cursor..<(col_cursor + cell.grid_span) {
        restart_cols[g] = true
      }
    }
    col_cursor += cell.grid_span
  }
  let next_rows : Array[@model.TableRowModel] = Array(capacity=row_count - 1)
  for ri in 0..<row_count {
    if ri == row_index {
      continue
    }
    if ri == row_index + 1 && !restart_cols.is_empty() {
      let row = tbl.rows[ri]
      let repaired : Array[@model.TableCellModel] = Array(
        capacity=row.cells.length(),
      )
      let mut g = 0
      for cell in row.cells {
        let mut promote = false
        if cell.v_merge == @model.MergeContinue {
          for c in g..<(g + cell.grid_span) {
            if restart_cols.contains(c) {
              promote = true
              break
            }
          }
        }
        repaired.push(
          if promote {
            @model.TableCellModel::new(
              grid_span=cell.grid_span,
              v_merge=@model.MergeRestart,
              paragraph_ids=cell.paragraph_ids,
              text=cell.text,
              xml_node_id=cell.xml_node_id,
              template_tc_xml_node_id=cell.template_tc_xml_node_id,
              width_delta_twips=cell.width_delta_twips,
            )
          } else {
            cell
          },
        )
        g += cell.grid_span
      }
      next_rows.push({
        is_header: row.is_header,
        cells: ReadOnlyArray::from_array(repaired),
        xml_node_id: row.xml_node_id,
      })
    } else {
      next_rows.push(tbl.rows[ri])
    }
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
  h.write_string("doc-delete-tbl-row-v1")
  h.write_u64(table_id.value())
  h.write_int(row_index)
  {
    next_state,
    normalized_text: "",
    delta_digest: h.finish(),
    mutates_content: true,
    bytes_delta: 0,
  }
}

///|
/// Atomically insert a table row at `row_index`, preserving `<w:tblGrid>`,
/// `<w:gridSpan>`, active `<w:vMerge>` groups, and repeating `<w:tblHeader/>`.
pub fn insert_table_row(
  session : DocumentSession,
  table_id : @base.NodeId,
  row_index : Int32,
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
      let step = apply_insert_table_row_to_state(
        state, table_id, row_index, next_content_rev, next_id_ref,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=InsertTableRow(table_id~, row_index~, id_start~),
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
/// Atomically delete table row `row_index`, repairing `<w:vMerge w:val="restart"/>`
/// when removing the top row of a vertical merge.
pub fn delete_table_row(
  session : DocumentSession,
  table_id : @base.NodeId,
  row_index : Int32,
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
      let step = apply_delete_table_row_to_state(
        state, table_id, row_index, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=DeleteTableRow(table_id~, row_index~),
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

///|
/// Atomically insert a grid column at `col_index` with width `width_twips`,
