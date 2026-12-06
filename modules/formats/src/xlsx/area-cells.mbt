///|
/// Split at row boundaries and visit each covered cell once, even for nested selections.
fn bounded_area_cells(areas : Array[Range], limit : Int32) -> Array[Address]? {
  let cells : Array[Address] = []
  let boundaries : Array[Int32] = []
  for area in areas {
    let count = (area.bottom - area.top + 1).to_int64() *
      (area.right - area.left + 1).to_int64()
    if count > limit.to_int64() {
      return None
    }
    boundaries.push(area.top)
    boundaries.push(area.bottom + 1)
  }
  boundaries.sort()
  let ordered = areas.copy()
  ordered.sort_by((a, b) => a.left.compare(b.left))
  for i in 1..<boundaries.length() {
    let top = boundaries[i - 1]
    let end = boundaries[i]
    if top == end {
      continue
    }
    let mut right = 0
    for area in ordered {
      if area.top > top || area.bottom < top || area.right <= right {
        continue
      }
      let left = area.left.max(right + 1)
      let count = (area.right - left + 1).to_int64() * (end - top).to_int64()
      if count > (limit - cells.length()).to_int64() {
        return None
      }
      for row in top..<end {
        for column in left..<=area.right {
          cells.push({ row, column, })
        }
      }
      right = area.right
    }
  }
  Some(cells)
}
