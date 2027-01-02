///|
/// Picture styling, table models, and object mutation helpers for `ShapeModel` and `SlideData`.

///|
/// Picture crop (in 1/1000th percent per side, `0..100000`) and opacity
/// (in 1/1000th percent matching `<a:alphaModFix amt="..."/>`, `0..100000`).
#derive(Debug, Eq, Compare, Hash)
pub(all) struct PictureStyle {
  crop_l : Int32
  crop_t : Int32
  crop_r : Int32
  crop_b : Int32
  opacity_pct : Int32
}

///|
/// Return the uncropped, fully opaque default `PictureStyle`.
pub fn PictureStyle::default() -> PictureStyle {
  { crop_l: 0, crop_t: 0, crop_r: 0, crop_b: 0, opacity_pct: 100000, }
}

///|
fn validate_pct_100k(
  name : String,
  value : Int32,
) -> Unit raise @base.CoreError {
  guard value >= 0 && value <= 100000 else {
    raise @base.InvalidTarget(
      reason="picture \{name} must be in 0..100000 (got \{value})",
    )
  }
}

///|
/// Construct a validated `PictureStyle`.
/// Rejects out-of-range values and crops whose opposite sides sum to >= 100%.
pub fn PictureStyle::new(
  crop_l~ : Int32 = 0,
  crop_t~ : Int32 = 0,
  crop_r~ : Int32 = 0,
  crop_b~ : Int32 = 0,
  opacity_pct~ : Int32 = 100000,
) -> PictureStyle raise @base.CoreError {
  validate_pct_100k("crop_l", crop_l)
  validate_pct_100k("crop_t", crop_t)
  validate_pct_100k("crop_r", crop_r)
  validate_pct_100k("crop_b", crop_b)
  validate_pct_100k("opacity_pct", opacity_pct)
  guard crop_l + crop_r < 100000 else {
    raise @base.InvalidTarget(
      reason="horizontal picture crop must sum to < 100000",
    )
  }
  guard crop_t + crop_b < 100000 else {
    raise @base.InvalidTarget(
      reason="vertical picture crop must sum to < 100000",
    )
  }
  { crop_l, crop_t, crop_r, crop_b, opacity_pct, }
}

///|
/// Return a copy of `self` with optional field overrides validated.
pub fn PictureStyle::with_overrides(
  self : PictureStyle,
  crop_l~ : Int32? = None,
  crop_t~ : Int32? = None,
  crop_r~ : Int32? = None,
  crop_b~ : Int32? = None,
  opacity_pct~ : Int32? = None,
) -> PictureStyle raise @base.CoreError {
  PictureStyle::new(
    crop_l=crop_l.unwrap_or(self.crop_l),
    crop_t=crop_t.unwrap_or(self.crop_t),
    crop_r=crop_r.unwrap_or(self.crop_r),
    crop_b=crop_b.unwrap_or(self.crop_b),
    opacity_pct=opacity_pct.unwrap_or(self.opacity_pct),
  )
}

///|
/// Return whether any crop side is non-zero.
pub fn PictureStyle::has_crop(self : PictureStyle) -> Bool {
  self.crop_l > 0 || self.crop_t > 0 || self.crop_r > 0 || self.crop_b > 0
}

///|
/// Return whether opacity is strictly less than 100%.
pub fn PictureStyle::has_opacity(self : PictureStyle) -> Bool {
  self.opacity_pct < 100000
}

///|
/// Immutable cell extracted from `<a:tc>` inside a PPTX `<a:tbl>`.
#derive(Debug, Eq)
pub(all) struct TableCellModel {
  paragraphs : ReadOnlyArray[String]
  fill : ShapeColor?
  grid_span : Int32
  row_span : Int32
  h_merge : Bool
  v_merge : Bool
}

///|
/// Return a copy of this table cell with replaced paragraph texts.
pub fn TableCellModel::with_paragraphs(
  self : TableCellModel,
  paragraphs : ReadOnlyArray[String],
) -> TableCellModel {
  { ..self, paragraphs, }
}

///|
/// Immutable row extracted from `<a:tr>` inside a PPTX `<a:tbl>`.
#derive(Debug, Eq)
pub(all) struct TableRowModel {
  height_emu : Int64
  cells : ReadOnlyArray[TableCellModel]
}

///|
/// Immutable table extracted from `<p:graphicFrame><a:graphic><a:graphicData><a:tbl>`.
#derive(Debug, Eq)
pub(all) struct TableModel {
  col_widths_emu : ReadOnlyArray[Int64]
  rows : ReadOnlyArray[TableRowModel]
}

///|
/// Return the number of rows in this table.
pub fn TableModel::row_count(self : TableModel) -> Int32 {
  self.rows.length()
}

///|
/// Return the number of logical columns in this table.
pub fn TableModel::col_count(self : TableModel) -> Int32 {
  let mut cols = self.col_widths_emu.length()
  for row in self.rows {
    if row.cells.length() > cols {
      cols = row.cells.length()
    }
  }
  cols
}

///|
/// Look up the cell at `(row_index, col_index)`, if in bounds.
pub fn TableModel::cell(
  self : TableModel,
  row_index : Int32,
  col_index : Int32,
) -> TableCellModel? {
  if row_index < 0 || row_index >= self.rows.length() {
    return None
  }
  let cells = self.rows[row_index].cells
  if col_index < 0 || col_index >= cells.length() {
    return None
  }
  Some(cells[col_index])
}

///|
/// Return a copy of this table with cell `(row_index, col_index)` paragraphs replaced.
pub fn TableModel::with_cell_paragraphs(
  self : TableModel,
  row_index : Int32,
  col_index : Int32,
  paragraphs : ReadOnlyArray[String],
) -> TableModel raise @base.CoreError {
  guard row_index >= 0 && row_index < self.rows.length() else {
    raise @base.OutOfBounds(index=row_index, len=self.rows.length())
  }
  let row = self.rows[row_index]
  guard col_index >= 0 && col_index < row.cells.length() else {
    raise @base.OutOfBounds(index=col_index, len=row.cells.length())
  }
  let next_cells : Array[TableCellModel] = Array(capacity=row.cells.length())
  for i in 0..<row.cells.length() {
    if i == col_index {
      next_cells.push(row.cells[i].with_paragraphs(paragraphs))
    } else {
      next_cells.push(row.cells[i])
    }
  }
  let next_rows : Array[TableRowModel] = Array(capacity=self.rows.length())
  for r in 0..<self.rows.length() {
    if r == row_index {
      next_rows.push({
        height_emu: row.height_emu,
        cells: ReadOnlyArray::from_array(next_cells),
      })
    } else {
      next_rows.push(self.rows[r])
    }
  }
  {
    col_widths_emu: self.col_widths_emu,
    rows: ReadOnlyArray::from_array(next_rows),
  }
}

///|
/// Return whether this shape carries an `<a:tbl>` table model.
pub fn ShapeModel::is_table(self : ShapeModel) -> Bool {
  self.table is Some(_)
}

///|
/// Return a copy of this shape with updated bounds and `dirty_bounds` flag.
pub fn ShapeModel::with_bounds(
  self : ShapeModel,
  bounds_emu : ShapeBoundsEmu,
  dirty~ : Bool = true,
) -> ShapeModel {
  {
    ..self,
    bounds_emu,
    dirty: self.dirty || dirty,
    dirty_bounds: self.dirty_bounds || dirty,
  }
}

///|
/// Return a copy of a picture shape with updated `PictureStyle` and `dirty_picture_style` flag.
pub fn ShapeModel::with_picture_style(
  self : ShapeModel,
  picture_style : PictureStyle,
  dirty~ : Bool = true,
) -> ShapeModel raise @base.CoreError {
  guard self.kind is Picture(..) else {
    raise @base.InvalidTarget(
      reason="shape \{self.shape_id} is not a picture shape",
    )
  }
  {
    ..self,
    picture_style: Some(picture_style),
    dirty: self.dirty || dirty,
    dirty_picture_style: self.dirty_picture_style || dirty,
  }
}

///|
/// Return a copy of a table shape with an updated `TableModel` and `dirty_table` flag.
pub fn ShapeModel::with_table(
  self : ShapeModel,
  table : TableModel,
  dirty~ : Bool = true,
) -> ShapeModel raise @base.CoreError {
  guard self.table is Some(_) else {
    raise @base.InvalidTarget(
      reason="shape \{self.shape_id} is not a table shape",
    )
  }
  {
    ..self,
    table: Some(table),
    dirty: self.dirty || dirty,
    dirty_table: self.dirty_table || dirty,
  }
}

///|
/// Return a clean (non-dirty) copy of this shape for slide duplication.
pub fn ShapeModel::clean_copy(
  self : ShapeModel,
  kind~ : ShapeKind = self.kind,
) -> ShapeModel {
  {
    ..self,
    kind,
    dirty: false,
    dirty_text: false,
    dirty_bounds: false,
    dirty_picture_style: false,
    dirty_table: false,
  }
}
