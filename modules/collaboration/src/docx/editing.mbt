///|
/// Story editing operations: text insert/delete, paragraph split/merge with
/// alias retention, atomic table/embed slots, container deletion conflicts,
/// and cancel-safe `DocxEditBatch` execution.

///|
/// Inserts UTF-16 text into a single story stream without scanning other stories.
pub fn DocxCollabDoc::insert_text(
  self : DocxCollabDoc,
  story_id : String,
  utf16_offset : Int32,
  content : String,
) -> Array[String] raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  guard content.length() <= self.budget.max_text_units else {
    raise DocxError(
      code=LimitExceeded,
      message="Insert exceeds max text units (\{self.budget.max_text_units})",
    )
  }
  assert_well_formed_utf16(content)
  self.validate_insert_point_protection(s, utf16_offset)
  let text = self.story_text(s)
  assert_fast_utf16_boundary(text, utf16_offset)
  let inserted_len = content.length()
  if inserted_len == 0 {
    return []
  }
  run_yrs_tx(self.collab.raw(), origin_text, _tx => {
    text.insert(utf16_offset, content)
  })
  self.invalidate_ds_cache()
  // Record inherited active input style only when non-empty to keep plain text fast.
  let has_style = !s.active_input_style.is_empty() ||
    !s.active_opaque_style.is_empty()
  let observed = if has_style && inserted_len <= 256 {
    let ids = self.capture_observed_items(
      story_id,
      utf16_offset,
      utf16_offset + inserted_len,
    )
    let style_snapshot = s.active_input_style.to_array()
    let opaque_snapshot = s.active_opaque_style.to_array()
    for id in ids {
      if !style_snapshot.is_empty() {
        s.item_initial_style[id] = style_snapshot.copy()
      }
      if !opaque_snapshot.is_empty() {
        s.item_initial_opaque[id] = opaque_snapshot.copy()
      }
    }
    ids
  } else {
    []
  }
  let (op_id, _, _) = self.next_op()
  let _ = self.undo.record_local_batch({
    tx_id: op_id.key(),
    author_id: self.actor_id,
    origin: origin_text,
    writes: [
      {
        target: "\{story_id}:text",
        op_id: op_id.key(),
        author_id: self.actor_id,
        version: self.lamport,
        added_structure: false,
      },
    ],
    inverse_label: "insert",
    captured_at_ms: self.lamport.reinterpret_as_int64(),
  })
  observed
}

///|
/// Deletes UTF-16 range `[utf16_offset, utf16_offset + length)` in one story.
pub fn DocxCollabDoc::delete_text(
  self : DocxCollabDoc,
  story_id : String,
  utf16_offset : Int32,
  length : Int32,
) -> Unit raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  guard length >= 0 && length <= self.budget.max_text_units else {
    raise DocxError(
      code=LimitExceeded,
      message="Delete exceeds max text units (\{self.budget.max_text_units})",
    )
  }
  if length == 0 {
    return
  }
  self.validate_write_access(s, utf16_offset, utf16_offset + length)
  let text = self.story_text(s)
  assert_fast_utf16_boundary(text, utf16_offset)
  assert_fast_utf16_boundary(text, utf16_offset + length)
  run_yrs_tx(self.collab.raw(), origin_text, _tx => {
    text.remove_range(utf16_offset, length)
  })
  self.invalidate_ds_cache()
  let (op_id, _, _) = self.next_op()
  let _ = self.undo.record_local_batch({
    tx_id: op_id.key(),
    author_id: self.actor_id,
    origin: origin_text,
    writes: [
      {
        target: "\{story_id}:text",
        op_id: op_id.key(),
        author_id: self.actor_id,
        version: self.lamport,
        added_structure: false,
      },
    ],
    inverse_label: "delete",
    captured_at_ms: self.lamport.reinterpret_as_int64(),
  })
}

///|
/// Resolves a paragraph ID through merge aliases to the surviving paragraph ID.
pub fn DocxCollabDoc::resolve_para_alias(
  self : DocxCollabDoc,
  para_id : String,
) -> String {
  let mut cur = para_id
  let mut hops = 0
  while hops < 128 {
    match self.para_aliases.get(cur) {
      Some(alias_rec) => {
        cur = alias_rec.surviving_para_id
        hops = hops + 1
      }
      None => break
    }
  }
  cur
}

///|
/// Garbage-collects a paragraph merge alias only once marked safe.
pub fn DocxCollabDoc::gc_para_alias(
  self : DocxCollabDoc,
  merged_para_id : String,
  safe~ : Bool,
) -> Bool {
  match self.para_aliases.get(merged_para_id) {
    Some(_) if safe => {
      self.para_aliases.remove(merged_para_id)
      true
    }
    _ => false
  }
}

///|
/// Splits a paragraph by inserting an addressable paragraph boundary marker embed
/// at `utf16_offset`. Concurrent typing on both sides is preserved verbatim.
pub fn DocxCollabDoc::split_paragraph(
  self : DocxCollabDoc,
  story_id : String,
  para_id : String,
  utf16_offset : Int32,
  new_para_id : String,
  props~ : ParagraphProps = ParagraphProps::default(),
) -> Unit raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  self.validate_insert_point_protection(s, utf16_offset)
  let text = self.story_text(s)
  assert_stream_utf16_boundary(text, utf16_offset)
  let marker = @yrs.Any::Object([
    (EmbedKindKey, @yrs.Any::String(EmbedKindPara)),
    (EmbedIdKey, @yrs.Any::String(new_para_id)),
  ])
  run_yrs_tx(self.collab.raw(), origin_text, _tx => {
    text.insert_embed(utf16_offset, marker)
  })
  self.invalidate_ds_cache()
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = SplitParaOp(
    op_id~,
    lamport~,
    preds~,
    story_id~,
    parent_para_id=para_id,
    new_para_id~,
    props~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
}

///|
/// Merges two adjacent paragraphs by removing the explicit boundary marker
/// embed between them while retaining chosen paragraph properties and keeping
/// an alias mapping for `right_para_id` until safe GC.
/// Cross-table, section property, or nested control merges emit a conflict
/// instead of destructively merging.
pub fn DocxCollabDoc::merge_paragraphs(
  self : DocxCollabDoc,
  story_id : String,
  left_para_id : String,
  right_para_id : String,
  keep_left_props~ : Bool = true,
) -> Unit raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  let left_props = s.para_props
    .get(left_para_id)
    .unwrap_or(ParagraphProps::default())
  let right_props = s.para_props
    .get(right_para_id)
    .unwrap_or(ParagraphProps::default())
  if left_props.has_section_props || right_props.has_section_props {
    let _ = self.push_conflict(
      SectionBoundary,
      story_id,
      "\{left_para_id}+\{right_para_id}",
      "Cannot merge across section property boundary",
      blocking_save=false,
    )
    raise DocxError(
      code=Conflict,
      message="Merge crosses section property boundary; conflict emitted",
    )
  }
  if left_props.nested_control_id != right_props.nested_control_id {
    let _ = self.push_conflict(
      NestedControl,
      story_id,
      "\{left_para_id}+\{right_para_id}",
      "Cannot merge across nested control boundary",
      blocking_save=false,
    )
    raise DocxError(
      code=Conflict,
      message="Merge crosses nested control boundary; conflict emitted",
    )
  }
  if left_props.is_protected || right_props.is_protected {
    let _ = self.push_conflict(
      ProtectedTarget,
      story_id,
      "\{left_para_id}+\{right_para_id}",
      "Cannot merge protected paragraph",
      blocking_save=false,
    )
    raise DocxError(code=Forbidden, message="Cannot merge protected paragraph")
  }
  // Find the explicit paragraph boundary marker for right_para_id and check for
  // any table slot between left_para_id and right_para_id.
  let segs = self.story_segments(story_id)
  let mut saw_left = left_para_id == s.initial_para_id
  let mut saw_table = false
  let mut marker_offset : Int32? = None
  for seg in segs {
    match seg {
      ParaMarker(para_id~, raw_offset~) =>
        if para_id == left_para_id {
          saw_left = true
        } else if para_id == right_para_id {
          if saw_left {
            marker_offset = Some(raw_offset)
          }
          break
        }
      SlotMarker(kind~, ..) if saw_left && kind == EmbedKindTable =>
        saw_table = true
      _ => ()
    }
  }
  if saw_table {
    let _ = self.push_conflict(
      SplitMergeContainer,
      story_id,
      "\{left_para_id}+\{right_para_id}",
      "Cannot merge across table container boundary",
      blocking_save=false,
    )
    raise DocxError(
      code=Conflict,
      message="Merge crosses table container; conflict emitted",
    )
  }
  match marker_offset {
    Some(off) => {
      self.validate_write_access(s, off, off + 1)
      let text = self.story_text(s)
      run_yrs_tx(self.collab.raw(), origin_text, _tx => {
        text.remove_range(off, 1)
      })
      self.invalidate_ds_cache()
    }
    None =>
      raise DocxError(
        code=Conflict,
        message="Paragraph boundary marker for '\{right_para_id}' not found",
      )
  }
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = MergeParaOp(
    op_id~,
    lamport~,
    preds~,
    story_id~,
    left_para_id~,
    right_para_id~,
    keep_left_props~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
}

///|
/// Inserts a table occupying one atomic slot in `story_id` and registers each
/// cell as an independent child sub-story.
pub fn DocxCollabDoc::insert_table(
  self : DocxCollabDoc,
  story_id : String,
  utf16_offset : Int32,
  table_id : String,
  rows : Array[TableRowMeta],
) -> Unit raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  self.validate_insert_point_protection(s, utf16_offset)
  let text = self.story_text(s)
  assert_stream_utf16_boundary(text, utf16_offset)
  let marker = @yrs.Any::Object([
    (EmbedKindKey, @yrs.Any::String(EmbedKindTable)),
    (EmbedIdKey, @yrs.Any::String(table_id)),
  ])
  run_yrs_tx(self.collab.raw(), origin_text, _tx => {
    text.insert_embed(utf16_offset, marker)
  })
  self.invalidate_ds_cache()
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = RegisterTableOp(
    op_id~,
    lamport~,
    preds~,
    story_id~,
    table_id~,
    rows~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
}

///|
/// Inserts an inline embedded object occupying one atomic slot in `story_id`.
pub fn DocxCollabDoc::insert_inline_embed(
  self : DocxCollabDoc,
  story_id : String,
  utf16_offset : Int32,
  slot_id : String,
  embed_kind : String,
  payload_ref : String,
  locked~ : Bool = false,
) -> Unit raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  self.validate_insert_point_protection(s, utf16_offset)
  let text = self.story_text(s)
  assert_stream_utf16_boundary(text, utf16_offset)
  let marker = @yrs.Any::Object([
    (EmbedKindKey, @yrs.Any::String(EmbedKindInline)),
    (EmbedIdKey, @yrs.Any::String(slot_id)),
  ])
  run_yrs_tx(self.collab.raw(), origin_text, _tx => {
    text.insert_embed(utf16_offset, marker)
  })
  self.invalidate_ds_cache()
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = RegisterEmbedOp(
    op_id~,
    lamport~,
    preds~,
    story_id~,
    slot_id~,
    embed_kind~,
    payload_ref~,
    locked~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
}

///|
/// Marks a container (table/paragraph/slot) deleted. If a peer concurrently wrote
/// inside the container, emits a conflict preserving peer content.
pub fn DocxCollabDoc::delete_container(
  self : DocxCollabDoc,
  story_id : String,
  container_id : String,
) -> DocxConflict? raise DocxError {
  let s = self.require_opened_story(story_id)
  self.validate_write_access(s, 0, 0)
  let before_len = self.conflicts.length()
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = DeleteContainerOp(
    op_id~,
    lamport~,
    preds~,
    story_id~,
    container_id~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  if self.conflicts.length() > before_len {
    Some(self.conflicts[self.conflicts.length() - 1])
  } else {
    None
  }
}

///|
/// Records a peer write inside a container so concurrent container deletion
/// emits a conflict preserving peer content.
pub fn DocxCollabDoc::record_container_peer_write(
  self : DocxCollabDoc,
  story_id : String,
  container_id : String,
  content : String,
) -> DocxConflict? raise DocxError {
  let _ = self.require_opened_story(story_id)
  let before_len = self.conflicts.length()
  let (op_id, lamport, preds) = self.next_op()
  let op : DocxReplicaOp = ContainerPeerWriteOp(
    op_id~,
    lamport~,
    preds~,
    story_id~,
    container_id~,
    content~,
  )
  self.apply_structural_op(op)
  self.record_local_op(op)
  if self.conflicts.length() > before_len {
    Some(self.conflicts[self.conflicts.length() - 1])
  } else {
    None
  }
}

///|
/// Validates and executes a cancel-safe `DocxEditBatch` atomically.
/// Exceeding budget or cancelling produces zero partial mutations.
pub fn DocxCollabDoc::commit_edit_batch(
  self : DocxCollabDoc,
  batch : DocxEditBatch,
) -> Unit raise DocxError {
  guard !batch.cancelled else {
    raise DocxError(code=Conflict, message="Cannot commit a cancelled batch")
  }
  guard batch.text_units <= self.budget.max_text_units else {
    raise DocxError(
      code=LimitExceeded,
      message="Batch exceeds max text units (\{self.budget.max_text_units})",
    )
  }
  guard batch.touched_blocks <= self.budget.max_blocks else {
    raise DocxError(
      code=LimitExceeded,
      message="Batch exceeds max blocks (\{self.budget.max_blocks})",
    )
  }
  // Pre-validate every step against virtual lengths before mutating any story.
  let virtual_lens : Map[String, Int32] = Map([])
  for step in batch.steps {
    match step {
      InsertText(story_id~, utf16_offset~, text~) => {
        let s = self.require_opened_story(story_id)
        assert_well_formed_utf16(text)
        self.validate_insert_point_protection(s, utf16_offset)
        let cur = virtual_lens
          .get(story_id)
          .unwrap_or(self.story_text(s).length())
        guard utf16_offset >= 0 && utf16_offset <= cur else {
          raise DocxError(
            code=Conflict,
            message="Batch insert offset \{utf16_offset} out of bounds 0..\{cur}",
          )
        }
        virtual_lens[story_id] = cur + text.length()
      }
      DeleteText(story_id~, utf16_offset~, length~) => {
        let s = self.require_opened_story(story_id)
        guard length >= 0 else {
          raise DocxError(code=Unsupported, message="Negative delete length")
        }
        self.validate_write_access(s, utf16_offset, utf16_offset + length)
        let cur = virtual_lens
          .get(story_id)
          .unwrap_or(self.story_text(s).length())
        guard utf16_offset >= 0 &&
          utf16_offset.to_int64() + length.to_int64() <= cur.to_int64() else {
          raise DocxError(
            code=Conflict,
            message="Batch delete range out of bounds 0..\{cur}",
          )
        }
        virtual_lens[story_id] = cur - length
      }
      SplitParagraph(story_id~, utf16_offset~, ..) => {
        let s = self.require_opened_story(story_id)
        self.validate_insert_point_protection(s, utf16_offset)
        let cur = virtual_lens
          .get(story_id)
          .unwrap_or(self.story_text(s).length())
        guard utf16_offset >= 0 && utf16_offset <= cur else {
          raise DocxError(
            code=Conflict,
            message="Batch split offset out of bounds",
          )
        }
        virtual_lens[story_id] = cur + 1
      }
      MergeParagraphs(story_id~, ..) => {
        let _ = self.require_opened_story(story_id)
      }
      FormatRange(story_id~, start_utf16~, end_utf16~, ..) => {
        let s = self.require_opened_story(story_id)
        let cur = virtual_lens
          .get(story_id)
          .unwrap_or(self.story_text(s).length())
        guard start_utf16 >= 0 && end_utf16 >= start_utf16 && end_utf16 <= cur else {
          raise DocxError(
            code=Conflict,
            message="Batch format range out of bounds",
          )
        }
      }
    }
  }
  for step in batch.steps {
    match step {
      InsertText(story_id~, utf16_offset~, text~) => {
        let _ = self.insert_text(story_id, utf16_offset, text)
      }
      DeleteText(story_id~, utf16_offset~, length~) =>
        self.delete_text(story_id, utf16_offset, length)
      SplitParagraph(story_id~, para_id~, utf16_offset~, new_para_id~, props~) =>
        self.split_paragraph(
          story_id,
          para_id,
          utf16_offset,
          new_para_id,
          props~,
        )
      MergeParagraphs(
        story_id~,
        left_para_id~,
        right_para_id~,
        keep_left_props~,
      ) =>
        self.merge_paragraphs(
          story_id,
          left_para_id,
          right_para_id,
          keep_left_props~,
        )
      FormatRange(
        story_id~,
        start_utf16~,
        end_utf16~,
        key~,
        value~,
        opaque_attr~,
      ) => {
        let _ = self.format_range(
          story_id,
          start_utf16,
          end_utf16,
          key,
          value,
          opaque_attr~,
        )
      }
    }
  }
}
