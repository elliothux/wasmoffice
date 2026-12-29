///|
#derive(Eq, Debug)
pub(all) enum CommitPhase {
  PreCommit
  PostCommitView
}

///|
#derive(Eq, Debug)
pub(all) enum FontFailureKind {
  SourceFailed
  InvalidContent
  TransientNetwork
  BudgetExceeded
}

///|
#derive(Eq, Debug)
pub(all) enum SupplyStatus {
  Supplied
  Unavailable(FontFailureKind, String)
  Cancelled
}

///|
#derive(Eq, Debug)
pub(all) struct ResourceSpec {
  source_key : String
  file_id : String
  sfnt_key : String?
  offset : Int32?
  length : Int32?
  stage : String
}

///|
#derive(Eq, Debug)
pub(all) struct FontResourceRequest {
  request_id : Int32
  operation_id : Int32
  source_key : String
  file_id : String
  sfnt_key : String?
  offset : Int32?
  length : Int32?
  stage : String
}

///|
#derive(Eq, Debug)
pub(all) enum PullState {
  Complete
  Pending(
    operation_id~ : Int32,
    commit_phase~ : CommitPhase,
    requests~ : Array[FontResourceRequest],
  )
  Error(code~ : String, message~ : String)
}

///|
priv struct PullOp {
  session_generation : Int32
  catalog_epoch : Int32
  commit_phase : CommitPhase
  pin_owner : String
  mut active : Bool
  mut terminal : Bool
  stage_rounds : Map[String, Int32]
  pending_requests : Map[Int32, FontResourceRequest]
  consumed_requests : Map[Int32, SupplyStatus]
  requested_keys : Map[String, Bool]
  supplied_keys : Map[String, Bool]
  unavailable_keys : Map[String, FontFailureKind]
}

///|
struct PullCoordinator {
  mut max_fetch_rounds_per_stage : Int32
  mut next_op_id : Int32
  mut next_request_id : Int32
  ops : Map[Int32, PullOp]
}

///|
pub fn PullCoordinator::new(
  max_fetch_rounds_per_stage~ : Int32 = 4,
) -> PullCoordinator {
  {
    max_fetch_rounds_per_stage,
    next_op_id: 1,
    next_request_id: 1,
    ops: Map([]),
  }
}

///|
fn resource_key(spec : ResourceSpec) -> String {
  let off = match spec.offset {
    Some(o) => o.to_string()
    None => "*"
  }
  let len = match spec.length {
    Some(l) => l.to_string()
    None => "*"
  }
  spec.source_key +
  "\u0000" +
  spec.file_id +
  "\u0000" +
  off +
  "\u0000" +
  len +
  "\u0000" +
  spec.stage
}

///|
fn request_resource_key(req : FontResourceRequest) -> String {
  resource_key({
    source_key: req.source_key,
    file_id: req.file_id,
    sfnt_key: req.sfnt_key,
    offset: req.offset,
    length: req.length,
    stage: req.stage,
  })
}

///|
fn PullCoordinator::terminate(
  self : PullCoordinator,
  op_id : Int32,
  registry : FontRegistry?,
) -> Unit {
  if self.ops.get(op_id) is Some(op) {
    op.active = false
    op.terminal = true
    op.pending_requests.clear()
    if registry is Some(reg) {
      reg.unpin_owner(Pending, op.pin_owner)
    }
  }
}

///|
pub fn PullCoordinator::begin(
  self : PullCoordinator,
  session_generation : Int32,
  catalog_epoch : Int32,
  commit_phase : CommitPhase,
  initial_requests : Array[ResourceSpec],
) -> (Int32, PullState) {
  let op_id = self.next_op_id
  self.next_op_id += 1
  let op : PullOp = {
    session_generation,
    catalog_epoch,
    commit_phase,
    pin_owner: "pull-op-" + op_id.to_string(),
    active: true,
    terminal: false,
    stage_rounds: Map([]),
    pending_requests: Map([]),
    consumed_requests: Map([]),
    requested_keys: Map([]),
    supplied_keys: Map([]),
    unavailable_keys: Map([]),
  }
  self.ops[op_id] = op
  if initial_requests.is_empty() {
    op.active = false
    op.terminal = true
    return (op_id, Complete)
  }
  let state = self.enqueue_round(op_id, op, initial_requests)
  (op_id, state)
}

///|
fn PullCoordinator::enqueue_round(
  self : PullCoordinator,
  op_id : Int32,
  op : PullOp,
  specs : Array[ResourceSpec],
) -> PullState {
  let stages_in_round : Map[String, Bool] = Map([])
  let round_keys : Map[String, Bool] = Map([])
  for spec in specs {
    let key = resource_key(spec)
    if op.requested_keys.contains(key) || round_keys.contains(key) {
      self.terminate(op_id, None)
      return Error(
        code="pull-cycle-detected",
        message="Repeated unchanged resource request: \{spec.file_id}",
      )
    }
    round_keys[key] = true
    stages_in_round[spec.stage] = true
  }
  for stage, _ in stages_in_round {
    let next_round = match op.stage_rounds.get(stage) {
      Some(r) => r + 1
      None => 1
    }
    if next_round > self.max_fetch_rounds_per_stage {
      self.terminate(op_id, None)
      return Error(
        code="pull-max-rounds-exceeded",
        message="Exceeded max fetch rounds for stage: \{stage}",
      )
    }
    op.stage_rounds[stage] = next_round
  }
  let emitted : Array[FontResourceRequest] = []
  for spec in specs {
    let req_id = self.next_request_id
    self.next_request_id += 1
    let req : FontResourceRequest = {
      request_id: req_id,
      operation_id: op_id,
      source_key: spec.source_key,
      file_id: spec.file_id,
      sfnt_key: spec.sfnt_key,
      offset: spec.offset,
      length: spec.length,
      stage: spec.stage,
    }
    op.requested_keys[resource_key(spec)] = true
    op.pending_requests[req_id] = req
    emitted.push(req)
  }
  Pending(operation_id=op_id, commit_phase=op.commit_phase, requests=emitted)
}

///|
pub fn PullCoordinator::supply(
  self : PullCoordinator,
  session_generation : Int32,
  catalog_epoch : Int32,
  operation_id : Int32,
  request_id : Int32,
  status : SupplyStatus,
  bytes~ : Bytes? = None,
  registry~ : FontRegistry? = None,
  source_face~ : SourceFace? = None,
  content_face~ : ContentFace? = None,
) -> Result[Unit, (String, String)] {
  ignore(bytes)
  guard self.ops.get(operation_id) is Some(op) && op.active && !op.terminal else {
    return Err(("pull-op-closed", "Pull operation is not active"))
  }
  if op.session_generation != session_generation {
    return Err(("pull-stale-generation", "Supply session generation mismatch"))
  }
  if op.catalog_epoch != catalog_epoch {
    return Err(("pull-stale-catalog", "Supply catalog epoch mismatch"))
  }
  if op.consumed_requests.contains(request_id) {
    return Err(("pull-duplicate-supply", "Request was already consumed"))
  }
  guard op.pending_requests.get(request_id) is Some(req) else {
    return Err(("pull-unknown-request", "Request ID is not pending"))
  }
  op.pending_requests.remove(request_id)
  op.consumed_requests[request_id] = status
  let rkey = request_resource_key(req)
  match status {
    Supplied => op.supplied_keys[rkey] = true
    Unavailable(kind, reason) => {
      op.unavailable_keys[rkey] = kind
      if registry is Some(reg) {
        match kind {
          SourceFailed =>
            if source_face is Some(sf) {
              reg.mark_source_failed(sf, reason)
            }
          InvalidContent =>
            if content_face is Some(cf) {
              reg.mark_content_failed(cf, reason)
            }
          TransientNetwork | BudgetExceeded => ()
        }
      }
    }
    Cancelled => ()
  }
  Ok(())
}

///|
pub fn PullCoordinator::advance(
  self : PullCoordinator,
  operation_id : Int32,
  new_requests : Array[ResourceSpec],
  registry~ : FontRegistry? = None,
) -> PullState {
  guard self.ops.get(operation_id) is Some(op) && op.active && !op.terminal else {
    return Error(code="pull-op-closed", message="Pull operation is not active")
  }
  if !op.pending_requests.is_empty() {
    return Error(
      code="pull-pending-outstanding",
      message="Cannot advance while requests remain pending",
    )
  }
  if new_requests.is_empty() {
    self.terminate(operation_id, registry)
    return Complete
  }
  let state = self.enqueue_round(operation_id, op, new_requests)
  if state is Error(..) && registry is Some(reg) {
    reg.unpin_owner(Pending, op.pin_owner)
  }
  state
}

///|
pub fn PullCoordinator::complete(
  self : PullCoordinator,
  operation_id : Int32,
  registry~ : FontRegistry? = None,
) -> Unit {
  self.terminate(operation_id, registry)
}

///|
pub fn PullCoordinator::cancel(
  self : PullCoordinator,
  operation_id : Int32,
  registry~ : FontRegistry? = None,
) -> Unit {
  self.terminate(operation_id, registry)
}

///|
pub fn PullCoordinator::fail(
  self : PullCoordinator,
  operation_id : Int32,
  registry~ : FontRegistry? = None,
) -> Unit {
  self.terminate(operation_id, registry)
}

///|
pub fn PullCoordinator::is_active(
  self : PullCoordinator,
  operation_id : Int32,
) -> Bool {
  match self.ops.get(operation_id) {
    Some(op) => op.active && !op.terminal
    None => false
  }
}

///|
pub fn PullCoordinator::has_pending_request(
  self : PullCoordinator,
  operation_id : Int32,
  request_id : Int32,
) -> Bool {
  match self.ops.get(operation_id) {
    Some(op) => op.pending_requests.contains(request_id)
    None => false
  }
}

///|
pub fn PullCoordinator::set_max_fetch_rounds(
  self : PullCoordinator,
  max_fetch_rounds_per_stage : Int32,
) -> Unit {
  self.max_fetch_rounds_per_stage = max_fetch_rounds_per_stage
}

///|
pub fn PullCoordinator::pending_count(
  self : PullCoordinator,
  operation_id : Int32,
) -> Int32 {
  match self.ops.get(operation_id) {
    Some(op) => op.pending_requests.length()
    None => 0
  }
}

///|
pub fn PullCoordinator::pin_owner(
  self : PullCoordinator,
  operation_id : Int32,
) -> String? {
  match self.ops.get(operation_id) {
    Some(op) => Some(op.pin_owner)
    None => None
  }
}
