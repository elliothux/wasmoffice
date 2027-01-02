///|
/// Transactional reducers and public `PresentationSession` methods for P58.8C:
/// slide add/duplicate/move/delete, shape bounds, picture crop/opacity, and table cell text.

///|
fn apply_add_or_duplicate_slide(
  state : @model.PresentationState,
  tag : String,
  insert_at : Int32,
  new_slot : @model.SlideSlot,
  part_overrides : ReadOnlyArray[(String, Bytes)],
  content_types : ReadOnlyArray[(String, String)],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  guard insert_at >= 0 && insert_at <= state.slide_count() else {
    raise @base.OutOfBounds(index=insert_at, len=state.slide_count())
  }
  let mut total_bytes = 0
  let h = DigestHasher::new()
  h.write_string(tag)
  h.write_int(insert_at)
  h.write_u64(new_slot.slide_id.value())
  h.write_string(new_slot.part_path)
  h.write_string(new_slot.rel_id)
  h.write_opt_string(new_slot.layout_part)
  h.write_opt_string(new_slot.master_part)
  h.write_int(part_overrides.length())
  let mut next_state = state.insert_slide_slot(
    insert_at,
    new_slot,
    content_rev=next_content_rev,
  )
  for pair in part_overrides {
    total_bytes = checked_add_bytes(total_bytes, pair.1.length(), budget)
    next_state = next_state.with_part_override(pair.0, pair.1)
    h.write_string(pair.0)
    h.write_bytes(pair.1)
  }
  h.write_int(content_types.length())
  for pair in content_types {
    next_state = next_state.with_part_content_type(pair.0, pair.1)
    h.write_string(pair.0)
    h.write_string(pair.1)
  }
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: total_bytes,
    changed_slide_ids: ReadOnlyArray::from_array([new_slot.slide_id]),
    mutates_content: true,
  }
}

///|
fn apply_move_slide(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  to_index : Int32,
  next_content_rev : @base.ContentRevision,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  let next_state = state.move_slide_slot(
    slide_id,
    to_index,
    content_rev=next_content_rev,
  )
  let h = DigestHasher::new()
  h.write_string("pptx-move-slide-v1")
  h.write_u64(slide_id.value())
  h.write_int(to_index)
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: 0,
    changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
    mutates_content: true,
  }
}

///|
fn apply_delete_slide(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  deleted_parts : ReadOnlyArray[String],
  media_external_refs : ReadOnlyArray[(String, Int32)],
  part_overrides : ReadOnlyArray[(String, Bytes)],
  removed_slide_rels : ReadOnlyArray[(@base.NodeId, ReadOnlyArray[String])],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  guard state.slide_count() > 1 else {
    raise @base.InvalidTarget(reason="cannot delete the last remaining slide")
  }
  let (without_slide, removed_slot) = state.remove_slide_slot(
    slide_id,
    content_rev=next_content_rev,
  )
  let mut next_state = without_slide
    .without_part_override(removed_slot.part_path)
    .with_deleted_part(removed_slot.part_path)
  let mut total_bytes = 0
  let h = DigestHasher::new()
  h.write_string("pptx-delete-slide-v1")
  h.write_u64(slide_id.value())
  h.write_int(deleted_parts.length())
  for part in deleted_parts {
    next_state = next_state.without_part_override(part).with_deleted_part(part)
    h.write_string(part)
  }
  h.write_int(part_overrides.length())
  for pair in part_overrides {
    total_bytes = checked_add_bytes(total_bytes, pair.1.length(), budget)
    next_state = next_state.with_part_override(pair.0, pair.1)
    h.write_string(pair.0)
    h.write_bytes(pair.1)
  }
  let changed_ids : Array[@base.NodeId] = [slide_id]
  let seen_changed : Map[UInt64, Bool] = Map([(slide_id.value(), true)])
  for entry in removed_slide_rels {
    if !seen_changed.contains(entry.0.value()) {
      seen_changed[entry.0.value()] = true
      changed_ids.push(entry.0)
    }
  }
  let changed_ro = ReadOnlyArray::from_array(changed_ids)
  h.write_int(removed_slide_rels.length())
  for entry in removed_slide_rels {
    let target_sid = entry.0
    let removed_ids = entry.1
    h.write_u64(target_sid.value())
    h.write_int(removed_ids.length())
    let drop_set : Map[String, Bool] = Map([])
    for rid in removed_ids {
      drop_set[rid] = true
      h.write_string(rid)
    }
    if !removed_ids.is_empty() {
      let (k_slot, k_data) = require_loaded_slide(next_state, target_sid)
      let next_rels : Array[@model.SlideRelEntry] = []
      for rel in k_data.rels {
        if !drop_set.contains(rel.id) {
          next_rels.push(rel)
        }
      }
      let next_non_pic : Array[String] = []
      for rid in k_data.non_pic_rel_ids {
        if !drop_set.contains(rid) {
          next_non_pic.push(rid)
        }
      }
      let updated_data = k_data.with_updates(
        shapes=k_data.shapes,
        rels=ReadOnlyArray::from_array(next_rels),
        non_pic_rel_ids=ReadOnlyArray::from_array(next_non_pic),
      )
      let updated_slot = k_slot.with_loaded(updated_data, dirty=k_slot.dirty)
      next_state = next_state.replace_slide_slot(
        updated_slot,
        content_rev=next_content_rev,
        last_changed_slide_ids=changed_ro,
      )
    }
  }
  h.write_int(media_external_refs.length())
  for entry in media_external_refs {
    let media_part = entry.0
    let ext_refs = if entry.1 < 0 { 0 } else { entry.1 }
    if ext_refs == 0 {
      let target_key = media_part.to_lower()
      let other_loaded_refs = count_loaded_other_slide_media_refs(
        state, slide_id, target_key,
      )
      if other_loaded_refs == 0 {
        next_state = next_state
          .without_part_override(media_part)
          .with_deleted_media(media_part)
      }
    }
    h.write_string(media_part)
    h.write_int(ext_refs)
  }
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: total_bytes,
    changed_slide_ids: changed_ro,
    mutates_content: true,
  }
}

///|
fn apply_set_shape_bounds(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  x_emu : Int64,
  y_emu : Int64,
  cx_emu : Int64,
  cy_emu : Int64,
  next_content_rev : @base.ContentRevision,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  let bounds = @model.ShapeBoundsEmu::new(
    x=x_emu,
    y=y_emu,
    cx=cx_emu,
    cy=cy_emu,
  )
  let (slot, data) = require_loaded_slide(state, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "resize or move")
  let next_shapes : Array[@model.ShapeModel] = Array(
    capacity=data.shapes.length(),
  )
  for shape in data.shapes {
    if shape.shape_id == shape_id {
      next_shapes.push(shape.with_bounds(bounds, dirty=true))
    } else {
      next_shapes.push(shape)
    }
  }
  let updated_data = data.with_updates(
    shapes=ReadOnlyArray::from_array(next_shapes),
  )
  let updated_slot = slot.with_loaded(updated_data, dirty=true)
  let next_state = state.replace_slide_slot(
    updated_slot,
    content_rev=next_content_rev,
  )
  let h = DigestHasher::new()
  h.write_string("pptx-set-shape-bounds-v1")
  h.write_u64(slide_id.value())
  h.write_u32(shape_id)
  h.write_u64(x_emu.reinterpret_as_uint64())
  h.write_u64(y_emu.reinterpret_as_uint64())
  h.write_u64(cx_emu.reinterpret_as_uint64())
  h.write_u64(cy_emu.reinterpret_as_uint64())
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: 0,
    changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
    mutates_content: true,
  }
}

///|
fn apply_set_picture_style(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  style : @model.PictureStyle,
  next_content_rev : @base.ContentRevision,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  let validated = @model.PictureStyle::new(
    crop_l=style.crop_l,
    crop_t=style.crop_t,
    crop_r=style.crop_r,
    crop_b=style.crop_b,
    opacity_pct=style.opacity_pct,
  )
  let (slot, data) = require_loaded_slide(state, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "style picture")
  guard target.kind is @model.Picture(..) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} on slide \{slide_id.value()} is not a picture",
    )
  }
  let next_shapes : Array[@model.ShapeModel] = Array(
    capacity=data.shapes.length(),
  )
  for shape in data.shapes {
    if shape.shape_id == shape_id {
      next_shapes.push(shape.with_picture_style(validated, dirty=true))
    } else {
      next_shapes.push(shape)
    }
  }
  let updated_data = data.with_updates(
    shapes=ReadOnlyArray::from_array(next_shapes),
  )
  let updated_slot = slot.with_loaded(updated_data, dirty=true)
  let next_state = state.replace_slide_slot(
    updated_slot,
    content_rev=next_content_rev,
  )
  let h = DigestHasher::new()
  h.write_string("pptx-set-picture-style-v1")
  h.write_u64(slide_id.value())
  h.write_u32(shape_id)
  h.write_picture_style(validated)
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: 0,
    changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
    mutates_content: true,
  }
}

///|
fn apply_set_table_cell_text(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  row_index : Int32,
  col_index : Int32,
  paragraphs : ReadOnlyArray[String],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  validate_paragraphs(paragraphs)
  let (slot, data) = require_loaded_slide(state, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "edit table cell")
  guard target.table is Some(tbl) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} on slide \{slide_id.value()} is not a table",
    )
  }
  let next_table = tbl.with_cell_paragraphs(row_index, col_index, paragraphs)
  let next_shapes : Array[@model.ShapeModel] = Array(
    capacity=data.shapes.length(),
  )
  for shape in data.shapes {
    if shape.shape_id == shape_id {
      next_shapes.push(shape.with_table(next_table, dirty=true))
    } else {
      next_shapes.push(shape)
    }
  }
  let updated_data = data.with_updates(
    shapes=ReadOnlyArray::from_array(next_shapes),
  )
  let updated_slot = slot.with_loaded(updated_data, dirty=true)
  let next_state = state.replace_slide_slot(
    updated_slot,
    content_rev=next_content_rev,
  )
  let h = DigestHasher::new()
  h.write_string("pptx-set-table-cell-text-v1")
  h.write_u64(slide_id.value())
  h.write_u32(shape_id)
  h.write_int(row_index)
  h.write_int(col_index)
  h.write_int(paragraphs.length())
  for p in paragraphs {
    h.write_string(p)
  }
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: paragraphs_bytes_delta(paragraphs, budget),
    changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
    mutates_content: true,
  }
}

///|
/// Atomically insert a new slide slot and its staged OPC parts.
pub fn PresentationSession::add_slide(
  self : PresentationSession,
  insert_at : Int32,
  new_slot : @model.SlideSlot,
  part_overrides : ReadOnlyArray[(String, Bytes)],
  content_types : ReadOnlyArray[(String, String)],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditStructure,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_add_or_duplicate_slide(
        state, "pptx-add-slide-v1", insert_at, new_slot, part_overrides, content_types,
        next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=AddSlide(insert_at~, new_slot~, part_overrides~, content_types~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=1,
        bytes_delta=step.bytes_delta,
        resources_delta=part_overrides.length(),
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([new_slot.slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically insert a duplicated slide slot and its cloned OPC parts (charts/embeddings).
pub fn PresentationSession::duplicate_slide(
  self : PresentationSession,
  source_slide_id : @base.NodeId,
  insert_at : Int32,
  new_slot : @model.SlideSlot,
  part_overrides : ReadOnlyArray[(String, Bytes)],
  content_types : ReadOnlyArray[(String, String)],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditStructure,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_add_or_duplicate_slide(
        state, "pptx-duplicate-slide-v1", insert_at, new_slot, part_overrides, content_types,
        next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=DuplicateSlide(
          source_slide_id~,
          insert_at~,
          new_slot~,
          part_overrides~,
          content_types~,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=1,
        bytes_delta=step.bytes_delta,
        resources_delta=part_overrides.length(),
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([new_slot.slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically reorder `slide_id` to 0-based `to_index`.
pub fn PresentationSession::move_slide(
  self : PresentationSession,
  slide_id : @base.NodeId,
  to_index : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  let cur = self.tx.state()
  permissions.require(
    @base.Permission::EditStructure,
    detail="move_slide requires EditStructure permission",
  )
  check_presentation_mutable(cur)
  guard cur.locate_slide(slide_id) is Some(from_index) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  guard to_index >= 0 && to_index < cur.slide_count() else {
    raise @base.OutOfBounds(index=to_index, len=cur.slide_count())
  }
  if from_index == to_index {
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return cur
  }
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditStructure,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_move_slide(state, slide_id, to_index, next_content_rev)
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=MoveSlide(slide_id~, to_index~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically delete `slide_id`, rejecting deletion of the last remaining slide.
/// Also stages any surviving-slide hyperlink rewrites (`part_overrides` and `removed_slide_rels`)
/// inside the same transaction so `save()` and `undo()` remain strictly atomic.
pub fn PresentationSession::delete_slide(
  self : PresentationSession,
  slide_id : @base.NodeId,
  deleted_parts : ReadOnlyArray[String],
  media_external_refs : ReadOnlyArray[(String, Int32)],
  part_overrides~ : ReadOnlyArray[(String, Bytes)] = ReadOnlyArray::from_array([]),
  removed_slide_rels~ : ReadOnlyArray[(@base.NodeId, ReadOnlyArray[String])] = ReadOnlyArray::from_array([],
  ),
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  let mut changed = ReadOnlyArray::from_array([slide_id])
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditStructure,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_delete_slide(
        state, slide_id, deleted_parts, media_external_refs, part_overrides, removed_slide_rels,
        next_content_rev, budget,
      )
      changed = step.changed_slide_ids
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=DeleteSlide(
          slide_id~,
          deleted_parts~,
          media_external_refs~,
          part_overrides~,
          removed_slide_rels~,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=part_overrides.length(),
      )
    },
  )
  self.last_changed_slide_ids = changed
  outcome.snapshot().state()
}

///|
/// Atomically update bounds of `(slide_id, shape_id)` in EMU.
pub fn PresentationSession::edit_shape_bounds(
  self : PresentationSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  x_emu : Int64,
  y_emu : Int64,
  cx_emu : Int64,
  cy_emu : Int64,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  let cur = self.tx.state()
  permissions.require(
    @base.Permission::EditContent,
    detail="edit_shape_bounds requires EditContent permission",
  )
  check_presentation_mutable(cur)
  let next_bounds = @model.ShapeBoundsEmu::new(
    x=x_emu,
    y=y_emu,
    cx=cx_emu,
    cy=cy_emu,
  )
  let (_, data) = require_loaded_slide(cur, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "resize or move")
  if target.bounds_emu == next_bounds {
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return cur
  }
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_shape_bounds(
        state, slide_id, shape_id, x_emu, y_emu, cx_emu, cy_emu, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetShapeBounds(
          slide_id~,
          shape_id~,
          x_emu~,
          y_emu~,
          cx_emu~,
          cy_emu~,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically update crop/opacity on picture `(slide_id, shape_id)`.
pub fn PresentationSession::edit_picture_style(
  self : PresentationSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  crop_l~ : Int32? = None,
  crop_t~ : Int32? = None,
  crop_r~ : Int32? = None,
  crop_b~ : Int32? = None,
  opacity_pct~ : Int32? = None,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  let cur = self.tx.state()
  permissions.require(
    @base.Permission::EditContent,
    detail="edit_picture_style requires EditContent permission",
  )
  check_presentation_mutable(cur)
  let (_, data) = require_loaded_slide(cur, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "style picture")
  guard target.kind is @model.Picture(..) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} on slide \{slide_id.value()} is not a picture",
    )
  }
  let base_style = target.picture_style.unwrap_or(
    @model.PictureStyle::default(),
  )
  let next_style = base_style.with_overrides(
    crop_l~,
    crop_t~,
    crop_r~,
    crop_b~,
    opacity_pct~,
  )
  if target.picture_style == Some(next_style) ||
    (
      target.picture_style is None &&
      next_style == @model.PictureStyle::default()
    ) {
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return cur
  }
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_picture_style(
        state, slide_id, shape_id, next_style, next_content_rev,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetPictureStyle(slide_id~, shape_id~, style=next_style),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([slide_id])
  outcome.snapshot().state()
}

///|
/// Atomically replace paragraph text inside cell `(row_index, col_index)` of table `(slide_id, shape_id)`.
pub fn PresentationSession::edit_table_cell_text(
  self : PresentationSession,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  row_index : Int32,
  col_index : Int32,
  paragraphs : ReadOnlyArray[String],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PresentationState raise @base.CoreError {
  cancel.check()
  let cur = self.tx.state()
  permissions.require(
    @base.Permission::EditContent,
    detail="edit_table_cell_text requires EditContent permission",
  )
  check_presentation_mutable(cur)
  validate_paragraphs(paragraphs)
  let (_, data) = require_loaded_slide(cur, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "edit table cell")
  guard target.table is Some(tbl) else {
    raise @base.InvalidTarget(
      reason="shape \{shape_id} on slide \{slide_id.value()} is not a table",
    )
  }
  guard row_index >= 0 && row_index < tbl.row_count() else {
    raise @base.OutOfBounds(index=row_index, len=tbl.row_count())
  }
  let row = tbl.rows[row_index]
  guard col_index >= 0 && col_index < row.cells.length() else {
    raise @base.OutOfBounds(index=col_index, len=row.cells.length())
  }
  if row.cells[col_index].paragraphs == paragraphs {
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return cur
  }
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_table_cell_text(
        state, slide_id, shape_id, row_index, col_index, paragraphs, next_content_rev,
        budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetTableCellText(
          slide_id~,
          shape_id~,
          row_index~,
          col_index~,
          paragraphs~,
        ),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=1,
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = ReadOnlyArray::from_array([slide_id])
  outcome.snapshot().state()
}
