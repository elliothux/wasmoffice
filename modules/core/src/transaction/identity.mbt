///|
/// Branch-independent monotonic identity allocation and version lineage DAG.
///
/// Allocation counters never rewind across undo, redo, or rejected candidates,
/// preventing ABA `NodeId`/`NodeRev`/`VersionId` collisions across branches.

///|
/// High-water marks representing the highest previously allocated or observed values.
#derive(Debug, Eq)
struct IdentityFloors {
  node_id : @base.NodeId
  node_rev : @base.NodeRev
  version_id : @base.VersionId
  revision : @base.Revision
  content_revision : @base.ContentRevision
  resource_id : @base.ResourceId
}

///|
/// Construct an `IdentityFloors` record from the highest previously seen values.
pub fn IdentityFloors::new(
  node_id~ : @base.NodeId,
  node_rev~ : @base.NodeRev,
  version_id~ : @base.VersionId,
  revision~ : @base.Revision,
  content_revision~ : @base.ContentRevision,
  resource_id~ : @base.ResourceId,
) -> IdentityFloors {
  { node_id, node_rev, version_id, revision, content_revision, resource_id }
}

///|
/// Return the highest `NodeId` floor.
pub fn IdentityFloors::node_id(self : IdentityFloors) -> @base.NodeId {
  self.node_id
}

///|
/// Return the highest `NodeRev` floor.
pub fn IdentityFloors::node_rev(self : IdentityFloors) -> @base.NodeRev {
  self.node_rev
}

///|
/// Return the highest `VersionId` floor.
pub fn IdentityFloors::version_id(self : IdentityFloors) -> @base.VersionId {
  self.version_id
}

///|
/// Return the highest `Revision` floor.
pub fn IdentityFloors::revision(self : IdentityFloors) -> @base.Revision {
  self.revision
}

///|
/// Return the highest `ContentRevision` floor.
pub fn IdentityFloors::content_revision(
  self : IdentityFloors,
) -> @base.ContentRevision {
  self.content_revision
}

///|
/// Return the highest `ResourceId` floor.
pub fn IdentityFloors::resource_id(self : IdentityFloors) -> @base.ResourceId {
  self.resource_id
}

///|
let next_lineage_id : Ref[UInt64] = Ref(1UL)

///|
fn exhausted_identity_error(kind : String) -> @base.CoreError {
  @base.BudgetExceeded(kind~, actual=MAX_INT32, limit=MAX_INT32)
}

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
/// Strictly monotonic identity and revision allocator independent of undo history.
struct IdentityAllocator {
  mut next_node_id : UInt64
  mut next_node_rev : UInt64
  mut next_version_id : UInt64
  mut next_revision : UInt64
  mut next_content_revision : UInt64
  mut next_resource_id : UInt64
}

///|
/// Create a fresh allocator starting IDs at `1` and revisions at `1`
/// (initial snapshot uses `Revision(0)` and `ContentRevision(0)`).
pub fn IdentityAllocator::new() -> IdentityAllocator {
  {
    next_node_id: 1UL,
    next_node_rev: 1UL,
    next_version_id: 1UL,
    next_revision: 1UL,
    next_content_revision: 1UL,
    next_resource_id: 1UL,
  }
}

///|
fn checked_after_u64(floor : UInt64, kind : String) -> UInt64 raise @base.CoreError {
  if floor == 0xFFFF_FFFF_FFFF_FFFFUL {
    raise exhausted_identity_error(kind)
  }
  floor + 1UL
}

///|
/// Create an allocator whose future allocations are strictly greater than every
/// supplied floor value, preventing post-reload collisions with prior history.
pub fn IdentityAllocator::from_floors(
  node_id~ : @base.NodeId,
  node_rev~ : @base.NodeRev,
  version_id~ : @base.VersionId,
  revision~ : @base.Revision,
  content_revision~ : @base.ContentRevision,
  resource_id~ : @base.ResourceId,
) -> IdentityAllocator raise @base.CoreError {
  {
    next_node_id: checked_after_u64(node_id.value(), "node_id"),
    next_node_rev: checked_after_u64(node_rev.value(), "node_rev"),
    next_version_id: checked_after_u64(version_id.value(), "version_id"),
    next_revision: checked_after_u64(revision.value(), "revision"),
    next_content_revision: checked_after_u64(
      content_revision.value(),
      "content_revision",
    ),
    next_resource_id: checked_after_u64(resource_id.value(), "resource_id"),
  }
}

///|
/// Return the highest values allocated so far (suitable for saving reload floors).
pub fn IdentityAllocator::floors(self : IdentityAllocator) -> IdentityFloors {
  {
    node_id: @base.NodeId::new(
      if self.next_node_id == 0UL {
        0UL
      } else {
        self.next_node_id - 1UL
      },
    ),
    node_rev: @base.NodeRev::new(
      if self.next_node_rev == 0UL {
        0UL
      } else {
        self.next_node_rev - 1UL
      },
    ),
    version_id: @base.VersionId::new(
      if self.next_version_id == 0UL {
        0UL
      } else {
        self.next_version_id - 1UL
      },
    ),
    revision: @base.Revision::new(
      if self.next_revision == 0UL {
        0UL
      } else {
        self.next_revision - 1UL
      },
    ),
    content_revision: @base.ContentRevision::new(
      if self.next_content_revision == 0UL {
        0UL
      } else {
        self.next_content_revision - 1UL
      },
    ),
    resource_id: @base.ResourceId::new(
      if self.next_resource_id == 0UL {
        0UL
      } else {
        self.next_resource_id - 1UL
      },
    ),
  }
}

///|
/// Ensure future allocations stay strictly above `floor`.
fn advance_counter(cur : UInt64, floor : UInt64, kind : String) -> UInt64 raise @base.CoreError {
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
/// Allocate a fresh globally unique `NodeId`, raising `BudgetExceeded` on exhaustion.
pub fn IdentityAllocator::alloc_node_id(
  self : IdentityAllocator,
) -> @base.NodeId raise @base.CoreError {
  let id = @base.NodeId::new(self.next_node_id)
  match id.checked_next() {
    Some(next) => {
      self.next_node_id = next.value()
      id
    }
    None => raise exhausted_identity_error("node_id")
  }
}

///|
/// Allocate a fresh globally unique `NodeRev`, raising `BudgetExceeded` on exhaustion.
pub fn IdentityAllocator::alloc_node_rev(
  self : IdentityAllocator,
) -> @base.NodeRev raise @base.CoreError {
  let rev = @base.NodeRev::new(self.next_node_rev)
  match rev.checked_next() {
    Some(next) => {
      self.next_node_rev = next.value()
      rev
    }
    None => raise exhausted_identity_error("node_rev")
  }
}

///|
/// Allocate a fresh globally unique `VersionId`, raising `BudgetExceeded` on exhaustion.
pub fn IdentityAllocator::alloc_version_id(
  self : IdentityAllocator,
) -> @base.VersionId raise @base.CoreError {
  let vid = @base.VersionId::new(self.next_version_id)
  match vid.checked_next() {
    Some(next) => {
      self.next_version_id = next.value()
      vid
    }
    None => raise exhausted_identity_error("version_id")
  }
}

///|
/// Allocate the next monotonic commit `Revision`, raising `BudgetExceeded` on exhaustion.
pub fn IdentityAllocator::alloc_revision(
  self : IdentityAllocator,
) -> @base.Revision raise @base.CoreError {
  let rev = @base.Revision::new(self.next_revision)
  match rev.checked_next() {
    Some(next) => {
      self.next_revision = next.value()
      rev
    }
    None => raise exhausted_identity_error("revision")
  }
}

///|
/// Allocate the next monotonic `ContentRevision`, raising `BudgetExceeded` on exhaustion.
pub fn IdentityAllocator::alloc_content_revision(
  self : IdentityAllocator,
) -> @base.ContentRevision raise @base.CoreError {
  let crev = @base.ContentRevision::new(self.next_content_revision)
  match crev.checked_next() {
    Some(next) => {
      self.next_content_revision = next.value()
      crev
    }
    None => raise exhausted_identity_error("content_revision")
  }
}

///|
/// Allocate a fresh globally unique `ResourceId`, raising `BudgetExceeded` on exhaustion.
pub fn IdentityAllocator::alloc_resource_id(
  self : IdentityAllocator,
) -> @base.ResourceId raise @base.CoreError {
  let rid = @base.ResourceId::new(self.next_resource_id)
  match rid.checked_next() {
    Some(next) => {
      self.next_resource_id = next.value()
      rid
    }
    None => raise exhausted_identity_error("resource_id")
  }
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
priv struct LineageNode {
  parent : @base.VersionId?
}

///|
/// Private copy-on-write version DAG recording known parent relationships.
///
/// Any version absent from `nodes` (never recorded, pruned by truncation, or
/// omitted after reload) is strictly treated as non-ancestor.
priv struct VersionLineage {
  mut nodes : Hamt[LineageNode]
  mut truncated : Bool
}

///|
fn VersionLineage::new(
  root_version : @base.VersionId,
  truncated? : Bool = false,
) -> VersionLineage {
  let nodes = Hamt::empty().set(root_version.value(), { parent: None })
  { nodes, truncated }
}

///|
fn VersionLineage::clear(self : VersionLineage) -> Unit {
  self.nodes = Hamt::empty()
  self.truncated = true
}

///|
fn VersionLineage::is_truncated(self : VersionLineage) -> Bool {
  self.truncated
}

///|
fn VersionLineage::known_count(self : VersionLineage) -> Int {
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
fn VersionLineage::parent_of(
  self : VersionLineage,
  version : @base.VersionId,
) -> @base.VersionId? {
  match self.nodes.get(version.value()) {
    Some(node) => node.parent
    None => None
  }
}

///|
fn VersionLineage::prepare_record(
  self : VersionLineage,
  version : @base.VersionId,
  parent~ : @base.VersionId?,
) -> Hamt[LineageNode] raise @base.CoreError {
  if self.nodes.contains(version.value()) {
    raise @base.CandidateConflict(
      reason="version id already exists in lineage",
      target=None,
      expected_rev=None,
      actual_rev=None,
    )
  }
  match parent {
    Some(p) =>
      if !self.nodes.contains(p.value()) {
        raise @base.CandidateConflict(
          reason="parent version is unknown or truncated",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      }
    None => ()
  }
  self.nodes.set(version.value(), { parent, })
}

///|
fn VersionLineage::is_verified_ancestor(
  self : VersionLineage,
  ancestor : @base.VersionId,
  descendant : @base.VersionId,
) -> Bool {
  if !self.nodes.contains(ancestor.value()) ||
    !self.nodes.contains(descendant.value()) {
    return false
  }
  if ancestor == descendant {
    return true
  }
  let mut cur = descendant
  let max_steps = self.nodes.length()
  for _ in 0..=max_steps {
    match self.nodes.get(cur.value()) {
      None => return false
      Some(node) =>
        match node.parent {
          None => return false
          Some(p) => {
            if p == ancestor {
              return true
            }
            if !self.nodes.contains(p.value()) {
              return false
            }
            cur = p
          }
        }
    }
  }
  false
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
  let mut next : Hamt[LineageNode] = Hamt::empty()
  next = next.set(keep_key, { parent: None })
  let stack : Array[UInt64] = [keep_key]
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    match children.get(cur) {
      Some(kids) => {
        let cur_vid = @base.VersionId::new(cur)
        for kid in kids {
          if !next.contains(kid) {
            next = next.set(kid, { parent: Some(cur_vid) })
            stack.push(kid)
          }
        }
      }
      None => ()
    }
  }
  self.nodes = next
  self.truncated = true
}
