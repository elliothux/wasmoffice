///|
/// Structural slide-list, content-type, and deleted-part transition helpers
/// for immutable `PresentationState`.

///|
/// Return whether slide ordering, additions, or deletions require rewriting
/// `ppt/presentation.xml` and `ppt/_rels/presentation.xml.rels`.
pub fn PresentationState::is_presentation_dirty(
  self : PresentationState,
) -> Bool {
  self.presentation_dirty
}

///|
/// Return sorted non-media part paths marked for deletion on save.
pub fn PresentationState::pending_deleted_parts(
  self : PresentationState,
) -> ReadOnlyArray[String] {
  let len = self.pending_deleted_parts.length()
  if len <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let paths : Array[String] = Array(capacity=len)
  self.pending_deleted_parts.each((p, _) => paths.push(p))
  paths.sort()
  ReadOnlyArray::from_array(paths)
}

///|
/// Return whether `part_path` is marked for deletion (non-media or media).
pub fn PresentationState::is_part_deleted(
  self : PresentationState,
  part_path : String,
) -> Bool {
  let key = part_path.to_lower()
  self.pending_deleted_parts.contains(key) ||
  self.pending_deleted_media.contains(key)
}

///|
/// Return sorted `(canonical_part_path, content_type)` entries staged for added parts.
pub fn PresentationState::pending_part_content_types(
  self : PresentationState,
) -> ReadOnlyArray[(String, String)] {
  let len = self.pending_part_content_types.length()
  if len <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let keys : Array[String] = Array(capacity=len)
  self.pending_part_content_types.each((k, _) => keys.push(k))
  keys.sort()
  let out : Array[(String, String)] = Array(capacity=keys.length())
  for k in keys {
    if self.pending_part_content_types.get(k) is Some(entry) {
      out.push(entry)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Look up a staged content type override by part path (case-insensitive).
pub fn PresentationState::pending_part_content_type(
  self : PresentationState,
  part_path : String,
) -> String? {
  match self.pending_part_content_types.get(part_path.to_lower()) {
    Some((_, ct)) => Some(ct)
    None => None
  }
}

///|
/// Return a new `PresentationState` with `presentation_dirty` set.
pub fn PresentationState::with_presentation_dirty(
  self : PresentationState,
  dirty~ : Bool = true,
) -> PresentationState {
  if self.presentation_dirty == dirty {
    self
  } else {
    { ..self, presentation_dirty: dirty, }
  }
}

///|
/// Return a new `PresentationState` recording a non-media part for deletion on save.
pub fn PresentationState::with_deleted_part(
  self : PresentationState,
  part_path : String,
) -> PresentationState {
  let key = part_path.to_lower()
  if self.pending_deleted_parts.contains(key) {
    return self
  }
  {
    ..self,
    pending_deleted_parts: self.pending_deleted_parts.insert(key, true),
  }
}

///|
/// Return a new `PresentationState` removing any staged override for `part_path`.
pub fn PresentationState::without_part_override(
  self : PresentationState,
  part_path : String,
) -> PresentationState {
  let key = part_path.to_lower()
  let next_ov = if self.pending_part_overrides.contains(key) {
    self.pending_part_overrides.remove(key)
  } else {
    self.pending_part_overrides
  }
  let next_ct = if self.pending_part_content_types.contains(key) {
    self.pending_part_content_types.remove(key)
  } else {
    self.pending_part_content_types
  }
  {
    ..self,
    pending_part_overrides: next_ov,
    pending_part_content_types: next_ct,
  }
}

///|
/// Return a new `PresentationState` clearing a pending media deletion entry.
pub fn PresentationState::without_deleted_media(
  self : PresentationState,
  part_path : String,
) -> PresentationState {
  let key = part_path.to_lower()
  if !self.pending_deleted_media.contains(key) {
    return self
  }
  { ..self, pending_deleted_media: self.pending_deleted_media.remove(key), }
}

///|
/// Return a new `PresentationState` staging a content type for a newly added part.
pub fn PresentationState::with_part_content_type(
  self : PresentationState,
  part_path : String,
  content_type : String,
) -> PresentationState {
  let key = part_path.to_lower()
  {
    ..self,
    pending_part_content_types: self.pending_part_content_types.insert(
      key,
      (part_path, content_type),
    ),
  }
}

///|
/// Return a new `PresentationState` with `slot` inserted at 0-based `index`.
pub fn PresentationState::insert_slide_slot(
  self : PresentationState,
  index : Int32,
  slot : SlideSlot,
  content_rev~ : @base.ContentRevision = self.content_rev,
) -> PresentationState raise @base.CoreError {
  guard index >= 0 && index <= self.slides.length() else {
    raise @base.OutOfBounds(index~, len=self.slides.length())
  }
  guard self.slides.get_by_id(slot.slide_id) is None else {
    raise @base.InvalidTarget(
      reason="duplicate slide NodeId: \{slot.slide_id.value()}",
    )
  }
  let rev = match slot.loaded {
    Some(d) => d.revision + 1UL
    None => 1UL
  }
  let entry = @sequence.SeqEntry::new(
    slot.slide_id,
    @base.NodeRev::new(rev),
    1,
    slot,
  )
  let next_slides = self.slides.insert_at(index, entry)
  let next_loaded = match slot.loaded {
    Some(_) => self.loaded_slide_ids.insert(slot.slide_id, true)
    None => self.loaded_slide_ids
  }
  let next_dirty = if slot.dirty {
    self.dirty_slide_ids.insert(slot.slide_id, true)
  } else {
    self.dirty_slide_ids
  }
  {
    ..self,
    slides: next_slides,
    content_rev,
    loaded_slide_ids: next_loaded,
    dirty_slide_ids: next_dirty,
    presentation_dirty: true,
    last_changed_slide_ids: ReadOnlyArray::from_array([slot.slide_id]),
  }
}

///|
/// Return a new `PresentationState` moving `slide_id` to 0-based `to_index`.
pub fn PresentationState::move_slide_slot(
  self : PresentationState,
  slide_id : @base.NodeId,
  to_index : Int32,
  content_rev~ : @base.ContentRevision = self.content_rev,
) -> PresentationState raise @base.CoreError {
  guard self.slides.locate_by_id(slide_id) is Some(from_index) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  guard to_index >= 0 && to_index < self.slides.length() else {
    raise @base.OutOfBounds(index=to_index, len=self.slides.length())
  }
  if from_index == to_index {
    return self
  }
  let (without, entry) = self.slides.delete_at(from_index)
  let next_slides = without.insert_at(to_index, entry)
  {
    ..self,
    slides: next_slides,
    content_rev,
    presentation_dirty: true,
    last_changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
  }
}

///|
/// Return a new `PresentationState` with `slide_id` removed and the removed `SlideSlot`.
pub fn PresentationState::remove_slide_slot(
  self : PresentationState,
  slide_id : @base.NodeId,
  content_rev~ : @base.ContentRevision = self.content_rev,
) -> (PresentationState, SlideSlot) raise @base.CoreError {
  guard self.slides.locate_by_id(slide_id) is Some(idx) else {
    raise @base.InvalidTarget(reason="slide not found: \{slide_id.value()}")
  }
  let (next_slides, removed) = self.slides.delete_at(idx)
  let next_loaded = if self.loaded_slide_ids.contains(slide_id) {
    self.loaded_slide_ids.remove(slide_id)
  } else {
    self.loaded_slide_ids
  }
  let next_dirty = if self.dirty_slide_ids.contains(slide_id) {
    self.dirty_slide_ids.remove(slide_id)
  } else {
    self.dirty_slide_ids
  }
  let next_state : PresentationState = {
    ..self,
    slides: next_slides,
    content_rev,
    loaded_slide_ids: next_loaded,
    dirty_slide_ids: next_dirty,
    presentation_dirty: true,
    last_changed_slide_ids: ReadOnlyArray::from_array([slide_id]),
  }
  (next_state, removed.payload)
}
