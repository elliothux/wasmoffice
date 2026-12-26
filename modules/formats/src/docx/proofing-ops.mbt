///|
fn Session::build_proofing_fragment(
  self : Session,
  tree : WordTree,
  styles : Styles,
  child_index : Map[Int32, Int32],
  paragraph : Int32,
  doc_start : Int32,
  doc_end : Int32,
  language_override : String?,
) -> (Json, Int32, String) {
  let doc_text = tree.paragraph_plain_text(paragraph)
  let out = StringBuilder()
  let segments : Array[ProofingOffsetSegment] = []
  let mut doc_cursor = 0
  let mut frag_cursor = 0
  for item in tree.paragraph_texts(paragraph) {
    let raw = inline_text(tree.nodes[item.id])
    let len = raw.length()
    let item_start = doc_cursor
    let item_end = doc_cursor + len
    doc_cursor = item_end
    if item_end <= doc_start || item_start >= doc_end {
      continue
    }
    if tree.is_deleted_text_node(item) || raw == "\ufffc" {
      continue
    }
    let clip_start = item_start.max(doc_start)
    let clip_end = item_end.min(doc_end)
    if clip_end <= clip_start {
      continue
    }
    let piece = raw[clip_start - item_start:clip_end - item_start].to_owned()
    let piece_len = piece.length()
    out.write_string(piece)
    let seg_frag_start = frag_cursor
    let seg_frag_end = frag_cursor + piece_len
    frag_cursor = seg_frag_end
    if segments.last() is Some(prev) &&
      prev.paragraphEndUtf16 == clip_start &&
      prev.fragmentEndUtf16 == seg_frag_start {
      segments[segments.length() - 1] = {
        fragmentStartUtf16: prev.fragmentStartUtf16,
        fragmentEndUtf16: seg_frag_end,
        paragraphStartUtf16: prev.paragraphStartUtf16,
        paragraphEndUtf16: clip_end,
      }
    } else {
      segments.push({
        fragmentStartUtf16: seg_frag_start,
        fragmentEndUtf16: seg_frag_end,
        paragraphStartUtf16: clip_start,
        paragraphEndUtf16: clip_end,
      })
    }
  }
  let text = out.to_string()
  let lang = match language_override {
    Some(value) if !value.trim().is_empty() => value.trim().to_owned()
    _ => proofing_language_for_paragraph(styles, tree, paragraph, text)
  }
  let protected_reason = try {
    self.check_proofing_range_protection(
      tree,
      paragraph,
      doc_start,
      doc_end,
      doc_text,
      self.tracking_context is Some(_),
    )
    ""
  } catch {
    @failure.Failure(message~, ..) => message
  }
  let path = fast_structural_path(tree, child_index, paragraph)
  let fragment_id = "p:\{paragraph}:\{doc_start}-\{doc_end}"
  let json : Json = {
    "fragmentId": Json(fragment_id),
    "story": Json("main"),
    "part": Json(self.main),
    "paragraphId": Json(paragraph),
    "path": ToJson::to_json(path),
    "language": Json(lang),
    "text": Json(text),
    "docStartUtf16": Json(doc_start),
    "docEndUtf16": Json(doc_end),
    "segments": ToJson::to_json(segments),
    "editable": Json(protected_reason.is_empty()),
    "protectedReason": Json(protected_reason),
  }
  (json, text.length(), lang)
}

///|
/// Extracts only the explicitly selected range or bounded paragraph list for proofing.
pub fn Session::prepare_proofing_scope(
  self : Session,
  revision : Int32,
  request_id~ : String? = None,
  use_selection~ : Bool = false,
  paragraph_ids~ : Array[Int32]? = None,
  language~ : String? = None,
  max_paragraphs~ : Int32 = ProofingMaxParagraphs,
  max_chars~ : Int32 = ProofingMaxChars,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let req_id = check_proofing_request_id(request_id)
  if language is Some(lang) {
    guard lang.length() <= 64 &&
      @xml.valid_text(lang) &&
      !lang.iter().any(ch => ch < ' ') else {
      @failure.reject("invalid-operation", "Invalid proofing language")
    }
  }
  guard max_paragraphs >= 1 && max_paragraphs <= ProofingMaxParagraphs else {
    @failure.reject(
      "limit-exceeded",
      "Proofing paragraph budget must be between 1 and \{ProofingMaxParagraphs}",
    )
  }
  guard max_chars >= 1 && max_chars <= ProofingMaxChars else {
    @failure.reject(
      "limit-exceeded",
      "Proofing character budget must be between 1 and \{ProofingMaxChars}",
    )
  }
  let has_ids = match paragraph_ids {
    Some(ids) => !ids.is_empty()
    None => false
  }
  guard (use_selection && paragraph_ids is None) || (!use_selection && has_ids) else {
    @failure.reject(
      "invalid-operation", "Proofing scope requires either selection: true or a non-empty paragraphIds list",
    )
  }
  let tree = WordTree::new(self.document())
  let targets : Array[(Int32, Int32, Int32)] = []
  if use_selection {
    guard self.selection is Some(sel) else {
      @failure.reject(
        "invalid-position", "Select a document range before proofing",
      )
    }
    let a = sel.anchor
    let f = sel.focus
    guard tree.paragraph_in_body(a.paragraph) &&
      tree.paragraph_in_body(f.paragraph) else {
      @failure.reject(
        "invalid-position", "Selected range must stay inside the document body",
      )
    }
    let (start, end) = if tree.nodes[a.paragraph].start <
      tree.nodes[f.paragraph].start ||
      (a.paragraph == f.paragraph && a.offset <= f.offset) {
      (a, f)
    } else {
      (f, a)
    }
    if start.paragraph == end.paragraph {
      let text = tree.paragraph_plain_text(start.paragraph)
      let bounds = @layout.grapheme_boundaries(text)
      validate_position(start, bounds)
      validate_position(end, bounds)
      guard end.offset > start.offset else {
        @failure.reject(
          "invalid-position", "Select non-empty text before proofing",
        )
      }
      targets.push((start.paragraph, start.offset, end.offset))
    } else {
      let first_node = tree.nodes[start.paragraph]
      let last_node = tree.nodes[end.paragraph]
      let start_text = tree.paragraph_plain_text(start.paragraph)
      validate_position(start, @layout.grapheme_boundaries(start_text))
      let end_text = tree.paragraph_plain_text(end.paragraph)
      validate_position(end, @layout.grapheme_boundaries(end_text))
      let body = tree.child(0, "body").unwrap()
      let ordered : Array[Int32] = []
      for id in tree.descendants(body) {
        let node = tree.nodes[id]
        if node.uri == word_uri &&
          node.name == "p" &&
          node.start >= first_node.start &&
          node.start <= last_node.start {
          ordered.push(id)
          guard ordered.length() <= max_paragraphs else {
            @failure.reject(
              "limit-exceeded",
              "Proofing selection exceeds paragraph budget (\{max_paragraphs})",
            )
          }
        }
      }
      for p_id in ordered {
        let p_len = tree.paragraph_plain_text(p_id).length()
        let lo = if p_id == start.paragraph { start.offset } else { 0 }
        let hi = if p_id == end.paragraph { end.offset } else { p_len }
        targets.push((p_id, lo, hi))
      }
    }
  } else {
    let ids = paragraph_ids.unwrap()
    guard ids.length() <= max_paragraphs else {
      @failure.reject(
        "limit-exceeded",
        "Proofing scope exceeds paragraph budget (\{max_paragraphs})",
      )
    }
    let seen : Set[Int32] = Set([])
    for p_id in ids {
      guard !seen.contains(p_id) else {
        @failure.reject(
          "invalid-operation", "Duplicate paragraphId in proofing scope",
        )
      }
      seen.insert(p_id)
      guard tree.paragraph_in_body(p_id) else {
        @failure.reject(
          "invalid-position", "Proofing paragraphId is missing or outside body",
        )
      }
      let p_len = tree.paragraph_plain_text(p_id).length()
      targets.push((p_id, 0, p_len))
    }
  }
  let styles = self.styles([])
  let child_index = build_child_index(tree)
  let fragments : Array[Json] = []
  let mut total_chars = 0
  let mut scope_language = language
    .map(value => value.trim().to_owned())
    .unwrap_or("")
  for (p_id, lo, hi) in targets {
    let (frag, frag_len, lang) = self.build_proofing_fragment(
      tree, styles, child_index, p_id, lo, hi, language,
    )
    guard frag_len <= max_chars - total_chars else {
      @failure.reject(
        "limit-exceeded",
        "Proofing scope exceeds character budget (\{max_chars})",
      )
    }
    total_chars += frag_len
    if scope_language.is_empty() && !lang.is_empty() {
      scope_language = lang
    }
    fragments.push(frag)
  }
  {
    "revision": Json(self.revision),
    "requestId": Json(req_id),
    "part": Json(self.main),
    "story": Json("main"),
    "language": Json(scope_language),
    "totalChars": Json(total_chars),
    "fragments": Json::array(fragments),
  }
}

///|
priv struct ValidatedSuggestionRecord {
  id : String
  fragment_id : String
  paragraph_id : Int32
  doc_start : Int32
  doc_end : Int32
  original_text : String
  replacement : String
  kind : String
  message : String
  valid : Bool
  reason_code : String
  reason : String
  mut conflict_group : String?
}

///|
/// Validates provider proofing suggestions against current revision, grapheme boundaries,
/// exact source text, and protection rules, deduplicating exact duplicates and grouping overlaps.
pub fn Session::validate_proofing_suggestions(
  self : Session,
  revision : Int32,
  fragments : Array[ProofingFragmentAnchor],
  suggestions : Array[ProofingSuggestionInput],
  request_id~ : String? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let req_id = check_proofing_request_id(request_id)
  guard fragments.length() <= ProofingMaxParagraphs else {
    @failure.reject(
      "limit-exceeded",
      "Proofing fragments exceed budget (\{ProofingMaxParagraphs})",
    )
  }
  guard suggestions.length() <= ProofingMaxSuggestions else {
    @failure.reject(
      "limit-exceeded",
      "Proofing suggestions exceed budget (\{ProofingMaxSuggestions})",
    )
  }
  let fragment_map : Map[String, ProofingFragmentAnchor] = Map([])
  for frag in fragments {
    guard !frag.fragmentId.is_empty() &&
      frag.fragmentId.length() <= 128 &&
      !fragment_map.contains(frag.fragmentId) else {
      @failure.reject(
        "invalid-operation", "Invalid or duplicate proofing fragmentId",
      )
    }
    fragment_map[frag.fragmentId] = frag
  }
  let tree = WordTree::new(self.document())
  let tracking_active = self.tracking_context is Some(_)
  let para_texts : Map[Int32, String] = Map([])
  let para_bounds : Map[Int32, Array[Int32]] = Map([])
  let records : Array[ValidatedSuggestionRecord] = []
  let seen_ids : Set[String] = Set([])
  let dedup_keys : Map[String, String] = Map([])
  let dropped_duplicates : Array[Json] = []
  for item in suggestions {
    guard !item.id.is_empty() &&
      item.id.length() <= 128 &&
      @xml.valid_text(item.id) &&
      !seen_ids.contains(item.id) else {
      @failure.reject(
        "invalid-operation", "Invalid or duplicate proofing suggestion id",
      )
    }
    seen_ids.insert(item.id)
    let kind = item.kind.unwrap_or("")
    let message = item.message.unwrap_or("")
    guard kind.length() <= 64 &&
      @xml.valid_text(kind) &&
      message.length() <= 512 &&
      @xml.valid_text(message) else {
      @failure.reject(
        "invalid-operation", "Invalid proofing suggestion metadata",
      )
    }
    let mut paragraph_id = -1
    let mut doc_start = 0
    let mut doc_end = 0
    let mut reason_code = ""
    let mut reason = ""
    try {
      check_proofing_inline_text(item.originalText, "originalText")
      check_proofing_inline_text(item.replacement, "replacement")
      guard !(item.originalText.is_empty() && item.replacement.is_empty()) else {
        @failure.reject(
          "invalid-operation", "Proofing suggestion has no change",
        )
      }
      guard fragment_map.get(item.fragmentId) is Some(anchor) else {
        @failure.reject("invalid-operation", "Unknown proofing fragmentId")
      }
      paragraph_id = anchor.paragraphId
      guard tree.paragraph_in_body(paragraph_id) else {
        @failure.reject(
          "invalid-position", "Proofing paragraph no longer exists in body",
        )
      }
      let doc_text = match para_texts.get(paragraph_id) {
        Some(value) => value
        None => {
          let value = tree.paragraph_plain_text(paragraph_id)
          para_texts[paragraph_id] = value
          para_bounds[paragraph_id] = @layout.grapheme_boundaries(value)
          value
        }
      }
      let bounds = para_bounds[paragraph_id]
      let (mapped_start, mapped_end) = validate_and_map_segments(
        anchor.segments,
        doc_text.length(),
        item.startUtf16,
        item.endUtf16,
      )
      doc_start = mapped_start
      doc_end = mapped_end
      guard bounds.binary_search(doc_start) is Ok(_) &&
        bounds.binary_search(doc_end) is Ok(_) else {
        @failure.reject(
          "invalid-position", "Suggestion splits an extended grapheme cluster",
        )
      }
      guard doc_text[doc_start:doc_end].to_owned() == item.originalText else {
        @failure.reject(
          "stale-content", "Document text no longer matches suggestion originalText",
        )
      }
      self.check_proofing_range_protection(
        tree, paragraph_id, doc_start, doc_end, doc_text, tracking_active,
      )
    } catch {
      @failure.Failure(code~, message~, ..) => {
        reason_code = code
        reason = message
      }
    }
    if reason_code.is_empty() {
      let key = "\{paragraph_id}:\{doc_start}:\{doc_end}:\{item.originalText.length()}:\{item.originalText}:\{item.replacement}"
      if dedup_keys.get(key) is Some(first_id) {
        dropped_duplicates.push({
          "id": Json(item.id),
          "duplicateOf": Json(first_id),
        })
        continue
      }
      dedup_keys[key] = item.id
    }
    records.push({
      id: item.id,
      fragment_id: item.fragmentId,
      paragraph_id,
      doc_start,
      doc_end,
      original_text: item.originalText,
      replacement: item.replacement,
      kind,
      message,
      valid: reason_code.is_empty(),
      reason_code,
      reason,
      conflict_group: None,
    })
  }
  // Group overlapping valid suggestions per paragraph into deterministic conflict groups.
  let by_paragraph : Map[Int32, Array[Int32]] = Map([])
  for i, rec in records {
    if rec.valid {
      by_paragraph.get_or_init(rec.paragraph_id, () => []).push(i)
    }
  }
  let para_keys = by_paragraph.keys().collect()
  para_keys.sort()
  let conflict_groups : Array[Json] = []
  let mut group_seq = 0
  for p_id in para_keys {
    let indices = by_paragraph[p_id]
    indices.sort_by((a, b) => {
      let ra = records[a]
      let rb = records[b]
      let cmp = ra.doc_start.compare(rb.doc_start)
      if cmp != 0 {
        cmp
      } else {
        let cmp2 = ra.doc_end.compare(rb.doc_end)
        if cmp2 != 0 {
          cmp2
        } else {
          a.compare(b)
        }
      }
    })
    let visited : Set[Int32] = Set([])
    for seed_pos in 0..<indices.length() {
      let seed = indices[seed_pos]
      if visited.contains(seed) {
        continue
      }
      let component : Array[Int32] = [seed]
      visited.insert(seed)
      let mut queue_pos = 0
      while queue_pos < component.length() {
        let current = records[component[queue_pos]]
        queue_pos += 1
        for other in indices {
          if visited.contains(other) {
            continue
          }
          let candidate = records[other]
          if proofing_ranges_overlap(
              current.doc_start,
              current.doc_end,
              candidate.doc_start,
              candidate.doc_end,
            ) {
            visited.insert(other)
            component.push(other)
          }
        }
      }
      if component.length() >= 2 {
        group_seq += 1
        let group_id = "conflict-\{group_seq}"
        let mut g_start = records[component[0]].doc_start
        let mut g_end = records[component[0]].doc_end
        let suggestion_ids : Array[Json] = []
        component.sort_by((a, b) => a.compare(b))
        for idx in component {
          records[idx].conflict_group = Some(group_id)
          if records[idx].doc_start < g_start {
            g_start = records[idx].doc_start
          }
          if records[idx].doc_end > g_end {
            g_end = records[idx].doc_end
          }
          suggestion_ids.push(Json(records[idx].id))
        }
        conflict_groups.push({
          "groupId": Json(group_id),
          "paragraphId": Json(p_id),
          "startUtf16": Json(g_start),
          "endUtf16": Json(g_end),
          "suggestionIds": Json::array(suggestion_ids),
        })
      }
    }
  }
  let items_json : Array[Json] = records.map(rec => {
    "id": Json(rec.id),
    "fragmentId": Json(rec.fragment_id),
    "paragraphId": Json(rec.paragraph_id),
    "docStartUtf16": Json(rec.doc_start),
    "docEndUtf16": Json(rec.doc_end),
    "originalText": Json(rec.original_text),
    "replacement": Json(rec.replacement),
    "kind": Json(rec.kind),
    "message": Json(rec.message),
    "valid": Json(rec.valid),
    "reasonCode": Json(rec.reason_code),
    "reason": Json(rec.reason),
    "conflictGroup": match rec.conflict_group {
      Some(group) => Json(group)
      None => Json::null()
    },
  })
  {
    "revision": Json(self.revision),
    "requestId": Json(req_id),
    "duplicateCount": Json(dropped_duplicates.length()),
    "droppedDuplicates": Json::array(dropped_duplicates),
    "conflictGroups": Json::array(conflict_groups),
    "suggestions": Json::array(items_json),
  }
}

///|
/// Atomically applies one verified proofing suggestion through the standard edit/tracking pipeline.
pub fn Session::apply_proofing_suggestion(
  self : Session,
  revision : Int32,
  paragraph_id : Int32,
  start_utf16 : Int32,
  end_utf16 : Int32,
  original_text : String,
  replacement : String,
  track_author~ : String? = None,
  track_date~ : String? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  check_proofing_inline_text(original_text, "originalText")
  check_proofing_inline_text(replacement, "replacement")
  let override_tracking : (String, String)? = match track_author {
    Some(author) => {
      let date = match track_date {
        Some(d) => d
        None =>
          @failure.reject(
            "invalid-operation", "trackDate is required when trackAuthor is provided",
          )
      }
      revision_author(author, date)
      Some((author, date))
    }
    None => None
  }
  let tree = WordTree::new(self.document())
  guard tree.paragraph_in_body(paragraph_id) else {
    @failure.reject(
      "invalid-position", "Proofing paragraph no longer exists in body",
    )
  }
  let doc_text = tree.paragraph_plain_text(paragraph_id)
  guard start_utf16 >= 0 &&
    end_utf16 >= start_utf16 &&
    end_utf16 <= doc_text.length() else {
    @failure.reject("invalid-position", "Proofing range is out of bounds")
  }
  let bounds = @layout.grapheme_boundaries(doc_text)
  guard bounds.binary_search(start_utf16) is Ok(_) &&
    bounds.binary_search(end_utf16) is Ok(_) else {
    @failure.reject(
      "invalid-position", "Proofing range splits an extended grapheme cluster",
    )
  }
  guard doc_text[start_utf16:end_utf16].to_owned() == original_text else {
    @failure.reject(
      "stale-content", "Document text no longer matches suggestion originalText",
    )
  }
  let effective_tracking = override_tracking is Some(_) ||
    self.tracking_context is Some(_)
  self.check_proofing_range_protection(
    tree, paragraph_id, start_utf16, end_utf16, doc_text, effective_tracking,
  )
  let selection : Selection = {
    anchor: {
      paragraph: paragraph_id,
      offset: start_utf16,
      affinity: "after",
      bidiLevel: None,
      frameStart: None,
    },
    focus: {
      paragraph: paragraph_id,
      offset: end_utf16,
      affinity: if start_utf16 == end_utf16 {
        "after"
      } else {
        "before"
      },
      bidiLevel: None,
      frameStart: None,
    },
  }
  let previous_tracking = self.tracking_context
  if override_tracking is Some(ctx) {
    self.tracking_context = Some(ctx)
  }
  defer {
    self.tracking_context = previous_tracking
  }
  let prepared = self.prepare_range(selection, replacement)
  match prepared {
    Some(edit) => {
      if edit.edit.bytes == 0 {
        return self.edit_state()
      }
      self.commit_edit(edit.edit, edit.document, tracking_edit=true)
      self.edit_result(edit.edit.paragraphs)
    }
    None => self.edit_state()
  }
}
