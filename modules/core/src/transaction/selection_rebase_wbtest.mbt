///|
/// Per-version edit transitions used to relocate stale `RSetSelection` anchors
/// across a verified lineage path without guessing coordinates.

///|
priv enum EditStep {
  Text(
    node_id~ : @base.NodeId,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev,
    edit~ : TextEdit,
  )
  Split(
    node_id~ : @base.NodeId,
    expected_rev~ : @base.NodeRev,
    left_new_rev~ : @base.NodeRev,
    new_node_id~ : @base.NodeId,
    new_node_rev~ : @base.NodeRev,
    offset~ : Int32,
  )
  Merge(
    keep_id~ : @base.NodeId,
    keep_rev~ : @base.NodeRev,
    drop_id~ : @base.NodeId,
    drop_rev~ : @base.NodeRev,
    merged_rev~ : @base.NodeRev,
    join_offset~ : Int32,
  )
  DeleteNode(node_id~ : @base.NodeId, expected_rev~ : @base.NodeRev)
  RevBump(
    node_id~ : @base.NodeId,
    expected_rev~ : @base.NodeRev,
    new_rev~ : @base.NodeRev,
  )
}

///|
fn stale_anchor_conflict(
  reason : String,
  node_id : @base.NodeId,
  expected_rev : @base.NodeRev?,
  actual_rev : @base.NodeRev?,
) -> @base.CoreError {
  @base.CandidateConflict(
    reason~,
    target=Some(node_id),
    expected_rev~,
    actual_rev~,
  )
}

///|
fn relocate_anchor_across_step(
  anchor : TextAnchor,
  step : EditStep,
) -> TextAnchor raise @base.CoreError {
  match step {
    Text(node_id~, expected_rev~, new_rev~, edit~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if anchor.captured_rev != expected_rev {
        raise stale_anchor_conflict(
          "stale selection anchor cannot be relocated: revision mismatch along lineage",
          node_id,
          Some(expected_rev),
          Some(anchor.captured_rev),
        )
      }
      let next = relocate_anchor(anchor, edit)
      { ..next, captured_rev: new_rev, }
    }
    Split(
      node_id~,
      expected_rev~,
      left_new_rev~,
      new_node_id~,
      new_node_rev~,
      offset~,
    ) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if anchor.captured_rev != expected_rev {
        raise stale_anchor_conflict(
          "stale selection anchor cannot be relocated: revision mismatch at split",
          node_id,
          Some(expected_rev),
          Some(anchor.captured_rev),
        )
      }
      let next = relocate_anchor(anchor, Split(node_id~, offset~, new_node_id~))
      let next_rev = if next.node_id == new_node_id {
        new_node_rev
      } else {
        left_new_rev
      }
      { ..next, captured_rev: next_rev, }
    }
    Merge(keep_id~, keep_rev~, drop_id~, drop_rev~, merged_rev~, join_offset~) =>
      if anchor.node_id == keep_id {
        if anchor.captured_rev != keep_rev {
          raise stale_anchor_conflict(
            "stale selection anchor cannot be relocated: revision mismatch at merge keep",
            keep_id,
            Some(keep_rev),
            Some(anchor.captured_rev),
          )
        }
        { ..anchor, captured_rev: merged_rev, }
      } else if anchor.node_id == drop_id {
        if anchor.captured_rev != drop_rev {
          raise stale_anchor_conflict(
            "stale selection anchor cannot be relocated: revision mismatch at merge drop",
            drop_id,
            Some(drop_rev),
            Some(anchor.captured_rev),
          )
        }
        let next = relocate_anchor(
          anchor,
          Merge(keep_id~, drop_id~, join_offset~),
        )
        { ..next, captured_rev: merged_rev, }
      } else {
        anchor
      }
    DeleteNode(node_id~, expected_rev~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if anchor.captured_rev != expected_rev {
        raise stale_anchor_conflict(
          "stale selection anchor cannot be relocated: revision mismatch at delete",
          node_id,
          Some(expected_rev),
          Some(anchor.captured_rev),
        )
      }
      relocate_anchor(anchor, DeleteNode(node_id~))
    }
    RevBump(node_id~, expected_rev~, new_rev~) => {
      if anchor.node_id != node_id {
        return anchor
      }
      if anchor.captured_rev != expected_rev {
        raise stale_anchor_conflict(
          "stale selection anchor cannot be relocated: revision mismatch at rev update",
          node_id,
          Some(expected_rev),
          Some(anchor.captured_rev),
        )
      }
      { ..anchor, captured_rev: new_rev, }
    }
  }
}

///|
/// Relocate a live snapshot `Selection` across a single `EditStep`, updating
/// offsets, target node IDs, and `captured_rev` on the same path used by
/// candidate lineage rebasing.
///
/// Deleting one endpoint of a `Range` collapses to a valid `Caret` on the
/// surviving endpoint; deleting the sole or both endpoints yields `Empty`.
fn relocate_selection_across_step(
  selection : Selection,
  step : EditStep,
) -> Selection raise @base.CoreError {
  match step {
    DeleteNode(node_id~, expected_rev~) =>
      match selection.kind {
        Empty => selection
        Caret(point) =>
          if point.node_id == node_id {
            if point.captured_rev != expected_rev {
              raise stale_anchor_conflict(
                "stale selection anchor cannot be relocated: revision mismatch at delete",
                node_id,
                Some(expected_rev),
                Some(point.captured_rev),
              )
            }
            Selection::empty()
          } else {
            selection
          }
        Range(anchor, focus) => {
          let anchor_del = anchor.node_id == node_id
          let focus_del = focus.node_id == node_id
          if anchor_del && anchor.captured_rev != expected_rev {
            raise stale_anchor_conflict(
              "stale selection anchor cannot be relocated: revision mismatch at delete",
              node_id,
              Some(expected_rev),
              Some(anchor.captured_rev),
            )
          }
          if focus_del && focus.captured_rev != expected_rev {
            raise stale_anchor_conflict(
              "stale selection anchor cannot be relocated: revision mismatch at delete",
              node_id,
              Some(expected_rev),
              Some(focus.captured_rev),
            )
          }
          match (anchor_del, focus_del) {
            (true, true) => Selection::empty()
            (true, false) => Selection::caret(focus)
            (false, true) => Selection::caret(anchor)
            (false, false) => selection
          }
        }
      }
    _ =>
      match selection.kind {
        Empty => selection
        Caret(point) =>
          Selection::caret(relocate_anchor_across_step(point, step))
        Range(anchor, focus) =>
          Selection::range(
            anchor=relocate_anchor_across_step(anchor, step),
            focus=relocate_anchor_across_step(focus, step),
          )
      }
  }
}

///|
fn collect_lineage_path(
  lineage : VersionLineage,
  base_version : @base.VersionId,
  head_version : @base.VersionId,
) -> Array[@base.VersionId] raise @base.CoreError {
  if base_version == head_version {
    return []
  }
  let reversed : Array[@base.VersionId] = []
  let mut cur = head_version
  let max_steps = lineage.known_count()
  for _ in 0..<=max_steps {
    reversed.push(cur)
    match lineage.parent_of(cur) {
      None =>
        raise @base.CandidateConflict(
          reason="stale selection anchor cannot be relocated: broken lineage path",
          target=None,
          expected_rev=None,
          actual_rev=None,
        )
      Some(parent) => {
        if parent == base_version {
          let forward : Array[@base.VersionId] = Array(
            capacity=reversed.length(),
          )
          let mut i = reversed.length() - 1
          while i >= 0 {
            forward.push(reversed[i])
            i -= 1
          }
          return forward
        }
        cur = parent
      }
    }
  }
  raise @base.CandidateConflict(
    reason="stale selection anchor cannot be relocated: lineage cycle detected",
    target=None,
    expected_rev=None,
    actual_rev=None,
  )
}

///|
fn relocate_anchor_along_lineage(
  anchor : TextAnchor,
  staged_blocks : @sequence.PersistentSeq[TextBlock],
  base_version : @base.VersionId,
  head_version : @base.VersionId,
  lineage : VersionLineage,
  commit_edits : @sequence.Hamt[FixedArray[EditStep]],
  cached_path : Ref[Array[@base.VersionId]?],
) -> TextAnchor raise @base.CoreError {
  if base_version == head_version {
    validate_anchor_rev_in_seq(staged_blocks, anchor)
    return anchor
  }
  match staged_blocks.get_by_id(anchor.node_id) {
    Some(entry) =>
      if entry.rev == anchor.captured_rev {
        validate_anchor_rev_in_seq(staged_blocks, anchor)
        return anchor
      }
    None => ()
  }
  let path = match cached_path.val {
    Some(p) => p
    None => {
      let p = collect_lineage_path(lineage, base_version, head_version)
      cached_path.val = Some(p)
      p
    }
  }
  let mut cur = anchor
  for vid in path {
    let steps = match commit_edits.get(vid.value()) {
      Some(s) => s
      None =>
        raise stale_anchor_conflict(
          "stale selection anchor cannot be relocated: missing edit history",
          cur.node_id,
          Some(cur.captured_rev),
          None,
        )
    }
    for step in steps {
      cur = relocate_anchor_across_step(cur, step)
    }
  }
  validate_anchor_rev_in_seq(staged_blocks, cur)
  cur
}

///|
fn relocate_selection_for_candidate(
  selection : Selection,
  staged_blocks : @sequence.PersistentSeq[TextBlock],
  base_version : @base.VersionId,
  head_version : @base.VersionId,
  lineage : VersionLineage,
  commit_edits : @sequence.Hamt[FixedArray[EditStep]],
) -> Selection raise @base.CoreError {
  let cached_path : Ref[Array[@base.VersionId]?] = Ref(None)
  match selection.kind {
    Empty => Selection::empty()
    Caret(point) =>
      Selection::caret(
        relocate_anchor_along_lineage(
          point, staged_blocks, base_version, head_version, lineage, commit_edits,
          cached_path,
        ),
      )
    Range(anchor, focus) =>
      Selection::range(
        anchor=relocate_anchor_along_lineage(
          anchor, staged_blocks, base_version, head_version, lineage, commit_edits,
          cached_path,
        ),
        focus=relocate_anchor_along_lineage(
          focus, staged_blocks, base_version, head_version, lineage, commit_edits,
          cached_path,
        ),
      )
  }
}

///|
fn append_resource_id(
  existing : FixedArray[@base.ResourceId],
  id : @base.ResourceId,
) -> FixedArray[@base.ResourceId] {
  let len = existing.length()
  let out = FixedArray::make(len + 1, id)
  for i in 0..<len {
    out[i] = existing[i]
  }
  out
}

///|
fn concat_resource_ids(
  a : FixedArray[@base.ResourceId],
  b : FixedArray[@base.ResourceId],
) -> FixedArray[@base.ResourceId] {
  let a_len = a.length()
  let b_len = b.length()
  if a_len == 0 {
    return b
  }
  if b_len == 0 {
    return a
  }
  let out = FixedArray::make(a_len + b_len, a[0])
  for i in 1..<a_len {
    out[i] = a[i]
  }
  for i in 0..<b_len {
    out[a_len + i] = b[i]
  }
  out
}

///|
fn remove_resource_id_at(
  existing : FixedArray[@base.ResourceId],
  remove_index : Int32,
) -> FixedArray[@base.ResourceId] {
  let len = existing.length()
  if len <= 1 {
    return []
  }
  let fill = if remove_index == 0 { existing[1] } else { existing[0] }
  let out = FixedArray::make(len - 1, fill)
  let mut w = 0
  for i in 0..<len {
    if i != remove_index {
      out[w] = existing[i]
      w += 1
    }
  }
  out
}
