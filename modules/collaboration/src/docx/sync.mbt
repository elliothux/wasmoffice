///|
/// Replication delta encoding/merging, deterministic causal replay of structural
/// DOCX ops, and normalized snapshot projection for convergence verification.

///|
/// Self-contained delta exchanged between `DocxCollabDoc` replicas.
pub(all) struct DocxReplicaDelta {
  generation : String
  yrs_update : Bytes
  ops : Array[DocxReplicaOp]
}

///|
/// Normalized snapshot used to verify deterministic multi-replica convergence.
#derive(Eq, Debug)
pub(all) struct DocxNormalizedSnapshot {
  stories : Array[(String, String, Array[String])]
  para_aliases : Array[(String, String)]
  comment_states : Array[(String, Bool, Bool, Bool, Array[String])]
  revision_states : Array[(String, String, ReviewKind, Bool, String?)]
  blocking_conflicts : Int32
  can_save : Bool
}

///|
fn replica_op_id(op : DocxReplicaOp) -> @crdt.OpId {
  match op {
    SplitParaOp(op_id~, ..) => op_id
    MergeParaOp(op_id~, ..) => op_id
    RegisterTableOp(op_id~, ..) => op_id
    RegisterEmbedOp(op_id~, ..) => op_id
    DeleteContainerOp(op_id~, ..) => op_id
    ContainerPeerWriteOp(op_id~, ..) => op_id
    FormatAttrOp(op~) => op.op_id
    CreateCommentOp(op_id~, ..) => op_id
    ReplyCommentOp(op_id~, ..) => op_id
    ResolveCommentOp(op_id~, ..) => op_id
    CreateRevisionOp(op_id~, ..) => op_id
    DecideRevisionOp(op_id~, ..) => op_id
  }
}

///|
fn replica_op_lamport(op : DocxReplicaOp) -> UInt64 {
  match op {
    SplitParaOp(lamport~, ..) => lamport
    MergeParaOp(lamport~, ..) => lamport
    RegisterTableOp(lamport~, ..) => lamport
    RegisterEmbedOp(lamport~, ..) => lamport
    DeleteContainerOp(lamport~, ..) => lamport
    ContainerPeerWriteOp(lamport~, ..) => lamport
    FormatAttrOp(op~) => op.lamport
    CreateCommentOp(lamport~, ..) => lamport
    ReplyCommentOp(lamport~, ..) => lamport
    ResolveCommentOp(lamport~, ..) => lamport
    CreateRevisionOp(lamport~, ..) => lamport
    DecideRevisionOp(lamport~, ..) => lamport
  }
}

///|
fn replica_op_preds(op : DocxReplicaOp) -> Array[@crdt.OpId] {
  match op {
    SplitParaOp(preds~, ..) => preds
    MergeParaOp(preds~, ..) => preds
    RegisterTableOp(preds~, ..) => preds
    RegisterEmbedOp(preds~, ..) => preds
    DeleteContainerOp(preds~, ..) => preds
    ContainerPeerWriteOp(preds~, ..) => preds
    FormatAttrOp(op~) => op.preds
    CreateCommentOp(preds~, ..) => preds
    ReplyCommentOp(preds~, ..) => preds
    ResolveCommentOp(preds~, ..) => preds
    CreateRevisionOp(preds~, ..) => preds
    DecideRevisionOp(preds~, ..) => preds
  }
}

///|
fn op_causally_precedes(
  all_ops : Map[String, DocxReplicaOp],
  target_key : String,
  from_preds : Array[@crdt.OpId],
) -> Bool {
  let visited : Map[String, Bool] = Map([])
  let stack = from_preds.copy()
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    let k = cur.key()
    if k == target_key {
      return true
    }
    if visited.contains(k) {
      continue
    }
    visited[k] = true
    match all_ops.get(k) {
      Some(prev) =>
        for p in replica_op_preds(prev) {
          stack.push(p)
        }
      None => ()
    }
  }
  false
}

///|
/// Applies a single structural/review/format op idempotently onto local state.
fn DocxCollabDoc::apply_structural_op(
  self : DocxCollabDoc,
  op : DocxReplicaOp,
) -> Unit {
  match op {
    SplitParaOp(
      op_id=_,
      lamport=_,
      preds=_,
      story_id~,
      parent_para_id~,
      new_para_id~,
      props~,
    ) => {
      let s = match self.stories.get(story_id) {
        Some(st) if st.opened => st
        _ => return
      }
      if !s.para_props.contains(new_para_id) {
        s.para_props[new_para_id] = props
        self.para_to_story[new_para_id] = story_id
        // Insert immediately after parent_para_id if found, else append.
        let mut inserted = false
        for i in 0..<s.para_order.length() {
          if s.para_order[i] == parent_para_id {
            s.para_order.insert(i + 1, new_para_id)
            inserted = true
            break
          }
        }
        if !inserted {
          s.para_order.push(new_para_id)
        }
      }
    }
    MergeParaOp(
      op_id~,
      lamport=_,
      preds=_,
      story_id~,
      left_para_id~,
      right_para_id~,
      keep_left_props~,
    ) => {
      let s = match self.stories.get(story_id) {
        Some(st) if st.opened => st
        _ => return
      }
      let kept = if keep_left_props {
        s.para_props.get(left_para_id).unwrap_or(ParagraphProps::default())
      } else {
        s.para_props.get(right_para_id).unwrap_or(ParagraphProps::default())
      }
      s.para_props[left_para_id] = kept
      self.para_aliases[right_para_id] = {
        merged_para_id: right_para_id,
        surviving_para_id: left_para_id,
        story_id,
        kept_props_from: if keep_left_props {
          left_para_id
        } else {
          right_para_id
        },
        op_id,
        safe_to_gc: false,
      }
      s.deleted_paras[right_para_id] = true
      let next_order : Array[String] = []
      for pid in s.para_order {
        if pid != right_para_id {
          next_order.push(pid)
        }
      }
      s.para_order.clear()
      for pid in next_order {
        s.para_order.push(pid)
      }
    }
    RegisterTableOp(op_id=_, lamport=_, preds=_, story_id~, table_id~, rows~) => {
      let s = match self.stories.get(story_id) {
        Some(st) if st.opened => st
        _ => return
      }
      if !s.slots.contains(table_id) {
        s.slots[table_id] = {
          slot_id: table_id,
          story_id,
          kind: Table(rows~),
          deleted: false,
        }
        self.slot_to_story[table_id] = story_id
      }
      for row in rows {
        for cell_id in row.cell_ids {
          if !self.stories.contains(cell_id) {
            self.register_story_internal(
              cell_id,
              TableCell(table_id~, row_id=row.row_id, cell_id~),
              "\{cell_id}:p0",
              ParagraphProps::default(),
              opened=true,
              original_payload=None,
            )
          }
        }
      }
    }
    RegisterEmbedOp(
      op_id=_,
      lamport=_,
      preds=_,
      story_id~,
      slot_id~,
      embed_kind~,
      payload_ref~,
      locked~,
    ) => {
      let s = match self.stories.get(story_id) {
        Some(st) if st.opened => st
        _ => return
      }
      if !s.slots.contains(slot_id) {
        s.slots[slot_id] = {
          slot_id,
          story_id,
          kind: InlineEmbed(embed_kind~, payload_ref~, locked~),
          deleted: false,
        }
        self.slot_to_story[slot_id] = story_id
      }
    }
    DeleteContainerOp(op_id=_, lamport=_, preds=_, story_id~, container_id~) => {
      let s = match self.stories.get(story_id) {
        Some(st) if st.opened => st
        _ => return
      }
      match s.slots.get(container_id) {
        Some(slot) => slot.deleted = true
        None => ()
      }
      s.deleted_paras[container_id] = true
      match s.deleted_container_peer_writes.get(container_id) {
        Some(peer_writes) if !peer_writes.is_empty() => {
          let preserved = peer_writes.join(" | ")
          let _ = self.push_conflict(
            DeletedContainerPeerWrite,
            story_id,
            container_id,
            "Container deleted while peer concurrently wrote inside; peer content preserved",
            preserved_peer_content=Some(preserved),
            blocking_save=false,
          )
        }
        _ => ()
      }
    }
    ContainerPeerWriteOp(
      op_id=_,
      lamport=_,
      preds=_,
      story_id~,
      container_id~,
      content~,
    ) => {
      let s = match self.stories.get(story_id) {
        Some(st) if st.opened => st
        _ => return
      }
      match s.deleted_container_peer_writes.get(container_id) {
        Some(list) => list.push(content)
        None => s.deleted_container_peer_writes[container_id] = [content]
      }
      let was_deleted = s.deleted_paras.get(container_id) == Some(true) ||
        (match s.slots.get(container_id) {
          Some(slot) => slot.deleted
          None => false
        })
      if was_deleted {
        let _ = self.push_conflict(
          DeletedContainerPeerWrite,
          story_id,
          container_id,
          "Peer wrote inside deleted container; content preserved in branch",
          preserved_peer_content=Some(content),
          blocking_save=false,
        )
      }
    }
    FormatAttrOp(op=fop) => self.apply_format_op(fop)
    CreateCommentOp(
      op_id~,
      lamport~,
      preds=_,
      thread_id~,
      author_id~,
      body~,
      range~,
      observed_items~,
      context_snippet~,
      last_para_id~,
    ) =>
      if !self.comments.contains(thread_id) {
        self.comments[thread_id] = {
          thread_id,
          author_id,
          body,
          range,
          observed_items,
          context_snippet,
          last_para_id,
          resolved: false,
          needs_review: false,
          orphaned: false,
          deleted: false,
          resolved_op: None,
          resolved_lamport: None,
          resolved_preds: [],
          created_op: op_id,
          lamport,
          replies: [],
        }
      }
    ReplyCommentOp(
      op_id~,
      lamport~,
      preds~,
      thread_id~,
      reply_id~,
      author_id~,
      text~,
    ) =>
      match self.comments.get(thread_id) {
        Some(thread) => {
          let mut exists = false
          for r in thread.replies {
            if r.reply_id == reply_id {
              exists = true
              break
            }
          }
          if !exists {
            thread.replies.push({
              reply_id,
              author_id,
              text,
              created_op: op_id,
              lamport,
              preds,
              deleted: false,
            })
            thread.replies.sort_by((a, b) => {
              @crdt.compare_causal_key(
                a.lamport,
                a.created_op,
                b.lamport,
                b.created_op,
              )
            })
            // Record remote peer reply on undo manager so personal undo of the
            // thread creation never deletes peer replies.
            if author_id != self.actor_id {
              self.undo.record_remote_write(
                {
                  target: "reply:\{reply_id}",
                  op_id: op_id.key(),
                  author_id,
                  version: lamport,
                  added_structure: true,
                },
                parent_target="comment:\{thread_id}",
              )
            }
            // Concurrent resolve + reply keeps reply and marks needs_review = true.
            match thread.resolved_op {
              Some(res_op) if thread.resolved => {
                let res_key = res_op.key()
                let reply_key = op_id.key()
                let reply_saw_resolve = op_causally_precedes(
                  self.applied_ops,
                  res_key,
                  preds,
                )
                let resolve_saw_reply = op_causally_precedes(
                  self.applied_ops,
                  reply_key,
                  thread.resolved_preds,
                )
                if !reply_saw_resolve && !resolve_saw_reply {
                  thread.needs_review = true
                }
              }
              _ => ()
            }
          }
        }
        None => ()
      }
    ResolveCommentOp(op_id~, lamport~, preds~, thread_id~, resolved~) =>
      match self.comments.get(thread_id) {
        Some(thread) => {
          let should_update = match
            (thread.resolved_op, thread.resolved_lamport) {
            (Some(prev_op), Some(prev_lam)) =>
              @crdt.compare_causal_key(lamport, op_id, prev_lam, prev_op) > 0
            _ => true
          }
          if should_update {
            thread.resolved = resolved
            thread.resolved_op = Some(op_id)
            thread.resolved_lamport = Some(lamport)
            thread.resolved_preds = preds.copy()
          }
          if resolved {
            let res_key = op_id.key()
            for r in thread.replies {
              let r_key = r.created_op.key()
              let reply_saw_resolve = op_causally_precedes(
                self.applied_ops,
                res_key,
                r.preds,
              )
              let resolve_saw_reply = op_causally_precedes(
                self.applied_ops,
                r_key,
                preds,
              )
              if !reply_saw_resolve && !resolve_saw_reply {
                thread.needs_review = true
                break
              }
            }
          }
        }
        None => ()
      }
    CreateRevisionOp(
      op_id~,
      lamport~,
      preds=_,
      revision_id~,
      kind~,
      author_id~,
      range~,
      observed_items~,
      original_text~,
    ) =>
      if !self.revisions.contains(revision_id) {
        self.revisions[revision_id] = {
          revision_id,
          kind,
          author_id,
          range,
          observed_items,
          original_text,
          created_op: op_id,
          lamport,
          settled: None,
          decisions: [],
          conflict: false,
          conflict_reason: None,
        }
      }
    DecideRevisionOp(
      op_id~,
      lamport~,
      preds=_,
      revision_id~,
      author_id~,
      decision~,
    ) =>
      match self.revisions.get(revision_id) {
        Some(mark) => {
          let op_key = op_id.key()
          let mut seen = false
          for d in mark.decisions {
            if d.op_id.key() == op_key {
              seen = true
              break
            }
          }
          if !seen {
            mark.decisions.push({ op_id, lamport, author_id, decision, })
            mark.decisions.sort_by((a, b) => {
              @crdt.compare_causal_key(a.lamport, a.op_id, b.lamport, b.op_id)
            })
          }
          // Check if both Accept and Reject exist on this revision.
          let mut has_accept = false
          let mut has_reject = false
          for d in mark.decisions {
            match d.decision {
              Accept => has_accept = true
              Reject => has_reject = true
            }
          }
          if has_accept && has_reject {
            if !mark.conflict {
              mark.conflict = true
              mark.conflict_reason = Some(
                "Concurrent opposite review decisions (Accept vs Reject) on '\{revision_id}'",
              )
              mark.settled = None
              let _ = self.push_conflict(
                OppositeReviewDecision,
                mark.range.start.story_id,
                revision_id,
                "Opposite review decisions (Accept vs Reject) conflict on revision '\{revision_id}'",
                blocking_save=true,
              )
            }
          } else {
            mark.settled = Some(decision)
            // Apply physical effect ONLY when unambiguous:
            //   - Accept Delete OR Reject Insert => delete ONLY observed_items
            //   - Reject Delete OR Accept Insert => keep text, remove only mark
            let remove_observed = (mark.kind == Delete && decision == Accept) ||
              (mark.kind == Insert && decision == Reject)
            if remove_observed {
              match self.stories.get(mark.range.start.story_id) {
                Some(s) if s.opened => {
                  let _ = self.delete_observed_items(s, mark.observed_items)
                }
                _ => ()
              }
            }
          }
        }
        None => ()
      }
  }
}

///|
/// Encodes a full replicable delta (`yrs_update` + immutable op log).
pub fn DocxCollabDoc::encode_delta(
  self : DocxCollabDoc,
) -> DocxReplicaDelta raise DocxError {
  let yrs_update = self.collab.encode_update_v1() catch {
    @crdt.CrdtError(code~, message~) => raise DocxError(code~, message~)
  }
  { generation: self.generation, yrs_update, ops: self.op_log.copy(), }
}

///|
/// Applies a remote `DocxReplicaDelta` idempotently and deterministically.
/// Validates generation before mutating anything.
pub fn DocxCollabDoc::apply_delta(
  self : DocxCollabDoc,
  delta : DocxReplicaDelta,
) -> Unit raise DocxError {
  if delta.generation != self.generation {
    raise DocxError(
      code=WrongGeneration,
      message="Delta generation '\{delta.generation}' != document generation '\{self.generation}'",
    )
  }
  let _ = self.collab.apply_update_v1(delta.yrs_update) catch {
    @crdt.CrdtError(code~, message~) => raise DocxError(code~, message~)
  }
  self.invalidate_ds_cache()
  // Sort incoming ops deterministically by (lamport, replica_id, counter, step)
  // so every delivery order converges to the exact same state.
  let fresh : Array[DocxReplicaOp] = []
  for op in delta.ops {
    let key = replica_op_id(op).key()
    if !self.applied_ops.contains(key) {
      self.applied_ops[key] = op
      self.op_log.push(op)
      fresh.push(op)
      let lam = replica_op_lamport(op)
      if lam > self.lamport {
        self.lamport = lam
      }
    }
  }
  fresh.sort_by((a, b) => {
    @crdt.compare_causal_key(
      replica_op_lamport(a),
      replica_op_id(a),
      replica_op_lamport(b),
      replica_op_id(b),
    )
  })
  // First pass: register tables/splits/comments/revisions/formats before decisions/replies/merges.
  for op in fresh {
    match op {
      RegisterTableOp(..) | RegisterEmbedOp(..) | SplitParaOp(..) =>
        self.apply_structural_op(op)
      _ => ()
    }
  }
  for op in fresh {
    match op {
      CreateCommentOp(..) | CreateRevisionOp(..) | FormatAttrOp(..) =>
        self.apply_structural_op(op)
      _ => ()
    }
  }
  for op in fresh {
    match op {
      RegisterTableOp(..)
      | RegisterEmbedOp(..)
      | SplitParaOp(..)
      | CreateCommentOp(..)
      | CreateRevisionOp(..)
      | FormatAttrOp(..) => ()
      _ => self.apply_structural_op(op)
    }
  }
  // Keep peer frontier aware of latest causal tips for subsequent local ops.
  for op in fresh {
    let id = replica_op_id(op)
    if !self.frontier.iter().any(f => f.key() == id.key()) {
      self.frontier.push(id)
    }
  }
  // Keep frontier compact (latest 16 tips).
  if self.frontier.length() > 16 {
    let start = self.frontier.length() - 16
    let compact : Array[@crdt.OpId] = []
    for i in start..<self.frontier.length() {
      compact.push(self.frontier[i])
    }
    self.frontier = compact
  }
}

///|
/// Produces a canonical normalized snapshot for convergence comparison across replicas.
pub fn DocxCollabDoc::normalized_snapshot(
  self : DocxCollabDoc,
) -> DocxNormalizedSnapshot raise DocxError {
  let story_ids : Array[String] = []
  for sid, _ in self.stories {
    story_ids.push(sid)
  }
  story_ids.sort()
  let stories : Array[(String, String, Array[String])] = []
  for sid in story_ids {
    let st = self.stories.get(sid).unwrap()
    if st.opened {
      let txt = self.story_text(st).get_string()
      stories.push((sid, txt, st.para_order.copy()))
    } else {
      stories.push((sid, "__unopened__", []))
    }
  }
  let alias_keys : Array[String] = []
  for k, _ in self.para_aliases {
    alias_keys.push(k)
  }
  alias_keys.sort()
  let para_aliases : Array[(String, String)] = []
  for k in alias_keys {
    para_aliases.push((k, self.para_aliases.get(k).unwrap().surviving_para_id))
  }
  let comment_keys : Array[String] = []
  for k, _ in self.comments {
    comment_keys.push(k)
  }
  comment_keys.sort()
  let comment_states : Array[(String, Bool, Bool, Bool, Array[String])] = []
  for k in comment_keys {
    let _ = self.resolve_comment_range(k)
    let c = self.comments.get(k).unwrap()
    let rids : Array[String] = []
    for r in c.replies {
      rids.push(r.reply_id)
    }
    comment_states.push((k, c.resolved, c.needs_review, c.orphaned, rids))
  }
  let rev_keys : Array[String] = []
  for k, _ in self.revisions {
    rev_keys.push(k)
  }
  rev_keys.sort()
  let revision_states : Array[(String, String, ReviewKind, Bool, String?)] = []
  for k in rev_keys {
    let m = self.revisions.get(k).unwrap()
    let settled_str = match m.settled {
      Some(Accept) => Some("accept")
      Some(Reject) => Some("reject")
      None => None
    }
    revision_states.push((k, m.author_id, m.kind, m.conflict, settled_str))
  }
  let mut blocking_conflicts = 0
  for c in self.conflicts {
    if c.blocking_save {
      blocking_conflicts = blocking_conflicts + 1
    }
  }
  {
    stories,
    para_aliases,
    comment_states,
    revision_states,
    blocking_conflicts,
    can_save: self.can_save(),
  }
}

///|
/// Encodes the underlying Yrs v1 state vector.
pub fn DocxCollabDoc::encode_yrs_state_vector(self : DocxCollabDoc) -> Bytes {
  self.collab.encode_state_vector_v1()
}

///|
/// Encodes a Yrs v1 diff relative to `remote_sv`.
pub fn DocxCollabDoc::encode_yrs_diff(
  self : DocxCollabDoc,
  remote_sv : Bytes,
) -> Bytes raise DocxError {
  self.collab.encode_update_v1(remote_sv_bytes=remote_sv) catch {
    @crdt.CrdtError(code~, message~) => raise DocxError(code~, message~)
  }
}
