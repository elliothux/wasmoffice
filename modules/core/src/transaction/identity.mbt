///|
/// Branch-independent monotonic identity allocation and version lineage DAG.
///
/// Allocation counters never rewind across undo, redo, or rejected candidates,
/// preventing ABA `NodeId`/`NodeRev`/`VersionId` collisions across branches.
const MAX_INT32 : Int32 = 2147483647

///|
priv struct Hasher128 {
  mut h0 : UInt64
  mut h1 : UInt64
}

///|
fn Hasher128::new() -> Hasher128 {
  { h0: 0xCBF2_9CE4_8422_2325UL, h1: 0x8422_2325_CBF2_9CE4UL, }
}

///|
fn Hasher128::write_byte(self : Hasher128, b : UInt64) -> Unit {
  let byte_val = b & 0xFFUL
  self.h0 = (self.h0 ^ byte_val) * 0x0000_0100_0000_01B3UL
  self.h1 = (self.h1 ^ (byte_val + 0x9EUL)) * 0x0000_0100_0000_01B3UL
  self.h1 = (self.h1 << 7) | (self.h1 >> 57)
}

///|
fn Hasher128::write_u64(self : Hasher128, v : UInt64) -> Unit {
  for shift in [0, 8, 16, 24, 32, 40, 48, 56] {
    self.write_byte(v >> shift)
  }
}

///|
fn Hasher128::write_int(self : Hasher128, v : Int32) -> Unit {
  self.write_u64(v.to_uint64())
}

///|
fn Hasher128::write_bool(self : Hasher128, v : Bool) -> Unit {
  self.write_byte(if v { 1UL } else { 0UL })
}

///|
fn Hasher128::write_string(self : Hasher128, s : String) -> Unit {
  let len = s.length()
  self.write_int(len)
  for i in 0..<len {
    let cu = s.at(i).to_uint64()
    self.write_byte(cu)
    self.write_byte(cu >> 8)
  }
}

///|
fn Hasher128::finish_pair(self : Hasher128) -> (UInt64, UInt64) {
  let mut a = self.h0 ^ self.h1
  a = (a ^ (a >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  a = (a ^ (a >> 27)) * 0x94D0_49BB_1331_11EBUL
  a = a ^ (a >> 31)
  let mut b = self.h1 + 0x9E37_79B9_7F4A_7C15UL
  b = (b ^ (b >> 30)) * 0xBF58_476D_1CE4_E5B9UL
  b = (b ^ (b >> 27)) * 0x94D0_49BB_1331_11EBUL
  b = b ^ (b >> 31)
  (a, b)
}

///|
fn Hasher128::finish_state_identity(self : Hasher128) -> StateIdentity {
  let (hi, lo) = self.finish_pair()
  { hi, lo, }
}

///|
fn hex16(v : UInt64) -> String {
  let raw = v.to_string(radix=16)
  let pad = 16 - raw.length()
  if pad <= 0 {
    raw
  } else {
    let buf = StringBuilder()
    for _ in 0..<pad {
      buf.write_char('0')
    }
    buf.write_string(raw)
    buf.to_string()
  }
}

///|
/// Derive a distinct deterministic `StateIdentity` from `(self, tag, variant_digest)`
/// without allocating a temporary `DomainSession`.
///
/// Preserves document identity, origin digest, and history sensitivity chained
/// through `self` while separating variants by length-prefixed `tag` and `variant_digest`.
pub fn StateIdentity::derive_variant(
  self : StateIdentity,
  tag : String,
  variant_digest : String,
) -> StateIdentity {
  let h = Hasher128::new()
  h.write_string("wasmoffice.tx.state.variant.v1")
  h.write_u64(self.hi)
  h.write_u64(self.lo)
  h.write_string(tag)
  h.write_string(variant_digest)
  h.finish_state_identity()
}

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
  { node_id, node_rev, version_id, revision, content_revision, resource_id, }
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
fn exhausted_identity_error(kind : String) -> @base.CoreError {
  @base.BudgetExceeded(kind~, actual=MAX_INT32, limit=MAX_INT32)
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
fn checked_after_u64(
  floor : UInt64,
  kind : String,
) -> UInt64 raise @base.CoreError {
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
/// Clone the current allocator counters so failed commits leave allocator untouched.
fn IdentityAllocator::snapshot_copy(
  self : IdentityAllocator,
) -> IdentityAllocator {
  {
    next_node_id: self.next_node_id,
    next_node_rev: self.next_node_rev,
    next_version_id: self.next_version_id,
    next_revision: self.next_revision,
    next_content_revision: self.next_content_revision,
    next_resource_id: self.next_resource_id,
  }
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
priv struct LineageNode {
  parent : @base.VersionId?
}

///|
/// Private copy-on-write version DAG recording known parent relationships.
///
/// Any version absent from `nodes` (never recorded, pruned by truncation, or
/// omitted after reload) is strictly treated as non-ancestor.
priv struct VersionLineage {
  mut nodes : @sequence.Hamt[LineageNode]
}

///|
fn VersionLineage::new(root_version : @base.VersionId) -> VersionLineage {
  let nodes = @sequence.Hamt::empty().set(root_version.value(), {
    parent: None,
  })
  { nodes, }
}

///|
fn VersionLineage::clear(self : VersionLineage) -> Unit {
  self.nodes = @sequence.Hamt::empty()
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
) -> @sequence.Hamt[LineageNode] raise @base.CoreError {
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
  for _ in 0..<=max_steps {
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
