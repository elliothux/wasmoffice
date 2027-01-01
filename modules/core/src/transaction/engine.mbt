///|
/// Stateful document transaction session managing immutable snapshots,
/// branch-independent allocation, version lineage, undo/redo, and atomic commits.

///|
/// Mutable document session owning optional current head (cleared on `close`),
/// private version lineage, undo/redo stacks, and an owned monotonic allocator.
struct Session {
  lineage_id : UInt64
  mut head : Snapshot?
  mut allocator : IdentityAllocator
  lineage : VersionLineage
  mut commit_edits : Hamt[FixedArray[EditStep]]
  mut undo_stack : Array[Snapshot]
  mut redo_stack : Array[Snapshot]
  mut closed : Bool
  mut in_transaction : Bool
}

///|
/// Create a new document session initialized from `initial_texts`.
pub fn Session::new(
  doc_id~ : @base.DocumentId,
  origin_digest~ : String,
  initial_texts~ : Array[String],
) -> Session raise @base.CoreError {
  if origin_digest == "" {
    raise @base.InvalidTarget(reason="origin digest must not be empty")
  }
  let lineage_id = alloc_lineage_id()
  let allocator = IdentityAllocator::new()
  let entries : Array[@sequence.SeqEntry[TextBlock]] = Array(
    capacity=initial_texts.length(),
  )
  let mut max_node_id = @base.NodeId::new(0UL)
  let mut max_node_rev = @base.NodeRev::new(0UL)
  for text in initial_texts {
    validate_utf16_text(text)
    let id = allocator.alloc_node_id()
    let rev = allocator.alloc_node_rev()
    if id > max_node_id {
      max_node_id = id
    }
    if rev > max_node_rev {
      max_node_rev = rev
    }
    entries.push(
      @sequence.SeqEntry::new(id, rev, text.length(), TextBlock::new(text)),
    )
  }
  let blocks = @sequence.PersistentSeq::from_array(entries)
  let version_id = allocator.alloc_version_id()
  let revision = @base.Revision::new(0UL)
  let content_revision = @base.ContentRevision::new(0UL)
  let state_identity = compute_initial_state_identity(
    doc_id,
    origin_digest,
    version_id,
    revision,
    content_revision,
    entries,
  )
  let head : Snapshot = {
    doc_id,
    origin_digest,
    version_id,
    revision,
    content_revision,
    state_identity,
    max_node_id,
    max_node_rev,
    max_resource_id: @base.ResourceId::new(0UL),
    total_block_resource_refs: 0,
    blocks,
    selection: Selection::empty(),
    resources: ResourceTable::empty(),
  }
  let lineage = VersionLineage::new(version_id)
  {
    lineage_id,
    head: Some(head),
    allocator,
    lineage,
    commit_edits: Hamt::empty(),
    undo_stack: [],
    redo_stack: [],
    closed: false,
    in_transaction: false,
  }
}

///|
/// Reload a session from a persisted `Snapshot` without prior version lineage.
///
/// Validates resource integrity across `snapshot`, allocates a fresh
/// process-monotonic lineage ID, marks lineage truncated, and clones
/// `allocator` before advancing it in `O(1)` past `snapshot`'s high-water
/// marks so caller mutations cannot alias or rewind session identities.
pub fn Session::reload_from_snapshot(
  snapshot : Snapshot,
  allocator~ : IdentityAllocator,
) -> Session raise @base.CoreError {
  if snapshot.origin_digest == "" {
    raise @base.InvalidTarget(reason="origin digest must not be empty")
  }
  verify_snapshot_integrity(snapshot)
  let lineage_id = alloc_lineage_id()
  let internal_alloc = allocator.snapshot_copy()
  internal_alloc.advance_past_snapshot(snapshot)
  let lineage = VersionLineage::new(snapshot.version_id, truncated=true)
  {
    lineage_id,
    head: Some(snapshot),
    allocator: internal_alloc,
    lineage,
    commit_edits: Hamt::empty(),
    undo_stack: [],
    redo_stack: [],
    closed: false,
    in_transaction: false,
  }
}

///|
/// Clone the current allocator counters so failed batches leave allocator untouched.
fn IdentityAllocator::snapshot_copy(self : IdentityAllocator) -> IdentityAllocator {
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
fn Session::ensure_open(self : Session) -> Unit raise @base.CoreError {
  if self.closed {
    raise @base.InvalidTarget(reason="session is closed")
  }
}

///|
fn[T] Session::with_transaction(
  self : Session,
  body : () -> T raise @base.CoreError,
) -> T raise @base.CoreError {
  if self.in_transaction {
    raise @base.InvalidTarget(reason="re-entrant write transaction rejected")
  }
  self.ensure_open()
  self.in_transaction = true
  defer {
    self.in_transaction = false
  }
  body()
}

fn Session::require_head(self : Session) -> Snapshot raise @base.CoreError {
  if self.closed {
    raise @base.InvalidTarget(reason="session is closed")
  }
  match self.head {
    Some(snap) => snap
    None => raise @base.InvalidTarget(reason="session is closed")
  }
}

///|
/// Return the current immutable head `Snapshot`, or raise `InvalidTarget` if closed.
pub fn Session::snapshot(self : Session) -> Snapshot raise @base.CoreError {
  self.require_head()
}

///|
/// Return the current immutable head `Snapshot`, or `None` once closed.
pub fn Session::try_snapshot(self : Session) -> Snapshot? {
  self.head
}

///|
/// Return whether `ancestor` is a verified unbroken ancestor of `descendant`.
pub fn Session::is_verified_ancestor(
  self : Session,
  ancestor : @base.VersionId,
  descendant : @base.VersionId,
) -> Bool {
  self.lineage.is_verified_ancestor(ancestor, descendant)
}

///|
/// Return the recorded parent of `version`, or `None` if root or unknown.
pub fn Session::parent_of(
  self : Session,
  version : @base.VersionId,
) -> @base.VersionId? {
  self.lineage.parent_of(version)
}

///|
/// Return the number of retained known versions in the session lineage.
pub fn Session::history_depth(self : Session) -> Int {
  self.lineage.known_count()
}

///|
/// Return whether the session lineage has been truncated or reloaded.
pub fn Session::is_history_truncated(self : Session) -> Bool {
  self.lineage.is_truncated()
}

///|
/// Return whether `version` exists in the retained session lineage.
pub fn Session::contains_version(
  self : Session,
  version : @base.VersionId,
) -> Bool {
  self.lineage.contains(version)
}

///|
/// Return the highest allocated identity/revision floors in this session.
pub fn Session::high_water_marks(self : Session) -> IdentityFloors {
  self.allocator.floors()
}

///|
/// Return whether the session has been closed.
pub fn Session::is_closed(self : Session) -> Bool {
  self.closed
}

///|
/// Return the number of distinct active logical resources held by the session.
pub fn Session::active_resource_count(self : Session) -> Int {
  match self.head {
    Some(snap) => snap.resources.active_count()
    None => 0
  }
}

///|
/// Return total declared bytes of active logical resources held by the session.
pub fn Session::active_resource_bytes(self : Session) -> Int {
  match self.head {
    Some(snap) => snap.resources.total_bytes()
    None => 0
  }
}

///|
/// Return the current undo stack depth.
pub fn Session::undo_depth(self : Session) -> Int {
  self.undo_stack.length()
}

///|
/// Return the current redo stack depth.
pub fn Session::redo_depth(self : Session) -> Int {
  self.redo_stack.length()
}

///|
/// Return whether at least one undo step is available.
pub fn Session::can_undo(self : Session) -> Bool {
  !self.closed && !self.undo_stack.is_empty()
}

///|
/// Return whether at least one redo step is available.
pub fn Session::can_redo(self : Session) -> Bool {
  !self.closed && !self.redo_stack.is_empty()
}

///|
/// Capture a branch-independent `Candidate` resolved against the current head.
///
/// Binds the session's lineage identity and a monotonic candidate ID. Advances
/// the session allocator only after every op resolves and stages cleanly, so a
/// failed capture leaves `high_water_marks()` unchanged and concurrently
/// captured valid candidates never receive overlapping node IDs or revisions.
pub fn capture_candidate(
  session : Session,
  user_ops : Array[UserOp],
) -> Candidate raise @base.CoreError {
  session.with_transaction(() => {
    let head = session.require_head()
    let temp_allocator = session.allocator.snapshot_copy()
    let staged = StagedState::from_snapshot(head)
    for op in user_ops {
      let resolved = resolve_user_op(staged, op, temp_allocator)
      apply_resolved_op(staged, resolved, None)
      staged.resolved_ops.push(resolved)
    }
    session.allocator = temp_allocator
    {
      doc_id: head.doc_id,
      origin_digest: head.origin_digest,
      lineage_id: session.lineage_id,
      base_version: head.version_id,
      resolved_ops: FixedArray::from_array(staged.resolved_ops),
      read_preconditions: FixedArray::from_array(staged.read_preconditions),
      content_changed: staged.content_changed,
      consumed: false,
    }
  })
}

///|
fn finalize_commit(
  session : Session,
  staged : StagedState,
  temp_allocator : IdentityAllocator?,
  rebased : Bool,
  expected_base_head_version~ : @base.VersionId,
  consumed_candidate~ : Candidate?,
) -> CommitOutcome raise @base.CoreError {
  // Phase 1: perform all fallible validation and preparation before mutating session.
  if session.closed {
    raise @base.InvalidTarget(reason="session closed during transaction")
  }
  let prev = match session.head {
    Some(h) => h
    None => raise @base.InvalidTarget(reason="session closed during transaction")
  }
  if prev.version_id != expected_base_head_version {
    raise @base.CandidateConflict(
      reason="session head changed during transaction",
      target=None,
      expected_rev=None,
      actual_rev=None,
    )
  }
  match consumed_candidate {
    Some(cand) =>
      if cand.consumed {
        raise @base.CandidateConflict(
          reason="candidate has already been consumed",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      }
    None => ()
  }
  validate_selection_rev_in_seq(staged.blocks, staged.selection)
  let next_alloc = match temp_allocator {
    Some(alloc) => alloc
    None => session.allocator.snapshot_copy()
  }
  let target_version = next_alloc.alloc_version_id()
  let commit_seq = next_alloc.alloc_revision()
  let content_revision_after = if staged.content_changed {
    next_alloc.alloc_content_revision()
  } else {
    prev.content_revision
  }
  let next_lineage_nodes = session.lineage.prepare_record(
    target_version,
    parent=Some(prev.version_id),
  )
  let next_commit_edits = session.commit_edits.set(
    target_version.value(),
    FixedArray::from_array(staged.edit_steps),
  )
  let resolved_ops = FixedArray::from_array(staged.resolved_ops)
  let attached_resources = FixedArray::from_array(staged.attached_resources)
  let target_state_identity = derive_next_state_identity(
    prev.state_identity,
    prev.doc_id,
    prev.origin_digest,
    prev.version_id,
    target_version,
    commit_seq,
    content_revision_after,
    staged.content_changed,
    resolved_ops,
    attached_resources,
    staged.selection,
  )
  let next_snapshot : Snapshot = {
    doc_id: prev.doc_id,
    origin_digest: prev.origin_digest,
    version_id: target_version,
    revision: commit_seq,
    content_revision: content_revision_after,
    state_identity: target_state_identity,
    max_node_id: staged.max_node_id,
    max_node_rev: staged.max_node_rev,
    max_resource_id: staged.max_resource_id,
    total_block_resource_refs: staged.total_block_resource_refs,
    blocks: staged.blocks,
    selection: staged.selection,
    resources: staged.resources,
  }
  let cs : ChangeSet = {
    doc_id: prev.doc_id,
    origin_digest: prev.origin_digest,
    base_version: prev.version_id,
    target_version,
    base_state_identity: prev.state_identity,
    target_state_identity,
    commit_seq,
    content_revision_after,
    content_changed: staged.content_changed,
    resolved_ops,
    attached_resources,
    selection_after: staged.selection,
  }
  // Phase 2: infallible atomic publish.
  match consumed_candidate {
    Some(cand) => cand.consumed = true
    None => ()
  }
  session.allocator = next_alloc
  session.lineage.nodes = next_lineage_nodes
  session.commit_edits = next_commit_edits
  session.undo_stack.push(prev)
  session.redo_stack = []
  session.head = Some(next_snapshot)
  { snapshot: next_snapshot, change_set: Some(cs), rebased }
}

///|
/// White-box test entry point accepting a per-step fault-injection hook.
fn commit_batch_with_hook(
  session : Session,
  ops : Array[UserOp],
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
  before_step? : (Int) -> Unit,
) -> CommitOutcome raise @base.CoreError {
  session.with_transaction(() => {
    cancel.check()
    let cur_head = session.require_head()
    if ops.is_empty() {
      return { snapshot: cur_head, change_set: None, rebased: false }
    }
    let base_head_version = cur_head.version_id
    let budget_usage = @base.BudgetUsage::new(budget)
    let temp_allocator = session.allocator.snapshot_copy()
    let staged = StagedState::from_snapshot(cur_head)
    for i in 0..<ops.length() {
      match before_step {
        Some(cb) => cb(i)
        None => ()
      }
      if session.closed || session.head is None {
        raise @base.InvalidTarget(reason="session closed during transaction")
      }
      cancel.check()
      let resolved = resolve_user_op(staged, ops[i], temp_allocator)
      apply_resolved_op(staged, resolved, Some(permissions))
      check_staged_budget(staged, budget_usage, i + 1)
      staged.resolved_ops.push(resolved)
    }
    cancel.check()
    finalize_commit(
      session,
      staged,
      Some(temp_allocator),
      false,
      expected_base_head_version=base_head_version,
      consumed_candidate=None,
    )
  })
}

///|
/// Atomically resolve, validate, and commit a batch of `UserOp` values.
///
/// Enforces single-writer execution, `permissions`, `budget`, `cancel`, target
/// validity, anchor freshness, and resource isolation at every step. On any
/// error, `session` remains completely unchanged.
pub fn commit_batch(
  session : Session,
  ops : Array[UserOp],
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
) -> CommitOutcome raise @base.CoreError {
  commit_batch_with_hook(session, ops, permissions~, budget~, cancel~)
}

///|
/// White-box test entry point accepting a per-step fault-injection hook.
fn submit_candidate_with_hook(
  session : Session,
  candidate : Candidate,
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
  before_step? : (Int) -> Unit,
) -> CommitOutcome raise @base.CoreError {
  session.with_transaction(() => {
    cancel.check()
    let cur_head = session.require_head()
    if candidate.doc_id != cur_head.doc_id {
      raise @base.CandidateConflict(
        reason="candidate document id mismatch",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    if candidate.origin_digest != cur_head.origin_digest {
      raise @base.CandidateConflict(
        reason="candidate origin digest mismatch",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    if candidate.lineage_id != session.lineage_id {
      raise @base.CandidateConflict(
        reason="candidate belongs to a different or reloaded session lineage",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    if candidate.consumed {
      raise @base.CandidateConflict(
        reason="candidate has already been consumed",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    if !session.lineage.is_verified_ancestor(
        candidate.base_version,
        cur_head.version_id,
      ) {
      raise @base.CandidateConflict(
        reason="candidate base version is not a verified ancestor of head",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    for pre in candidate.read_preconditions {
      match cur_head.blocks.get_by_id(pre.node_id) {
        None =>
          raise @base.CandidateConflict(
            reason="read precondition node was deleted",
            target=Some(pre.node_id),
            expected_rev=Some(pre.rev),
            actual_rev=None,
          )
        Some(entry) =>
          if entry.rev != pre.rev {
            raise @base.CandidateConflict(
              reason="read precondition node was modified",
              target=Some(pre.node_id),
              expected_rev=Some(pre.rev),
              actual_rev=Some(entry.rev),
            )
          }
      }
    }
    let base_head_version = cur_head.version_id
    let rebased = candidate.base_version != base_head_version
    if candidate.resolved_ops.length() == 0 {
      candidate.consumed = true
      return { snapshot: cur_head, change_set: None, rebased }
    }
    let budget_usage = @base.BudgetUsage::new(budget)
    let staged = StagedState::from_snapshot(cur_head)
    for i in 0..<candidate.resolved_ops.length() {
      match before_step {
        Some(cb) => cb(i)
        None => ()
      }
      if session.closed || session.head is None {
        raise @base.InvalidTarget(reason="session closed during transaction")
      }
      cancel.check()
      let raw_op = candidate.resolved_ops[i]
      let effective_op = match raw_op {
        RSetSelection(selection~) =>
          RSetSelection(
            selection=relocate_selection_for_candidate(
              selection,
              staged.blocks,
              candidate.base_version,
              base_head_version,
              session.lineage,
              session.commit_edits,
            ),
          )
        other => other
      }
      apply_resolved_op(staged, effective_op, Some(permissions))
      check_staged_budget(staged, budget_usage, i + 1)
      staged.resolved_ops.push(effective_op)
    }
    cancel.check()
    finalize_commit(
      session,
      staged,
      None,
      rebased,
      expected_base_head_version=base_head_version,
      consumed_candidate=Some(candidate),
    )
  })
}

///|
/// Validate and atomically submit a previously captured `Candidate`.
///
/// Checks document ID, origin digest, session lineage identity, `O(1)`
/// single-use candidate flag, unbroken non-truncated ancestry, read
/// preconditions, permissions, budget, and cancellation. Relocates stale
/// selection anchors strictly along recorded lineage edits or rejects.
pub fn submit_candidate(
  session : Session,
  candidate : Candidate,
  permissions~ : @base.PermissionSet,
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken,
) -> CommitOutcome raise @base.CoreError {
  submit_candidate_with_hook(
    session,
    candidate,
    permissions~,
    budget~,
    cancel~,
  )
}

///|
/// Undo the most recent commit, restoring original node identities, revisions,
/// and `StateIdentity` while strictly advancing commit `Revision`.
///
/// Uses atomic peek-validate-publish so failures leave stacks, head, and
/// allocator unchanged. Returns `None` when no undo step is available.
pub fn undo(session : Session) -> Snapshot? raise @base.CoreError {
  session.with_transaction(() => {
    let cur_head = session.require_head()
    if session.undo_stack.is_empty() {
      return None
    }
    let prev = session.undo_stack[session.undo_stack.length() - 1]
    let temp_alloc = session.allocator.snapshot_copy()
    let next_rev = temp_alloc.alloc_revision()
    // Infallible atomic publish.
    ignore(session.undo_stack.pop())
    session.redo_stack.push(cur_head)
    session.allocator = temp_alloc
    let restored = { ..prev, revision: next_rev }
    session.head = Some(restored)
    Some(restored)
  })
}

///|
/// Redo the most recently undone commit while strictly advancing commit `Revision`.
///
/// Uses atomic peek-validate-publish so failures leave stacks, head, and
/// allocator unchanged. Returns `None` when no redo step is available.
pub fn redo(session : Session) -> Snapshot? raise @base.CoreError {
  session.with_transaction(() => {
    let cur_head = session.require_head()
    if session.redo_stack.is_empty() {
      return None
    }
    let next = session.redo_stack[session.redo_stack.length() - 1]
    let temp_alloc = session.allocator.snapshot_copy()
    let next_rev = temp_alloc.alloc_revision()
    // Infallible atomic publish.
    ignore(session.redo_stack.pop())
    session.undo_stack.push(cur_head)
    session.allocator = temp_alloc
    let restored = { ..next, revision: next_rev }
    session.head = Some(restored)
    Some(restored)
  })
}

///|
/// Truncate lineage history strictly below `keep_from` in `O(H)` time and prune
/// unreachable edit records and undo/redo entries so pruned versions can never
/// be mistaken for ancestors or used for anchor relocation.
pub fn truncate_history(
  session : Session,
  keep_from : @base.VersionId,
) -> Unit raise @base.CoreError {
  session.with_transaction(() => {
    let cur_head = session.require_head()
    if !session.lineage.is_verified_ancestor(keep_from, cur_head.version_id) {
      raise @base.CandidateConflict(
        reason="truncation boundary must be an ancestor of current head",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    session.lineage.truncate_below(keep_from)
    let mut next_edits : Hamt[FixedArray[EditStep]] = Hamt::empty()
    for pair in session.commit_edits.to_entries() {
      let vid = @base.VersionId::new(pair.0)
      if vid != keep_from && session.lineage.contains(vid) {
        next_edits = next_edits.set(pair.0, pair.1)
      }
    }
    session.commit_edits = next_edits
    let kept_undo : Array[Snapshot] = []
    for snap in session.undo_stack {
      if session.lineage.contains(snap.version_id) {
        kept_undo.push(snap)
      }
    }
    session.undo_stack = kept_undo
    let kept_redo : Array[Snapshot] = []
    for snap in session.redo_stack {
      if session.lineage.contains(snap.version_id) {
        kept_redo.push(snap)
      }
    }
    session.redo_stack = kept_redo
  })
}

///|
/// Close the session, drop the active head snapshot, clear lineage, edit
/// records, and undo/redo stacks. Previously returned `Snapshot` values stay
/// intact and immutable; subsequent `session.snapshot()` and mutating calls
/// raise `InvalidTarget`.
pub fn close(session : Session) -> Unit {
  if session.closed {
    return
  }
  session.closed = true
  session.head = None
  session.undo_stack = []
  session.redo_stack = []
  session.commit_edits = Hamt::empty()
  session.lineage.clear()
}

///|
/// Validate permission and export policy before exporting an active resource.
pub fn require_exportable_resource(
  snapshot : Snapshot,
  resource_id : @base.ResourceId,
  permissions~ : @base.PermissionSet,
) -> @base.LogicalResourceRef raise @base.CoreError {
  permissions.require(
    @base.Permission::ExportResources,
    detail="exporting resources requires ExportResources permission",
  )
  match snapshot.resources.get(resource_id) {
    None =>
      raise @base.ResourceViolation(
        reason="resource is not active in snapshot",
        resource=Some(resource_id),
      )
    Some(entry) => {
      if !entry.resource.can_export() {
        raise @base.ResourceViolation(
          reason="resource export is restricted by policy",
          resource=Some(resource_id),
        )
      }
      entry.resource
    }
  }
}
