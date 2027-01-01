///|
/// Fixed-seed differential invariant fuzz suite comparing
/// `wasmoffice/core/transaction` against an independent plain-array reference
/// model (`RefState`) across 420 randomized steps including UTF-16 emoji,
/// intentional invalid probes, selection ranges, resources, undo/redo,
/// candidate rebase/conflict, retained snapshot immutability, and replay.

///|
priv struct RefAnchor {
  node_id : @base.NodeId
  offset : Int
  affinity : @transaction.AnchorAffinity
}

///|
priv struct RefBlock {
  id : @base.NodeId
  text : String
  resources : Array[@base.ResourceId]
}

///|
priv enum RefSelection {
  Empty
  Caret(RefAnchor)
  Range(RefAnchor, RefAnchor)
}

///|
priv struct RefState {
  blocks : Array[RefBlock]
  res_bytes : Map[UInt64, Int]
  res_counts : Map[UInt64, Int]
  mut selection : RefSelection
}

///|
fn RefState::clone(self : RefState) -> RefState {
  let blocks = self.blocks.map(b => {
    id: b.id,
    text: b.text,
    resources: b.resources.copy(),
  })
  let res_bytes : Map[UInt64, Int] = Map([])
  self.res_bytes.each((k, v) => res_bytes[k] = v)
  let res_counts : Map[UInt64, Int] = Map([])
  self.res_counts.each((k, v) => res_counts[k] = v)
  { blocks, res_bytes, res_counts, selection: self.selection }
}

///|
fn RefState::restore_from(self : RefState, other : RefState) -> Unit {
  self.blocks.clear()
  for b in other.blocks {
    self.blocks.push(b)
  }
  self.res_bytes.clear()
  other.res_bytes.each((k, v) => self.res_bytes[k] = v)
  self.res_counts.clear()
  other.res_counts.each((k, v) => self.res_counts[k] = v)
  self.selection = other.selection
}

///|
fn RefState::find_rank(self : RefState, id : @base.NodeId) -> Int {
  for i in 0..<self.blocks.length() {
    if self.blocks[i].id == id {
      return i
    }
  }
  -1
}

///|
fn RefState::inc_res(self : RefState, id : @base.ResourceId, bytes : Int) -> Unit {
  let key = id.value()
  self.res_counts[key] = self.res_counts.get(key).unwrap_or(0) + 1
  self.res_bytes[key] = bytes
}

///|
fn RefState::dec_res(self : RefState, id : @base.ResourceId) -> Unit {
  let key = id.value()
  match self.res_counts.get(key) {
    Some(c) if c <= 1 => {
      self.res_counts.remove(key)
      self.res_bytes.remove(key)
    }
    Some(c) => self.res_counts[key] = c - 1
    None => ()
  }
}

///|
fn diff_is_high(cu : Int) -> Bool {
  cu >= 0xD800 && cu <= 0xDBFF
}

///|
fn diff_is_low(cu : Int) -> Bool {
  cu >= 0xDC00 && cu <= 0xDFFF
}

///|
fn diff_is_valid_utf16(s : String) -> Bool {
  let len = s.length()
  let mut i = 0
  while i < len {
    let cu = s.code_unit_at(i).to_int()
    if diff_is_high(cu) {
      if i + 1 >= len || !diff_is_low(s.code_unit_at(i + 1).to_int()) {
        return false
      }
      i += 2
    } else if diff_is_low(cu) {
      return false
    } else {
      i += 1
    }
  }
  true
}

///|
fn diff_is_boundary(s : String, offset : Int) -> Bool {
  let len = s.length()
  if offset < 0 || offset > len {
    return false
  }
  if offset == 0 || offset == len {
    return true
  }
  !(diff_is_high(s.code_unit_at(offset - 1).to_int()) &&
  diff_is_low(s.code_unit_at(offset).to_int()))
}

///|
fn diff_valid_boundaries(s : String) -> Array[Int] {
  let out : Array[Int] = []
  for i in 0..=s.length() {
    if diff_is_boundary(s, i) {
      out.push(i)
    }
  }
  out
}

///|
fn diff_mid_surrogate_offset(s : String) -> Int? {
  for i in 1..<s.length() {
    if !diff_is_boundary(s, i) {
      return Some(i)
    }
  }
  None
}

///|
fn diff_slice(s : String, start : Int, end : Int) -> String {
  if start >= end {
    ""
  } else {
    s.unsafe_substring(start~, end~)
  }
}

///|
fn diff_map_sel(sel : RefSelection, f : (RefAnchor) -> RefAnchor) -> RefSelection {
  match sel {
    Empty => Empty
    Caret(p) => Caret(f(p))
    Range(a, b) => Range(f(a), f(b))
  }
}

///|
fn RefState::apply_insert_text(
  self : RefState,
  id : @base.NodeId,
  offset : Int,
  text : String,
) -> Unit {
  if text.length() == 0 {
    return
  }
  let rank = self.find_rank(id)
  let b = self.blocks[rank]
  let next_text = diff_slice(b.text, 0, offset) +
    text +
    diff_slice(b.text, offset, b.text.length())
  self.blocks[rank] = { ..b, text: next_text }
  self.selection = diff_map_sel(self.selection, a => {
    if a.node_id == id &&
      (a.offset > offset || (a.offset == offset && a.affinity == After)) {
      { ..a, offset: a.offset + text.length() }
    } else {
      a
    }
  })
}

///|
fn RefState::apply_replace_text(
  self : RefState,
  id : @base.NodeId,
  offset : Int,
  length : Int,
  text : String,
) -> Unit {
  if length == 0 && text.length() == 0 {
    return
  }
  let rank = self.find_rank(id)
  let b = self.blocks[rank]
  let del_end = offset + length
  let ins_len = text.length()
  let next_text = diff_slice(b.text, 0, offset) +
    text +
    diff_slice(b.text, del_end, b.text.length())
  self.blocks[rank] = { ..b, text: next_text }
  self.selection = diff_map_sel(self.selection, a => {
    if a.node_id != id ||
      a.offset < offset ||
      (a.offset == offset && a.affinity == Before) {
      a
    } else if a.offset > del_end || (a.offset == del_end && a.affinity == After) {
      { ..a, offset: a.offset - length + ins_len }
    } else if a.affinity == Before {
      { ..a, offset }
    } else {
      { ..a, offset: offset + ins_len }
    }
  })
}

///|
fn RefState::apply_delete_text(
  self : RefState,
  id : @base.NodeId,
  offset : Int,
  length : Int,
) -> Unit {
  if length == 0 {
    return
  }
  let rank = self.find_rank(id)
  let b = self.blocks[rank]
  let del_end = offset + length
  let next_text = diff_slice(b.text, 0, offset) +
    diff_slice(b.text, del_end, b.text.length())
  self.blocks[rank] = { ..b, text: next_text }
  self.selection = diff_map_sel(self.selection, a => {
    if a.node_id != id || a.offset <= offset {
      a
    } else if a.offset >= del_end {
      { ..a, offset: a.offset - length }
    } else {
      { ..a, offset }
    }
  })
}

///|
fn RefState::apply_split(
  self : RefState,
  id : @base.NodeId,
  offset : Int,
  new_id : @base.NodeId,
) -> Unit {
  let rank = self.find_rank(id)
  let b = self.blocks[rank]
  self.blocks[rank] = { ..b, text: diff_slice(b.text, 0, offset) }
  self.blocks.insert(rank + 1, {
    id: new_id,
    text: diff_slice(b.text, offset, b.text.length()),
    resources: [],
  })
  self.selection = diff_map_sel(self.selection, a => {
    if a.node_id == id &&
      (a.offset > offset || (a.offset == offset && a.affinity == After)) {
      { ..a, node_id: new_id, offset: a.offset - offset }
    } else {
      a
    }
  })
}

///|
fn RefState::apply_merge(self : RefState, keep_id : @base.NodeId) -> Unit {
  let rank = self.find_rank(keep_id)
  let left = self.blocks[rank]
  let right = self.blocks[rank + 1]
  let join_offset = left.text.length()
  let merged_res = left.resources.copy()
  for r in right.resources {
    merged_res.push(r)
  }
  self.blocks[rank] = {
    id: left.id,
    text: left.text + right.text,
    resources: merged_res,
  }
  ignore(self.blocks.remove(rank + 1))
  self.selection = diff_map_sel(self.selection, a => {
    if a.node_id == right.id {
      { ..a, node_id: left.id, offset: a.offset + join_offset }
    } else {
      a
    }
  })
}

///|
fn RefState::apply_delete_at(self : RefState, rank : Int) -> Unit {
  let removed = self.blocks.remove(rank)
  for r in removed.resources {
    self.dec_res(r)
  }
  self.selection = match self.selection {
    Empty => Empty
    Caret(p) => if p.node_id == removed.id { Empty } else { Caret(p) }
    Range(a, b) =>
      match (a.node_id == removed.id, b.node_id == removed.id) {
        (true, true) => Empty
        (true, false) => Caret(b)
        (false, true) => Caret(a)
        (false, false) => Range(a, b)
      }
  }
}

///|
fn RefState::apply_move_range(
  self : RefState,
  start : Int,
  count : Int,
  dest : Int,
) -> Unit {
  let moved : Array[RefBlock] = []
  for _ in 0..<count {
    moved.push(self.blocks.remove(start))
  }
  for i in 0..<count {
    self.blocks.insert(dest + i, moved[i])
  }
}

///|
fn RefState::apply_copy_block(
  self : RefState,
  src_id : @base.NodeId,
  after_id : @base.NodeId?,
  new_id : @base.NodeId,
) -> Unit {
  let src = self.blocks[self.find_rank(src_id)]
  let ins_rank = match after_id {
    None => 0
    Some(aid) => self.find_rank(aid) + 1
  }
  for r in src.resources {
    self.inc_res(r, self.res_bytes.get(r.value()).unwrap())
  }
  self.blocks.insert(ins_rank, {
    id: new_id,
    text: src.text,
    resources: src.resources.copy(),
  })
}

///|
priv struct RetainedSnap {
  snap : @transaction.Snapshot
  fingerprint : String
  texts : Array[String]
}

///|
fn diff_mix_digest(acc : UInt64, fp : String) -> UInt64 {
  let mut h = acc ^ 0x9E37_79B9_7F4A_7C15UL
  for i in 0..<fp.length() {
    h = (h ^ fp.code_unit_at(i).to_uint64()) * 0x0000_0100_0000_01B3UL
  }
  h
}

///|
fn diff_check_invariants(
  session : @transaction.Session,
  ref_state : RefState,
  retained : Array[RetainedSnap],
  origin : String,
  seg_start : @transaction.Snapshot,
  seg_changes : Array[@transaction.ChangeSet],
) -> Unit raise {
  let snap = session.snapshot()
  snap.blocks().verify_invariants()
  assert_eq(snap.block_count(), ref_state.blocks.length())
  let seen_ids : Map[UInt64, Bool] = Map([])
  for i in 0..<ref_state.blocks.length() {
    let entry = snap.get_block(i).unwrap()
    let rb = ref_state.blocks[i]
    assert_false(seen_ids.contains(entry.id.value()))
    seen_ids[entry.id.value()] = true
    assert_eq(entry.id, rb.id)
    let txt = entry.payload.text()
    assert_true(diff_is_valid_utf16(txt))
    assert_eq(txt, rb.text)
    assert_eq(entry.payload.resources(), rb.resources)
  }
  let sel = snap.selection()
  assert_eq(sel.anchor() is Some(_), sel.focus() is Some(_))
  assert_eq(sel.is_empty(), sel.anchor() is None)
  let check_a = (a : @transaction.TextAnchor?, e : RefAnchor?) => {
    match (a, e) {
      (None, None) => ()
      (Some(act), Some(exp)) => {
        assert_eq(act.node_id(), exp.node_id)
        assert_eq(act.offset(), exp.offset)
        let (rank, off) = @transaction.resolve_anchor(snap, act)
        assert_true(diff_is_boundary(snap.get_block(rank).unwrap().payload.text(), off))
        assert_eq(off, exp.offset)
      }
      _ => fail("selection presence mismatch")
    }
  }
  match ref_state.selection {
    Empty => {
      check_a(sel.anchor(), None)
      check_a(sel.focus(), None)
    }
    Caret(p) => {
      check_a(sel.anchor(), Some(p))
      check_a(sel.focus(), Some(p))
    }
    Range(a, b) => {
      check_a(sel.anchor(), Some(a))
      check_a(sel.focus(), Some(b))
    }
  }
  assert_resource_refcounts_exact(snap)
  let mut expected_bytes = 0
  ref_state.res_bytes.each((_, b) => expected_bytes += b)
  assert_eq(snap.active_resource_count(), ref_state.res_counts.length())
  assert_eq(snap.active_resource_bytes(), expected_bytes)
  ref_state.res_counts.each((k, c) => {
    assert_eq(snap.resources().ref_count(@base.ResourceId::new(k)), c)
  })
  for item in retained {
    assert_eq(@transaction.snapshot_fingerprint(item.snap), item.fingerprint)
    assert_eq(item.snap.block_texts(), item.texts)
  }
  let replayed = @transaction.replay_from_snapshot(
    seg_start,
    expected_origin_digest=origin,
    change_sets=seg_changes,
    expected_final_version=snap.version_id(),
  )
  assert_eq(replayed, snap)
  assert_eq(
    @transaction.snapshot_fingerprint(replayed),
    @transaction.snapshot_fingerprint(snap),
  )
}

///|
test "differential invariant fuzz: 420 randomized steps match RefState on Native and WasmGC" {
  let origin = "sha256:diff-fuzz-r3"
  let session = @transaction.Session::new(
    doc_id=@base.DocumentId::new(58103UL),
    origin_digest=origin,
    initial_texts=["alpha", "A😀中B", "🚀end"],
  )
  let initial = session.snapshot()
  let ref_blocks : Array[RefBlock] = []
  for i in 0..<initial.block_count() {
    let e = initial.get_block(i).unwrap()
    ref_blocks.push({ id: e.id, text: e.payload.text(), resources: [] })
  }
  let ref_state : RefState = {
    blocks: ref_blocks,
    res_bytes: Map([]),
    res_counts: Map([]),
    selection: Empty,
  }
  let ref_undo : Array[RefState] = []
  let ref_redo : Array[RefState] = []
  let retained : Array[RetainedSnap] = [
    {
      snap: initial,
      fingerprint: @transaction.snapshot_fingerprint(initial),
      texts: initial.block_texts(),
    },
  ]
  let mut seg_start = initial
  let mut seg_changes : Array[@transaction.ChangeSet] = []
  let rng = TxRng::new(0x581C2027U)
  let perms = @base.PermissionSet::all()
  let budget = test_budget(
    max_ops=64,
    max_nodes=128,
    max_bytes=1000000,
    max_resources=128,
  )
  let cancel = @base.CancellationToken::new()
  let samples = ["x", "中文", "😀", "🚀", "A😀B", "ab"]
  let lone_high = "A😀B".unsafe_substring(start=1, end=2)
  let lone_low = "A😀B".unsafe_substring(start=2, end=3)
  let mut next_res_id = 100UL
  let mut invalid_probes = 0
  let mut rebased_commits = 0
  let mut conflict_rejects = 0
  let mut digest = 0xCBF2_9CE4_8422_2325UL
  let commit = (ops : Array[@transaction.UserOp]) => {
    @transaction.commit_batch(session, ops, permissions=perms, budget~, cancel~)
  }
  let commit_rec = (
    ops : Array[@transaction.UserOp],
    apply : (@transaction.Snapshot) -> Unit,
  ) => {
    ref_undo.push(ref_state.clone())
    ref_redo.clear()
    let out = commit(ops)
    match out.change_set() {
      Some(cs) => seg_changes.push(cs)
      None => ()
    }
    apply(out.snapshot())
  }
  let reject_unchanged = (action : () -> Unit raise @base.CoreError) => {
    let snap = session.snapshot()
    let fp = @transaction.snapshot_fingerprint(snap)
    let u = session.undo_depth()
    let r = session.redo_depth()
    let hwm = session.high_water_marks()
    let failed = try {
      action()
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_session_unchanged(
      session,
      fp,
      u,
      r,
      snap.active_resource_count(),
      snap.active_resource_bytes(),
      hwm,
    )
  }
  for step in 0..<420 {
    let snap = session.snapshot()
    let len = snap.block_count()
    let op_kind = rng.next_int(18)
    if op_kind == 0 && len > 0 {
      let e = snap.get_block(rng.next_int(len)).unwrap()
      let bad_op : @transaction.UserOp = match diff_mid_surrogate_offset(e.payload.text()) {
        Some(mid) =>
          match step % 5 {
            0 => InsertText(node_id=e.id, offset=mid, text="z")
            1 => DeleteText(node_id=e.id, offset=mid - 1, length=1)
            2 => ReplaceText(node_id=e.id, offset=mid - 1, length=1, text="ok")
            3 => SplitBlock(node_id=e.id, offset=mid)
            _ => {
              let ba = @transaction.TextAnchor::new(
                node_id=e.id,
                offset=mid,
                affinity=After,
                captured_rev=e.rev,
              )
              SetSelection(selection=@transaction.Selection::caret(ba))
            }
          }
        None => InsertBlockAt(rank=0, text=if step % 2 == 0 { lone_high } else { lone_low })
      }
      reject_unchanged(() => ignore(commit([bad_op])))
      invalid_probes += 1
    } else if op_kind == 1 && !ref_undo.is_empty() {
      ignore(@transaction.undo(session).unwrap())
      ref_redo.push(ref_state.clone())
      ref_state.restore_from(ref_undo.pop().unwrap())
      seg_start = session.snapshot()
      seg_changes = []
    } else if op_kind == 2 && !ref_redo.is_empty() {
      ignore(@transaction.redo(session).unwrap())
      ref_undo.push(ref_state.clone())
      ref_state.restore_from(ref_redo.pop().unwrap())
      seg_start = session.snapshot()
      seg_changes = []
    } else if op_kind == 3 && len > 0 {
      let t = snap.get_block(rng.next_int(len)).unwrap()
      let bounds = diff_valid_boundaries(t.payload.text())
      let off = bounds[rng.next_int(bounds.length())]
      let aff : @transaction.AnchorAffinity = if step % 2 == 0 { Before } else { After }
      let ca = @transaction.TextAnchor::new(
        node_id=t.id,
        offset=off,
        affinity=aff,
        captured_rev=t.rev,
      )
      let cand = @transaction.capture_candidate(session, [
        SetSelection(selection=@transaction.Selection::caret(ca)),
      ])
      let ins = samples[rng.next_int(samples.length())]
      commit_rec([InsertText(node_id=t.id, offset=0, text=ins)], _ => {
        ref_state.apply_insert_text(t.id, 0, ins)
      })
      ref_undo.push(ref_state.clone())
      ref_redo.clear()
      let out = @transaction.submit_candidate(
        session,
        cand,
        permissions=perms,
        budget~,
        cancel~,
      )
      assert_true(out.rebased())
      match out.change_set() {
        Some(cs) => seg_changes.push(cs)
        None => ()
      }
      let next_off = if off > 0 || (off == 0 && aff == After) {
        off + ins.length()
      } else {
        off
      }
      ref_state.selection = Caret({ node_id: t.id, offset: next_off, affinity: aff })
      rebased_commits += 1
    } else if op_kind == 4 && len > 0 {
      let t = snap.get_block(rng.next_int(len)).unwrap()
      let cand = @transaction.capture_candidate(session, [
        InsertText(node_id=t.id, offset=0, text="stale"),
      ])
      commit_rec([InsertText(node_id=t.id, offset=0, text="fresh")], _ => {
        ref_state.apply_insert_text(t.id, 0, "fresh")
      })
      reject_unchanged(() => {
        ignore(
          @transaction.submit_candidate(
            session,
            cand,
            permissions=perms,
            budget~,
            cancel~,
          ),
        )
      })
      conflict_rejects += 1
    } else if len == 0 || op_kind == 5 {
      let at = rng.next_int(len + 1)
      let txt = samples[rng.next_int(samples.length())]
      commit_rec([InsertBlockAt(rank=at, text=txt)], after => {
        let new_id = after.get_block(at).unwrap().id
        ref_state.blocks.insert(at, { id: new_id, text: txt, resources: [] })
      })
    } else if op_kind == 6 || op_kind == 7 {
      let e = snap.get_block(rng.next_int(len)).unwrap()
      let bounds = diff_valid_boundaries(e.payload.text())
      let off = bounds[rng.next_int(bounds.length())]
      let txt = samples[rng.next_int(samples.length())]
      commit_rec([InsertText(node_id=e.id, offset=off, text=txt)], _ => {
        ref_state.apply_insert_text(e.id, off, txt)
      })
    } else if op_kind == 8 {
      let e = snap.get_block(rng.next_int(len)).unwrap()
      let bounds = diff_valid_boundaries(e.payload.text())
      let a = bounds[rng.next_int(bounds.length())]
      let b = bounds[rng.next_int(bounds.length())]
      let (s0, s1) = if a <= b { (a, b) } else { (b, a) }
      commit_rec([DeleteText(node_id=e.id, offset=s0, length=s1 - s0)], _ => {
        ref_state.apply_delete_text(e.id, s0, s1 - s0)
      })
    } else if op_kind == 9 {
      let e = snap.get_block(rng.next_int(len)).unwrap()
      let bounds = diff_valid_boundaries(e.payload.text())
      let a = bounds[rng.next_int(bounds.length())]
      let b = bounds[rng.next_int(bounds.length())]
      let (s0, s1) = if a <= b { (a, b) } else { (b, a) }
      let txt = samples[rng.next_int(samples.length())]
      commit_rec([ReplaceText(node_id=e.id, offset=s0, length=s1 - s0, text=txt)], _ => {
        ref_state.apply_replace_text(e.id, s0, s1 - s0, txt)
      })
    } else if op_kind == 10 && len < 16 {
      let rank = rng.next_int(len)
      let e = snap.get_block(rank).unwrap()
      let bounds = diff_valid_boundaries(e.payload.text())
      let off = bounds[rng.next_int(bounds.length())]
      commit_rec([SplitBlock(node_id=e.id, offset=off)], after => {
        ref_state.apply_split(e.id, off, after.get_block(rank + 1).unwrap().id)
      })
    } else if op_kind == 11 && len >= 2 {
      let e = snap.get_block(rng.next_int(len - 1)).unwrap()
      commit_rec([MergeWithNext(node_id=e.id)], _ => ref_state.apply_merge(e.id))
    } else if op_kind == 12 && len >= 1 {
      let rank = rng.next_int(len)
      let e = snap.get_block(rank).unwrap()
      commit_rec([DeleteBlock(node_id=e.id)], _ => ref_state.apply_delete_at(rank))
    } else if op_kind == 13 && len >= 2 {
      let start = rng.next_int(len)
      let cnt = 1 + rng.next_int(if len - start > 2 { 2 } else { len - start })
      commit_rec([DeleteRange(start_rank=start, count=cnt)], _ => {
        for _ in 0..<cnt {
          ref_state.apply_delete_at(start)
        }
      })
    } else if op_kind == 14 && len >= 2 {
      let start = rng.next_int(len)
      let cnt = 1 + rng.next_int(if len - start > 2 { 2 } else { len - start })
      let dest = rng.next_int(len - cnt + 1)
      commit_rec([MoveRange(start_rank=start, count=cnt, dest_rank=dest)], _ => {
        ref_state.apply_move_range(start, cnt, dest)
      })
    } else if op_kind == 15 && len < 16 {
      let src = snap.get_block(rng.next_int(len)).unwrap()
      let (after_id, ins_rank) = if rng.next_int(2) == 0 {
        (None, 0)
      } else {
        let ar = rng.next_int(len)
        (Some(snap.get_block(ar).unwrap().id), ar + 1)
      }
      commit_rec([CopyBlock(node_id=src.id, after_node_id=after_id)], after => {
        ref_state.apply_copy_block(src.id, after_id, after.get_block(ins_rank).unwrap().id)
      })
    } else if op_kind == 16 {
      let b_rank = rng.next_int(len)
      let e = snap.get_block(b_rank).unwrap()
      if e.payload.resource_count() > 0 && rng.next_int(2) == 0 {
        let r_idx = rng.next_int(e.payload.resource_count())
        let rid = e.payload.resource_at(r_idx).unwrap()
        commit_rec([DetachResource(node_id=e.id, resource_id=rid)], _ => {
          ignore(ref_state.blocks[b_rank].resources.remove(r_idx))
          ref_state.dec_res(rid)
        })
      } else if snap.active_resource_count() < 24 {
        let bytes = 8 + rng.next_int(64)
        let rid_raw = next_res_id
        next_res_id += 1UL
        let res = test_res(rid_raw, "sha256:df-\{rid_raw}", bytes, UserUpload("df-\{rid_raw}.bin"), Allowed)
        commit_rec([AttachResource(node_id=e.id, resource=res)], _ => {
          ref_state.blocks[b_rank].resources.push(res.id())
          ref_state.inc_res(res.id(), bytes)
        })
      }
    } else {
      let mode = rng.next_int(3)
      if mode == 0 || len == 0 {
        commit_rec([SetSelection(selection=@transaction.Selection::empty())], _ => {
          ref_state.selection = Empty
        })
      } else if mode == 1 {
        let e = snap.get_block(rng.next_int(len)).unwrap()
        let bounds = diff_valid_boundaries(e.payload.text())
        let off = bounds[rng.next_int(bounds.length())]
        let aff : @transaction.AnchorAffinity = if step % 2 == 0 { Before } else { After }
        let p = @transaction.TextAnchor::new(node_id=e.id, offset=off, affinity=aff, captured_rev=e.rev)
        commit_rec([SetSelection(selection=@transaction.Selection::caret(p))], _ => {
          ref_state.selection = Caret({ node_id: e.id, offset: off, affinity: aff })
        })
      } else {
        let ea = snap.get_block(rng.next_int(len)).unwrap()
        let ef = snap.get_block(rng.next_int(len)).unwrap()
        let ba = diff_valid_boundaries(ea.payload.text())
        let bf = diff_valid_boundaries(ef.payload.text())
        let oa = ba[rng.next_int(ba.length())]
        let of = bf[rng.next_int(bf.length())]
        let aa : @transaction.AnchorAffinity = if step % 2 == 0 { Before } else { After }
        let af : @transaction.AnchorAffinity = if step % 3 == 0 { Before } else { After }
        let a = @transaction.TextAnchor::new(node_id=ea.id, offset=oa, affinity=aa, captured_rev=ea.rev)
        let f = @transaction.TextAnchor::new(node_id=ef.id, offset=of, affinity=af, captured_rev=ef.rev)
        commit_rec([SetSelection(selection=@transaction.Selection::range(anchor=a, focus=f))], _ => {
          ref_state.selection = Range(
            { node_id: ea.id, offset: oa, affinity: aa },
            { node_id: ef.id, offset: of, affinity: af },
          )
        })
      }
    }
    if step % 25 == 0 {
      let cur = session.snapshot()
      retained.push({
        snap: cur,
        fingerprint: @transaction.snapshot_fingerprint(cur),
        texts: cur.block_texts(),
      })
    }
    diff_check_invariants(session, ref_state, retained, origin, seg_start, seg_changes)
    digest = diff_mix_digest(digest, @transaction.snapshot_fingerprint(session.snapshot()))
  }
  assert_true(invalid_probes > 0)
  assert_true(rebased_commits > 0)
  assert_true(conflict_rejects > 0)
  inspect(digest.to_string(radix=16), content="146a93c0dcf8c12d")
}
