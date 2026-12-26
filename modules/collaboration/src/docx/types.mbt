///|
/// Core types, constants, UTF-16/surrogate-pair helpers, and StickyIndex token
/// encoding for P49 DOCX collaborative editing.

///|
/// Per-edit budget limits from P49 specification.
pub const MaxDocxEditTextUnits : Int32 = 100_000

///|
pub const MaxDocxEditBlocks : Int32 = 1_024

///|
/// Tag keys stored inside Yrs embedded marker objects in each story stream.
pub const EmbedKindKey : String = "__wo"

///|
pub const EmbedIdKey : String = "id"

///|
pub const EmbedKindPara : String = "para"

///|
pub const EmbedKindTable : String = "table"

///|
pub const EmbedKindInline : String = "embed"

///|
/// Error raised by DOCX collaboration operations.
#derive(Debug)
pub(all) suberror DocxError {
  DocxError(code~ : @protocol.CollabErrorCode, message~ : String)
}

///|
/// Per-edit resource budget enforced atomically before any document mutation.
#derive(Eq, Debug)
pub(all) struct DocxBudget {
  max_text_units : Int32
  max_blocks : Int32
  crdt_budget : @protocol.BudgetConfig
}

///|
pub fn DocxBudget::default() -> DocxBudget {
  {
    max_text_units: MaxDocxEditTextUnits,
    max_blocks: MaxDocxEditBlocks,
    crdt_budget: @protocol.BudgetConfig::default(),
  }
}

///|
/// Collaborator role validated on every write, comment, and review decision.
#derive(Eq, Debug)
pub(all) enum DocxRole {
  Editor
  Commenter
  Reviewer
  ReadOnly
}

///|
/// Document- or story-level protection mode re-validated before committing edits.
#derive(Eq, Debug)
pub(all) enum DocxProtectionMode {
  Unprotected
  ReadOnly
  CommentsOnly
  TrackedChangesOnly
  FormsOnly
}

///|
/// Logical story classification inside a DOCX package.
#derive(Eq, Debug)
pub(all) enum StoryKind {
  MainBody
  TableCell(table_id~ : String, row_id~ : String, cell_id~ : String)
  Header(part_id~ : String)
  Footer(part_id~ : String)
  Footnote(part_id~ : String)
  Endnote(part_id~ : String)
  CommentBody(comment_id~ : String)
}

///|
/// Table row metadata linking stable row IDs to independent child cell story IDs.
#derive(Eq, Debug)
pub(all) struct TableRowMeta {
  row_id : String
  cell_ids : Array[String]
}

///|
/// Atomic slot kinds that occupy a single UTF-16 slot in their parent story stream.
#derive(Eq, Debug)
pub(all) enum SlotKind {
  Table(rows~ : Array[TableRowMeta])
  InlineEmbed(embed_kind~ : String, payload_ref~ : String, locked~ : Bool)
}

///|
/// Metadata for an atomic slot (table or inline embedded object).
#derive(Eq, Debug)
pub(all) struct SlotMeta {
  slot_id : String
  story_id : String
  kind : SlotKind
  mut deleted : Bool
}

///|
/// Addressable paragraph properties carried by a paragraph boundary marker.
#derive(Eq, Debug)
pub(all) struct ParagraphProps {
  style_id : String?
  alignment : String?
  has_section_props : Bool
  is_protected : Bool
  nested_control_id : String?
  opaque_props : Array[(String, String)]
}

///|
pub fn ParagraphProps::default() -> ParagraphProps {
  {
    style_id: None,
    alignment: None,
    has_section_props: false,
    is_protected: false,
    nested_control_id: None,
    opaque_props: [],
  }
}

///|
/// Locked content control boundary within a story.
#derive(Eq, Debug)
pub(all) struct LockedControl {
  control_id : String
  para_id : String
  start_utf16 : Int32
  end_utf16 : Int32
  locked : Bool
}

///|
/// Field boundary (e.g. PAGE, TOC, REF) guarded against partial edits.
#derive(Eq, Debug)
pub(all) struct FieldBoundaryRange {
  field_id : String
  para_id : String
  start_utf16 : Int32
  end_utf16 : Int32
  locked : Bool
}

///|
/// Alias retained after merging a paragraph until safe garbage collection.
#derive(Eq, Debug)
pub(all) struct ParaMergeAlias {
  merged_para_id : String
  surviving_para_id : String
  story_id : String
  kept_props_from : String
  op_id : @crdt.OpId
  safe_to_gc : Bool
}

///|
/// Sticky position affinity for `StoryPoint`.
#derive(Eq, Debug)
pub(all) enum Affinity {
  Before
  After
}

///|
pub fn Affinity::as_str(self : Affinity) -> String {
  match self {
    Before => "before"
    After => "after"
  }
}

///|
pub fn Affinity::from_str(s : String) -> Affinity? {
  match s {
    "before" => Some(Before)
    "after" => Some(After)
    _ => None
  }
}

///|
pub fn Affinity::to_yrs_assoc(self : Affinity) -> @yrs.Assoc {
  match self {
    Before => @yrs.Assoc::Before
    After => @yrs.Assoc::After
  }
}

///|
/// Relative anchor backed by Yrs `StickyIndex` tokens so it survives pagination,
/// zoom, and XML run splitting without relying on mutable UTF-16 indices.
#derive(Eq, Debug)
pub(all) struct StoryPoint {
  generation : String
  story_id : String
  left : String?
  right : String?
  affinity : Affinity
  anchor_para_id : String
}

///|
/// Relative range whose start sticks right (`After`) and end sticks left (`Before`)
/// so outer typing never expands the selection while inner typing stays inside.
#derive(Eq, Debug)
pub(all) struct StoryRange {
  start : StoryPoint
  end : StoryPoint
}

///|
/// Resolution status for a single `StoryPoint`.
#derive(Eq, Debug)
pub(all) enum AnchorStatus {
  Resolved(
    story_id~ : String,
    para_id~ : String,
    utf16_offset~ : Int32,
    approx_boundary~ : Bool,
  )
  Orphaned(story_id~ : String, last_para_id~ : String, reason~ : String)
  Invalid(code~ : @protocol.CollabErrorCode, reason~ : String)
}

///|
/// Resolution status for a `StoryRange`.
#derive(Eq, Debug)
pub(all) enum RangeStatus {
  ResolvedRange(
    story_id~ : String,
    para_id~ : String,
    start_utf16~ : Int32,
    end_utf16~ : Int32,
    text~ : String,
  )
  OrphanedRange(
    story_id~ : String,
    last_para_id~ : String,
    context_snippet~ : String,
    reason~ : String,
  )
  InvalidRange(code~ : @protocol.CollabErrorCode, reason~ : String)
}

///|
/// Explicit tri-state character formatting value.
#derive(Eq, Debug)
pub(all) enum AttrValue {
  Inherit
  Off
  Value(String)
}

///|
/// Immutable character formatting attribute op scoped to observed item IDs.
#derive(Eq, Debug)
pub(all) struct FormatOp {
  op_id : @crdt.OpId
  lamport : UInt64
  preds : Array[@crdt.OpId]
  story_id : String
  key : String
  value : AttrValue
  observed_items : Array[String]
  opaque_attr : Bool
}

///|
/// Provenance retained for a resolved formatting key on an item or run.
#derive(Eq, Debug)
pub(all) struct FormatProvenance {
  key : String
  value : AttrValue
  winning_op_id : String
  lamport : UInt64
  overridden_ops : Array[String]
}

///|
/// Coalesced output run combining compatible semantic and opaque attributes.
#derive(Eq, Debug)
pub(all) struct NormalizedRun {
  para_id : String
  text : String
  attrs : Array[(String, AttrValue)]
  opaque_attrs : Array[(String, String)]
}

///|
/// One reply inside an independent comment thread.
#derive(Eq, Debug)
pub(all) struct CommentReply {
  reply_id : String
  author_id : String
  text : String
  created_op : @crdt.OpId
  lamport : UInt64
  preds : Array[@crdt.OpId]
  deleted : Bool
}

///|
/// Independent comment thread (`docx.comments`) preserving orphan context.
#derive(Eq, Debug)
pub(all) struct CommentThread {
  thread_id : String
  author_id : String
  body : String
  range : StoryRange
  observed_items : Array[String]
  context_snippet : String
  last_para_id : String
  mut resolved : Bool
  mut needs_review : Bool
  mut orphaned : Bool
  mut deleted : Bool
  mut resolved_op : @crdt.OpId?
  mut resolved_lamport : UInt64?
  mut resolved_preds : Array[@crdt.OpId]
  created_op : @crdt.OpId
  lamport : UInt64
  replies : Array[CommentReply]
}

///|
/// Tracked change revision kind (`w:ins` / `w:del`).
#derive(Eq, Debug)
pub(all) enum ReviewKind {
  Insert
  Delete
}

///|
/// Review decision applied to a `ReviewMark`.
#derive(Eq, Debug)
pub(all) enum ReviewDecision {
  Accept
  Reject
}

///|
/// One immutable review decision record for conflict preservation.
#derive(Eq, Debug)
pub(all) struct ReviewDecisionRecord {
  op_id : @crdt.OpId
  lamport : UInt64
  author_id : String
  decision : ReviewDecision
}

///|
/// Tracked change mark (`docx.revisions`).
/// `author_id` is always bound from the server/session actor identity.
#derive(Eq, Debug)
pub(all) struct ReviewMark {
  revision_id : String
  kind : ReviewKind
  author_id : String
  range : StoryRange
  observed_items : Array[String]
  original_text : String
  created_op : @crdt.OpId
  lamport : UInt64
  mut settled : ReviewDecision?
  decisions : Array[ReviewDecisionRecord]
  mut conflict : Bool
  mut conflict_reason : String?
}

///|
/// Conflict classification emitted instead of silent data loss.
#derive(Eq, Debug)
pub(all) enum DocxConflictKind {
  SplitMergeContainer
  SectionBoundary
  NestedControl
  DeletedContainerPeerWrite
  OppositeReviewDecision
  UnopenedStoryWrite
  ProtectedTarget
  FieldBoundary
}

///|
/// Explicit branch/conflict record preserved for audit and save gating.
#derive(Eq, Debug)
pub(all) struct DocxConflict {
  conflict_id : String
  kind : DocxConflictKind
  story_id : String
  target_id : String
  reason : String
  preserved_peer_content : String?
  blocking_save : Bool
}

///|
/// Outcome of committing or checking an IME composition draft.
#derive(Eq, Debug)
pub(all) enum ImeDraftStatus {
  Active
  Committed(utf16_offset~ : Int32)
  NeedsExportOrReselect(reason~ : String, draft_text~ : String)
  Cancelled
}

///|
/// Local-only IME draft anchored by `StoryPoint`. Never emits pre-edit text as
/// a revision or presence frame before final composition commit.
#derive(Eq, Debug)
pub(all) struct ImeDraft {
  draft_id : String
  story_id : String
  anchor : StoryPoint
  mut text : String
  mut status : ImeDraftStatus
}

///|
/// Cancel-safe staged edit step validated before mutating any story.
#derive(Eq, Debug)
pub(all) enum DocxEditStep {
  InsertText(story_id~ : String, utf16_offset~ : Int32, text~ : String)
  DeleteText(story_id~ : String, utf16_offset~ : Int32, length~ : Int32)
  SplitParagraph(
    story_id~ : String,
    para_id~ : String,
    utf16_offset~ : Int32,
    new_para_id~ : String,
    props~ : ParagraphProps,
  )
  MergeParagraphs(
    story_id~ : String,
    left_para_id~ : String,
    right_para_id~ : String,
    keep_left_props~ : Bool,
  )
  FormatRange(
    story_id~ : String,
    start_utf16~ : Int32,
    end_utf16~ : Int32,
    key~ : String,
    value~ : AttrValue,
    opaque_attr~ : Bool,
  )
}

///|
/// Cancel-safe staged edit batch enforcing `100_000` text units & `1_024` blocks.
pub struct DocxEditBatch {
  steps : Array[DocxEditStep]
  mut text_units : Int32
  mut touched_blocks : Int32
  mut cancelled : Bool
}

///|
pub fn DocxEditBatch::new() -> DocxEditBatch {
  { steps: [], text_units: 0, touched_blocks: 0, cancelled: false, }
}

///|
pub fn DocxEditBatch::cancel(self : DocxEditBatch) -> Unit {
  self.steps.clear()
  self.text_units = 0
  self.touched_blocks = 0
  self.cancelled = true
}

///|
pub fn DocxEditBatch::is_cancelled(self : DocxEditBatch) -> Bool {
  self.cancelled
}

///|
pub fn DocxEditBatch::step_count(self : DocxEditBatch) -> Int32 {
  self.steps.length()
}

///|
pub fn DocxEditBatch::push(
  self : DocxEditBatch,
  step : DocxEditStep,
  budget~ : DocxBudget = DocxBudget::default(),
) -> Unit raise DocxError {
  guard !self.cancelled else {
    raise DocxError(
      code=Conflict,
      message="Cannot append to a cancelled DOCX edit batch",
    )
  }
  let (add_units, add_blocks) : (Int32, Int32) = match step {
    InsertText(text~, ..) => (text.length(), 0)
    DeleteText(length~, ..) => (length, 0)
    SplitParagraph(..) => (0, 1)
    MergeParagraphs(..) => (0, 1)
    FormatRange(start_utf16~, end_utf16~, ..) => (end_utf16 - start_utf16, 0)
  }
  guard add_units >= 0 else {
    raise DocxError(code=Unsupported, message="Negative edit text unit count")
  }
  let next_units = self.text_units.to_int64() + add_units.to_int64()
  guard next_units <= budget.max_text_units.to_int64() else {
    raise DocxError(
      code=LimitExceeded,
      message="Edit exceeds max text units (\{budget.max_text_units})",
    )
  }
  let next_blocks = self.touched_blocks.to_int64() + add_blocks.to_int64()
  guard next_blocks <= budget.max_blocks.to_int64() else {
    raise DocxError(
      code=LimitExceeded,
      message="Edit exceeds max blocks (\{budget.max_blocks})",
    )
  }
  self.steps.push(step)
  self.text_units = next_units.to_int()
  self.touched_blocks = next_blocks.to_int()
}

///|
/// Explicitly declare blocks touched by a batch (e.g. multi-paragraph paste).
pub fn DocxEditBatch::add_block_count(
  self : DocxEditBatch,
  blocks : Int32,
  budget~ : DocxBudget = DocxBudget::default(),
) -> Unit raise DocxError {
  guard !self.cancelled else {
    raise DocxError(code=Conflict, message="Batch is cancelled")
  }
  guard blocks >= 0 else {
    raise DocxError(code=Unsupported, message="Negative block count")
  }
  let next_blocks = self.touched_blocks.to_int64() + blocks.to_int64()
  guard next_blocks <= budget.max_blocks.to_int64() else {
    raise DocxError(
      code=LimitExceeded,
      message="Edit exceeds max blocks (\{budget.max_blocks})",
    )
  }
  self.touched_blocks = next_blocks.to_int()
}

///|
/// Returns true if UTF-16 code unit `cu` is a high surrogate (`0xD800..0xDBFF`).
pub fn is_high_surrogate(cu : Int32) -> Bool {
  cu >= 0xD800 && cu <= 0xDBFF
}

///|
/// Returns true if UTF-16 code unit `cu` is a low surrogate (`0xDC00..0xDFFF`).
pub fn is_low_surrogate(cu : Int32) -> Bool {
  cu >= 0xDC00 && cu <= 0xDFFF
}

///|
/// Validates that `utf16_offset` does not split a UTF-16 surrogate pair inside `s`.
pub fn assert_utf16_boundary(
  s : String,
  utf16_offset : Int32,
) -> Unit raise DocxError {
  let n = s.length()
  guard utf16_offset >= 0 && utf16_offset <= n else {
    raise DocxError(
      code=Conflict,
      message="UTF-16 offset \{utf16_offset} out of bounds 0..\{n}",
    )
  }
  if utf16_offset > 0 && utf16_offset < n {
    let prev = s.code_unit_at(utf16_offset - 1).to_int()
    let next = s.code_unit_at(utf16_offset).to_int()
    if is_high_surrogate(prev) && is_low_surrogate(next) {
      raise DocxError(
        code=Unsupported,
        message="UTF-16 offset \{utf16_offset} splits a surrogate pair",
      )
    }
  }
}

///|
/// Rejects unpaired surrogates in newly inserted text payloads.
pub fn assert_well_formed_utf16(s : String) -> Unit raise DocxError {
  let n = s.length()
  let mut i = 0
  while i < n {
    let cu = s.code_unit_at(i).to_int()
    if is_high_surrogate(cu) {
      guard i + 1 < n && is_low_surrogate(s.code_unit_at(i + 1).to_int()) else {
        raise DocxError(
          code=Unsupported,
          message="Unpaired high surrogate in text payload at UTF-16 index \{i}",
        )
      }
      i = i + 2
    } else if is_low_surrogate(cu) {
      raise DocxError(
        code=Unsupported,
        message="Unpaired low surrogate in text payload at UTF-16 index \{i}",
      )
    } else {
      i = i + 1
    }
  }
}

///|
/// Returns true if an attribute key is opaque layout/typography metadata that
/// must be preserved verbatim and excluded from semantic sort order.
pub fn is_opaque_attr_key(key : String) -> Bool {
  key == "font" ||
  key == "rFonts" ||
  key == "fontFamily" ||
  key == "lineNumber" ||
  key == "lineNo" ||
  key == "pixelWidth" ||
  key == "px" ||
  key.has_prefix("opaque:") ||
  key.has_prefix("layout:")
}

///|
/// Returns true if a code point is a combining mark (basic UAX #29 subset for
/// cursor/grapheme movement over combining sequences).
fn is_combining_mark(cp : Int32) -> Bool {
  (cp >= 0x0300 && cp <= 0x036F) ||
  (cp >= 0x1AB0 && cp <= 0x1AFF) ||
  (cp >= 0x1DC0 && cp <= 0x1DFF) ||
  (cp >= 0x20D0 && cp <= 0x20FF) ||
  (cp >= 0xFE20 && cp <= 0xFE2F) ||
  (cp >= 0xFE00 && cp <= 0xFE0F)
}

///|
/// Advances `utf16_offset` to the next grapheme boundary without splitting
/// surrogate pairs, combining sequences, or ZWJ joins.
pub fn next_grapheme_boundary(s : String, utf16_offset : Int32) -> Int32 {
  let n = s.length()
  if utf16_offset >= n {
    return n
  }
  let mut i = utf16_offset
  if is_high_surrogate(s.code_unit_at(i).to_int()) && i + 1 < n {
    i = i + 2
  } else {
    i = i + 1
  }
  while i < n {
    let cu = s.code_unit_at(i).to_int()
    if cu == 0x200D {
      // ZWJ consumes joiner and following code point
      i = i + 1
      if i < n {
        if is_high_surrogate(s.code_unit_at(i).to_int()) && i + 1 < n {
          i = i + 2
        } else {
          i = i + 1
        }
      }
      continue
    }
    if is_combining_mark(cu) {
      i = i + 1
      continue
    }
    break
  }
  i
}

///|
fn hex_nibble(n : Int32) -> Char {
  if n < 10 {
    (48 + n).unsafe_to_char()
  } else {
    (87 + n).unsafe_to_char()
  }
}

///|
fn from_hex_nibble(cu : Int32) -> Int32? {
  if cu >= 48 && cu <= 57 {
    Some(cu - 48)
  } else if cu >= 97 && cu <= 102 {
    Some(cu - 87)
  } else if cu >= 65 && cu <= 70 {
    Some(cu - 55)
  } else {
    None
  }
}

///|
/// Encodes a Yrs `StickyIndex` into a canonical ASCII token (`"s1:<hex>"`).
pub fn encode_sticky_token(idx : @yrs.StickyIndex) -> String {
  let raw = idx.encode_v1()
  let sb = StringBuilder()
  sb.write_string("s1:")
  for i in 0..<raw.length() {
    let b = raw[i].to_int()
    sb.write_char(hex_nibble((b >> 4) & 0x0F))
    sb.write_char(hex_nibble(b & 0x0F))
  }
  sb.to_string()
}

///|
/// Decodes a `"s1:<hex>"` token back into a Yrs `StickyIndex`.
pub fn decode_sticky_token(token : String) -> @yrs.StickyIndex? {
  if !token.has_prefix("s1:") {
    return None
  }
  let hex_len = token.length() - 3
  if hex_len <= 0 || hex_len % 2 != 0 {
    return None
  }
  let byte_len = hex_len / 2
  let buf : Array[Byte] = []
  for i in 0..<byte_len {
    let hi = from_hex_nibble(token.code_unit_at(3 + i * 2).to_int())
    let lo = from_hex_nibble(token.code_unit_at(3 + i * 2 + 1).to_int())
    match (hi, lo) {
      (Some(h), Some(l)) => buf.push(((h << 4) | l).to_byte())
      _ => return None
    }
  }
  let bytes = Bytes::from_array(buf)
  let decoded = @yrs.StickyIndex::decode_v1(bytes) catch { _ => return None }
  Some(decoded)
}

///|
/// Formats a Yrs item `Id` as a lossless string key (`"<client>:<clock>"`).
pub fn yrs_id_key(id : @yrs.Id) -> String {
  "\{id.client}:\{id.clock}"
}

///|
/// Parses a `"<client>:<clock>"` key back into a Yrs item `Id`.
pub fn parse_yrs_id_key(s : String) -> @yrs.Id? {
  let colon = match s.find(":") {
    Some(i) => i
    None => return None
  }
  if colon <= 0 || colon + 1 >= s.length() {
    return None
  }
  let client_str = s[:colon].to_owned()
  let clock_str = s[colon + 1:].to_owned()
  let client = @protocol.parse_u64_decimal(client_str) catch {
    _ => return None
  }
  let clock_u64 = @protocol.parse_u64_decimal(clock_str) catch {
    _ => return None
  }
  if clock_u64 > 0xFFFFFFFFUL {
    return None
  }
  Some({ client, clock: clock_u64.to_uint(), })
}

///|
/// Formats a Yrs `Id` as a sticky item reference stored on `StoryPoint`.
pub fn sticky_token_id_key(token : String) -> String? {
  match decode_sticky_token(token) {
    Some(si) =>
      match si.id() {
        Some(id) => Some(yrs_id_key(id))
        None => None
      }
    None => None
  }
}

///|
/// Builds the Yrs root name for a story stream.
pub fn story_crdt_root(story_id : String) -> String {
  "docx:story:\{story_id}"
}

///|
/// Checks whether an `AttrValue` list has identical keys/values for run coalescing.
pub fn same_attrs(
  a : Array[(String, AttrValue)],
  b : Array[(String, AttrValue)],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i].0 != b[i].0 || a[i].1 != b[i].1 {
      return false
    }
  }
  true
}

///|
/// Checks whether opaque attribute lists match verbatim for run coalescing.
pub fn same_opaque_attrs(
  a : Array[(String, String)],
  b : Array[(String, String)],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i].0 != b[i].0 || a[i].1 != b[i].1 {
      return false
    }
  }
  true
}
