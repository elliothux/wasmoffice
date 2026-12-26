///|
/// Per-author undo/redo manager with tracked origins, capturing boundaries,
/// peer-edit isolation, and conflict detection when an inverse would remove
/// peer-added structure or overwrite a peer write.

///|
/// Tracks authorship and structure ownership of one target write inside a batch.
#derive(Eq, Debug)
pub(all) struct UndoTargetWrite {
  target : String
  op_id : String
  author_id : String
  version : UInt64
  added_structure : Bool
}

///|
/// Atomic undo/redo unit owned by one local author.
#derive(Eq, Debug)
pub(all) struct UndoBatch {
  tx_id : String
  author_id : String
  origin : Bytes
  writes : Array[UndoTargetWrite]
  inverse_label : String
  captured_at_ms : Int64
}

///|
/// Conflict detail reported when undo/redo cannot safely invert a batch.
#derive(Eq, Debug)
pub(all) struct UndoConflict {
  tx_id : String
  target : String
  location : String
  peer_author_id : String
  reason : String
}

///|
/// Result of attempting to undo or redo one author batch.
#derive(Eq, Debug)
pub(all) enum UndoOutcome {
  Empty
  Applied(UndoBatch)
  Conflicted(UndoConflict)
}

///|
/// Per-author undo/redo manager.
/// Remote edits never clear `undo_stack` or `redo_stack`.
pub struct AuthorUndoManager {
  author_id : String
  tracked_origins : Array[Bytes]
  undo_stack : Array[UndoBatch]
  redo_stack : Array[UndoBatch]
  mut capturing_open : Bool
  target_latest : Map[String, UndoTargetWrite]
  peer_children : Map[String, Array[UndoTargetWrite]]
}

///|
pub fn AuthorUndoManager::new(
  author_id : String,
  tracked_origins~ : Array[Bytes],
) -> AuthorUndoManager {
  {
    author_id,
    tracked_origins: tracked_origins.copy(),
    undo_stack: [],
    redo_stack: [],
    capturing_open: true,
    target_latest: Map([]),
    peer_children: Map([]),
  }
}

///|
pub fn AuthorUndoManager::is_tracked_origin(
  self : AuthorUndoManager,
  origin : Bytes,
) -> Bool {
  self.tracked_origins.iter().any(o => o == origin)
}

///|
/// Closes the current coalescing boundary so the next local edit starts a new entry.
pub fn AuthorUndoManager::stop_capturing(self : AuthorUndoManager) -> Unit {
  self.capturing_open = false
}

///|
pub fn AuthorUndoManager::can_undo(self : AuthorUndoManager) -> Bool {
  !self.undo_stack.is_empty()
}

///|
pub fn AuthorUndoManager::can_redo(self : AuthorUndoManager) -> Bool {
  !self.redo_stack.is_empty()
}

///|
pub fn AuthorUndoManager::undo_len(self : AuthorUndoManager) -> Int32 {
  self.undo_stack.length()
}

///|
pub fn AuthorUndoManager::redo_len(self : AuthorUndoManager) -> Int32 {
  self.redo_stack.length()
}

///|
/// Records a committed local batch. Ignored when origin is not tracked or author differs.
pub fn AuthorUndoManager::record_local_batch(
  self : AuthorUndoManager,
  batch : UndoBatch,
) -> Bool {
  for w in batch.writes {
    self.target_latest[w.target] = w
  }
  if batch.author_id != self.author_id || !self.is_tracked_origin(batch.origin) {
    return false
  }
  self.redo_stack.clear()
  if self.capturing_open && !self.undo_stack.is_empty() {
    let last_idx = self.undo_stack.length() - 1
    let prev = self.undo_stack[last_idx]
    if prev.origin == batch.origin &&
      prev.author_id == batch.author_id &&
      prev.captured_at_ms == batch.captured_at_ms {
      let merged_writes = prev.writes.copy()
      for w in batch.writes {
        merged_writes.push(w)
      }
      self.undo_stack[last_idx] = {
        tx_id: batch.tx_id,
        author_id: prev.author_id,
        origin: prev.origin,
        writes: merged_writes,
        inverse_label: batch.inverse_label,
        captured_at_ms: batch.captured_at_ms,
      }
      return true
    }
  }
  self.undo_stack.push(batch)
  self.capturing_open = true
  true
}

///|
/// Records a remote peer write. Never clears local undo or redo history.
pub fn AuthorUndoManager::record_remote_write(
  self : AuthorUndoManager,
  write : UndoTargetWrite,
  parent_target? : String,
) -> Unit {
  self.target_latest[write.target] = write
  match parent_target {
    Some(parent) =>
      if write.author_id != self.author_id {
        match self.peer_children.get(parent) {
          Some(list) => list.push(write)
          None => self.peer_children[parent] = [write]
        }
      }
    None => ()
  }
}

///|
/// Validates and pops the top undo batch. Returns `Conflicted` without mutating
/// history if inverting would overwrite a peer write or remove peer structure.
pub fn AuthorUndoManager::undo(self : AuthorUndoManager) -> UndoOutcome {
  if self.undo_stack.is_empty() {
    return Empty
  }
  let top = self.undo_stack[self.undo_stack.length() - 1]
  for w in top.writes {
    if w.added_structure {
      match self.peer_children.get(w.target) {
        Some(kids) if !kids.is_empty() => {
          let peer = kids[0]
          return Conflicted({
            tx_id: top.tx_id,
            target: w.target,
            location: peer.target,
            peer_author_id: peer.author_id,
            reason: "Inverse would remove peer-added structure",
          })
        }
        _ => ()
      }
    }
    match self.target_latest.get(w.target) {
      Some(latest) =>
        if latest.author_id != self.author_id || latest.op_id != w.op_id {
          return Conflicted({
            tx_id: top.tx_id,
            target: w.target,
            location: latest.op_id,
            peer_author_id: latest.author_id,
            reason: "Inverse would overwrite peer write",
          })
        }
      None => ()
    }
  }
  let popped = self.undo_stack.pop().unwrap()
  self.redo_stack.push(popped)
  self.capturing_open = false
  Applied(popped)
}

///|
/// Re-validates target ownership and pops the top redo batch.
pub fn AuthorUndoManager::redo(self : AuthorUndoManager) -> UndoOutcome {
  if self.redo_stack.is_empty() {
    return Empty
  }
  let top = self.redo_stack[self.redo_stack.length() - 1]
  for w in top.writes {
    match self.target_latest.get(w.target) {
      Some(latest) =>
        if latest.author_id != self.author_id || latest.op_id != w.op_id {
          return Conflicted({
            tx_id: top.tx_id,
            target: w.target,
            location: latest.op_id,
            peer_author_id: latest.author_id,
            reason: "Redo target was modified by peer",
          })
        }
      None => ()
    }
  }
  let popped = self.redo_stack.pop().unwrap()
  self.undo_stack.push(popped)
  self.capturing_open = false
  Applied(popped)
}
