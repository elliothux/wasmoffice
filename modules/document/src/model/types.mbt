///|
/// Immutable DOCX domain model backed by `wasmoffice/core/sequence.PersistentSeq`.
///
/// Zero OOXML, layout, font, view, storage, filesystem, or recovery dependencies.

///|
/// Side affinity controlling how an anchor reacts to edits at its boundary.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum AnchorAffinity {
  Before
  After
}

///|
/// Classification of an L2 position-anchored inline extension within a paragraph.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum InlineAnchorKind {
  Bookmark
  BookmarkStartOnly
  BookmarkEndOnly
  CommentRange
  CommentStartOnly
  CommentEndOnly
  TextAnchor
}

///|
/// Immutable L2 position-anchored extension using UTF-16 code-unit offsets.
#derive(Debug, Eq)
pub struct InlineAnchor {
  id : String
  kind : InlineAnchorKind
  name : String?
  start : Int32
  end : Int32
  start_affinity : AnchorAffinity
  end_affinity : AnchorAffinity
  migratable : Bool
  xml_node_id : Int32
  end_xml_node_id : Int32
  xml_direct_child : Bool
}

///|
/// Construct a validated `InlineAnchor`.
///
/// Rejects negative offsets, inverted ranges (`end < start`), and mismatched
/// affinities on zero-length point anchors.
pub fn InlineAnchor::new(
  id~ : String,
  kind~ : InlineAnchorKind,
  name~ : String? = None,
  start~ : Int32,
  end~ : Int32,
  start_affinity~ : AnchorAffinity = After,
  end_affinity~ : AnchorAffinity = Before,
  migratable~ : Bool = true,
  xml_node_id~ : Int32 = -1,
  end_xml_node_id~ : Int32 = -1,
  xml_direct_child~ : Bool = true,
) -> InlineAnchor raise @base.CoreError {
  guard !id.is_empty() else {
    raise @base.InvalidTarget(reason="inline anchor id must not be empty")
  }
  guard start >= 0 && end >= start else {
    raise @base.InvalidTarget(
      reason="invalid inline anchor range [\{start}, \{end})",
    )
  }
  let resolved_end_affinity = if start == end {
    start_affinity
  } else {
    end_affinity
  }
  {
    id,
    kind,
    name,
    start,
    end,
    start_affinity,
    end_affinity: resolved_end_affinity,
    migratable,
    xml_node_id,
    end_xml_node_id,
    xml_direct_child,
  }
}

///|
/// Return whether this anchor is a zero-length point anchor.
pub fn InlineAnchor::is_point(self : InlineAnchor) -> Bool {
  self.start == self.end
}

///|
/// Return a relocated copy of this anchor with updated UTF-16 offsets.
pub fn InlineAnchor::with_offsets(
  self : InlineAnchor,
  start : Int32,
  end : Int32,
) -> InlineAnchor raise @base.CoreError {
  guard start >= 0 && end >= start else {
    raise @base.InvalidTarget(
      reason="invalid relocated anchor range [\{start}, \{end})",
    )
  }
  { ..self, start, end, }
}

///|
/// Classification of an L3 read-only protected span inside a paragraph.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum ProtectedSpanKind {
  Field
  Citation
  Bibliography
  Toc
  PageNumber
  ContentControl
  Math
  Drawing
  AlternateContent
  Revision
  InlineObject
  UnknownExtension
}

///|
/// Immutable L3 read-only range within a paragraph (UTF-16 offsets).
#derive(Debug, Eq)
pub struct ProtectedSpan {
  kind : ProtectedSpanKind
  label : String
  start : Int32
  end : Int32
  xml_node_id : Int32
  before_xml_offset : Int32
  after_xml_offset : Int32
  affinity : AnchorAffinity
  run_xml_id : Int32
  container_xml_id : Int32
  in_run_before_offset : Int32
  in_run_after_offset : Int32
}

///|
/// Construct a validated `ProtectedSpan`.
pub fn ProtectedSpan::new(
  kind~ : ProtectedSpanKind,
  label~ : String,
  start~ : Int32,
  end~ : Int32,
  xml_node_id~ : Int32 = -1,
  before_xml_offset~ : Int32 = -1,
  after_xml_offset~ : Int32 = -1,
  affinity~ : AnchorAffinity = After,
  run_xml_id~ : Int32 = -1,
  container_xml_id~ : Int32 = -1,
  in_run_before_offset~ : Int32 = -1,
  in_run_after_offset~ : Int32 = -1,
) -> ProtectedSpan raise @base.CoreError {
  guard start >= 0 && end >= start else {
    raise @base.InvalidTarget(
      reason="invalid protected span range [\{start}, \{end})",
    )
  }
  {
    kind,
    label,
    start,
    end,
    xml_node_id,
    before_xml_offset,
    after_xml_offset,
    affinity,
    run_xml_id,
    container_xml_id,
    in_run_before_offset,
    in_run_after_offset,
  }
}

///|
/// Return whether this protected span is a zero-length inline marker/object.
pub fn ProtectedSpan::is_point(self : ProtectedSpan) -> Bool {
  self.start == self.end
}

///|
/// Return a relocated copy of this protected span with updated UTF-16 offsets.
pub fn ProtectedSpan::with_offsets(
  self : ProtectedSpan,
  start : Int32,
  end : Int32,
) -> ProtectedSpan raise @base.CoreError {
  guard start >= 0 && end >= start else {
    raise @base.InvalidTarget(
      reason="invalid relocated protected span range [\{start}, \{end})",
    )
  }
  { ..self, start, end, }
}

///|
/// Backing XML source mapping for a `RunSlice`.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum RunSliceOrigin {
  XmlText(xml_node_id~ : Int32, has_xml_space_preserve~ : Bool)
  InsertedAt(offset~ : Int32)
  InsertedInRun(run_xml_id~ : Int32, offset~ : Int32)
  NonEditable(xml_node_id~ : Int32)
}

///|
/// Immutable slice mapping a paragraph UTF-16 range to its backing XML node or insertion point.
#derive(Debug, Eq)
pub struct RunSlice {
  start : Int32
  end : Int32
  text : String
  origin : RunSliceOrigin
  rpr_node_id : Int32
  container_xml_id : Int32
  modified : Bool
}

///|
/// Construct a validated `RunSlice`.
pub fn RunSlice::new(
  start~ : Int32,
  end~ : Int32,
  text~ : String,
  origin~ : RunSliceOrigin,
  rpr_node_id~ : Int32 = -1,
  container_xml_id~ : Int32 = -1,
  modified~ : Bool = false,
) -> RunSlice raise @base.CoreError {
  guard start >= 0 && end >= start && end - start == text.length() else {
    raise @base.InvalidTarget(
      reason="run slice range [\{start}, \{end}) does not match text length \{text.length()}",
    )
  }
  { start, end, text, origin, rpr_node_id, container_xml_id, modified, }
}

///|
/// Return whether this slice represents editable text.
pub fn RunSlice::is_editable(self : RunSlice) -> Bool {
  match self.origin {
    NonEditable(..) => false
    XmlText(..) | InsertedAt(..) | InsertedInRun(..) => true
  }
}

///|
/// Return the backing XML node ID, or `-1` for synthetic inserted slices.
pub fn RunSlice::xml_node_id(self : RunSlice) -> Int32 {
  match self.origin {
    XmlText(xml_node_id~, ..) => xml_node_id
    NonEditable(xml_node_id~) => xml_node_id
    InsertedAt(..) | InsertedInRun(..) => -1
  }
}

///|
/// Document-level L4 protection and signature status.
#derive(Debug, Eq)
pub struct ProtectionState {
  signed : Bool
  document_protected : Bool
  edit_restriction : String?
  reason : String?
}

///|
/// Return an unprotected `ProtectionState`.
pub fn ProtectionState::none() -> ProtectionState {
  {
    signed: false,
    document_protected: false,
    edit_restriction: None,
    reason: None,
  }
}

///|
/// Construct a `ProtectionState` explicitly.
pub fn ProtectionState::new(
  signed~ : Bool = false,
  document_protected~ : Bool = false,
  edit_restriction~ : String? = None,
  reason~ : String? = None,
) -> ProtectionState {
  { signed, document_protected, edit_restriction, reason, }
}

///|
/// Return whether any L4 protection or digital signature prevents editing.
pub fn ProtectionState::is_protected(self : ProtectionState) -> Bool {
  self.signed || self.document_protected
}

///|
/// Aggregate count of 4-tier extensions observed in a DOCX package.
#derive(Debug, Eq)
pub struct ExtensionSummary {
  l1_unknown_elements : Int32
  l1_unknown_parts : Int32
  l2_bookmarks : Int32
  l2_comment_ranges : Int32
  l2_anchors : Int32
  l3_fields : Int32
  l3_citations : Int32
  l3_content_controls : Int32
  l3_math_objects : Int32
  l3_drawings : Int32
  l3_alternate_contents : Int32
  l3_revisions : Int32
  l4_signed : Bool
  l4_protected : Bool
}

///|
/// Return an empty `ExtensionSummary`.
pub fn ExtensionSummary::empty() -> ExtensionSummary {
  {
    l1_unknown_elements: 0,
    l1_unknown_parts: 0,
    l2_bookmarks: 0,
    l2_comment_ranges: 0,
    l2_anchors: 0,
    l3_fields: 0,
    l3_citations: 0,
    l3_content_controls: 0,
    l3_math_objects: 0,
    l3_drawings: 0,
    l3_alternate_contents: 0,
    l3_revisions: 0,
    l4_signed: false,
    l4_protected: false,
  }
}

///|
/// Construct an `ExtensionSummary` explicitly.
pub fn ExtensionSummary::new(
  l1_unknown_elements~ : Int32 = 0,
  l1_unknown_parts~ : Int32 = 0,
  l2_bookmarks~ : Int32 = 0,
  l2_comment_ranges~ : Int32 = 0,
  l2_anchors~ : Int32 = 0,
  l3_fields~ : Int32 = 0,
  l3_citations~ : Int32 = 0,
  l3_content_controls~ : Int32 = 0,
  l3_math_objects~ : Int32 = 0,
  l3_drawings~ : Int32 = 0,
  l3_alternate_contents~ : Int32 = 0,
  l3_revisions~ : Int32 = 0,
  l4_signed~ : Bool = false,
  l4_protected~ : Bool = false,
) -> ExtensionSummary {
  {
    l1_unknown_elements,
    l1_unknown_parts,
    l2_bookmarks,
    l2_comment_ranges,
    l2_anchors,
    l3_fields,
    l3_citations,
    l3_content_controls,
    l3_math_objects,
    l3_drawings,
    l3_alternate_contents,
    l3_revisions,
    l4_signed,
    l4_protected,
  }
}

///|
/// Immutable paragraph entity stored inside `DocumentState`.
#derive(Debug, Eq)
pub struct Paragraph {
  id : @base.NodeId
  content_rev : @base.ContentRevision
  xml_node_id : Int32
  insert_start_offset : Int32
  insert_end_offset : Int32
  text : String
  style_id : String?
  runs : ReadOnlyArray[RunSlice]
  anchors : ReadOnlyArray[InlineAnchor]
  protected_spans : ReadOnlyArray[ProtectedSpan]
  readonly_reason : String?
  dirty : Bool
}

///|
/// Construct a validated immutable `Paragraph`.
pub fn Paragraph::new(
  id~ : @base.NodeId,
  content_rev~ : @base.ContentRevision = @base.ContentRevision::new(0UL),
  xml_node_id~ : Int32 = -1,
  insert_start_offset~ : Int32 = -1,
  insert_end_offset~ : Int32 = -1,
  text~ : String,
  style_id~ : String? = None,
  runs~ : ReadOnlyArray[RunSlice] = ReadOnlyArray::from_array([]),
  anchors~ : ReadOnlyArray[InlineAnchor] = ReadOnlyArray::from_array([]),
  protected_spans~ : ReadOnlyArray[ProtectedSpan] = ReadOnlyArray::from_array([]),
  readonly_reason~ : String? = None,
  dirty~ : Bool = false,
) -> Paragraph raise @base.CoreError {
  let len = text.length()
  for anchor in anchors {
    guard anchor.end <= len else {
      raise @base.InvalidTarget(
        reason="inline anchor '\{anchor.id}' exceeds paragraph length \{len}",
      )
    }
  }
  for span in protected_spans {
    guard span.end <= len else {
      raise @base.InvalidTarget(
        reason="protected span '\{span.label}' exceeds paragraph length \{len}",
      )
    }
  }
  for slice in runs {
    guard slice.end <= len else {
      raise @base.InvalidTarget(
        reason="run slice [\{slice.start}, \{slice.end}) exceeds paragraph length \{len}",
      )
    }
  }
  {
    id,
    content_rev,
    xml_node_id,
    insert_start_offset,
    insert_end_offset,
    text,
    style_id,
    runs,
    anchors,
    protected_spans,
    readonly_reason,
    dirty,
  }
}

///|
/// Return a copy of this paragraph with an assigned `NodeId`.
pub fn Paragraph::with_id(self : Paragraph, id : @base.NodeId) -> Paragraph {
  { ..self, id, }
}

///|
/// Return a copy of this paragraph with updated editable fields after an atomic commit.
pub fn Paragraph::with_edit(
  self : Paragraph,
  content_rev~ : @base.ContentRevision,
  text~ : String,
  runs~ : ReadOnlyArray[RunSlice],
  anchors~ : ReadOnlyArray[InlineAnchor],
  protected_spans~ : ReadOnlyArray[ProtectedSpan],
  dirty~ : Bool,
) -> Paragraph raise @base.CoreError {
  Paragraph::new(
    id=self.id,
    content_rev~,
    xml_node_id=self.xml_node_id,
    insert_start_offset=self.insert_start_offset,
    insert_end_offset=self.insert_end_offset,
    text~,
    style_id=self.style_id,
    runs~,
    anchors~,
    protected_spans~,
    readonly_reason=self.readonly_reason,
    dirty~,
  )
}

///|
/// Immutable document state backed by `wasmoffice/core/sequence.PersistentSeq`.
struct DocumentState {
  paragraphs : @sequence.PersistentSeq[Paragraph]
  resources : ReadOnlyArray[@base.LogicalResourceRef]
  protection : ProtectionState
  extensions : ExtensionSummary
  content_rev : @base.ContentRevision
  dirty_paragraphs : @immut_hashmap.HashMap[@base.NodeId, Bool]
  dirty_count : Int32
  last_changed_paragraph_ids : ReadOnlyArray[@base.NodeId]
  layout_snapshot : DocLayoutSnapshot?
}

///|
/// Construct a `DocumentState` from ordered paragraphs and package metadata.
///
/// Rejects duplicate paragraph `NodeId` values.
pub fn DocumentState::new(
  paragraphs~ : Array[Paragraph],
  resources~ : ReadOnlyArray[@base.LogicalResourceRef] = ReadOnlyArray::from_array([],
  ),
  protection~ : ProtectionState = ProtectionState::none(),
  extensions~ : ExtensionSummary = ExtensionSummary::empty(),
  content_rev~ : @base.ContentRevision = @base.ContentRevision::new(0UL),
  layout_snapshot~ : DocLayoutSnapshot? = None,
) -> DocumentState raise @base.CoreError {
  let seen : Map[UInt64, Bool] = Map([])
  let entries : Array[@sequence.SeqEntry[Paragraph]] = Array(
    capacity=paragraphs.length(),
  )
  let mut dirty_paragraphs = @immut_hashmap.HashMap::empty()
  let mut dirty_count = 0
  for p in paragraphs {
    let key = p.id.value()
    guard !seen.contains(key) else {
      raise @base.InvalidTarget(reason="duplicate paragraph NodeId: \{key}")
    }
    seen[key] = true
    if p.dirty {
      dirty_paragraphs = dirty_paragraphs.insert(p.id, true)
      dirty_count += 1
    }
    entries.push(
      @sequence.SeqEntry::new(
        p.id,
        @base.NodeRev::new(p.content_rev.value() + 1UL),
        p.text.length(),
        p,
      ),
    )
  }
  let seq = @sequence.PersistentSeq::from_array(entries)
  {
    paragraphs: seq,
    resources,
    protection,
    extensions,
    content_rev,
    dirty_paragraphs,
    dirty_count,
    last_changed_paragraph_ids: ReadOnlyArray::from_array([]),
    layout_snapshot,
  }
}

///|
/// Return the underlying persistent sequence of paragraphs.
pub fn DocumentState::paragraphs(
  self : DocumentState,
) -> @sequence.PersistentSeq[Paragraph] {
  self.paragraphs
}

///|
/// Return the number of paragraphs in the document.
pub fn DocumentState::paragraph_count(self : DocumentState) -> Int32 {
  self.paragraphs.length()
}

///|
/// Return all paragraph `NodeId` values in document order.
pub fn DocumentState::paragraph_ids(
  self : DocumentState,
) -> ReadOnlyArray[@base.NodeId] {
  let arr = self.paragraphs.to_array()
  let ids : Array[@base.NodeId] = Array(capacity=arr.length())
  for entry in arr {
    ids.push(entry.id)
  }
  ReadOnlyArray::from_array(ids)
}

///|
/// Return the paragraph at 0-based document `rank`, if in bounds.
pub fn DocumentState::paragraph_at(
  self : DocumentState,
  rank : Int32,
) -> Paragraph? {
  match self.paragraphs.get_by_rank(rank) {
    Some(entry) => Some(entry.payload)
    None => None
  }
}

///|
/// Return the paragraph matching `id`, if present.
pub fn DocumentState::paragraph_by_id(
  self : DocumentState,
  id : @base.NodeId,
) -> Paragraph? {
  match self.paragraphs.get_by_id(id) {
    Some(entry) => Some(entry.payload)
    None => None
  }
}

///|
/// Return the 0-based rank of paragraph `id`, if present.
pub fn DocumentState::locate_paragraph(
  self : DocumentState,
  id : @base.NodeId,
) -> Int32? {
  self.paragraphs.locate_by_id(id)
}

///|
/// Return all logical resources referenced by the document (without decoded pixel payloads).
pub fn DocumentState::resources(
  self : DocumentState,
) -> ReadOnlyArray[@base.LogicalResourceRef] {
  self.resources
}

///|
/// Return the document protection and signature state.
pub fn DocumentState::protection(self : DocumentState) -> ProtectionState {
  self.protection
}

///|
/// Return the 4-tier extension summary.
pub fn DocumentState::extensions(self : DocumentState) -> ExtensionSummary {
  self.extensions
}

///|
/// Return the document content revision associated with this state.
pub fn DocumentState::content_rev(
  self : DocumentState,
) -> @base.ContentRevision {
  self.content_rev
}

///|
/// Return the `NodeId` values of paragraphs marked dirty relative to the opened source XML,
/// enumerated on demand and sorted deterministically by `NodeId`.
pub fn DocumentState::dirty_paragraph_ids(
  self : DocumentState,
) -> ReadOnlyArray[@base.NodeId] {
  if self.dirty_count <= 0 {
    return ReadOnlyArray::from_array([])
  }
  let ids : Array[@base.NodeId] = Array(capacity=self.dirty_count)
  self.dirty_paragraphs.each((id, _) => ids.push(id))
  ids.sort()
  ReadOnlyArray::from_array(ids)
}

///|
/// Return whether paragraph `id` is marked dirty relative to the opened source XML in O(log N).
pub fn DocumentState::is_paragraph_dirty(
  self : DocumentState,
  id : @base.NodeId,
) -> Bool {
  self.dirty_paragraphs.contains(id)
}

///|
/// Return whether any paragraph in this state is dirty relative to the opened source XML.
pub fn DocumentState::has_dirty_paragraphs(self : DocumentState) -> Bool {
  self.dirty_count > 0
}

///|
/// Return the number of dirty paragraphs in O(1).
pub fn DocumentState::dirty_paragraph_count(self : DocumentState) -> Int32 {
  self.dirty_count
}

///|
/// Return the paragraph `NodeId` values changed by the transition that produced this state.
pub fn DocumentState::last_changed_paragraph_ids(
  self : DocumentState,
) -> ReadOnlyArray[@base.NodeId] {
  self.last_changed_paragraph_ids
}

///|
/// Return the optional semantic layout snapshot attached to this state.
pub fn DocumentState::layout_snapshot(
  self : DocumentState,
) -> DocLayoutSnapshot? {
  self.layout_snapshot
}

///|
/// Return a new `DocumentState` sharing all paragraphs with an updated layout snapshot.
pub fn DocumentState::with_layout_snapshot(
  self : DocumentState,
  layout_snapshot : DocLayoutSnapshot?,
) -> DocumentState {
  { ..self, layout_snapshot, }
}

///|
/// Return a new `DocumentState` with paragraph `updated.id` replaced atomically.
///
/// Leaves `self` completely unchanged (persistent structural sharing).
pub fn DocumentState::replace_paragraph(
  self : DocumentState,
  updated : Paragraph,
  content_rev~ : @base.ContentRevision,
) -> DocumentState raise @base.CoreError {
  guard self.paragraphs.get_by_id(updated.id) is Some(existing) else {
    raise @base.InvalidTarget(
      reason="paragraph not found: \{updated.id.value()}",
    )
  }
  let next_rev = existing.rev.next()
  let next_seq = self.paragraphs.update_by_id(
    updated.id,
    next_rev,
    updated.text.length(),
    updated,
  )
  let (next_dirty_paragraphs, next_dirty_count) = match
    (existing.payload.dirty, updated.dirty) {
    (false, true) =>
      if self.dirty_paragraphs.contains(updated.id) {
        (self.dirty_paragraphs, self.dirty_count)
      } else {
        (self.dirty_paragraphs.insert(updated.id, true), self.dirty_count + 1)
      }
    (true, false) =>
      if self.dirty_paragraphs.contains(updated.id) {
        (self.dirty_paragraphs.remove(updated.id), self.dirty_count - 1)
      } else {
        (self.dirty_paragraphs, self.dirty_count)
      }
    _ => (self.dirty_paragraphs, self.dirty_count)
  }
  {
    paragraphs: next_seq,
    resources: self.resources,
    protection: self.protection,
    extensions: self.extensions,
    content_rev,
    dirty_paragraphs: next_dirty_paragraphs,
    dirty_count: next_dirty_count,
    last_changed_paragraph_ids: ReadOnlyArray::from_array([updated.id]),
    layout_snapshot: self.layout_snapshot,
  }
}

///|
/// Return all paragraphs as an immutable array in document order.
pub fn DocumentState::to_array(
  self : DocumentState,
) -> ReadOnlyArray[Paragraph] {
  let entries = self.paragraphs.to_array()
  let out : Array[Paragraph] = Array(capacity=entries.length())
  for entry in entries {
    out.push(entry.payload)
  }
  ReadOnlyArray::from_array(out)
}
