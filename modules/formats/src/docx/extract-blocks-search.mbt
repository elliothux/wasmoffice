///|
const ExtractedBlocksWindowCap : Int32 = 256

///|
fn ExtractedBlocksCache::total_count(self : ExtractedBlocksCache) -> Int32 {
  self.base_index + self.blocks.length()
}

///|
fn ExtractedBlocksCache::block_at(
  self : ExtractedBlocksCache,
  index : Int32,
) -> ExtractedBlock {
  self.blocks[index - self.base_index]
}

///|
fn ExtractedBlocksCache::compact_before(
  self : ExtractedBlocksCache,
  keep_from : Int32,
) -> Unit {
  if keep_from <= self.base_index {
    return
  }
  let drop = (keep_from - self.base_index).min(self.blocks.length())
  if drop <= 0 {
    return
  }
  if drop >= self.blocks.length() {
    self.blocks.clear()
  } else {
    self.blocks = self.blocks[drop:].to_owned()
  }
  self.base_index += drop
}

///|
fn ExtractedBlocksCache::ensure_until(
  self : ExtractedBlocksCache,
  session : Session,
  target_count : Int64,
  window_start~ : Int32 = 0,
) -> Unit {
  while !self.complete && self.total_count().to_int64() < target_count {
    ignore(self.step_one_block(session))
    if self.base_index < window_start &&
      self.blocks.length() >= ExtractedBlocksWindowCap {
      self.compact_before(window_start)
    }
  }
}

///|
fn Session::blocks_cursor(
  self : Session,
  start_index~ : Int32 = 0,
  include_headers_footers~ : Bool,
  include_footnotes~ : Bool,
  include_comments~ : Bool,
  include_deleted~ : Bool,
) -> ExtractedBlocksCache raise @failure.Failure {
  let document = self.document()
  let policy_key = "\{include_headers_footers}:\{include_footnotes}:\{include_comments}:\{include_deleted}"
  if self.extracted_blocks_cache is Some(cache) &&
    cache.revision == self.revision &&
    cache.content_revision == self.content_revision &&
    cache.policy_key == policy_key &&
    physical_equal(cache.document, document) &&
    physical_equal(cache.parts, self.parts) &&
    start_index >= cache.base_index {
    return cache
  }
  let cache = self.new_blocks_cursor(
    include_headers_footers~,
    include_footnotes~,
    include_comments~,
    include_deleted~,
  )
  self.extracted_blocks_cache = Some(cache)
  cache
}

///|
/// Extracts bounded, ordered structured blocks from the DOCX document without mutating state.
pub fn Session::extract_blocks(
  self : Session,
  start_index~ : Int32 = 0,
  limit~ : Int32 = 64,
  max_bytes~ : Int32 = 1_048_576,
  include_headers_footers~ : Bool = false,
  include_footnotes~ : Bool = false,
  include_comments~ : Bool = false,
  include_deleted~ : Bool = false,
) -> Json raise @failure.Failure {
  ignore(self.document())
  guard start_index >= 0 else {
    @failure.reject("invalid-operation", "start_index must be non-negative")
  }
  guard limit >= 1 && limit <= 256 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 256")
  }
  guard max_bytes >= 1 && max_bytes <= 1_048_576 else {
    @failure.reject(
      "invalid-operation", "max_bytes must be between 1 and 1048576",
    )
  }
  let cursor_cache = self.blocks_cursor(
    start_index~,
    include_headers_footers~,
    include_footnotes~,
    include_comments~,
    include_deleted~,
  )
  if start_index > cursor_cache.base_index {
    cursor_cache.compact_before(start_index)
  }
  // A-08: Only materialize up to start_index + limit (+ 1 to know if more exist).
  let needed = start_index.to_int64() + limit.to_int64() + 1L
  cursor_cache.ensure_until(self, needed, window_start=start_index)
  let total = cursor_cache.total_count()
  if start_index >= total {
    self.extracted_blocks_cache = None
    return {
      "blocks": Json::array([]),
      "nextIndex": total,
      "done": true,
      "truncated": false,
      "endReason": "end-of-document",
      "revision": self.revision,
    }
  }
  let emitted : Array[Json] = []
  let mut used_bytes = 2
  let mut cursor = start_index
  let mut hit_max_bytes = false
  while cursor < total && emitted.length() < limit {
    let block_json = cursor_cache.block_at(cursor).to_json()
    let encoded_len = @utf8.encode(block_json.stringify()).length() +
      (if emitted.is_empty() { 0 } else { 1 })
    if used_bytes + encoded_len > max_bytes {
      if emitted.is_empty() {
        @failure.reject(
          "limit-exceeded", "Extracted block exceeds max_bytes budget",
        )
      }
      hit_max_bytes = true
      break
    }
    used_bytes += encoded_len
    emitted.push(block_json)
    cursor += 1
  }
  let done = cursor_cache.complete && cursor >= cursor_cache.total_count()
  if done {
    self.extracted_blocks_cache = None
  } else {
    cursor_cache.compact_before(cursor)
  }
  let truncated = !done
  let end_reason = if done {
    "end-of-document"
  } else if hit_max_bytes {
    "max-bytes"
  } else {
    "limit"
  }
  {
    "blocks": Json::array(emitted),
    "nextIndex": cursor,
    "done": done,
    "truncated": truncated,
    "endReason": end_reason,
    "revision": self.revision,
  }
}

///|
fn bounded_excerpt(text : String, start : Int32, end : Int32) -> String {
  let boundaries = @layout.grapheme_boundaries(text)
  let raw_start = (start - 24).max(0)
  let raw_end = (end + 48).min(start + 120).min(text.length())
  let mut safe_start = 0
  for b in boundaries {
    if b <= raw_start {
      safe_start = b
    } else {
      break
    }
  }
  let mut safe_end = text.length()
  for b in boundaries {
    if b >= raw_end {
      safe_end = b
      break
    }
  }
  text[safe_start:safe_end].to_owned()
}

///|
/// Searches structured blocks literally with cross-run matching and UTF-16 block anchors.
pub fn Session::search_structured(
  self : Session,
  query : String,
  match_case~ : Bool = false,
  limit~ : Int32 = 50,
  include_headers_footers~ : Bool = false,
  include_footnotes~ : Bool = false,
) -> Json raise @failure.Failure {
  ignore(self.document())
  guard limit >= 1 && limit <= 1000 else {
    @failure.reject("invalid-operation", "limit must be between 1 and 1000")
  }
  guard !query.is_empty() &&
    query.length() <= TextCommandUnits &&
    @xml.valid_text(
      query.replace_all(old="\u000b", new="").replace_all(old="\u000c", new=""),
    ) else {
    @failure.reject(
      "invalid-operation", "Search requires bounded nonempty literal text",
    )
  }
  let pattern = @layout.LiteralPattern::new(
    query,
    match_case~,
    whole_word=false,
  )
  // Use a transient local cursor so search never pollutes or retains blocks on the session.
  let search_cursor = self.new_blocks_cursor(
    include_headers_footers~,
    include_footnotes~,
    include_comments=false,
    include_deleted=false,
  )
  let hits : Array[Json] = []
  let mut truncated = false
  let mut block_index = 0
  while !truncated {
    search_cursor.ensure_until(
      self,
      block_index.to_int64() + 1L,
      window_start=block_index,
    )
    if block_index >= search_cursor.total_count() {
      break
    }
    let block = search_cursor.block_at(block_index)
    search_cursor.compact_before(block_index + 1)
    if !block.text.is_empty() {
      for (start, end) in pattern.matches(block.text) {
        if hits.length() >= limit {
          truncated = true
          break
        }
        let anchor : BlockAnchor = {
          kind: "docx",
          part: block.part,
          path: block.path,
          startUtf16: start,
          endUtf16: end,
        }
        hits.push({
          "blockIndex": Json(block_index),
          "kind": Json(block.kind),
          "story": Json(block.story),
          "part": Json(block.part),
          "path": ToJson::to_json(block.path),
          "startUtf16": Json(start),
          "endUtf16": Json(end),
          "matchText": Json(block.text[start:end].to_owned()),
          "excerpt": Json(bounded_excerpt(block.text, start, end)),
          "anchor": ToJson::to_json(anchor),
        })
      }
    }
    block_index += 1
  }
  {
    "hits": Json::array(hits),
    "truncated": truncated,
    "endReason": if truncated {
      "limit"
    } else {
      "end-of-document"
    },
    "revision": self.revision,
  }
}
