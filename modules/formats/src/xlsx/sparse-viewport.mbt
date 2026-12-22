///|
#derive(Eq)
priv struct SparseViewportKey {
  revision : Int32
  window_version : Int32
  sheet : String
  scroll_x : Double
  scroll_y : Double
  width : Double
  height : Double
  reveal : Bool
  selection_sheet : String
  focus : Address
  split_scroll : (Double, Double, String)?
}

///|
priv struct SparseViewportState {
  key : SparseViewportKey
  fetched_ranges : Array[Range]
  extra_cells : Map[(Int32, Int32), Cell]
  extra_row_styles : Map[Int32, Int32]
  extra_row_heights : Map[Int32, Double]
  mut has_extra_sparse : Bool
  mut fetched_row_count : Int32
}

///|
priv enum SparseViewportOutcome {
  NeedsRefresh
  Ready(
    Dimensions,
    Double,
    Double,
    Double,
    SplitViewport?,
    Array[GridBand],
    Map[(Int32, Int32), Cell],
    Map[Int32, Int32],
    Bool,
    Bool,
  )
}

///|
fn sparse_row_height_defaults(
  current : Sheet,
  dimensions : Dimensions,
) -> (Bool, Double) raise @failure.Failure {
  let zero_height = dimensions.rows.default_size == 0.0
  let default_row_height = if !zero_height {
    dimensions.rows.default_size
  } else {
    let props = Tree::worksheet_properties(current.document)
    props
    .one(props.sheet_root().id, "sheetFormatPr")
    .bind(node => node.attribute("defaultRowHeight"))
    .map(value => dimension(value, 409.5))
    .unwrap_or(15.0)
  }
  (zero_height, default_row_height)
}

///|
/// Inserts non-overlapping intervals from `extra_spans` without overriding existing row spans.
fn dimensions_with_axis_spans(
  dims : Dimensions,
  extra_spans : Array[AxisSpan],
) -> Dimensions {
  if extra_spans.is_empty() {
    return dims
  }
  let base = dims.rows.spans
  let merged : Array[AxisSpan] = []
  let mut i = 0
  let mut j = 0
  while i < base.length() && j < extra_spans.length() {
    let b = base[i]
    let e = extra_spans[j]
    if b.last < e.first {
      merged.push(b)
      i += 1
    } else if e.last < b.first {
      merged.push(e)
      j += 1
    } else {
      let mut cur = e.first
      while cur <= e.last && i < base.length() {
        let s = base[i]
        if s.last < cur {
          merged.push(s)
          i += 1
          continue
        }
        if s.first > e.last {
          break
        }
        if cur < s.first {
          merged.push({ first: cur, last: s.first - 1, size: e.size, })
        }
        merged.push(s)
        cur = s.last + 1
        i += 1
      }
      if cur <= e.last {
        merged.push({ first: cur, last: e.last, size: e.size, })
      }
      j += 1
    }
  }
  while i < base.length() {
    merged.push(base[i])
    i += 1
  }
  while j < extra_spans.length() {
    merged.push(extra_spans[j])
    j += 1
  }
  merged.sort_by((a, b) => a.first.compare(b.first))
  { ..dims, rows: { ..dims.rows, spans: merged, }, }
}

///|
fn Session::resolve_viewport_layout(
  self : Session,
  current : Sheet,
  sheet : String,
  dimensions : Dimensions,
  scroll_x : Double,
  scroll_y : Double,
  width : Double,
  height : Double,
  header_width : Double,
  header_height : Double,
  extent_row : Int32,
  extent_width : Double,
  split_scroll : (Double, Double, String)?,
  reveal : Bool,
) -> (Double, Double, Double, SplitViewport?, Array[GridBand]) raise @failure.Failure {
  let extent_height = dimensions.rows.position(extent_row + 1)
  let mut x = scroll_x.min((extent_width - width + header_width).max(0))
  let mut y = scroll_y.min((extent_height - height + header_height).max(0))
  let raw_split = current.frozen.split()
  if raw_split is Some(pane) && split_scroll is None {
    let primary = Address::parse(pane.primaryCell)
    if scroll_x == 0 {
      x = dimensions.columns.position(primary.column)
    }
    if scroll_y == 0 {
      y = dimensions.rows.position(primary.row)
    }
  }
  let mut split = raw_split.map(pane => {
    pane.viewport(
      dimensions,
      width - header_width,
      height - header_height,
      extent_width,
      extent_height,
      split_scroll,
    )
  })
  let frozen_width = dimensions.columns.position(current.frozen.columns + 1)
  let frozen_height = dimensions.rows.position(current.frozen.rows + 1)
  if reveal &&
    self.selection.0 == sheet &&
    split is Some(view) &&
    split_scroll is Some(_) {
    let (view, px, py) = view.reveal(
      dimensions,
      self.focus,
      width - header_width,
      height - header_height,
      x,
      y,
    )
    split = Some(view)
    x = px
    y = py
  } else if reveal && self.selection.0 == sheet && split is None {
    let focus = self.focus
    let left = dimensions.columns.position(focus.column)
    let right = left + dimensions.columns.size(focus.column)
    let top = dimensions.rows.position(focus.row)
    let bottom = top + dimensions.rows.size(focus.row)
    if focus.column > current.frozen.columns &&
      frozen_width < width - header_width {
      if left < x + frozen_width ||
        right - left > width - header_width - frozen_width {
        x = (left - frozen_width).max(0)
      } else if right > x + width - header_width {
        x = (right - width + header_width).max(0)
      }
    }
    if focus.row > current.frozen.rows && frozen_height < height - header_height {
      if top < y + frozen_height ||
        bottom - top > height - header_height - frozen_height {
        y = (top - frozen_height).max(0)
      } else if bottom > y + height - header_height {
        y = (bottom - height + header_height).max(0)
      }
    }
  }
  let rows = if current.is_chart() {
    [{ indices: [], scroll: y, start: 0, size: height, frozen: false, }]
  } else if split is Some(view) {
    dimensions.rows.split_bands(
      y,
      view.bottomScroll,
      view.y,
      height - header_height,
      extent_row,
    )
  } else {
    dimensions.rows.bands(
      current.frozen.rows,
      y,
      height - header_height,
      extent_row,
    )
  }
  (extent_height, x, y, split, rows)
}

///|
fn Session::stabilize_sparse_viewport(
  self : Session,
  index : Int32,
  current : Sheet,
  sheet : String,
  dimensions_init : Dimensions,
  scroll_x : Double,
  scroll_y : Double,
  width : Double,
  height : Double,
  header_width : Double,
  header_height : Double,
  extent_row : Int32,
  extent_width : Double,
  columns : Array[GridBand],
  split_scroll : (Double, Double, String)?,
  reveal : Bool,
  refreshed : Bool,
  extent_height_init : Double,
  x_init : Double,
  y_init : Double,
  split_init : SplitViewport?,
  rows_init : Array[GridBand],
) -> SparseViewportOutcome raise @failure.Failure {
  guard self.row_blocks is Some(blocks) && blocks.part == current.id else {
    return Ready(
      dimensions_init,
      extent_height_init,
      x_init,
      y_init,
      split_init,
      rows_init,
      Map([]),
      Map([]),
      false,
      false,
    )
  }
  let vp_key : SparseViewportKey = {
    revision: self.revision,
    window_version: blocks.window_version,
    sheet,
    scroll_x,
    scroll_y,
    width,
    height,
    reveal,
    selection_sheet: self.selection.0,
    focus: self.focus,
    split_scroll,
  }
  let vs = match blocks.viewport_state {
    Some(existing) if existing.key == vp_key => existing
    _ => {
      let fresh : SparseViewportState = {
        key: vp_key,
        fetched_ranges: [],
        extra_cells: Map([]),
        extra_row_styles: Map([]),
        extra_row_heights: Map([]),
        has_extra_sparse: false,
        fetched_row_count: 0,
      }
      blocks.viewport_state = Some(fresh)
      fresh
    }
  }
  let mut dimensions = dimensions_init
  let mut extent_height = extent_height_init
  let mut x = x_init
  let mut y = y_init
  let mut split = split_init
  let mut rows = rows_init
  let mut any_dim_changed = false
  if !vs.extra_row_heights.is_empty() {
    any_dim_changed = true
    dimensions = dimensions_with_row_heights(dimensions, vs.extra_row_heights)
    let (eh, nx, ny, ns, nr) = self.resolve_viewport_layout(
      current, sheet, dimensions, scroll_x, scroll_y, width, height, header_width,
      header_height, extent_row, extent_width, split_scroll, reveal,
    )
    extent_height = eh
    x = nx
    y = ny
    split = ns
    rows = nr
  }
  let (zero_height, default_row_height) = sparse_row_height_defaults(
    current, dimensions,
  )
  let range_covered = (r : Range) => {
    vs.fetched_ranges.any(f => {
      f.top <= r.top &&
      f.bottom >= r.bottom &&
      f.left <= r.left &&
      f.right >= r.right
    })
  }
  try {
    if zero_height && !blocks.complete {
      let mut visible_height = 0.0
      for band in rows {
        for r in band.indices {
          visible_height += dimensions.rows.size(r)
        }
      }
      if visible_height < height - header_height {
        let before_ver = blocks.window_version
        let before_span = blocks.installed_span
        self.pump_rows(Some(blocks.max_row + 256))
        if !refreshed &&
          (
            blocks.window_version != before_ver ||
            blocks.installed_span != before_span
          ) {
          blocks.viewport_state = None
          return NeedsRefresh
        }
      }
    }
    for _pass in 0..<64 {
      let mut max_row = 0
      for band in rows {
        for r in band.indices {
          if r > max_row {
            max_row = r
          }
        }
      }
      if max_row > 0 && !blocks.complete && blocks.max_row < max_row {
        let before_ver = blocks.window_version
        let before_span = blocks.installed_span
        self.pump_rows(Some(max_row))
        if !refreshed &&
          (
            blocks.window_version != before_ver ||
            blocks.installed_span != before_span
          ) {
          blocks.viewport_state = None
          return NeedsRefresh
        }
      }
      let missing_ranges : Array[Range] = []
      let new_rows : Set[Int32] = Set([])
      for row_band in rows {
        guard row_band.indices is [first_row, ..] else { continue }
        let last_row = row_band.indices[row_band.indices.length() - 1]
        for col_band in columns {
          guard col_band.indices is [first_col, ..] else { continue }
          let last_col = col_band.indices[col_band.indices.length() - 1]
          let band_range : Range = {
            top: first_row,
            bottom: last_row,
            left: first_col,
            right: last_col,
          }
          if self.sparse_range_resident(current.id, band_range) ||
            range_covered(band_range) {
            continue
          }
          vs.has_extra_sparse = true
          let col_count = (last_col - first_col + 1).to_int64()
          let mut run_start = -1
          let mut run_end = -1
          for r in row_band.indices {
            let row_range : Range = {
              top: r,
              bottom: r,
              left: first_col,
              right: last_col,
            }
            if self.sparse_range_resident(current.id, row_range) ||
              range_covered(row_range) {
              if run_start >= 0 {
                missing_ranges.push({
                  top: run_start,
                  bottom: run_end,
                  left: first_col,
                  right: last_col,
                })
                run_start = -1
              }
              continue
            }
            new_rows.insert(r)
            if run_start < 0 {
              run_start = r
              run_end = r
            } else if r == run_end + 1 &&
              (r - run_start + 1).to_int64() * col_count <= 4096L {
              run_end = r
            } else {
              missing_ranges.push({
                top: run_start,
                bottom: run_end,
                left: first_col,
                right: last_col,
              })
              run_start = r
              run_end = r
            }
          }
          if run_start >= 0 {
            missing_ranges.push({
              top: run_start,
              bottom: run_end,
              left: first_col,
              right: last_col,
            })
          }
        }
      }
      if missing_ranges.is_empty() {
        break
      }
      vs.fetched_row_count += new_rows.length()
      guard vs.fetched_row_count <= 4096 else {
        @failure.reject(
          "limit-exceeded", "Viewport exceeds non-resident row fetch budget",
        )
      }
      let (cells_map, styles_map, extra_hidden, extra_heights) = self.read_sparse_areas_full(
        index,
        missing_ranges,
        max_cells=4096,
        collect_row_meta=true,
        collect_row_heights=true,
        default_row_height~,
        zero_height~,
        cache_tag=7,
      )
      for k, v in cells_map {
        if extra_hidden.contains(k.0) {
          continue
        }
        if !vs.extra_cells.contains(k) {
          guard vs.extra_cells.length() < 4096 else {
            @failure.reject(
              "limit-exceeded", "Viewport exceeds non-resident cell fetch budget",
            )
          }
          vs.extra_cells[k] = v
        }
      }
      for k, v in styles_map {
        vs.extra_row_styles[k] = v
      }
      for r in missing_ranges {
        vs.fetched_ranges.push(r)
      }
      let dim_updates : Map[Int32, Double] = Map([])
      for r, h in extra_heights {
        if dimensions.rows.size(r) != h {
          dim_updates[r] = h
          vs.extra_row_heights[r] = h
        }
      }
      for r in extra_hidden {
        if dimensions.rows.size(r) > 0.0 {
          dim_updates[r] = 0.0
          vs.extra_row_heights[r] = 0.0
        }
      }
      if !dim_updates.is_empty() {
        any_dim_changed = true
        dimensions = dimensions_with_row_heights(dimensions, dim_updates)
        let (eh, nx, ny, ns, nr) = self.resolve_viewport_layout(
          current, sheet, dimensions, scroll_x, scroll_y, width, height, header_width,
          header_height, extent_row, extent_width, split_scroll, reveal,
        )
        extent_height = eh
        x = nx
        y = ny
        split = ns
        rows = nr
      } else {
        break
      }
    }
    for row_band in rows {
      for col_band in columns {
        guard col_band.indices is [first_col, ..] else { continue }
        let last_col = col_band.indices[col_band.indices.length() - 1]
        for r in row_band.indices {
          let row_range : Range = {
            top: r,
            bottom: r,
            left: first_col,
            right: last_col,
          }
          if !self.sparse_range_resident(current.id, row_range) &&
            !range_covered(row_range) {
            @failure.reject(
              "limit-exceeded", "Viewport requires too many non-resident hidden row skips",
            )
          }
        }
      }
    }
  } catch {
    @failure.Failure(code="source-range-required", ..) as err => {
      blocks.record_metrics()
      raise err
    }
    err => {
      blocks.viewport_state = None
      blocks.record_metrics()
      raise err
    }
  }
  let out_cells = vs.extra_cells
  let out_styles = vs.extra_row_styles
  let out_has = vs.has_extra_sparse
  blocks.viewport_state = None
  blocks.record_metrics()
  Ready(
    dimensions, extent_height, x, y, split, rows, out_cells, out_styles, out_has,
    any_dim_changed,
  )
}
