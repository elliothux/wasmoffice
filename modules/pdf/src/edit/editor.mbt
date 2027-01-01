///|
/// Atomic PDF page rotation editing session backed by
/// `wasmoffice/core/transaction.DomainSession[PdfState, PdfOp]`.

///|
fn default_budget() -> @base.Budget {
  try! @base.Budget::new(
    max_ops=1000000,
    max_nodes=1000000,
    max_bytes=268435456,
    max_resources=65536,
  )
}

///|
/// Immutable semantic change record for PDF editing transactions.
#derive(Eq, Debug)
pub(all) enum PdfOp {
  SetPageRotation(page_id~ : @base.NodeId, rotation~ : Int32)
  Batch(ops~ : ReadOnlyArray[PdfOp])
}

///|
priv struct DigestHasher {
  mut h : UInt64
}

///|
fn DigestHasher::new() -> DigestHasher {
  { h: 14695981039346656037UL, }
}

///|
fn DigestHasher::write_byte(self : DigestHasher, b : UInt64) -> Unit {
  self.h = (self.h ^ (b & 0xFFUL)) * 1099511628211UL
}

///|
fn DigestHasher::write_u64(self : DigestHasher, v : UInt64) -> Unit {
  for i in 0..<8 {
    self.write_byte(v >> (i * 8))
  }
}

///|
fn DigestHasher::write_int(self : DigestHasher, v : Int32) -> Unit {
  self.write_u64(v.to_uint64())
}

///|
fn DigestHasher::write_string(self : DigestHasher, s : String) -> Unit {
  self.write_int(s.length())
  for i in 0..<s.length() {
    let cu = s[i].to_uint64()
    self.write_byte(cu)
    self.write_byte(cu >> 8)
  }
}

///|
fn DigestHasher::finish_u64(self : DigestHasher) -> UInt64 {
  self.h
}

///|
fn hex_digit(v : UInt64) -> Char {
  match v & 0xFUL {
    0UL => '0'
    1UL => '1'
    2UL => '2'
    3UL => '3'
    4UL => '4'
    5UL => '5'
    6UL => '6'
    7UL => '7'
    8UL => '8'
    9UL => '9'
    10UL => 'a'
    11UL => 'b'
    12UL => 'c'
    13UL => 'd'
    14UL => 'e'
    _ => 'f'
  }
}

///|
fn DigestHasher::finish_hex(self : DigestHasher) -> String {
  let sb = StringBuilder()
  let v = self.h
  let mut shift = 60
  while shift >= 0 {
    sb.write_char(hex_digit(v >> shift))
    shift -= 4
  }
  sb.to_string()
}

///|
fn hash_op_into(h : DigestHasher, op : PdfOp) -> Unit {
  match op {
    SetPageRotation(page_id~, rotation~) => {
      h.write_string("pdf-set-page-rotation-v1")
      h.write_u64(page_id.value())
      h.write_int(rotation)
    }
    Batch(ops~) => {
      h.write_string("pdf-batch-v1")
      h.write_int(ops.length())
      for sub in ops {
        hash_op_into(h, sub)
      }
    }
  }
}

///|
/// Deterministic digest for a `PdfOp` transaction log entry.
pub fn pdf_op_digest(op : PdfOp) -> UInt64 {
  let h = DigestHasher::new()
  hash_op_into(h, op)
  h.finish_u64()
}

///|
fn compute_state_digest(state : @model.PdfState) -> String {
  let h = DigestHasher::new()
  h.write_string("pdf-state-v1")
  h.write_u64(state.doc_id())
  h.write_u64(state.source_version().value())
  h.write_int(state.page_count())
  let sec = state.security()
  h.write_byte(if sec.is_encrypted { 1UL } else { 0UL })
  h.write_byte(if sec.has_signatures { 1UL } else { 0UL })
  h.write_byte(if sec.can_modify_pages { 1UL } else { 0UL })
  let dirty = state.dirty_rotation_entries()
  h.write_int(dirty.length())
  for item in dirty {
    let (raw_id, rot) = item
    h.write_u64(raw_id)
    h.write_int(rot)
  }
  h.finish_hex()
}

///|
fn validate_edit_preconditions(
  state : @model.PdfState,
  permissions : @base.PermissionSet,
  expected_source_version : @base.VersionId?,
  expected_state_identity : @transaction.StateIdentity?,
  current_state_identity : @transaction.StateIdentity,
  cancel : @base.CancellationToken,
) -> Unit raise @model.PdfError {
  @model.check_pdf_cancel(cancel)
  if !permissions.allows(@base.Permission::EditStructure) {
    raise @model.PermissionDenied(
      detail="PDF page editing requires EditStructure permission",
    )
  }
  if expected_source_version is Some(exp) && exp != state.source_version() {
    raise @model.VersionMismatch(
      expected=exp.value(),
      actual=state.source_version().value(),
    )
  }
  if expected_state_identity is Some(exp_id) && exp_id != current_state_identity {
    raise @model.StaleSnapshot(
      reason="expected state identity \{exp_id.to_string()}, current is \{current_state_identity.to_string()}",
    )
  }
  let sec = state.security()
  if sec.is_encrypted {
    raise @model.UnsupportedConstruct(reason="encrypted PDF cannot be modified")
  }
  if sec.has_signatures {
    raise @model.PermissionDenied(detail="signed PDF forbids page modification")
  }
  if !sec.can_modify_pages {
    raise @model.PermissionDenied(
      detail="PDF security permissions forbid page modification",
    )
  }
}

///|
fn apply_op_to_state(
  state : @model.PdfState,
  op : PdfOp,
) -> (@model.PdfState, Bool, Int32) raise @model.PdfError {
  let sec = state.security()
  if sec.is_encrypted {
    raise @model.UnsupportedConstruct(reason="encrypted PDF cannot be modified")
  }
  if sec.has_signatures {
    raise @model.PermissionDenied(detail="signed PDF forbids page modification")
  }
  if !sec.can_modify_pages {
    raise @model.PermissionDenied(
      detail="PDF security permissions forbid page modification",
    )
  }
  match op {
    SetPageRotation(page_id~, rotation~) => {
      let norm = @model.normalize_rotation(rotation)
      guard state.page_by_id(page_id) is Some(before) else {
        raise @model.InvalidTarget(reason="page not found: \{page_id.value()}")
      }
      let next = state.with_page_rotation(page_id, norm)
      (next, before.effective_rotate != norm, 1)
    }
    Batch(ops~) => {
      let mut cur = state
      let mut changed = false
      let mut count = 0
      for sub in ops {
        let (next, sub_changed, sub_count) = apply_op_to_state(cur, sub)
        cur = next
        if sub_changed {
          changed = true
        }
        count += sub_count
      }
      (cur, changed, count)
    }
  }
}

///|
/// Stateful PDF editor wrapping a single `DomainSession[PdfState, PdfOp]`.
struct PdfEditor {
  tx : @transaction.DomainSession[@model.PdfState, PdfOp]
  baseline_state : @model.PdfState
  baseline_id : @transaction.StateIdentity
}

///|
/// Create a `PdfEditor` from an initial `PdfState`.
pub fn PdfEditor::new(
  initial_state : @model.PdfState,
  origin_digest~ : String = "pdf-memory",
) -> PdfEditor raise @model.PdfError {
  let initial_state_digest = compute_state_digest(initial_state)
  let tx : @transaction.DomainSession[@model.PdfState, PdfOp] = @transaction.DomainSession::new(
    doc_id=@base.DocumentId::new(initial_state.doc_id()),
    origin_digest~,
    initial_state~,
    initial_state_digest~,
  ) catch {
    err => raise @model.core_error_to_pdf(err)
  }
  let baseline_id = tx.snapshot().state_identity() catch {
      err => raise @model.core_error_to_pdf(err)
    }
  { tx, baseline_state: initial_state, baseline_id, }
}

///|
/// Return the baseline state suitable for `replay_and_verify`.
pub fn PdfEditor::baseline_state(self : PdfEditor) -> @model.PdfState {
  self.baseline_state
}

///|
/// Return the baseline state identity anchored to `baseline_state()`.
pub fn PdfEditor::baseline_identity(
  self : PdfEditor,
) -> @transaction.StateIdentity {
  self.baseline_id
}

///|
/// Return the current immutable `PdfState`.
pub fn PdfEditor::state(
  self : PdfEditor,
) -> @model.PdfState raise @model.PdfError {
  self.tx.state() catch {
    err => raise @model.core_error_to_pdf(err)
  }
}

///|
/// Return the current immutable `DomainSnapshot`.
pub fn PdfEditor::snapshot(
  self : PdfEditor,
) -> @transaction.DomainSnapshot[@model.PdfState] raise @model.PdfError {
  self.tx.snapshot() catch {
    err => raise @model.core_error_to_pdf(err)
  }
}

///|
/// Return whether this editor has been closed.
pub fn PdfEditor::is_closed(self : PdfEditor) -> Bool {
  self.tx.is_closed()
}

///|
/// Return whether an undo step is currently available.
pub fn PdfEditor::can_undo(self : PdfEditor) -> Bool {
  self.tx.can_undo()
}

///|
/// Return whether a redo step is currently available.
pub fn PdfEditor::can_redo(self : PdfEditor) -> Bool {
  self.tx.can_redo()
}

///|
fn PdfEditor::commit_op(
  self : PdfEditor,
  op : PdfOp,
  permissions : @base.PermissionSet,
  expected_source_version : @base.VersionId?,
  expected_state_identity : @transaction.StateIdentity?,
  budget : @base.Budget,
  cancel : @base.CancellationToken,
) -> @model.PdfState raise @model.PdfError {
  let snap = self.snapshot()
  let cur = snap.state()
  validate_edit_preconditions(
    cur,
    permissions,
    expected_source_version,
    expected_state_identity,
    snap.state_identity(),
    cancel,
  )
  let (next_state, changed, ops_used) = apply_op_to_state(cur, op)
  let h = DigestHasher::new()
  hash_op_into(h, op)
  let delta_digest = h.finish_hex()
  let outcome = self.tx.commit(
    required_permission=@base.Permission::EditStructure,
    permissions~,
    budget~,
    cancel~,
    (_state, _next_content_rev, _usage, inner_cancel) => {
      inner_cancel.check()
      @transaction.DomainDraft::new(
        next_state~,
        change=op,
        semantic_delta_digest=delta_digest,
        mutates_content=changed,
        ops_used~,
        nodes_delta=0,
        bytes_delta=0,
        resources_delta=0,
      )
    },
  ) catch {
    err => raise @model.core_error_to_pdf(err)
  }
  outcome.snapshot().state()
}

///|
/// Set `page_id` to an explicit rotation angle (`0, 90, 180, 270`, or any multiple of 90).
pub fn PdfEditor::rotate_page(
  self : PdfEditor,
  page_id : @base.NodeId,
  rotation : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PdfState raise @model.PdfError {
  let snap = self.snapshot()
  validate_edit_preconditions(
    snap.state(),
    permissions,
    expected_source_version,
    expected_state_identity,
    snap.state_identity(),
    cancel,
  )
  let norm = @model.normalize_rotation(rotation)
  self.commit_op(
    SetPageRotation(page_id~, rotation=norm),
    permissions,
    expected_source_version,
    expected_state_identity,
    budget,
    cancel,
  )
}

///|
/// Rotate `page_id` relative to its current effective rotation by `delta_degrees` (multiple of 90).
pub fn PdfEditor::rotate_page_by(
  self : PdfEditor,
  page_id : @base.NodeId,
  delta_degrees : Int32,
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PdfState raise @model.PdfError {
  let snap = self.snapshot()
  let cur = snap.state()
  validate_edit_preconditions(
    cur,
    permissions,
    expected_source_version,
    expected_state_identity,
    snap.state_identity(),
    cancel,
  )
  ignore(@model.normalize_rotation(delta_degrees))
  guard cur.page_by_id(page_id) is Some(meta) else {
    raise @model.InvalidTarget(reason="page not found: \{page_id.value()}")
  }
  let target = @model.normalize_rotation(meta.effective_rotate + delta_degrees)
  self.commit_op(
    SetPageRotation(page_id~, rotation=target),
    permissions,
    expected_source_version,
    expected_state_identity,
    budget,
    cancel,
  )
}

///|
/// Apply a batch of PDF ops atomically as one undo/redo step.
/// If any op fails or `cancel` fires, session state and history remain unchanged.
pub fn PdfEditor::apply_batch(
  self : PdfEditor,
  ops : ReadOnlyArray[PdfOp],
  permissions~ : @base.PermissionSet = @base.PermissionSet::all(),
  expected_source_version? : @base.VersionId,
  expected_state_identity? : @transaction.StateIdentity,
  budget~ : @base.Budget = default_budget(),
  cancel~ : @base.CancellationToken = @base.CancellationToken::new(),
) -> @model.PdfState raise @model.PdfError {
  let snap = self.snapshot()
  validate_edit_preconditions(
    snap.state(),
    permissions,
    expected_source_version,
    expected_state_identity,
    snap.state_identity(),
    cancel,
  )
  self.commit_op(
    Batch(ops~),
    permissions,
    expected_source_version,
    expected_state_identity,
    budget,
    cancel,
  )
}

///|
/// Undo the most recent atomic commit.
pub fn PdfEditor::undo(
  self : PdfEditor,
) -> @model.PdfState? raise @model.PdfError {
  let res = self.tx.undo() catch { err => raise @model.core_error_to_pdf(err) }
  match res {
    Some(snap) => Some(snap.state())
    None => None
  }
}

///|
/// Redo the most recently undone atomic commit.
pub fn PdfEditor::redo(
  self : PdfEditor,
) -> @model.PdfState? raise @model.PdfError {
  let res = self.tx.redo() catch { err => raise @model.core_error_to_pdf(err) }
  match res {
    Some(snap) => Some(snap.state())
    None => None
  }
}

///|
/// Export the active linear transaction log from baseline to head.
pub fn PdfEditor::export_tx_log(
  self : PdfEditor,
) -> @transaction.DomainTxLog[PdfOp] raise @model.PdfError {
  self.tx.export_tx_log(op_digest=pdf_op_digest) catch {
    err => raise @model.core_error_to_pdf(err)
  }
}

///|
/// Replay and verify a `DomainTxLog[PdfOp]` deterministically against `baseline_state`.
pub fn PdfEditor::replay_and_verify(
  baseline_state : @model.PdfState,
  baseline_id : @transaction.StateIdentity,
  log : @transaction.DomainTxLog[PdfOp],
  expected_head_id? : @transaction.StateIdentity,
) -> (@model.PdfState, @transaction.StateIdentity) raise @model.PdfError {
  @transaction.DomainSession::verify_and_replay(
    baseline_state,
    baseline_id,
    log,
    (state, op, _next_content_rev) => {
      let (next, changed, _) = apply_op_to_state(state, op) catch {
        err => raise @model.pdf_error_to_core(err)
      }
      let h = DigestHasher::new()
      hash_op_into(h, op)
      (next, h.finish_hex(), changed)
    },
    op_digest=pdf_op_digest,
    expected_head_id?,
  ) catch {
    err => raise @model.core_error_to_pdf(err)
  }
}

///|
/// Close the editor and release history snapshots. Idempotent.
pub fn PdfEditor::close(self : PdfEditor) -> Unit {
  self.tx.close()
}
