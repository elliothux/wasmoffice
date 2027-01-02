///|
/// Immutable DOCX formatting, table structure, comment, and revision records
/// stored inside `DocumentState`.

///|
/// Inline run formatting override/state extracted from or applied to `<w:rPr>`.
#derive(Debug, Eq, Compare, Hash)
pub struct RunFormat {
  bold : Bool?
  italic : Bool?
  color_hex : String?
}

///|
/// Return an empty `RunFormat` with no explicit overrides.
pub fn RunFormat::none() -> RunFormat {
  { bold: None, italic: None, color_hex: None, }
}

///|
/// Construct a `RunFormat` explicitly.
pub fn RunFormat::new(
  bold~ : Bool? = None,
  italic~ : Bool? = None,
  color_hex~ : String? = None,
) -> RunFormat {
  { bold, italic, color_hex, }
}

///|
/// Return whether no formatting field is set.
pub fn RunFormat::is_empty(self : RunFormat) -> Bool {
  self.bold is None && self.italic is None && self.color_hex is None
}

///|
/// Return a new `RunFormat` with any `Some` fields in `patch` overriding `self`.
pub fn RunFormat::apply_patch(self : RunFormat, patch : RunFormat) -> RunFormat {
  {
    bold: match patch.bold {
      Some(b) => Some(b)
      None => self.bold
    },
    italic: match patch.italic {
      Some(it) => Some(it)
      None => self.italic
    },
    color_hex: match patch.color_hex {
      Some(c) => Some(c)
      None => self.color_hex
    },
  }
}

///|
/// Vertical merge state of a WordprocessingML table cell (`<w:vMerge>`).
#derive(Debug, Eq, Compare, Hash)
pub(all) enum TableVMerge {
  MergeNone
  MergeRestart
  MergeContinue
}

///|
/// Immutable table cell model tracking grid span, vertical merge, cell paragraphs,
/// and source XML provenance for single-pass surgical saving.
#derive(Debug, Eq)
pub struct TableCellModel {
  grid_span : Int32
  v_merge : TableVMerge
  paragraph_ids : ReadOnlyArray[@base.NodeId]
  text : String
  xml_node_id : Int32
  template_tc_xml_node_id : Int32
  width_delta_twips : Int32
}

///|
/// Construct a validated `TableCellModel`.
pub fn TableCellModel::new(
  grid_span~ : Int32 = 1,
  v_merge~ : TableVMerge = MergeNone,
  paragraph_ids~ : ReadOnlyArray[@base.NodeId] = ReadOnlyArray::from_array([]),
  text~ : String = "",
  xml_node_id~ : Int32 = -1,
  template_tc_xml_node_id~ : Int32 = -1,
  width_delta_twips~ : Int32 = 0,
) -> TableCellModel {
  {
    grid_span: if grid_span >= 1 {
      grid_span
    } else {
      1
    },
    v_merge,
    paragraph_ids,
    text,
    xml_node_id,
    template_tc_xml_node_id,
    width_delta_twips,
  }
}

///|
/// Immutable table row model preserving `<w:tblHeader/>` repeating-header status
/// and source `<w:tr>` XML provenance.
#derive(Debug, Eq)
pub(all) struct TableRowModel {
  is_header : Bool
  cells : ReadOnlyArray[TableCellModel]
  xml_node_id : Int32
}

///|
/// Return the sum of logical grid columns spanned by this row.
pub fn TableRowModel::grid_col_count(self : TableRowModel) -> Int32 {
  let mut total = 0
  for cell in self.cells {
    total += cell.grid_span
  }
  total
}

///|
/// Immutable WordprocessingML `<w:tbl>` model stored inside `DocumentState`.
#derive(Debug, Eq)
pub(all) struct TableModel {
  id : @base.NodeId
  xml_node_id : Int32
  grid_cols_twips : ReadOnlyArray[Int32]
  rows : ReadOnlyArray[TableRowModel]
  revision : UInt64
  struct_dirty : Bool
}

///|
/// Return the number of rows in this table.
pub fn TableModel::row_count(self : TableModel) -> Int32 {
  self.rows.length()
}

///|
/// Return the number of logical grid columns in this table.
pub fn TableModel::col_count(self : TableModel) -> Int32 {
  self.grid_cols_twips.length()
}

///|
/// Return whether this table contains at least one repeating header row.
pub fn TableModel::has_header(self : TableModel) -> Bool {
  for row in self.rows {
    if row.is_header {
      return true
    }
  }
  false
}

///|
/// Convert this `TableModel` into layout metadata for pagination.
pub fn TableModel::to_layout_meta(self : TableModel) -> DocTableMeta {
  let col_widths_pt : Array[Double] = Array(
    capacity=self.grid_cols_twips.length(),
  )
  for twips in self.grid_cols_twips {
    col_widths_pt.push(if twips > 0 { twips.to_double() / 20.0 } else { 0.0 })
  }
  let meta_rows : Array[DocTableRowMeta] = Array(capacity=self.rows.length())
  for row in self.rows {
    let meta_cells : Array[DocTableCellMeta] = Array(
      capacity=row.cells.length(),
    )
    for cell in row.cells {
      meta_cells.push({
        text: cell.text,
        grid_span: cell.grid_span,
        v_merge: cell.v_merge,
      })
    }
    meta_rows.push({
      is_header: row.is_header,
      cells: ReadOnlyArray::from_array(meta_cells),
    })
  }
  {
    id: self.id,
    col_widths_pt: ReadOnlyArray::from_array(col_widths_pt),
    rows: ReadOnlyArray::from_array(meta_rows),
    revision: self.revision,
  }
}

///|
/// Immutable local comment record stored in or destined for `word/comments.xml`.
#derive(Debug, Eq)
pub(all) struct CommentModel {
  id : String
  author : String
  text : String
  date : String
}

///|
/// Classification of a tracked revision element (`<w:ins>` or `<w:del>`).
#derive(Debug, Eq, Compare, Hash)
pub(all) enum RevisionKind {
  Insertion
  Deletion
}

///|
/// Immutable tracked revision discovered in `word/document.xml`.
#derive(Debug, Eq)
pub(all) struct RevisionModel {
  id : String
  kind : RevisionKind
  paragraph_id : @base.NodeId
  author : String
  date : String
  text : String
  xml_node_id : Int32
}

///|
/// Return `(dirty_paragraphs, dirty_count)` with `id` removed if present.
pub fn DocumentState::unmark_dirty_id(
  self : DocumentState,
  id : @base.NodeId,
) -> (@immut_hashmap.HashMap[@base.NodeId, Bool], Int32) {
  if self.dirty_paragraphs.contains(id) {
    (self.dirty_paragraphs.remove(id), self.dirty_count - 1)
  } else {
    (self.dirty_paragraphs, self.dirty_count)
  }
}

///|
/// Remove `id` from a `(dirty_paragraphs, dirty_count)` pair if present.
pub fn unmark_dirty_pair(
  dirty_paragraphs : @immut_hashmap.HashMap[@base.NodeId, Bool],
  dirty_count : Int32,
  id : @base.NodeId,
) -> (@immut_hashmap.HashMap[@base.NodeId, Bool], Int32) {
  if dirty_paragraphs.contains(id) {
    (dirty_paragraphs.remove(id), dirty_count - 1)
  } else {
    (dirty_paragraphs, dirty_count)
  }
}

///|
/// Mark `id` dirty in a `(dirty_paragraphs, dirty_count)` pair if not already present.
pub fn mark_dirty_pair(
  dirty_paragraphs : @immut_hashmap.HashMap[@base.NodeId, Bool],
  dirty_count : Int32,
  id : @base.NodeId,
) -> (@immut_hashmap.HashMap[@base.NodeId, Bool], Int32) {
  if dirty_paragraphs.contains(id) {
    (dirty_paragraphs, dirty_count)
  } else {
    (dirty_paragraphs.insert(id, true), dirty_count + 1)
  }
}

///|
/// Opaque alias for the persistent dirty-paragraph index.
pub type DirtyParaMap = @immut_hashmap.HashMap[@base.NodeId, Bool]

///|
/// Return the underlying dirty-paragraph map and count for structural transitions.
pub fn DocumentState::dirty_state(
  self : DocumentState,
) -> (DirtyParaMap, Int32) {
  (self.dirty_paragraphs, self.dirty_count)
}
