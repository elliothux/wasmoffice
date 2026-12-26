///|
/// Story stream projection, UTF-16 boundary checks, observed item capture,
/// and `StoryPoint` / `StoryRange` sticky anchor resolution.

///|
/// Reads the story's Yrs `Text` object (only touches this story's root).
fn DocxCollabDoc::story_text(
  self : DocxCollabDoc,
  story : StoryState,
) -> @yrs.Text {
  self.collab.raw().get_or_insert_text(story.crdt_root)
}

///|
/// Returns the raw UTF-16 + embed length of a story stream.
pub fn DocxCollabDoc::story_stream_len(
  self : DocxCollabDoc,
  story_id : String,
) -> Int32 raise DocxError {
  let s = self.require_opened_story(story_id)
  self.story_text(s).length()
}

///|
/// Returns the plain text inside a story stream (skipping atomic embed markers).
pub fn DocxCollabDoc::story_plain_text(
  self : DocxCollabDoc,
  story_id : String,
) -> String raise DocxError {
  let s = self.require_opened_story(story_id)
  self.story_text(s).get_string()
}

///|
/// Returns true if the UTF-16 code unit at `raw_offset` splits a surrogate pair
/// in the story's Yrs text stream.
fn assert_stream_utf16_boundary(
  text : @yrs.Text,
  raw_offset : Int32,
) -> Unit raise DocxError {
  let total = text.length()
  guard raw_offset >= 0 && raw_offset <= total else {
    raise DocxError(
      code=Conflict,
      message="Stream offset \{raw_offset} out of bounds 0..\{total}",
    )
  }
  if raw_offset == 0 || raw_offset == total {
    return
  }
  let deltas = text.to_delta()
  let mut cursor = 0
  for chunk in deltas {
    match chunk.insert {
      @yrs.Out::Value(@yrs.Any::String(s)) => {
        let len = s.length()
        if raw_offset > cursor && raw_offset < cursor + len {
          assert_utf16_boundary(s, raw_offset - cursor)
          return
        }
        cursor = cursor + len
        if raw_offset == cursor {
          return
        }
      }
      _ => {
        cursor = cursor + 1
        if raw_offset <= cursor {
          return
        }
      }
    }
  }
}

///|
/// Validates that `raw_offset` is a legal UTF-16 boundary (never splitting a
/// surrogate pair) for any story length. Fast-paths `0` and `total`.
fn assert_fast_utf16_boundary(
  text : @yrs.Text,
  raw_offset : Int32,
) -> Unit raise DocxError {
  assert_stream_utf16_boundary(text, raw_offset)
}

///|
fn extract_embed_meta(obj : @yrs.Any) -> (String, String)? {
  match obj {
    @yrs.Any::Object(fields) => {
      let mut kind : String? = None
      let mut id : String? = None
      for pair in fields {
        if pair.0 == EmbedKindKey {
          match pair.1 {
            @yrs.Any::String(k) => kind = Some(k)
            _ => ()
          }
        } else if pair.0 == EmbedIdKey {
          match pair.1 {
            @yrs.Any::String(i) => id = Some(i)
            _ => ()
          }
        }
      }
      match (kind, id) {
        (Some(k), Some(i)) => Some((k, i))
        _ => None
      }
    }
    _ => None
  }
}

///|
/// Projects a story stream into ordered text runs, paragraph boundary markers,
/// and atomic table/embed slot markers.
pub fn DocxCollabDoc::story_segments(
  self : DocxCollabDoc,
  story_id : String,
) -> Array[StreamSegment] raise DocxError {
  let s = self.require_opened_story(story_id)
  let text = self.story_text(s)
  let segments : Array[StreamSegment] = []
  let mut cur_para = s.initial_para_id
  let mut raw_pos = 0
  for chunk in text.to_delta() {
    match chunk.insert {
      @yrs.Out::Value(@yrs.Any::String(str)) => {
        let len = str.length()
        if len > 0 {
          segments.push(
            TextRun(
              para_id=cur_para,
              raw_start=raw_pos,
              raw_end=raw_pos + len,
              text=str,
            ),
          )
          raw_pos = raw_pos + len
        }
      }
      @yrs.Out::Value(embed) => {
        match extract_embed_meta(embed) {
          Some((k, id)) if k == EmbedKindPara => {
            cur_para = id
            segments.push(ParaMarker(para_id=id, raw_offset=raw_pos))
          }
          Some((k, id)) =>
            segments.push(SlotMarker(slot_id=id, kind=k, raw_offset=raw_pos))
          None =>
            segments.push(
              SlotMarker(
                slot_id="__unknown__",
                kind="embed",
                raw_offset=raw_pos,
              ),
            )
        }
        raw_pos = raw_pos + 1
      }
      _ => raw_pos = raw_pos + 1
    }
  }
  segments
}

///|
/// Returns the paragraph ID covering `raw_offset` inside `story_id`.
fn DocxCollabDoc::para_at_raw_offset(
  self : DocxCollabDoc,
  story : StoryState,
  raw_offset : Int32,
) -> String {
  let text = self.story_text(story)
  if raw_offset == 0 || story.para_order.length() <= 1 {
    return story.initial_para_id
  }
  let mut cur_para = story.initial_para_id
  let mut pos = 0
  for chunk in text.to_delta() {
    match chunk.insert {
      @yrs.Out::Value(@yrs.Any::String(str)) => {
        let len = str.length()
        if raw_offset < pos + len {
          return cur_para
        }
        pos = pos + len
      }
      @yrs.Out::Value(embed) => {
        match extract_embed_meta(embed) {
          Some((k, id)) if k == EmbedKindPara =>
            if raw_offset >= pos {
              cur_para = id
            }
          _ => ()
        }
        if raw_offset == pos {
          return cur_para
        }
        pos = pos + 1
      }
      _ => pos = pos + 1
    }
  }
  cur_para
}

///|
/// Extracts the text slice inside `[start_utf16, end_utf16)` of `story_id`.
fn DocxCollabDoc::slice_stream_text(
  self : DocxCollabDoc,
  story : StoryState,
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> String {
  if end_utf16 <= start_utf16 {
    return ""
  }
  let text = self.story_text(story)
  let sb = StringBuilder()
  let mut pos = 0
  for chunk in text.to_delta() {
    match chunk.insert {
      @yrs.Out::Value(@yrs.Any::String(str)) => {
        let len = str.length()
        let c_start = pos
        let c_end = pos + len
        if c_end > start_utf16 && c_start < end_utf16 {
          let lo = if start_utf16 > c_start { start_utf16 - c_start } else { 0 }
          let hi = if end_utf16 < c_end { end_utf16 - c_start } else { len }
          sb.write_string(str[lo:hi].to_owned())
        }
        pos = c_end
        if pos >= end_utf16 {
          break
        }
      }
      _ => {
        pos = pos + 1
        if pos >= end_utf16 {
          break
        }
      }
    }
  }
  sb.to_string()
}

///|
/// Captures the exact Yrs item IDs (`"<client>:<clock>"`) covering `[start_utf16, end_utf16)`.
pub fn DocxCollabDoc::capture_observed_items(
  self : DocxCollabDoc,
  story_id : String,
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> Array[String] raise DocxError {
  let s = self.require_opened_story(story_id)
  let text = self.story_text(s)
  let total = text.length()
  guard start_utf16 >= 0 && end_utf16 >= start_utf16 && end_utf16 <= total else {
    raise DocxError(
      code=Conflict,
      message="Observed range [\{start_utf16}, \{end_utf16}) out of bounds 0..\{total}",
    )
  }
  let items : Array[String] = []
  let mut i = start_utf16
  while i < end_utf16 {
    match text.sticky_index(i, assoc=@yrs.Assoc::After) {
      Some(si) =>
        match si.id() {
          Some(id) => items.push(yrs_id_key(id))
          None => ()
        }
      None => ()
    }
    i = i + 1
  }
  items
}

///|
/// Deletes ONLY the currently alive items listed in `observed_items`.
/// Newly inserted peer text inside the same range is strictly preserved.
fn DocxCollabDoc::delete_observed_items(
  self : DocxCollabDoc,
  story : StoryState,
  observed_items : Array[String],
) -> Int32 {
  if observed_items.is_empty() {
    return 0
  }
  let ds = self.current_delete_set()
  let yrs_doc = self.collab.raw()
  let expected_branch = @yrs.BranchId::Root(story.crdt_root)
  let offsets : Array[Int32] = []
  for key in observed_items {
    match parse_yrs_id_key(key) {
      Some(id) =>
        if !ds.contains(id) {
          let si = @yrs.StickyIndex::StickyIndex(
            scope=@yrs.IndexScope::Relative(id),
            assoc=@yrs.Assoc::After,
          )
          match si.get_offset(yrs_doc) {
            Some(off) if off.branch == expected_branch =>
              offsets.push(off.index)
            _ => ()
          }
        }
      None => ()
    }
  }
  if offsets.is_empty() {
    return 0
  }
  // Sort ascending, deduplicate, and delete contiguous runs from highest to lowest.
  offsets.sort()
  let dedup : Array[Int32] = []
  for o in offsets {
    if dedup.is_empty() || dedup[dedup.length() - 1] != o {
      dedup.push(o)
    }
  }
  let runs : Array[(Int32, Int32)] = []
  let mut run_start = dedup[0]
  let mut run_len = 1
  for idx in 1..<dedup.length() {
    let cur = dedup[idx]
    if cur == run_start + run_len {
      run_len = run_len + 1
    } else {
      runs.push((run_start, run_len))
      run_start = cur
      run_len = 1
    }
  }
  runs.push((run_start, run_len))
  let text = self.story_text(story)
  let mut deleted_units = 0
  let _ = yrs_doc.transact(
    _tx => {
      let mut r = runs.length() - 1
      while r >= 0 {
        let (start, len) = runs[r]
        text.remove_range(start, len)
        deleted_units = deleted_units + len
        r = r - 1
      }
    },
    origin=origin_review_decision,
  ) catch {
    _ => ()
  }
  self.invalidate_ds_cache()
  deleted_units
}

///|
/// Creates a sticky `StoryPoint` at `utf16_offset` inside `story_id`.
pub fn DocxCollabDoc::create_point(
  self : DocxCollabDoc,
  story_id : String,
  utf16_offset : Int32,
  affinity : Affinity,
) -> StoryPoint raise DocxError {
  let s = self.require_opened_story(story_id)
  let text = self.story_text(s)
  let total = text.length()
  assert_fast_utf16_boundary(text, utf16_offset)
  let left = if utf16_offset > 0 {
    match text.sticky_index(utf16_offset, assoc=@yrs.Assoc::Before) {
      Some(si) => Some(encode_sticky_token(si))
      None => None
    }
  } else {
    None
  }
  let right = if utf16_offset < total {
    match text.sticky_index(utf16_offset, assoc=@yrs.Assoc::After) {
      Some(si) => Some(encode_sticky_token(si))
      None => None
    }
  } else {
    None
  }
  let anchor_para_id = self.para_at_raw_offset(s, utf16_offset)
  {
    generation: self.generation,
    story_id,
    left,
    right,
    affinity,
    anchor_para_id,
  }
}

///|
/// Creates a sticky `StoryRange` whose start sticks right (`After`) and end
/// sticks left (`Before`) so outer typing never expands the range.
pub fn DocxCollabDoc::create_range(
  self : DocxCollabDoc,
  story_id : String,
  start_utf16 : Int32,
  end_utf16 : Int32,
) -> StoryRange raise DocxError {
  guard start_utf16 >= 0 && end_utf16 >= start_utf16 else {
    raise DocxError(
      code=Conflict,
      message="Invalid range [\{start_utf16}, \{end_utf16})",
    )
  }
  let start = self.create_point(story_id, start_utf16, After)
  let end = self.create_point(story_id, end_utf16, Before)
  { start, end, }
}

///|
fn DocxCollabDoc::resolve_token_offset(
  self : DocxCollabDoc,
  story : StoryState,
  token : String,
) -> (Int32, Bool)? {
  match decode_sticky_token(token) {
    Some(si) => {
      let ds = self.current_delete_set()
      let is_deleted = match si.id() {
        Some(id) => ds.contains(id)
        None => false
      }
      let expected_branch = @yrs.BranchId::Root(story.crdt_root)
      match si.get_offset(self.collab.raw()) {
        Some(off) if off.branch == expected_branch =>
          Some((off.index, is_deleted))
        _ => None
      }
    }
    None => None
  }
}

///|
/// Resolves a `StoryPoint` against the current CRDT state.
/// Never jumps across paragraphs if both neighbors are deleted.
pub fn DocxCollabDoc::resolve_point(
  self : DocxCollabDoc,
  point : StoryPoint,
) -> AnchorStatus {
  if point.generation != self.generation {
    return Invalid(
      code=WrongGeneration,
      reason="Anchor generation '\{point.generation}' != document generation '\{self.generation}'",
    )
  }
  let s = match self.stories.get(point.story_id) {
    Some(st) => st
    None =>
      return Invalid(
        code=Unsupported,
        reason="Story '\{point.story_id}' not found",
      )
  }
  if !s.opened {
    return Invalid(
      code=Forbidden,
      reason="Story '\{point.story_id}' is unopened",
    )
  }
  let expected_para = self.resolve_para_alias(point.anchor_para_id)
  if s.deleted_paras.get(expected_para) == Some(true) {
    return Orphaned(
      story_id=point.story_id,
      last_para_id=expected_para,
      reason="Anchor paragraph was deleted",
    )
  }
  let (primary, fallback) = match point.affinity {
    After => (point.right, point.left)
    Before => (point.left, point.right)
  }
  let mut primary_res : (Int32, Bool)? = None
  match primary {
    Some(tok) => {
      primary_res = self.resolve_token_offset(s, tok)
      match primary_res {
        Some((off, false)) => {
          let cur_para = self.para_at_raw_offset(s, off)
          if self.resolve_para_alias(cur_para) == expected_para ||
            s.para_order.length() == 1 {
            return Resolved(
              story_id=point.story_id,
              para_id=expected_para,
              utf16_offset=off,
              approx_boundary=false,
            )
          }
        }
        _ => ()
      }
    }
    None => ()
  }
  match fallback {
    Some(tok) =>
      match self.resolve_token_offset(s, tok) {
        Some((off, false)) => {
          let cur_para = self.para_at_raw_offset(s, off)
          if self.resolve_para_alias(cur_para) == expected_para ||
            s.para_order.length() == 1 {
            return Resolved(
              story_id=point.story_id,
              para_id=expected_para,
              utf16_offset=off,
              approx_boundary=true,
            )
          }
        }
        Some((off, true)) => {
          let cur_para = self.para_at_raw_offset(s, off)
          if self.resolve_para_alias(cur_para) == expected_para ||
            s.para_order.length() == 1 {
            // Both neighbors deleted: return surviving boundary in SAME paragraph only.
            return Resolved(
              story_id=point.story_id,
              para_id=expected_para,
              utf16_offset=off,
              approx_boundary=true,
            )
          }
        }
        None => ()
      }
    None => ()
  }
  match primary_res {
    Some((off, true)) => {
      let cur_para = self.para_at_raw_offset(s, off)
      if self.resolve_para_alias(cur_para) == expected_para ||
        s.para_order.length() == 1 {
        return Resolved(
          story_id=point.story_id,
          para_id=expected_para,
          utf16_offset=off,
          approx_boundary=true,
        )
      }
    }
    _ => ()
  }
  Orphaned(
    story_id=point.story_id,
    last_para_id=expected_para,
    reason="Both anchor neighbors deleted or outside original paragraph",
  )
}

///|
/// Resolves a `StoryRange` strictly inside its owning story and paragraph.
pub fn DocxCollabDoc::resolve_range(
  self : DocxCollabDoc,
  range : StoryRange,
  context_snippet~ : String = "",
) -> RangeStatus {
  if range.start.generation != self.generation ||
    range.end.generation != self.generation {
    return InvalidRange(
      code=WrongGeneration,
      reason="Range generation mismatch",
    )
  }
  if range.start.story_id != range.end.story_id {
    return InvalidRange(code=Conflict, reason="Range spans different stories")
  }
  let s = match self.stories.get(range.start.story_id) {
    Some(st) if st.opened => st
    Some(_) =>
      return InvalidRange(code=Forbidden, reason="Range story is unopened")
    None =>
      return InvalidRange(code=Unsupported, reason="Range story not found")
  }
  let start_res = self.resolve_point(range.start)
  let end_res = self.resolve_point(range.end)
  match (start_res, end_res) {
    (Resolved(utf16_offset=so, para_id=sp, ..), Resolved(utf16_offset=eo, ..)) =>
      if eo <= so {
        OrphanedRange(
          story_id=range.start.story_id,
          last_para_id=sp,
          context_snippet~,
          reason="Target text completely deleted",
        )
      } else {
        let slice = self.slice_stream_text(s, so, eo)
        if slice.is_empty() {
          OrphanedRange(
            story_id=range.start.story_id,
            last_para_id=sp,
            context_snippet~,
            reason="Target text completely deleted",
          )
        } else {
          ResolvedRange(
            story_id=range.start.story_id,
            para_id=sp,
            start_utf16=so,
            end_utf16=eo,
            text=slice,
          )
        }
      }
    _ =>
      OrphanedRange(
        story_id=range.start.story_id,
        last_para_id=self.resolve_para_alias(range.start.anchor_para_id),
        context_snippet~,
        reason="Range anchor could not be resolved in original paragraph",
      )
  }
}
