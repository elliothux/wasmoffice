///|
/// Immutable PDF page metadata and persistent state backed by `core/sequence`.
///
/// Page lookups, rotation updates, reordering, moves, and deletions run in O(log P)
/// without cloning page arrays. Annotations and AcroForm overrides are tracked
/// persistently for atomic undo/redo and deterministic replay.

///|
/// Structural and inherited metadata for a single PDF `/Page` leaf.
#derive(Eq, Debug)
pub(all) struct PdfPageMeta {
  page_id : @base.NodeId
  page_index : Int32
  obj_ref : PdfObjRef
  parent_ref : PdfObjRef?
  media_box : PdfRect
  crop_box : PdfRect?
  inherited_rotate : Int32
  explicit_rotate : Int32?
  effective_rotate : Int32
  resources_ref : PdfObjRef?
  resources_dict : PdfValue?
}

///|
/// Return a copy of `self` with `effective_rotate` overridden (without altering baseline metadata).
pub fn PdfPageMeta::with_effective_rotate(
  self : PdfPageMeta,
  rotation : Int32,
) -> PdfPageMeta {
  { ..self, effective_rotate: rotation, }
}

///|
/// Immutable page slot stored inside `PersistentSeq`.
#derive(Eq, Debug)
pub(all) struct PdfPageSlot {
  meta : PdfPageMeta
}

///|
/// Immutable PDF document state stored inside `DomainSession`.
pub struct PdfState {
  pages : @sequence.PersistentSeq[PdfPageSlot]
  baseline_page_ids : ReadOnlyArray[@base.NodeId]
  baseline_pages : @sequence.Hamt[PdfPageMeta]
  pages_root_ref : PdfObjRef?
  dirty_rotations : @sequence.Hamt[Int32]
  base_annotations : @sequence.Hamt[ReadOnlyArray[PdfAnnotation]]
  dirty_annotations : @sequence.Hamt[ReadOnlyArray[PdfAnnotation]]
  deleted_annot_refs : @sequence.Hamt[ReadOnlyArray[PdfObjRef]]
  next_annot_id : UInt32
  base_form_fields : ReadOnlyArray[PdfFormFieldInfo]
  form_overrides : ReadOnlyArray[(String, String)]
  security : PdfSecurityInfo
  source_version : @base.VersionId
  doc_id : UInt64
}

///|
/// Build an initial clean `PdfState` from traversed `/Page` leaves.
pub fn PdfState::new(
  pages : Array[PdfPageMeta],
  security~ : PdfSecurityInfo = PdfSecurityInfo::unrestricted(),
  source_version~ : @base.VersionId = @base.VersionId::new(1UL),
  doc_id~ : UInt64 = 1UL,
  pages_root_ref? : PdfObjRef,
  annotations? : Array[(UInt64, ReadOnlyArray[PdfAnnotation])],
  next_annot_id~ : UInt32 = 1U,
  form_fields? : ReadOnlyArray[PdfFormFieldInfo],
) -> PdfState raise PdfError {
  let entries : Array[@sequence.SeqEntry[PdfPageSlot]] = Array(
    capacity=pages.length(),
  )
  let base_ids : Array[@base.NodeId] = Array(capacity=pages.length())
  let mut base_map : @sequence.Hamt[PdfPageMeta] = @sequence.Hamt::empty()
  let init_rev = @base.NodeRev::new(1UL)
  for page in pages {
    entries.push(
      @sequence.SeqEntry::new(page.page_id, init_rev, 1, { meta: page, }),
    )
    base_ids.push(page.page_id)
    base_map = base_map.set(page.page_id.value(), page)
  }
  let seq = @sequence.PersistentSeq::from_array(entries) catch {
    err => raise core_error_to_pdf(err)
  }
  let mut base_annots : @sequence.Hamt[ReadOnlyArray[PdfAnnotation]] = @sequence.Hamt::empty()
  if annotations is Some(items) {
    for pair in items {
      let (pid, list) = pair
      base_annots = base_annots.set(pid, list)
    }
  }
  let fields : ReadOnlyArray[PdfFormFieldInfo] = match form_fields {
    Some(f) => f
    None => []
  }
  {
    pages: seq,
    baseline_page_ids: ReadOnlyArray::from_array(base_ids),
    baseline_pages: base_map,
    pages_root_ref,
    dirty_rotations: @sequence.Hamt::empty(),
    base_annotations: base_annots,
    dirty_annotations: @sequence.Hamt::empty(),
    deleted_annot_refs: @sequence.Hamt::empty(),
    next_annot_id: if next_annot_id == 0U {
      1U
    } else {
      next_annot_id
    },
    base_form_fields: fields,
    form_overrides: [],
    security,
    source_version,
    doc_id,
  }
}

///|
fn resolve_meta(
  meta : PdfPageMeta,
  live_index : Int32,
  dirty_rotations : @sequence.Hamt[Int32],
) -> PdfPageMeta {
  let rot = match dirty_rotations.get(meta.page_id.value()) {
    Some(r) => r
    None => meta.effective_rotate
  }
  { ..meta, page_index: live_index, effective_rotate: rot, }
}

///|
/// Return total page count in O(1).
pub fn PdfState::page_count(self : PdfState) -> Int32 {
  self.pages.length()
}

///|
/// Return page metadata at 0-based `index` in O(log P), reflecting pending order and rotations.
pub fn PdfState::page_at(self : PdfState, index : Int32) -> PdfPageMeta? {
  match self.pages.get_by_rank(index) {
    Some(entry) =>
      Some(resolve_meta(entry.payload.meta, index, self.dirty_rotations))
    None => None
  }
}

///|
/// Return page metadata for `page_id` in O(log P), reflecting pending order and rotations.
pub fn PdfState::page_by_id(
  self : PdfState,
  page_id : @base.NodeId,
) -> PdfPageMeta? {
  match self.pages.get_by_id(page_id) {
    Some(entry) => {
      let idx = match self.pages.locate_by_id(page_id) {
        Some(i) => i
        None => entry.payload.meta.page_index
      }
      Some(resolve_meta(entry.payload.meta, idx, self.dirty_rotations))
    }
    None => None
  }
}

///|
/// Return 0-based page index for `page_id` in O(log P).
pub fn PdfState::page_index_by_id(
  self : PdfState,
  page_id : @base.NodeId,
) -> Int32? {
  self.pages.locate_by_id(page_id)
}

///|
/// Return all live pages in current document order.
pub fn PdfState::all_pages(self : PdfState) -> Array[PdfPageMeta] {
  let entries = self.pages.to_array()
  let out : Array[PdfPageMeta] = Array(capacity=entries.length())
  for i in 0..<entries.length() {
    out.push(resolve_meta(entries[i].payload.meta, i, self.dirty_rotations))
  }
  out
}

///|
/// Return the root `/Pages` indirect object reference, if known.
pub fn PdfState::pages_root_ref(self : PdfState) -> PdfObjRef? {
  self.pages_root_ref
}

///|
/// Return whether the current page order or membership differs from baseline.
pub fn PdfState::has_page_order_change(self : PdfState) -> Bool {
  let n = self.pages.length()
  if n != self.baseline_page_ids.length() {
    return true
  }
  let entries = self.pages.to_array()
  for i in 0..<n {
    if entries[i].id != self.baseline_page_ids[i] {
      return true
    }
  }
  false
}

///|
/// Return baseline metadata for pages that have been deleted from `self`.
pub fn PdfState::deleted_pages(self : PdfState) -> Array[PdfPageMeta] {
  let out : Array[PdfPageMeta] = []
  for pid in self.baseline_page_ids {
    if self.pages.get_by_id(pid) is None {
      if self.baseline_pages.get(pid.value()) is Some(meta) {
        out.push(meta)
      }
    }
  }
  out
}

///|
/// Return security and signature metadata for this document.
pub fn PdfState::security(self : PdfState) -> PdfSecurityInfo {
  self.security
}

///|
/// Return the source version captured when the PDF was opened.
pub fn PdfState::source_version(self : PdfState) -> @base.VersionId {
  self.source_version
}

///|
/// Return the stable document identifier.
pub fn PdfState::doc_id(self : PdfState) -> UInt64 {
  self.doc_id
}

///|
/// Return the next monotonic annotation identifier.
pub fn PdfState::next_annot_id(self : PdfState) -> UInt32 {
  self.next_annot_id
}

///|
/// Return sorted `(page_id_raw, rotation)` entries for deterministic hashing and replay.
pub fn PdfState::dirty_rotation_entries(
  self : PdfState,
) -> Array[(UInt64, Int32)] {
  self.dirty_rotations.to_sorted_entries()
}

///|
/// Return sorted `(page_id_raw, annotations)` entries for modified pages.
pub fn PdfState::dirty_annotation_entries(
  self : PdfState,
) -> Array[(UInt64, ReadOnlyArray[PdfAnnotation])] {
  self.dirty_annotations.to_sorted_entries()
}

///|
/// Return sorted `(field_name, new_value)` AcroForm overrides.
pub fn PdfState::form_override_entries(
  self : PdfState,
) -> ReadOnlyArray[(String, String)] {
  self.form_overrides
}

///|
/// Return whether any unsaved rotation, page tree, annotation, or form edits exist.
pub fn PdfState::has_dirty_edits(self : PdfState) -> Bool {
  self.dirty_rotations.length() > 0 ||
  self.has_page_order_change() ||
  self.dirty_annotations.length() > 0 ||
  !self.form_overrides.is_empty()
}

///|
/// Return a new `PdfState` with `page_id` rotated to `rotation` in O(log P).
pub fn PdfState::with_page_rotation(
  self : PdfState,
  page_id : @base.NodeId,
  rotation : Int32,
) -> PdfState raise PdfError {
  let norm = normalize_rotation(rotation)
  guard self.pages.get_by_id(page_id) is Some(entry) else {
    raise InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  let base_rot = entry.payload.meta.effective_rotate
  let key = page_id.value()
  let next_dirty = if norm == base_rot {
    self.dirty_rotations.remove(key)
  } else {
    self.dirty_rotations.set(key, norm)
  }
  let box = page_effective_box(entry.payload.meta)
  let recompute = (list : ReadOnlyArray[PdfAnnotation]) => {
    let out : Array[PdfAnnotation] = Array(capacity=list.length())
    let mut changed = false
    for a in list {
      let next_vis = user_space_to_visual_rect(a.rect, box, norm)
      if next_vis != a.visual_rect {
        changed = true
      }
      out.push({ ..a, visual_rect: next_vis, })
    }
    if changed {
      Some(ReadOnlyArray::from_array(out))
    } else {
      None
    }
  }
  let next_base_annots = match self.base_annotations.get(key) {
    Some(list) =>
      match recompute(list) {
        Some(updated) => self.base_annotations.set(key, updated)
        None => self.base_annotations
      }
    None => self.base_annotations
  }
  let next_dirty_annots = match self.dirty_annotations.get(key) {
    Some(list) =>
      match recompute(list) {
        Some(updated) => self.dirty_annotations.set(key, updated)
        None => self.dirty_annotations
      }
    None => self.dirty_annotations
  }
  {
    ..self,
    dirty_rotations: next_dirty,
    base_annotations: next_base_annots,
    dirty_annotations: next_dirty_annots,
  }
}

///|
/// Reorder all currently live pages to match `new_order` (must be an exact permutation).
pub fn PdfState::with_page_order(
  self : PdfState,
  new_order : Array[@base.NodeId],
) -> PdfState raise PdfError {
  let n = self.pages.length()
  guard new_order.length() == n else {
    raise InvalidTarget(
      reason="reorder_pages expected \{n} page IDs, got \{new_order.length()}",
    )
  }
  let seen : Map[UInt64, Bool] = Map([])
  let next_entries : Array[@sequence.SeqEntry[PdfPageSlot]] = Array(capacity=n)
  for pid in new_order {
    let raw = pid.value()
    if seen.contains(raw) {
      raise InvalidTarget(reason="duplicate page_id in reorder_pages: \{raw}")
    }
    seen[raw] = true
    guard self.pages.get_by_id(pid) is Some(entry) else {
      raise InvalidTarget(reason="page not found in reorder_pages: \{raw}")
    }
    next_entries.push(entry)
  }
  let next_seq = @sequence.PersistentSeq::from_array(next_entries) catch {
    err => raise core_error_to_pdf(err)
  }
  { ..self, pages: next_seq, }
}

///|
/// Move `page_id` to 0-based `to_index`.
pub fn PdfState::with_page_moved(
  self : PdfState,
  page_id : @base.NodeId,
  to_index : Int32,
) -> PdfState raise PdfError {
  let n = self.pages.length()
  guard self.pages.locate_by_id(page_id) is Some(from_index) else {
    raise InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  guard to_index >= 0 && to_index < n else {
    raise InvalidTarget(
      reason="target page index \{to_index} out of bounds for count \{n}",
    )
  }
  if from_index == to_index {
    return self
  }
  let (without, entry) = self.pages.delete_at(from_index) catch {
    err => raise core_error_to_pdf(err)
  }
  let next_seq = without.insert_at(to_index, entry) catch {
    err => raise core_error_to_pdf(err)
  }
  { ..self, pages: next_seq, }
}

///|
/// Delete `page_id` from the document. Cleanly rejects deleting the last remaining page.
pub fn PdfState::without_page(
  self : PdfState,
  page_id : @base.NodeId,
) -> PdfState raise PdfError {
  let n = self.pages.length()
  guard self.pages.locate_by_id(page_id) is Some(idx) else {
    raise InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  if n <= 1 {
    raise InvalidTarget(reason="cannot delete the last remaining page")
  }
  let (next_seq, _) = self.pages.delete_at(idx) catch {
    err => raise core_error_to_pdf(err)
  }
  let key = page_id.value()
  {
    ..self,
    pages: next_seq,
    dirty_rotations: self.dirty_rotations.remove(key),
    dirty_annotations: self.dirty_annotations.remove(key),
    deleted_annot_refs: self.deleted_annot_refs.remove(key),
  }
}

///|
fn PdfState::raw_annotations_for_page(
  self : PdfState,
  page_id : @base.NodeId,
) -> ReadOnlyArray[PdfAnnotation] {
  let key = page_id.value()
  match self.dirty_annotations.get(key) {
    Some(list) => list
    None =>
      match self.base_annotations.get(key) {
        Some(list) => list
        None => []
      }
  }
}

///|
/// Return live annotations for `page_id`.
pub fn PdfState::annotations_for_page(
  self : PdfState,
  page_id : @base.NodeId,
) -> Array[PdfAnnotation] {
  let list = self.raw_annotations_for_page(page_id)
  let out : Array[PdfAnnotation] = Array(capacity=list.length())
  for a in list {
    out.push(a)
  }
  out
}

///|
/// Add an annotation with explicit `annot_id` (used by editor commit and deterministic replay).
/// `visual_rect` is in top-left y-down viewport space and transformed using the page's
/// current effective `/Rotate` and `/CropBox` (or `/MediaBox`).
pub fn PdfState::with_added_annotation_with_id(
  self : PdfState,
  page_id : @base.NodeId,
  annot_id : UInt32,
  subtype : PdfAnnotSubtype,
  visual_rect : PdfRect,
  contents : String,
  color_rgb : (Double, Double, Double),
) -> PdfState raise PdfError {
  guard self.page_by_id(page_id) is Some(meta) else {
    raise InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  let clean_visual = validate_pdf_rect(visual_rect)
  let clean_color = validate_rgb_color(color_rgb)
  let user_rect = visual_rect_to_user_space(
    clean_visual,
    page_effective_box(meta),
    meta.effective_rotate,
  )
  let cur = self.raw_annotations_for_page(page_id)
  for existing in cur {
    if existing.id == annot_id {
      raise InvalidTarget(reason="duplicate annotation id: \{annot_id}")
    }
  }
  let next_arr : Array[PdfAnnotation] = Array(capacity=cur.length() + 1)
  for a in cur {
    next_arr.push(a)
  }
  next_arr.push({
    id: annot_id,
    page_id,
    obj_ref: None,
    subtype,
    rect: user_rect,
    visual_rect: clean_visual,
    contents,
    color_rgb: clean_color,
  })
  let next_id = if annot_id >= self.next_annot_id {
    annot_id + 1U
  } else {
    self.next_annot_id
  }
  {
    ..self,
    dirty_annotations: self.dirty_annotations.set(
      page_id.value(),
      ReadOnlyArray::from_array(next_arr),
    ),
    next_annot_id: next_id,
  }
}

///|
/// Add an annotation allocating the next monotonic `annot_id`.
pub fn PdfState::with_added_annotation(
  self : PdfState,
  page_id : @base.NodeId,
  subtype : PdfAnnotSubtype,
  visual_rect : PdfRect,
  contents : String,
  color_rgb : (Double, Double, Double),
) -> (PdfState, UInt32) raise PdfError {
  let id = self.next_annot_id
  let next = self.with_added_annotation_with_id(
    page_id, id, subtype, visual_rect, contents, color_rgb,
  )
  (next, id)
}

///|
/// Move an existing annotation to `new_visual_rect` (viewport space), transforming
/// cleanly into PDF user-space `/Rect` using the page's current `/Rotate` and `/CropBox`.
pub fn PdfState::with_moved_annotation(
  self : PdfState,
  page_id : @base.NodeId,
  annot_id : UInt32,
  new_visual_rect : PdfRect,
) -> PdfState raise PdfError {
  guard self.page_by_id(page_id) is Some(meta) else {
    raise InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  let clean_visual = validate_pdf_rect(new_visual_rect)
  let user_rect = visual_rect_to_user_space(
    clean_visual,
    page_effective_box(meta),
    meta.effective_rotate,
  )
  let cur = self.raw_annotations_for_page(page_id)
  let mut found = false
  let next_arr : Array[PdfAnnotation] = Array(capacity=cur.length())
  for a in cur {
    if a.id == annot_id {
      found = true
      next_arr.push({ ..a, rect: user_rect, visual_rect: clean_visual, })
    } else {
      next_arr.push(a)
    }
  }
  guard found else {
    raise InvalidTarget(
      reason="annotation \{annot_id} not found on page \{page_id.value()}",
    )
  }
  {
    ..self,
    dirty_annotations: self.dirty_annotations.set(
      page_id.value(),
      ReadOnlyArray::from_array(next_arr),
    ),
  }
}

///|
/// Delete an existing annotation from `page_id`.
pub fn PdfState::without_annotation(
  self : PdfState,
  page_id : @base.NodeId,
  annot_id : UInt32,
) -> PdfState raise PdfError {
  guard self.page_by_id(page_id) is Some(_) else {
    raise InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  let cur = self.raw_annotations_for_page(page_id)
  let mut removed_ref : PdfObjRef? = None
  let mut found = false
  let next_arr : Array[PdfAnnotation] = Array(capacity=cur.length())
  for a in cur {
    if a.id == annot_id {
      found = true
      removed_ref = a.obj_ref
    } else {
      next_arr.push(a)
    }
  }
  guard found else {
    raise InvalidTarget(
      reason="annotation \{annot_id} not found on page \{page_id.value()}",
    )
  }
  let key = page_id.value()
  let next_deleted = match removed_ref {
    None => self.deleted_annot_refs
    Some(r) => {
      let prev = match self.deleted_annot_refs.get(key) {
        Some(list) => list
        None => []
      }
      let arr : Array[PdfObjRef] = Array(capacity=prev.length() + 1)
      let mut dup = false
      for x in prev {
        arr.push(x)
        if x == r {
          dup = true
        }
      }
      if !dup {
        arr.push(r)
      }
      self.deleted_annot_refs.set(key, ReadOnlyArray::from_array(arr))
    }
  }
  {
    ..self,
    dirty_annotations: self.dirty_annotations.set(
      key,
      ReadOnlyArray::from_array(next_arr),
    ),
    deleted_annot_refs: next_deleted,
  }
}

///|
fn lookup_form_override(
  overrides : ReadOnlyArray[(String, String)],
  name : String,
) -> String? {
  for pair in overrides {
    let (k, v) = pair
    if k == name {
      return Some(v)
    }
  }
  None
}

///|
/// Return all interactive AcroForm fields reflecting live pending values.
pub fn PdfState::form_fields(self : PdfState) -> Array[PdfFormFieldInfo] {
  let out : Array[PdfFormFieldInfo] = Array(
    capacity=self.base_form_fields.length(),
  )
  for f in self.base_form_fields {
    match lookup_form_override(self.form_overrides, f.name) {
      Some(v) => out.push({ ..f, value: v, })
      None => out.push(f)
    }
  }
  out
}

///|
/// Look up a single AcroForm field by its qualified name.
pub fn PdfState::form_field(
  self : PdfState,
  field_name : String,
) -> PdfFormFieldInfo? {
  for f in self.base_form_fields {
    if f.name == field_name {
      let v = match lookup_form_override(self.form_overrides, f.name) {
        Some(ov) => ov
        None => f.value
      }
      return Some({ ..f, value: v, })
    }
  }
  None
}

///|
/// Set an interactive AcroForm field's value, validating permissions, field kind, and options.
pub fn PdfState::with_form_field_value(
  self : PdfState,
  field_name : String,
  value : String,
) -> PdfState raise PdfError {
  guard self.form_field(field_name) is Some(field) else {
    raise InvalidTarget(reason="AcroForm field not found: '\{field_name}'")
  }
  if field.read_only {
    raise PermissionDenied(detail="AcroForm field '\{field_name}' is read-only")
  }
  if field.is_pushbutton {
    raise InvalidTarget(
      reason="AcroForm pushbutton field '\{field_name}' cannot store a value",
    )
  }
  let normalized_value = match field.field_type {
    Button => {
      let on_state = match field.on_state_name {
        Some(s) if !s.is_empty() => s
        _ => "Yes"
      }
      normalize_button_value(value, on_state)
    }
    Choice => {
      let is_editable = (field.flags & (1 << 18)) != 0
      if !is_editable && !field.options.is_empty() && !value.is_empty() {
        let mut allowed = false
        for opt in field.options {
          if opt == value {
            allowed = true
            break
          }
        }
        if !allowed {
          raise InvalidTarget(
            reason="invalid option '\{value}' for choice field '\{field_name}'",
          )
        }
      }
      value
    }
    Text => value
  }
  // Find baseline value so setting back to baseline clears the override cleanly.
  let mut base_val = ""
  for f in self.base_form_fields {
    if f.name == field_name {
      base_val = f.value
      break
    }
  }
  let next : Array[(String, String)] = []
  for pair in self.form_overrides {
    let (k, v) = pair
    if k != field_name {
      next.push((k, v))
    }
  }
  if normalized_value != base_val {
    next.push((field_name, normalized_value))
  }
  next.sort_by((a, b) => a.0.compare(b.0))
  { ..self, form_overrides: ReadOnlyArray::from_array(next), }
}

///|
/// Collect all dirty `(page_meta, target_rotation)` pairs sorted by indirect `obj_num`.
pub fn PdfState::dirty_pages(self : PdfState) -> Array[(PdfPageMeta, Int32)] {
  let entries = self.dirty_rotations.to_sorted_entries()
  let out : Array[(PdfPageMeta, Int32)] = Array(capacity=entries.length())
  for item in entries {
    let (raw_id, rot) = item
    if self.page_by_id(@base.NodeId::new(raw_id)) is Some(meta) {
      out.push((meta, rot))
    }
  }
  out.sort_by((a, b) => {
    let (ma, _) = a
    let (mb, _) = b
    ma.obj_ref.obj_num.compare(mb.obj_ref.obj_num)
  })
  out
}

///|
/// Collect all surviving pages with dirty annotations sorted by `page_ref.obj_num`.
pub fn PdfState::dirty_annotation_pages(
  self : PdfState,
) -> Array[PdfAnnotWriteSet] {
  let entries = self.dirty_annotations.to_sorted_entries()
  let out : Array[PdfAnnotWriteSet] = []
  for item in entries {
    let (raw_id, list) = item
    let pid = @base.NodeId::new(raw_id)
    guard self.page_by_id(pid) is Some(meta) else { continue }
    let annots : Array[PdfAnnotation] = Array(capacity=list.length())
    for a in list {
      annots.push(a)
    }
    let deleted : Array[PdfObjRef] = []
    if self.deleted_annot_refs.get(raw_id) is Some(del_list) {
      for r in del_list {
        deleted.push(r)
      }
    }
    out.push({
      page_id: pid,
      page_ref: meta.obj_ref,
      annotations: annots,
      deleted_obj_refs: deleted,
    })
  }
  out.sort_by((a, b) => a.page_ref.obj_num.compare(b.page_ref.obj_num))
  out
}

///|
/// Collect all dirty AcroForm field entries sorted by `field.obj_ref.obj_num`.
pub fn PdfState::dirty_form_entries(
  self : PdfState,
) -> Array[PdfFormWriteEntry] {
  let out : Array[PdfFormWriteEntry] = []
  for pair in self.form_overrides {
    let (name, new_value) = pair
    if self.form_field(name) is Some(field) {
      out.push({ field, new_value, })
    }
  }
  out.sort_by((a, b) => a.field.obj_ref.obj_num.compare(b.field.obj_ref.obj_num))
  out
}
