///|
/// Immutable G02 save-contract value types and pure-memory read telemetry.
///
/// Format-agnostic and host-agnostic: carries no storage, filesystem, DOM,
/// OOXML, or renderer state.

///|
/// Destination identity distinguishing primary save writes from Save-As copies.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum SaveTarget {
  Primary(String)
  Copy(String)
}

///|
/// Return the underlying target identifier string.
pub fn SaveTarget::target_id(self : SaveTarget) -> String {
  match self {
    Primary(id) => id
    Copy(id) => id
  }
}

///|
/// Host-reported outcome of an external save write attempt.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum SaveOutcome {
  Confirmed
  Failed(reason~ : String)
  Cancelled(reason~ : String)
  StreamIncomplete(bytes_written~ : Int32, total_bytes~ : Int32)
}

///|
/// Result of acknowledging a `SaveReceipt` against `SaveCoordinator`.
#derive(Debug, Eq)
pub(all) enum AckResult {
  DirtyCleared
  StillDirty(reason~ : String)
  RemainsClean(reason~ : String)
  Ignored(reason~ : String)
}

///|
/// Immutable save request produced in memory before any external write occurs.
///
/// Holding a `SaveRequest` never implies durable persistence; the caller must
/// write `output_bytes` externally and submit a matching `SaveReceipt`.
#derive(Debug, Eq)
struct SaveRequest {
  request_seq : UInt64
  doc_id : @base.DocumentId
  source_id : String
  source_version : UInt64
  target : SaveTarget
  version_id : @base.VersionId
  content_revision : @base.ContentRevision
  state_identity : @transaction.StateIdentity
  content_hash : String
  output_bytes : Bytes
}

///|
/// Return the strictly monotonic per-session save request sequence number.
pub fn SaveRequest::request_seq(self : SaveRequest) -> UInt64 {
  self.request_seq
}

///|
/// Return the document session identity bound to this request.
pub fn SaveRequest::doc_id(self : SaveRequest) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the source identity bound to this request.
pub fn SaveRequest::source_id(self : SaveRequest) -> String {
  self.source_id
}

///|
/// Return the source version verified when this request was prepared.
pub fn SaveRequest::source_version(self : SaveRequest) -> UInt64 {
  self.source_version
}

///|
/// Return the destination target (`Primary` or `Copy`).
pub fn SaveRequest::target(self : SaveRequest) -> SaveTarget {
  self.target
}

///|
/// Return the document snapshot `VersionId` encoded in `output_bytes`.
pub fn SaveRequest::version_id(self : SaveRequest) -> @base.VersionId {
  self.version_id
}

///|
/// Return the document `ContentRevision` encoded in `output_bytes`.
pub fn SaveRequest::content_revision(
  self : SaveRequest,
) -> @base.ContentRevision {
  self.content_revision
}

///|
/// Return the transaction `StateIdentity` encoded in `output_bytes`.
pub fn SaveRequest::state_identity(
  self : SaveRequest,
) -> @transaction.StateIdentity {
  self.state_identity
}

///|
/// Return the deterministic SHA-256 digest (`"sha256:<hex>"`) of `output_bytes`.
pub fn SaveRequest::content_hash(self : SaveRequest) -> String {
  self.content_hash
}

///|
/// Return the immutable in-memory output bytes to be written by the host.
pub fn SaveRequest::output_bytes(self : SaveRequest) -> Bytes {
  self.output_bytes
}

///|
/// Return the byte length of `output_bytes`.
pub fn SaveRequest::byte_length(self : SaveRequest) -> Int32 {
  self.output_bytes.length()
}

///|
/// Immutable host receipt reporting the outcome of an external save attempt.
#derive(Debug, Eq)
struct SaveReceipt {
  request_seq : UInt64
  doc_id : @base.DocumentId
  source_id : String
  target : SaveTarget
  version_id : @base.VersionId
  content_hash : String
  outcome : SaveOutcome
}

///|
/// Construct an immutable `SaveReceipt`.
pub fn SaveReceipt::new(
  request_seq~ : UInt64,
  doc_id~ : @base.DocumentId,
  source_id~ : String,
  target~ : SaveTarget,
  version_id~ : @base.VersionId,
  content_hash~ : String,
  outcome~ : SaveOutcome,
) -> SaveReceipt {
  { request_seq, doc_id, source_id, target, version_id, content_hash, outcome, }
}

///|
/// Return the sequence number of the save request this receipt reports on.
pub fn SaveReceipt::request_seq(self : SaveReceipt) -> UInt64 {
  self.request_seq
}

///|
/// Return the document session identity reported by the host.
pub fn SaveReceipt::doc_id(self : SaveReceipt) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the source identity reported by the host.
pub fn SaveReceipt::source_id(self : SaveReceipt) -> String {
  self.source_id
}

///|
/// Return the destination target reported by the host.
pub fn SaveReceipt::target(self : SaveReceipt) -> SaveTarget {
  self.target
}

///|
/// Return the document snapshot `VersionId` reported by the host.
pub fn SaveReceipt::version_id(self : SaveReceipt) -> @base.VersionId {
  self.version_id
}

///|
/// Return the content digest reported by the host.
pub fn SaveReceipt::content_hash(self : SaveReceipt) -> String {
  self.content_hash
}

///|
/// Return the host-reported write outcome.
pub fn SaveReceipt::outcome(self : SaveReceipt) -> SaveOutcome {
  self.outcome
}

///|
/// Immutable telemetry snapshot recording read/write work for pure-memory runs.
///
/// Storage, filesystem, and recovery-probe call counters are validated to be
/// strictly `0` so pure-memory invariants cannot be silently bypassed.
#derive(Debug, Eq)
struct ReadTelemetry {
  first_readable_bytes : Int32
  editable_bytes : Int32
  pre_save_bytes : Int32
  parsed_xml_parts : Int32
  serialized_xml_parts : Int32
  storage_api_calls : Int32
  fs_api_calls : Int32
  recovery_probe_calls : Int32
}

///|
fn require_non_negative_metric(
  name : String,
  value : Int32,
) -> Unit raise @base.CoreError {
  if value < 0 {
    raise @base.ResourceViolation(
      reason="telemetry metric \{name} must be non-negative: \{value}",
      resource=None,
    )
  }
}

///|
fn require_zero_host_calls(
  name : String,
  value : Int32,
) -> Unit raise @base.CoreError {
  if value != 0 {
    raise @base.ResourceViolation(
      reason="pure-memory telemetry forbids non-zero \{name}: \{value}",
      resource=None,
    )
  }
}

///|
/// Construct a validated pure-memory `ReadTelemetry` record.
///
/// Raises `ResourceViolation` if any byte/part metric is negative or if any of
/// `storage_api_calls`, `fs_api_calls`, or `recovery_probe_calls` is non-zero.
pub fn ReadTelemetry::new(
  first_readable_bytes~ : Int32,
  editable_bytes~ : Int32,
  pre_save_bytes~ : Int32,
  parsed_xml_parts~ : Int32,
  serialized_xml_parts~ : Int32,
  storage_api_calls~ : Int32 = 0,
  fs_api_calls~ : Int32 = 0,
  recovery_probe_calls~ : Int32 = 0,
) -> ReadTelemetry raise @base.CoreError {
  require_non_negative_metric("first_readable_bytes", first_readable_bytes)
  require_non_negative_metric("editable_bytes", editable_bytes)
  require_non_negative_metric("pre_save_bytes", pre_save_bytes)
  require_non_negative_metric("parsed_xml_parts", parsed_xml_parts)
  require_non_negative_metric("serialized_xml_parts", serialized_xml_parts)
  require_zero_host_calls("storage_api_calls", storage_api_calls)
  require_zero_host_calls("fs_api_calls", fs_api_calls)
  require_zero_host_calls("recovery_probe_calls", recovery_probe_calls)
  {
    first_readable_bytes,
    editable_bytes,
    pre_save_bytes,
    parsed_xml_parts,
    serialized_xml_parts,
    storage_api_calls,
    fs_api_calls,
    recovery_probe_calls,
  }
}

///|
/// Return a zeroed pure-memory `ReadTelemetry` snapshot.
pub fn ReadTelemetry::zero() -> ReadTelemetry {
  {
    first_readable_bytes: 0,
    editable_bytes: 0,
    pre_save_bytes: 0,
    parsed_xml_parts: 0,
    serialized_xml_parts: 0,
    storage_api_calls: 0,
    fs_api_calls: 0,
    recovery_probe_calls: 0,
  }
}

///|
/// Return bytes read before the document first became readable.
pub fn ReadTelemetry::first_readable_bytes(self : ReadTelemetry) -> Int32 {
  self.first_readable_bytes
}

///|
/// Return bytes read before the document became editable.
pub fn ReadTelemetry::editable_bytes(self : ReadTelemetry) -> Int32 {
  self.editable_bytes
}

///|
/// Return bytes read prior to producing save output.
pub fn ReadTelemetry::pre_save_bytes(self : ReadTelemetry) -> Int32 {
  self.pre_save_bytes
}

///|
/// Return the number of XML parts parsed.
pub fn ReadTelemetry::parsed_xml_parts(self : ReadTelemetry) -> Int32 {
  self.parsed_xml_parts
}

///|
/// Return the number of XML parts serialized.
pub fn ReadTelemetry::serialized_xml_parts(self : ReadTelemetry) -> Int32 {
  self.serialized_xml_parts
}

///|
/// Return host storage API calls observed (always `0` in pure-memory mode).
pub fn ReadTelemetry::storage_api_calls(self : ReadTelemetry) -> Int32 {
  self.storage_api_calls
}

///|
/// Return filesystem API calls observed (always `0` in pure-memory mode).
pub fn ReadTelemetry::fs_api_calls(self : ReadTelemetry) -> Int32 {
  self.fs_api_calls
}

///|
/// Return recovery probe calls observed (always `0` in pure-memory mode).
pub fn ReadTelemetry::recovery_probe_calls(self : ReadTelemetry) -> Int32 {
  self.recovery_probe_calls
}
