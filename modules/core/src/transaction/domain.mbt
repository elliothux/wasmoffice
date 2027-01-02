///|
/// Generic semantic transaction engine sharing one authoritative history,
/// $O(\Delta)$ chained `StateIdentity`, 4D `Budget` enforcement, single-writer
/// locking, and checked identity allocation across document domains (DOCX, XLSX).

///|
fn permission_label(permission : @base.Permission) -> String {
  match permission {
    @base.Read => "Read"
    @base.EditContent => "EditContent"
    @base.EditStructure => "EditStructure"
    @base.ManageResources => "ManageResources"
    @base.ExportResources => "ExportResources"
  }
}

///|
fn require_non_negative_delta(
  kind : String,
  value : Int32,
) -> Unit raise @base.CoreError {
  if value < 0 {
    raise @base.InvalidTarget(reason="\{kind} must be non-negative")
  }
}

///|
fn compute_domain_initial_state_identity(
  doc_id : @base.DocumentId,
  origin_digest : String,
  initial_state_digest : String,
) -> StateIdentity {
  let h = Hasher128::new()
  h.write_string("domain-v1")
  h.write_u64(doc_id.value())
  h.write_string(origin_digest)
  h.write_string(initial_state_digest)
  h.finish_state_identity()
}

///|
fn derive_domain_next_state_identity(
  prev_state_identity : StateIdentity,
  content_revision_after : @base.ContentRevision,
  mutates_content : Bool,
  semantic_delta_digest : String,
) -> StateIdentity {
  let h = Hasher128::new()
  h.write_string("domain-step-v1")
  h.write_u64(prev_state_identity.hi)
  h.write_u64(prev_state_identity.lo)
  h.write_u64(content_revision_after.value())
  h.write_bool(mutates_content)
  h.write_string(semantic_delta_digest)
  h.finish_state_identity()
}

///|
/// Validated domain commit draft returned by `DomainSession::commit`'s `prepare`.
struct DomainDraft[S, C] {
  next_state : S
  change : C
  semantic_delta_digest : String
  mutates_content : Bool
  ops_used : Int32
  nodes_delta : Int32
  bytes_delta : Int32
  resources_delta : Int32
}

///|
/// Construct a `DomainDraft`, rejecting negative budget deltas with `InvalidTarget`.
pub fn[S, C] DomainDraft::new(
  next_state~ : S,
  change~ : C,
  semantic_delta_digest~ : String,
  mutates_content~ : Bool = true,
  ops_used~ : Int32 = 1,
  nodes_delta~ : Int32 = 0,
  bytes_delta~ : Int32 = 0,
  resources_delta~ : Int32 = 0,
) -> DomainDraft[S, C] raise @base.CoreError {
  require_non_negative_delta("ops_used", ops_used)
  require_non_negative_delta("nodes_delta", nodes_delta)
  require_non_negative_delta("bytes_delta", bytes_delta)
  require_non_negative_delta("resources_delta", resources_delta)
  {
    next_state,
    change,
    semantic_delta_digest,
    mutates_content,
    ops_used,
    nodes_delta,
    bytes_delta,
    resources_delta,
  }
}

///|
/// Immutable domain snapshot carrying monotonic identity and chained `StateIdentity`.
struct DomainSnapshot[S] {
  doc_id : @base.DocumentId
  origin_digest : String
  version_id : @base.VersionId
  revision : @base.Revision
  content_revision : @base.ContentRevision
  state_identity : StateIdentity
  state : S
}

///|
/// Return the document identifier.
pub fn[S] DomainSnapshot::doc_id(self : DomainSnapshot[S]) -> @base.DocumentId {
  self.doc_id
}

///|
/// Return the origin digest bound to this document.
pub fn[S] DomainSnapshot::origin_digest(self : DomainSnapshot[S]) -> String {
  self.origin_digest
}

///|
/// Return the snapshot's version DAG identifier.
pub fn[S] DomainSnapshot::version_id(
  self : DomainSnapshot[S],
) -> @base.VersionId {
  self.version_id
}

///|
/// Return the monotonic commit sequence number (`Revision`).
pub fn[S] DomainSnapshot::revision(self : DomainSnapshot[S]) -> @base.Revision {
  self.revision
}

///|
/// Return the content revision (stable across non-content commits and undo/redo).
pub fn[S] DomainSnapshot::content_revision(
  self : DomainSnapshot[S],
) -> @base.ContentRevision {
  self.content_revision
}

///|
/// Return the snapshot's history-chained opaque `StateIdentity`.
pub fn[S] DomainSnapshot::state_identity(
  self : DomainSnapshot[S],
) -> StateIdentity {
  self.state_identity
}

///|
/// Return the immutable domain state stored in this snapshot.
pub fn[S] DomainSnapshot::state(self : DomainSnapshot[S]) -> S {
  self.state
}

///|
/// Result of an accepted `DomainSession::commit`.
struct DomainCommitOutcome[S, C] {
  snapshot : DomainSnapshot[S]
  change : C
  base_version : @base.VersionId
  base_state_identity : StateIdentity
  target_state_identity : StateIdentity
  content_changed : Bool
}

///|
/// Return the newly published head snapshot.
pub fn[S, C] DomainCommitOutcome::snapshot(
  self : DomainCommitOutcome[S, C],
) -> DomainSnapshot[S] {
  self.snapshot
}

///|
/// Return the domain change record returned by `prepare`.
pub fn[S, C] DomainCommitOutcome::change(self : DomainCommitOutcome[S, C]) -> C {
  self.change
}

///|
/// Return the head version observed before this commit.
pub fn[S, C] DomainCommitOutcome::base_version(
  self : DomainCommitOutcome[S, C],
) -> @base.VersionId {
  self.base_version
}

///|
/// Return the `StateIdentity` observed before this commit.
pub fn[S, C] DomainCommitOutcome::base_state_identity(
  self : DomainCommitOutcome[S, C],
) -> StateIdentity {
  self.base_state_identity
}

///|
/// Return the newly derived chained `StateIdentity`.
pub fn[S, C] DomainCommitOutcome::target_state_identity(
  self : DomainCommitOutcome[S, C],
) -> StateIdentity {
  self.target_state_identity
}

///|
/// Return whether this commit mutated semantic document content.
pub fn[S, C] DomainCommitOutcome::content_changed(
  self : DomainCommitOutcome[S, C],
) -> Bool {
  self.content_changed
}

///|
/// Internal committed entry stored parallel to `undo_stack` for deterministic
/// log export and same-branch candidate rebase.
priv struct DomainLogRecord[C] {
  seq : Int32
  op : C
  before_id : StateIdentity
  after_id : StateIdentity
  mutates_content : Bool
  content_revision_after : @base.ContentRevision
  semantic_delta_digest : String
}

///|
/// Single-writer semantic transaction session managing one authoritative
/// undo/redo history, lineage DAG, checked allocator, and chained `StateIdentity`.
struct DomainSession[S, C] {
  baseline_id : StateIdentity
  mut head : DomainSnapshot[S]?
  mut undo_stack : Array[DomainSnapshot[S]]
  mut redo_stack : Array[DomainSnapshot[S]]
  mut active_log : Array[DomainLogRecord[C]]
  mut redo_log : Array[DomainLogRecord[C]]
  mut allocator : IdentityAllocator
  lineage : VersionLineage
  mut closed : Bool
  mut committing : Bool
  _phantom_change : C?
}

///|
/// Create a new `DomainSession` seeded deterministically from `initial_state_digest`.
pub fn[S, C] DomainSession::new(
  doc_id~ : @base.DocumentId,
  origin_digest~ : String,
  initial_state~ : S,
  initial_state_digest~ : String,
) -> DomainSession[S, C] raise @base.CoreError {
  if origin_digest == "" {
    raise @base.InvalidTarget(reason="origin digest must not be empty")
  }
  let allocator = IdentityAllocator::new()
  let version_id = allocator.alloc_version_id()
  let revision = @base.Revision::new(0UL)
  let content_revision = @base.ContentRevision::new(0UL)
  let state_identity = compute_domain_initial_state_identity(
    doc_id, origin_digest, initial_state_digest,
  )
  let head : DomainSnapshot[S] = {
    doc_id,
    origin_digest,
    version_id,
    revision,
    content_revision,
    state_identity,
    state: initial_state,
  }
  let lineage = VersionLineage::new(version_id)
  {
    baseline_id: state_identity,
    head: Some(head),
    undo_stack: [],
    redo_stack: [],
    active_log: [],
    redo_log: [],
    allocator,
    lineage,
    closed: false,
    committing: false,
    _phantom_change: None,
  }
}

///|
fn[S, C] DomainSession::require_head(
  self : DomainSession[S, C],
) -> DomainSnapshot[S] raise @base.CoreError {
  if self.closed {
    raise @base.ClosedSession(reason="session is closed")
  }
  match self.head {
    Some(snap) => snap
    None => raise @base.ClosedSession(reason="session is closed")
  }
}

///|
fn[S, C, T] DomainSession::with_write_lock(
  self : DomainSession[S, C],
  body : () -> T raise @base.CoreError,
) -> T raise @base.CoreError {
  if self.committing {
    raise @base.InvalidTarget(reason="re-entrant write transaction rejected")
  }
  ignore(self.require_head())
  self.committing = true
  defer {
    self.committing = false
  }
  body()
}

///|
/// Return the current immutable head snapshot, or raise `InvalidTarget` if closed.
pub fn[S, C] DomainSession::snapshot(
  self : DomainSession[S, C],
) -> DomainSnapshot[S] raise @base.CoreError {
  self.require_head()
}

///|
/// Return the current immutable head snapshot, or `None` once closed.
pub fn[S, C] DomainSession::try_snapshot(
  self : DomainSession[S, C],
) -> DomainSnapshot[S]? {
  self.head
}

///|
/// Return the current head domain state, or raise `InvalidTarget` if closed.
pub fn[S, C] DomainSession::state(
  self : DomainSession[S, C],
) -> S raise @base.CoreError {
  self.require_head().state
}

///|
/// Return whether at least one undo step is available.
pub fn[S, C] DomainSession::can_undo(self : DomainSession[S, C]) -> Bool {
  !self.closed && !self.undo_stack.is_empty()
}

///|
/// Return whether at least one redo step is available.
pub fn[S, C] DomainSession::can_redo(self : DomainSession[S, C]) -> Bool {
  !self.closed && !self.redo_stack.is_empty()
}

///|
/// Return the current undo stack depth.
pub fn[S, C] DomainSession::undo_depth(self : DomainSession[S, C]) -> Int32 {
  self.undo_stack.length()
}

///|
/// Return the current redo stack depth.
pub fn[S, C] DomainSession::redo_depth(self : DomainSession[S, C]) -> Int32 {
  self.redo_stack.length()
}

///|
/// Return whether this session has been closed.
pub fn[S, C] DomainSession::is_closed(self : DomainSession[S, C]) -> Bool {
  self.closed
}

///|
/// Return the recorded parent of `version`, or `None` if root or unknown.
pub fn[S, C] DomainSession::parent_of(
  self : DomainSession[S, C],
  version : @base.VersionId,
) -> @base.VersionId? {
  self.lineage.parent_of(version)
}

///|
/// Return the highest identity and revision watermarks allocated by this session.
///
/// Watermarks advance monotonically and never rewind across undo, redo, or failed commits.
pub fn[S, C] DomainSession::high_water_marks(
  self : DomainSession[S, C],
) -> IdentityFloors {
  self.allocator.floors()
}

///|
/// Return whether `ancestor` is a verified unbroken ancestor of `descendant`.
pub fn[S, C] DomainSession::is_verified_ancestor(
  self : DomainSession[S, C],
  ancestor : @base.VersionId,
  descendant : @base.VersionId,
) -> Bool {
  self.lineage.is_verified_ancestor(ancestor, descendant)
}

///|
fn[S, C] DomainSession::commit_locked(
  self : DomainSession[S, C],
  expected_doc_id~ : @base.DocumentId?,
  expected_origin_digest~ : String?,
  expected_version~ : @base.VersionId?,
  expected_state_identity~ : StateIdentity?,
  required_permission~ : @base.Permission,
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
  prepare : (
    S,
    @base.ContentRevision,
    @base.BudgetUsage,
    @base.CancellationToken,
  ) -> DomainDraft[S, C] raise @base.CoreError,
) -> DomainCommitOutcome[S, C] raise @base.CoreError {
  cancel.check()
  let prev = self.require_head()
  match expected_doc_id {
    Some(doc_id) =>
      if prev.doc_id != doc_id {
        raise @base.CandidateConflict(
          reason="expected document id mismatch",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      }
    None => ()
  }
  match expected_origin_digest {
    Some(origin_digest) =>
      if prev.origin_digest != origin_digest {
        raise @base.CandidateConflict(
          reason="expected origin digest mismatch",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      }
    None => ()
  }
  match expected_version {
    Some(version_id) =>
      if prev.version_id != version_id {
        raise @base.CandidateConflict(
          reason="stale base version: expected \{version_id.to_string()}, head is \{prev.version_id.to_string()}",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      }
    None => ()
  }
  match expected_state_identity {
    Some(state_id) =>
      if prev.state_identity != state_id {
        raise @base.CandidateConflict(
          reason="stale base state identity: expected \{state_id.to_string()}, head is \{prev.state_identity.to_string()}",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      }
    None => ()
  }
  permissions.require(
    required_permission,
    detail="domain commit requires \{permission_label(required_permission)} permission",
  )
  let usage = @base.BudgetUsage::new(budget)
  let preview_alloc = self.allocator.snapshot_copy()
  let preview_content_rev = preview_alloc.alloc_content_revision()
  let draft = prepare(prev.state, preview_content_rev, usage, cancel)
  let cur = self.require_head()
  if cur.version_id != prev.version_id {
    raise @base.CandidateConflict(
      reason="session head changed during transaction",
      target=None,
      expected_rev=None,
      actual_rev=None,
    )
  }
  cancel.check()
  usage.check_all(
    ops=draft.ops_used,
    nodes=draft.nodes_delta,
    bytes=draft.bytes_delta,
    resources=draft.resources_delta,
  )
  let next_alloc = self.allocator.snapshot_copy()
  let target_version = next_alloc.alloc_version_id()
  let next_revision = next_alloc.alloc_revision()
  let content_revision_after = if draft.mutates_content {
    next_alloc.alloc_content_revision()
  } else {
    prev.content_revision
  }
  let next_lineage_nodes = self.lineage.prepare_record(
    target_version,
    parent=Some(prev.version_id),
  )
  let target_state_identity = derive_domain_next_state_identity(
    prev.state_identity,
    content_revision_after,
    draft.mutates_content,
    draft.semantic_delta_digest,
  )
  let next_snapshot : DomainSnapshot[S] = {
    doc_id: prev.doc_id,
    origin_digest: prev.origin_digest,
    version_id: target_version,
    revision: next_revision,
    content_revision: content_revision_after,
    state_identity: target_state_identity,
    state: draft.next_state,
  }
  let log_record : DomainLogRecord[C] = {
    seq: self.active_log.length() + 1,
    op: draft.change,
    before_id: prev.state_identity,
    after_id: target_state_identity,
    mutates_content: draft.mutates_content,
    content_revision_after,
    semantic_delta_digest: draft.semantic_delta_digest,
  }
  // Infallible atomic publish.
  self.allocator = next_alloc
  self.lineage.nodes = next_lineage_nodes
  self.undo_stack.push(prev)
  self.redo_stack = []
  self.active_log.push(log_record)
  self.redo_log = []
  self.head = Some(next_snapshot)
  {
    snapshot: next_snapshot,
    change: draft.change,
    base_version: prev.version_id,
    base_state_identity: prev.state_identity,
    target_state_identity,
    content_changed: draft.mutates_content,
  }
}

///|
fn[S, C] DomainSession::commit_inner(
  self : DomainSession[S, C],
  expected_doc_id~ : @base.DocumentId?,
  expected_origin_digest~ : String?,
  expected_version~ : @base.VersionId?,
  expected_state_identity~ : StateIdentity?,
  required_permission~ : @base.Permission,
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
  prepare : (
    S,
    @base.ContentRevision,
    @base.BudgetUsage,
    @base.CancellationToken,
  ) -> DomainDraft[S, C] raise @base.CoreError,
) -> DomainCommitOutcome[S, C] raise @base.CoreError {
  self.with_write_lock(() => {
    self.commit_locked(
      expected_doc_id~,
      expected_origin_digest~,
      expected_version~,
      expected_state_identity~,
      required_permission~,
      permissions~,
      budget~,
      cancel~,
      prepare,
    )
  })
}

///|
/// Atomically prepare, validate, budget-check, and publish a semantic commit
/// guarded by optional optimistic preconditions (`doc_id`, `origin_digest`,
/// `version_id`, and `state_identity`).
///
/// Raises `CandidateConflict` before invoking `prepare` if any supplied
/// precondition disagrees with the current head.
pub fn[S, C] DomainSession::commit_checked(
  self : DomainSession[S, C],
  expected_doc_id? : @base.DocumentId,
  expected_origin_digest? : String,
  expected_version? : @base.VersionId,
  expected_state_identity? : StateIdentity,
  required_permission~ : @base.Permission = @base.Permission::EditContent,
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
  prepare : (
    S,
    @base.ContentRevision,
    @base.BudgetUsage,
    @base.CancellationToken,
  ) -> DomainDraft[S, C] raise @base.CoreError,
) -> DomainCommitOutcome[S, C] raise @base.CoreError {
  self.commit_inner(
    expected_doc_id~,
    expected_origin_digest~,
    expected_version~,
    expected_state_identity~,
    required_permission~,
    permissions~,
    budget~,
    cancel~,
    prepare,
  )
}

///|
/// Atomically prepare, validate, budget-check, and publish a semantic commit.
///
/// Enforces single-writer execution, `cancel`, `required_permission`, 4D
/// `budget`, checked identity allocation, and `O(delta)` `StateIdentity`
/// chaining. Any error leaves head, stacks, lineage, and allocator unchanged.
pub fn[S, C] DomainSession::commit(
  self : DomainSession[S, C],
  required_permission~ : @base.Permission = @base.Permission::EditContent,
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
  prepare : (
    S,
    @base.ContentRevision,
    @base.BudgetUsage,
    @base.CancellationToken,
  ) -> DomainDraft[S, C] raise @base.CoreError,
) -> DomainCommitOutcome[S, C] raise @base.CoreError {
  self.commit_inner(
    expected_doc_id=None,
    expected_origin_digest=None,
    expected_version=None,
    expected_state_identity=None,
    required_permission~,
    permissions~,
    budget~,
    cancel~,
    prepare,
  )
}

///|
/// Atomically hydrate or transform stored states across `head`, `undo_stack`,
/// and `redo_stack` without changing `version_id`, `revision`,
/// `content_revision`, or `state_identity`.
///
/// Validates all mapped states into temporary arrays before swapping, so any
/// failure leaves the session completely unchanged.
pub fn[S, C] DomainSession::map_all_states(
  self : DomainSession[S, C],
  f : (S) -> S raise @base.CoreError,
) -> Unit raise @base.CoreError {
  self.with_write_lock(() => {
    let cur_head = self.require_head()
    let next_head_state = f(cur_head.state)
    ignore(self.require_head())
    let next_undo : Array[DomainSnapshot[S]] = Array(
      capacity=self.undo_stack.length(),
    )
    for snap in self.undo_stack {
      let mapped = f(snap.state)
      ignore(self.require_head())
      next_undo.push({ ..snap, state: mapped, })
    }
    let next_redo : Array[DomainSnapshot[S]] = Array(
      capacity=self.redo_stack.length(),
    )
    for snap in self.redo_stack {
      let mapped = f(snap.state)
      ignore(self.require_head())
      next_redo.push({ ..snap, state: mapped, })
    }
    // Infallible atomic swap.
    self.head = Some({ ..cur_head, state: next_head_state, })
    self.undo_stack = next_undo
    self.redo_stack = next_redo
  })
}

///|
/// Undo the most recent commit, restoring `state`, `content_revision`, and
/// `state_identity` while strictly advancing `version_id` and `revision` and
/// recording lineage. Returns `None` when no undo step is available.
pub fn[S, C] DomainSession::undo(
  self : DomainSession[S, C],
) -> DomainSnapshot[S]? raise @base.CoreError {
  self.with_write_lock(() => {
    let cur_head = self.require_head()
    if self.undo_stack.is_empty() {
      return None
    }
    let prev = self.undo_stack[self.undo_stack.length() - 1]
    let next_alloc = self.allocator.snapshot_copy()
    let next_version = next_alloc.alloc_version_id()
    let next_revision = next_alloc.alloc_revision()
    let next_lineage_nodes = self.lineage.prepare_record(
      next_version,
      parent=Some(cur_head.version_id),
    )
    // Infallible atomic publish.
    ignore(self.undo_stack.pop())
    self.redo_stack.push(cur_head)
    match self.active_log.pop() {
      Some(rec) => self.redo_log.push(rec)
      None => ()
    }
    self.allocator = next_alloc
    self.lineage.nodes = next_lineage_nodes
    let restored : DomainSnapshot[S] = {
      ..prev,
      version_id: next_version,
      revision: next_revision,
    }
    self.head = Some(restored)
    Some(restored)
  })
}

///|
/// Redo the most recently undone commit, restoring `state`, `content_revision`,
/// and `state_identity` while strictly advancing `version_id` and `revision`
/// and recording lineage. Returns `None` when no redo step is available.
pub fn[S, C] DomainSession::redo(
  self : DomainSession[S, C],
) -> DomainSnapshot[S]? raise @base.CoreError {
  self.with_write_lock(() => {
    let cur_head = self.require_head()
    if self.redo_stack.is_empty() {
      return None
    }
    let next = self.redo_stack[self.redo_stack.length() - 1]
    let next_alloc = self.allocator.snapshot_copy()
    let next_version = next_alloc.alloc_version_id()
    let next_revision = next_alloc.alloc_revision()
    let next_lineage_nodes = self.lineage.prepare_record(
      next_version,
      parent=Some(cur_head.version_id),
    )
    // Infallible atomic publish.
    ignore(self.redo_stack.pop())
    self.undo_stack.push(cur_head)
    match self.redo_log.pop() {
      Some(rec) => self.active_log.push(rec)
      None => ()
    }
    self.allocator = next_alloc
    self.lineage.nodes = next_lineage_nodes
    let restored : DomainSnapshot[S] = {
      ..next,
      version_id: next_version,
      revision: next_revision,
    }
    self.head = Some(restored)
    Some(restored)
  })
}

///|
/// Close the session idempotently, releasing active head, undo/redo stacks, and
/// lineage while keeping previously returned `DomainSnapshot` values intact.
pub fn[S, C] DomainSession::close(self : DomainSession[S, C]) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.head = None
  self.undo_stack = []
  self.redo_stack = []
  self.active_log = []
  self.redo_log = []
  self.lineage.clear()
}
