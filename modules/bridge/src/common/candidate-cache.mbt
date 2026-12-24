///|
pub struct CachedCandidate {
  id : String
  base_revision : Int32
  bytes : Bytes
  summary : Json
}

///|
/// Bounded cache holding up to two dry-run batch candidates for confirmation or diffing.
pub struct CandidateCache {
  max_entries : Int32
  mut next_id : Int32
  entries : Array[CachedCandidate]
}

///|
pub fn CandidateCache::new(max_entries~ : Int32 = 2) -> CandidateCache {
  { max_entries: max_entries.max(1).min(4), next_id: 1, entries: [], }
}

///|
pub fn CandidateCache::store(
  self : CandidateCache,
  base_revision : Int32,
  bytes : Bytes,
  summary : Json,
) -> String {
  let id = "cand-" + self.next_id.to_string()
  self.next_id += 1
  if self.entries.length() >= self.max_entries {
    ignore(self.entries.remove(0))
  }
  self.entries.push({ id, base_revision, bytes, summary, })
  id
}

///|
pub fn CandidateCache::get(
  self : CandidateCache,
  id : String,
) -> CachedCandidate? {
  self.entries.iter().find_first(entry => entry.id == id)
}

///|
pub fn CandidateCache::take(
  self : CandidateCache,
  id : String,
  expected_revision : Int32,
) -> CachedCandidate raise @failure.Failure {
  guard self.entries.search_by(entry => entry.id == id) is Some(index) else {
    @failure.reject(
      "stale-candidate", "Preview candidate expired or does not exist; preview again",
    )
  }
  let entry = self.entries[index]
  guard entry.base_revision == expected_revision else {
    ignore(self.entries.remove(index))
    @failure.reject(
      "stale-revision", "Document changed since preview; preview again",
    )
  }
  ignore(self.entries.remove(index))
  entry
}

///|
pub fn CandidateCache::clear(self : CandidateCache) -> Unit {
  self.entries.clear()
}
