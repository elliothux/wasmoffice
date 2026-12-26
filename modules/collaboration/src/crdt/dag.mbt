///|
/// Causal DAG topological sorter, bounded missing-dependency quarantine, and
/// idempotent transaction deduplication log for P46 structural operations.

///|
/// Globally unique immutable operation identifier.
#derive(Eq, Debug)
pub(all) struct OpId {
  replica_id : String
  counter : UInt64
  step : UInt32
}

///|
pub fn OpId::key(self : OpId) -> String {
  "\{self.replica_id}:\{self.counter}:\{self.step}"
}

///|
fn compare_bytes_lex(a : Bytes, b : Bytes) -> Int32 {
  let la = a.length()
  let lb = b.length()
  let n = if la < lb { la } else { lb }
  for i in 0..<n {
    let ba = a[i].to_int()
    let bb = b[i].to_int()
    if ba < bb {
      return -1
    }
    if ba > bb {
      return 1
    }
  }
  if la < lb {
    -1
  } else if la > lb {
    1
  } else {
    0
  }
}

///|
/// Total deterministic order over operations:
/// `(lamport, replica_id_utf8_bytes, counter, step)` using lossless integers.
pub fn compare_causal_key(
  lamport_a : UInt64,
  id_a : OpId,
  lamport_b : UInt64,
  id_b : OpId,
) -> Int32 {
  if lamport_a < lamport_b {
    return -1
  }
  if lamport_a > lamport_b {
    return 1
  }
  let rcmp = compare_bytes_lex(
    @utf8.encode(id_a.replica_id),
    @utf8.encode(id_b.replica_id),
  )
  if rcmp != 0 {
    return rcmp
  }
  if id_a.counter < id_b.counter {
    return -1
  }
  if id_a.counter > id_b.counter {
    return 1
  }
  if id_a.step < id_b.step {
    -1
  } else if id_a.step > id_b.step {
    1
  } else {
    0
  }
}

///|
/// Single immutable operation participating in the causal DAG.
#derive(Eq, Debug)
pub(all) struct CausalOp {
  id : OpId
  lamport : UInt64
  preds : Array[OpId]
  payload : Bytes
  batch_id : String
  received_at_ms : Int64
}

///|
/// Result of submitting one operation into `CausalDag`.
#derive(Eq, Debug)
pub(all) enum DagSubmitResult {
  Integrated(
    earliest_change_index~ : Int32?,
    unblocked~ : Array[String],
    order~ : Array[String],
  )
  Duplicate(key~ : String)
  Quarantined(key~ : String, missing_preds~ : Array[String])
  RejectedDependency(key~ : String, rejected_pred~ : String)
}

///|
/// Causal DAG state with bounded missing-dep quarantine and late-arrival replay info.
pub struct CausalDag {
  budget : @protocol.BudgetConfig
  replica_id_byte_len : Int32?
  accepted : Map[String, CausalOp]
  rejected : Map[String, String]
  quarantine : Map[String, CausalOp]
  quarantine_batch_counts : Map[String, Int32]
  mut quarantine_bytes : Int64
  mut current_order : Array[String]
}

///|
pub fn CausalDag::new(
  budget~ : @protocol.BudgetConfig = @protocol.BudgetConfig::default(),
  replica_id_byte_len? : Int32,
) -> CausalDag {
  {
    budget,
    replica_id_byte_len,
    accepted: Map([]),
    rejected: Map([]),
    quarantine: Map([]),
    quarantine_batch_counts: Map([]),
    quarantine_bytes: 0L,
    current_order: [],
  }
}

///|
pub fn CausalDag::order(self : CausalDag) -> Array[String] {
  self.current_order.copy()
}

///|
pub fn CausalDag::accepted_count(self : CausalDag) -> Int32 {
  self.accepted.length()
}

///|
pub fn CausalDag::quarantined_count(self : CausalDag) -> Int32 {
  self.quarantine.length()
}

///|
pub fn CausalDag::quarantined_batch_count(self : CausalDag) -> Int32 {
  self.quarantine_batch_counts.length()
}

///|
pub fn CausalDag::quarantined_bytes(self : CausalDag) -> Int64 {
  self.quarantine_bytes
}

///|
pub fn CausalDag::is_rejected(self : CausalDag, key : String) -> Bool {
  self.rejected.contains(key)
}

///|
fn CausalDag::validate_replica_id(
  self : CausalDag,
  replica_id : String,
) -> Unit raise CrdtError {
  let bytes = @utf8.encode(replica_id)
  guard !bytes.is_empty() else {
    raise CrdtError(
      code=Unsupported,
      message="Operation replica_id must not be empty",
    )
  }
  match self.replica_id_byte_len {
    Some(expected) =>
      if bytes.length() != expected {
        raise CrdtError(
          code=Unsupported,
          message="Operation replica_id byte length must equal \{expected}",
        )
      }
    None => ()
  }
}

///|
fn CausalDag::validate_lamport(
  self : CausalDag,
  op : CausalOp,
) -> Result[Unit, String] {
  let mut max_pred : UInt64 = 0UL
  for pred in op.preds {
    match self.accepted.get(pred.key()) {
      Some(p) => if p.lamport > max_pred { max_pred = p.lamport }
      None => return Err("Missing direct predecessor \{pred.key()}")
    }
  }
  let expected = max_pred + 1UL
  if op.lamport != expected {
    Err(
      "Invalid lamport clock \{op.lamport} for \{op.id.key()}; expected \{expected}",
    )
  } else {
    Ok(())
  }
}

///|
fn CausalDag::add_to_quarantine(
  self : CausalDag,
  op : CausalOp,
) -> Unit raise CrdtError {
  let key = op.id.key()
  if self.quarantine.contains(key) {
    match self.quarantine.get(key) {
      Some(existing) =>
        if existing.payload != op.payload || existing.lamport != op.lamport {
          raise CrdtError(
            code=Conflict,
            message="Conflicting duplicate quarantined op \{key}",
          )
        }
      None => ()
    }
    return
  }
  let op_bytes = op.payload.length().to_int64()
  let next_bytes = self.quarantine_bytes + op_bytes
  guard next_bytes <= self.budget.max_pending_bytes.to_int64() else {
    raise CrdtError(
      code=LimitExceeded,
      message="Quarantine pending bytes exceed max_pending_bytes",
    )
  }
  let is_new_batch = !self.quarantine_batch_counts.contains(op.batch_id)
  if is_new_batch &&
    self.quarantine_batch_counts.length() >= self.budget.max_pending_batches {
    raise CrdtError(
      code=LimitExceeded,
      message="Quarantine pending batch count exceeds max_pending_batches",
    )
  }
  self.quarantine[key] = op
  self.quarantine_bytes = next_bytes
  let cur_count = match self.quarantine_batch_counts.get(op.batch_id) {
    Some(c) => c
    None => 0
  }
  self.quarantine_batch_counts[op.batch_id] = cur_count + 1
}

///|
fn CausalDag::remove_from_quarantine(self : CausalDag, key : String) -> Unit {
  match self.quarantine.get(key) {
    Some(op) => {
      self.quarantine.remove(key)
      self.quarantine_bytes = self.quarantine_bytes -
        op.payload.length().to_int64()
      match self.quarantine_batch_counts.get(op.batch_id) {
        Some(c) =>
          if c <= 1 {
            self.quarantine_batch_counts.remove(op.batch_id)
          } else {
            self.quarantine_batch_counts[op.batch_id] = c - 1
          }
        None => ()
      }
    }
    None => ()
  }
}

///|
fn CausalDag::compute_topo_order(self : CausalDag) -> Array[String] {
  let indegree : Map[String, Int32] = Map([])
  let children : Map[String, Array[String]] = Map([])
  for key, op in self.accepted {
    let mut deg = 0
    for pred in op.preds {
      let pk = pred.key()
      if self.accepted.contains(pk) {
        deg = deg + 1
        match children.get(pk) {
          Some(list) => list.push(key)
          None => children[pk] = [key]
        }
      }
    }
    indegree[key] = deg
  }
  let ready : Array[String] = []
  for key, deg in indegree {
    if deg == 0 {
      ready.push(key)
    }
  }
  let result : Array[String] = []
  while !ready.is_empty() {
    // Select minimum ready op by (lamport, replica_id, counter, step).
    let mut best_idx = 0
    for i in 1..<ready.length() {
      let a = self.accepted.get(ready[i]).unwrap()
      let b = self.accepted.get(ready[best_idx]).unwrap()
      if compare_causal_key(a.lamport, a.id, b.lamport, b.id) < 0 {
        best_idx = i
      }
    }
    let chosen = ready.remove(best_idx)
    result.push(chosen)
    match children.get(chosen) {
      Some(kids) =>
        for kid in kids {
          let next_deg = indegree.get(kid).unwrap() - 1
          indegree[kid] = next_deg
          if next_deg == 0 {
            ready.push(kid)
          }
        }
      None => ()
    }
  }
  result
}

///|
fn earliest_diff_index(prev : Array[String], next : Array[String]) -> Int32? {
  let n = if prev.length() < next.length() {
    prev.length()
  } else {
    next.length()
  }
  for i in 0..<n {
    if prev[i] != next[i] {
      return Some(i)
    }
  }
  if next.length() > prev.length() {
    Some(prev.length())
  } else {
    None
  }
}

///|
/// Explicitly marks an operation rejected and isolates any quarantined dependents.
pub fn CausalDag::reject_op(
  self : CausalDag,
  key : String,
  reason : String,
) -> Array[String] {
  self.rejected[key] = reason
  self.remove_from_quarantine(key)
  let cascaded : Array[String] = []
  let mut progress = true
  while progress {
    progress = false
    let to_reject : Array[(String, String)] = []
    for qk, qop in self.quarantine {
      for pred in qop.preds {
        let pk = pred.key()
        if self.rejected.contains(pk) {
          to_reject.push((qk, "Depends on rejected op \{pk}"))
          break
        }
      }
    }
    for pair in to_reject {
      self.rejected[pair.0] = pair.1
      self.remove_from_quarantine(pair.0)
      cascaded.push(pair.0)
      progress = true
    }
  }
  cascaded
}

///|
/// Submits an operation to the causal DAG, returning whether it was integrated,
/// duplicated, quarantined for missing dependencies, or rejected.
pub fn CausalDag::submit_op(
  self : CausalDag,
  op : CausalOp,
) -> DagSubmitResult raise CrdtError {
  self.validate_replica_id(op.id.replica_id)
  let key = op.id.key()
  if op.payload.length() > self.budget.max_frame_bytes {
    raise CrdtError(
      code=LimitExceeded,
      message="Operation payload exceeds max_frame_bytes",
    )
  }
  if self.accepted.get(key) is Some(existing) {
    if existing.payload == op.payload && existing.lamport == op.lamport {
      return Duplicate(key~)
    }
    raise CrdtError(
      code=Conflict,
      message="Duplicate opId \{key} with conflicting payload or clock",
    )
  }
  if self.rejected.contains(key) {
    raise CrdtError(
      code=Conflict,
      message="Operation \{key} was previously rejected",
    )
  }
  for pred in op.preds {
    let pk = pred.key()
    if self.rejected.contains(pk) {
      let _ = self.reject_op(key, "Depends on rejected op \{pk}")
      return RejectedDependency(key~, rejected_pred=pk)
    }
  }
  let missing : Array[String] = []
  for pred in op.preds {
    let pk = pred.key()
    if !self.accepted.contains(pk) {
      missing.push(pk)
    }
  }
  if !missing.is_empty() {
    self.add_to_quarantine(op)
    return Quarantined(key~, missing_preds=missing)
  }
  match self.validate_lamport(op) {
    Err(msg) => {
      let _ = self.reject_op(key, msg)
      raise CrdtError(code=Conflict, message=msg)
    }
    Ok(_) => ()
  }
  self.accepted[key] = op
  self.remove_from_quarantine(key)
  let unblocked : Array[String] = []
  let mut progress = true
  while progress {
    progress = false
    let ready_keys : Array[String] = []
    for qk, qop in self.quarantine {
      let mut all_present = true
      for pred in qop.preds {
        if !self.accepted.contains(pred.key()) {
          all_present = false
          break
        }
      }
      if all_present {
        ready_keys.push(qk)
      }
    }
    for qk in ready_keys {
      let qop = self.quarantine.get(qk).unwrap()
      match self.validate_lamport(qop) {
        Ok(_) => {
          self.remove_from_quarantine(qk)
          self.accepted[qk] = qop
          unblocked.push(qk)
          progress = true
        }
        Err(msg) => {
          let _ = self.reject_op(qk, msg)
          progress = true
        }
      }
    }
  }
  let prev_order = self.current_order
  let next_order = self.compute_topo_order()
  let changed = earliest_diff_index(prev_order, next_order)
  self.current_order = next_order
  Integrated(earliest_change_index=changed, unblocked~, order=self.order())
}

///|
/// Expires quarantined operations waiting strictly longer than `gap_wait_ms`.
pub fn CausalDag::expire_quarantine(
  self : CausalDag,
  now_ms : Int64,
) -> Array[String] {
  let limit = self.budget.gap_wait_ms.to_int64()
  let expired : Array[String] = []
  for key, op in self.quarantine {
    if now_ms - op.received_at_ms > limit {
      expired.push(key)
    }
  }
  for key in expired {
    self.remove_from_quarantine(key)
  }
  expired
}

///|
/// Durable receipt recorded by idempotent transaction deduplication.
#derive(Eq, Debug)
pub(all) struct TxReceipt {
  tx_id : String
  digest : String
  server_seq : UInt64
  accepted_at_ms : Int64
}

///|
/// Idempotent transaction deduplication log:
///   - same `(tx_id, digest)` => returns original receipt
///   - same `tx_id`, different `digest` => rejects with `Conflict`
pub struct TxDedupLog {
  receipts : Map[String, TxReceipt]
}

///|
pub fn TxDedupLog::new() -> TxDedupLog {
  { receipts: Map([]), }
}

///|
pub fn TxDedupLog::lookup(self : TxDedupLog, tx_id : String) -> TxReceipt? {
  self.receipts.get(tx_id)
}

///|
pub fn TxDedupLog::record(
  self : TxDedupLog,
  tx_id : String,
  digest : String,
  server_seq : UInt64,
  accepted_at_ms : Int64,
) -> (TxReceipt, Bool) raise CrdtError {
  match self.receipts.get(tx_id) {
    Some(existing) =>
      if existing.digest == digest {
        (existing, true)
      } else {
        raise CrdtError(
          code=Conflict,
          message="Transaction id '\{tx_id}' reused with different digest",
        )
      }
    None => {
      let receipt : TxReceipt = { tx_id, digest, server_seq, accepted_at_ms, }
      self.receipts[tx_id] = receipt
      (receipt, false)
    }
  }
}

///|
pub fn TxDedupLog::count(self : TxDedupLog) -> Int32 {
  self.receipts.length()
}
