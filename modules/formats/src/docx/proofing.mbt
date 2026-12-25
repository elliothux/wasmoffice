///|
pub const ProofingMaxParagraphs : Int32 = 64

///|
pub const ProofingMaxChars : Int32 = 32768

///|
pub const ProofingMaxSuggestions : Int32 = 256

///|
pub const ProofingMaxSuggestionTextUnits : Int32 = 4096

///|
#derive(Eq, ToJson, @json.FromJson)
pub(all) struct ProofingOffsetSegment {
  fragmentStartUtf16 : Int32
  fragmentEndUtf16 : Int32
  paragraphStartUtf16 : Int32
  paragraphEndUtf16 : Int32
}

///|
pub extend ProofingOffsetSegment with Eq::{equal, not_equal}

///|
pub extend ProofingOffsetSegment with ToJson::{to_json}

///|
pub extend ProofingOffsetSegment with @json.FromJson::{from_json}

///|
#derive(Eq, ToJson, @json.FromJson)
pub(all) struct ProofingFragmentAnchor {
  fragmentId : String
  paragraphId : Int32
  segments : Array[ProofingOffsetSegment]
}

///|
pub extend ProofingFragmentAnchor with Eq::{equal, not_equal}

///|
pub extend ProofingFragmentAnchor with ToJson::{to_json}

///|
pub extend ProofingFragmentAnchor with @json.FromJson::{from_json}

///|
#derive(Eq, ToJson, @json.FromJson)
pub(all) struct ProofingSuggestionInput {
  id : String
  fragmentId : String
  startUtf16 : Int32
  endUtf16 : Int32
  originalText : String
  replacement : String
  kind : String?
  message : String?
}

///|
pub extend ProofingSuggestionInput with Eq::{equal, not_equal}

///|
pub extend ProofingSuggestionInput with ToJson::{to_json}

///|
pub extend ProofingSuggestionInput with @json.FromJson::{from_json}

///|
fn WordTree::check_proofing_marker(
  self : WordTree,
  id : Int32,
) -> Unit raise @failure.Failure {
  let node = self.nodes[id]
  guard node.uri == word_uri &&
    node.name == "proofErr" &&
    self.children[id].is_empty() &&
    node.text.trim().is_empty() &&
    node.attributes.length() == 1 &&
    node.attributes[0].uri == word_uri &&
    node.attributes[0].name == "type" &&
    ["spellStart", "spellEnd", "gramStart", "gramEnd"].contains(
      node.attributes[0].value,
    ) else {
    @failure.reject("protected-content", "Invalid proofing range marker")
  }
}

///|
fn check_proofing_request_id(
  request_id : String?,
) -> String raise @failure.Failure {
  match request_id {
    None => ""
    Some(id) => {
      guard id.length() <= 128 &&
        @xml.valid_text(id) &&
        !id.iter().any(ch => ch < ' ') else {
        @failure.reject("invalid-operation", "Invalid proofing requestId")
      }
      id
    }
  }
}

///|
fn check_proofing_inline_text(
  text : String,
  label : String,
) -> Unit raise @failure.Failure {
  guard text.length() <= ProofingMaxSuggestionTextUnits else {
    @failure.reject(
      "limit-exceeded",
      "\{label} exceeds \{ProofingMaxSuggestionTextUnits} UTF-16 units",
    )
  }
  guard valid_inline_input(text) &&
    !text.contains("\n") &&
    !text.contains("\u2028") &&
    !has_region_break(text) &&
    !text.contains("\ufffc") else {
    @failure.reject(
      "invalid-operation",
      "\{label} must be single-paragraph plain text",
    )
  }
}

///|
fn text_has_cjk(text : String) -> Bool {
  text
  .iter()
  .any(ch => {
    let cp = ch.to_int()
    (cp >= 0x4e00 && cp <= 0x9fff) ||
    (cp >= 0x3400 && cp <= 0x4dbf) ||
    (cp >= 0x3040 && cp <= 0x30ff) ||
    (cp >= 0xac00 && cp <= 0xd7af)
  })
}

///|
fn lang_from_rpr(tree : WordTree, rpr_id : Int32, prefer_ea : Bool) -> String? {
  guard tree.child(rpr_id, "lang") is Some(lang_id) else { return None }
  let node = tree.nodes[lang_id]
  let keys = if prefer_ea {
    ["eastAsia", "val", "bidi"]
  } else {
    ["val", "eastAsia", "bidi"]
  }
  for key in keys {
    if node.attribute(key, uri=word_uri) is Some(value) &&
      !value.trim().is_empty() {
      return Some(value)
    }
  }
  None
}

///|
fn proofing_language_for_paragraph(
  styles : Styles,
  tree : WordTree,
  paragraph : Int32,
  text : String,
) -> String {
  let prefer_ea = text_has_cjk(text)
  for id in tree.descendants(paragraph) {
    let node = tree.nodes[id]
    if node.uri == word_uri && node.name == "rPr" {
      if lang_from_rpr(tree, id, prefer_ea) is Some(lang) {
        return lang
      }
    }
  }
  if tree.child(paragraph, "pPr").bind(ppr => tree.child(ppr, "rPr"))
    is Some(rpr) {
    if lang_from_rpr(tree, rpr, prefer_ea) is Some(lang) {
      return lang
    }
  }
  if styles.tree is Some(style_tree) {
    if style_tree
      .child(0, "docDefaults")
      .bind(id => style_tree.child(id, "rPrDefault"))
      .bind(id => style_tree.child(id, "rPr"))
      is Some(rpr) {
      if lang_from_rpr(style_tree, rpr, prefer_ea) is Some(lang) {
        return lang
      }
    }
  }
  ""
}

///|
fn WordTree::paragraph_in_body(self : WordTree, paragraph : Int32) -> Bool {
  guard self.nodes.get(paragraph) is Some(node) &&
    node.uri == word_uri &&
    node.name == "p" else {
    return false
  }
  guard self.child(0, "body") is Some(body) else { return false }
  for ancestor = node.parent
      ancestor >= 0
      ancestor = self.nodes[ancestor].parent {
    if ancestor == body {
      return true
    }
  }
  false
}

///|
fn WordTree::paragraph_plain_text(self : WordTree, paragraph : Int32) -> String {
  self
  .paragraph_texts(paragraph)
  .map(item => inline_text(self.nodes[item.id]))
  .join("")
}

///|
fn WordTree::is_deleted_text_node(self : WordTree, item : TextNode) -> Bool {
  let node = self.nodes[item.id]
  if node.uri == word_uri && node.name == "delText" {
    return true
  }
  if self.nodes.get(item.run) is Some(run) {
    let parent = run.parent
    if parent >= 0 &&
      self.nodes[parent].uri == word_uri &&
      self.nodes[parent].name == "del" {
      return true
    }
  }
  false
}

///|
fn WordTree::raw_sdt_lock_reason(self : WordTree, sdt_id : Int32) -> String? {
  guard self.content_control(sdt_id) is Some(control) else {
    return Some("Content control is protected or unsupported")
  }
  if !control.can_fill() || !self.control_ancestors_allow_fill(control.node) {
    return Some("Content control contents are locked")
  }
  if !["text", "richText", "comboBox"].contains(control.kind) {
    return Some("Content control requires its value picker")
  }
  None
}

///|
fn WordTree::check_raw_sdt_protection(
  self : WordTree,
  paragraph : Int32,
  start : Int32,
  end : Int32,
) -> Unit raise @failure.Failure {
  for ancestor = self.nodes[paragraph].parent
      ancestor >= 0
      ancestor = self.nodes[ancestor].parent {
    let node = self.nodes[ancestor]
    if node.uri == word_uri && node.name == "sdt" {
      if self.raw_sdt_lock_reason(ancestor) is Some(reason) {
        @failure.reject("protected-content", reason)
      }
    }
  }
  let texts = self.paragraph_texts(paragraph)
  for id in self.descendants(paragraph) {
    let node = self.nodes[id]
    guard node.uri == word_uri && node.name == "sdt" else { continue }
    let content_node = self.child(id, "sdtContent")
    let (span_start, span_end) = match content_node {
      Some(content_id) => {
        let content = self.nodes[content_id]
        let mut s = 0
        let mut len = 0
        for item in texts {
          let tn = self.nodes[item.id]
          if tn.end <= content.start {
            s += inline_text(tn).length()
          } else if tn.start >= content.start && tn.end <= content.end {
            len += inline_text(tn).length()
          }
        }
        (s, s + len)
      }
      None => {
        let mut s = 0
        for item in texts {
          if self.nodes[item.id].end <= node.start {
            s += inline_text(self.nodes[item.id]).length()
          }
        }
        (s, s)
      }
    }
    let touches = if start == end {
      (start > span_start && start < span_end) ||
      (span_start == span_end && start == span_start)
    } else {
      start < span_end && span_start < end
    }
    if !touches {
      continue
    }
    if self.raw_sdt_lock_reason(id) is Some(reason) {
      @failure.reject("protected-content", reason)
    }
    if start < span_start || end > span_end {
      @failure.reject(
        "protected-content", "Editing crosses a content control boundary",
      )
    }
  }
}

///|
fn Session::check_proofing_range_protection(
  self : Session,
  tree : WordTree,
  paragraph : Int32,
  start : Int32,
  end : Int32,
  doc_text : String,
  tracking_active : Bool,
) -> Unit raise @failure.Failure {
  self.check_document_protection()
  guard tree.paragraph_in_body(paragraph) else {
    @failure.reject(
      "invalid-position", "Proofing paragraph is not in the document body",
    )
  }
  if doc_text[start:end].contains("\ufffc") {
    @failure.reject(
      "protected-content", "Proofing replacement cannot overwrite embedded fields, drawings, math, or notes",
    )
  }
  tree.check_raw_sdt_protection(paragraph, start, end)
  let sel : Selection = {
    anchor: {
      paragraph,
      offset: start,
      affinity: "after",
      bidiLevel: None,
      frameStart: None,
    },
    focus: {
      paragraph,
      offset: end,
      affinity: if start == end {
        "after"
      } else {
        "before"
      },
      bidiLevel: None,
      frameStart: None,
    },
  }
  if tree.selected_control_range(sel) is Some(range) {
    guard !tracking_active else {
      @failure.reject(
        "protected-content", "Content control input requires revision recording to be off",
      )
    }
    self.check_control_typing(tree, range)
    return
  }
  if tree.has_review_markup(paragraph) || tracking_active {
    ignore(tree.review_text_parts(paragraph))
    return
  }
  let inline_controls = tree.control_paragraph(paragraph)
  ignore(
    self.editable_texts(
      paragraph,
      notes=true,
      inlineControls=inline_controls,
      tree~,
    ),
  )
  if inline_controls {
    self.check_adjacent_control_input(tree, sel)
  }
}

///|
fn validate_and_map_segments(
  segments : Array[ProofingOffsetSegment],
  paragraph_len : Int32,
  frag_start : Int32,
  frag_end : Int32,
) -> (Int32, Int32) raise @failure.Failure {
  guard !segments.is_empty() else {
    @failure.reject(
      "invalid-operation", "Fragment anchor requires offset segments",
    )
  }
  guard frag_start >= 0 && frag_end >= frag_start else {
    @failure.reject("invalid-position", "Invalid suggestion UTF-16 range")
  }
  let mut prev_frag_end = 0
  let mut prev_para_end = 0
  for i, seg in segments {
    let frag_len = seg.fragmentEndUtf16 - seg.fragmentStartUtf16
    let para_len = seg.paragraphEndUtf16 - seg.paragraphStartUtf16
    guard seg.fragmentStartUtf16 >= 0 &&
      seg.paragraphStartUtf16 >= 0 &&
      frag_len > 0 &&
      frag_len == para_len &&
      seg.paragraphEndUtf16 <= paragraph_len &&
      (i == 0 || seg.fragmentStartUtf16 == prev_frag_end) &&
      (i == 0 || seg.paragraphStartUtf16 >= prev_para_end) else {
      @failure.reject("invalid-operation", "Invalid proofing offset mapping")
    }
    prev_frag_end = seg.fragmentEndUtf16
    prev_para_end = seg.paragraphEndUtf16
  }
  guard frag_end <= prev_frag_end else {
    @failure.reject(
      "invalid-position", "Suggestion offset exceeds fragment length",
    )
  }
  if frag_start == frag_end {
    for seg in segments {
      if frag_start >= seg.fragmentStartUtf16 &&
        frag_start <= seg.fragmentEndUtf16 {
        let mapped = seg.paragraphStartUtf16 +
          (frag_start - seg.fragmentStartUtf16)
        return (mapped, mapped)
      }
    }
    @failure.reject(
      "invalid-position", "Insertion offset is outside mapped fragment segments",
    )
  }
  for seg in segments {
    if frag_start >= seg.fragmentStartUtf16 && frag_end <= seg.fragmentEndUtf16 {
      let delta = frag_start - seg.fragmentStartUtf16
      let len = frag_end - frag_start
      return (
        seg.paragraphStartUtf16 + delta,
        seg.paragraphStartUtf16 + delta + len,
      )
    }
  }
  @failure.reject(
    "invalid-position", "Suggestion crosses deleted or non-contiguous document content",
  )
}

///|
fn proofing_ranges_overlap(
  a_start : Int32,
  a_end : Int32,
  b_start : Int32,
  b_end : Int32,
) -> Bool {
  if a_start == a_end && b_start == b_end {
    a_start == b_start
  } else if a_start == a_end {
    b_start < a_start && a_start < b_end
  } else if b_start == b_end {
    a_start < b_start && b_start < a_end
  } else {
    a_start < b_end && b_start < a_end
  }
}
