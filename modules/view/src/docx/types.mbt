///|
/// Section-level page geometry, columns, odd/even margins, and header/footer specs.
#derive(Eq, Debug)
pub(all) struct SectionLayoutSpec {
  page_width : Double
  page_height : Double
  margin_top : Double
  margin_bottom : Double
  margin_left_odd : Double
  margin_right_odd : Double
  margin_left_even : Double
  margin_right_even : Double
  columns : Int32
  column_gap : Double
  header_template : String
  footer_template : String
  header_style : @text.TextStyle
  footer_style : @text.TextStyle
}

///|
pub fn SectionLayoutSpec::default() -> SectionLayoutSpec {
  let hf_style = @text.TextStyle::default()
  {
    page_width: 612.0,
    page_height: 792.0,
    margin_top: 72.0,
    margin_bottom: 72.0,
    margin_left_odd: 72.0,
    margin_right_odd: 72.0,
    margin_left_even: 72.0,
    margin_right_even: 72.0,
    columns: 1,
    column_gap: 18.0,
    header_template: "",
    footer_template: "",
    header_style: hf_style,
    footer_style: hf_style,
  }
}

///|
pub fn SectionLayoutSpec::margin_left(
  self : SectionLayoutSpec,
  is_even_page : Bool,
) -> Double {
  if is_even_page {
    self.margin_left_even
  } else {
    self.margin_left_odd
  }
}

///|
pub fn SectionLayoutSpec::margin_right(
  self : SectionLayoutSpec,
  is_even_page : Bool,
) -> Double {
  if is_even_page {
    self.margin_right_even
  } else {
    self.margin_right_odd
  }
}

///|
pub fn SectionLayoutSpec::column_count(self : SectionLayoutSpec) -> Int32 {
  if self.columns >= 1 {
    self.columns
  } else {
    1
  }
}

///|
pub fn SectionLayoutSpec::content_width(
  self : SectionLayoutSpec,
  is_even_page : Bool,
) -> Double {
  let w = self.page_width -
    self.margin_left(is_even_page) -
    self.margin_right(is_even_page)
  if w > 24.0 {
    w
  } else {
    24.0
  }
}

///|
pub fn SectionLayoutSpec::column_width(
  self : SectionLayoutSpec,
  is_even_page : Bool,
) -> Double {
  let cols = self.column_count()
  let content_w = self.content_width(is_even_page)
  let total_gap = if cols > 1 {
    (cols - 1).to_double() * self.column_gap
  } else {
    0.0
  }
  let w = (content_w - total_gap) / cols.to_double()
  if w > 24.0 {
    w
  } else {
    24.0
  }
}

///|
pub fn SectionLayoutSpec::body_height(self : SectionLayoutSpec) -> Double {
  let h = self.page_height - self.margin_top - self.margin_bottom
  if h > 12.0 {
    h
  } else {
    12.0
  }
}

///|
fn fnv_u64(hash : UInt64, value : UInt64) -> UInt64 {
  let mut h = hash
  let mut v = value
  for _ in 0..<8 {
    h = (h ^ (v & 0xFFUL)) * 0x100000001B3UL
    v = v >> 8
  }
  h
}

///|
fn fnv_f64(hash : UInt64, value : Double) -> UInt64 {
  fnv_u64(hash, value.reinterpret_as_uint64())
}

///|
fn fnv_i32(hash : UInt64, value : Int32) -> UInt64 {
  fnv_u64(hash, value.reinterpret_as_uint().to_uint64())
}

///|
fn fnv_string(hash : UInt64, value : String) -> UInt64 {
  let mut h = fnv_i32(hash, value.length())
  for i in 0..<value.length() {
    h = (h ^ value[i].to_uint64()) * 0x100000001B3UL
  }
  h
}

///|
fn fnv_style(hash : UInt64, style : @text.TextStyle) -> UInt64 {
  let mut h = fnv_string(hash, style.font_family)
  h = fnv_f64(h, style.font_size_pt)
  h = fnv_i32(h, style.weight)
  h = fnv_u64(h, if style.italic { 1UL } else { 0UL })
  h = fnv_f64(h, style.line_height_mult)
  h = fnv_f64(h, style.letter_spacing_pt)
  h = fnv_f64(h, style.tab_stop_pt)
  let dir_tag = match style.base_direction {
    @text.Ltr => 0UL
    @text.Rtl => 1UL
  }
  fnv_u64(h, dir_tag)
}

///|
/// Computes a deterministic 64-bit digest of effective page geometry and header/footer specs.
pub fn SectionLayoutSpec::geometry_digest(
  self : SectionLayoutSpec,
  is_even_page : Bool,
) -> UInt64 {
  let mut h = 0xCBF29CE484222325UL
  h = fnv_f64(h, self.page_width)
  h = fnv_f64(h, self.page_height)
  h = fnv_f64(h, self.margin_top)
  h = fnv_f64(h, self.margin_bottom)
  h = fnv_f64(h, self.margin_left(is_even_page))
  h = fnv_f64(h, self.margin_right(is_even_page))
  h = fnv_i32(h, self.column_count())
  h = fnv_f64(h, self.column_gap)
  h = fnv_string(h, self.header_template)
  h = fnv_string(h, self.footer_template)
  h = fnv_style(h, self.header_style)
  h = fnv_style(h, self.footer_style)
  h
}

///|
/// Footnote definition anchored to a paragraph block.
#derive(Eq, Debug)
pub(all) struct FootnoteDef {
  id : UInt64
  text : String
  style : @text.TextStyle
  revision : UInt64
}

///|
/// Floating object definition anchored to a paragraph block.
#derive(Eq, Debug)
pub(all) struct FloatDef {
  id : UInt64
  width : Double
  height : Double
  align_right : Bool
  revision : UInt64
}

///|
/// Vertical merge state of a table cell inside a paginated table row.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum TableVMerge {
  MergeNone
  MergeRestart
  MergeContinue
}

///|
/// One cell inside a table row.
#derive(Eq, Debug)
pub(all) struct TableCellDef {
  text : String
  style : @text.TextStyle
  revision : UInt64
  grid_span : Int32
  v_merge : TableVMerge
}

///|
/// One header or body row inside a table block.
#derive(Eq, Debug)
pub(all) struct TableRowDef {
  id : UInt64
  cells : ReadOnlyArray[TableCellDef]
  revision : UInt64
}

///|
/// Top-level block input for DOCX pagination.
#derive(Eq, Debug)
pub(all) enum LayoutBlock {
  Paragraph(
    id~ : @base.NodeId,
    text~ : String,
    style~ : @text.TextStyle,
    space_before~ : Double,
    space_after~ : Double,
    first_line_indent~ : Double,
    keep_next~ : Bool,
    keep_lines~ : Bool,
    footnotes~ : ReadOnlyArray[FootnoteDef],
    floats~ : ReadOnlyArray[FloatDef],
    revision~ : UInt64,
  )
  Table(
    id~ : @base.NodeId,
    header_rows~ : ReadOnlyArray[TableRowDef],
    body_rows~ : ReadOnlyArray[TableRowDef],
    col_widths~ : ReadOnlyArray[Double],
    row_padding~ : Double,
    revision~ : UInt64,
  )
  SectionBreak(
    id~ : @base.NodeId,
    spec~ : SectionLayoutSpec,
    revision~ : UInt64,
  )
}

///|
pub fn LayoutBlock::id(self : LayoutBlock) -> @base.NodeId {
  match self {
    Paragraph(id~, ..) => id
    Table(id~, ..) => id
    SectionBreak(id~, ..) => id
  }
}

///|
pub fn LayoutBlock::revision(self : LayoutBlock) -> UInt64 {
  match self {
    Paragraph(revision~, ..) => revision
    Table(revision~, ..) => revision
    SectionBreak(revision~, ..) => revision
  }
}

///|
/// Complete immutable layout input document backed by a persistent block sequence.
pub struct DocxLayoutDoc {
  blocks : @sequence.PersistentSeq[LayoutBlock]
  initial_section : SectionLayoutSpec
  doc_revision : UInt64
  blocks_xor_digest : UInt64
}

///|
/// Constructs a `DocxLayoutDoc` from an ordered array of layout blocks.
pub fn DocxLayoutDoc::from_blocks(
  blocks : ReadOnlyArray[LayoutBlock],
  initial_section~ : SectionLayoutSpec,
  doc_revision~ : UInt64,
) -> DocxLayoutDoc raise @base.CoreError {
  let entries : Array[@sequence.SeqEntry[LayoutBlock]] = Array(
    capacity=blocks.length(),
  )
  for b in blocks {
    entries.push(
      @sequence.SeqEntry::new(
        b.id(),
        @base.NodeRev::new(b.revision() + 1UL),
        1,
        b,
      ),
    )
  }
  {
    blocks: @sequence.PersistentSeq::from_array(entries),
    initial_section,
    doc_revision,
    blocks_xor_digest: xor_fold_entries(entries),
  }
}

///|
/// Returns the number of top-level layout blocks.
pub fn DocxLayoutDoc::block_count(self : DocxLayoutDoc) -> Int32 {
  self.blocks.length()
}

///|
/// Returns the layout block at 0-based `index`, if in bounds.
pub fn DocxLayoutDoc::block_at(
  self : DocxLayoutDoc,
  index : Int32,
) -> LayoutBlock? {
  match self.blocks.get_by_rank(index) {
    Some(entry) => Some(entry.payload)
    None => None
  }
}

///|
/// Bridges a real `@model.DocumentState` into a `DocxLayoutDoc`.
pub fn DocxLayoutDoc::from_document_state(
  state : @model.DocumentState,
  section~ : SectionLayoutSpec,
  default_style~ : @text.TextStyle,
) -> DocxLayoutDoc raise @base.CoreError {
  let paras = state.to_array()
  let entries : Array[@sequence.SeqEntry[LayoutBlock]] = Array(
    capacity=paras.length(),
  )
  for p in paras {
    let block = Paragraph(
      id=p.id,
      text=p.text,
      style=default_style,
      space_before=0.0,
      space_after=6.0,
      first_line_indent=0.0,
      keep_next=false,
      keep_lines=false,
      footnotes=[],
      floats=[],
      revision=p.content_rev.value(),
    )
    entries.push(
      @sequence.SeqEntry::new(
        p.id,
        @base.NodeRev::new(p.content_rev.value() + 1UL),
        p.text.length(),
        block,
      ),
    )
  }
  {
    blocks: @sequence.PersistentSeq::from_array(entries),
    initial_section: section,
    doc_revision: state.content_rev().value(),
    blocks_xor_digest: xor_fold_entries(entries),
  }
}

///|
/// Semantic placement category for a rendered line on a page.
#derive(Eq, Hash, Debug)
pub(all) enum PlacedLineKind {
  Body
  TableHeader
  TableCell
  Footnote
  Header
  Footer
}

///|
/// One shaped line positioned in page coordinates.
#derive(Eq, Debug)
pub(all) struct PlacedLine {
  block_id : @base.NodeId
  x : Double
  y : Double
  width : Double
  height : Double
  line : @text.ShapedLine
  kind : PlacedLineKind
}

///|
/// One floating box positioned in page coordinates.
#derive(Eq, Debug)
pub(all) struct PlacedFloat {
  float_id : UInt64
  x : Double
  y : Double
  width : Double
  height : Double
}

///|
/// Exact state boundary carried into and out of a page for reuse and resumption.
#derive(Eq, Debug)
pub(all) struct PageContinuationState {
  block_index : Int32
  intra_offset : Int32
  section_index : Int32
  pending_footnote_ids : ReadOnlyArray[(UInt64, UInt64)]
  pending_float_ids : ReadOnlyArray[(UInt64, UInt64)]
  is_even_page : Bool
  page_geometry_digest : UInt64
}

///|
/// Font dependency slice grouped by `(family_hint, weight, italic)`.
#derive(Eq, Debug)
pub(all) struct StyleDep {
  family_hint : String
  weight : Int32
  italic : Bool
  primary_face_ref : @fonts.FontFaceRef?
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
}

///|
/// Full paginated representation of one page with font/environment dependencies.
#derive(Eq, Debug)
pub(all) struct PageLayout {
  page_number : Int32
  section_index : Int32
  entry_state : PageContinuationState
  exit_state : PageContinuationState
  block_start_idx : Int32
  block_end_idx : Int32
  uses_numpages : Bool
  header_lines : ReadOnlyArray[PlacedLine]
  body_lines : ReadOnlyArray[PlacedLine]
  footnote_lines : ReadOnlyArray[PlacedLine]
  footer_lines : ReadOnlyArray[PlacedLine]
  floats : ReadOnlyArray[PlacedFloat]
  used_faces : ReadOnlyArray[@fonts.FontFaceRef]
  missed_codepoints : ReadOnlyArray[UInt32]
  family_hints : ReadOnlyArray[String]
  style_deps : ReadOnlyArray[StyleDep]
  env_primary_family : String
  env_fallback_families : ReadOnlyArray[String]
  env_language : String
  env_compat_mode : String
  env_shaping_flags : UInt32
  numpages_rendered : Int32
}

///|
/// Work limits for one pagination pass; values <= 0 mean unlimited.
#derive(Eq, Debug)
pub(all) struct PaginationBudget {
  max_pages : Int32
  max_blocks : Int32
}

///|
pub fn PaginationBudget::unlimited() -> PaginationBudget {
  { max_pages: 0, max_blocks: 0, }
}

///|
/// Identity snapshot pinning an `Incomplete` pagination task to its document and font environment.
#derive(Eq, Debug)
pub(all) struct PaginationTaskIdentity {
  task_id : UInt64
  doc_identity : UInt64
  env_identity : UInt64
}

///|
/// Completion status for a pagination pass.
#derive(Eq, Debug)
pub(all) enum PaginationStatus {
  Complete
  Incomplete(
    task_identity~ : PaginationTaskIdentity,
    resume_page_index~ : Int32,
    resume_state~ : PageContinuationState,
    remaining_blocks~ : Int32,
  )
}

///|
/// Incremental invalidation hint supplied by the caller.
#derive(Eq, Debug)
pub(all) struct DirtyHint {
  dirty_block_ids : Array[@base.NodeId]
  env_changed : Bool
  structural_change_from : Int32?
}

///|
pub fn DirtyHint::none() -> DirtyHint {
  { dirty_block_ids: [], env_changed: false, structural_change_from: None, }
}

///|
/// Telemetry describing work performed during a pagination call.
#derive(Eq, Debug)
pub(all) struct PaginationStats {
  total_pages : Int32
  visited_blocks : Int32
  reshaped_paragraphs : Int32
  relayed_pages : Int32
  reused_pages : Int32
  prefix_checked_pages : Int32
  copied_page_entries : Int32
  numpages_scanned_pages : Int32
  identity_hashed_blocks : Int32
  stopped_at_page : Int32
  cascade_pages : Int32
  full_summary_rebuilds : Int32
  status : PaginationStatus
}

///|
/// Output of a cold, incremental, or resumed pagination call backed by a persistent page sequence.
pub struct PaginationOutput {
  page_seq : @sequence.PersistentSeq[PageLayout]
  stats : PaginationStats
}

///|
/// Returns the number of pages in this output.
pub fn PaginationOutput::page_count(self : PaginationOutput) -> Int32 {
  self.page_seq.length()
}

///|
/// Returns the page layout at 0-based `index`.
pub fn PaginationOutput::page_at(
  self : PaginationOutput,
  index : Int32,
) -> PageLayout raise @base.CoreError {
  match self.page_seq.get_by_rank(index) {
    Some(entry) => entry.payload
    None => raise @base.OutOfBounds(index~, len=self.page_seq.length())
  }
}

///|
/// Materializes all pages lazily into an immutable array.
pub fn PaginationOutput::pages_array(
  self : PaginationOutput,
) -> ReadOnlyArray[PageLayout] {
  let entries = self.page_seq.to_array()
  let out : Array[PageLayout] = Array(capacity=entries.length())
  for entry in entries {
    out.push(entry.payload)
  }
  ReadOnlyArray::from_array(out)
}
