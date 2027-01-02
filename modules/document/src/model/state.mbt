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
  tables : ReadOnlyArray[TableModel]
  revisions : ReadOnlyArray[RevisionModel]
  added_comments : ReadOnlyArray[CommentModel]
  deleted_comment_ids : ReadOnlyArray[String]
  deleted_para_xml_ids : @immut_hashmap.HashMap[Int32, Bool]
  resolved_revisions : @immut_hashmap.HashMap[Int32, Bool]
  has_structural_edits : Bool
  last_commit_is_plain_text : Bool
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
  tables~ : ReadOnlyArray[TableModel] = ReadOnlyArray::from_array([]),
  revisions~ : ReadOnlyArray[RevisionModel] = ReadOnlyArray::from_array([]),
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
    tables,
    revisions,
    added_comments: ReadOnlyArray::from_array([]),
    deleted_comment_ids: ReadOnlyArray::from_array([]),
    deleted_para_xml_ids: @immut_hashmap.HashMap::empty(),
    resolved_revisions: @immut_hashmap.HashMap::empty(),
    has_structural_edits: false,
    last_commit_is_plain_text: false,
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
/// Return whether the transaction that produced this state was strictly a
/// plain-text single/batch body-paragraph text replacement (no structural,
/// formatting, table, anchor, comment, or revision changes).
pub fn DocumentState::last_commit_is_plain_text(self : DocumentState) -> Bool {
  self.last_commit_is_plain_text
}

///|
/// Return a new `DocumentState` with updated per-commit layout change metadata.
pub fn DocumentState::with_commit_layout_meta(
  self : DocumentState,
  last_changed_paragraph_ids~ : ReadOnlyArray[@base.NodeId],
  last_commit_is_plain_text~ : Bool,
) -> DocumentState {
  { ..self, last_changed_paragraph_ids, last_commit_is_plain_text, }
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
  is_plain_text~ : Bool = false,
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
    ..self,
    paragraphs: next_seq,
    content_rev,
    dirty_paragraphs: next_dirty_paragraphs,
    dirty_count: next_dirty_count,
    last_changed_paragraph_ids: ReadOnlyArray::from_array([updated.id]),
    last_commit_is_plain_text: is_plain_text,
  }
}

///|
/// Return all tables parsed from the document body.
pub fn DocumentState::tables(self : DocumentState) -> ReadOnlyArray[TableModel] {
  self.tables
}

///|
/// Return the table matching `id`, if present.
pub fn DocumentState::table_by_id(
  self : DocumentState,
  id : @base.NodeId,
) -> TableModel? {
  for tbl in self.tables {
    if tbl.id == id {
      return Some(tbl)
    }
  }
  None
}

///|
/// Return all pending tracked revisions in the document.
pub fn DocumentState::revisions(
  self : DocumentState,
) -> ReadOnlyArray[RevisionModel] {
  self.revisions
}

///|
/// Return the pending tracked revision matching `rev_id`, if present.
pub fn DocumentState::revision_by_id(
  self : DocumentState,
  rev_id : String,
) -> RevisionModel? {
  for rev in self.revisions {
    if rev.id == rev_id {
      return Some(rev)
    }
  }
  None
}

///|
/// Return comments added in this session.
pub fn DocumentState::added_comments(
  self : DocumentState,
) -> ReadOnlyArray[CommentModel] {
  self.added_comments
}

///|
/// Return comment IDs deleted in this session.
pub fn DocumentState::deleted_comment_ids(
  self : DocumentState,
) -> ReadOnlyArray[String] {
  self.deleted_comment_ids
}

///|
/// Return the persistent map of deleted original paragraph XML node IDs.
pub fn DocumentState::deleted_para_xml_ids(
  self : DocumentState,
) -> @immut_hashmap.HashMap[Int32, Bool] {
  self.deleted_para_xml_ids
}

///|
/// Return the persistent map of resolved revision XML node IDs (`true` = accept, `false` = reject).
pub fn DocumentState::resolved_revisions(
  self : DocumentState,
) -> @immut_hashmap.HashMap[Int32, Bool] {
  self.resolved_revisions
}

///|
/// Return whether any structural edit (cross-paragraph merge or table row/col edit)
/// has modified body block or table layout since open.
pub fn DocumentState::has_structural_edits(self : DocumentState) -> Bool {
  self.has_structural_edits
}

///|
/// Return a new `DocumentState` with updated paragraphs, metadata, and structural state.
pub fn DocumentState::with_structural_transition(
  self : DocumentState,
  paragraphs~ : @sequence.PersistentSeq[Paragraph],
  content_rev~ : @base.ContentRevision,
  last_changed_paragraph_ids~ : ReadOnlyArray[@base.NodeId],
  dirty_paragraphs~ : @immut_hashmap.HashMap[@base.NodeId, Bool] = self.dirty_paragraphs,
  dirty_count~ : Int32 = self.dirty_count,
  layout_snapshot~ : DocLayoutSnapshot? = self.layout_snapshot,
  tables~ : ReadOnlyArray[TableModel] = self.tables,
  revisions~ : ReadOnlyArray[RevisionModel] = self.revisions,
  added_comments~ : ReadOnlyArray[CommentModel] = self.added_comments,
  deleted_comment_ids~ : ReadOnlyArray[String] = self.deleted_comment_ids,
  deleted_para_xml_ids~ : @immut_hashmap.HashMap[Int32, Bool] = self.deleted_para_xml_ids,
  resolved_revisions~ : @immut_hashmap.HashMap[Int32, Bool] = self.resolved_revisions,
  has_structural_edits~ : Bool = self.has_structural_edits,
  last_commit_is_plain_text~ : Bool = false,
) -> DocumentState {
  {
    paragraphs,
    resources: self.resources,
    protection: self.protection,
    extensions: self.extensions,
    content_rev,
    dirty_paragraphs,
    dirty_count,
    last_changed_paragraph_ids,
    layout_snapshot,
    tables,
    revisions,
    added_comments,
    deleted_comment_ids,
    deleted_para_xml_ids,
    resolved_revisions,
    has_structural_edits,
    last_commit_is_plain_text,
  }
}

///|
/// Return a new `DocumentState` with `dirty` marked for `id` in the persistent dirty set.
pub fn DocumentState::mark_dirty_id(
  self : DocumentState,
  id : @base.NodeId,
) -> (@immut_hashmap.HashMap[@base.NodeId, Bool], Int32) {
  if self.dirty_paragraphs.contains(id) {
    (self.dirty_paragraphs, self.dirty_count)
  } else {
    (self.dirty_paragraphs.insert(id, true), self.dirty_count + 1)
  }
}

///|
/// Return a new `DocumentState` with updated `tables` and `layout_snapshot`.
pub fn DocumentState::with_tables(
  self : DocumentState,
  tables : ReadOnlyArray[TableModel],
  layout_snapshot : DocLayoutSnapshot?,
) -> DocumentState {
  { ..self, tables, layout_snapshot, last_commit_is_plain_text: false, }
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
