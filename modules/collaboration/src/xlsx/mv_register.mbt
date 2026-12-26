///|
/// MV-Register cell content conflict tracking, equal-value provenance merging,
/// authoritative-save blocking, explicit resolution requiring all candidate IDs,
/// and independent per-key cell style merging for P48 XLSX.

///|
/// Mutually exclusive content stored in a single spreadsheet cell.
#derive(Eq, Debug)
pub(all) enum CellContent {
  Empty
  Number(Double)
  Text(String)
  Bool(Bool)
  Error(String)
  Formula(FormulaAst)
}

///|
/// Canonical content key used to detect equal concurrent writes without conflict.
pub fn CellContent::canonical_key(self : CellContent) -> String {
  match self {
    Empty => "E"
    Number(n) => "N:" + n.to_string()
    Text(s) => "T:" + s
    Bool(b) => if b { "B:1" } else { "B:0" }
    Error(e) => "R:" + e
    Formula(ast) => "F:" + ast.canonical_key()
  }
}

///|
pub fn CellContent::estimated_bytes(self : CellContent) -> Int64 {
  match self {
    Empty | Bool(_) => 16L
    Number(_) => 24L
    Text(s) | Error(s) => estimate_string_bytes(s)
    Formula(ast) => ast.estimated_bytes()
  }
}

///|
/// One concurrent write candidate inside a cell's MV-Register.
#derive(Eq, Debug)
pub(all) struct CellCandidate {
  id : @crdt.OpId
  lamport : UInt64
  author_id : String
  content : CellContent
  /// Tracks all opId keys merged into this value when equal writes arrive concurrently.
  provenance : Array[String]
}

///|
pub fn CellCandidate::estimated_bytes(self : CellCandidate) -> Int64 {
  let mut total = 96L +
    estimate_string_bytes(self.id.replica_id) +
    estimate_string_bytes(self.author_id) +
    self.content.estimated_bytes()
  for p in self.provenance {
    total = total + estimate_string_bytes(p)
  }
  total
}

///|
/// Summary of an unresolved same-cell conflict that blocks authoritative save.
#derive(Eq, Debug)
pub(all) struct CellConflictInfo {
  cell : CellKey
  candidate_ids : Array[String]
  display_candidate_id : String
  distinct_values : Int32
}

///|
/// Per-cell MV-Register holding all unobserved concurrent write candidates.
pub struct CellRegister {
  candidates : Array[CellCandidate]
  /// Tracks opId keys already superseded by a later causal write or resolution,
  /// ensuring order-independent convergence when superseded writes arrive late.
  observed_tombstones : Map[String, Bool]
  mut last_resolved_by : String?
}

///|
pub fn CellRegister::new() -> CellRegister {
  { candidates: [], observed_tombstones: Map([]), last_resolved_by: None, }
}

///|
pub fn CellRegister::is_empty(self : CellRegister) -> Bool {
  self.candidates.is_empty()
}

///|
pub fn CellRegister::estimated_bytes(self : CellRegister) -> Int64 {
  let mut total = 64L
  for c in self.candidates {
    total = total + c.estimated_bytes()
  }
  total = total + self.observed_tombstones.length().to_int64() * 48L
  total
}

///|
/// Returns all active candidate `op_id` keys (sorted deterministically).
pub fn CellRegister::candidate_ids(self : CellRegister) -> Array[String] {
  let ids : Array[String] = []
  for c in self.candidates {
    let k = c.id.key()
    if !ids.contains(k) {
      ids.push(k)
    }
    for p in c.provenance {
      if !ids.contains(p) {
        ids.push(p)
      }
    }
  }
  ids.sort()
  ids
}

///|
/// Checks whether this cell already recorded a specific `op_id` (idempotent resend).
pub fn CellRegister::contains_op(self : CellRegister, op_key : String) -> Bool {
  for c in self.candidates {
    if c.id.key() == op_key || c.provenance.contains(op_key) {
      return true
    }
  }
  false
}

///|
/// Removes ONLY the candidate contributions explicitly listed in `observed_ids`.
/// Records every observed ID in `observed_tombstones` so late-arriving superseded
/// writes never resurrect as spurious conflicts.
fn CellRegister::remove_observed(
  self : CellRegister,
  observed_ids : Array[String],
) -> Unit {
  if observed_ids.is_empty() {
    return
  }
  for oid in observed_ids {
    self.observed_tombstones[oid] = true
  }
  if self.candidates.is_empty() {
    return
  }
  let kept : Array[CellCandidate] = []
  for c in self.candidates {
    let rem_prov : Array[String] = []
    for p in c.provenance {
      if !observed_ids.contains(p) {
        rem_prov.push(p)
      }
    }
    let own_key = c.id.key()
    if !rem_prov.is_empty() {
      kept.push({ ..c, provenance: rem_prov, })
    } else if !observed_ids.contains(own_key) {
      kept.push(c)
    }
  }
  self.candidates.clear()
  for c in kept {
    self.candidates.push(c)
  }
}

///|
/// Inserts a new candidate, merging equal values while retaining full provenance.
/// Ignores candidates already superseded in `observed_tombstones`.
fn CellRegister::insert_candidate(
  self : CellRegister,
  cand : CellCandidate,
) -> Unit {
  let op_key = cand.id.key()
  if self.observed_tombstones.contains(op_key) {
    return
  }
  let ckey = cand.content.canonical_key()
  for i in 0..<self.candidates.length() {
    let existing = self.candidates[i]
    if existing.id.key() == op_key || existing.provenance.contains(op_key) {
      return
    }
    if existing.content.canonical_key() == ckey {
      let merged_prov = existing.provenance.copy()
      for p in cand.provenance {
        if !merged_prov.contains(p) {
          merged_prov.push(p)
        }
      }
      if !merged_prov.contains(op_key) {
        merged_prov.push(op_key)
      }
      merged_prov.sort()
      // Keep the highest causal key as representative for total deterministic order.
      if @crdt.compare_causal_key(
          cand.lamport,
          cand.id,
          existing.lamport,
          existing.id,
        ) >
        0 {
        self.candidates[i] = { ..cand, provenance: merged_prov, }
      } else {
        self.candidates[i] = { ..existing, provenance: merged_prov, }
      }
      return
    }
  }
  let prov = cand.provenance.copy()
  if !prov.contains(op_key) {
    prov.push(op_key)
  }
  prov.sort()
  self.candidates.push({ ..cand, provenance: prov, })
}

///|
/// Applies a concurrent cell write removing only `observed_ids`.
pub fn CellRegister::apply_write(
  self : CellRegister,
  observed_ids : Array[String],
  cand : CellCandidate,
) -> Unit {
  self.remove_observed(observed_ids)
  self.insert_candidate(cand)
}

///|
/// Removes only the specified author's `op_id` contribution (used by personal undo).
/// Returns true if anything was removed.
pub fn CellRegister::remove_author_op(
  self : CellRegister,
  author_id : String,
  op_key : String,
) -> Bool {
  let mut removed = false
  let kept : Array[CellCandidate] = []
  for c in self.candidates {
    if c.id.key() == op_key && c.author_id == author_id {
      let rem_prov : Array[String] = []
      for p in c.provenance {
        if p != op_key {
          rem_prov.push(p)
        }
      }
      if !rem_prov.is_empty() {
        kept.push({ ..c, provenance: rem_prov, })
      }
      removed = true
    } else if c.provenance.contains(op_key) {
      let rem_prov : Array[String] = []
      for p in c.provenance {
        if p != op_key {
          rem_prov.push(p)
        }
      }
      if !rem_prov.is_empty() {
        kept.push({ ..c, provenance: rem_prov, })
      }
      removed = true
    } else {
      kept.push(c)
    }
  }
  if removed {
    self.candidates.clear()
    for c in kept {
      self.candidates.push(c)
    }
  }
  removed
}

///|
/// Explicitly resolves a conflict. Requires `observed_candidate_ids` to cover
/// ALL current active candidate IDs; otherwise returns `Err` forcing re-review.
pub fn CellRegister::resolve_conflict(
  self : CellRegister,
  observed_candidate_ids : Array[String],
  resolution : CellCandidate,
) -> Unit raise XlsxCollabError {
  let current = self.candidate_ids()
  for cid in current {
    if !observed_candidate_ids.contains(cid) {
      raise XlsxCollabError(
        code=Conflict,
        message="Resolution is stale: missing active candidate '\{cid}'; re-review required",
      )
    }
  }
  for cid in observed_candidate_ids {
    self.observed_tombstones[cid] = true
  }
  self.candidates.clear()
  self.insert_candidate(resolution)
  self.last_resolved_by = Some(resolution.id.key())
}

///|
/// Returns the deterministic display candidate chosen by highest causal key:
/// `(lamport, replica_id_utf8, counter, step)`.
pub fn CellRegister::display_candidate(self : CellRegister) -> CellCandidate? {
  if self.candidates.is_empty() {
    return None
  }
  let mut best = self.candidates[0]
  for i in 1..<self.candidates.length() {
    let c = self.candidates[i]
    if @crdt.compare_causal_key(c.lamport, c.id, best.lamport, best.id) > 0 {
      best = c
    }
  }
  Some(best)
}

///|
/// Returns the deterministic display content (or `Empty` if no candidates exist).
pub fn CellRegister::display_content(self : CellRegister) -> CellContent {
  match self.display_candidate() {
    Some(c) => c.content
    None => Empty
  }
}

///|
/// Returns the number of distinct values among current candidates.
pub fn CellRegister::distinct_value_count(self : CellRegister) -> Int32 {
  let seen : Array[String] = []
  for c in self.candidates {
    let ck = c.content.canonical_key()
    if !seen.contains(ck) {
      seen.push(ck)
    }
  }
  seen.length()
}

///|
/// True iff two or more distinct concurrent values exist (blocks authoritative save).
pub fn CellRegister::has_conflict(self : CellRegister) -> Bool {
  self.distinct_value_count() > 1
}

///|
/// Independent per-key style entry merged by deterministic causal LWW precedence.
#derive(Eq, Debug)
pub(all) struct StyleEntry {
  id : @crdt.OpId
  lamport : UInt64
  author_id : String
  value : String
}

///|
/// Per-cell independent style properties map. Distinct keys merge without conflict.
pub struct CellStyleMap {
  entries : Map[String, StyleEntry]
}

///|
pub fn CellStyleMap::new() -> CellStyleMap {
  { entries: Map([]), }
}

///|
pub fn CellStyleMap::estimated_bytes(self : CellStyleMap) -> Int64 {
  let mut total = 48L
  for k, e in self.entries {
    total = total +
      estimate_string_bytes(k) +
      estimate_string_bytes(e.value) +
      estimate_string_bytes(e.id.replica_id) +
      estimate_string_bytes(e.author_id) +
      48L
  }
  total
}

///|
/// Sets one independent style property using causal key LWW ordering.
pub fn CellStyleMap::set_property(
  self : CellStyleMap,
  prop_key : String,
  entry : StyleEntry,
) -> Bool {
  match self.entries.get(prop_key) {
    Some(existing) =>
      if @crdt.compare_causal_key(
          entry.lamport,
          entry.id,
          existing.lamport,
          existing.id,
        ) >
        0 {
        self.entries[prop_key] = entry
        true
      } else {
        false
      }
    None => {
      self.entries[prop_key] = entry
      true
    }
  }
}

///|
pub fn CellStyleMap::get_property(
  self : CellStyleMap,
  prop_key : String,
) -> String? {
  match self.entries.get(prop_key) {
    Some(e) => Some(e.value)
    None => None
  }
}

///|
pub fn CellStyleMap::canonical_digest(self : CellStyleMap) -> String {
  let keys : Array[String] = []
  for k, _ in self.entries {
    keys.push(k)
  }
  keys.sort()
  let sb = StringBuilder()
  for i in 0..<keys.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let k = keys[i]
    let v = self.entries.get(k).unwrap().value
    sb.write_string(k)
    sb.write_char('=')
    sb.write_string(v)
  }
  sb.to_string()
}
