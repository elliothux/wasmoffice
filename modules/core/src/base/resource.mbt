///|
const MAX_INT32 : Int32 = 2147483647

///|
/// Provenance domain of a logical resource.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum ResourceOrigin {
  EmbeddedOriginal(String)
  UserUpload(String)
  DerivedCache(String)
}

///|
/// Export authorization policy attached to a logical resource.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum ExportPolicy {
  Allowed
  Restricted(reason~ : String)
}

///|
/// Logical reference to an immutable resource independent of storage or decoding.
///
/// Resources sharing the same `content_digest` remain isolated whenever their
/// `origin` or `export_policy` differs.
#derive(Debug, Eq)
pub struct LogicalResourceRef {
  id : ResourceId
  content_digest : String
  byte_length : Int32
  origin : ResourceOrigin
  export_policy : ExportPolicy
  reconstructible : Bool
}

///|
/// Construct a validated `LogicalResourceRef`.
///
/// Raises `ResourceViolation` when `content_digest` is empty or `byte_length < 0`.
pub fn LogicalResourceRef::new(
  id~ : ResourceId,
  content_digest~ : String,
  byte_length~ : Int32,
  origin~ : ResourceOrigin,
  export_policy~ : ExportPolicy,
  reconstructible~ : Bool,
) -> LogicalResourceRef raise CoreError {
  if content_digest == "" {
    raise ResourceViolation(
      reason="content digest must not be empty",
      resource=Some(id),
    )
  }
  if byte_length < 0 {
    raise ResourceViolation(
      reason="byte length must be non-negative",
      resource=Some(id),
    )
  }
  LogicalResourceRef::{
    id,
    content_digest,
    byte_length,
    origin,
    export_policy,
    reconstructible,
  }
}

///|
/// Return the resource identifier.
pub fn LogicalResourceRef::id(self : LogicalResourceRef) -> ResourceId {
  self.id
}

///|
/// Return the content digest string.
pub fn LogicalResourceRef::content_digest(self : LogicalResourceRef) -> String {
  self.content_digest
}

///|
/// Return the declared byte length of the resource payload.
pub fn LogicalResourceRef::byte_length(self : LogicalResourceRef) -> Int32 {
  self.byte_length
}

///|
/// Return the resource provenance origin.
pub fn LogicalResourceRef::origin(self : LogicalResourceRef) -> ResourceOrigin {
  self.origin
}

///|
/// Return the resource export policy.
pub fn LogicalResourceRef::export_policy(
  self : LogicalResourceRef,
) -> ExportPolicy {
  self.export_policy
}

///|
/// Return whether the resource can be reconstructed if its derived copy is evicted.
pub fn LogicalResourceRef::reconstructible(self : LogicalResourceRef) -> Bool {
  self.reconstructible
}

///|
/// Return whether this resource permits export.
pub fn LogicalResourceRef::can_export(self : LogicalResourceRef) -> Bool {
  match self.export_policy {
    Allowed => true
    Restricted(_) => false
  }
}

///|
/// Return whether two logical resources belong to the same isolation domain.
///
/// Even with identical `content_digest` values, resources with differing
/// `origin` or `export_policy` are isolated and return `false`.
pub fn same_isolation_domain(
  a : LogicalResourceRef,
  b : LogicalResourceRef,
) -> Bool {
  a.origin == b.origin && a.export_policy == b.export_policy
}

///|
/// Validated non-negative, overflow-safe byte range `[offset, offset + length)`.
#derive(Debug, Eq, Compare, Hash)
pub struct ByteRange {
  offset : Int32
  length : Int32
}

///|
/// Construct a validated `ByteRange`.
///
/// Raises `OutOfBounds` when `offset < 0`, `length < 0`, or `offset + length`
/// would overflow signed 32-bit range.
pub fn ByteRange::new(
  offset~ : Int32,
  length~ : Int32,
) -> ByteRange raise CoreError {
  if offset < 0 {
    raise OutOfBounds(index=offset, len=MAX_INT32)
  }
  if length < 0 {
    raise OutOfBounds(index=length, len=MAX_INT32 - offset)
  }
  if length > MAX_INT32 - offset {
    raise OutOfBounds(index=MAX_INT32, len=MAX_INT32 - offset)
  }
  ByteRange::{ offset, length, }
}

///|
/// Return the start byte offset.
pub fn ByteRange::offset(self : ByteRange) -> Int32 {
  self.offset
}

///|
/// Return the byte length.
pub fn ByteRange::length(self : ByteRange) -> Int32 {
  self.length
}

///|
/// Return the exclusive end byte offset (`offset + length`).
pub fn ByteRange::end(self : ByteRange) -> Int32 {
  self.offset + self.length
}

///|
/// Return whether the range has length zero.
pub fn ByteRange::is_empty(self : ByteRange) -> Bool {
  self.length == 0
}

///|
/// Validate that this range fits inside `[0, total_length)`.
pub fn ByteRange::validate_against(
  self : ByteRange,
  total_length : Int32,
) -> Unit raise CoreError {
  if total_length < 0 {
    raise OutOfBounds(index=self.offset, len=0)
  }
  if self.offset > total_length {
    raise OutOfBounds(index=self.offset, len=total_length)
  }
  if self.length > total_length - self.offset {
    let end = if self.length > MAX_INT32 - self.offset {
      MAX_INT32
    } else {
      self.offset + self.length
    }
    raise OutOfBounds(index=end, len=total_length)
  }
}

///|
/// Validated read-only slice over an immutable `Bytes` buffer.
pub struct ByteSlice {
  data : Bytes
  range : ByteRange
}

///|
/// Debug representation exposing only the sliced bytes.
pub impl Debug for ByteSlice with fn to_repr(self) {
  Debug::to_repr(self.view())
}

///|
/// Logical byte-for-byte equality independent of backing buffer offset or size.
pub impl Eq for ByteSlice with fn equal(self : ByteSlice, other : ByteSlice) -> Bool {
  if self.range.length != other.range.length {
    return false
  }
  self.data.range_equal(
    start=self.range.offset,
    other.data,
    other_start=other.range.offset,
    len=self.range.length,
  )
}

///|
/// Wrap the entire immutable `Bytes` buffer as a `ByteSlice`.
pub fn ByteSlice::from_bytes(bytes : Bytes) -> ByteSlice {
  ByteSlice::{
    data: bytes,
    range: ByteRange::{ offset: 0, length: bytes.length(), },
  }
}

///|
/// Construct a validated `ByteSlice` covering `[offset, offset + length)`.
pub fn ByteSlice::new(
  bytes : Bytes,
  offset~ : Int32,
  length~ : Int32,
) -> ByteSlice raise CoreError {
  let range = ByteRange::new(offset~, length~)
  range.validate_against(bytes.length())
  ByteSlice::{ data: bytes, range, }
}

///|
/// Construct a validated `ByteSlice` from a `ByteRange`.
pub fn ByteSlice::from_range(
  bytes : Bytes,
  range : ByteRange,
) -> ByteSlice raise CoreError {
  range.validate_against(bytes.length())
  ByteSlice::{ data: bytes, range, }
}

///|
/// Return the validated backing range of this slice.
pub fn ByteSlice::range(self : ByteSlice) -> ByteRange {
  self.range
}

///|
/// Return the slice length in bytes.
pub fn ByteSlice::length(self : ByteSlice) -> Int32 {
  self.range.length
}

///|
/// Return whether the slice is empty.
pub fn ByteSlice::is_empty(self : ByteSlice) -> Bool {
  self.range.length == 0
}

///|
/// Return the byte at `index` relative to the start of this slice, or `None`.
pub fn ByteSlice::get(self : ByteSlice, index : Int32) -> Byte? {
  if index < 0 || index >= self.range.length {
    None
  } else {
    Some(self.data[self.range.offset + index])
  }
}

///|
/// Return a zero-copy read-only `BytesView` over this slice.
pub fn ByteSlice::view(self : ByteSlice) -> BytesView {
  self.data.exact_view(
    start=self.range.offset,
    end=self.range.offset + self.range.length,
  )
}

///|
/// Materialize this slice as an owned `Bytes` containing only its bytes.
pub fn ByteSlice::to_bytes(self : ByteSlice) -> Bytes {
  self.view().to_owned()
}

///|
/// Return a validated zero-copy subslice relative to this slice's origin.
pub fn ByteSlice::subslice(
  self : ByteSlice,
  offset~ : Int32,
  length~ : Int32,
) -> ByteSlice raise CoreError {
  let relative = ByteRange::new(offset~, length~)
  relative.validate_against(self.range.length)
  ByteSlice::{
    data: self.data,
    range: ByteRange::{ offset: self.range.offset + offset, length, },
  }
}
