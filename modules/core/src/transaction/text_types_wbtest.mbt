///|
/// White-box synthetic text snapshot, block, selection, and resource-table types
/// plus synthetic-session lineage helpers retained for differential/replay tests.

///|
/// Logical text block stored inside `@sequence.PersistentSeq[TextBlock]`.
///
/// The sequence entry weight is always `text.length()` (UTF-16 code units).
/// Attached `resources` are stored in a private `FixedArray` copied on
/// construction so snapshots remain truly immutable with zero-copy reads.
#derive(Debug, Eq)
struct TextBlock {
  text : String
  resources : FixedArray[@base.ResourceId]
}

///|
/// Construct an immutable `TextBlock` with a private copy of `resources`.
fn TextBlock::new(
  text : String,
  resources~ : Array[@base.ResourceId] = [],
) -> TextBlock {
  { text, resources: FixedArray::from_array(resources), }
}

///|
/// Return the block's text content.
fn TextBlock::text(self : TextBlock) -> String {
  self.text
}

///|
/// Return the number of resource IDs attached to this block in `O(1)`.
fn TextBlock::resource_count(self : TextBlock) -> Int32 {
  self.resources.length()
}

///|
/// Return the attached resource ID at `index` in `O(1)`, or `None` if out of bounds.
fn TextBlock::resource_at(self : TextBlock, index : Int32) -> @base.ResourceId? {
  if index < 0 || index >= self.resources.length() {
    None
  } else {
    Some(self.resources[index])
  }
}

///|
/// Return whether `id` is attached to this block without allocating.
fn TextBlock::has_resource(self : TextBlock, id : @base.ResourceId) -> Bool {
  for rid in self.resources {
    if rid == id {
      return true
    }
  }
  false
}

///|
/// Return a fresh `Array` copy of the resource IDs attached to this block.
fn TextBlock::resources(self : TextBlock) -> Array[@base.ResourceId] {
  fixed_to_array(self.resources)
}

///|
/// Return the UTF-16 code-unit length of this block's text.
fn TextBlock::length(self : TextBlock) -> Int32 {
  self.text.length()
}

///|
#derive(Debug, Eq)
priv enum SelectionKind {
  Empty
  Caret(TextAnchor)
  Range(TextAnchor, TextAnchor)
}

///|
/// Immutable selection state stored inside a `Snapshot`.
///
/// A private sum type makes half-empty selections unrepresentable by construction.
#derive(Debug, Eq)
struct Selection {
  kind : SelectionKind
}

///|
/// Return an empty selection with neither anchor nor focus set.
fn Selection::empty() -> Selection {
  { kind: Empty, }
}

///|
/// Return a collapsed caret selection at `point`.
fn Selection::caret(point : TextAnchor) -> Selection {
  { kind: Caret(point), }
}

///|
/// Return a range selection from `anchor` to `focus`.
fn Selection::range(anchor~ : TextAnchor, focus~ : TextAnchor) -> Selection {
  { kind: Range(anchor, focus), }
}

///|
/// Return whether both anchor and focus are unset.
fn Selection::is_empty(self : Selection) -> Bool {
  self.kind is Empty
}

///|
/// Return the selection anchor, if present.
fn Selection::anchor(self : Selection) -> TextAnchor? {
  match self.kind {
    Empty => None
    Caret(point) => Some(point)
    Range(anchor, _) => Some(anchor)
  }
}

///|
/// Return the selection focus, if present.
fn Selection::focus(self : Selection) -> TextAnchor? {
  match self.kind {
    Empty => None
    Caret(point) => Some(point)
    Range(_, focus) => Some(focus)
  }
}

///|
/// Active logical resource entry carrying its live reference count.
#derive(Debug, Eq)
struct ResourceEntry {
  resource : @base.LogicalResourceRef
  ref_count : Int32
}

///|
/// Return the backing logical resource reference.
fn ResourceEntry::resource(self : ResourceEntry) -> @base.LogicalResourceRef {
  self.resource
}

///|
/// Return the active reference count for this resource.
fn ResourceEntry::ref_count(self : ResourceEntry) -> Int32 {
  self.ref_count
}

///|
/// Immutable persistent map tracking active `ResourceId -> (LogicalResourceRef, ref_count)`.
///
/// Resources are keyed strictly by `ResourceId` and never merged by `content_digest`,
/// preserving isolation across differing `origin` or `export_policy` values.
struct ResourceTable {
  entries : @sequence.Hamt[ResourceEntry]
  total_bytes : Int32
  total_refs : Int32
}

///|
/// Return an empty `ResourceTable`.
fn ResourceTable::empty() -> ResourceTable {
  { entries: @sequence.Hamt::empty(), total_bytes: 0, total_refs: 0, }
}

///|
/// Return the number of distinct active resources.
fn ResourceTable::active_count(self : ResourceTable) -> Int32 {
  self.entries.length()
}

///|
/// Return the summed declared byte length of all distinct active resources.
fn ResourceTable::total_bytes(self : ResourceTable) -> Int32 {
  self.total_bytes
}

///|
fn ResourceTable::total_ref_count(self : ResourceTable) -> Int32 {
  self.total_refs
}

///|
/// Look up an active resource entry by `ResourceId`.
fn ResourceTable::get(
  self : ResourceTable,
  id : @base.ResourceId,
) -> ResourceEntry? {
  self.entries.get(id.value())
}

///|
/// Return the reference count for `id`, or `0` when inactive.
fn ResourceTable::ref_count(
  self : ResourceTable,
  id : @base.ResourceId,
) -> Int32 {
  match self.entries.get(id.value()) {
    Some(entry) => entry.ref_count
    None => 0
  }
}

///|
/// Return all active resource entries in unspecified traversal order in `O(R)`.
fn ResourceTable::to_entries(self : ResourceTable) -> Array[ResourceEntry] {
  let raw = self.entries.to_entries()
  let out : Array[ResourceEntry] = Array(capacity=raw.length())
  for pair in raw {
    out.push(pair.1)
  }
  out
}

///|
/// Return all active resource entries sorted deterministically by `ResourceId`.
fn ResourceTable::to_sorted_entries(
  self : ResourceTable,
) -> Array[ResourceEntry] {
  let raw = self.entries.to_sorted_entries()
  let out : Array[ResourceEntry] = Array(capacity=raw.length())
  for pair in raw {
    out.push(pair.1)
  }
  out
}

///|
/// Return whether two active resources belong to the same isolation domain.
///
/// Raises `ResourceViolation` if either resource is not active in this table.
fn ResourceTable::same_isolation_domain(
  self : ResourceTable,
  a : @base.ResourceId,
  b : @base.ResourceId,
) -> Bool raise @base.CoreError {
  let ea = match self.entries.get(a.value()) {
    Some(e) => e
    None =>
      raise @base.ResourceViolation(
        reason="resource is not active",
        resource=Some(a),
      )
  }
  let eb = match self.entries.get(b.value()) {
    Some(e) => e
    None =>
      raise @base.ResourceViolation(
        reason="resource is not active",
        resource=Some(b),
      )
  }
  @base.same_isolation_domain(ea.resource, eb.resource)
}

///|
/// Structural equality over active resource entries in canonical ID order.
impl Eq for ResourceTable with fn equal(
  self : ResourceTable,
  other : ResourceTable,
) -> Bool {
  if self.entries.length() != other.entries.length() ||
    self.total_bytes != other.total_bytes ||
    self.total_refs != other.total_refs {
    return false
  }
  self.to_sorted_entries() == other.to_sorted_entries()
}

///|
/// Debug representation displaying canonical sorted resource entries.
impl Debug for ResourceTable with fn to_repr(self) {
  Debug::to_repr(self.to_sorted_entries())
}

///|
fn checked_add_bytes(
  a : Int32,
  b : Int32,
  id : @base.ResourceId,
) -> Int32 raise @base.CoreError {
  if a < 0 || b < 0 || b > MAX_INT32 - a {
    raise @base.BudgetExceeded(kind="bytes", actual=MAX_INT32, limit=MAX_INT32)
  }
  let _ = id
  a + b
}

///|
/// Increment the reference count of `resource` in a new immutable `ResourceTable`.
///
/// Rejects collisions where an active `ResourceId` is reused with a different
/// `LogicalResourceRef` (including differing origin, export policy, digest, or length).
fn ResourceTable::retain(
  self : ResourceTable,
  resource : @base.LogicalResourceRef,
) -> ResourceTable raise @base.CoreError {
  if self.total_refs >= MAX_INT32 {
    raise @base.ResourceViolation(
      reason="total resource reference count overflow",
      resource=Some(resource.id()),
    )
  }
  let key = resource.id().value()
  match self.entries.get(key) {
    None => {
      let next_bytes = checked_add_bytes(
        self.total_bytes,
        resource.byte_length(),
        resource.id(),
      )
      let next_entries = self.entries.set(key, { resource, ref_count: 1, })
      {
        entries: next_entries,
        total_bytes: next_bytes,
        total_refs: self.total_refs + 1,
      }
    }
    Some(existing) => {
      if existing.resource != resource {
        raise @base.ResourceViolation(
          reason="resource id collision across incompatible metadata or isolation domain",
          resource=Some(resource.id()),
        )
      }
      if existing.ref_count >= MAX_INT32 {
        raise @base.ResourceViolation(
          reason="resource reference count overflow",
          resource=Some(resource.id()),
        )
      }
      let next_entries = self.entries.set(key, {
        resource: existing.resource,
        ref_count: existing.ref_count + 1,
      })
      {
        entries: next_entries,
        total_bytes: self.total_bytes,
        total_refs: self.total_refs + 1,
      }
    }
  }
}

///|
/// Increment the reference count of an already-active resource by ID.
fn ResourceTable::retain_existing(
  self : ResourceTable,
  id : @base.ResourceId,
) -> ResourceTable raise @base.CoreError {
  match self.entries.get(id.value()) {
    None =>
      raise @base.ResourceViolation(
        reason="cannot retain inactive resource",
        resource=Some(id),
      )
    Some(existing) => self.retain(existing.resource)
  }
}

///|
/// Decrement the reference count of `id`, removing the entry when it reaches zero.
fn ResourceTable::release(
  self : ResourceTable,
  id : @base.ResourceId,
) -> ResourceTable raise @base.CoreError {
  let key = id.value()
  match self.entries.get(key) {
    None =>
      raise @base.ResourceViolation(
        reason="cannot release inactive resource",
        resource=Some(id),
      )
    Some(existing) => {
      let next_refs = if self.total_refs <= 0 { 0 } else { self.total_refs - 1 }
      if existing.ref_count <= 1 {
        let next_entries = self.entries.remove(key)
        let next_bytes = self.total_bytes - existing.resource.byte_length()
        {
          entries: next_entries,
          total_bytes: if next_bytes < 0 {
            0
          } else {
            next_bytes
          },
          total_refs: next_refs,
        }
      } else {
        let next_entries = self.entries.set(key, {
          resource: existing.resource,
          ref_count: existing.ref_count - 1,
        })
        {
          entries: next_entries,
          total_bytes: self.total_bytes,
          total_refs: next_refs,
        }
      }
    }
  }
}

///|
/// Immutable document state snapshot sharing persistent sequence and resource trees.
struct Snapshot {
  doc_id : @base.DocumentId
  origin_digest : String
  version_id : @base.VersionId
  revision : @base.Revision
  content_revision : @base.ContentRevision
  state_identity : StateIdentity
  max_node_id : @base.NodeId
  max_node_rev : @base.NodeRev
  max_resource_id : @base.ResourceId
  total_block_resource_refs : Int32
  blocks : @sequence.PersistentSeq[TextBlock]
  selection : Selection
  resources : ResourceTable
}

///|
/// Structural equality over all snapshot fields and ordered block entries.
impl Eq for Snapshot with fn equal(self : Snapshot, other : Snapshot) -> Bool {
  self.doc_id == other.doc_id &&
  self.origin_digest == other.origin_digest &&
  self.version_id == other.version_id &&
  self.revision == other.revision &&
  self.content_revision == other.content_revision &&
  self.state_identity == other.state_identity &&
  self.max_node_id == other.max_node_id &&
  self.max_node_rev == other.max_node_rev &&
  self.max_resource_id == other.max_resource_id &&
  self.total_block_resource_refs == other.total_block_resource_refs &&
  self.selection == other.selection &&
  self.resources == other.resources &&
  self.blocks.to_array() == other.blocks.to_array()
}

///|
/// Debug representation displaying snapshot metadata, ordered blocks, selection, and resources.
impl Debug for Snapshot with fn to_repr(self) {
  Debug::to_repr(
    (
      self.doc_id,
      self.origin_digest,
      self.version_id,
      self.revision,
      self.content_revision,
      self.state_identity,
      self.blocks.to_array(),
      self.selection,
      self.resources,
    ),
  )
}

///|
/// Return the snapshot's history-chained opaque `StateIdentity`.
fn Snapshot::state_identity(self : Snapshot) -> StateIdentity {
  self.state_identity
}

///|
/// Verify every resource reference across `snapshot.blocks` matches
/// `snapshot.resources` with exact reference counts and no zero-ref or
/// unreferenced orphan entries. Raises `ResourceViolation` on corruption.
fn verify_snapshot_resources(snapshot : Snapshot) -> Unit raise @base.CoreError {
  if snapshot.total_block_resource_refs != snapshot.resources.total_ref_count() {
    raise @base.ResourceViolation(
      reason="snapshot resource reference total mismatch: blocks=\{snapshot.total_block_resource_refs}, table=\{snapshot.resources.total_ref_count()}",
      resource=None,
    )
  }
  let counts : Map[UInt64, Int32] = Map([])
  let mut counted_refs = 0
  let entries = snapshot.blocks.to_array()
  for entry in entries {
    for rid in entry.payload.resources {
      let key = rid.value()
      if !snapshot.resources.entries.contains(key) {
        raise @base.ResourceViolation(
          reason="snapshot block references missing resource",
          resource=Some(rid),
        )
      }
      let prev = match counts.get(key) {
        Some(c) => c
        None => 0
      }
      if prev >= MAX_INT32 {
        raise @base.ResourceViolation(
          reason="snapshot resource reference count overflow",
          resource=Some(rid),
        )
      }
      counts[key] = prev + 1
      counted_refs += 1
    }
  }
  if counted_refs != snapshot.total_block_resource_refs {
    raise @base.ResourceViolation(
      reason="snapshot block resource reference count mismatch",
      resource=None,
    )
  }
  let table_entries = snapshot.resources.to_entries()
  let mut table_refs = 0
  let mut table_bytes = 0
  for entry in table_entries {
    let rid = entry.resource.id()
    if entry.ref_count <= 0 {
      raise @base.ResourceViolation(
        reason="snapshot resource table contains zero-ref orphan entry",
        resource=Some(rid),
      )
    }
    match counts.get(rid.value()) {
      Some(c) =>
        if c != entry.ref_count {
          raise @base.ResourceViolation(
            reason="snapshot resource ref_count mismatch: table=\{entry.ref_count}, blocks=\{c}",
            resource=Some(rid),
          )
        }
      None =>
        raise @base.ResourceViolation(
          reason="snapshot resource table contains unreferenced orphan entry",
          resource=Some(rid),
        )
    }
    if table_refs > MAX_INT32 - entry.ref_count {
      raise @base.ResourceViolation(
        reason="snapshot resource table total_refs overflow",
        resource=Some(rid),
      )
    }
    table_refs += entry.ref_count
    table_bytes = checked_add_bytes(
      table_bytes,
      entry.resource.byte_length(),
      rid,
    )
  }
  if table_refs != snapshot.resources.total_ref_count() {
    raise @base.ResourceViolation(
      reason="snapshot resource table total_refs mismatch",
      resource=None,
    )
  }
  if table_bytes != snapshot.resources.total_bytes() {
    raise @base.ResourceViolation(
      reason="snapshot resource table total_bytes mismatch",
      resource=None,
    )
  }
}

///|
/// Return the snapshot's version DAG identifier.
fn Snapshot::version_id(self : Snapshot) -> @base.VersionId {
  self.version_id
}

///|
/// Return the monotonic commit sequence number (`Revision`).
fn Snapshot::revision(self : Snapshot) -> @base.Revision {
  self.revision
}

///|
/// Return the content revision (unchanged across selection-only commits).
fn Snapshot::content_revision(self : Snapshot) -> @base.ContentRevision {
  self.content_revision
}

///|
/// Return the persistent block sequence.
fn Snapshot::blocks(self : Snapshot) -> @sequence.PersistentSeq[TextBlock] {
  self.blocks
}

///|
/// Return the number of blocks in this snapshot.
fn Snapshot::block_count(self : Snapshot) -> Int32 {
  self.blocks.length()
}

///|
/// Return total UTF-16 code units across all blocks as `Int64`.
fn Snapshot::total_weight(self : Snapshot) -> Int64 {
  self.blocks.total_weight()
}

///|
/// Return the sequence entry at positional `rank`, if in bounds.
fn Snapshot::get_block(
  self : Snapshot,
  rank : Int32,
) -> @sequence.SeqEntry[TextBlock]? {
  self.blocks.get_by_rank(rank)
}

///|
/// Return the sequence entry with identity `node_id`, if live.
fn Snapshot::get_block_by_id(
  self : Snapshot,
  node_id : @base.NodeId,
) -> @sequence.SeqEntry[TextBlock]? {
  self.blocks.get_by_id(node_id)
}

///|
/// Return the ordered plain-text contents of all blocks.
fn Snapshot::block_texts(self : Snapshot) -> Array[String] {
  let entries = self.blocks.to_array()
  let out : Array[String] = Array(capacity=entries.length())
  for entry in entries {
    out.push(entry.payload.text)
  }
  out
}

///|
/// Return the snapshot's selection.
fn Snapshot::selection(self : Snapshot) -> Selection {
  self.selection
}

///|
/// Return the snapshot's active logical resource table.
fn Snapshot::resources(self : Snapshot) -> ResourceTable {
  self.resources
}

///|
/// Return the number of distinct active logical resources in this snapshot.
fn Snapshot::active_resource_count(self : Snapshot) -> Int32 {
  self.resources.active_count()
}

///|
/// Return the total declared byte length of active logical resources.
fn Snapshot::active_resource_bytes(self : Snapshot) -> Int32 {
  self.resources.total_bytes()
}

///|
/// Validate `anchor` against `snapshot` (existence, exact `captured_rev`, and
/// UTF-16 offset bounds) and return `(rank, offset)`.
///
/// Raises `InvalidAnchor` if the target node is missing or offset is invalid,
/// or `CandidateConflict` if `anchor.captured_rev` no longer matches the node.
fn resolve_anchor(
  snapshot : Snapshot,
  anchor : TextAnchor,
) -> (Int32, Int32) raise @base.CoreError {
  resolve_anchor_in_seq(snapshot.blocks, anchor)
}

///|
fn resolve_anchor_in_seq(
  blocks : @sequence.PersistentSeq[TextBlock],
  anchor : TextAnchor,
) -> (Int32, Int32) raise @base.CoreError {
  let rank = match blocks.locate_by_id(anchor.node_id) {
    Some(r) => r
    None =>
      raise @base.InvalidAnchor(
        reason="anchor target node does not exist",
        node=anchor.node_id,
      )
  }
  let entry = match blocks.get_by_rank(rank) {
    Some(e) => e
    None =>
      raise @base.InvalidAnchor(
        reason="anchor target node could not be loaded",
        node=anchor.node_id,
      )
  }
  if entry.rev != anchor.captured_rev {
    raise @base.CandidateConflict(
      reason="anchor revision mismatch",
      target=Some(anchor.node_id),
      expected_rev=Some(anchor.captured_rev),
      actual_rev=Some(entry.rev),
    )
  }
  let len = entry.payload.text.length()
  if anchor.offset < 0 || anchor.offset > len {
    raise @base.InvalidAnchor(
      reason="anchor offset \{anchor.offset} out of range 0..=\{len}",
      node=anchor.node_id,
    )
  }
  require_anchor_utf16_boundary(
    entry.payload.text,
    anchor.offset,
    node_id=anchor.node_id,
  )
  (rank, anchor.offset)
}

///|
fn validate_anchor_rev_in_seq(
  blocks : @sequence.PersistentSeq[TextBlock],
  anchor : TextAnchor,
) -> Unit raise @base.CoreError {
  ignore(resolve_anchor_in_seq(blocks, anchor))
}

///|
fn validate_selection_rev_in_seq(
  blocks : @sequence.PersistentSeq[TextBlock],
  selection : Selection,
) -> Unit raise @base.CoreError {
  match selection.kind {
    Empty => ()
    Caret(point) => validate_anchor_rev_in_seq(blocks, point)
    Range(anchor, focus) => {
      validate_anchor_rev_in_seq(blocks, anchor)
      validate_anchor_rev_in_seq(blocks, focus)
    }
  }
}

///|
/// Verify snapshot resource accounting, block UTF-16 validity, and selection resolvability.
fn verify_snapshot_integrity(snapshot : Snapshot) -> Unit raise @base.CoreError {
  verify_snapshot_resources(snapshot)
  for entry in snapshot.blocks.to_array() {
    validate_utf16_text(entry.payload.text)
  }
  validate_selection_rev_in_seq(snapshot.blocks, snapshot.selection)
}

///|
let next_lineage_id : Ref[UInt64] = Ref(1UL)

///|
fn alloc_lineage_id() -> UInt64 raise @base.CoreError {
  let id = next_lineage_id.val
  if id == 0xFFFF_FFFF_FFFF_FFFFUL {
    raise exhausted_identity_error("lineage_id")
  }
  next_lineage_id.val = id + 1UL
  id
}

///|
/// Ensure future allocations stay strictly above `floor`.
fn advance_counter(
  cur : UInt64,
  floor : UInt64,
  kind : String,
) -> UInt64 raise @base.CoreError {
  let min_next = checked_after_u64(floor, kind)
  if cur < min_next {
    min_next
  } else {
    cur
  }
}

///|
/// Advance internal counters past every high-water mark stored in `snapshot` in `O(1)`.
fn IdentityAllocator::advance_past_snapshot(
  self : IdentityAllocator,
  snapshot : Snapshot,
) -> Unit raise @base.CoreError {
  self.next_version_id = advance_counter(
    self.next_version_id,
    snapshot.version_id.value(),
    "version_id",
  )
  self.next_revision = advance_counter(
    self.next_revision,
    snapshot.revision.value(),
    "revision",
  )
  self.next_content_revision = advance_counter(
    self.next_content_revision,
    snapshot.content_revision.value(),
    "content_revision",
  )
  self.next_node_id = advance_counter(
    self.next_node_id,
    snapshot.max_node_id.value(),
    "node_id",
  )
  self.next_node_rev = advance_counter(
    self.next_node_rev,
    snapshot.max_node_rev.value(),
    "node_rev",
  )
  self.next_resource_id = advance_counter(
    self.next_resource_id,
    snapshot.max_resource_id.value(),
    "resource_id",
  )
}

///|
/// Ensure the allocator stays past an externally supplied `ResourceId`.
fn IdentityAllocator::observe_resource_id(
  self : IdentityAllocator,
  id : @base.ResourceId,
) -> Unit raise @base.CoreError {
  self.next_resource_id = advance_counter(
    self.next_resource_id,
    id.value(),
    "resource_id",
  )
}

///|
fn VersionLineage::known_count(self : VersionLineage) -> Int32 {
  self.nodes.length()
}

///|
fn VersionLineage::contains(
  self : VersionLineage,
  version : @base.VersionId,
) -> Bool {
  self.nodes.contains(version.value())
}

///|
/// Prune history in a single `O(H)` pass so only `keep_from` and its known
/// descendants remain. Clears `keep_from`'s parent pointer and marks lineage
/// truncated so pre-truncation versions can never be accepted as ancestors.
fn VersionLineage::truncate_below(
  self : VersionLineage,
  keep_from : @base.VersionId,
) -> Unit raise @base.CoreError {
  let keep_key = keep_from.value()
  if !self.nodes.contains(keep_key) {
    raise @base.CandidateConflict(
      reason="cannot truncate to unknown version",
      target=None,
      expected_rev=None,
      actual_rev=None,
    )
  }
  let all = self.nodes.to_entries()
  let children : Map[UInt64, Array[UInt64]] = Map([])
  for pair in all {
    match pair.1.parent {
      Some(p) => {
        let pk = p.value()
        match children.get(pk) {
          Some(list) => list.push(pair.0)
          None => children[pk] = [pair.0]
        }
      }
      None => ()
    }
  }
  let mut next : @sequence.Hamt[LineageNode] = @sequence.Hamt::empty()
  next = next.set(keep_key, { parent: None, })
  let stack : Array[UInt64] = [keep_key]
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    match children.get(cur) {
      Some(kids) => {
        let cur_vid = @base.VersionId::new(cur)
        for kid in kids {
          if !next.contains(kid) {
            next = next.set(kid, { parent: Some(cur_vid), })
            stack.push(kid)
          }
        }
      }
      None => ()
    }
  }
  self.nodes = next
}
