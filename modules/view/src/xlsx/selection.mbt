///|
/// View specification and volatile selection overlay geometry for XLSX worksheets.

///|
let xlsx_selection_fill : @scene.Rgba8 = {
  r: b'\x25',
  g: b'\x63',
  b: b'\xEB',
  a: b'\x30',
}

///|
let xlsx_active_border : @scene.Rgba8 = {
  r: b'\x25',
  g: b'\x63',
  b: b'\xEB',
  a: b'\xFF',
}

///|
/// Geometry and tiling specification for projecting a worksheet window.
#derive(Eq, Debug)
pub(all) struct SheetViewSpec {
  default_row_height : Double
  default_col_width : Double
  max_rows : Int32
  max_cols : Int32
  region_rows : Int32
  region_cols : Int32
  text_style : @text.TextStyle
}

///|
pub fn SheetViewSpec::default() -> SheetViewSpec {
  {
    default_row_height: 20.0,
    default_col_width: 88.0,
    max_rows: @store.MAX_ROW,
    max_cols: @store.MAX_COL,
    region_rows: 32,
    region_cols: 16,
    text_style: @text.TextStyle::default(),
  }
}

///|
/// Volatile selection state rendered solely via `OverlayItem`s (0 content bytes).
#derive(Eq, Debug)
pub(all) struct SheetSelection {
  active : @store.CellCoord
  range_start : @store.CellCoord
  range_end : @store.CellCoord
}

///|
pub fn SheetSelection::single(coord : @store.CellCoord) -> SheetSelection {
  { active: coord, range_start: coord, range_end: coord, }
}

///|
pub fn SheetSelection::range(
  start : @store.CellCoord,
  end : @store.CellCoord,
  active~ : @store.CellCoord = start,
) -> SheetSelection {
  { active, range_start: start, range_end: end, }
}

///|
/// Converts a cell selection into volatile `OverlayItem`s in sheet coordinates.
pub fn SheetSelection::to_overlays(
  self : SheetSelection,
  spec : SheetViewSpec,
) -> ReadOnlyArray[@scene.OverlayItem] {
  let r1 = self.range_start.row.min(self.range_end.row).max(1)
  let r2 = self.range_start.row.max(self.range_end.row).min(spec.max_rows)
  let c1 = self.range_start.col.min(self.range_end.col).max(1)
  let c2 = self.range_start.col.max(self.range_end.col).min(spec.max_cols)
  let items : Array[@scene.OverlayItem] = []
  if r1 <= r2 && c1 <= c2 {
    items.push({
      kind: @scene.Selection,
      x: (c1 - 1).to_double() * spec.default_col_width,
      y: (r1 - 1).to_double() * spec.default_row_height,
      w: (c2 - c1 + 1).to_double() * spec.default_col_width,
      h: (r2 - r1 + 1).to_double() * spec.default_row_height,
      color: xlsx_selection_fill,
    })
  }
  items.push({
    kind: @scene.Caret,
    x: (self.active.col - 1).to_double() * spec.default_col_width,
    y: (self.active.row - 1).to_double() * spec.default_row_height,
    w: spec.default_col_width,
    h: spec.default_row_height,
    color: xlsx_active_border,
  })
  ReadOnlyArray::from_array(items)
}

///|
/// Converts a cell selection into volatile `OverlayItem`s in screen-space
/// viewport coordinates. Do not pass the result to
/// `XlsxWindowProjector::project_*`, which expects document-space overlays and
/// applies `viewport` itself.
pub fn SheetSelection::to_overlays_for_viewport(
  self : SheetSelection,
  spec : SheetViewSpec,
  viewport : @scene.ViewportSpec,
) -> ReadOnlyArray[@scene.OverlayItem] {
  let doc_items = self.to_overlays(spec)
  let out : Array[@scene.OverlayItem] = Array(capacity=doc_items.length())
  for item in doc_items {
    out.push(item.transform_by_viewport(viewport))
  }
  ReadOnlyArray::from_array(out)
}
