///|
/// Immutable PDF page metadata and persistent state backed by `core/sequence`.
///
/// Page lookups and rotation updates run in O(log P) without cloning page arrays.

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
/// `dirty_rotations` maps `page_id.value()` -> normalized rotation `0 | 90 | 180 | 270`.
pub struct PdfState {
  pages : @sequence.PersistentSeq[PdfPageSlot]
  dirty_rotations : @sequence.Hamt[Int32]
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
) -> PdfState raise PdfError {
  let entries : Array[@sequence.SeqEntry[PdfPageSlot]] = Array(
    capacity=pages.length(),
  )
  let init_rev = @base.NodeRev::new(1UL)
  for page in pages {
    entries.push(
      @sequence.SeqEntry::new(page.page_id, init_rev, 1, { meta: page, }),
    )
  }
  let seq = @sequence.PersistentSeq::from_array(entries) catch {
    err => raise core_error_to_pdf(err)
  }
  {
    pages: seq,
    dirty_rotations: @sequence.Hamt::empty(),
    security,
    source_version,
    doc_id,
  }
}

///|
fn resolve_meta(
  meta : PdfPageMeta,
  dirty_rotations : @sequence.Hamt[Int32],
) -> PdfPageMeta {
  match dirty_rotations.get(meta.page_id.value()) {
    Some(rot) => meta.with_effective_rotate(rot)
    None => meta
  }
}

///|
/// Return total page count in O(1).
pub fn PdfState::page_count(self : PdfState) -> Int32 {
  self.pages.length()
}

///|
/// Return page metadata at 0-based `index` in O(log P), reflecting pending dirty rotations.
pub fn PdfState::page_at(self : PdfState, index : Int32) -> PdfPageMeta? {
  match self.pages.get_by_rank(index) {
    Some(entry) => Some(resolve_meta(entry.payload.meta, self.dirty_rotations))
    None => None
  }
}

///|
/// Return page metadata for `page_id` in O(log P), reflecting pending dirty rotations.
pub fn PdfState::page_by_id(
  self : PdfState,
  page_id : @base.NodeId,
) -> PdfPageMeta? {
  match self.pages.get_by_id(page_id) {
    Some(entry) => Some(resolve_meta(entry.payload.meta, self.dirty_rotations))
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
/// Return sorted `(page_id_raw, rotation)` entries for deterministic hashing and replay.
pub fn PdfState::dirty_rotation_entries(
  self : PdfState,
) -> Array[(UInt64, Int32)] {
  self.dirty_rotations.to_sorted_entries()
}

///|
/// Return a new `PdfState` with `page_id` rotated to `rotation` in O(log P).
/// Never clones the page sequence. Clears the dirty marker if `rotation` equals the
/// original baseline `effective_rotate` of that page.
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
  {
    pages: self.pages,
    dirty_rotations: next_dirty,
    security: self.security,
    source_version: self.source_version,
    doc_id: self.doc_id,
  }
}

///|
/// Collect all dirty `(page_meta, target_rotation)` pairs sorted by indirect `obj_num`.
pub fn PdfState::dirty_pages(self : PdfState) -> Array[(PdfPageMeta, Int32)] {
  let entries = self.dirty_rotations.to_sorted_entries()
  let out : Array[(PdfPageMeta, Int32)] = Array(capacity=entries.length())
  for item in entries {
    let (raw_id, rot) = item
    if self.pages.get_by_id(@base.NodeId::new(raw_id)) is Some(entry) {
      out.push((entry.payload.meta.with_effective_rotate(rot), rot))
    }
  }
  out.sort_by((a, b) => {
    let (ma, _) = a
    let (mb, _) = b
    ma.obj_ref.obj_num.compare(mb.obj_ref.obj_num)
  })
  out
}
