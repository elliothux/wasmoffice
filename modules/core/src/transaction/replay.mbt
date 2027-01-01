///|
/// Pure caller-owned deterministic replay and canonical 128-bit snapshotting
/// for cross-backend Native vs WasmGC parity verification.

///|
fn core_error_summary(err : @base.CoreError) -> String {
  match err {
    CandidateConflict(reason~, ..) => "CandidateConflict: \{reason}"
    InvalidAnchor(reason~, ..) => "InvalidAnchor: \{reason}"
    InvalidTarget(reason~) => "InvalidTarget: \{reason}"
    PermissionDenied(detail~, ..) => "PermissionDenied: \{detail}"
    BudgetExceeded(kind~, actual~, limit~) =>
      "BudgetExceeded(\{kind}): \{actual} > \{limit}"
    Cancelled(reason~) => "Cancelled: \{reason}"
    ReplayMismatch(reason~) => "ReplayMismatch: \{reason}"
    ResourceViolation(reason~, ..) => "ResourceViolation: \{reason}"
    OutOfBounds(index~, len~) => "OutOfBounds: \{index} / \{len}"
  }
}

///|
/// Deterministically replay caller-retained `change_sets` on top of `initial_snapshot`.
///
/// Pure function with zero storage or host dependencies. Validates origin digest,
/// document ID, unbroken version chain, strictly increasing `commit_seq`,
/// content revision discipline, attached resources, selection outcome, and
/// optional `expected_final_version`. Raises `ReplayMismatch` on any discrepancy.
pub fn replay_from_snapshot(
  initial_snapshot : Snapshot,
  expected_origin_digest~ : String,
  change_sets~ : Array[ChangeSet],
  expected_final_version? : @base.VersionId,
) -> Snapshot raise @base.CoreError {
  if expected_origin_digest == "" {
    raise @base.ReplayMismatch(reason="expected origin digest must not be empty")
  }
  if initial_snapshot.origin_digest != expected_origin_digest {
    raise @base.ReplayMismatch(
      reason="initial snapshot origin digest mismatch",
    )
  }
  verify_snapshot_integrity(initial_snapshot)
  let mut current = initial_snapshot
  for i in 0..<change_sets.length() {
    let cs = change_sets[i]
    if cs.doc_id != current.doc_id {
      raise @base.ReplayMismatch(
        reason="change set \{i} document id mismatch",
      )
    }
    if cs.origin_digest != expected_origin_digest {
      raise @base.ReplayMismatch(
        reason="change set \{i} origin digest mismatch",
      )
    }
    if cs.base_version != current.version_id {
      raise @base.ReplayMismatch(
        reason="change set \{i} base version mismatch: expected \{current.version_id.to_string()}, got \{cs.base_version.to_string()}",
      )
    }
    if cs.base_state_identity != current.state_identity {
      raise @base.ReplayMismatch(
        reason="change set \{i} base state identity mismatch",
      )
    }
    if cs.target_version == cs.base_version {
      raise @base.ReplayMismatch(
        reason="change set \{i} target version must differ from base version",
      )
    }
    if cs.commit_seq <= current.revision {
      raise @base.ReplayMismatch(
        reason="change set \{i} commit sequence did not strictly advance",
      )
    }
    if cs.content_changed {
      if cs.content_revision_after <= current.content_revision {
        raise @base.ReplayMismatch(
          reason="change set \{i} content change did not advance ContentRevision",
        )
      }
    } else if cs.content_revision_after != current.content_revision {
      raise @base.ReplayMismatch(
        reason="change set \{i} non-content batch altered ContentRevision",
      )
    }
    let staged = StagedState::from_snapshot(current)
    for op in cs.resolved_ops {
      try apply_resolved_op(staged, op, None) catch {
        err =>
          raise @base.ReplayMismatch(
            reason="change set \{i} op failed during replay: \{core_error_summary(err)}",
          )
      }
    }
    if staged.content_changed != cs.content_changed {
      raise @base.ReplayMismatch(
        reason="change set \{i} content_changed flag mismatch",
      )
    }
    let mut resources_match = staged.attached_resources.length() ==
      cs.attached_resources.length()
    if resources_match {
      for j in 0..<staged.attached_resources.length() {
        if staged.attached_resources[j] != cs.attached_resources[j] {
          resources_match = false
          break
        }
      }
    }
    if !resources_match {
      raise @base.ReplayMismatch(
        reason="change set \{i} attached resources mismatch",
      )
    }
    if staged.selection != cs.selection_after {
      raise @base.ReplayMismatch(
        reason="change set \{i} selection mismatch",
      )
    }
    try validate_selection_rev_in_seq(staged.blocks, staged.selection) catch {
      err =>
        raise @base.ReplayMismatch(
          reason="change set \{i} selection invalid after replay: \{core_error_summary(err)}",
        )
    }
    let derived_target_state = derive_next_state_identity(
      current.state_identity,
      current.doc_id,
      current.origin_digest,
      cs.base_version,
      cs.target_version,
      cs.commit_seq,
      cs.content_revision_after,
      cs.content_changed,
      cs.resolved_ops,
      cs.attached_resources,
      cs.selection_after,
    )
    if derived_target_state != cs.target_state_identity {
      raise @base.ReplayMismatch(
        reason="change set \{i} target state identity mismatch",
      )
    }
    current = {
      doc_id: current.doc_id,
      origin_digest: current.origin_digest,
      version_id: cs.target_version,
      revision: cs.commit_seq,
      content_revision: cs.content_revision_after,
      state_identity: derived_target_state,
      max_node_id: staged.max_node_id,
      max_node_rev: staged.max_node_rev,
      max_resource_id: staged.max_resource_id,
      total_block_resource_refs: staged.total_block_resource_refs,
      blocks: staged.blocks,
      selection: staged.selection,
      resources: staged.resources,
    }
  }
  match expected_final_version {
    Some(expected) =>
      if current.version_id != expected {
        raise @base.ReplayMismatch(
          reason="final version mismatch: expected \{expected.to_string()}, got \{current.version_id.to_string()}",
        )
      }
    None => ()
  }
  current
}

///|
priv struct Hasher128 {
  mut h0 : UInt64
  mut h1 : UInt64
}

///|
fn Hasher128::new() -> Hasher128 {
  { h0: 0xCBF2_9CE4_8422_2325UL, h1: 0x8422_2325_CBF2_9CE4UL }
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
fn Hasher128::write_int(self : Hasher128, v : Int) -> Unit {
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
fn Hasher128::write_anchor(self : Hasher128, anchor : TextAnchor?) -> Unit {
  match anchor {
    None => self.write_byte(0UL)
    Some(a) => {
      self.write_byte(1UL)
      self.write_u64(a.node_id.value())
      self.write_int(a.offset)
      let aff = match a.affinity {
        Before => 0UL
        After => 1UL
      }
      self.write_byte(aff)
      self.write_u64(a.captured_rev.value())
    }
  }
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
fn Hasher128::write_resource_ref(
  self : Hasher128,
  r : @base.LogicalResourceRef,
) -> Unit {
  self.write_u64(r.id().value())
  self.write_string(r.content_digest())
  self.write_int(r.byte_length())
  match r.origin() {
    @base.EmbeddedOriginal(s) => {
      self.write_byte(1UL)
      self.write_string(s)
    }
    @base.UserUpload(s) => {
      self.write_byte(2UL)
      self.write_string(s)
    }
    @base.DerivedCache(s) => {
      self.write_byte(3UL)
      self.write_string(s)
    }
  }
  match r.export_policy() {
    @base.Allowed => self.write_byte(0UL)
    @base.Restricted(reason~) => {
      self.write_byte(1UL)
      self.write_string(reason)
    }
  }
  self.write_bool(r.reconstructible())
}

///|
fn Hasher128::write_boundary_anchor(
  self : Hasher128,
  anchor : BoundaryAnchor,
) -> Unit {
  match anchor {
    DocStart => self.write_byte(0UL)
    BeforeNode(id) => {
      self.write_byte(1UL)
      self.write_u64(id.value())
    }
    AfterNode(id) => {
      self.write_byte(2UL)
      self.write_u64(id.value())
    }
    DocEnd => self.write_byte(3UL)
  }
}

///|
fn Hasher128::write_node_expect_list(
  self : Hasher128,
  targets : NodeExpectList,
) -> Unit {
  self.write_int(targets.items.length())
  for t in targets.items {
    self.write_u64(t.node_id.value())
    self.write_u64(t.rev.value())
  }
}

///|
fn Hasher128::write_resolved_op(
  self : Hasher128,
  op : ResolvedIdentityOp,
) -> Unit {
  match op {
    RInsertText(node_id~, offset~, text~, expected_rev~, new_rev~) => {
      self.write_byte(1UL)
      self.write_u64(node_id.value())
      self.write_int(offset)
      self.write_string(text)
      self.write_u64(expected_rev.value())
      self.write_u64(new_rev.value())
    }
    RDeleteText(node_id~, offset~, length~, expected_rev~, new_rev~) => {
      self.write_byte(2UL)
      self.write_u64(node_id.value())
      self.write_int(offset)
      self.write_int(length)
      self.write_u64(expected_rev.value())
      self.write_u64(new_rev.value())
    }
    RReplaceText(node_id~, offset~, length~, text~, expected_rev~, new_rev~) => {
      self.write_byte(3UL)
      self.write_u64(node_id.value())
      self.write_int(offset)
      self.write_int(length)
      self.write_string(text)
      self.write_u64(expected_rev.value())
      self.write_u64(new_rev.value())
    }
    RInsertBlock(anchor~, new_node_id~, new_node_rev~, text~) => {
      self.write_byte(4UL)
      self.write_boundary_anchor(anchor)
      self.write_u64(new_node_id.value())
      self.write_u64(new_node_rev.value())
      self.write_string(text)
    }
    RDeleteNodes(targets~) => {
      self.write_byte(5UL)
      self.write_node_expect_list(targets)
    }
    RMoveNodes(targets~, dest~) => {
      self.write_byte(6UL)
      self.write_node_expect_list(targets)
      self.write_boundary_anchor(dest)
    }
    RSplitBlock(
      node_id~,
      offset~,
      expected_rev~,
      left_new_rev~,
      new_node_id~,
      new_node_rev~
    ) => {
      self.write_byte(7UL)
      self.write_u64(node_id.value())
      self.write_int(offset)
      self.write_u64(expected_rev.value())
      self.write_u64(left_new_rev.value())
      self.write_u64(new_node_id.value())
      self.write_u64(new_node_rev.value())
    }
    RMergePair(keep_id~, drop_id~, keep_rev~, drop_rev~, merged_rev~) => {
      self.write_byte(8UL)
      self.write_u64(keep_id.value())
      self.write_u64(drop_id.value())
      self.write_u64(keep_rev.value())
      self.write_u64(drop_rev.value())
      self.write_u64(merged_rev.value())
    }
    RCopyBlock(src_id~, src_rev~, anchor~, new_node_id~, new_node_rev~) => {
      self.write_byte(9UL)
      self.write_u64(src_id.value())
      self.write_u64(src_rev.value())
      self.write_boundary_anchor(anchor)
      self.write_u64(new_node_id.value())
      self.write_u64(new_node_rev.value())
    }
    RAttachResource(node_id~, expected_rev~, new_rev~, resource~) => {
      self.write_byte(10UL)
      self.write_u64(node_id.value())
      self.write_u64(expected_rev.value())
      self.write_u64(new_rev.value())
      self.write_resource_ref(resource)
    }
    RDetachResource(node_id~, expected_rev~, new_rev~, resource_id~) => {
      self.write_byte(11UL)
      self.write_u64(node_id.value())
      self.write_u64(expected_rev.value())
      self.write_u64(new_rev.value())
      self.write_u64(resource_id.value())
    }
    RSetSelection(selection~) => {
      self.write_byte(12UL)
      self.write_anchor(selection.anchor())
      self.write_anchor(selection.focus())
    }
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
  { hi, lo }
}

///|
fn Hasher128::finish(self : Hasher128) -> String {
  let (a, b) = self.finish_pair()
  "fnv128:\{hex16(a)}\{hex16(b)}"
}

///|
/// Compute the initial `StateIdentity` once at `Session::new`.
fn compute_initial_state_identity(
  doc_id : @base.DocumentId,
  origin_digest : String,
  version_id : @base.VersionId,
  revision : @base.Revision,
  content_revision : @base.ContentRevision,
  entries : Array[@sequence.SeqEntry[TextBlock]],
) -> StateIdentity {
  let h = Hasher128::new()
  h.write_string("wasmoffice.tx.state.init.v1")
  h.write_u64(doc_id.value())
  h.write_string(origin_digest)
  h.write_u64(version_id.value())
  h.write_u64(revision.value())
  h.write_u64(content_revision.value())
  h.write_int(entries.length())
  for entry in entries {
    h.write_u64(entry.id.value())
    h.write_u64(entry.rev.value())
    h.write_int(entry.weight)
    h.write_string(entry.payload.text)
    h.write_int(entry.payload.resources.length())
    for rid in entry.payload.resources {
      h.write_u64(rid.value())
    }
  }
  h.finish_state_identity()
}

///|
/// Derive the next history-chained `StateIdentity` strictly in `O(delta)`.
fn derive_next_state_identity(
  prev_state_identity : StateIdentity,
  doc_id : @base.DocumentId,
  origin_digest : String,
  base_version : @base.VersionId,
  target_version : @base.VersionId,
  commit_seq : @base.Revision,
  content_revision_after : @base.ContentRevision,
  content_changed : Bool,
  resolved_ops : FixedArray[ResolvedIdentityOp],
  attached_resources : FixedArray[@base.LogicalResourceRef],
  selection_after : Selection,
) -> StateIdentity {
  let h = Hasher128::new()
  h.write_string("wasmoffice.tx.state.step.v1")
  h.write_u64(prev_state_identity.hi)
  h.write_u64(prev_state_identity.lo)
  h.write_u64(doc_id.value())
  h.write_string(origin_digest)
  h.write_u64(base_version.value())
  h.write_u64(target_version.value())
  h.write_u64(commit_seq.value())
  h.write_u64(content_revision_after.value())
  h.write_bool(content_changed)
  h.write_int(resolved_ops.length())
  for op in resolved_ops {
    h.write_resolved_op(op)
  }
  h.write_int(attached_resources.length())
  for r in attached_resources {
    h.write_resource_ref(r)
  }
  h.write_anchor(selection_after.anchor())
  h.write_anchor(selection_after.focus())
  h.finish_state_identity()
}

///|
fn hash_snapshot_fields(
  snapshot : Snapshot,
  include_version_and_revision~ : Bool,
) -> String {
  let h = Hasher128::new()
  h.write_string("wasmoffice.tx.snap.v2")
  h.write_bool(include_version_and_revision)
  h.write_u64(snapshot.doc_id.value())
  h.write_string(snapshot.origin_digest)
  if include_version_and_revision {
    h.write_u64(snapshot.version_id.value())
    h.write_u64(snapshot.revision.value())
    h.write_u64(snapshot.state_identity.hi)
    h.write_u64(snapshot.state_identity.lo)
    h.write_u64(snapshot.max_node_id.value())
    h.write_u64(snapshot.max_node_rev.value())
    h.write_u64(snapshot.max_resource_id.value())
    h.write_int(snapshot.total_block_resource_refs)
  }
  h.write_u64(snapshot.content_revision.value())
  let entries = snapshot.blocks.to_array()
  h.write_int(entries.length())
  for entry in entries {
    h.write_u64(entry.id.value())
    h.write_u64(entry.rev.value())
    h.write_int(entry.weight)
    h.write_string(entry.payload.text)
    h.write_int(entry.payload.resources.length())
    for rid in entry.payload.resources {
      h.write_u64(rid.value())
    }
  }
  h.write_anchor(snapshot.selection.anchor())
  h.write_anchor(snapshot.selection.focus())
  let res_entries = snapshot.resources.to_sorted_entries()
  h.write_int(res_entries.length())
  h.write_int(snapshot.resources.total_bytes())
  for entry in res_entries {
    h.write_int(entry.ref_count)
    h.write_resource_ref(entry.resource)
  }
  h.finish()
}

///|
/// Return a deterministic 128-bit canonical digest over every snapshot field,
/// including `version_id`, `revision`, `content_revision`, blocks, selection, and resources.
pub fn snapshot_fingerprint(snapshot : Snapshot) -> String {
  hash_snapshot_fields(snapshot, include_version_and_revision=true)
}

///|
/// Return a deterministic 128-bit canonical digest over semantic snapshot state,
/// omitting `version_id` and monotonic commit `revision` (useful for full-undo checks).
pub fn semantic_fingerprint(snapshot : Snapshot) -> String {
  hash_snapshot_fields(snapshot, include_version_and_revision=false)
}
