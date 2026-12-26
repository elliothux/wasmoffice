///|
/// Character formatting attribute ranges with explicit tri-state values
/// (`Inherit | Off | Value(String)`), causal precedence, deterministic op-order
/// tie-breaking, override provenance, active input style inheritance, opaque
/// attribute preservation, and compatible run coalescing.

///|
/// Sets the active input style inherited by newly inserted text in `story_id`.
pub fn DocxCollabDoc::set_active_input_style(
  self : DocxCollabDoc,
  story_id : String,
  key : String,
  value : AttrValue,
  opaque_attr~ : Bool = false,
) -> Unit raise DocxError {
  let s = self.require_opened_story(story_id)
  if opaque_attr || is_opaque_attr_key(key) {
    match value {
      Value(v) => s.active_opaque_style[key] = v
      Off | Inherit => s.active_opaque_style.remove(key)
    }
  } else {
    match value {
      Inherit => s.active_input_style.remove(key)
      Off | Value(_) => s.active_input_style[key] = value
    }
  }
}

///|
/// Applies a character formatting attribute across `[start_utf16, end_utf16)`.
/// Only affects the currently observed items; subsequent insertions inherit the
/// active input style instead.
pub fn DocxCollabDoc::format_range(
  self : DocxCollabDoc,
  story_id : String,
  start_utf16 : Int32,
  end_utf16 : Int32,
  key : String,
  value : AttrValue,
  opaque_attr~ : Bool = false,
) -> FormatOp raise DocxError {
  self.last_edit_stories_scanned = 1
  let s = self.require_opened_story(story_id)
  guard end_utf16 - start_utf16 <= self.budget.max_text_units else {
    raise DocxError(
      code=LimitExceeded,
      message="Format range exceeds max text units (\{self.budget.max_text_units})",
    )
  }
  self.validate_write_access(s, start_utf16, end_utf16)
  let text = self.story_text(s)
  assert_fast_utf16_boundary(text, start_utf16)
  assert_fast_utf16_boundary(text, end_utf16)
  let observed = self.capture_observed_items(story_id, start_utf16, end_utf16)
  let (op_id, lamport, preds) = self.next_op()
  let is_opaque = opaque_attr || is_opaque_attr_key(key)
  let fop : FormatOp = {
    op_id,
    lamport,
    preds,
    story_id,
    key,
    value,
    observed_items: observed,
    opaque_attr: is_opaque,
  }
  self.apply_format_op(fop)
  self.record_local_op(FormatAttrOp(op=fop))
  fop
}

///|
/// Applies a `FormatOp` into its target story without modifying unrelated stories.
fn DocxCollabDoc::apply_format_op(self : DocxCollabDoc, fop : FormatOp) -> Unit {
  let s = match self.stories.get(fop.story_id) {
    Some(st) if st.opened => st
    _ => return
  }
  let op_key = fop.op_id.key()
  if s.format_ops.contains(op_key) {
    return
  }
  s.format_ops[op_key] = fop
  for item_id in fop.observed_items {
    let per_key = match s.item_formats.get(item_id) {
      Some(m) => m
      None => {
        let m : Map[String, Array[String]] = Map([])
        s.item_formats[item_id] = m
        m
      }
    }
    match per_key.get(fop.key) {
      Some(list) => list.push(op_key)
      None => per_key[fop.key] = [op_key]
    }
  }
}

///|
/// Returns true if `a` causally precedes `b` (i.e. `a.op_id` appears in `b`'s
/// direct or transitive predecessor set within `story.format_ops`).
fn format_op_causally_precedes(
  story : StoryState,
  a : FormatOp,
  b : FormatOp,
) -> Bool {
  let target = a.op_id.key()
  let visited : Map[String, Bool] = Map([])
  let stack : Array[@crdt.OpId] = b.preds.copy()
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    let k = cur.key()
    if k == target {
      return true
    }
    if visited.contains(k) {
      continue
    }
    visited[k] = true
    match story.format_ops.get(k) {
      Some(prev) =>
        for p in prev.preds {
          stack.push(p)
        }
      None => ()
    }
  }
  false
}

///|
/// Compares two competing `FormatOp`s for the SAME attribute key.
/// Returns `> 0` if `cand` beats `cur`:
///   1. Causal precedence wins (`cur` causally precedes `cand`).
///   2. Otherwise deterministic total order `(lamport, replica_id, counter, step)`.
/// Opaque attributes (fonts/line numbers/pixels) NEVER participate in sort order.
fn compare_format_winners(
  story : StoryState,
  cur : FormatOp,
  cand : FormatOp,
) -> Int32 {
  if format_op_causally_precedes(story, cur, cand) {
    return 1
  }
  if format_op_causally_precedes(story, cand, cur) {
    return -1
  }
  @crdt.compare_causal_key(cand.lamport, cand.op_id, cur.lamport, cur.op_id)
}

///|
/// Resolves one attribute key on a single item ID with full override provenance.
fn resolve_item_key_provenance(
  story : StoryState,
  item_id : String,
  key : String,
) -> FormatProvenance? {
  let per_key = match story.item_formats.get(item_id) {
    Some(m) => m
    None => return None
  }
  let op_keys = match per_key.get(key) {
    Some(list) if !list.is_empty() => list
    _ => return None
  }
  let ops : Array[FormatOp] = []
  for ok in op_keys {
    match story.format_ops.get(ok) {
      Some(op) => ops.push(op)
      None => ()
    }
  }
  if ops.is_empty() {
    return None
  }
  let mut winner = ops[0]
  for i in 1..<ops.length() {
    if compare_format_winners(story, winner, ops[i]) > 0 {
      winner = ops[i]
    }
  }
  let overridden : Array[String] = []
  let winner_key = winner.op_id.key()
  for op in ops {
    let k = op.op_id.key()
    if k != winner_key {
      overridden.push(k)
    }
  }
  overridden.sort()
  Some({
    key,
    value: winner.value,
    winning_op_id: winner_key,
    lamport: winner.lamport,
    overridden_ops: overridden,
  })
}

///|
/// Resolves all semantic and opaque attributes for a single Yrs item ID.
fn resolve_item_attrs(
  story : StoryState,
  item_id : String,
) -> (Array[(String, AttrValue)], Array[(String, String)]) {
  let semantic : Map[String, AttrValue] = Map([])
  let opaque_map : Map[String, String] = Map([])
  // Start with active input style captured at insertion time (if any).
  match story.item_initial_style.get(item_id) {
    Some(init_list) =>
      for pair in init_list {
        semantic[pair.0] = pair.1
      }
    None => ()
  }
  match story.item_initial_opaque.get(item_id) {
    Some(init_opaque) =>
      for pair in init_opaque {
        opaque_map[pair.0] = pair.1
      }
    None => ()
  }
  // Overlay explicit FormatOp entries (causal precedence + deterministic op order).
  match story.item_formats.get(item_id) {
    Some(per_key) =>
      for key, _ in per_key {
        match resolve_item_key_provenance(story, item_id, key) {
          Some(prov) => {
            let is_opaque = match story.format_ops.get(prov.winning_op_id) {
              Some(op) => op.opaque_attr || is_opaque_attr_key(key)
              None => is_opaque_attr_key(key)
            }
            if is_opaque {
              match prov.value {
                Value(v) => opaque_map[key] = v
                Off | Inherit => opaque_map.remove(key)
              }
            } else {
              semantic[key] = prov.value
            }
          }
          None => ()
        }
      }
    None => ()
  }
  let sem_list = semantic.to_array()
  sem_list.sort_by((a, b) => a.0.compare(b.0))
  let opaque_list = opaque_map.to_array()
  opaque_list.sort_by((a, b) => a.0.compare(b.0))
  (sem_list, opaque_list)
}

///|
/// Returns full override provenance for every formatting key at `utf16_offset`.
pub fn DocxCollabDoc::item_format_provenance(
  self : DocxCollabDoc,
  story_id : String,
  utf16_offset : Int32,
) -> Array[FormatProvenance] raise DocxError {
  let s = self.require_opened_story(story_id)
  let text = self.story_text(s)
  let item_id = match text.sticky_index(utf16_offset, assoc=@yrs.Assoc::After) {
    Some(si) =>
      match si.id() {
        Some(id) => yrs_id_key(id)
        None => return []
      }
    None => return []
  }
  let per_key = match s.item_formats.get(item_id) {
    Some(m) => m
    None => return []
  }
  let result : Array[FormatProvenance] = []
  let keys : Array[String] = []
  for k, _ in per_key {
    keys.push(k)
  }
  keys.sort()
  for k in keys {
    match resolve_item_key_provenance(s, item_id, k) {
      Some(p) => result.push(p)
      None => ()
    }
  }
  result
}

///|
/// Projects a story into coalesced `NormalizedRun`s merging adjacent characters
/// that share identical paragraph ID, resolved tri-state semantic attributes,
/// and verbatim opaque attributes.
pub fn DocxCollabDoc::normalized_runs(
  self : DocxCollabDoc,
  story_id : String,
) -> Array[NormalizedRun] raise DocxError {
  let s = self.require_opened_story(story_id)
  let text = self.story_text(s)
  let runs : Array[NormalizedRun] = []
  let segs = self.story_segments(story_id)
  for seg in segs {
    match seg {
      TextRun(para_id~, raw_start~, raw_end~, text=chunk_text) => {
        let mut pos = 0
        let n = chunk_text.length()
        while pos < n {
          let step = if is_high_surrogate(chunk_text.code_unit_at(pos).to_int()) &&
            pos + 1 < n {
            2
          } else {
            1
          }
          let abs_off = raw_start + pos
          let item_key = match
            text.sticky_index(abs_off, assoc=@yrs.Assoc::After) {
            Some(si) =>
              match si.id() {
                Some(id) => yrs_id_key(id)
                None => ""
              }
            None => ""
          }
          let (attrs, opaque_attrs) = if item_key.is_empty() {
            ([], [])
          } else {
            resolve_item_attrs(s, item_key)
          }
          let slice = chunk_text[pos:pos + step].to_owned()
          if !runs.is_empty() {
            let last_idx = runs.length() - 1
            let last = runs[last_idx]
            if last.para_id == para_id &&
              same_attrs(last.attrs, attrs) &&
              same_opaque_attrs(last.opaque_attrs, opaque_attrs) {
              runs[last_idx] = {
                para_id: last.para_id,
                text: last.text + slice,
                attrs: last.attrs,
                opaque_attrs: last.opaque_attrs,
              }
              pos = pos + step
              continue
            }
          }
          runs.push({ para_id, text: slice, attrs, opaque_attrs, })
          pos = pos + step
        }
        let _ = raw_end
      }
      _ => ()
    }
  }
  runs
}
