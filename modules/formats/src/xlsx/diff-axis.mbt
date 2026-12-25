///|
fn xlsx_diff_axis_changes(
  left_axis : Axis,
  right_axis : Axis,
) -> Array[(Int32, Int32, Double, Double)] {
  let boundaries : Map[Int32, Bool] = Map([
    (1, true),
    (left_axis.limit + 1, true),
  ])
  for axis in [left_axis, right_axis] {
    for span in axis.spans {
      let lo = span.first.max(1).min(left_axis.limit + 1)
      let hi = (span.last + 1).max(1).min(left_axis.limit + 1)
      boundaries[lo] = true
      boundaries[hi] = true
    }
  }
  let points = boundaries.keys().to_array()
  points.sort()
  let out : Array[(Int32, Int32, Double, Double)] = []
  for idx in 0..<(points.length() - 1) {
    let first = points[idx]
    let last = points[idx + 1] - 1
    if first > last {
      continue
    }
    let old_sz = left_axis.size(first)
    let new_sz = right_axis.size(first)
    if (old_sz - new_sz).abs() > 0.0001 {
      match out.last() {
        Some((s, e, po, pn)) if e + 1 == first &&
          (po - old_sz).abs() <= 0.0001 &&
          (pn - new_sz).abs() <= 0.0001 =>
          out[out.length() - 1] = (s, last, po, pn)
        _ => out.push((first, last, old_sz, new_sz))
      }
    }
  }
  out
}

///|
fn xlsx_diff_axis_items(
  sheet_name : String,
  left_sheet : Sheet,
  right_sheet : Sheet,
) -> Array[(String, String, Json, Json)] raise @failure.Failure {
  let items : Array[(String, String, Json, Json)] = []
  for
    ch in xlsx_diff_axis_changes(
      left_sheet.dimensions.columns,
      right_sheet.dimensions.columns,
    ) {
    let (c0, c1, lw, rw) = ch
    let col_a_full = Address::{ row: 1, column: c0, }.name()
    let col_a = col_a_full[:col_a_full.length() - 1].to_owned()
    let col_b_full = Address::{ row: 1, column: c1, }.name()
    let col_b = col_b_full[:col_b_full.length() - 1].to_owned()
    let label = if c0 == c1 {
      "Column width changed for \{sheet_name}!\{col_a}"
    } else {
      "Column width changed for \{sheet_name}!\{col_a}:\{col_b}"
    }
    let anchor = xlsx_diff_cell_anchor(sheet_name, 1, c0)
    items.push(
      (
        label,
        "col",
        anchor,
        {
          "changedFields": Json::array([Json("columnWidth")]),
          "fromColumn": Json(c0),
          "toColumn": Json(c1),
          "leftWidth": Json(lw),
          "rightWidth": Json(rw),
        },
      ),
    )
  }
  for
    ch in xlsx_diff_axis_changes(
      left_sheet.dimensions.rows,
      right_sheet.dimensions.rows,
    ) {
    let (r0, r1, lh, rh) = ch
    let label = if r0 == r1 {
      "Row height changed for \{sheet_name} row \{r0}"
    } else {
      "Row height changed for \{sheet_name} rows \{r0}:\{r1}"
    }
    let anchor = xlsx_diff_cell_anchor(sheet_name, r0, 1)
    items.push(
      (
        label,
        "row",
        anchor,
        {
          "changedFields": Json::array([Json("rowHeight")]),
          "fromRow": Json(r0),
          "toRow": Json(r1),
          "leftHeight": Json(lh),
          "rightHeight": Json(rh),
        },
      ),
    )
  }
  items
}
