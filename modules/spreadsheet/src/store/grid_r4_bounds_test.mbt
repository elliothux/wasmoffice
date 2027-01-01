///|
/// P58.3 Round 4 unit tests for `LiveSpanCursor::has_any_in_range`,
/// `has_any_beyond_bounds`, `SheetGrid::trim_empty_tail`, and overflow-safe
/// `SheetState` capacity/collect helpers.

///|
test "R4 store: has_any_in_range, has_any_beyond_bounds, and trim_empty_tail" {
  let max_r = @store.MAX_ROW
  let max_c = @store.MAX_COL
  let empty = @store.SheetGrid::with_dimensions(rows=max_r + 5, cols=max_c + 3)
  assert_true(
    !@store.LiveSpanCursor::has_any_in_range(empty, 1, 1, max_r + 5, max_c + 3),
  )
  assert_true(
    !@store.LiveSpanCursor::has_any_beyond_bounds(empty, max_r, max_c),
  )
  let trimmed_empty = empty.trim_empty_tail(max_r, max_c)
  assert_eq(trimmed_empty.row_axis.len(), max_r)
  assert_eq(trimmed_empty.col_axis.len(), max_c)
  assert_eq(trimmed_empty.structural_revision, empty.structural_revision)

  let (with_tail, _) = @store.SheetGrid::empty().set_cell(
    max_r,
    1,
    @store.CellRecord::new(
      coord=@store.CellCoord::new(row=max_r, col=1),
      value=@store.CellValue::Number(7.0),
    ),
  )
  let (shifted, _) = with_tail.insert_rows(1, 1)
  assert_eq(shifted.row_axis.len(), max_r + 1)
  assert_true(
    @store.LiveSpanCursor::has_any_in_range(shifted, max_r + 1, 1, max_r + 1, 1),
  )
  assert_true(
    @store.LiveSpanCursor::has_any_beyond_bounds(shifted, max_r, max_c),
  )
  // Occupied overflow cell must NOT be dropped by trim_empty_tail.
  let kept = shifted.trim_empty_tail(max_r, max_c)
  assert_eq(kept.row_axis.len(), max_r + 1)
  assert_true(@store.LiveSpanCursor::has_any_beyond_bounds(kept, max_r, max_c))

  // Sparse grid with cell at row 1 and empty tail up to MAX_ROW+1 trims cleanly.
  let (early_cell, _) = @store.SheetGrid::empty().set_cell(
    1,
    1,
    @store.CellRecord::new(
      coord=@store.CellCoord::new(row=1, col=1),
      value=@store.CellValue::Number(1.0),
    ),
  )
  let (padded, _) = early_cell.insert_rows(2, max_r)
  assert_true(padded.row_axis.len() > max_r)
  assert_true(
    !@store.LiveSpanCursor::has_any_in_range(
      padded,
      max_r + 1,
      1,
      padded.row_axis.len(),
      1,
    ),
  )
  assert_true(
    !@store.LiveSpanCursor::has_any_beyond_bounds(padded, max_r, max_c),
  )
  let trimmed = padded.trim_empty_tail(max_r, max_c)
  assert_eq(trimmed.row_axis.len(), max_r)
  assert_eq(trimmed.structural_revision, padded.structural_revision)
  assert_eq(
    trimmed.get_cell(1, 1).unwrap().value,
    @store.CellValue::Number(1.0),
  )

  // Column overflow check.
  let (col_tail, _) = @store.SheetGrid::empty().set_cell(
    1,
    max_c,
    @store.CellRecord::new(
      coord=@store.CellCoord::new(row=1, col=max_c),
      value=@store.CellValue::Number(9.0),
    ),
  )
  let (col_shifted, _) = col_tail.insert_cols(1, 1)
  assert_true(
    @store.LiveSpanCursor::has_any_beyond_bounds(col_shifted, max_r, max_c),
  )
  assert_eq(col_shifted.trim_empty_tail(max_r, max_c).col_axis.len(), max_c + 1)
}

///|
test "R4 store: SheetState collect_rows/cols overflow-safe and live/merge range checks" {
  let max_r = @store.MAX_ROW
  let max_c = @store.MAX_COL
  let c_last = @store.CellCoord::new(row=max_r, col=max_c)
  let rec = @store.CellRecord::new(
    coord=c_last,
    value=@store.CellValue::Number(42.0),
  )
  let sh = @store.SheetState::unloaded(
    id=@base.NodeId::new(1UL),
    sheet_id=1,
    name="Data",
    part_path="xl/worksheets/sheet1.xml",
  ).with_loaded(
    @immut_hashmap.HashMap::empty().insert(c_last, rec),
    is_protected=false,
    merge_ranges=ReadOnlyArray::from_array([
      @store.MergeRange::new(
        @store.CellCoord::new(row=max_r - 1, col=max_c - 1),
        c_last,
      ),
    ]),
  )
  assert_eq(sh.collect_rows(max_r, 2000000000).length(), 1)
  assert_eq(sh.collect_cols(max_c, 2000000000).length(), 1)
  assert_eq(sh.collect_rows(max_r + 1, 1).length(), 0)
  assert_true(sh.has_live_cell_in_rows(max_r, max_r))
  assert_true(!sh.has_live_cell_in_rows(1, max_r - 1))
  assert_true(sh.has_live_cell_in_cols(max_c, max_c))
  assert_true(!sh.has_live_cell_in_cols(1, max_c - 1))
  assert_true(sh.has_merge_in_rows(max_r - 1, max_r - 1))
  assert_true(!sh.has_merge_in_rows(1, max_r - 2))
  assert_true(sh.has_merge_in_cols(max_c - 1, max_c - 1))
  assert_true(!sh.has_merge_in_cols(1, max_c - 2))

  // Empty cell with style_index still counts as a live cell.
  let c_styled = @store.CellCoord::new(row=10, col=2)
  let styled_rec = @store.CellRecord::new(
    coord=c_styled,
    value=@store.CellValue::Empty,
    style_index=Some(1),
  )
  let styled_sh = sh.with_cell(styled_rec, dirty=true)
  assert_true(styled_sh.has_live_cell_in_rows(10, 10))
  assert_true(styled_sh.has_live_cell_in_cols(2, 2))
  let shifted_empty = styled_sh.with_delete_rows(max_r, 1).0
  assert_true(shifted_empty.has_live_cell_in_rows(10, 10))
  assert_true(!shifted_empty.has_live_cell_in_rows(max_r, max_r))
}
