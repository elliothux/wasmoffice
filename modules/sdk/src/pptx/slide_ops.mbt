///|
/// High-level P58.8C `PptxSession` APIs for slide lifecycle (multi-master add,
/// isolated duplicate, reorder, delete) and shape/picture/table editing.

///|
/// Return sorted `slideLayout` part paths available across all slide masters.
pub fn PptxSession::available_layouts(
  self : PptxSession,
) -> ReadOnlyArray[String] raise @base.CoreError {
  self.ensure_open()
  self.container.available_layouts()
}

///|
/// Return the resolved `slideLayout` part path for `slide_id`, loading lazily if needed.
pub fn PptxSession::slide_layout_part(
  self : PptxSession,
  slide_id : @base.NodeId,
) -> String? raise @base.CoreError {
  self.ensure_open()
  ignore(self.ensure_slide_loaded_by_id(slide_id))
  match self.editor.state().slide_by_id(slide_id) {
    Some(slot) => slot.layout_part
    None => None
  }
}

///|
/// Return the resolved `slideMaster` part path for `slide_id`, loading lazily if needed.
pub fn PptxSession::slide_master_part(
  self : PptxSession,
  slide_id : @base.NodeId,
) -> String? raise @base.CoreError {
  self.ensure_open()
  ignore(self.ensure_slide_loaded_by_id(slide_id))
  match self.editor.state().slide_by_id(slide_id) {
    Some(slot) => slot.master_part
    None => None
  }
}

///|
/// Atomically add a clean new slide referencing `layout_part` (or the deck default layout).
/// Returns the newly allocated slide `NodeId` (`>= 256`).
pub fn PptxSession::add_slide(
  self : PptxSession,
  layout_part~ : String? = None,
  insert_at~ : Int32? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.NodeId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  permissions.require(
    @base.Permission::EditStructure,
    detail="add_slide requires EditStructure permission",
  )
  let state = self.editor.state()
  if state.is_signed() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="OPC package is digitally signed",
    )
  }
  let prepared = self.container.prepare_add_slide(
    state,
    layout_part~,
    insert_at~,
    cancel~,
  )
  ignore(
    match budget {
      Some(b) =>
        self.editor.add_slide(
          prepared.insert_at,
          prepared.new_slot,
          prepared.part_overrides,
          prepared.content_types,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.add_slide(
          prepared.insert_at,
          prepared.new_slot,
          prepared.part_overrides,
          prepared.content_types,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  prepared.new_slot.slide_id
}

///|
/// Atomically duplicate `source_slide_id`, keeping media shared while deep-cloning
/// any embedded charts and workbooks so edits on the duplicate never mutate the source.
/// Honors `cancel` with zero mutation of slides, parts, or media refcounts.
pub fn PptxSession::duplicate_slide(
  self : PptxSession,
  source_slide_id : @base.NodeId,
  insert_at~ : Int32? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.NodeId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  permissions.require(
    @base.Permission::EditStructure,
    detail="duplicate_slide requires EditStructure permission",
  )
  let state = self.editor.state()
  if state.is_signed() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="OPC package is digitally signed",
    )
  }
  ignore(self.ensure_slide_loaded_by_id(source_slide_id))
  let prepared = self.container.prepare_duplicate_slide(
    self.editor.state(),
    source_slide_id,
    insert_at~,
    cancel~,
  )
  ignore(
    match budget {
      Some(b) =>
        self.editor.duplicate_slide(
          source_slide_id,
          prepared.insert_at,
          prepared.new_slot,
          prepared.part_overrides,
          prepared.content_types,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.duplicate_slide(
          source_slide_id,
          prepared.insert_at,
          prepared.new_slot,
          prepared.part_overrides,
          prepared.content_types,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  prepared.new_slot.slide_id
}

///|
/// Atomically reorder `slide_id` to 0-based `to_index`, preserving identities,
/// layouts, masters, themes, and relationships.
pub fn PptxSession::move_slide(
  self : PptxSession,
  slide_id : @base.NodeId,
  to_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  ignore(
    match budget {
      Some(b) =>
        self.editor.move_slide(
          slide_id,
          to_index,
          permissions~,
          budget=b,
          cancel~,
        )
      None => self.editor.move_slide(slide_id, to_index, permissions~, cancel~)
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically delete `slide_id`, removing exclusively-owned slide/notes/comments/chart/
/// embedding/media parts while preserving shared media, masters, layouts, and themes.
/// Rejects deleting the last remaining slide.
pub fn PptxSession::delete_slide(
  self : PptxSession,
  slide_id : @base.NodeId,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  permissions.require(
    @base.Permission::EditStructure,
    detail="delete_slide requires EditStructure permission",
  )
  let state = self.editor.state()
  if state.is_signed() {
    raise @base.PermissionDenied(
      permission=@base.Permission::EditContent,
      detail="OPC package is digitally signed",
    )
  }
  let prepared = self.container.prepare_delete_slide(state, slide_id, cancel~)
  ignore(
    match budget {
      Some(b) =>
        self.editor.delete_slide(
          slide_id,
          prepared.deleted_parts,
          prepared.media_external_refs,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.delete_slide(
          slide_id,
          prepared.deleted_parts,
          prepared.media_external_refs,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically move/resize `(slide_id, shape_id)` in EMU.
pub fn PptxSession::edit_shape_bounds(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  x_emu : Int64,
  y_emu : Int64,
  cx_emu : Int64,
  cy_emu : Int64,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  ignore(self.ensure_slide_loaded_by_id(slide_id))
  ignore(
    match budget {
      Some(b) =>
        self.editor.edit_shape_bounds(
          slide_id,
          shape_id,
          x_emu,
          y_emu,
          cx_emu,
          cy_emu,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.edit_shape_bounds(
          slide_id,
          shape_id,
          x_emu,
          y_emu,
          cx_emu,
          cy_emu,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically edit crop (`<a:srcRect>`) and opacity (`<a:alphaModFix>`) on picture
/// `(slide_id, shape_id)` without altering shared media bytes or relationships.
pub fn PptxSession::edit_picture_style(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  crop_l~ : Int32? = None,
  crop_t~ : Int32? = None,
  crop_r~ : Int32? = None,
  crop_b~ : Int32? = None,
  opacity_pct~ : Int32? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  ignore(self.ensure_slide_loaded_by_id(slide_id))
  ignore(
    match budget {
      Some(b) =>
        self.editor.edit_picture_style(
          slide_id,
          shape_id,
          crop_l~,
          crop_t~,
          crop_r~,
          crop_b~,
          opacity_pct~,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.edit_picture_style(
          slide_id,
          shape_id,
          crop_l~,
          crop_t~,
          crop_r~,
          crop_b~,
          opacity_pct~,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}

///|
/// Atomically replace paragraph text inside cell `(row_index, col_index)` of table
/// `(slide_id, shape_id)`, preserving cell/table formatting, borders, and unrelated shapes.
pub fn PptxSession::edit_table_cell_text(
  self : PptxSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  row_index : Int32,
  col_index : Int32,
  paragraphs : ReadOnlyArray[String],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget? : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @base.VersionId raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  ignore(self.ensure_slide_loaded_by_id(slide_id))
  ignore(
    match budget {
      Some(b) =>
        self.editor.edit_table_cell_text(
          slide_id,
          shape_id,
          row_index,
          col_index,
          paragraphs,
          permissions~,
          budget=b,
          cancel~,
        )
      None =>
        self.editor.edit_table_cell_text(
          slide_id,
          shape_id,
          row_index,
          col_index,
          paragraphs,
          permissions~,
          cancel~,
        )
    },
  )
  self.sync_coordinator()
  self.coordinator.current_version()
}
