///|
pub struct CachedCandidate {
  id : String
  base_revision : Int32
  bytes : Bytes
  summary : Json
  fingerprint : String
  changed : Bool
  output_digest : String
}

///|
/// Bounded cache holding up to two dry-run batch candidates for confirmation or diffing.
pub struct CandidateCache {
  max_entries : Int32
  mut next_id : Int32
  entries : Array[CachedCandidate]
}

///|
priv struct HashPair {
  mut h1 : UInt64
  mut h2 : UInt64
  mut count : UInt64
}

///|
fn HashPair::new() -> HashPair {
  { h1: 0xcbf29ce484222325UL, h2: 0x84222325cbf29ce4UL, count: 0UL, }
}

///|
fn HashPair::feed_u64(self : HashPair, v : UInt64) -> Unit {
  let prime = 0x100000001b3UL
  self.h1 = (self.h1 ^ v) * prime
  self.h2 = (self.h2 ^ (v + self.count * 31UL)) * prime
  self.count += 1UL
}

///|
fn HashPair::feed_bytes(self : HashPair, bytes : Bytes) -> Unit {
  self.feed_u64(0x42UL)
  self.feed_u64(bytes.length().to_uint64())
  for i = 0; i < bytes.length(); i = i + 1 {
    self.feed_u64(bytes[i].to_int().to_uint64())
  }
}

///|
fn HashPair::feed_str(self : HashPair, s : String) -> Unit {
  self.feed_u64(0x53UL)
  self.feed_u64(s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    self.feed_u64(s[i].to_int().to_uint64())
  }
}

///|
fn lex_compare_keys(a : String, b : String) -> Int32 {
  let n = a.length().min(b.length())
  for i = 0; i < n; i = i + 1 {
    if a[i] != b[i] {
      return if a[i] < b[i] { -1 } else { 1 }
    }
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
fn HashPair::feed_json(self : HashPair, value : Json) -> Unit {
  match value {
    Null => self.feed_u64(0x4eUL)
    False => self.feed_u64(0x46UL)
    True => self.feed_u64(0x54UL)
    Number(n, repr~) => {
      self.feed_u64(0x44UL)
      self.feed_str(repr.unwrap_or(n.to_string()))
    }
    String(s) => self.feed_str(s)
    Array(items) => {
      self.feed_u64(0x41UL)
      self.feed_u64(items.length().to_uint64())
      for item in items {
        self.feed_json(item)
      }
    }
    Object(map) => {
      self.feed_u64(0x4fUL)
      self.feed_u64(map.length().to_uint64())
      let keys = map.keys().to_array()
      keys.sort_by(lex_compare_keys)
      for key in keys {
        self.feed_str(key)
        self.feed_json(map[key])
      }
    }
  }
}

///|
fn HashPair::finish(self : HashPair) -> String {
  "\{self.count}:\{self.h1}:\{self.h2}"
}

///|
/// Length-prefixed dual 64-bit FNV-1a digest over raw document bytes.
pub fn bytes_digest(bytes : Bytes) -> String {
  let h = HashPair::new()
  h.feed_bytes(bytes)
  h.finish()
}

///|
/// Order-preserving, length-prefixed fingerprint over canonicalized commands, attachments, and options.
pub fn candidate_fingerprint(
  commands : Array[Json],
  attachments : Array[Bytes],
  options : Json,
) -> String {
  let h = HashPair::new()
  h.feed_str("commands")
  h.feed_json(Json::array(commands))
  h.feed_str("attachments")
  h.feed_u64(attachments.length().to_uint64())
  for attachment in attachments {
    h.feed_bytes(attachment)
  }
  h.feed_str("options")
  h.feed_json(options)
  h.finish()
}

///|
pub fn profile_to_json(profile : Map[String, String]) -> Json {
  let out : Map[String, Json] = Map([])
  for k, v in profile {
    out[k] = Json(v)
  }
  Json::object(out)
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
  fingerprint : String,
  changed : Bool,
) -> String {
  let id = "cand-" + self.next_id.to_string()
  self.next_id += 1
  if self.entries.length() >= self.max_entries {
    ignore(self.entries.remove(0))
  }
  let output_digest = bytes_digest(bytes)
  self.entries.push({
    id,
    base_revision,
    bytes,
    summary,
    fingerprint,
    changed,
    output_digest,
  })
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
/// Validates candidate existence, base revision, and execution fingerprint without removing on mismatch.
pub fn CandidateCache::verify(
  self : CandidateCache,
  id : String,
  expected_revision : Int32,
  expected_fingerprint : String,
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
  guard entry.fingerprint == expected_fingerprint else {
    @failure.reject(
      "candidate-mismatch", "Confirm request does not match previewed candidate; preview again",
    )
  }
  entry
}

///|
pub fn CandidateCache::take(
  self : CandidateCache,
  id : String,
  expected_revision : Int32,
  expected_fingerprint : String,
) -> CachedCandidate raise @failure.Failure {
  let entry = self.verify(id, expected_revision, expected_fingerprint)
  if self.entries.search_by(e => e.id == id) is Some(index) {
    ignore(self.entries.remove(index))
  }
  entry
}

///|
pub fn CandidateCache::remove(self : CandidateCache, id : String) -> Unit {
  if self.entries.search_by(entry => entry.id == id) is Some(index) {
    ignore(self.entries.remove(index))
  }
}

///|
pub fn CandidateCache::clear(self : CandidateCache) -> Unit {
  self.entries.clear()
}
