///|
/// Single-writer G02 dirty-state and external save-receipt state machine.
///
/// Enforces that producing in-memory output bytes never clears dirty state:
/// only a matching `Confirmed` receipt for the bound primary target advances
/// `last_confirmed_version`, and dirty state clears only when the current
/// document `ContentRevision` matches that confirmed primary revision (or the
/// initial opened revision before any primary save is confirmed).

///|
const MAX_INT32 : Int32 = 2147483647

///|
const MAX_UINT64 : UInt64 = 0xFFFF_FFFF_FFFF_FFFFUL

///|
const DEFAULT_MAX_PENDING_REQUESTS : Int32 = 64

///|
priv struct PendingSave {
  request_seq : UInt64
  doc_id : @base.DocumentId
  source_id : String
  target : SaveTarget
  version_id : @base.VersionId
  content_revision : @base.ContentRevision
  state_identity : @transaction.StateIdentity
  content_hash : String
}

///|
/// Opaque single-writer coordinator tracking dirty state and in-flight saves.
///
/// `pending_requests` stores compact metadata only and never retains copies
/// of serialized `output_bytes`.
struct SaveCoordinator {
  doc_id : @base.DocumentId
  source_id : String
  mut source_version : UInt64
  primary_target_id : String
  mut initial_content_revision : @base.ContentRevision
  max_pending_requests : Int32
  mut current_version : @base.VersionId
  mut current_content_revision : @base.ContentRevision
  mut current_state_identity : @transaction.StateIdentity
  mut last_confirmed_version : @base.VersionId?
  mut last_confirmed_content_revision : @base.ContentRevision?
  mut last_confirmed_state_identity : @transaction.StateIdentity?
  mut highest_confirmed_seq : UInt64
  mut next_request_seq : UInt64
  pending_requests : Map[UInt64, PendingSave]
  mut closed : Bool
}

///|
/// Construct a `SaveCoordinator` bound to one document, source version, and primary target.
///
/// The initial opened state starts clean (`is_dirty() == false`) while
/// `last_confirmed_version()` remains `None` until the host confirms a primary save.
pub fn SaveCoordinator::new(
  doc_id~ : @base.DocumentId,
  source_id~ : String,
  source_version~ : UInt64,
  primary_target_id~ : String,
  initial_version~ : @base.VersionId,
  initial_content_revision~ : @base.ContentRevision,
  initial_state_identity~ : @transaction.StateIdentity,
  max_pending_requests~ : Int32 = DEFAULT_MAX_PENDING_REQUESTS,
) -> SaveCoordinator raise @base.CoreError {
  if source_id.is_empty() {
    raise @base.InvalidTarget(reason="source_id must not be empty")
  }
  if primary_target_id.is_empty() {
    raise @base.InvalidTarget(reason="primary_target_id must not be empty")
  }
  if max_pending_requests <= 0 {
    raise @base.InvalidTarget(reason="max_pending_requests must be positive")
  }
  {
    doc_id,
    source_id,
    source_version,
    primary_target_id,
    initial_content_revision,
    max_pending_requests,
    current_version: initial_version,
    current_content_revision: initial_content_revision,
    current_state_identity: initial_state_identity,
    last_confirmed_version: None,
    last_confirmed_content_revision: None,
    last_confirmed_state_identity: None,
    highest_confirmed_seq: 0UL,
    next_request_seq: 1UL,
    pending_requests: Map([]),
    closed: false,
  }
}

///|
fn SaveCoordinator::ensure_open(
  self : SaveCoordinator,
) -> Unit raise @base.CoreError {
  if self.closed {
    raise @base.ClosedSession(reason="save coordinator is closed")
  }
}

///|
fn SaveCoordinator::validate_target(
  self : SaveCoordinator,
  target : SaveTarget,
) -> Unit raise @base.CoreError {
  match target {
    Primary(tid) => {
      if tid.is_empty() {
        raise @base.InvalidTarget(reason="primary target id must not be empty")
      }
      if tid != self.primary_target_id {
        raise @base.InvalidTarget(
          reason="primary target mismatch: expected \{self.primary_target_id}, got \{tid}",
        )
      }
    }
    Copy(cid) =>
      if cid.is_empty() {
        raise @base.InvalidTarget(reason="copy target id must not be empty")
      }
  }
}

///|
/// Return the bound document session identity.
pub fn SaveCoordinator::doc_id(self : SaveCoordinator) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the bound source identity.
pub fn SaveCoordinator::source_id(self : SaveCoordinator) -> String {
  self.source_id
}

///|
/// Return the bound source version.
pub fn SaveCoordinator::source_version(self : SaveCoordinator) -> UInt64 {
  self.source_version
}

///|
/// Return the bound primary target identifier.
pub fn SaveCoordinator::primary_target_id(self : SaveCoordinator) -> String {
  self.primary_target_id
}

///|
/// Return the current tracked document `VersionId`.
pub fn SaveCoordinator::current_version(
  self : SaveCoordinator,
) -> @base.VersionId {
  self.current_version
}

///|
/// Return the current tracked document `ContentRevision`.
pub fn SaveCoordinator::current_content_revision(
  self : SaveCoordinator,
) -> @base.ContentRevision {
  self.current_content_revision
}

///|
/// Return the current tracked transaction `StateIdentity`.
pub fn SaveCoordinator::current_state_identity(
  self : SaveCoordinator,
) -> @transaction.StateIdentity {
  self.current_state_identity
}

///|
/// Return the last host-confirmed primary `VersionId`, if any.
pub fn SaveCoordinator::last_confirmed_version(
  self : SaveCoordinator,
) -> @base.VersionId? {
  self.last_confirmed_version
}

///|
/// Return the last host-confirmed primary `ContentRevision`, if any.
pub fn SaveCoordinator::last_confirmed_content_revision(
  self : SaveCoordinator,
) -> @base.ContentRevision? {
  self.last_confirmed_content_revision
}

///|
/// Return the last host-confirmed primary `StateIdentity`, if any.
pub fn SaveCoordinator::last_confirmed_state_identity(
  self : SaveCoordinator,
) -> @transaction.StateIdentity? {
  self.last_confirmed_state_identity
}

///|
/// Return the highest request sequence confirmed on the primary target (`0` if none).
pub fn SaveCoordinator::highest_confirmed_seq(self : SaveCoordinator) -> UInt64 {
  self.highest_confirmed_seq
}

///|
/// Return the number of active unacknowledged save requests.
pub fn SaveCoordinator::pending_request_count(self : SaveCoordinator) -> Int32 {
  self.pending_requests.length()
}

///|
/// Return whether the current document content differs from the confirmed primary state.
///
/// Selection-only commits preserve `ContentRevision`, leaving dirty state unchanged.
/// Undoing back to the confirmed primary (or initial opened) `ContentRevision` clears it.
pub fn SaveCoordinator::is_dirty(self : SaveCoordinator) -> Bool {
  let clean_crev = match self.last_confirmed_content_revision {
    Some(crev) => crev
    None => self.initial_content_revision
  }
  self.current_content_revision != clean_crev
}

///|
/// Return whether this coordinator has been closed.
pub fn SaveCoordinator::is_closed(self : SaveCoordinator) -> Bool {
  self.closed
}

///|
/// Update the coordinator's current document snapshot identity after a commit, undo, or redo.
///
/// Ignored once the coordinator is closed.
pub fn SaveCoordinator::on_document_changed(
  self : SaveCoordinator,
  version_id~ : @base.VersionId,
  content_revision~ : @base.ContentRevision,
  state_identity~ : @transaction.StateIdentity,
) -> Unit {
  if self.closed {
    return
  }
  self.current_version = version_id
  self.current_content_revision = content_revision
  self.current_state_identity = state_identity
}

///|
/// Reset coordinator state after an irreversible document replacement
/// (such as confirmed physical redaction).
///
/// Clears all pre-replacement pending save requests, updates the bound
/// `source_version` and clean baseline snapshot, and resets
/// `last_confirmed_*` to `None` so `is_dirty()` starts clean.
///
/// NEVER resets `next_request_seq` (or `highest_confirmed_seq`), preserving
/// the monotonic request-sequence high-water mark across the session lifetime
/// so pre-replacement receipts can never collide with or settle post-replacement
/// save requests. Ignored once the coordinator is closed.
pub fn SaveCoordinator::reset_for_replacement(
  self : SaveCoordinator,
  source_version~ : UInt64,
  version_id~ : @base.VersionId,
  content_revision~ : @base.ContentRevision,
  state_identity~ : @transaction.StateIdentity,
) -> Unit {
  if self.closed {
    return
  }
  self.pending_requests.clear()
  self.source_version = source_version
  self.initial_content_revision = content_revision
  self.current_version = version_id
  self.current_content_revision = content_revision
  self.current_state_identity = state_identity
  self.last_confirmed_version = None
  self.last_confirmed_content_revision = None
  self.last_confirmed_state_identity = None
}

///|
/// Register a new in-flight save request for the current snapshot without clearing dirty state.
///
/// Rejects closed coordinators, cancelled tokens, source version drift, invalid
/// targets, pending-request budget exhaustion, and sequence overflow atomically
/// before mutating coordinator state.
pub fn SaveCoordinator::prepare_save(
  self : SaveCoordinator,
  target~ : SaveTarget,
  output_bytes~ : Bytes,
  current_source_version~ : UInt64,
  cancel~ : @base.CancellationToken,
) -> SaveRequest raise @base.CoreError {
  self.ensure_open()
  cancel.check()
  if current_source_version != self.source_version {
    raise @base.VersionMismatch(
      expected=self.source_version,
      actual=current_source_version,
      reason="source version drift: expected \{self.source_version}, got \{current_source_version}",
    )
  }
  self.validate_target(target)
  let current_pending = self.pending_requests.length()
  if current_pending >= self.max_pending_requests {
    raise @base.BudgetExceeded(
      kind="pending_save_requests",
      actual=current_pending + 1,
      limit=self.max_pending_requests,
    )
  }
  let seq = self.next_request_seq
  if seq == MAX_UINT64 {
    raise @base.BudgetExceeded(
      kind="save_request_seq",
      actual=MAX_INT32,
      limit=MAX_INT32,
    )
  }
  let content_hash = sha256_prefixed_hex(output_bytes)
  let pending : PendingSave = {
    request_seq: seq,
    doc_id: self.doc_id,
    source_id: self.source_id,
    target,
    version_id: self.current_version,
    content_revision: self.current_content_revision,
    state_identity: self.current_state_identity,
    content_hash,
  }
  self.next_request_seq = seq + 1UL
  self.pending_requests[seq] = pending
  {
    request_seq: seq,
    doc_id: self.doc_id,
    source_id: self.source_id,
    source_version: self.source_version,
    target,
    version_id: pending.version_id,
    content_revision: pending.content_revision,
    state_identity: pending.state_identity,
    content_hash,
    output_bytes,
  }
}

///|
fn receipt_mismatch_reason(
  pending : PendingSave,
  receipt : SaveReceipt,
) -> String? {
  if receipt.doc_id != pending.doc_id {
    return Some("receipt doc_id mismatch")
  }
  if receipt.source_id != pending.source_id {
    return Some("receipt source_id mismatch")
  }
  if receipt.target != pending.target {
    return Some("receipt target mismatch")
  }
  if receipt.version_id != pending.version_id {
    return Some("receipt version_id mismatch")
  }
  if receipt.content_hash != pending.content_hash {
    return Some("receipt content_hash mismatch")
  }
  None
}

///|
fn SaveCoordinator::non_confirming_ack(
  self : SaveCoordinator,
  reason : String,
) -> AckResult {
  if self.is_dirty() {
    StillDirty(reason~)
  } else {
    RemainsClean(reason~)
  }
}

///|
fn non_confirming_outcome_reason(outcome : SaveOutcome) -> String {
  match outcome {
    Confirmed => "copy save does not confirm primary target"
    Failed(reason~) => "save failed: \{reason}"
    Cancelled(reason~) => "save cancelled: \{reason}"
    StreamIncomplete(bytes_written~, total_bytes~) =>
      "save stream incomplete: \{bytes_written}/\{total_bytes} bytes"
  }
}

///|
/// Reconcile an external host `SaveReceipt` against an active pending request.
///
/// Mismatched or spoofed receipts return `Ignored` without consuming the
/// legitimate pending request or altering dirty state. Superseded primary
/// receipts (`request_seq <= highest_confirmed_seq`) return `Ignored`
/// regardless of outcome.
pub fn SaveCoordinator::acknowledge_save(
  self : SaveCoordinator,
  receipt : SaveReceipt,
) -> AckResult raise @base.CoreError {
  self.ensure_open()
  let pending = match self.pending_requests.get(receipt.request_seq) {
    Some(p) => p
    None => return Ignored(reason="unknown or already settled save request")
  }
  match receipt_mismatch_reason(pending, receipt) {
    Some(reason) => return Ignored(reason~)
    None => ()
  }
  match pending.target {
    Copy(_) => {
      self.pending_requests.remove(pending.request_seq)
      self.non_confirming_ack(non_confirming_outcome_reason(receipt.outcome))
    }
    Primary(tid) => {
      if tid != self.primary_target_id {
        return Ignored(reason="primary target mismatch")
      }
      self.pending_requests.remove(pending.request_seq)
      if pending.request_seq <= self.highest_confirmed_seq {
        return Ignored(reason="superseded by newer confirmed save")
      }
      match receipt.outcome {
        Confirmed => {
          self.highest_confirmed_seq = pending.request_seq
          self.last_confirmed_version = Some(pending.version_id)
          self.last_confirmed_content_revision = Some(pending.content_revision)
          self.last_confirmed_state_identity = Some(pending.state_identity)
          if self.is_dirty() {
            StillDirty(reason="newer edits remain unconfirmed")
          } else {
            DirtyCleared
          }
        }
        outcome =>
          self.non_confirming_ack(non_confirming_outcome_reason(outcome))
      }
    }
  }
}

///|
/// Cancel and remove an in-flight save request, returning whether it existed.
pub fn SaveCoordinator::cancel_save(
  self : SaveCoordinator,
  request_seq : UInt64,
) -> Bool {
  if !self.pending_requests.contains(request_seq) {
    return false
  }
  self.pending_requests.remove(request_seq)
  true
}

///|
/// Close the coordinator and drop all pending requests. Idempotent.
pub fn SaveCoordinator::close(self : SaveCoordinator) -> Unit {
  self.closed = true
  self.pending_requests.clear()
}
