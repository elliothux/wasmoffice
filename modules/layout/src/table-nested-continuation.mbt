///|
priv struct NestedTableMeasure {
  table : Table
  width : Double
  firstLine : Int32
  endLine : Int32
  top : Double
  height : Double
}

///|
priv struct NestedTableFragment {
  page : Int32
  frame : PageFrame
}

///|
priv struct TableContinuationInput {
  cache : ParagraphCache
  probe : TextProbe
  profile : Map[String, String]
  images : Images
  additive : Bool
}

///|
fn NestedTableMeasure::paginate(
  self : NestedTableMeasure,
  space : TablePageSpace,
  position : Double,
  margin_top : Double,
  margin_bottom : Double,
  input : TableContinuationInput,
) -> (Array[NestedTableFragment], Double) raise @failure.Failure {
  let first_page = space.index(position)
  let indices : Array[Int32] = []
  let setups : Array[PageSetup] = []
  for page in first_page..<space.tops.length() {
    let top = if page == first_page {
      space.y(position, page)
    } else {
      space.tops[page] + margin_top
    }
    let height = space.tops[page] + space.capacities[page]
    if height > top + margin_bottom {
      indices.push(page)
      setups.push({
        width: self.width,
        height,
        top,
        bottom: margin_bottom,
        left: 0,
        right: 0,
      })
    }
  }
  guard setups.get(0) is Some(first) else {
    @failure.reject(
      "layout-overflow", "Nested table has no remaining page content area",
    )
  }
  let child = Pagination::new(first, pageSetups=setups)
  let table = self.table.fit_widths(input.probe, input.profile, self.width)
  table.check_grid()
  let mut row = 0
  while row < table.rows.length() {
    let end = table.row_group_end(row)
    child.table_rows(
      input.cache,
      input.probe,
      table,
      row,
      end,
      input.profile,
      input.images,
      input.additive,
    )
    guard child.pages.length() <= indices.length() else {
      @failure.reject("limit-exceeded", "Nested table exceeds available pages")
    }
    row = end + 1
  }
  let last_page = indices[child.pages.length() - 1]
  let end = space.start(last_page) +
    child.y -
    space.y(space.start(last_page), last_page)
  let fragments = child.pages.mapi((index, frame) => {
    page: indices[index],
    frame,
  })
  (fragments, end)
}

///|
fn Pagination::paint_nested_fragment(
  self : Pagination,
  fragment : NestedTableFragment,
  target : Int32,
  left : Double,
  shift : Double,
  clip : Border,
) -> Unit raise @failure.Failure {
  let local_clip = { ..clip, x: clip.x - left, y: clip.y - shift, }
  let frame = fragment.frame.clipped_to(local_clip)
  let output = self.pages[target]
  guard frame.lines.length() <= 32768 - self.count else {
    @failure.reject("limit-exceeded", "Nested table line budget exceeded")
  }
  self.count += frame.lines.length()
  output.append_decoration(frame, left, shift)
  for line in frame.lines {
    output.lines.push(line.shifted(left, shift))
  }
}
