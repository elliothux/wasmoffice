///|
/// Tamper-evident transaction log export, deterministic replay verification,
/// and same-branch disjoint candidate rebase for `DomainSession`.

///|
/// Tamper-evident committed transaction log entry anchored to chained `StateIdentity`.
#derive(Debug, Eq)
pub(all) struct DomainTxLogEntry[C] {
  seq : Int32
  op : C
  before_id : StateIdentity
  after_id : StateIdentity
  mutates_content : Bool
  content_revision_after : @base.ContentRevision
  semantic_delta_digest : String
  entry_digest : UInt64
}

///|
/// Immutable transaction log exported from a `DomainSession`'s active linear history.
#derive(Debug, Eq)
pub(all) struct DomainTxLog[C] {
  baseline_id : StateIdentity
  entries : ReadOnlyArray[DomainTxLogEntry[C]]
}

///|
fn compute_tx_entry_digest(
  seq : Int32,
  before_id : StateIdentity,
  after_id : StateIdentity,
  mutates_content : Bool,
  content_revision_after : @base.ContentRevision,
  semantic_delta_digest : String,
  op_hash : UInt64,
) -> UInt64 {
  let h = Hasher128::new()
  h.write_string("domain-tx-entry-v1")
  h.write_int(seq)
  h.write_u64(before_id.hi)
  h.write_u64(before_id.lo)
  h.write_u64(after_id.hi)
  h.write_u64(after_id.lo)
  h.write_bool(mutates_content)
  h.write_u64(content_revision_after.value())
  h.write_string(semantic_delta_digest)
  h.write_u64(op_hash)
  h.finish_pair().0
}

///|
/// Export the active linear history from `baseline_id` to current head with
/// deterministic per-entry tamper-evident digests.
pub fn[S, C] DomainSession::export_tx_log(
  self : DomainSession[S, C],
  op_digest~ : (C) -> UInt64,
) -> DomainTxLog[C] raise @base.CoreError {
  ignore(self.require_head())
  let out : Array[DomainTxLogEntry[C]] = Array(
    capacity=self.active_log.length(),
  )
  for rec in self.active_log {
    let entry_digest = compute_tx_entry_digest(
      rec.seq,
      rec.before_id,
      rec.after_id,
      rec.mutates_content,
      rec.content_revision_after,
      rec.semantic_delta_digest,
      op_digest(rec.op),
    )
    out.push({
      seq: rec.seq,
      op: rec.op,
      before_id: rec.before_id,
      after_id: rec.after_id,
      mutates_content: rec.mutates_content,
      content_revision_after: rec.content_revision_after,
      semantic_delta_digest: rec.semantic_delta_digest,
      entry_digest,
    })
  }
  { baseline_id: self.baseline_id, entries: ReadOnlyArray::from_array(out), }
}

///|
/// Deterministically replay `log` from `(baseline, baseline_id)` and verify:
/// 1. `log.baseline_id == baseline_id`,
/// 2. strictly contiguous 1-based sequence numbers and chained `before_id`,
/// 3. exact `entry_digest`, `mutates_content`, `semantic_delta_digest`,
///    strictly increasing `content_revision_after` when `mutates_content` is
///    `true` (allowing monotonic jumps after undo-fork), unchanged
///    `content_revision_after` when `mutates_content` is `false`, and
///    recomputed `after_id` on every entry,
/// 4. optional `expected_head_id` match against the final replayed identity.
pub fn[S, C] DomainSession::verify_and_replay(
  baseline : S,
  baseline_id : StateIdentity,
  log : DomainTxLog[C],
  apply_op : (S, C, @base.ContentRevision) -> (S, String, Bool) raise @base.CoreError,
  op_digest~ : (C) -> UInt64,
  baseline_content_revision~ : @base.ContentRevision = @base.ContentRevision::new(
    0UL,
  ),
  expected_head_id? : StateIdentity,
) -> (S, StateIdentity) raise @base.CoreError {
  if log.baseline_id != baseline_id {
    raise @base.ReplayMismatch(
      reason="baseline_id_mismatch: expected \{baseline_id.to_string()}, log has \{log.baseline_id.to_string()}",
    )
  }
  let mut cur_state = baseline
  let mut cur_id = baseline_id
  let mut cur_content_rev = baseline_content_revision
  for i in 0..<log.entries.length() {
    let entry = log.entries[i]
    let expected_seq = i + 1
    if entry.seq != expected_seq {
      raise @base.ReplayMismatch(
        reason="sequence_mismatch: expected seq \{expected_seq}, got \{entry.seq}",
      )
    }
    if entry.before_id != cur_id {
      raise @base.ReplayMismatch(
        reason="before_id_mismatch at seq \{entry.seq}: expected \{cur_id.to_string()}, got \{entry.before_id.to_string()}",
      )
    }
    let expected_digest = compute_tx_entry_digest(
      entry.seq,
      entry.before_id,
      entry.after_id,
      entry.mutates_content,
      entry.content_revision_after,
      entry.semantic_delta_digest,
      op_digest(entry.op),
    )
    if entry.entry_digest != expected_digest {
      raise @base.ReplayMismatch(
        reason="entry_digest_mismatch at seq \{entry.seq}",
      )
    }
    if entry.mutates_content {
      if entry.content_revision_after.value() <= cur_content_rev.value() {
        raise @base.ReplayMismatch(
          reason="content_revision_not_monotonic at seq \{entry.seq}: current \{cur_content_rev.value()}, got \{entry.content_revision_after.value()}",
        )
      }
    } else if entry.content_revision_after != cur_content_rev {
      raise @base.ReplayMismatch(
        reason="content_revision_mismatch at seq \{entry.seq}: current \{cur_content_rev.value()}, got \{entry.content_revision_after.value()}",
      )
    }
    let (next_state, delta_digest, mutates_content) = apply_op(
      cur_state,
      entry.op,
      entry.content_revision_after,
    )
    if mutates_content != entry.mutates_content {
      raise @base.ReplayMismatch(
        reason="mutates_content_mismatch at seq \{entry.seq}",
      )
    }
    if delta_digest != entry.semantic_delta_digest {
      raise @base.ReplayMismatch(
        reason="semantic_delta_digest_mismatch at seq \{entry.seq}",
      )
    }
    let computed_after_id = derive_domain_next_state_identity(
      cur_id,
      entry.content_revision_after,
      mutates_content,
      delta_digest,
    )
    if computed_after_id != entry.after_id {
      raise @base.ReplayMismatch(
        reason="after_id_mismatch at seq \{entry.seq}: expected \{entry.after_id.to_string()}, computed \{computed_after_id.to_string()}",
      )
    }
    cur_state = next_state
    cur_id = computed_after_id
    cur_content_rev = entry.content_revision_after
  }
  match expected_head_id {
    Some(expected) =>
      if cur_id != expected {
        raise @base.ReplayMismatch(
          reason="head_id_mismatch: expected \{expected.to_string()}, replayed \{cur_id.to_string()}",
        )
      }
    None => ()
  }
  (cur_state, cur_id)
}

///|
/// Return `Some((rebased, intervening_ops))` if `expected_base` lies on the
/// active linear undo history ending at `head`; raise `CandidateConflict`
/// for diverged, undone/forked, or unknown bases.
fn[S, C] DomainSession::resolve_active_base(
  self : DomainSession[S, C],
  head : DomainSnapshot[S],
  expected_base : StateIdentity,
  expected_base_version : @base.VersionId?,
) -> (Bool, ReadOnlyArray[C]) raise @base.CoreError {
  if head.state_identity == expected_base {
    match expected_base_version {
      Some(v) if head.version_id != v =>
        raise @base.CandidateConflict(
          reason="stale base version: expected \{v.to_string()}, head is \{head.version_id.to_string()}",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      _ => return (false, ReadOnlyArray::from_array([]))
    }
  }
  let undo_len = self.undo_stack.length()
  let mut match_idx = -1
  let mut i = undo_len - 1
  while i >= 0 {
    let snap = self.undo_stack[i]
    let id_ok = snap.state_identity == expected_base
    let ver_ok = match expected_base_version {
      Some(v) => snap.version_id == v
      None => true
    }
    if id_ok && ver_ok {
      match_idx = i
      break
    }
    i -= 1
  }
  if match_idx < 0 || self.active_log.length() != undo_len {
    raise @base.CandidateConflict(
      reason="diverged or unknown base state identity: \{expected_base.to_string()}",
      target=None,
      expected_rev=None,
      actual_rev=None,
    )
  }
  if self.active_log[match_idx].before_id != expected_base {
    raise @base.CandidateConflict(
      reason="active history chain mismatch at expected base \{expected_base.to_string()}",
      target=None,
      expected_rev=None,
      actual_rev=None,
    )
  }
  let ops : Array[C] = Array(capacity=undo_len - match_idx)
  for j in match_idx..<undo_len {
    ops.push(self.active_log[j].op)
  }
  (true, ReadOnlyArray::from_array(ops))
}

///|
/// Commit a candidate produced against `expected_base`.
///
/// - Exact head match commits directly and returns `(outcome, false)`.
/// - An ancestor on the active linear undo stack invokes `can_rebase` with the
///   exact intervening ops `[op_k, ..., op_head]`; commits against current head
///   and returns `(outcome, true)` when `can_rebase` returns `true`, or raises
///   `CandidateConflict` without mutation when `false`.
/// - Diverged, undone/forked, or unknown bases always raise `CandidateConflict`
///   without mutating state or history.
pub fn[S, C] DomainSession::commit_candidate(
  self : DomainSession[S, C],
  expected_base~ : StateIdentity,
  expected_base_version? : @base.VersionId,
  can_rebase~ : (ReadOnlyArray[C]) -> Bool,
  required_permission~ : @base.Permission = @base.Permission::EditContent,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  budget~ : @base.Budget,
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
  prepare : (
    S,
    @base.ContentRevision,
    @base.BudgetUsage,
    @base.CancellationToken,
  ) -> DomainDraft[S, C] raise @base.CoreError,
) -> (DomainCommitOutcome[S, C], Bool) raise @base.CoreError {
  self.with_write_lock(() => {
    cancel.check()
    let head = self.require_head()
    let (rebased, intervening) = self.resolve_active_base(
      head, expected_base, expected_base_version,
    )
    if rebased && !can_rebase(intervening) {
      raise @base.CandidateConflict(
        reason="candidate conflicts with intervening commits on active branch",
        target=None,
        expected_rev=None,
        actual_rev=None,
      )
    }
    let outcome = self.commit_locked(
      expected_doc_id=None,
      expected_origin_digest=None,
      expected_version=Some(head.version_id),
      expected_state_identity=Some(head.state_identity),
      required_permission~,
      permissions~,
      budget~,
      cancel~,
      prepare,
    )
    (outcome, rebased)
  })
}
