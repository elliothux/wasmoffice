///|
/// Collaborative PPTX movable-tree engine.
pub struct PptxCollabEngine {
  replica_id : String
  allowed_scopes : Array[PptxScope]
  assets : AssetRegistry
  known_dependencies : Map[String, Bool]
  require_known_dependencies : Bool
  text_doc : @crdt.CollabDoc
  accepted : Map[String, PptxLogOp]
  quarantine : Map[String, PptxLogOp]
  observed_frontier : Map[String, UInt64]
  mut op_order : Array[String]
  mut state : TreeSnapshot
  prefix_snapshots : Array[TreeSnapshot]
  applied_text_ops : Map[String, Bool]
  max_group_depth : Int32
  max_moves_per_batch : Int32
}

///|
pub fn PptxCollabEngine::new(
  replica_id : String,
  client_id : UInt64,
  scopes~ : Array[PptxScope] = [Slides, Shapes, Text],
  assets~ : AssetRegistry = AssetRegistry::new(),
  max_group_depth~ : Int32 = PptxMaxGroupDepth,
  max_moves_per_batch~ : Int32 = PptxMaxMovesPerBatch,
  require_known_dependencies~ : Bool = false,
) -> PptxCollabEngine {
  {
    replica_id,
    allowed_scopes: scopes.copy(),
    assets,
    known_dependencies: Map([]),
    require_known_dependencies,
    text_doc: @crdt.CollabDoc::new(client_id, guid="pptx-collab"),
    accepted: Map([]),
    quarantine: Map([]),
    observed_frontier: Map([]),
    op_order: [],
    state: TreeSnapshot::empty(),
    prefix_snapshots: [],
    applied_text_ops: Map([]),
    max_group_depth,
    max_moves_per_batch,
  }
}

///|
pub fn PptxCollabEngine::register_dependency(
  self : PptxCollabEngine,
  dep_ref : String,
) -> Unit {
  self.known_dependencies[dep_ref] = true
}

///|
pub fn PptxCollabEngine::text_document(
  self : PptxCollabEngine,
) -> @crdt.CollabDoc {
  self.text_doc
}

///|
pub fn PptxCollabEngine::get_node(
  self : PptxCollabEngine,
  node_id : String,
) -> PptxNode? {
  self.state.nodes.get(node_id)
}

///|
pub fn PptxCollabEngine::get_text(
  self : PptxCollabEngine,
  node_id : String,
) -> String {
  self.text_doc.get_text("pptx:" + node_id)
}

///|
pub fn PptxCollabEngine::conflicts(
  self : PptxCollabEngine,
) -> Array[PptxConflict] {
  self.state.conflicts.copy()
}

///|
pub fn PptxCollabEngine::op_order(self : PptxCollabEngine) -> Array[String] {
  self.op_order.copy()
}

///|
pub fn PptxCollabEngine::observed_frontier(
  self : PptxCollabEngine,
) -> Map[String, UInt64] {
  let out : Map[String, UInt64] = Map([])
  for k, v in self.observed_frontier {
    out[k] = v
  }
  out
}

///|
pub fn PptxCollabEngine::quarantined_count(self : PptxCollabEngine) -> Int32 {
  self.quarantine.length()
}

///|
/// Exports deleted objects together with any concurrent text edits recorded against them.
pub fn PptxCollabEngine::deleted_branches(
  self : PptxCollabEngine,
) -> Array[DeletedBranchRecord] {
  let keys = self.state.deleted_nodes.keys().to_array()
  keys.sort()
  let out : Array[DeletedBranchRecord] = []
  for nid in keys {
    match self.state.nodes.get(nid) {
      Some(n) => {
        let edits = self.state.deleted_nodes.get(nid).unwrap_or([]).copy()
        out.push({
          node_id: nid,
          kind: n.kind,
          deleted_by: n.deleted_by,
          deleted_at_op: n.deleted_at_op,
          concurrent_edit_ops: edits,
          preserved_text: self.text_doc.get_text("pptx:" + nid),
        })
      }
      None => ()
    }
  }
  out
}

///|
fn required_scope(kind : PptxOpKind, state : TreeSnapshot) -> PptxScope {
  match kind {
    TextEdit(..) => Text
    CreateNode(kind=Slide, ..) => Slides
    MoveNode(m) =>
      match state.nodes.get(m.node_id) {
        Some(n) if n.kind == Slide => Slides
        _ => Shapes
      }
    DeleteNode(node_id~) =>
      match state.nodes.get(node_id) {
        Some(n) if n.kind == Slide => Slides
        _ => Shapes
      }
    _ => Shapes
  }
}

///|
fn PptxCollabEngine::check_scope(
  self : PptxCollabEngine,
  scope : PptxScope,
) -> Unit raise PptxPdfError {
  if !self.allowed_scopes.iter().any(s => s == scope) {
    raise PptxPdfError(
      code=Forbidden,
      message="Missing required scope '\{scope.as_str()}'",
    )
  }
}

///|
fn PptxCollabEngine::check_dep(
  self : PptxCollabEngine,
  dep_ref : String,
) -> Unit raise PptxPdfError {
  if self.require_known_dependencies &&
    !dep_ref.is_empty() &&
    !self.known_dependencies.contains(dep_ref) {
    raise PptxPdfError(
      code=MissingDependency,
      message="Cannot verify PPTX dependency '\{dep_ref}'",
    )
  }
}

///|
fn node_slide_id(state : TreeSnapshot, node_id : String) -> String? {
  let mut cur = node_id
  let mut steps = 0
  while steps <= PptxMaxGroupDepth + 4 {
    match state.nodes.get(cur) {
      Some(n) => {
        if n.kind == Slide {
          return Some(n.node_id)
        }
        if n.kind == Root || n.parent_id.is_empty() {
          return None
        }
        cur = n.parent_id
      }
      None => return None
    }
    steps = steps + 1
  }
  None
}

///|
fn node_depth(state : TreeSnapshot, node_id : String) -> Int32 {
  let mut cur = node_id
  let mut depth = -1
  let mut steps = 0
  while steps <= PptxMaxGroupDepth + 16 {
    match state.nodes.get(cur) {
      Some(n) => {
        if n.kind == Root {
          return depth
        }
        if n.kind == Slide {
          return depth + 1
        }
        depth = depth + 1
        if n.parent_id.is_empty() {
          return depth
        }
        cur = n.parent_id
      }
      None => return depth
    }
    steps = steps + 1
  }
  depth
}

///|
fn subtree_height(state : TreeSnapshot, node_id : String) -> Int32 {
  match state.nodes.get(node_id) {
    Some(n) => {
      let mut best = 0
      for cid in n.children {
        match state.nodes.get(cid) {
          Some(ch) if ch.alive => {
            let h = 1 + subtree_height(state, cid)
            if h > best {
              best = h
            }
          }
          _ => ()
        }
      }
      best
    }
    None => 0
  }
}

///|
fn is_ancestor(
  state : TreeSnapshot,
  ancestor_id : String,
  node_id : String,
) -> Bool {
  let mut cur = node_id
  let mut steps = 0
  while steps <= PptxMaxGroupDepth + 16 {
    if cur == ancestor_id {
      return true
    }
    match state.nodes.get(cur) {
      Some(n) if !n.parent_id.is_empty() => cur = n.parent_id
      _ => return false
    }
    steps = steps + 1
  }
  false
}

///|
fn world_transform(
  state : TreeSnapshot,
  node_id : String,
) -> Affine2D raise PptxPdfError {
  let chain : Array[Affine2D] = []
  let mut cur = node_id
  let mut steps = 0
  while steps <= PptxMaxGroupDepth + 16 {
    match state.nodes.get(cur) {
      Some(n) => {
        chain.push(n.transform)
        if n.kind == Root || n.kind == Slide || n.parent_id.is_empty() {
          break
        }
        cur = n.parent_id
      }
      None => break
    }
    steps = steps + 1
  }
  let mut acc = Affine2D::identity()
  let mut i = chain.length() - 1
  while i >= 0 {
    acc = acc.mul(chain[i])
    i = i - 1
  }
  acc.validate()
  acc
}

///|
fn has_cross_slide_connector_ref(
  state : TreeSnapshot,
  moved_node_id : String,
  new_slide_id : String,
) -> Bool {
  let subtree : Map[String, Bool] = Map([])
  fn collect(nid : String) -> Unit {
    subtree[nid] = true
    match state.nodes.get(nid) {
      Some(n) =>
        for cid in n.children {
          collect(cid)
        }
      None => ()
    }
  }
  collect(moved_node_id)
  for _, n in state.nodes {
    if !n.alive || n.kind != Connector {
      continue
    }
    let s_in = subtree.contains(n.connector_start)
    let e_in = subtree.contains(n.connector_end)
    let c_in = subtree.contains(n.node_id)
    if c_in && !n.connector_start.is_empty() && !s_in {
      if node_slide_id(state, n.connector_start) != Some(new_slide_id) {
        return true
      }
    }
    if c_in && !n.connector_end.is_empty() && !e_in {
      if node_slide_id(state, n.connector_end) != Some(new_slide_id) {
        return true
      }
    }
    if !c_in && (s_in || e_in) {
      if node_slide_id(state, n.node_id) != Some(new_slide_id) {
        return true
      }
    }
  }
  false
}

///|
fn insert_child(
  parent : PptxNode,
  child_id : String,
  before_id : String?,
) -> Result[Unit, String] {
  match before_id {
    None => {
      parent.children.push(child_id)
      Ok(())
    }
    Some(bid) => {
      if bid == child_id {
        return Err("Sibling anchor cannot reference moved node itself")
      }
      let mut found = -1
      for i in 0..<parent.children.length() {
        if parent.children[i] == bid {
          found = i
          break
        }
      }
      if found < 0 {
        Err(
          "Sibling anchor '\{bid}' not found under parent '\{parent.node_id}'",
        )
      } else {
        parent.children.insert(found, child_id)
        Ok(())
      }
    }
  }
}

///|
fn remove_child(parent : PptxNode, child_id : String) -> Unit {
  let mut idx = -1
  for i in 0..<parent.children.length() {
    if parent.children[i] == child_id {
      idx = i
      break
    }
  }
  if idx >= 0 {
    let _ = parent.children.remove(idx)
  }
}

///|
fn PptxCollabEngine::is_causal_ancestor(
  self : PptxCollabEngine,
  maybe_anc : String,
  op_key : String,
) -> Bool {
  if maybe_anc == op_key {
    return true
  }
  let visited : Map[String, Bool] = Map([])
  let stack : Array[String] = [op_key]
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    if visited.contains(cur) {
      continue
    }
    visited[cur] = true
    match self.accepted.get(cur) {
      Some(op) =>
        for p in op.preds {
          let pk = p.key()
          if pk == maybe_anc {
            return true
          }
          if !visited.contains(pk) {
            stack.push(pk)
          }
        }
      None => ()
    }
  }
  false
}

///|
fn PptxCollabEngine::record_conflict(
  state : TreeSnapshot,
  op_key : String,
  node_id : String,
  target_parent_id : String,
  reason : String,
  detail : String,
  attempted_transform : Affine2D?,
) -> PptxConflict {
  let c : PptxConflict = {
    op_id: op_key,
    node_id,
    target_parent_id,
    reason,
    detail,
    attempted_transform,
  }
  state.conflicts.push(c)
  c
}

///|
fn move_count_of_op(kind : PptxOpKind) -> Int32 {
  match kind {
    MoveNode(_) => 1
    GroupNodes(member_ids~, ..) => member_ids.length()
    UngroupNode(..) => 1
    _ => 0
  }
}

///|
fn PptxCollabEngine::compute_topo_order(
  self : PptxCollabEngine,
) -> Array[String] {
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
    let mut best_idx = 0
    for i in 1..<ready.length() {
      let a = self.accepted.get(ready[i]).unwrap()
      let b = self.accepted.get(ready[best_idx]).unwrap()
      if @crdt.compare_causal_key(a.lamport, a.id, b.lamport, b.id) < 0 {
        best_idx = i
      }
    }
    let chosen = ready.remove(best_idx)
    result.push(chosen)
    match children.get(chosen) {
      Some(kids) =>
        for kid in kids {
          let nd = indegree.get(kid).unwrap() - 1
          indegree[kid] = nd
          if nd == 0 {
            ready.push(kid)
          }
        }
      None => ()
    }
  }
  result
}

///|
fn first_diff_idx(prev : Array[String], next : Array[String]) -> Int32 {
  let n = if prev.length() < next.length() {
    prev.length()
  } else {
    next.length()
  }
  for i in 0..<n {
    if prev[i] != next[i] {
      return i
    }
  }
  n
}

///|
/// Submits a single op atomically. Late arrivals roll back to the common prefix
/// and replay the suffix in P46 causal topological order.
pub fn PptxCollabEngine::submit_op(
  self : PptxCollabEngine,
  op : PptxLogOp,
) -> PptxSubmitResult raise PptxPdfError {
  self.submit_batch([op])
}

///|
/// Submits an atomic batch of PPTX ops. Validates batch move limits, cancel state,
/// scopes, transforms, assets, and depth limits with zero partial commit on failure.
pub fn PptxCollabEngine::submit_batch(
  self : PptxCollabEngine,
  ops : Array[PptxLogOp],
  cancelled~ : Bool = false,
) -> PptxSubmitResult raise PptxPdfError {
  guard !cancelled else {
    raise PptxPdfError(
      code=Conflict,
      message="Batch was cancelled; zero operations committed",
    )
  }
  let mut total_moves = 0
  for op in ops {
    total_moves = total_moves + move_count_of_op(op.kind)
  }
  guard total_moves <= self.max_moves_per_batch else {
    raise PptxPdfError(
      code=LimitExceeded,
      message="Batch move count \{total_moves} exceeds limit \{self.max_moves_per_batch}",
    )
  }
  // Save rollback checkpoint for full atomicity on any validation error.
  let saved_accepted : Map[String, PptxLogOp] = Map([])
  for k, v in self.accepted {
    saved_accepted[k] = v
  }
  let saved_quarantine : Map[String, PptxLogOp] = Map([])
  for k, v in self.quarantine {
    saved_quarantine[k] = v
  }
  let saved_frontier : Map[String, UInt64] = Map([])
  for k, v in self.observed_frontier {
    saved_frontier[k] = v
  }
  let saved_order = self.op_order.copy()
  let saved_state = self.state.clone_state()
  let saved_prefixes = self.prefix_snapshots.map(s => s.clone_state())
  let saved_text_ops : Map[String, Bool] = Map([])
  for k, v in self.applied_text_ops {
    saved_text_ops[k] = v
  }
  fn restore() -> Unit {
    self.accepted.clear()
    for k, v in saved_accepted {
      self.accepted[k] = v
    }
    self.quarantine.clear()
    for k, v in saved_quarantine {
      self.quarantine[k] = v
    }
    self.observed_frontier.clear()
    for k, v in saved_frontier {
      self.observed_frontier[k] = v
    }
    self.op_order = saved_order
    self.state = saved_state
    self.prefix_snapshots.clear()
    for s in saved_prefixes {
      self.prefix_snapshots.push(s)
    }
    self.applied_text_ops.clear()
    for k, v in saved_text_ops {
      self.applied_text_ops[k] = v
    }
  }
  errdefer restore()
  let integrated : Array[String] = []
  let duplicates : Array[String] = []
  let quarantined : Array[String] = []
  for op in ops {
    self.check_scope(required_scope(op.kind, self.state))
    let key = op.id.key()
    if self.accepted.get(key) is Some(existing) {
      if existing == op {
        duplicates.push(key)
        continue
      }
      raise PptxPdfError(
        code=Conflict,
        message="Duplicate opId '\{key}' with conflicting payload",
      )
    }
    if self.quarantine.get(key) is Some(existing) {
      if existing == op {
        duplicates.push(key)
        continue
      }
      raise PptxPdfError(
        code=Conflict,
        message="Duplicate quarantined opId '\{key}' with conflicting payload",
      )
    }
    let mut all_preds = true
    for pred in op.preds {
      if !self.accepted.contains(pred.key()) {
        all_preds = false
        break
      }
    }
    if !all_preds {
      self.quarantine[key] = op
      quarantined.push(key)
    } else {
      self.accepted[key] = op
      integrated.push(key)
      let prev_f = self.observed_frontier.get(op.id.replica_id).unwrap_or(0UL)
      if op.id.counter > prev_f {
        self.observed_frontier[op.id.replica_id] = op.id.counter
      }
    }
  }
  // Unblock any quarantined ops whose predecessors are now satisfied.
  let mut progress = true
  while progress {
    progress = false
    let ready : Array[String] = []
    for qk, qop in self.quarantine {
      if qop.preds.iter().all(p => self.accepted.contains(p.key())) {
        ready.push(qk)
      }
    }
    for qk in ready {
      let qop = self.quarantine.get(qk).unwrap()
      self.quarantine.remove(qk)
      self.accepted[qk] = qop
      integrated.push(qk)
      let prev_f = self.observed_frontier.get(qop.id.replica_id).unwrap_or(0UL)
      if qop.id.counter > prev_f {
        self.observed_frontier[qop.id.replica_id] = qop.id.counter
      }
      progress = true
    }
  }
  let next_order = self.compute_topo_order()
  let diff_idx = first_diff_idx(self.op_order, next_order)
  let rolled_back_to : Int32? = if diff_idx < self.op_order.length() {
    Some(diff_idx)
  } else {
    None
  }
  // Roll back to common prefix snapshot immediately before `diff_idx`.
  let replay_state = if diff_idx == 0 {
    TreeSnapshot::empty()
  } else if diff_idx <= self.prefix_snapshots.length() {
    self.prefix_snapshots[diff_idx - 1].clone_state()
  } else {
    TreeSnapshot::empty()
  }
  while self.prefix_snapshots.length() > diff_idx {
    let _ = self.prefix_snapshots.pop()
  }
  let start_idx = if diff_idx <= self.prefix_snapshots.length() {
    diff_idx
  } else {
    0
  }
  let new_conflicts : Array[PptxConflict] = []
  for i in start_idx..<next_order.length() {
    let op_k = next_order[i]
    let op_item = self.accepted.get(op_k).unwrap()
    let cs = self.apply_op_to_state(replay_state, op_item, raise_on_limit=true)
    for c in cs {
      new_conflicts.push(c)
    }
    self.prefix_snapshots.push(replay_state.clone_state())
  }
  self.op_order = next_order
  self.state = replay_state
  { integrated, duplicates, quarantined, rolled_back_to, new_conflicts, }
}

///|
/// Re-checks whether peers added new members to `group_id` before allowing undo
/// of a group/regroup operation. Refuses destructive inverse with a conflict.
pub fn PptxCollabEngine::can_undo_group(
  self : PptxCollabEngine,
  author_id : String,
  group_id : String,
) -> Result[Unit, PptxConflict] {
  let grp = match self.state.nodes.get(group_id) {
    Some(g) if g.alive && g.kind == Group => g
    _ =>
      return Err({
        op_id: "undo:" + group_id,
        node_id: group_id,
        target_parent_id: "",
        reason: "group-missing",
        detail: "Group '\{group_id}' no longer exists",
        attempted_transform: None,
      })
  }
  match self.state.group_added_by_peer.get(group_id) {
    Some(peers) if !peers.is_empty() => {
      let (peer_node, peer_author) = peers[0]
      return Err({
        op_id: "undo:" + group_id,
        node_id: group_id,
        target_parent_id: peer_node,
        reason: "undo-refused-peer-member",
        detail: "Peer '\{peer_author}' added member '\{peer_node}' to group '\{group_id}'",
        attempted_transform: None,
      })
    }
    _ => ()
  }
  let initial = self.state.group_members_at_create.get(group_id).unwrap_or([])
  for cid in grp.children {
    if !initial.iter().any(m => m == cid) {
      match self.state.nodes.get(cid) {
        Some(ch) if ch.last_writer != author_id =>
          return Err({
            op_id: "undo:" + group_id,
            node_id: group_id,
            target_parent_id: cid,
            reason: "undo-refused-peer-member",
            detail: "Peer '\{ch.last_writer}' added member '\{cid}' to group '\{group_id}'",
            attempted_transform: None,
          })
        _ => ()
      }
    }
  }
  Ok(())
}

///|
/// Attempts to undo a grouping operation atomically; refuses with conflict if a
/// peer added a member after creation.
pub fn PptxCollabEngine::undo_group(
  self : PptxCollabEngine,
  undo_op : PptxLogOp,
  group_id : String,
) -> Result[PptxSubmitResult, PptxConflict] raise PptxPdfError {
  match self.can_undo_group(undo_op.author_id, group_id) {
    Err(conflict) => {
      self.state.conflicts.push(conflict)
      Err(conflict)
    }
    Ok(_) => Ok(self.submit_op(undo_op))
  }
}

///|
/// Projection-only slide order derived from Root's children list.
pub fn PptxCollabEngine::slide_order(self : PptxCollabEngine) -> Array[String] {
  match self.state.nodes.get("root") {
    Some(root) => root.children.copy()
    None => []
  }
}

///|
/// Projection-only `spId` / slide index assignment across all alive nodes.
pub fn PptxCollabEngine::project_shapes(
  self : PptxCollabEngine,
) -> Array[ShapeProjection] {
  let out : Array[ShapeProjection] = []
  let slides = self.slide_order()
  let mut next_sp_id = 1
  for si in 0..<slides.length() {
    let sid = slides[si]
    fn walk(nid : String, depth : Int32) -> Unit {
      match self.state.nodes.get(nid) {
        Some(n) if n.alive => {
          out.push({
            node_id: n.node_id,
            sp_id: next_sp_id,
            slide_id: sid,
            slide_index: si,
            depth,
            parent_id: n.parent_id,
          })
          next_sp_id = next_sp_id + 1
          for cid in n.children {
            walk(cid, depth + 1)
          }
        }
        _ => ()
      }
    }
    walk(sid, 0)
  }
  out
}

///|
/// Verifies unique parent invariant, no cycles, no dangling refs, and depth <= limit.
pub fn PptxCollabEngine::verify_invariants(
  self : PptxCollabEngine,
) -> Result[Unit, String] {
  let seen_as_child : Map[String, String] = Map([])
  for pid, pnode in self.state.nodes {
    if !pnode.alive {
      continue
    }
    for cid in pnode.children {
      if seen_as_child.contains(cid) {
        return Err("Node '\{cid}' has multiple parents")
      }
      seen_as_child[cid] = pid
      match self.state.nodes.get(cid) {
        Some(cnode) => {
          if !cnode.alive {
            return Err(
              "Alive parent '\{pid}' references deleted child '\{cid}'",
            )
          }
          if cnode.parent_id != pid {
            return Err(
              "Parent mismatch for '\{cid}': child.parent_id='\{cnode.parent_id}' != '\{pid}'",
            )
          }
        }
        None => return Err("Parent '\{pid}' references missing child '\{cid}'")
      }
    }
  }
  for nid, node in self.state.nodes {
    if !node.alive || node.kind == Root {
      continue
    }
    if !seen_as_child.contains(nid) {
      return Err("Alive non-root node '\{nid}' is detached from tree")
    }
    let d = node_depth(self.state, nid)
    if node.kind != Slide && d > self.max_group_depth {
      return Err("Node '\{nid}' depth \{d} exceeds max \{self.max_group_depth}")
    }
    // Cycle check via visited set walking up to root.
    let vis : Map[String, Bool] = Map([])
    let mut cur = nid
    while true {
      if vis.contains(cur) {
        return Err("Cycle detected involving node '\{cur}'")
      }
      vis[cur] = true
      match self.state.nodes.get(cur) {
        Some(n) if n.kind == Root => break
        Some(n) if !n.parent_id.is_empty() => cur = n.parent_id
        _ => return Err("Dangling ancestor chain from '\{nid}'")
      }
    }
  }
  Ok(())
}

///|
/// Canonical deterministic digest for multi-replica convergence verification.
pub fn PptxCollabEngine::canonical_state_digest(
  self : PptxCollabEngine,
) -> String {
  let sb = StringBuilder()
  sb.write_string("slides=[")
  sb.write_string(self.slide_order().join(","))
  sb.write_string("];nodes={")
  let nids = self.state.nodes.keys().to_array()
  nids.sort()
  for nid in nids {
    let n = self.state.nodes.get(nid).unwrap()
    let txt = self.text_doc.get_text("pptx:" + nid)
    sb.write_string(
      "\{nid}:alive=\{n.alive},p=\{n.parent_id},ch=[\{n.children.join(",")}],xf=\{format_affine_digest(n.transform)},fill=\{n.fill},txt=\{txt}|",
    )
  }
  sb.write_string("};conflicts=[")
  for c in self.state.conflicts {
    sb.write_string("\{c.op_id}:\{c.node_id}:\{c.reason}|")
  }
  sb.write_string("]")
  sb.to_string()
}
