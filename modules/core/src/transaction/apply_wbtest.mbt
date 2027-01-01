///|
/// Shared staging execution engine for `resolve_ops`, `commit_batch`,
/// `submit_candidate`, and `replay_from_snapshot`.

///|
priv struct StagedState {
  mut blocks : @sequence.PersistentSeq[TextBlock]
  mut resources : ResourceTable
  mut selection : Selection
  mut content_changed : Bool
  mut max_node_id : @base.NodeId
  mut max_node_rev : @base.NodeRev
  mut max_resource_id : @base.ResourceId
  mut total_block_resource_refs : Int32
  attached_resources : Array[@base.LogicalResourceRef]
  resolved_ops : Array[ResolvedIdentityOp]
  read_preconditions : Array[NodeExpect]
  edit_steps : Array[EditStep]
  mut seen_preconditions : @sequence.Hamt[Unit]
  mut created_in_stage : @sequence.Hamt[Unit]
}

///|
fn StagedState::from_snapshot(snapshot : Snapshot) -> StagedState {
  {
    blocks: snapshot.blocks,
    resources: snapshot.resources,
    selection: snapshot.selection,
    content_changed: false,
    max_node_id: snapshot.max_node_id,
    max_node_rev: snapshot.max_node_rev,
    max_resource_id: snapshot.max_resource_id,
    total_block_resource_refs: snapshot.total_block_resource_refs,
    attached_resources: [],
    resolved_ops: [],
    read_preconditions: [],
    edit_steps: [],
    seen_preconditions: @sequence.Hamt::empty(),
    created_in_stage: @sequence.Hamt::empty(),
  }
}

///|
fn StagedState::record_node_id(self : StagedState, id : @base.NodeId) -> Unit {
  if id > self.max_node_id {
    self.max_node_id = id
  }
}

///|
fn StagedState::record_node_rev(
  self : StagedState,
  rev : @base.NodeRev,
) -> Unit {
  if rev > self.max_node_rev {
    self.max_node_rev = rev
  }
}

///|
fn StagedState::record_resource_id(
  self : StagedState,
  id : @base.ResourceId,
) -> Unit {
  if id > self.max_resource_id {
    self.max_resource_id = id
  }
}

///|
fn StagedState::record_precondition(
  self : StagedState,
  node_id : @base.NodeId,
  rev : @base.NodeRev,
) -> Unit {
  let key = node_id.value()
  if !self.created_in_stage.contains(key) &&
    !self.seen_preconditions.contains(key) {
    self.seen_preconditions = self.seen_preconditions.set(key, ())
    self.read_preconditions.push({ node_id, rev, })
  }
}

///|
fn StagedState::record_and_apply_step(
  self : StagedState,
  step : EditStep,
) -> Unit raise @base.CoreError {
  self.selection = relocate_selection_across_step(self.selection, step)
  self.edit_steps.push(step)
}

///|
fn slice_text(s : String, start : Int32, end : Int32) -> String {
  if start >= end {
    ""
  } else {
    s.unsafe_substring(start~, end~)
  }
}

///|
fn check_staged_budget(
  staged : StagedState,
  budget_usage : @base.BudgetUsage,
  ops_count : Int32,
) -> Unit raise @base.CoreError {
  let weight = staged.blocks.total_weight()
  if weight < 0L || weight > (MAX_INT32 / 2).to_int64() {
    raise @base.BudgetExceeded(
      kind="bytes",
      actual=MAX_INT32,
      limit=budget_usage.budget().max_bytes(),
    )
  }
  let text_bytes = weight.to_int() * 2
  let res_bytes = staged.resources.total_bytes()
  if res_bytes < 0 || res_bytes > MAX_INT32 - text_bytes {
    raise @base.BudgetExceeded(
      kind="bytes",
      actual=MAX_INT32,
      limit=budget_usage.budget().max_bytes(),
    )
  }
  // `bytes` budget covers UTF-16 block text bytes plus active logical resource bytes.
  budget_usage.check_all(
    ops=ops_count,
    nodes=staged.blocks.length(),
    bytes=text_bytes + res_bytes,
    resources=staged.resources.active_count(),
  )
}

///|
fn require_entry_with_rev(
  blocks : @sequence.PersistentSeq[TextBlock],
  node_id : @base.NodeId,
  expected_rev : @base.NodeRev,
) -> (Int32, @sequence.SeqEntry[TextBlock]) raise @base.CoreError {
  let rank = match blocks.locate_by_id(node_id) {
    Some(r) => r
    None =>
      raise @base.CandidateConflict(
        reason="target node does not exist",
        target=Some(node_id),
        expected_rev=Some(expected_rev),
        actual_rev=None,
      )
  }
  let entry = match blocks.get_by_rank(rank) {
    Some(e) => e
    None =>
      raise @base.CandidateConflict(
        reason="target node could not be loaded",
        target=Some(node_id),
        expected_rev=Some(expected_rev),
        actual_rev=None,
      )
  }
  if entry.rev != expected_rev {
    raise @base.CandidateConflict(
      reason="target node revision mismatch",
      target=Some(node_id),
      expected_rev=Some(expected_rev),
      actual_rev=Some(entry.rev),
    )
  }
  (rank, entry)
}

///|
fn resolve_boundary_rank(
  blocks : @sequence.PersistentSeq[TextBlock],
  anchor : BoundaryAnchor,
) -> Int32 raise @base.CoreError {
  match anchor {
    DocStart => 0
    DocEnd => blocks.length()
    BeforeNode(id) =>
      match blocks.locate_by_id(id) {
        Some(r) => r
        None =>
          raise @base.CandidateConflict(
            reason="boundary anchor node does not exist",
            target=Some(id),
            expected_rev=None,
            actual_rev=None,
          )
      }
    AfterNode(id) =>
      match blocks.locate_by_id(id) {
        Some(r) => r + 1
        None =>
          raise @base.CandidateConflict(
            reason="boundary anchor node does not exist",
            target=Some(id),
            expected_rev=None,
            actual_rev=None,
          )
      }
  }
}

///|
fn check_unique_targets(
  targets : NodeExpectList,
) -> @sequence.Hamt[Unit] raise @base.CoreError {
  let mut seen : @sequence.Hamt[Unit] = @sequence.Hamt::empty()
  for t in targets.items {
    let key = t.node_id.value()
    if seen.contains(key) {
      raise @base.InvalidTarget(
        reason="duplicate target node \{t.node_id.to_string()} in operation",
      )
    }
    seen = seen.set(key, ())
  }
  seen
}

///|
fn check_distinct_new_node_id(
  blocks : @sequence.PersistentSeq[TextBlock],
  new_node_id : @base.NodeId,
) -> Unit raise @base.CoreError {
  match blocks.get_by_id(new_node_id) {
    Some(existing) =>
      raise @base.CandidateConflict(
        reason="new node id already exists in head",
        target=Some(new_node_id),
        expected_rev=None,
        actual_rev=Some(existing.rev),
      )
    None => ()
  }
}

///|
fn required_permission_for_resolved(
  op : ResolvedIdentityOp,
) -> @base.Permission {
  match op {
    RInsertText(..) | RDeleteText(..) | RReplaceText(..) =>
      @base.Permission::EditContent
    RInsertBlock(..)
    | RDeleteNodes(..)
    | RMoveNodes(..)
    | RSplitBlock(..)
    | RMergePair(..)
    | RCopyBlock(..) => @base.Permission::EditStructure
    RAttachResource(..) | RDetachResource(..) =>
      @base.Permission::ManageResources
    RSetSelection(..) => @base.Permission::Read
  }
}

///|
fn apply_resolved_op(
  staged : StagedState,
  op : ResolvedIdentityOp,
  permissions : @base.PermissionSet?,
) -> Unit raise @base.CoreError {
  match permissions {
    Some(perms) =>
      perms.require(
        required_permission_for_resolved(op),
        detail="operation denied by permission set",
      )
    None => ()
  }
  match op {
    RInsertText(node_id~, offset~, text~, expected_rev~, new_rev~) => {
      validate_utf16_text(text)
      let (_, entry) = require_entry_with_rev(
        staged.blocks,
        node_id,
        expected_rev,
      )
      let cur_text = entry.payload.text
      let len = cur_text.length()
      if offset < 0 || offset > len {
        raise @base.OutOfBounds(index=offset, len~)
      }
      require_utf16_boundary(cur_text, offset, context="insert text")
      if text.length() == 0 {
        return
      }
      let next_text = slice_text(cur_text, 0, offset) +
        text +
        slice_text(cur_text, offset, len)
      let next_payload = TextBlock::{
        text: next_text,
        resources: entry.payload.resources,
      }
      staged.blocks = staged.blocks.update_by_id(
        node_id,
        new_rev,
        next_text.length(),
        next_payload,
      )
      let edit = Insert(node_id~, offset~, length=text.length())
      staged.record_and_apply_step(
        Text(node_id~, expected_rev~, new_rev~, edit~),
      )
      staged.record_node_rev(new_rev)
      staged.content_changed = true
    }
    RDeleteText(node_id~, offset~, length~, expected_rev~, new_rev~) => {
      let (_, entry) = require_entry_with_rev(
        staged.blocks,
        node_id,
        expected_rev,
      )
      let cur_text = entry.payload.text
      let len = cur_text.length()
      if offset < 0 || length < 0 || offset > len || length > len - offset {
        raise @base.OutOfBounds(index=offset, len~)
      }
      require_utf16_boundary(cur_text, offset, context="delete text start")
      require_utf16_boundary(
        cur_text,
        offset + length,
        context="delete text end",
      )
      if length == 0 {
        return
      }
      let next_text = slice_text(cur_text, 0, offset) +
        slice_text(cur_text, offset + length, len)
      let next_payload = TextBlock::{
        text: next_text,
        resources: entry.payload.resources,
      }
      staged.blocks = staged.blocks.update_by_id(
        node_id,
        new_rev,
        next_text.length(),
        next_payload,
      )
      let edit = Delete(node_id~, offset~, length~)
      staged.record_and_apply_step(
        Text(node_id~, expected_rev~, new_rev~, edit~),
      )
      staged.record_node_rev(new_rev)
      staged.content_changed = true
    }
    RReplaceText(node_id~, offset~, length~, text~, expected_rev~, new_rev~) => {
      validate_utf16_text(text)
      let (_, entry) = require_entry_with_rev(
        staged.blocks,
        node_id,
        expected_rev,
      )
      let cur_text = entry.payload.text
      let len = cur_text.length()
      if offset < 0 || length < 0 || offset > len || length > len - offset {
        raise @base.OutOfBounds(index=offset, len~)
      }
      require_utf16_boundary(cur_text, offset, context="replace text start")
      require_utf16_boundary(
        cur_text,
        offset + length,
        context="replace text end",
      )
      if length == 0 && text.length() == 0 {
        return
      }
      let next_text = slice_text(cur_text, 0, offset) +
        text +
        slice_text(cur_text, offset + length, len)
      let next_payload = TextBlock::{
        text: next_text,
        resources: entry.payload.resources,
      }
      staged.blocks = staged.blocks.update_by_id(
        node_id,
        new_rev,
        next_text.length(),
        next_payload,
      )
      let edit = Replace(
        node_id~,
        offset~,
        deleted_len=length,
        inserted_len=text.length(),
      )
      staged.record_and_apply_step(
        Text(node_id~, expected_rev~, new_rev~, edit~),
      )
      staged.record_node_rev(new_rev)
      staged.content_changed = true
    }
    RInsertBlock(anchor~, new_node_id~, new_node_rev~, text~) => {
      validate_utf16_text(text)
      check_distinct_new_node_id(staged.blocks, new_node_id)
      let insert_rank = resolve_boundary_rank(staged.blocks, anchor)
      let entry = @sequence.SeqEntry::new(
        new_node_id,
        new_node_rev,
        text.length(),
        TextBlock::{ text, resources: [], },
      )
      staged.blocks = staged.blocks.insert_at(insert_rank, entry)
      staged.created_in_stage = staged.created_in_stage.set(
        new_node_id.value(),
        (),
      )
      staged.record_node_id(new_node_id)
      staged.record_node_rev(new_node_rev)
      staged.content_changed = true
    }
    RDeleteNodes(targets~) => {
      if targets.is_empty() {
        return
      }
      ignore(check_unique_targets(targets))
      let ranks : Array[(Int32, @base.NodeId)] = Array(
        capacity=targets.length(),
      )
      for t in targets.items {
        let (r, _) = require_entry_with_rev(staged.blocks, t.node_id, t.rev)
        ranks.push((r, t.node_id))
      }
      ranks.sort_by((a, b) => a.0 - b.0)
      let mut contiguous = true
      for i in 1..<ranks.length() {
        if ranks[i].0 != ranks[i - 1].0 + 1 {
          contiguous = false
          break
        }
      }
      let mut next_blocks = staged.blocks
      let removed : Array[@sequence.SeqEntry[TextBlock]] = []
      if contiguous {
        let (nb, del) = next_blocks.delete_range(ranks[0].0, ranks.length())
        next_blocks = nb
        for e in del {
          removed.push(e)
        }
      } else {
        let mut i = ranks.length() - 1
        while i >= 0 {
          let (nb, del) = next_blocks.delete_at(ranks[i].0)
          next_blocks = nb
          removed.push(del)
          i -= 1
        }
      }
      let mut next_res = staged.resources
      let mut released_refs = 0
      for entry in removed {
        for rid in entry.payload.resources {
          next_res = next_res.release(rid)
          released_refs += 1
        }
      }
      staged.blocks = next_blocks
      staged.resources = next_res
      staged.total_block_resource_refs -= released_refs
      for entry in removed {
        staged.record_and_apply_step(
          DeleteNode(node_id=entry.id, expected_rev=entry.rev),
        )
      }
      staged.content_changed = true
    }
    RMoveNodes(targets~, dest~) => {
      if targets.is_empty() {
        return
      }
      let target_set = check_unique_targets(targets)
      match dest {
        BeforeNode(id) | AfterNode(id) =>
          if target_set.contains(id.value()) {
            raise @base.InvalidTarget(
              reason="move destination anchor cannot reference a moved node",
            )
          }
        _ => ()
      }
      let orig_ranks : Array[(Int32, Int32)] = Array(capacity=targets.length())
      for i in 0..<targets.length() {
        let t = targets[i]
        let (r, _) = require_entry_with_rev(staged.blocks, t.node_id, t.rev)
        orig_ranks.push((r, i))
      }
      let sorted_ranks : Array[Int32] = Array(capacity=orig_ranks.length())
      for pair in orig_ranks {
        sorted_ranks.push(pair.0)
      }
      sorted_ranks.sort_by((a, b) => a - b)
      let mut ordered_as_contiguous = true
      for i in 1..<orig_ranks.length() {
        if orig_ranks[i].0 != orig_ranks[i - 1].0 + 1 {
          ordered_as_contiguous = false
          break
        }
      }
      let total_len = staged.blocks.length()
      let raw_dest_rank = resolve_boundary_rank(staged.blocks, dest)
      let mut targets_before_dest = 0
      for r in sorted_ranks {
        if r < raw_dest_rank {
          targets_before_dest += 1
        }
      }
      let post_dest = match dest {
        DocStart => 0
        DocEnd => total_len - targets.length()
        BeforeNode(_) | AfterNode(_) => raw_dest_rank - targets_before_dest
      }
      if ordered_as_contiguous {
        let start_rank = orig_ranks[0].0
        if start_rank == post_dest {
          return
        }
        staged.blocks = staged.blocks.move_range(
          start_rank,
          targets.length(),
          post_dest,
        )
        staged.content_changed = true
      } else {
        // Non-contiguous rebase fallback: remove targets in descending rank order,
        // index them in a HAMT, then re-insert in original target order in O(k log k).
        let mut next_blocks = staged.blocks
        let mut removed_by_id : @sequence.Hamt[@sequence.SeqEntry[TextBlock]] = @sequence.Hamt::empty()
        let mut i = sorted_ranks.length() - 1
        while i >= 0 {
          let (nb, entry) = next_blocks.delete_at(sorted_ranks[i])
          next_blocks = nb
          removed_by_id = removed_by_id.set(entry.id.value(), entry)
          i -= 1
        }
        let insert_at = resolve_boundary_rank(next_blocks, dest)
        for j in 0..<targets.length() {
          let target = targets[j]
          match removed_by_id.get(target.node_id.value()) {
            Some(entry) =>
              next_blocks = next_blocks.insert_at(insert_at + j, entry)
            None =>
              raise @base.CandidateConflict(
                reason="moved target node disappeared during non-contiguous move",
                target=Some(target.node_id),
                expected_rev=Some(target.rev),
                actual_rev=None,
              )
          }
        }
        staged.blocks = next_blocks
        staged.content_changed = true
      }
    }
    RSplitBlock(
      node_id~,
      offset~,
      expected_rev~,
      left_new_rev~,
      new_node_id~,
      new_node_rev~,
    ) => {
      check_distinct_new_node_id(staged.blocks, new_node_id)
      let (rank, entry) = require_entry_with_rev(
        staged.blocks,
        node_id,
        expected_rev,
      )
      let cur_text = entry.payload.text
      let len = cur_text.length()
      if offset < 0 || offset > len {
        raise @base.OutOfBounds(index=offset, len~)
      }
      require_utf16_boundary(cur_text, offset, context="split block")
      let left_text = slice_text(cur_text, 0, offset)
      let right_text = slice_text(cur_text, offset, len)
      let left_payload = TextBlock::{
        text: left_text,
        resources: entry.payload.resources,
      }
      let next_blocks = staged.blocks.update_by_id(
        node_id,
        left_new_rev,
        left_text.length(),
        left_payload,
      )
      let right_entry = @sequence.SeqEntry::new(
        new_node_id,
        new_node_rev,
        right_text.length(),
        TextBlock::{ text: right_text, resources: [], },
      )
      staged.blocks = next_blocks.insert_at(rank + 1, right_entry)
      staged.created_in_stage = staged.created_in_stage.set(
        new_node_id.value(),
        (),
      )
      staged.record_node_rev(left_new_rev)
      staged.record_node_id(new_node_id)
      staged.record_node_rev(new_node_rev)
      staged.record_and_apply_step(
        Split(
          node_id~,
          expected_rev~,
          left_new_rev~,
          new_node_id~,
          new_node_rev~,
          offset~,
        ),
      )
      staged.content_changed = true
    }
    RMergePair(keep_id~, drop_id~, keep_rev~, drop_rev~, merged_rev~) => {
      if keep_id == drop_id {
        raise @base.InvalidTarget(reason="cannot merge a block with itself")
      }
      let (keep_rank, keep_entry) = require_entry_with_rev(
        staged.blocks,
        keep_id,
        keep_rev,
      )
      let (drop_rank, drop_entry) = require_entry_with_rev(
        staged.blocks,
        drop_id,
        drop_rev,
      )
      if drop_rank != keep_rank + 1 {
        raise @base.CandidateConflict(
          reason="merge pair is no longer adjacent",
          target=Some(drop_id),
          expected_rev=Some(drop_rev),
          actual_rev=Some(drop_entry.rev),
        )
      }
      let join_offset = keep_entry.payload.text.length()
      let merged_text = keep_entry.payload.text + drop_entry.payload.text
      let merged_resources = concat_resource_ids(
        keep_entry.payload.resources,
        drop_entry.payload.resources,
      )
      let merged_payload = TextBlock::{
        text: merged_text,
        resources: merged_resources,
      }
      let updated = staged.blocks.update_by_id(
        keep_id,
        merged_rev,
        merged_text.length(),
        merged_payload,
      )
      let (after_del, _) = updated.delete_at(drop_rank)
      staged.blocks = after_del
      staged.record_node_rev(merged_rev)
      staged.record_and_apply_step(
        Merge(
          keep_id~,
          keep_rev~,
          drop_id~,
          drop_rev~,
          merged_rev~,
          join_offset~,
        ),
      )
      staged.content_changed = true
    }
    RCopyBlock(src_id~, src_rev~, anchor~, new_node_id~, new_node_rev~) => {
      check_distinct_new_node_id(staged.blocks, new_node_id)
      let (_, src) = require_entry_with_rev(staged.blocks, src_id, src_rev)
      let insert_rank = resolve_boundary_rank(staged.blocks, anchor)
      let mut next_res = staged.resources
      for rid in src.payload.resources {
        next_res = next_res.retain_existing(rid)
      }
      let copy_entry = @sequence.SeqEntry::new(
        new_node_id,
        new_node_rev,
        src.payload.text.length(),
        TextBlock::{ text: src.payload.text, resources: src.payload.resources, },
      )
      staged.blocks = staged.blocks.insert_at(insert_rank, copy_entry)
      staged.resources = next_res
      staged.total_block_resource_refs += src.payload.resources.length()
      staged.created_in_stage = staged.created_in_stage.set(
        new_node_id.value(),
        (),
      )
      staged.record_node_id(new_node_id)
      staged.record_node_rev(new_node_rev)
      staged.content_changed = true
    }
    RAttachResource(node_id~, expected_rev~, new_rev~, resource~) => {
      let (_, entry) = require_entry_with_rev(
        staged.blocks,
        node_id,
        expected_rev,
      )
      let next_res = staged.resources.retain(resource)
      let next_ids = append_resource_id(entry.payload.resources, resource.id())
      let next_payload = TextBlock::{
        text: entry.payload.text,
        resources: next_ids,
      }
      staged.blocks = staged.blocks.update_by_id(
        node_id,
        new_rev,
        entry.weight,
        next_payload,
      )
      staged.resources = next_res
      staged.total_block_resource_refs += 1
      staged.record_node_rev(new_rev)
      staged.record_resource_id(resource.id())
      staged.attached_resources.push(resource)
      staged.record_and_apply_step(RevBump(node_id~, expected_rev~, new_rev~))
      staged.content_changed = true
    }
    RDetachResource(node_id~, expected_rev~, new_rev~, resource_id~) => {
      let (_, entry) = require_entry_with_rev(
        staged.blocks,
        node_id,
        expected_rev,
      )
      let mut found = -1
      for i in 0..<entry.payload.resources.length() {
        if entry.payload.resources[i] == resource_id {
          found = i
          break
        }
      }
      if found < 0 {
        raise @base.ResourceViolation(
          reason="resource is not attached to target block",
          resource=Some(resource_id),
        )
      }
      let next_res = staged.resources.release(resource_id)
      let next_ids = remove_resource_id_at(entry.payload.resources, found)
      let next_payload = TextBlock::{
        text: entry.payload.text,
        resources: next_ids,
      }
      staged.blocks = staged.blocks.update_by_id(
        node_id,
        new_rev,
        entry.weight,
        next_payload,
      )
      staged.resources = next_res
      staged.total_block_resource_refs -= 1
      staged.record_node_rev(new_rev)
      staged.record_and_apply_step(RevBump(node_id~, expected_rev~, new_rev~))
      staged.content_changed = true
    }
    RSetSelection(selection~) => {
      validate_selection_rev_in_seq(staged.blocks, selection)
      staged.selection = selection
    }
  }
}
