///|
/// Step transition reducers, candidate rebase, atomic batch execution,
/// tamper-evident log export, and deterministic replay verification for `PresentationSession`.

///|
/// Atomic operation executed inside `PresentationSession::apply_atomic_batch`.
#derive(Debug, Eq)
pub(all) enum PresentationBatchOp {
  SetShapeText(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    paragraphs~ : ReadOnlyArray[String],
  )
  SetThemeColor(slot~ : String, r~ : Byte, g~ : Byte, b~ : Byte)
  DeleteShape(
    slide_id~ : @base.NodeId,
    shape_id~ : UInt32,
    other_media_ref_count~ : Int32?,
  )
}

///|
fn apply_set_shape_text(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  paragraphs : ReadOnlyArray[String],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  validate_paragraphs(paragraphs)
  let (slot, data) = require_loaded_slide(state, slide_id)
  let target = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(target, "edit")
  if target.is_smart_art() {
    raise @base.UnsupportedConstruct(
      reason="cannot safely rebuild SmartArt preview without diagram solver",
    )
  }
  let next_shapes : Array[@model.ShapeModel] = Array(
    capacity=data.shapes.length(),
  )
  for shape in data.shapes {
    if shape.shape_id == shape_id {
      next_shapes.push(shape.with_paragraphs(paragraphs, dirty=true))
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
  h.write_string("pptx-set-shape-text-v1")
  h.write_u64(slide_id.value())
  h.write_u32(shape_id)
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
fn apply_set_theme_color(
  state : @model.PresentationState,
  slot : String,
  r : Byte,
  g : Byte,
  b : Byte,
  next_content_rev : @base.ContentRevision,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  let canonical = validate_theme_slot(slot)
  let next_theme = state.theme().with_color(canonical, r, g, b)
  let next_state = state.with_theme(
    next_theme,
    content_rev=next_content_rev,
    theme_rev=state.theme_rev() + 1UL,
  )
  let h = DigestHasher::new()
  h.write_string("pptx-set-theme-color-v1")
  h.write_string(canonical)
  h.write_byte(r.to_uint64())
  h.write_byte(g.to_uint64())
  h.write_byte(b.to_uint64())
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: 0,
    changed_slide_ids: ReadOnlyArray::from_array([]),
    mutates_content: true,
  }
}

///|
fn count_rels_targeting(
  rels : ReadOnlyArray[@model.SlideRelEntry],
  target_key : String,
) -> Int32 {
  let mut count = 0
  for rel in rels {
    if !rel.external && rel.target_part.to_lower() == target_key {
      count += 1
    }
  }
  count
}

///|
fn count_loaded_other_slide_media_refs(
  state : @model.PresentationState,
  exclude_slide_id : @base.NodeId,
  target_key : String,
) -> Int32 {
  let mut count = 0
  for loaded_id in state.loaded_slide_ids() {
    if loaded_id == exclude_slide_id {
      continue
    }
    if state.slide_by_id(loaded_id) is Some(slot) && slot.loaded is Some(data) {
      count += count_rels_targeting(data.rels, target_key)
    }
  }
  count
}

///|
fn apply_delete_shape(
  state : @model.PresentationState,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  other_media_ref_count : Int32?,
  next_content_rev : @base.ContentRevision,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  let (slot, data) = require_loaded_slide(state, slide_id)
  let removed = require_unique_shape(data, slide_id, shape_id)
  check_shape_not_mce_fallback(removed, "delete")
  let remaining_shapes : Array[@model.ShapeModel] = Array(
    capacity=data.shapes.length() - 1,
  )
  for shape in data.shapes {
    if shape.shape_id != shape_id {
      remaining_shapes.push(shape)
    }
  }
  let mut next_rels = data.rels
  let mut next_media_targets = data.media_targets
  let mut media_to_delete : String? = None
  if removed.kind is @model.Picture(rel_id~, target_part~) {
    let target_key = target_part.to_lower()
    let mut local_rel_used = false
    for non_pic_rid in data.non_pic_rel_ids {
      if non_pic_rid == rel_id {
        local_rel_used = true
        break
      }
    }
    if !local_rel_used {
      for shape in remaining_shapes {
        match shape.kind {
          @model.Picture(rel_id=other_rel, ..)
          | @model.Chart(rel_id=other_rel, ..) =>
            if other_rel == rel_id {
              local_rel_used = true
              break
            }
          _ => ()
        }
      }
    }
    if !local_rel_used {
      let filtered_rels : Array[@model.SlideRelEntry] = []
      for rel in data.rels {
        if rel.id != rel_id {
          filtered_rels.push(rel)
        }
      }
      next_rels = ReadOnlyArray::from_array(filtered_rels)
    }
    let local_remaining_refs = count_rels_targeting(next_rels, target_key)
    if local_remaining_refs == 0 {
      let filtered_media : Array[String] = []
      for m in data.media_targets {
        if m.to_lower() != target_key {
          filtered_media.push(m)
        }
      }
      next_media_targets = ReadOnlyArray::from_array(filtered_media)
    }
    let other_loaded_refs = count_loaded_other_slide_media_refs(
      state, slide_id, target_key,
    )
    let external_refs = match other_media_ref_count {
      Some(n) => if n < 0 { 0 } else { n }
      None =>
        if state.has_unloaded_slides() {
          // Fail safe: never mark media deleted while unloaded slides remain unchecked.
          1
        } else {
          0
        }
    }
    if local_remaining_refs + other_loaded_refs + external_refs == 0 {
      media_to_delete = Some(target_part)
    }
  }
  let updated_data = data.with_updates(
    shapes=ReadOnlyArray::from_array(remaining_shapes),
    rels=next_rels,
    media_targets=next_media_targets,
  )
  let updated_slot = slot.with_loaded(updated_data, dirty=true)
  let mut next_state = state.replace_slide_slot(
    updated_slot,
    content_rev=next_content_rev,
  )
  if media_to_delete is Some(part) {
    next_state = next_state.with_deleted_media(part)
  }
  let h = DigestHasher::new()
  h.write_string("pptx-delete-shape-v1")
  h.write_u64(slide_id.value())
  h.write_u32(shape_id)
  match other_media_ref_count {
    Some(n) => {
      h.write_bool(true)
      h.write_int(n)
    }
    None => h.write_bool(false)
  }
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: 0,
    changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
    mutates_content: true,
  }
}

///|
fn apply_commit_embedded_chart_updates(
  state : @model.PresentationState,
  targets : ReadOnlyArray[EmbeddedChartTargetUpdate],
  embedded_xlsx_part : String,
  embedded_xlsx_bytes : Bytes,
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> StepResult raise @base.CoreError {
  check_presentation_mutable(state)
  guard !embedded_xlsx_part.is_empty() else {
    raise @base.InvalidTarget(reason="embedded_xlsx_part must not be empty")
  }
  guard !targets.is_empty() else {
    raise @base.InvalidTarget(
      reason="embedded chart update requires at least one target",
    )
  }
  let xlsx_key = embedded_xlsx_part.to_lower()
  let per_slide_updates : Map[
    UInt64,
    (@base.NodeId, Array[(UInt32, @model.ChartCacheData)]),
  ] = Map([])
  let slide_order : Array[UInt64] = []
  let seen_chart_parts : Map[String, (String, Bytes)] = Map([])
  let chart_part_order : Array[String] = []
  let seen_target_shapes : Map[String, Bool] = Map([])
  let mut total_bytes = embedded_xlsx_bytes.length()
  let h = DigestHasher::new()
  h.write_string("pptx-chart-updates-v1")
  h.write_string(embedded_xlsx_part)
  h.write_bytes(embedded_xlsx_bytes)
  h.write_int(targets.length())
  for entry in targets {
    let shape_key = "\{entry.slide_id.value()}:\{entry.shape_id}"
    guard !seen_target_shapes.contains(shape_key) else {
      raise @base.InvalidTarget(
        reason="duplicate chart target shape \{entry.shape_id} on slide \{entry.slide_id.value()}",
      )
    }
    seen_target_shapes[shape_key] = true
    let (_, data) = require_loaded_slide(state, entry.slide_id)
    let target = require_unique_shape(data, entry.slide_id, entry.shape_id)
    check_shape_not_mce_fallback(target, "edit chart")
    guard target.kind
      is @model.Chart(
        chart_part~,
        external_link~,
        embedded_xlsx_part=bound_xlsx,
        ..
      ) else {
      raise @base.InvalidTarget(
        reason="shape \{entry.shape_id} on slide \{entry.slide_id.value()} is not a chart",
      )
    }
    if external_link {
      raise @base.PermissionDenied(
        permission=@base.Permission::EditContent,
        detail="external chart workbook link is not authorized",
      )
    }
    if bound_xlsx is Some(existing_part) && existing_part.to_lower() != xlsx_key {
      raise @base.InvalidTarget(
        reason="embedded workbook mismatch: expected '\{existing_part}', got '\{embedded_xlsx_part}'",
      )
    }
    if chart_part.to_lower() != entry.chart_part.to_lower() {
      raise @base.InvalidTarget(
        reason="chart part mismatch: expected '\{chart_part}', got '\{entry.chart_part}'",
      )
    }
    let skey = entry.slide_id.value()
    match per_slide_updates.get(skey) {
      Some((_, list)) => list.push((entry.shape_id, entry.next_cache))
      None => {
        slide_order.push(skey)
        per_slide_updates[skey] = (
          entry.slide_id,
          [(entry.shape_id, entry.next_cache)],
        )
      }
    }
    let ckey = chart_part.to_lower()
    if !seen_chart_parts.contains(ckey) {
      seen_chart_parts[ckey] = (chart_part, entry.chart_xml_bytes)
      chart_part_order.push(ckey)
      total_bytes = checked_add_bytes(
        total_bytes,
        entry.chart_xml_bytes.length(),
        budget,
      )
    }
    h.write_u64(entry.slide_id.value())
    h.write_u32(entry.shape_id)
    h.write_string(chart_part)
    h.write_chart_cache(entry.next_cache)
    h.write_bytes(entry.chart_xml_bytes)
  }
  let updated_slots : Array[@model.SlideSlot] = Array(
    capacity=slide_order.length(),
  )
  let changed_ids : Array[@base.NodeId] = Array(capacity=slide_order.length())
  for skey in slide_order {
    let (slide_id, shape_edits) = per_slide_updates[skey]
    let (slot, data) = require_loaded_slide(state, slide_id)
    let edit_map : Map[UInt32, @model.ChartCacheData] = Map([])
    for pair in shape_edits {
      edit_map[pair.0] = pair.1
    }
    let next_shapes : Array[@model.ShapeModel] = Array(
      capacity=data.shapes.length(),
    )
    for shape in data.shapes {
      match edit_map.get(shape.shape_id) {
        Some(next_cache) =>
          next_shapes.push(shape.with_chart_cache(next_cache, dirty=true))
        None => next_shapes.push(shape)
      }
    }
    let updated_data = data.with_updates(
      shapes=ReadOnlyArray::from_array(next_shapes),
    )
    updated_slots.push(slot.with_loaded(updated_data, dirty=true))
    changed_ids.push(slide_id)
  }
  let chart_overrides : Array[(String, Bytes)] = Array(
    capacity=chart_part_order.length(),
  )
  for ckey in chart_part_order {
    chart_overrides.push(seen_chart_parts[ckey])
  }
  let next_state = state.with_embedded_chart_updates(
    ReadOnlyArray::from_array(updated_slots),
    ReadOnlyArray::from_array(chart_overrides),
    embedded_xlsx_part,
    embedded_xlsx_bytes,
    content_rev=next_content_rev,
  )
  {
    next_state,
    delta_digest: h.finish(),
    bytes_delta: total_bytes,
    changed_slide_ids: ReadOnlyArray::from_array(changed_ids),
    mutates_content: true,
  }
}

///|
fn apply_batch(
  state : @model.PresentationState,
  ops : ReadOnlyArray[PresentationBatchOp],
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> StepResult raise @base.CoreError {
  let mut cur = state
  let mut total_bytes = 0
  let changed : Array[@base.NodeId] = []
  let seen : Map[UInt64, Bool] = Map([])
  let h = DigestHasher::new()
  h.write_string("pptx-batch-v1")
  h.write_int(ops.length())
  for op in ops {
    let step = match op {
      SetShapeText(slide_id~, shape_id~, paragraphs~) =>
        apply_set_shape_text(
          cur, slide_id, shape_id, paragraphs, next_content_rev, budget,
        )
      SetThemeColor(slot~, r~, g~, b~) =>
        apply_set_theme_color(cur, slot, r, g, b, next_content_rev)
      DeleteShape(slide_id~, shape_id~, other_media_ref_count~) =>
        apply_delete_shape(
          cur, slide_id, shape_id, other_media_ref_count, next_content_rev,
        )
    }
    cur = step.next_state
    total_bytes = checked_add_bytes(total_bytes, step.bytes_delta, budget)
    h.write_string(step.delta_digest)
    for id in step.changed_slide_ids {
      if !seen.contains(id.value()) {
        seen[id.value()] = true
        changed.push(id)
      }
    }
  }
  {
    next_state: cur,
    delta_digest: h.finish(),
    bytes_delta: total_bytes,
    changed_slide_ids: ReadOnlyArray::from_array(changed),
    mutates_content: true,
  }
}

///|
fn apply_presentation_change(
  state : @model.PresentationState,
  change : PresentationChange,
  next_content_rev : @base.ContentRevision,
  budget : @base.Budget,
) -> (@model.PresentationState, String, Bool) raise @base.CoreError {
  let step = match change {
    SetShapeText(slide_id~, shape_id~, paragraphs~) =>
      apply_set_shape_text(
        state, slide_id, shape_id, paragraphs, next_content_rev, budget,
      )
    SetThemeColor(slot~, r~, g~, b~) =>
      apply_set_theme_color(state, slot, r, g, b, next_content_rev)
    DeleteShape(slide_id~, shape_id~, other_media_ref_count~) =>
      apply_delete_shape(
        state, slide_id, shape_id, other_media_ref_count, next_content_rev,
      )
    CommitEmbeddedChartUpdates(
      targets~,
      embedded_xlsx_part~,
      embedded_xlsx_bytes~,
    ) =>
      apply_commit_embedded_chart_updates(
        state, targets, embedded_xlsx_part, embedded_xlsx_bytes, next_content_rev,
        budget,
      )
    AddSlide(insert_at~, new_slot~, part_overrides~, content_types~) =>
      apply_add_or_duplicate_slide(
        state, "pptx-add-slide-v1", insert_at, new_slot, part_overrides, content_types,
        next_content_rev, budget,
      )
    DuplicateSlide(insert_at~, new_slot~, part_overrides~, content_types~, ..) =>
      apply_add_or_duplicate_slide(
        state, "pptx-duplicate-slide-v1", insert_at, new_slot, part_overrides, content_types,
        next_content_rev, budget,
      )
    MoveSlide(slide_id~, to_index~) =>
      apply_move_slide(state, slide_id, to_index, next_content_rev)
    DeleteSlide(
      slide_id~,
      deleted_parts~,
      media_external_refs~,
      part_overrides~,
      removed_slide_rels~,
    ) =>
      apply_delete_slide(
        state, slide_id, deleted_parts, media_external_refs, part_overrides, removed_slide_rels,
        next_content_rev, budget,
      )
    SetShapeBounds(slide_id~, shape_id~, x_emu~, y_emu~, cx_emu~, cy_emu~) =>
      apply_set_shape_bounds(
        state, slide_id, shape_id, x_emu, y_emu, cx_emu, cy_emu, next_content_rev,
      )
    SetPictureStyle(slide_id~, shape_id~, style~) =>
      apply_set_picture_style(
        state, slide_id, shape_id, style, next_content_rev,
      )
    SetTableCellText(slide_id~, shape_id~, row_index~, col_index~, paragraphs~) =>
      apply_set_table_cell_text(
        state, slide_id, shape_id, row_index, col_index, paragraphs, next_content_rev,
        budget,
      )
    Batch(ops~) => apply_batch(state, ops, next_content_rev, budget)
  }
  (step.next_state, step.delta_digest, step.mutates_content)
}

///|
fn compute_change_op_digest(change : PresentationChange) -> UInt64 {
  let h = DigestHasher::new()
  match change {
    SetShapeText(slide_id~, shape_id~, paragraphs~) => {
      h.write_int(1)
      h.write_u64(slide_id.value())
      h.write_u32(shape_id)
      h.write_int(paragraphs.length())
      for p in paragraphs {
        h.write_string(p)
      }
    }
    SetThemeColor(slot~, r~, g~, b~) => {
      h.write_int(2)
      h.write_string(slot)
      h.write_byte(r.to_uint64())
      h.write_byte(g.to_uint64())
      h.write_byte(b.to_uint64())
    }
    DeleteShape(slide_id~, shape_id~, other_media_ref_count~) => {
      h.write_int(3)
      h.write_u64(slide_id.value())
      h.write_u32(shape_id)
      match other_media_ref_count {
        Some(n) => {
          h.write_bool(true)
          h.write_int(n)
        }
        None => h.write_bool(false)
      }
    }
    CommitEmbeddedChartUpdates(
      targets~,
      embedded_xlsx_part~,
      embedded_xlsx_bytes~,
    ) => {
      h.write_int(4)
      h.write_string(embedded_xlsx_part)
      h.write_bytes(embedded_xlsx_bytes)
      h.write_int(targets.length())
      for entry in targets {
        h.write_u64(entry.slide_id.value())
        h.write_u32(entry.shape_id)
        h.write_string(entry.chart_part)
        h.write_chart_cache(entry.next_cache)
        h.write_bytes(entry.chart_xml_bytes)
      }
    }
    AddSlide(insert_at~, new_slot~, part_overrides~, content_types~) => {
      h.write_int(6)
      h.write_int(insert_at)
      h.write_u64(new_slot.slide_id.value())
      h.write_string(new_slot.part_path)
      h.write_string(new_slot.rel_id)
      h.write_opt_string(new_slot.layout_part)
      h.write_opt_string(new_slot.master_part)
      h.write_int(part_overrides.length())
      for p in part_overrides {
        h.write_string(p.0)
        h.write_bytes(p.1)
      }
      h.write_int(content_types.length())
      for ct in content_types {
        h.write_string(ct.0)
        h.write_string(ct.1)
      }
    }
    DuplicateSlide(
      source_slide_id~,
      insert_at~,
      new_slot~,
      part_overrides~,
      content_types~,
    ) => {
      h.write_int(7)
      h.write_u64(source_slide_id.value())
      h.write_int(insert_at)
      h.write_u64(new_slot.slide_id.value())
      h.write_string(new_slot.part_path)
      h.write_string(new_slot.rel_id)
      h.write_opt_string(new_slot.layout_part)
      h.write_opt_string(new_slot.master_part)
      h.write_int(part_overrides.length())
      for p in part_overrides {
        h.write_string(p.0)
        h.write_bytes(p.1)
      }
      h.write_int(content_types.length())
      for ct in content_types {
        h.write_string(ct.0)
        h.write_string(ct.1)
      }
    }
    MoveSlide(slide_id~, to_index~) => {
      h.write_int(8)
      h.write_u64(slide_id.value())
      h.write_int(to_index)
    }
    DeleteSlide(
      slide_id~,
      deleted_parts~,
      media_external_refs~,
      part_overrides~,
      removed_slide_rels~,
    ) => {
      h.write_int(9)
      h.write_u64(slide_id.value())
      h.write_int(deleted_parts.length())
      for p in deleted_parts {
        h.write_string(p)
      }
      h.write_int(part_overrides.length())
      for pair in part_overrides {
        h.write_string(pair.0)
        h.write_bytes(pair.1)
      }
      h.write_int(removed_slide_rels.length())
      for entry in removed_slide_rels {
        h.write_u64(entry.0.value())
        h.write_int(entry.1.length())
        for rid in entry.1 {
          h.write_string(rid)
        }
      }
      h.write_int(media_external_refs.length())
      for e in media_external_refs {
        h.write_string(e.0)
        h.write_int(e.1)
      }
    }
    SetShapeBounds(slide_id~, shape_id~, x_emu~, y_emu~, cx_emu~, cy_emu~) => {
      h.write_int(10)
      h.write_u64(slide_id.value())
      h.write_u32(shape_id)
      h.write_u64(x_emu.reinterpret_as_uint64())
      h.write_u64(y_emu.reinterpret_as_uint64())
      h.write_u64(cx_emu.reinterpret_as_uint64())
      h.write_u64(cy_emu.reinterpret_as_uint64())
    }
    SetPictureStyle(slide_id~, shape_id~, style~) => {
      h.write_int(11)
      h.write_u64(slide_id.value())
      h.write_u32(shape_id)
      h.write_picture_style(style)
    }
    SetTableCellText(slide_id~, shape_id~, row_index~, col_index~, paragraphs~) => {
      h.write_int(12)
      h.write_u64(slide_id.value())
      h.write_u32(shape_id)
      h.write_int(row_index)
      h.write_int(col_index)
      h.write_int(paragraphs.length())
      for p in paragraphs {
        h.write_string(p)
      }
    }
    Batch(ops~) => {
      h.write_int(5)
      h.write_int(ops.length())
      for op in ops {
        match op {
          SetShapeText(slide_id~, shape_id~, paragraphs~) => {
            h.write_int(1)
            h.write_u64(slide_id.value())
            h.write_u32(shape_id)
            h.write_int(paragraphs.length())
            for p in paragraphs {
              h.write_string(p)
            }
          }
          SetThemeColor(slot~, r~, g~, b~) => {
            h.write_int(2)
            h.write_string(slot)
            h.write_byte(r.to_uint64())
            h.write_byte(g.to_uint64())
            h.write_byte(b.to_uint64())
          }
          DeleteShape(slide_id~, shape_id~, other_media_ref_count~) => {
            h.write_int(3)
            h.write_u64(slide_id.value())
            h.write_u32(shape_id)
            match other_media_ref_count {
              Some(n) => {
                h.write_bool(true)
                h.write_int(n)
              }
              None => h.write_bool(false)
            }
          }
        }
      }
    }
  }
  h.h1
}

///|
fn change_touches_shape(
  change : PresentationChange,
  target_slide : @base.NodeId,
  target_shape : UInt32,
) -> Bool {
  match change {
    SetShapeText(slide_id~, shape_id~, ..)
    | DeleteShape(slide_id~, shape_id~, ..)
    | SetShapeBounds(slide_id~, shape_id~, ..)
    | SetPictureStyle(slide_id~, shape_id~, ..)
    | SetTableCellText(slide_id~, shape_id~, ..) =>
      slide_id == target_slide && shape_id == target_shape
    DeleteSlide(slide_id~, ..) => slide_id == target_slide
    AddSlide(..) | DuplicateSlide(..) | MoveSlide(..) | SetThemeColor(..) =>
      false
    CommitEmbeddedChartUpdates(targets~, ..) => {
      for entry in targets {
        if entry.slide_id == target_slide && entry.shape_id == target_shape {
          return true
        }
      }
      false
    }
    Batch(ops~) => {
      for op in ops {
        match op {
          SetShapeText(slide_id~, shape_id~, ..)
          | DeleteShape(slide_id~, shape_id~, ..) =>
            if slide_id == target_slide && shape_id == target_shape {
              return true
            }
          SetThemeColor(..) => ()
        }
      }
      false
    }
  }
}

///|
/// Optimistically apply a candidate shape text edit relative to `expected_base`.
/// Rebases cleanly only if no intervening commit touched `(slide_id, shape_id)`.
pub fn PresentationSession::apply_candidate_shape_text(
  self : PresentationSession,
  expected_base~ : @transaction.StateIdentity,
  slide_id : @base.NodeId,
  shape_id : UInt32,
  paragraphs : ReadOnlyArray[String],
  expected_base_version? : @base.VersionId,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> (@transaction.StateIdentity, Bool) raise @base.CoreError {
  let (outcome, rebased) = self.tx.commit_candidate(
    expected_base~,
    expected_base_version?,
    can_rebase=intervening => {
      for ch in intervening {
        if change_touches_shape(ch, slide_id, shape_id) {
          return false
        }
      }
      true
    },
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_set_shape_text(
        state, slide_id, shape_id, paragraphs, next_content_rev, budget,
      )
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=SetShapeText(slide_id~, shape_id~, paragraphs~),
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
  (outcome.target_state_identity(), rebased)
}

///|
/// Atomically validate and apply all `ops` in a single transaction commit.
/// Requires `Permission::EditStructure` whenever any op is `DeleteShape`, in addition to
/// `Permission::EditContent`.
pub fn PresentationSession::apply_atomic_batch(
  self : PresentationSession,
  ops : ReadOnlyArray[PresentationBatchOp],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @transaction.StateIdentity raise @base.CoreError {
  if ops.is_empty() {
    cancel.check()
    let snap = self.tx.snapshot()
    self.last_changed_slide_ids = ReadOnlyArray::from_array([])
    return snap.state_identity()
  }
  cancel.check()
  let mut needs_structure = false
  for op in ops {
    if op is DeleteShape(..) {
      needs_structure = true
      break
    }
  }
  if needs_structure {
    permissions.require(
      @base.Permission::EditStructure,
      detail="apply_atomic_batch with DeleteShape requires EditStructure permission",
    )
  }
  let mut changed : ReadOnlyArray[@base.NodeId] = ReadOnlyArray::from_array([])
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditContent,
    permissions~,
    budget~,
    cancel~,
    (state, next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      let step = apply_batch(state, ops, next_content_rev, budget)
      changed = step.changed_slide_ids
      @transaction.DomainDraft::new(
        next_state=step.next_state,
        change=Batch(ops~),
        semantic_delta_digest=step.delta_digest,
        mutates_content=step.mutates_content,
        ops_used=ops.length(),
        nodes_delta=0,
        bytes_delta=step.bytes_delta,
        resources_delta=0,
      )
    },
  )
  self.last_changed_slide_ids = changed
  outcome.target_state_identity()
}

///|
/// Export the active linear transaction log from baseline to head.
pub fn PresentationSession::export_tx_log(
  self : PresentationSession,
) -> @transaction.DomainTxLog[PresentationChange] raise @base.CoreError {
  self.tx.export_tx_log(op_digest=compute_change_op_digest)
}

///|
/// Deterministically replay `log` against `(baseline, baseline_id)` and verify integrity.
pub fn PresentationSession::replay_and_verify(
  baseline : @model.PresentationState,
  baseline_id : @transaction.StateIdentity,
  log : @transaction.DomainTxLog[PresentationChange],
  expected_head_id? : @transaction.StateIdentity,
  budget~ : @base.Budget = default_budget(),
) -> (@model.PresentationState, @transaction.StateIdentity) raise @base.CoreError {
  @transaction.DomainSession::verify_and_replay(
    baseline,
    baseline_id,
    log,
    (state, change, next_content_rev) => {
      apply_presentation_change(state, change, next_content_rev, budget)
    },
    op_digest=compute_change_op_digest,
    baseline_content_revision=baseline.content_rev(),
    expected_head_id?,
  )
}
