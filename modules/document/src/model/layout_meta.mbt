///|
/// Format-independent layout metadata extracted from a document for incremental pagination.

///|
/// Floating object extent and horizontal alignment anchored to a paragraph.
#derive(Eq, Debug)
pub(all) struct InlineFloatMeta {
  id : UInt64
  width_pt : Double
  height_pt : Double
  align_right : Bool
}

///|
/// Paragraph-level layout properties, footnote references, and anchored floats.
#derive(Eq, Debug)
pub(all) struct ParagraphLayoutMeta {
  font_family : String?
  font_size_pt : Double?
  space_before_pt : Double
  space_after_pt : Double
  first_line_indent_pt : Double
  keep_next : Bool
  keep_lines : Bool
  footnote_ids : ReadOnlyArray[String]
  floats : ReadOnlyArray[InlineFloatMeta]
}

///|
/// Return default empty paragraph layout metadata.
pub fn ParagraphLayoutMeta::default() -> ParagraphLayoutMeta {
  {
    font_family: None,
    font_size_pt: None,
    space_before_pt: 0.0,
    space_after_pt: 0.0,
    first_line_indent_pt: 0.0,
    keep_next: false,
    keep_lines: false,
    footnote_ids: [],
    floats: [],
  }
}

///|
/// Plain-text footnote payload keyed by OOXML footnote ID.
#derive(Eq, Debug)
pub(all) struct DocFootnoteMeta {
  id : String
  text : String
}

///|
/// Cell metadata extracted from a document table.
#derive(Eq, Debug)
pub(all) struct DocTableCellMeta {
  text : String
  grid_span : Int32
  v_merge : TableVMerge
}

///|
/// Row metadata extracted from a document table, marking repeating header rows.
#derive(Eq, Debug)
pub(all) struct DocTableRowMeta {
  is_header : Bool
  cells : ReadOnlyArray[DocTableCellMeta]
}

///|
/// Table structure and column widths extracted from a document body.
#derive(Eq, Debug)
pub(all) struct DocTableMeta {
  id : @base.NodeId
  col_widths_pt : ReadOnlyArray[Double]
  rows : ReadOnlyArray[DocTableRowMeta]
  revision : UInt64
}

///|
/// Section page geometry, column settings, and header/footer templates.
#derive(Eq, Debug)
pub(all) struct DocSectionMeta {
  page_width_pt : Double
  page_height_pt : Double
  margin_top_pt : Double
  margin_bottom_pt : Double
  margin_left_pt : Double
  margin_right_pt : Double
  columns : Int32
  column_gap_pt : Double
  header_template : String
  footer_template : String
}

///|
/// Return US Letter default section metadata with 1-inch margins.
pub fn DocSectionMeta::default() -> DocSectionMeta {
  {
    page_width_pt: 612.0,
    page_height_pt: 792.0,
    margin_top_pt: 72.0,
    margin_bottom_pt: 72.0,
    margin_left_pt: 72.0,
    margin_right_pt: 72.0,
    columns: 1,
    column_gap_pt: 18.0,
    header_template: "",
    footer_template: "",
  }
}

///|
/// Ordered body block reference inside a `DocLayoutSnapshot`.
#derive(Eq, Debug)
pub(all) enum DocBodyBlock {
  ParagraphRef(@base.NodeId)
  TableBlock(DocTableMeta)
  SectionBreakBlock(@base.NodeId, DocSectionMeta)
}

///|
/// Format-independent semantic layout snapshot attached to a `DocumentState`.
#derive(Eq, Debug)
pub(all) struct DocLayoutSnapshot {
  body_blocks : ReadOnlyArray[DocBodyBlock]
  paragraph_meta : Map[@base.NodeId, ParagraphLayoutMeta]
  footnotes : Map[String, DocFootnoteMeta]
  initial_section : DocSectionMeta
}
