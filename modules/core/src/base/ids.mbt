///|
const MAX_UINT64 : UInt64 = 0xFFFF_FFFF_FFFF_FFFFUL

///|
fn checked_next_u64(raw : UInt64) -> UInt64? {
  if raw == MAX_UINT64 {
    None
  } else {
    Some(raw + 1UL)
  }
}

///|
fn next_u64(raw : UInt64, type_name : String) -> UInt64 {
  match checked_next_u64(raw) {
    Some(next) => next
    None => abort("\{type_name} overflow")
  }
}

///|
/// Immutable document session identity.
#derive(Debug, Eq, Compare, Hash)
pub struct DocumentId(UInt64)

///|
/// Construct a `DocumentId` from a raw 64-bit value.
pub fn DocumentId::new(value : UInt64) -> DocumentId {
  DocumentId(value)
}

///|
/// Return the raw 64-bit value of this `DocumentId`.
pub fn DocumentId::value(self : DocumentId) -> UInt64 {
  self.0
}

///|
/// Return the next `DocumentId`, or `None` if already at `UInt64` max.
pub fn DocumentId::checked_next(self : DocumentId) -> DocumentId? {
  checked_next_u64(self.0).map(DocumentId::new)
}

///|
/// Return the next `DocumentId`. Aborts on `UInt64` overflow instead of wrapping.
pub fn DocumentId::next(self : DocumentId) -> DocumentId {
  DocumentId(next_u64(self.0, "DocumentId"))
}

///|
/// Format this `DocumentId` with a stable prefix.
pub fn DocumentId::to_string(self : DocumentId) -> String {
  "doc:\{self.0}"
}

///|
/// Immutable logical node or object identity within a document history.
#derive(Debug, Eq, Compare, Hash)
pub struct NodeId(UInt64)

///|
/// Construct a `NodeId` from a raw 64-bit value.
pub fn NodeId::new(value : UInt64) -> NodeId {
  NodeId(value)
}

///|
/// Return the raw 64-bit value of this `NodeId`.
pub fn NodeId::value(self : NodeId) -> UInt64 {
  self.0
}

///|
/// Return the next `NodeId`, or `None` if already at `UInt64` max.
pub fn NodeId::checked_next(self : NodeId) -> NodeId? {
  checked_next_u64(self.0).map(NodeId::new)
}

///|
/// Return the next `NodeId`. Aborts on `UInt64` overflow instead of wrapping.
pub fn NodeId::next(self : NodeId) -> NodeId {
  NodeId(next_u64(self.0, "NodeId"))
}

///|
/// Format this `NodeId` with a stable prefix.
pub fn NodeId::to_string(self : NodeId) -> String {
  "node:\{self.0}"
}

///|
/// Immutable per-node content revision identifier, unique across branches.
#derive(Debug, Eq, Compare, Hash)
pub struct NodeRev(UInt64)

///|
/// Construct a `NodeRev` from a raw 64-bit value.
pub fn NodeRev::new(value : UInt64) -> NodeRev {
  NodeRev(value)
}

///|
/// Return the raw 64-bit value of this `NodeRev`.
pub fn NodeRev::value(self : NodeRev) -> UInt64 {
  self.0
}

///|
/// Return the next `NodeRev`, or `None` if already at `UInt64` max.
pub fn NodeRev::checked_next(self : NodeRev) -> NodeRev? {
  checked_next_u64(self.0).map(NodeRev::new)
}

///|
/// Return the next `NodeRev`. Aborts on `UInt64` overflow instead of wrapping.
pub fn NodeRev::next(self : NodeRev) -> NodeRev {
  NodeRev(next_u64(self.0, "NodeRev"))
}

///|
/// Format this `NodeRev` with a stable prefix.
pub fn NodeRev::to_string(self : NodeRev) -> String {
  "nrev:\{self.0}"
}

///|
/// Immutable snapshot version identity in the document version DAG.
#derive(Debug, Eq, Compare, Hash)
pub struct VersionId(UInt64)

///|
/// Construct a `VersionId` from a raw 64-bit value.
pub fn VersionId::new(value : UInt64) -> VersionId {
  VersionId(value)
}

///|
/// Return the raw 64-bit value of this `VersionId`.
pub fn VersionId::value(self : VersionId) -> UInt64 {
  self.0
}

///|
/// Return the next `VersionId`, or `None` if already at `UInt64` max.
pub fn VersionId::checked_next(self : VersionId) -> VersionId? {
  checked_next_u64(self.0).map(VersionId::new)
}

///|
/// Return the next `VersionId`. Aborts on `UInt64` overflow instead of wrapping.
pub fn VersionId::next(self : VersionId) -> VersionId {
  VersionId(next_u64(self.0, "VersionId"))
}

///|
/// Format this `VersionId` with a stable prefix.
pub fn VersionId::to_string(self : VersionId) -> String {
  "ver:\{self.0}"
}

///|
/// Monotonic commit sequence number; advances even across undo and redo.
#derive(Debug, Eq, Compare, Hash)
pub struct Revision(UInt64)

///|
/// Construct a `Revision` from a raw 64-bit value.
pub fn Revision::new(value : UInt64) -> Revision {
  Revision(value)
}

///|
/// Return the raw 64-bit value of this `Revision`.
pub fn Revision::value(self : Revision) -> UInt64 {
  self.0
}

///|
/// Return the next `Revision`, or `None` if already at `UInt64` max.
pub fn Revision::checked_next(self : Revision) -> Revision? {
  checked_next_u64(self.0).map(Revision::new)
}

///|
/// Return the next `Revision`. Aborts on `UInt64` overflow instead of wrapping.
pub fn Revision::next(self : Revision) -> Revision {
  Revision(next_u64(self.0, "Revision"))
}

///|
/// Format this `Revision` with a stable prefix.
pub fn Revision::to_string(self : Revision) -> String {
  "rev:\{self.0}"
}

///|
/// Monotonic content version; advances only on document content or structure changes,
/// never on selection-only changes.
#derive(Debug, Eq, Compare, Hash)
pub struct ContentRevision(UInt64)

///|
/// Construct a `ContentRevision` from a raw 64-bit value.
pub fn ContentRevision::new(value : UInt64) -> ContentRevision {
  ContentRevision(value)
}

///|
/// Return the raw 64-bit value of this `ContentRevision`.
pub fn ContentRevision::value(self : ContentRevision) -> UInt64 {
  self.0
}

///|
/// Return the next `ContentRevision`, or `None` if already at `UInt64` max.
pub fn ContentRevision::checked_next(
  self : ContentRevision,
) -> ContentRevision? {
  checked_next_u64(self.0).map(ContentRevision::new)
}

///|
/// Return the next `ContentRevision`. Aborts on `UInt64` overflow instead of wrapping.
pub fn ContentRevision::next(self : ContentRevision) -> ContentRevision {
  ContentRevision(next_u64(self.0, "ContentRevision"))
}

///|
/// Format this `ContentRevision` with a stable prefix.
pub fn ContentRevision::to_string(self : ContentRevision) -> String {
  "crev:\{self.0}"
}

///|
/// Immutable logical resource handle (font, image, media, or embedded package).
#derive(Debug, Eq, Compare, Hash)
pub struct ResourceId(UInt64)

///|
/// Construct a `ResourceId` from a raw 64-bit value.
pub fn ResourceId::new(value : UInt64) -> ResourceId {
  ResourceId(value)
}

///|
/// Return the raw 64-bit value of this `ResourceId`.
pub fn ResourceId::value(self : ResourceId) -> UInt64 {
  self.0
}

///|
/// Return the next `ResourceId`, or `None` if already at `UInt64` max.
pub fn ResourceId::checked_next(self : ResourceId) -> ResourceId? {
  checked_next_u64(self.0).map(ResourceId::new)
}

///|
/// Return the next `ResourceId`. Aborts on `UInt64` overflow instead of wrapping.
pub fn ResourceId::next(self : ResourceId) -> ResourceId {
  ResourceId(next_u64(self.0, "ResourceId"))
}

///|
/// Format this `ResourceId` with a stable prefix.
pub fn ResourceId::to_string(self : ResourceId) -> String {
  "res:\{self.0}"
}
