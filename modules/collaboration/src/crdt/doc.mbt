///|
/// Bounded Yrs CRDT document wrapper supporting UTF-16 rich text, StickyIndex
/// relative positions, state vectors, v1 updates, delete-set diffing even when
/// state vectors match, and cancel-safe staged batch application.

///|
pub(all) suberror CrdtError {
  CrdtError(code~ : @protocol.CollabErrorCode, message~ : String)
}

///|
/// A single staged text/attribute operation applied atomically or discarded on cancel.
pub(all) enum TextOp {
  Insert(root~ : String, index~ : Int32, text~ : String)
  InsertStyled(
    root~ : String,
    index~ : Int32,
    text~ : String,
    attrs~ : Array[(String, @yrs.Any)],
  )
  Format(
    root~ : String,
    index~ : Int32,
    length~ : Int32,
    attrs~ : Array[(String, @yrs.Any)],
  )
  Delete(root~ : String, index~ : Int32, length~ : Int32)
}

///|
/// Result returned when applying a remote v1 update with delete-set awareness.
#derive(Eq, Debug)
pub(all) struct ApplySummary {
  applied_bytes : Int32
  insertion_ranges : Int32
  deletion_ranges : Int32
  has_pending_updates : Bool
  pending_items : Int32
}

///|
/// Delete-set diff summary between two documents or snapshots.
#derive(Eq, Debug)
pub(all) struct DeleteDiffSummary {
  local_deletions : Int32
  remote_deletions : Int32
  missing_from_remote : Int32
  missing_from_local : Int32
}

///|
/// Cancel-safe staged batch of text operations validated before commit.
pub struct StagedBatch {
  ops : Array[TextOp]
  mut total_bytes : Int32
  mut cancelled : Bool
}

///|
pub fn StagedBatch::new() -> StagedBatch {
  { ops: [], total_bytes: 0, cancelled: false, }
}

///|
pub fn StagedBatch::step_count(self : StagedBatch) -> Int32 {
  self.ops.length()
}

///|
pub fn StagedBatch::cancel(self : StagedBatch) -> Unit {
  self.ops.clear()
  self.total_bytes = 0
  self.cancelled = true
}

///|
pub fn StagedBatch::is_cancelled(self : StagedBatch) -> Bool {
  self.cancelled
}

///|
pub fn StagedBatch::push(
  self : StagedBatch,
  op : TextOp,
  budget~ : @protocol.BudgetConfig = @protocol.BudgetConfig::default(),
) -> Unit raise CrdtError {
  guard !self.cancelled else {
    raise CrdtError(code=Conflict, message="Cannot append to a cancelled batch")
  }
  guard self.ops.length() < budget.max_batch_steps else {
    raise CrdtError(
      code=LimitExceeded,
      message="Batch step count exceeds max_batch_steps",
    )
  }
  let op_bytes = match op {
    Insert(root~, text~, ..) =>
      @utf8.encode(root).length() + @utf8.encode(text).length()
    InsertStyled(root~, text~, ..) =>
      @utf8.encode(root).length() + @utf8.encode(text).length() + 16
    Format(root~, attrs~, ..) =>
      @utf8.encode(root).length() + attrs.length() * 16
    Delete(root~, ..) => @utf8.encode(root).length() + 8
  }
  let next_total = self.total_bytes.to_int64() + op_bytes.to_int64()
  guard next_total <= budget.max_frame_bytes.to_int64() else {
    raise CrdtError(
      code=LimitExceeded,
      message="Staged batch bytes exceed max_frame_bytes",
    )
  }
  self.ops.push(op)
  self.total_bytes = next_total.to_int()
}

///|
/// Wrapper around a Yrs `Doc` configured for UTF-16 offsets and preserved tombstones.
pub struct CollabDoc {
  doc : @yrs.Doc
  budget : @protocol.BudgetConfig
  mut local_revision : Int64
}

///|
pub fn CollabDoc::new(
  client_id : UInt64,
  guid? : String,
  budget~ : @protocol.BudgetConfig = @protocol.BudgetConfig::default(),
) -> CollabDoc {
  let doc = match guid {
    Some(g) =>
      @yrs.Doc(
        client_id~,
        guid=g,
        offset_kind=@yrs.OffsetKind::Utf16,
        skip_gc=true,
      )
    None =>
      @yrs.Doc(client_id~, offset_kind=@yrs.OffsetKind::Utf16, skip_gc=true)
  }
  { doc, budget, local_revision: 0L, }
}

///|
pub fn CollabDoc::raw(self : CollabDoc) -> @yrs.Doc {
  self.doc
}

///|
pub fn CollabDoc::client_id(self : CollabDoc) -> UInt64 {
  self.doc.client_id()
}

///|
pub fn CollabDoc::revision(self : CollabDoc) -> Int64 {
  self.local_revision
}

///|
pub fn CollabDoc::get_text(self : CollabDoc, root : String) -> String {
  self.doc.get_or_insert_text(root).get_string()
}

///|
pub fn CollabDoc::get_text_delta(
  self : CollabDoc,
  root : String,
) -> Array[@yrs.TextChunk] {
  self.doc.get_or_insert_text(root).to_delta()
}

///|
pub fn CollabDoc::insert_text(
  self : CollabDoc,
  root : String,
  index : Int32,
  text : String,
  origin? : Bytes,
) -> Bytes raise CrdtError {
  self.apply_batch_ops([Insert(root~, index~, text~)], origin?)
}

///|
pub fn CollabDoc::insert_styled_text(
  self : CollabDoc,
  root : String,
  index : Int32,
  text : String,
  attrs : Array[(String, @yrs.Any)],
  origin? : Bytes,
) -> Bytes raise CrdtError {
  self.apply_batch_ops([InsertStyled(root~, index~, text~, attrs~)], origin?)
}

///|
pub fn CollabDoc::format_text(
  self : CollabDoc,
  root : String,
  index : Int32,
  length : Int32,
  attrs : Array[(String, @yrs.Any)],
  origin? : Bytes,
) -> Bytes raise CrdtError {
  self.apply_batch_ops([Format(root~, index~, length~, attrs~)], origin?)
}

///|
pub fn CollabDoc::delete_text(
  self : CollabDoc,
  root : String,
  index : Int32,
  length : Int32,
  origin? : Bytes,
) -> Bytes raise CrdtError {
  self.apply_batch_ops([Delete(root~, index~, length~)], origin?)
}

///|
/// Validates and applies a staged batch atomically; cancelled batches leave no trace.
pub fn CollabDoc::commit_batch(
  self : CollabDoc,
  batch : StagedBatch,
  origin? : Bytes,
) -> Bytes raise CrdtError {
  guard !batch.cancelled else {
    raise CrdtError(code=Conflict, message="Cannot commit a cancelled batch")
  }
  self.apply_batch_ops(batch.ops, origin?)
}

///|
fn validate_op_bounds(doc : @yrs.Doc, op : TextOp) -> Unit raise CrdtError {
  match op {
    Insert(root~, index~, ..) | InsertStyled(root~, index~, ..) => {
      let cur_len = doc.get_or_insert_text(root).length()
      guard index >= 0 && index <= cur_len else {
        raise CrdtError(
          code=Conflict,
          message="Insert offset \{index} out of UTF-16 bounds 0..\{cur_len}",
        )
      }
    }
    Format(root~, index~, length~, ..) | Delete(root~, index~, length~) => {
      let cur_len = doc.get_or_insert_text(root).length()
      guard index >= 0 &&
        length >= 0 &&
        index.to_int64() + length.to_int64() <= cur_len.to_int64() else {
        raise CrdtError(
          code=Conflict,
          message="Range [\{index}, +\{length}) out of UTF-16 bounds 0..\{cur_len}",
        )
      }
    }
  }
}

///|
fn CollabDoc::apply_batch_ops(
  self : CollabDoc,
  ops : Array[TextOp],
  origin? : Bytes,
) -> Bytes raise CrdtError {
  guard ops.length() <= self.budget.max_batch_steps else {
    raise CrdtError(code=LimitExceeded, message="Batch exceeds max_batch_steps")
  }
  // Pre-validate against the current document before mutating so a failed
  // step never leaves a partial batch committed.
  let virtual_lens : Map[String, Int32] = Map([])
  for op in ops {
    match op {
      Insert(root~, index~, text~) | InsertStyled(root~, index~, text~, ..) => {
        let cur = match virtual_lens.get(root) {
          Some(v) => v
          None => self.doc.get_or_insert_text(root).length()
        }
        guard index >= 0 && index <= cur else {
          raise CrdtError(
            code=Conflict,
            message="Insert offset \{index} out of UTF-16 bounds 0..\{cur}",
          )
        }
        virtual_lens[root] = cur + text.length()
      }
      Format(root~, index~, length~, ..) => {
        let cur = match virtual_lens.get(root) {
          Some(v) => v
          None => self.doc.get_or_insert_text(root).length()
        }
        guard index >= 0 &&
          length >= 0 &&
          index.to_int64() + length.to_int64() <= cur.to_int64() else {
          raise CrdtError(
            code=Conflict,
            message="Format range out of UTF-16 bounds",
          )
        }
      }
      Delete(root~, index~, length~) => {
        let cur = match virtual_lens.get(root) {
          Some(v) => v
          None => self.doc.get_or_insert_text(root).length()
        }
        guard index >= 0 &&
          length >= 0 &&
          index.to_int64() + length.to_int64() <= cur.to_int64() else {
          raise CrdtError(
            code=Conflict,
            message="Delete range out of UTF-16 bounds",
          )
        }
        virtual_lens[root] = cur - length
      }
    }
  }
  let _ = validate_op_bounds
  let update = self.doc.transact(
    tx => {
      for op in ops {
        match op {
          Insert(root~, index~, text~) =>
            self.doc.get_or_insert_text(root).insert(index, text)
          InsertStyled(root~, index~, text~, attrs~) =>
            self.doc
            .get_or_insert_text(root)
            .insert_with_attributes(index, text, attrs)
          Format(root~, index~, length~, attrs~) =>
            self.doc.get_or_insert_text(root).format(index, length, attrs)
          Delete(root~, index~, length~) =>
            self.doc.get_or_insert_text(root).remove_range(index, length)
        }
      }
      tx.encode_update_v1()
    },
    origin?,
  ) catch {
    _ =>
      raise CrdtError(
        code=Conflict,
        message="Failed to execute Yrs transaction",
      )
  }
  guard update.length() <= self.budget.max_frame_bytes else {
    raise CrdtError(
      code=LimitExceeded,
      message="Encoded transaction update exceeds max_frame_bytes",
    )
  }
  self.local_revision = self.local_revision + 1L
  update
}

///|
/// Creates and encodes a UTF-16 StickyIndex relative position as v1 bytes.
pub fn CollabDoc::encode_sticky_index(
  self : CollabDoc,
  root : String,
  utf16_offset : Int32,
  assoc~ : @yrs.Assoc = @yrs.Assoc::After,
) -> Bytes? {
  match self.doc.get_or_insert_text(root).sticky_index(utf16_offset, assoc~) {
    Some(idx) => Some(idx.encode_v1())
    None => None
  }
}

///|
/// Decodes a v1 StickyIndex and resolves its current UTF-16 offset in this doc.
pub fn CollabDoc::resolve_sticky_index(
  self : CollabDoc,
  encoded : Bytes,
) -> Int32? raise CrdtError {
  let idx = @yrs.StickyIndex::decode_v1(encoded) catch {
    _ =>
      raise CrdtError(code=Unsupported, message="Invalid v1 StickyIndex bytes")
  }
  match idx.get_offset(self.doc) {
    Some(off) => Some(off.index)
    None => None
  }
}

///|
/// Encodes the document's state vector using v1 binary format.
pub fn CollabDoc::encode_state_vector_v1(self : CollabDoc) -> Bytes {
  self.doc.state_vector().encode_v1()
}

///|
/// Encodes the full document state (or delta relative to `remote_sv_bytes`) as v1 update bytes.
/// Note: Yjs/Yrs v1 updates always carry the delete set so equal state vectors
/// still reconcile tombstones.
pub fn CollabDoc::encode_update_v1(
  self : CollabDoc,
  remote_sv_bytes? : Bytes,
) -> Bytes raise CrdtError {
  let bytes = match remote_sv_bytes {
    Some(sv_raw) => {
      let sv = @yrs.StateVector::decode_v1(sv_raw) catch {
        _ =>
          raise CrdtError(
            code=Unsupported,
            message="Invalid v1 state vector bytes",
          )
      }
      self.doc.encode_diff_v1(sv)
    }
    None => self.doc.encode_state_as_update_v1()
  }
  guard bytes.length() <= self.budget.max_frame_bytes else {
    raise CrdtError(
      code=LimitExceeded,
      message="Encoded state update exceeds max_frame_bytes",
    )
  }
  bytes
}

///|
/// Extracts the document's current delete set (tombstones) from its snapshot.
pub fn CollabDoc::delete_set(self : CollabDoc) -> @yrs.IdSet {
  self.doc.snapshot().delete_set()
}

///|
/// Computes delete-set differences against a remote v1 update/snapshot delete set,
/// even when both documents have identical state vectors.
pub fn CollabDoc::diff_delete_sets(
  self : CollabDoc,
  remote_ds_bytes : Bytes,
) -> DeleteDiffSummary raise CrdtError {
  let local_ds = self.delete_set()
  let remote_ds = @yrs.IdSet::decode_v1(remote_ds_bytes) catch {
    _ =>
      raise CrdtError(code=Unsupported, message="Invalid v1 delete set bytes")
  }
  let missing_from_remote = local_ds.diff(remote_ds)
  let missing_from_local = remote_ds.diff(local_ds)
  {
    local_deletions: local_ds.length(),
    remote_deletions: remote_ds.length(),
    missing_from_remote: missing_from_remote.length(),
    missing_from_local: missing_from_local.length(),
  }
}

///|
/// Encodes the document's delete set as v1 bytes for equality verification.
pub fn CollabDoc::encode_delete_set_v1(self : CollabDoc) -> Bytes {
  self.delete_set().encode_v1()
}

///|
/// Encodes a deletion-bearing v1 update for synchronization even when state
/// vectors match (empty structs section + full delete set).
pub fn CollabDoc::encode_delete_sync_v1(
  self : CollabDoc,
) -> Bytes raise CrdtError {
  let sv = self.doc.state_vector()
  let diff = self.doc.encode_diff_v1(sv)
  guard diff.length() <= self.budget.max_frame_bytes else {
    raise CrdtError(
      code=LimitExceeded,
      message="Encoded delete sync update exceeds max_frame_bytes",
    )
  }
  diff
}

///|
/// Checks whether two docs share the exact same state vector.
pub fn CollabDoc::has_equal_state_vector(
  self : CollabDoc,
  other : CollabDoc,
) -> Bool {
  self.doc.state_vector() == other.doc.state_vector()
}

///|
/// Applies a remote v1 update after validating frame and decoded-node budgets.
/// Invalid or oversized updates are rejected before mutating the document.
pub fn CollabDoc::apply_update_v1(
  self : CollabDoc,
  raw : Bytes,
) -> ApplySummary raise CrdtError {
  guard raw.length() <= self.budget.max_frame_bytes else {
    raise CrdtError(
      code=LimitExceeded,
      message="Incoming v1 update exceeds max_frame_bytes",
    )
  }
  let decoded = @yrs.Update::decode_v1(raw) catch {
    _ =>
      raise CrdtError(
        code=Unsupported,
        message="Malformed v1 CRDT update payload",
      )
  }
  let ins_ranges = decoded.insertions(include_deleted=true).ranges().length()
  let del_ranges = decoded.delete_set().ranges().length()
  let total_ranges = ins_ranges.to_int64() + del_ranges.to_int64()
  guard total_ranges <= self.budget.max_decoded_nodes.to_int64() else {
    raise CrdtError(
      code=LimitExceeded,
      message="Decoded CRDT update exceeds max_decoded_nodes",
    )
  }
  self.doc.apply_update(decoded) catch {
    _ =>
      raise CrdtError(code=Conflict, message="Failed to integrate CRDT update")
  }
  {
    applied_bytes: raw.length(),
    insertion_ranges: ins_ranges,
    deletion_ranges: del_ranges,
    has_pending_updates: self.doc.has_pending_updates(),
    pending_items: self.doc.pending_items(),
  }
}
