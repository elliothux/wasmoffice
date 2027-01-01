///|
/// Core immutable snapshot, block, anchor, selection, and resource-table types
/// for `wasmoffice/core/transaction`.

///|
const MAX_INT32 : Int = 2147483647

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
pub fn TextBlock::new(
  text : String,
  resources? : Array[@base.ResourceId] = [],
) -> TextBlock {
  { text, resources: FixedArray::from_array(resources) }
}

///|
/// Return the block's text content.
pub fn TextBlock::text(self : TextBlock) -> String {
  self.text
}

///|
/// Return the number of resource IDs attached to this block in `O(1)`.
pub fn TextBlock::resource_count(self : TextBlock) -> Int {
  self.resources.length()
}

///|
/// Return the attached resource ID at `index` in `O(1)`, or `None` if out of bounds.
pub fn TextBlock::resource_at(
  self : TextBlock,
  index : Int,
) -> @base.ResourceId? {
  if index < 0 || index >= self.resources.length() {
    None
  } else {
    Some(self.resources[index])
  }
}

///|
/// Return whether `id` is attached to this block without allocating.
pub fn TextBlock::has_resource(
  self : TextBlock,
  id : @base.ResourceId,
) -> Bool {
  for rid in self.resources {
    if rid == id {
      return true
    }
  }
  false
}

///|
/// Return a fresh `Array` copy of the resource IDs attached to this block.
pub fn TextBlock::resources(self : TextBlock) -> Array[@base.ResourceId] {
  fixed_to_array(self.resources)
}

///|
/// Return the UTF-16 code-unit length of this block's text.
pub fn TextBlock::length(self : TextBlock) -> Int {
  self.text.length()
}

///|
/// Directional stickiness of a `TextAnchor` relative to insertions at its offset.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum AnchorAffinity {
  Before
  After
}

///|
/// Stable text anchor bound to a logical `NodeId` and UTF-16 offset.
///
/// `captured_rev` records the node revision observed when the anchor was created.
#derive(Debug, Eq, Compare, Hash)
struct TextAnchor {
  node_id : @base.NodeId
  offset : Int
  affinity : AnchorAffinity
  captured_rev : @base.NodeRev
}

///|
/// Construct a `TextAnchor`.
pub fn TextAnchor::new(
  node_id~ : @base.NodeId,
  offset~ : Int,
  affinity~ : AnchorAffinity,
  captured_rev~ : @base.NodeRev,
) -> TextAnchor {
  { node_id, offset, affinity, captured_rev }
}

///|
/// Return the target block `NodeId`.
pub fn TextAnchor::node_id(self : TextAnchor) -> @base.NodeId {
  self.node_id
}

///|
/// Return the anchor's UTF-16 offset within the target block.
pub fn TextAnchor::offset(self : TextAnchor) -> Int {
  self.offset
}

///|
/// Return the anchor's stickiness affinity.
pub fn TextAnchor::affinity(self : TextAnchor) -> AnchorAffinity {
  self.affinity
}

///|
/// Return the node revision recorded when the anchor was captured.
pub fn TextAnchor::captured_rev(self : TextAnchor) -> @base.NodeRev {
  self.captured_rev
}

///|
/// Structural or text edit descriptor used to relocate `TextAnchor` values.
#derive(Debug, Eq)
pub(all) enum TextEdit {
  Insert(node_id~ : @base.NodeId, offset~ : Int, length~ : Int)
  Delete(node_id~ : @base.NodeId, offset~ : Int, length~ : Int)
  Replace(
    node_id~ : @base.NodeId,
    offset~ : Int,
    deleted_len~ : Int,
    inserted_len~ : Int
  )
  Split(node_id~ : @base.NodeId, offset~ : Int, new_node_id~ : @base.NodeId)
  Merge(keep_id~ : @base.NodeId, drop_id~ : @base.NodeId, join_offset~ : Int)
  DeleteNode(node_id~ : @base.NodeId)
}

///|
/// Relocate `anchor` across `edit`.
///
/// Raises `InvalidAnchor` if the target node was deleted or if edit lengths are negative.
pub fn relocate_anchor(
  anchor : TextAnchor,
  edit : TextEdit,
) -> TextAnchor raise @base.CoreError {
  match edit {
    Insert(node_id~, offset~, length~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 || length < 0 {
        raise @base.InvalidAnchor(
          reason="negative insert edit offset or length",
          node=node_id,
        )
      }
      if anchor.offset > offset ||
        (anchor.offset == offset && anchor.affinity == After) {
        { ..anchor, offset: anchor.offset + length }
      } else {
        anchor
      }
    }
    Delete(node_id~, offset~, length~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 || length < 0 {
        raise @base.InvalidAnchor(
          reason="negative delete edit offset or length",
          node=node_id,
        )
      }
      let del_end = offset + length
      if anchor.offset <= offset {
        anchor
      } else if anchor.offset >= del_end {
        { ..anchor, offset: anchor.offset - length }
      } else {
        { ..anchor, offset }
      }
    }
    Replace(node_id~, offset~, deleted_len~, inserted_len~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 || deleted_len < 0 || inserted_len < 0 {
        raise @base.InvalidAnchor(
          reason="negative replace edit offset or length",
          node=node_id,
        )
      }
      let del_end = offset + deleted_len
      if anchor.offset < offset ||
        (anchor.offset == offset && anchor.affinity == Before) {
        anchor
      } else if anchor.offset > del_end ||
        (anchor.offset == del_end && anchor.affinity == After) {
        { ..anchor, offset: anchor.offset - deleted_len + inserted_len }
      } else if anchor.affinity == Before {
        { ..anchor, offset }
      } else {
        { ..anchor, offset: offset + inserted_len }
      }
    }
    Split(node_id~, offset~, new_node_id~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if offset < 0 {
        raise @base.InvalidAnchor(
          reason="negative split edit offset",
          node=node_id,
        )
      }
      if anchor.offset > offset ||
        (anchor.offset == offset && anchor.affinity == After) {
        { ..anchor, node_id: new_node_id, offset: anchor.offset - offset }
      } else {
        anchor
      }
    }
    Merge(keep_id~, drop_id~, join_offset~) => {
      if anchor.node_id != drop_id {
        return anchor
      }
      if join_offset < 0 {
        raise @base.InvalidAnchor(
          reason="negative merge join offset",
          node=drop_id,
        )
      }
      { ..anchor, node_id: keep_id, offset: anchor.offset + join_offset }
    }
    DeleteNode(node_id~) =>
      if anchor.node_id == node_id {
        raise @base.InvalidAnchor(
          reason="anchor target node was deleted",
          node=node_id,
        )
      } else {
        anchor
      }
  }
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
pub fn Selection::empty() -> Selection {
  { kind: Empty }
}

///|
/// Return a collapsed caret selection at `point`.
pub fn Selection::caret(point : TextAnchor) -> Selection {
  { kind: Caret(point) }
}

///|
/// Return a range selection from `anchor` to `focus`.
pub fn Selection::range(anchor~ : TextAnchor, focus~ : TextAnchor) -> Selection {
  { kind: Range(anchor, focus) }
}

///|
/// Return whether both anchor and focus are unset.
pub fn Selection::is_empty(self : Selection) -> Bool {
  self.kind is Empty
}

///|
/// Return the selection anchor, if present.
pub fn Selection::anchor(self : Selection) -> TextAnchor? {
  match self.kind {
    Empty => None
    Caret(point) => Some(point)
    Range(anchor, _) => Some(anchor)
  }
}

///|
/// Return the selection focus, if present.
pub fn Selection::focus(self : Selection) -> TextAnchor? {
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
  ref_count : Int
}

///|
/// Return the backing logical resource reference.
pub fn ResourceEntry::resource(self : ResourceEntry) -> @base.LogicalResourceRef {
  self.resource
}

///|
/// Return the active reference count for this resource.
pub fn ResourceEntry::ref_count(self : ResourceEntry) -> Int {
  self.ref_count
}

///|
/// Opaque immutable 128-bit state identity chaining document origin, initial
/// content, and every committed transition in `O(delta)`.
#derive(Debug, Eq, Compare, Hash)
struct StateIdentity {
  hi : UInt64
  lo : UInt64
}

///|
/// Format this `StateIdentity` as a canonical prefixed hexadecimal digest.
pub fn StateIdentity::to_string(self : StateIdentity) -> String {
  "sid128:\{hex16(self.hi)}\{hex16(self.lo)}"
}

///|
/// Immutable persistent map tracking active `ResourceId -> (LogicalResourceRef, ref_count)`.
///
/// Resources are keyed strictly by `ResourceId` and never merged by `content_digest`,
/// preserving isolation across differing `origin` or `export_policy` values.
struct ResourceTable {
  entries : Hamt[ResourceEntry]
  total_bytes : Int
  total_refs : Int
}

///|
/// Return an empty `ResourceTable`.
pub fn ResourceTable::empty() -> ResourceTable {
  { entries: Hamt::empty(), total_bytes: 0, total_refs: 0 }
}

///|
/// Return the number of distinct active resources.
pub fn ResourceTable::active_count(self : ResourceTable) -> Int {
  self.entries.length()
}

///|
/// Return the summed declared byte length of all distinct active resources.
pub fn ResourceTable::total_bytes(self : ResourceTable) -> Int {
  self.total_bytes
}

///|
fn ResourceTable::total_ref_count(self : ResourceTable) -> Int {
  self.total_refs
}

///|
/// Look up an active resource entry by `ResourceId`.
pub fn ResourceTable::get(
  self : ResourceTable,
  id : @base.ResourceId,
) -> ResourceEntry? {
  self.entries.get(id.value())
}

///|
/// Return the reference count for `id`, or `0` when inactive.
pub fn ResourceTable::ref_count(
  self : ResourceTable,
  id : @base.ResourceId,
) -> Int {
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
pub fn ResourceTable::to_sorted_entries(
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
pub fn ResourceTable::same_isolation_domain(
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
pub impl Eq for ResourceTable with equal(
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
pub impl Debug for ResourceTable with fn to_repr(self) {
  Debug::to_repr(self.to_sorted_entries())
}

///|
fn checked_add_bytes(a : Int, b : Int, id : @base.ResourceId) -> Int raise @base.CoreError {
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
      let next_entries = self.entries.set(key, { resource, ref_count: 1 })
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
          total_bytes: if next_bytes < 0 { 0 } else { next_bytes },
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
  total_block_resource_refs : Int
  blocks : @sequence.PersistentSeq[TextBlock]
  selection : Selection
  resources : ResourceTable
}

///|
/// Structural equality over all snapshot fields and ordered block entries.
pub impl Eq for Snapshot with equal(self : Snapshot, other : Snapshot) -> Bool {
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
pub impl Debug for Snapshot with fn to_repr(self) {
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
pub fn Snapshot::state_identity(self : Snapshot) -> StateIdentity {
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
  let counts : Map[UInt64, Int] = Map([])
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
    table_bytes = checked_add_bytes(table_bytes, entry.resource.byte_length(), rid)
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
/// Return the document identifier.
pub fn Snapshot::doc_id(self : Snapshot) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the expected source origin digest bound to this document.
pub fn Snapshot::origin_digest(self : Snapshot) -> String {
  self.origin_digest
}

///|
/// Return the snapshot's version DAG identifier.
pub fn Snapshot::version_id(self : Snapshot) -> @base.VersionId {
  self.version_id
}

///|
/// Return the monotonic commit sequence number (`Revision`).
pub fn Snapshot::revision(self : Snapshot) -> @base.Revision {
  self.revision
}

///|
/// Return the content revision (unchanged across selection-only commits).
pub fn Snapshot::content_revision(self : Snapshot) -> @base.ContentRevision {
  self.content_revision
}

///|
/// Return the persistent block sequence.
pub fn Snapshot::blocks(self : Snapshot) -> @sequence.PersistentSeq[TextBlock] {
  self.blocks
}

///|
/// Return the number of blocks in this snapshot.
pub fn Snapshot::block_count(self : Snapshot) -> Int {
  self.blocks.length()
}

///|
/// Return total UTF-16 code units across all blocks as `Int64`.
pub fn Snapshot::total_weight(self : Snapshot) -> Int64 {
  self.blocks.total_weight()
}

///|
/// Return the sequence entry at positional `rank`, if in bounds.
pub fn Snapshot::get_block(
  self : Snapshot,
  rank : Int,
) -> @sequence.SeqEntry[TextBlock]? {
  self.blocks.get_by_rank(rank)
}

///|
/// Return the sequence entry with identity `node_id`, if live.
pub fn Snapshot::get_block_by_id(
  self : Snapshot,
  node_id : @base.NodeId,
) -> @sequence.SeqEntry[TextBlock]? {
  self.blocks.get_by_id(node_id)
}

///|
/// Return the current rank of `node_id` in `O(log N)`, or `None` if absent.
pub fn Snapshot::locate_block(self : Snapshot, node_id : @base.NodeId) -> Int? {
  self.blocks.locate_by_id(node_id)
}

///|
/// Return the ordered plain-text contents of all blocks.
pub fn Snapshot::block_texts(self : Snapshot) -> Array[String] {
  let entries = self.blocks.to_array()
  let out : Array[String] = Array(capacity=entries.length())
  for entry in entries {
    out.push(entry.payload.text)
  }
  out
}

///|
/// Return the snapshot's selection.
pub fn Snapshot::selection(self : Snapshot) -> Selection {
  self.selection
}

///|
/// Return the snapshot's active logical resource table.
pub fn Snapshot::resources(self : Snapshot) -> ResourceTable {
  self.resources
}

///|
/// Return the number of distinct active logical resources in this snapshot.
pub fn Snapshot::active_resource_count(self : Snapshot) -> Int {
  self.resources.active_count()
}

///|
/// Return the total declared byte length of active logical resources.
pub fn Snapshot::active_resource_bytes(self : Snapshot) -> Int {
  self.resources.total_bytes()
}

///|
/// Validate `anchor` against `snapshot` (existence, exact `captured_rev`, and
/// UTF-16 offset bounds) and return `(rank, offset)`.
///
/// Raises `InvalidAnchor` if the target node is missing or offset is invalid,
/// or `CandidateConflict` if `anchor.captured_rev` no longer matches the node.
pub fn resolve_anchor(
  snapshot : Snapshot,
  anchor : TextAnchor,
) -> (Int, Int) raise @base.CoreError {
  resolve_anchor_in_seq(snapshot.blocks, anchor)
}

///|
fn resolve_anchor_in_seq(
  blocks : @sequence.PersistentSeq[TextBlock],
  anchor : TextAnchor,
) -> (Int, Int) raise @base.CoreError {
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
