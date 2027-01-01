///|
priv struct BufferSlot {
  bytes : Bytes
  byte_len : Int32
  mut ref_count : Int32
}

///|
priv struct FaceRecord {
  source_face : SourceFace
  mut content_face : ContentFace?
  mut trust_level : TrustLevel
  mut permissions : FontPermissions
  mut resident : Bool
  mut last_access : Int64
  pins : Map[String, PinScope]
}

///|
priv struct InstanceRecord {
  source_face : SourceFace
  instance : FontInstance
}

///|
struct FontRegistry {
  mut budget : FontBudget
  mut catalog_epoch : Int32
  mut font_epoch : Int32
  mut next_face_id : Int32
  mut next_instance_id : Int32
  mut access_clock : Int64
  buffers : Map[String, BufferSlot]
  source_handles : Map[SourceFace, FaceHandle]
  faces : Map[FaceHandle, FaceRecord]
  instances : Map[InstanceHandle, InstanceRecord]
  failed_sources : Map[SourceFace, String]
  failed_contents : Map[ContentFace, String]
}

///|
pub fn FontRegistry::new(budget : FontBudget) -> FontRegistry {
  {
    budget,
    catalog_epoch: 0,
    font_epoch: 0,
    next_face_id: 1,
    next_instance_id: 1,
    access_clock: 0L,
    buffers: Map([]),
    source_handles: Map([]),
    faces: Map([]),
    instances: Map([]),
    failed_sources: Map([]),
    failed_contents: Map([]),
  }
}

///|
fn scope_tag(scope : PinScope) -> String {
  match scope {
    Layout => "L"
    Draw => "D"
    Export => "E"
    Pending => "P"
  }
}

///|
fn pin_key(scope : PinScope, owner_id : String) -> String {
  scope_tag(scope) + ":" + owner_id
}

///|
fn FontRegistry::next_clock(self : FontRegistry) -> Int64 {
  self.access_clock += 1L
  self.access_clock
}

///|
pub fn FontRegistry::catalog_epoch(self : FontRegistry) -> Int32 {
  self.catalog_epoch
}

///|
pub fn FontRegistry::bump_catalog_epoch(self : FontRegistry) -> Int32 {
  self.catalog_epoch += 1
  self.catalog_epoch
}

///|
pub fn FontRegistry::font_epoch(self : FontRegistry) -> Int32 {
  self.font_epoch
}

///|
pub fn FontRegistry::set_budget(
  self : FontRegistry,
  budget : FontBudget,
) -> Unit {
  self.budget = budget
}

///|
pub fn FontRegistry::bump_font_epoch(self : FontRegistry) -> Int32 {
  self.font_epoch += 1
  self.font_epoch
}

///|
pub fn FontRegistry::register_source_face(
  self : FontRegistry,
  source_face : SourceFace,
  trust_level : TrustLevel,
  permissions : FontPermissions,
  content_face : ContentFace?,
) -> FaceHandle {
  match self.source_handles.get(source_face) {
    Some(handle) => {
      if self.faces.get(handle) is Some(rec) {
        let content_changed = rec.content_face != content_face
        rec.trust_level = trust_level
        rec.permissions = permissions
        rec.content_face = content_face
        if content_changed {
          self.font_epoch += 1
        }
      }
      handle
    }
    None => {
      let handle = FaceHandle(self.next_face_id)
      self.next_face_id += 1
      self.source_handles[source_face] = handle
      self.faces[handle] = {
        source_face,
        content_face,
        trust_level,
        permissions,
        resident: false,
        last_access: self.next_clock(),
        pins: Map([]),
      }
      handle
    }
  }
}

///|
pub fn FontRegistry::register_instance(
  self : FontRegistry,
  face_handle : FaceHandle,
  instance : FontInstance,
) -> InstanceHandle raise @base.CoreError {
  guard self.faces.get(face_handle) is Some(rec) else {
    raise @base.InvalidTarget(reason="font-unknown-handle: Unknown FaceHandle")
  }
  let handle = InstanceHandle(self.next_instance_id)
  self.next_instance_id += 1
  self.instances[handle] = { source_face: rec.source_face, instance, }
  handle
}

///|
pub fn FontRegistry::resident_face_count(self : FontRegistry) -> Int32 {
  let mut count = 0
  for _, rec in self.faces {
    if rec.resident {
      count += 1
    }
  }
  count
}

///|
pub fn FontRegistry::resident_bytes(self : FontRegistry) -> Int64 {
  let mut total = 0L
  for _, slot in self.buffers {
    total += slot.byte_len.to_int64()
  }
  total
}

///|
fn FontRegistry::release_buffer_ref(
  self : FontRegistry,
  sfnt_key : String,
) -> Unit {
  if self.buffers.get(sfnt_key) is Some(slot) {
    slot.ref_count -= 1
    if slot.ref_count <= 0 {
      self.buffers.remove(sfnt_key)
    }
  }
}

///|
fn FontRegistry::evict_one_unpinned(
  self : FontRegistry,
  protected_handle : FaceHandle,
) -> Bool {
  let mut victim : FaceHandle? = None
  let mut oldest = 0L
  for handle, rec in self.faces {
    if !rec.resident || handle == protected_handle || !rec.pins.is_empty() {
      continue
    }
    if victim is None || rec.last_access < oldest {
      victim = Some(handle)
      oldest = rec.last_access
    }
  }
  match victim {
    None => false
    Some(handle) => {
      if self.faces.get(handle) is Some(rec) {
        rec.resident = false
        if rec.content_face is Some(cf) {
          self.release_buffer_ref(cf.sfnt_key)
        }
      }
      true
    }
  }
}

///|
/// Installs or reloads the backing buffer for `face_handle`.
/// Multiple TTC faces sharing the same `sfnt_key` share one ref-counted buffer.
/// Unpinned LRU entries are evicted to satisfy face-count and resident-byte budgets.
/// Pure reloads of the same `ContentFace` do not increment `font_epoch`.
pub fn FontRegistry::install_buffer(
  self : FontRegistry,
  face_handle : FaceHandle,
  content_face : ContentFace,
  bytes : Bytes,
) -> Unit raise @base.CoreError {
  guard self.faces.get(face_handle) is Some(rec) else {
    raise @base.InvalidTarget(reason="font-unknown-handle: Unknown FaceHandle")
  }
  if self.failed_sources.contains(rec.source_face) {
    raise @base.ResourceViolation(
      reason="font-source-failed: SourceFace is isolated due to prior failure",
      resource=None,
    )
  }
  if self.failed_contents.contains(content_face) {
    raise @base.ResourceViolation(
      reason="font-content-failed: ContentFace is isolated due to prior invalid content",
      resource=None,
    )
  }
  let prev_resident = rec.resident
  let prev_content = rec.content_face
  let prev_access = rec.last_access
  let already_has_key = self.buffers.contains(content_face.sfnt_key)
  let new_buffer_bytes = if already_has_key {
    0L
  } else {
    bytes.length().to_int64()
  }
  let new_face_delta = if prev_resident { 0 } else { 1 }
  let max_bytes = self.budget.max_resident_bytes.to_int64()
  if new_buffer_bytes > max_bytes {
    raise @base.BudgetExceeded(
      kind="font-resident-bytes",
      actual=bytes.length(),
      limit=self.budget.max_resident_bytes,
    )
  }
  // Evict unpinned LRU entries before mutating the target record so failures roll back cleanly.
  while self.resident_face_count() + new_face_delta >
        self.budget.max_active_faces_per_doc ||
        self.resident_bytes() + new_buffer_bytes > max_bytes {
    if !self.evict_one_unpinned(face_handle) {
      let current_bytes = self.resident_bytes()
      if self.resident_face_count() + new_face_delta >
        self.budget.max_active_faces_per_doc {
        raise @base.BudgetExceeded(
          kind="font-active-faces",
          actual=self.resident_face_count() + new_face_delta,
          limit=self.budget.max_active_faces_per_doc,
        )
      }
      raise @base.BudgetExceeded(
        kind="font-resident-bytes",
        actual=(current_bytes + new_buffer_bytes).to_int(),
        limit=self.budget.max_resident_bytes,
      )
    }
  }
  if prev_resident &&
    prev_content is Some(old_cf) &&
    old_cf.sfnt_key != content_face.sfnt_key {
    self.release_buffer_ref(old_cf.sfnt_key)
  }
  let same_resident_key = prev_resident &&
    prev_content is Some(old_cf) &&
    old_cf.sfnt_key == content_face.sfnt_key
  if !same_resident_key {
    match self.buffers.get(content_face.sfnt_key) {
      Some(slot) => slot.ref_count += 1
      None =>
        self.buffers[content_face.sfnt_key] = {
          bytes,
          byte_len: bytes.length(),
          ref_count: 1,
        }
    }
  }
  let content_changed = prev_content is Some(old_cf) && old_cf != content_face
  rec.content_face = Some(content_face)
  rec.resident = true
  rec.last_access = if prev_access >= self.access_clock {
    prev_access + 1L
  } else {
    self.next_clock()
  }
  if content_changed {
    self.font_epoch += 1
  }
}

///|
pub fn FontRegistry::touch(
  self : FontRegistry,
  face_handle : FaceHandle,
) -> Unit {
  if self.faces.get(face_handle) is Some(rec) {
    rec.last_access = self.next_clock()
  }
}

///|
pub fn FontRegistry::pin(
  self : FontRegistry,
  face_handle : FaceHandle,
  scope : PinScope,
  owner_id : String,
) -> Unit raise @base.CoreError {
  guard self.faces.get(face_handle) is Some(rec) else {
    raise @base.InvalidTarget(reason="font-unknown-handle: Unknown FaceHandle")
  }
  rec.pins[pin_key(scope, owner_id)] = scope
  rec.last_access = self.next_clock()
}

///|
pub fn FontRegistry::unpin(
  self : FontRegistry,
  face_handle : FaceHandle,
  scope : PinScope,
  owner_id : String,
) -> Unit {
  if self.faces.get(face_handle) is Some(rec) {
    rec.pins.remove(pin_key(scope, owner_id))
  }
}

///|
pub fn FontRegistry::unpin_owner(
  self : FontRegistry,
  scope : PinScope,
  owner_id : String,
) -> Unit {
  let key = pin_key(scope, owner_id)
  for _, rec in self.faces {
    rec.pins.remove(key)
  }
}

///|
pub fn FontRegistry::is_pinned(
  self : FontRegistry,
  face_handle : FaceHandle,
) -> Bool {
  match self.faces.get(face_handle) {
    Some(rec) => !rec.pins.is_empty()
    None => false
  }
}

///|
pub fn FontRegistry::is_resident(
  self : FontRegistry,
  face_handle : FaceHandle,
) -> Bool {
  match self.faces.get(face_handle) {
    Some(rec) => rec.resident
    None => false
  }
}

///|
pub fn FontRegistry::get_buffer(
  self : FontRegistry,
  sfnt_key : String,
) -> Bytes? {
  match self.buffers.get(sfnt_key) {
    Some(slot) => Some(slot.bytes)
    None => None
  }
}

///|
pub fn FontRegistry::buffer_ref_count(
  self : FontRegistry,
  sfnt_key : String,
) -> Int32 {
  match self.buffers.get(sfnt_key) {
    Some(slot) => slot.ref_count
    None => 0
  }
}

///|
pub fn FontRegistry::face_handle_info(
  self : FontRegistry,
  face_handle : FaceHandle,
) -> (SourceFace, ContentFace?, TrustLevel, FontPermissions, Bool)? {
  match self.faces.get(face_handle) {
    Some(rec) =>
      Some(
        (
          rec.source_face,
          rec.content_face,
          rec.trust_level,
          rec.permissions,
          rec.resident,
        ),
      )
    None => None
  }
}

///|
pub fn FontRegistry::instance_info(
  self : FontRegistry,
  instance_handle : InstanceHandle,
) -> (SourceFace, FontInstance)? {
  match self.instances.get(instance_handle) {
    Some(rec) => Some((rec.source_face, rec.instance))
    None => None
  }
}

///|
pub fn FontRegistry::mark_source_failed(
  self : FontRegistry,
  source_face : SourceFace,
  reason : String,
) -> Unit {
  self.failed_sources[source_face] = reason
}

///|
pub fn FontRegistry::mark_content_failed(
  self : FontRegistry,
  content_face : ContentFace,
  reason : String,
) -> Unit {
  self.failed_contents[content_face] = reason
}

///|
pub fn FontRegistry::source_failure(
  self : FontRegistry,
  source_face : SourceFace,
) -> String? {
  self.failed_sources.get(source_face)
}

///|
pub fn FontRegistry::content_failure(
  self : FontRegistry,
  content_face : ContentFace,
) -> String? {
  self.failed_contents.get(content_face)
}

///|
/// Computes a durable cross-worker snapshot ID from sorted durable identities.
/// Never incorporates session-local `FaceHandle` or `InstanceHandle` numbers.
pub fn FontRegistry::snapshot_id(
  self : FontRegistry,
  handles : Array[InstanceHandle],
) -> String raise @base.CoreError {
  let parts : Array[String] = []
  for handle in handles {
    guard self.instances.get(handle) is Some(rec) else {
      raise @base.InvalidTarget(
        reason="font-unknown-handle: Unknown InstanceHandle",
      )
    }
    let coords = rec.instance.design_coords.copy()
    coords.sort_by((a, b) => a.tag.compare(b.tag))
    let coord_items : Array[String] = []
    for c in coords {
      coord_items.push(c.tag + "=" + c.value.to_string())
    }
    let entry = rec.source_face.source_key +
      "\t" +
      rec.source_face.face_id +
      "\t" +
      rec.instance.content_face.sfnt_key +
      "\t" +
      rec.instance.content_face.face_index.to_string() +
      "\t" +
      coord_items.join(",")
    parts.push(entry)
  }
  parts.sort()
  let dedup : Array[String] = []
  for part in parts {
    if dedup.is_empty() || dedup[dedup.length() - 1] != part {
      dedup.push(part)
    }
  }
  sha256_hex(@utf8.encode(dedup.join("\n")))
}
