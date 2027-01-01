///|
/// Two-layer transaction operations (`UserOp` -> `ResolvedIdentityOp`),
/// candidate descriptors, and immutable `ChangeSet` records.
///
/// INVARIANT: ZERO `ResolvedIdentityOp` constructors store a positional block index.

///|
/// Stable block-boundary anchor relative to logical `NodeId` values.
#derive(Debug, Eq)
pub(all) enum BoundaryAnchor {
  DocStart
  BeforeNode(@base.NodeId)
  AfterNode(@base.NodeId)
  DocEnd
}

///|
/// Precondition asserting that `node_id` still exists at exact revision `rev`.
#derive(Debug, Eq)
struct NodeExpect {
  node_id : @base.NodeId
  rev : @base.NodeRev
}

///|
/// Construct a `NodeExpect` precondition.
pub fn NodeExpect::new(
  node_id~ : @base.NodeId,
  rev~ : @base.NodeRev,
) -> NodeExpect {
  { node_id, rev }
}

///|
/// Return the expected target `NodeId`.
pub fn NodeExpect::node_id(self : NodeExpect) -> @base.NodeId {
  self.node_id
}

///|
/// Return the expected `NodeRev`.
pub fn NodeExpect::rev(self : NodeExpect) -> @base.NodeRev {
  self.rev
}

///|
/// Immutable zero-copy-shared list of `NodeExpect` targets.
#derive(Debug, Eq)
struct NodeExpectList {
  items : FixedArray[NodeExpect]
}

///|
/// Return an empty `NodeExpectList`.
pub fn NodeExpectList::empty() -> NodeExpectList {
  { items: [] }
}

///|
/// Construct an immutable `NodeExpectList` by copying `items`.
pub fn NodeExpectList::from_array(items : Array[NodeExpect]) -> NodeExpectList {
  { items: FixedArray::from_array(items) }
}

///|
/// Return the number of targets in this list.
pub fn NodeExpectList::length(self : NodeExpectList) -> Int {
  self.items.length()
}

///|
/// Return whether this list has no targets.
pub fn NodeExpectList::is_empty(self : NodeExpectList) -> Bool {
  self.items.length() == 0
}

///|
/// Return the target at `index` in `O(1)`, or `None` if out of bounds.
pub fn NodeExpectList::get(self : NodeExpectList, index : Int) -> NodeExpect? {
  if index < 0 || index >= self.items.length() {
    None
  } else {
    Some(self.items[index])
  }
}

fn[T] fixed_to_array(items : FixedArray[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=items.length())
  for item in items {
    out.push(item)
  }
  out
}

///|
/// Return the target at `index` in `O(1)` (aborts if out of bounds).
#alias("_[_]")
pub fn NodeExpectList::at(self : NodeExpectList, index : Int) -> NodeExpect {
  self.items[index]
}

///|
/// Return a fresh `Array` copy containing all immutable `NodeExpect` elements.
pub fn NodeExpectList::to_array(self : NodeExpectList) -> Array[NodeExpect] {
  fixed_to_array(self.items)
}

///|
/// Coordinate/UI-boundary operations accepted at transaction entry.
///
/// Positional block ranks (`rank`, `start_rank`, `dest_rank`) are resolved once
/// into stable `NodeId` / `BoundaryAnchor` forms before entering candidates or history.
#derive(Debug, Eq)
pub(all) enum UserOp {
  InsertText(node_id~ : @base.NodeId, offset~ : Int, text~ : String)
  DeleteText(node_id~ : @base.NodeId, offset~ : Int, length~ : Int)
  ReplaceText(
    node_id~ : @base.NodeId,
    offset~ : Int,
    length~ : Int,
    text~ : String
  )
  InsertBlockAt(rank~ : Int, text~ : String)
  InsertBlockAfter(after_node_id~ : @base.NodeId?, text~ : String)
  DeleteBlock(node_id~ : @base.NodeId)
  DeleteRange(start_rank~ : Int, count~ : Int)
  MoveRange(start_rank~ : Int, count~ : Int, dest_rank~ : Int)
  SplitBlock(node_id~ : @base.NodeId, offset~ : Int)
  MergeWithNext(node_id~ : @base.NodeId)
  CopyBlock(node_id~ : @base.NodeId, after_node_id~ : @base.NodeId?)
  AttachResource(node_id~ : @base.NodeId, resource~ : @base.LogicalResourceRef)
  DetachResource(node_id~ : @base.NodeId, resource_id~ : @base.ResourceId)
  SetSelection(selection~ : Selection)
}

///|
/// Pure identity-addressed operations stored in candidates, history, and `ChangeSet`.
///
/// ZERO constructors carry positional block indices.
#derive(Debug, Eq)
pub(all) enum ResolvedIdentityOp {
  RInsertText(
    node_id~ : @base.NodeId,
    offset~ : Int,
    text~ : String,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev
  )
  RDeleteText(
    node_id~ : @base.NodeId,
    offset~ : Int,
    length~ : Int,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev
  )
  RReplaceText(
    node_id~ : @base.NodeId,
    offset~ : Int,
    length~ : Int,
    text~ : String,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev
  )
  RInsertBlock(
    anchor~ : BoundaryAnchor,
    new_node_id~ : @base.NodeId,
    new_node_rev~ : @base.NodeRev,
    text~ : String
  )
  RDeleteNodes(targets~ : NodeExpectList)
  RMoveNodes(targets~ : NodeExpectList, dest~ : BoundaryAnchor)
  RSplitBlock(
    node_id~ : @base.NodeId,
    offset~ : Int,
    expected_rev~ : @base.NodeRev,
    left_new_rev~ : @base.NodeRev,
    new_node_id~ : @base.NodeId,
    new_node_rev~ : @base.NodeRev
  )
  RMergePair(
    keep_id~ : @base.NodeId,
    drop_id~ : @base.NodeId,
    keep_rev~ : @base.NodeRev,
    drop_rev~ : @base.NodeRev,
    merged_rev~ : @base.NodeRev
  )
  RCopyBlock(
    src_id~ : @base.NodeId,
    src_rev~ : @base.NodeRev,
    anchor~ : BoundaryAnchor,
    new_node_id~ : @base.NodeId,
    new_node_rev~ : @base.NodeRev
  )
  RAttachResource(
    node_id~ : @base.NodeId,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev,
    resource~ : @base.LogicalResourceRef
  )
  RDetachResource(
    node_id~ : @base.NodeId,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev,
    resource_id~ : @base.ResourceId
  )
  RSetSelection(selection~ : Selection)
}

///|
/// Staged identity-based candidate captured against a specific session lineage
/// and base version.
///
/// `consumed` enforces single-use acceptance in `O(1)` without retaining an
/// unbounded consumed-ID set inside `Session`.
#derive(Debug, Eq)
struct Candidate {
  doc_id : @base.DocumentId
  origin_digest : String
  lineage_id : UInt64
  base_version : @base.VersionId
  resolved_ops : FixedArray[ResolvedIdentityOp]
  read_preconditions : FixedArray[NodeExpect]
  content_changed : Bool
  mut consumed : Bool
}

///|
/// Return the document ID this candidate targets.
pub fn Candidate::doc_id(self : Candidate) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the origin digest bound to this candidate.
pub fn Candidate::origin_digest(self : Candidate) -> String {
  self.origin_digest
}

///|
/// Return the base version from which this candidate was captured.
pub fn Candidate::base_version(self : Candidate) -> @base.VersionId {
  self.base_version
}

///|
/// Return the number of resolved identity ops in this candidate in `O(1)`.
pub fn Candidate::op_count(self : Candidate) -> Int {
  self.resolved_ops.length()
}

///|
/// Return the resolved identity op at `index` in `O(1)`, or `None` if out of bounds.
pub fn Candidate::op_at(
  self : Candidate,
  index : Int,
) -> ResolvedIdentityOp? {
  if index < 0 || index >= self.resolved_ops.length() {
    None
  } else {
    Some(self.resolved_ops[index])
  }
}

///|
/// Return a shallow copy of the immutable resolved identity ops.
pub fn Candidate::resolved_ops(self : Candidate) -> Array[ResolvedIdentityOp] {
  fixed_to_array(self.resolved_ops)
}

///|
/// Return the number of read preconditions in this candidate in `O(1)`.
pub fn Candidate::precondition_count(self : Candidate) -> Int {
  self.read_preconditions.length()
}

///|
/// Return the read precondition at `index` in `O(1)`, or `None` if out of bounds.
pub fn Candidate::precondition_at(
  self : Candidate,
  index : Int,
) -> NodeExpect? {
  if index < 0 || index >= self.read_preconditions.length() {
    None
  } else {
    Some(self.read_preconditions[index])
  }
}

///|
/// Return a shallow copy of the candidate's immutable read preconditions.
pub fn Candidate::read_preconditions(self : Candidate) -> Array[NodeExpect] {
  fixed_to_array(self.read_preconditions)
}

///|
/// Return whether this candidate modifies document content, structure, or resources.
pub fn Candidate::content_changed(self : Candidate) -> Bool {
  self.content_changed
}

///|
/// Immutable caller-owned commit record used for audit and deterministic replay.
#derive(Debug, Eq)
struct ChangeSet {
  doc_id : @base.DocumentId
  origin_digest : String
  base_version : @base.VersionId
  target_version : @base.VersionId
  base_state_identity : StateIdentity
  target_state_identity : StateIdentity
  commit_seq : @base.Revision
  content_revision_after : @base.ContentRevision
  content_changed : Bool
  resolved_ops : FixedArray[ResolvedIdentityOp]
  attached_resources : FixedArray[@base.LogicalResourceRef]
  selection_after : Selection
}

///|
/// Return the state identity required before applying this `ChangeSet`.
pub fn ChangeSet::base_state_identity(self : ChangeSet) -> StateIdentity {
  self.base_state_identity
}

///|
/// Return the state identity produced after applying this `ChangeSet`.
pub fn ChangeSet::target_state_identity(self : ChangeSet) -> StateIdentity {
  self.target_state_identity
}

///|
/// Return the document ID for this `ChangeSet`.
pub fn ChangeSet::doc_id(self : ChangeSet) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the expected origin digest bound to this `ChangeSet`.
pub fn ChangeSet::origin_digest(self : ChangeSet) -> String {
  self.origin_digest
}

///|
/// Return the version ID this `ChangeSet` applies on top of.
pub fn ChangeSet::base_version(self : ChangeSet) -> @base.VersionId {
  self.base_version
}

///|
/// Return the version ID produced by applying this `ChangeSet`.
pub fn ChangeSet::target_version(self : ChangeSet) -> @base.VersionId {
  self.target_version
}

///|
/// Return the monotonic commit sequence (`Revision`) assigned to this batch.
pub fn ChangeSet::commit_seq(self : ChangeSet) -> @base.Revision {
  self.commit_seq
}

///|
/// Return the resulting `ContentRevision` after applying this batch.
pub fn ChangeSet::content_revision_after(
  self : ChangeSet,
) -> @base.ContentRevision {
  self.content_revision_after
}

///|
/// Return whether this batch altered content, structure, or resources.
pub fn ChangeSet::content_changed(self : ChangeSet) -> Bool {
  self.content_changed
}

///|
/// Return the number of resolved identity ops in this `ChangeSet` in `O(1)`.
pub fn ChangeSet::op_count(self : ChangeSet) -> Int {
  self.resolved_ops.length()
}

///|
/// Return the resolved identity op at `index` in `O(1)`, or `None` if out of bounds.
pub fn ChangeSet::op_at(
  self : ChangeSet,
  index : Int,
) -> ResolvedIdentityOp? {
  if index < 0 || index >= self.resolved_ops.length() {
    None
  } else {
    Some(self.resolved_ops[index])
  }
}

///|
/// Return a shallow copy of the immutable resolved identity ops in this batch.
pub fn ChangeSet::resolved_ops(self : ChangeSet) -> Array[ResolvedIdentityOp] {
  fixed_to_array(self.resolved_ops)
}

///|
/// Return the number of logical resources attached during this batch in `O(1)`.
pub fn ChangeSet::attached_resource_count(self : ChangeSet) -> Int {
  self.attached_resources.length()
}

///|
/// Return the attached resource at `index` in `O(1)`, or `None` if out of bounds.
pub fn ChangeSet::attached_resource_at(
  self : ChangeSet,
  index : Int,
) -> @base.LogicalResourceRef? {
  if index < 0 || index >= self.attached_resources.length() {
    None
  } else {
    Some(self.attached_resources[index])
  }
}

///|
/// Return a shallow copy of the immutable logical resources attached during this batch.
pub fn ChangeSet::attached_resources(
  self : ChangeSet,
) -> Array[@base.LogicalResourceRef] {
  fixed_to_array(self.attached_resources)
}

///|
/// Return the resulting selection after applying this batch.
pub fn ChangeSet::selection_after(self : ChangeSet) -> Selection {
  self.selection_after
}

///|
/// Result returned from a successful `commit_batch` or `submit_candidate`.
#derive(Debug, Eq)
struct CommitOutcome {
  snapshot : Snapshot
  change_set : ChangeSet?
  rebased : Bool
}

///|
/// Return the resulting head snapshot.
pub fn CommitOutcome::snapshot(self : CommitOutcome) -> Snapshot {
  self.snapshot
}

///|
/// Return the emitted `ChangeSet`, or `None` for an empty no-op batch.
pub fn CommitOutcome::change_set(self : CommitOutcome) -> ChangeSet? {
  self.change_set
}

///|
/// Return whether a candidate was rebased onto a newer descendant head version.
pub fn CommitOutcome::rebased(self : CommitOutcome) -> Bool {
  self.rebased
}
