///|
/// P58.8A product capability methods on `DocxSession`: cross-paragraph editing,
/// paragraph style/list/run formatting, table structural editing, comments,
/// bookmarks, tracked revisions, atomic batches, and live layout snapshots.

///|
/// Atomically replace text across `[start_para_id:start_offset, end_para_id:end_offset)`,
/// merging surviving paragraphs and relocating surviving anchors.
pub fn DocxSession::replace_cross_paragraph_text(
  self : DocxSession,
  start_para_id : @base.NodeId,
  start_offset : Int32,
  end_para_id : @base.NodeId,
  end_offset : Int32,
  replacement : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.replace_cross_paragraph_text(
          self.editor,
          start_para_id,
          start_offset,
          end_para_id,
          end_offset,
          replacement,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.replace_cross_paragraph_text(
          self.editor,
          start_para_id,
          start_offset,
          end_para_id,
          end_offset,
          replacement,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically set, update, or remove `<w:pPr><w:pStyle w:val="..."/>` on `paragraph_id`.
pub fn DocxSession::set_paragraph_style(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  style_id : String?,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.set_paragraph_style(
          self.editor,
          paragraph_id,
          style_id,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.set_paragraph_style(
          self.editor,
          paragraph_id,
          style_id,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically set, update, or remove `<w:pPr><w:numPr>` list numbering on `paragraph_id`.
pub fn DocxSession::set_paragraph_list(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  num_id : Int32?,
  ilvl : Int32?,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.set_paragraph_list(
          self.editor,
          paragraph_id,
          num_id,
          ilvl,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.set_paragraph_list(
          self.editor,
          paragraph_id,
          num_id,
          ilvl,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically update bold, italic, and color formatting over `[start_offset, end_offset)`.
pub fn DocxSession::set_run_format(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  bold~ : Bool? = None,
  italic~ : Bool? = None,
  color_hex~ : String? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.set_run_format(
          self.editor,
          paragraph_id,
          start_offset,
          end_offset,
          bold~,
          italic~,
          color_hex~,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.set_run_format(
          self.editor,
          paragraph_id,
          start_offset,
          end_offset,
          bold~,
          italic~,
          color_hex~,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return all top-level tables in document order.
pub fn DocxSession::tables(
  self : DocxSession,
) -> ReadOnlyArray[@model.TableModel] raise @base.CoreError {
  self.ensure_open()
  self.editor.state().tables()
}

///|
/// Return the `TableModel` matching `table_id`.
pub fn DocxSession::table_info(
  self : DocxSession,
  table_id : @base.NodeId,
) -> @model.TableModel raise @base.CoreError {
  self.ensure_open()
  guard self.editor.state().table_by_id(table_id) is Some(tbl) else {
    raise @base.InvalidTarget(reason="table not found: \{table_id.value()}")
  }
  tbl
}

///|
/// Atomically insert a row at `row_index` in `table_id`.
pub fn DocxSession::insert_table_row(
  self : DocxSession,
  table_id : @base.NodeId,
  row_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.insert_table_row(
          self.editor,
          table_id,
          row_index,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.insert_table_row(
          self.editor,
          table_id,
          row_index,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically delete row `row_index` from `table_id`, repairing vertical merges.
pub fn DocxSession::delete_table_row(
  self : DocxSession,
  table_id : @base.NodeId,
  row_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.delete_table_row(
          self.editor,
          table_id,
          row_index,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.delete_table_row(
          self.editor,
          table_id,
          row_index,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically insert a column at `col_index` with `width_twips` in `table_id`.
pub fn DocxSession::insert_table_col(
  self : DocxSession,
  table_id : @base.NodeId,
  col_index : Int32,
  width_twips~ : Int32 = 1440,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.insert_table_col(
          self.editor,
          table_id,
          col_index,
          width_twips~,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.insert_table_col(
          self.editor,
          table_id,
          col_index,
          width_twips~,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically delete column `col_index` from `table_id`.
pub fn DocxSession::delete_table_col(
  self : DocxSession,
  table_id : @base.NodeId,
  col_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.delete_table_col(
          self.editor,
          table_id,
          col_index,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.delete_table_col(
          self.editor,
          table_id,
          col_index,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return all live comments, lazily reading `word/comments.xml` on demand.
pub fn DocxSession::comments(
  self : DocxSession,
) -> Array[@model.CommentModel] raise @base.CoreError {
  self.ensure_open()
  let state = self.editor.state()
  let deleted : Map[String, Bool] = Map([])
  for did in state.deleted_comment_ids() {
    deleted[did] = true
  }
  let out : Array[@model.CommentModel] = []
  let seen : Map[String, Bool] = Map([])
  for c in self.container.read_comments() {
    if !deleted.contains(c.id) {
      out.push(c)
      seen[c.id] = true
    }
  }
  for c in state.added_comments() {
    if !deleted.contains(c.id) && !seen.contains(c.id) {
      out.push(c)
      seen[c.id] = true
    }
  }
  out
}

///|
/// Atomically add a local comment anchored to `[start_offset, end_offset)` in `paragraph_id`.
/// Returns `(comment_id, version_id)`.
pub fn DocxSession::add_comment(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  author : String,
  text : String,
  date~ : String = "2027-01-01T00:00:00Z",
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (String, @base.VersionId) raise @base.CoreError {
  self.ensure_open()
  let id_floor = self.container.next_comment_id_floor()
  let (_, cid) = match budget {
    Some(b) =>
      @edit.add_comment(
        self.editor,
        paragraph_id,
        start_offset,
        end_offset,
        author,
        text,
        date~,
        id_floor~,
        permissions~,
        budget=b,
        cancel~,
      )
    None =>
      @edit.add_comment(
        self.editor,
        paragraph_id,
        start_offset,
        end_offset,
        author,
        text,
        date~,
        id_floor~,
        permissions~,
        cancel~,
      )
  }
  self.sync_coordinator()
  (cid, self.coordinator.current_version())
}

///|
/// Atomically delete comment `comment_id` and its range/reference anchors.
pub fn DocxSession::delete_comment(
  self : DocxSession,
  comment_id : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  let known = self.container.has_comment_id(comment_id)
  ignore(
    match budget {
      Some(b) =>
        @edit.delete_comment(
          self.editor,
          comment_id,
          known_comment_exists=known,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        @edit.delete_comment(
          self.editor,
          comment_id,
          known_comment_exists=known,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically add a bookmark spanning `[start_offset, end_offset)` in `paragraph_id`.
/// Returns `(bookmark_id, version_id)`.
pub fn DocxSession::add_bookmark(
  self : DocxSession,
  paragraph_id : @base.NodeId,
  start_offset : Int32,
  end_offset : Int32,
  name : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (String, @base.VersionId) raise @base.CoreError {
  self.ensure_open()
  let id_floor = self.container.next_bookmark_id_floor()
  let (_, bid) = match budget {
    Some(b) =>
      @edit.add_bookmark(
        self.editor,
        paragraph_id,
        start_offset,
        end_offset,
        name,
        id_floor~,
        permissions~,
        budget=b,
        cancel~,
      )
    None =>
      @edit.add_bookmark(
        self.editor,
        paragraph_id,
        start_offset,
        end_offset,
        name,
        id_floor~,
        permissions~,
        cancel~,
      )
  }
  self.sync_coordinator()
  (bid, self.coordinator.current_version())
}

///|
/// Return all pending tracked revisions in the document.
pub fn DocxSession::revisions(
  self : DocxSession,
) -> ReadOnlyArray[@model.RevisionModel] raise @base.CoreError {
  self.ensure_open()
  self.editor.state().revisions()
}

///|
/// Atomically accept tracked revision `rev_id`.
pub fn DocxSession::accept_revision(
  self : DocxSession,
  rev_id : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.accept_revision(
          self.editor,
          rev_id,
          permissions~,
          budget=b,
          cancel~,
        )
      None => @edit.accept_revision(self.editor, rev_id, permissions~, cancel~)
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically reject tracked revision `rev_id`.
pub fn DocxSession::reject_revision(
  self : DocxSession,
  rev_id : String,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        @edit.reject_revision(
          self.editor,
          rev_id,
          permissions~,
          budget=b,
          cancel~,
        )
      None => @edit.reject_revision(self.editor, rev_id, permissions~, cancel~)
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically apply a batch of `DocxBatchOp` edits, rolling back completely on
/// any error or cancellation.
pub fn DocxSession::apply_atomic_batch(
  self : DocxSession,
  ops : ReadOnlyArray[@edit.DocxBatchOp],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        self.editor.apply_atomic_batch(ops, permissions~, budget=b, cancel~)
      None => self.editor.apply_atomic_batch(ops, permissions~, cancel~)
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Return the current immutable `DocumentState` snapshot for pagination or inspection.
pub fn DocxSession::document_state(
  self : DocxSession,
) -> @model.DocumentState raise @base.CoreError {
  self.ensure_open()
  self.editor.state()
}

///|
/// Return a `DocLayoutSnapshot` reflecting live table and paragraph mutations.
pub fn DocxSession::extract_layout_snapshot(
  self : DocxSession,
) -> @model.DocLayoutSnapshot raise @base.CoreError {
  self.ensure_open()
  let state = self.editor.state()
  if !state.has_structural_edits() {
    return self.container.extract_full_layout_snapshot(state)
  }
  match state.layout_snapshot() {
    Some(live_snap) => live_snap
    None => self.container.extract_full_layout_snapshot(state)
  }
}
