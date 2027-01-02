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
  PermissionRange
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
  format : RunFormat
  format_dirty : Bool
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
  format~ : RunFormat = RunFormat::none(),
  format_dirty~ : Bool = false,
) -> RunSlice raise @base.CoreError {
  guard start >= 0 && end >= start && end - start == text.length() else {
    raise @base.InvalidTarget(
      reason="run slice range [\{start}, \{end}) does not match text length \{text.length()}",
    )
  }
  {
    start,
    end,
    text,
    origin,
    rpr_node_id,
    container_xml_id,
    modified,
    format,
    format_dirty,
  }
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
  num_id : Int32?
  ilvl : Int32?
  runs : ReadOnlyArray[RunSlice]
  anchors : ReadOnlyArray[InlineAnchor]
  protected_spans : ReadOnlyArray[ProtectedSpan]
  readonly_reason : String?
  dirty : Bool
  props_dirty : Bool
  is_merged : Bool
  has_resolved_revisions : Bool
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
  num_id~ : Int32? = None,
  ilvl~ : Int32? = None,
  runs~ : ReadOnlyArray[RunSlice] = ReadOnlyArray::from_array([]),
  anchors~ : ReadOnlyArray[InlineAnchor] = ReadOnlyArray::from_array([]),
  protected_spans~ : ReadOnlyArray[ProtectedSpan] = ReadOnlyArray::from_array([]),
  readonly_reason~ : String? = None,
  dirty~ : Bool = false,
  props_dirty~ : Bool = false,
  is_merged~ : Bool = false,
  has_resolved_revisions~ : Bool = false,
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
    num_id,
    ilvl,
    runs,
    anchors,
    protected_spans,
    readonly_reason,
    dirty,
    props_dirty,
    is_merged,
    has_resolved_revisions,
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
    num_id=self.num_id,
    ilvl=self.ilvl,
    runs~,
    anchors~,
    protected_spans~,
    readonly_reason=self.readonly_reason,
    dirty~,
    props_dirty=self.props_dirty,
    is_merged=self.is_merged,
    has_resolved_revisions=self.has_resolved_revisions,
  )
}

///|
/// Return a copy of this paragraph marked as merged across paragraphs.
pub fn Paragraph::with_merge(
  self : Paragraph,
  content_rev~ : @base.ContentRevision,
  text~ : String,
  runs~ : ReadOnlyArray[RunSlice],
  anchors~ : ReadOnlyArray[InlineAnchor],
  protected_spans~ : ReadOnlyArray[ProtectedSpan],
) -> Paragraph raise @base.CoreError {
  Paragraph::new(
    id=self.id,
    content_rev~,
    xml_node_id=self.xml_node_id,
    insert_start_offset=self.insert_start_offset,
    insert_end_offset=self.insert_end_offset,
    text~,
    style_id=self.style_id,
    num_id=self.num_id,
    ilvl=self.ilvl,
    runs~,
    anchors~,
    protected_spans~,
    readonly_reason=self.readonly_reason,
    dirty=true,
    props_dirty=self.props_dirty,
    is_merged=true,
    has_resolved_revisions=self.has_resolved_revisions,
  )
}

///|
/// Return a copy of this paragraph marked as having accepted or rejected tracked revisions.
pub fn Paragraph::with_revision_resolved(
  self : Paragraph,
  content_rev~ : @base.ContentRevision,
  text~ : String,
  runs~ : ReadOnlyArray[RunSlice],
  anchors~ : ReadOnlyArray[InlineAnchor],
  protected_spans~ : ReadOnlyArray[ProtectedSpan],
) -> Paragraph raise @base.CoreError {
  Paragraph::new(
    id=self.id,
    content_rev~,
    xml_node_id=self.xml_node_id,
    insert_start_offset=self.insert_start_offset,
    insert_end_offset=self.insert_end_offset,
    text~,
    style_id=self.style_id,
    num_id=self.num_id,
    ilvl=self.ilvl,
    runs~,
    anchors~,
    protected_spans~,
    readonly_reason=self.readonly_reason,
    dirty=true,
    props_dirty=self.props_dirty,
    is_merged=self.is_merged,
    has_resolved_revisions=true,
  )
}

///|
/// Return a copy of this paragraph with updated style and list properties.
pub fn Paragraph::with_props(
  self : Paragraph,
  content_rev~ : @base.ContentRevision,
  style_id~ : String?,
  num_id~ : Int32?,
  ilvl~ : Int32?,
  dirty~ : Bool = true,
) -> Paragraph {
  { ..self, content_rev, style_id, num_id, ilvl, dirty, props_dirty: true, }
}
