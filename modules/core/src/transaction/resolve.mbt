///|
/// Boundary operation resolution converting coordinate-based `UserOp` values
/// into pure identity-addressed `ResolvedIdentityOp` records.

///|
fn require_live_block(
  blocks : @sequence.PersistentSeq[TextBlock],
  node_id : @base.NodeId,
) -> (Int, @sequence.SeqEntry[TextBlock]) raise @base.CoreError {
  let rank = match blocks.locate_by_id(node_id) {
    Some(r) => r
    None =>
      raise @base.InvalidTarget(
        reason="target node \{node_id.to_string()} does not exist",
      )
  }
  let entry = match blocks.get_by_rank(rank) {
    Some(e) => e
    None =>
      raise @base.InvalidTarget(
        reason="target node \{node_id.to_string()} could not be loaded",
      )
  }
  (rank, entry)
}

///|
fn resolve_user_op(
  staged : StagedState,
  op : UserOp,
  allocator : IdentityAllocator,
) -> ResolvedIdentityOp raise @base.CoreError {
  match op {
    InsertText(node_id~, offset~, text~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      let new_rev = if text.length() == 0 {
        entry.rev
      } else {
        allocator.alloc_node_rev()
      }
      RInsertText(node_id~, offset~, text~, expected_rev=entry.rev, new_rev~)
    }
    DeleteText(node_id~, offset~, length~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      let new_rev = if length == 0 {
        entry.rev
      } else {
        allocator.alloc_node_rev()
      }
      RDeleteText(node_id~, offset~, length~, expected_rev=entry.rev, new_rev~)
    }
    ReplaceText(node_id~, offset~, length~, text~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      let new_rev = if length == 0 && text.length() == 0 {
        entry.rev
      } else {
        allocator.alloc_node_rev()
      }
      RReplaceText(
        node_id~,
        offset~,
        length~,
        text~,
        expected_rev=entry.rev,
        new_rev~,
      )
    }
    InsertBlockAt(rank~, text~) => {
      let len = staged.blocks.length()
      if rank < 0 || rank > len {
        raise @base.OutOfBounds(index=rank, len~)
      }
      let anchor = if rank == 0 {
        DocStart
      } else if rank == len {
        DocEnd
      } else {
        let entry = staged.blocks.get_by_rank(rank).unwrap()
        staged.record_precondition(entry.id, entry.rev)
        BeforeNode(entry.id)
      }
      let new_node_id = allocator.alloc_node_id()
      let new_node_rev = allocator.alloc_node_rev()
      RInsertBlock(anchor~, new_node_id~, new_node_rev~, text~)
    }
    InsertBlockAfter(after_node_id~, text~) => {
      let anchor = match after_node_id {
        None => DocStart
        Some(aid) => {
          let (_, entry) = require_live_block(staged.blocks, aid)
          staged.record_precondition(aid, entry.rev)
          AfterNode(aid)
        }
      }
      let new_node_id = allocator.alloc_node_id()
      let new_node_rev = allocator.alloc_node_rev()
      RInsertBlock(anchor~, new_node_id~, new_node_rev~, text~)
    }
    DeleteBlock(node_id~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      RDeleteNodes(targets=NodeExpectList::from_array([{ node_id, rev: entry.rev }]))
    }
    DeleteRange(start_rank~, count~) => {
      let len = staged.blocks.length()
      if count < 0 || start_rank < 0 || start_rank > len || count > len - start_rank {
        raise @base.OutOfBounds(index=start_rank, len~)
      }
      let targets : Array[NodeExpect] = Array(capacity=count)
      for i in 0..<count {
        let entry = staged.blocks.get_by_rank(start_rank + i).unwrap()
        staged.record_precondition(entry.id, entry.rev)
        targets.push({ node_id: entry.id, rev: entry.rev })
      }
      RDeleteNodes(targets=NodeExpectList::from_array(targets))
    }
    MoveRange(start_rank~, count~, dest_rank~) => {
      let len = staged.blocks.length()
      if count < 0 || start_rank < 0 || start_rank > len || count > len - start_rank {
        raise @base.OutOfBounds(index=start_rank, len~)
      }
      let rem_len = len - count
      if dest_rank < 0 || dest_rank > rem_len {
        raise @base.OutOfBounds(index=dest_rank, len=rem_len)
      }
      if count == 0 {
        return RMoveNodes(targets=NodeExpectList::empty(), dest=DocStart)
      }
      let targets : Array[NodeExpect] = Array(capacity=count)
      for i in 0..<count {
        let entry = staged.blocks.get_by_rank(start_rank + i).unwrap()
        staged.record_precondition(entry.id, entry.rev)
        targets.push({ node_id: entry.id, rev: entry.rev })
      }
      let dest = if dest_rank == 0 {
        DocStart
      } else if dest_rank == rem_len {
        DocEnd
      } else {
        let orig_idx = if dest_rank < start_rank {
          dest_rank
        } else {
          dest_rank + count
        }
        let anchor_entry = staged.blocks.get_by_rank(orig_idx).unwrap()
        staged.record_precondition(anchor_entry.id, anchor_entry.rev)
        BeforeNode(anchor_entry.id)
      }
      RMoveNodes(targets=NodeExpectList::from_array(targets), dest~)
    }
    SplitBlock(node_id~, offset~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      let left_new_rev = allocator.alloc_node_rev()
      let new_node_id = allocator.alloc_node_id()
      let new_node_rev = allocator.alloc_node_rev()
      RSplitBlock(
        node_id~,
        offset~,
        expected_rev=entry.rev,
        left_new_rev~,
        new_node_id~,
        new_node_rev~,
      )
    }
    MergeWithNext(node_id~) => {
      let (rank, keep_entry) = require_live_block(staged.blocks, node_id)
      let next_entry = match staged.blocks.get_by_rank(rank + 1) {
        Some(e) => e
        None =>
          raise @base.InvalidTarget(
            reason="cannot merge last block: no next block",
          )
      }
      staged.record_precondition(keep_entry.id, keep_entry.rev)
      staged.record_precondition(next_entry.id, next_entry.rev)
      let merged_rev = allocator.alloc_node_rev()
      RMergePair(
        keep_id=keep_entry.id,
        drop_id=next_entry.id,
        keep_rev=keep_entry.rev,
        drop_rev=next_entry.rev,
        merged_rev~,
      )
    }
    CopyBlock(node_id~, after_node_id~) => {
      let (_, src_entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(src_entry.id, src_entry.rev)
      let anchor = match after_node_id {
        None => DocStart
        Some(aid) => {
          let (_, a_entry) = require_live_block(staged.blocks, aid)
          staged.record_precondition(aid, a_entry.rev)
          AfterNode(aid)
        }
      }
      let new_node_id = allocator.alloc_node_id()
      let new_node_rev = allocator.alloc_node_rev()
      RCopyBlock(
        src_id=src_entry.id,
        src_rev=src_entry.rev,
        anchor~,
        new_node_id~,
        new_node_rev~,
      )
    }
    AttachResource(node_id~, resource~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      allocator.observe_resource_id(resource.id())
      let new_rev = allocator.alloc_node_rev()
      RAttachResource(
        node_id~,
        expected_rev=entry.rev,
        new_rev~,
        resource~,
      )
    }
    DetachResource(node_id~, resource_id~) => {
      let (_, entry) = require_live_block(staged.blocks, node_id)
      staged.record_precondition(node_id, entry.rev)
      let new_rev = allocator.alloc_node_rev()
      RDetachResource(
        node_id~,
        expected_rev=entry.rev,
        new_rev~,
        resource_id~,
      )
    }
    SetSelection(selection~) => RSetSelection(selection~)
  }
}

///|
/// Resolve boundary `UserOp`s against `snapshot` into pure identity ops.
///
/// Uses `allocator` to assign branch-independent IDs and revisions.
pub fn resolve_ops(
  snapshot : Snapshot,
  user_ops : Array[UserOp],
  allocator~ : IdentityAllocator,
) -> Array[ResolvedIdentityOp] raise @base.CoreError {
  let staged = StagedState::from_snapshot(snapshot)
  for op in user_ops {
    let resolved = resolve_user_op(staged, op, allocator)
    apply_resolved_op(staged, resolved, None)
    staged.resolved_ops.push(resolved)
  }
  staged.resolved_ops
}
