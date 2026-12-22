///|
#derive(Eq)
priv struct AxisSpan {
  first : Int32
  last : Int32
  size : Double
}

///|
#derive(Eq)
priv struct Axis {
  default_size : Double
  spans : Array[AxisSpan]
  limit : Int32
}

///|
#derive(Eq)
priv struct Dimensions {
  rows : Axis
  columns : Axis
  base_column_width : Double?
  automatic_rows : Map[Int32, Bool]
  automatic_columns : Array[(Int32, Int32)]
}

///|
fn dimension(value : String, max : Double) -> Double raise @failure.Failure {
  let value = number(value)
  guard value >= 0 && value <= max else {
    @failure.reject("malformed-xlsx", "Invalid row or column size")
  }
  value
}

///|
fn read_dimensions(
  tree : Tree,
  root : @xml.Node,
  data : @xml.Node,
  initial_row~ : Int32 = 0,
) -> Dimensions raise @failure.Failure {
  let format = tree.one(root.id, "sheetFormatPr")
  let row_default = format
    .bind(node => node.attribute("defaultRowHeight"))
    .map(value => dimension(value, 409.5))
    .unwrap_or(15)
  let declared_column = format.bind(node => node.attribute("defaultColWidth"))
  let base_column_width = if declared_column is None {
    Some(
      format
      .bind(node => node.attribute("baseColWidth"))
      .map(value => dimension(value, 255))
      .unwrap_or(8),
    )
  } else {
    None
  }
  let column_default = declared_column
    .map(value => dimension(value, 255))
    .unwrap_or(base_column_width.unwrap_or(8))
  guard row_default > 0 && column_default > 0 else {
    @failure.reject("malformed-xlsx", "Default dimensions must be positive")
  }
  let rows : Array[AxisSpan] = []
  let automatic_rows : Map[Int32, Bool] = Map([])
  let automatic_columns : Array[(Int32, Int32)] = []
  let mut previous_row = initial_row
  for row in tree.all(data.id, "row") {
    let index = natural(
      row.attribute("r").unwrap_or((previous_row + 1).to_string()),
      WorksheetRows,
    )
    previous_row = index
    if !flag(row, "customHeight") {
      automatic_rows[index] = row.attribute("ht") is Some(_)
    }
    let height = if flag(row, "hidden") {
      0.0
    } else {
      row
      .attribute("ht")
      .map(value => dimension(value, 409.5))
      .unwrap_or(row_default)
    }
    let default_height = if format
      .map(node => flag(node, "zeroHeight"))
      .unwrap_or(false) {
      0.0
    } else {
      row_default
    }
    if height != default_height ||
      row.attribute("ht") is Some(_) ||
      flag(row, "customHeight") {
      rows.push({ first: index, last: index, size: height, })
    }
  }
  rows.sort_by((a, b) => a.first.compare(b.first))
  let columns : Array[AxisSpan] = []
  let inherited_columns : Map[Int32, Bool] = Map([])
  if tree.one(root.id, "cols") is Some(container) {
    for col in tree.all(container.id, "col") {
      let first = natural(col.attribute("min").unwrap_or(""), WorksheetColumns)
      let last = natural(col.attribute("max").unwrap_or(""), WorksheetColumns)
      guard first >= 1 && last >= first && columns.length() < WorksheetColumns else {
        @failure.reject("malformed-xlsx", "Invalid column span")
      }
      let size = if flag(col, "hidden") {
        0.0
      } else {
        col
        .attribute("width")
        .map(value => dimension(value, 255))
        .unwrap_or(column_default)
      }
      columns.push({ first, last, size, })
      if !flag(col, "hidden") && col.attribute("width") is None {
        inherited_columns[first] = true
      }
      if flag(col, "bestFit") && !flag(col, "hidden") {
        automatic_columns.push((first, last))
      }
    }
  }
  columns.sort_by((a, b) => a.first.compare(b.first))
  let mut last = 0
  for span in columns {
    guard span.first > last else {
      @failure.reject("malformed-xlsx", "Overlapping column dimensions")
    }
    last = span.last
  }
  {
    automatic_rows,
    automatic_columns,
    base_column_width,
    rows: {
      default_size: if format
        .map(node => flag(node, "zeroHeight"))
        .unwrap_or(false) {
        0
      } else {
        row_default
      },
      spans: rows,
      limit: WorksheetRows,
    },
    columns: {
      default_size: column_default,
      spans: columns.filter(span => !inherited_columns.contains(span.first)),
      limit: WorksheetColumns,
    },
  }
}

///|
fn Axis::size(self : Axis, index : Int32) -> Double {
  for low = 0, high = self.spans.length(); low < high; {
    let mid = low + (high - low) / 2
    let span = self.spans[mid]
    if index < span.first {
      continue low, mid
    }
    if index > span.last {
      continue mid + 1, high
    }
    return span.size
  }
  self.default_size
}

///|
fn Axis::changed_ranges(self : Axis, other : Axis) -> Array[(Int32, Int32)] {
  let boundaries : Map[Int32, Bool] = Map([(1, true), (self.limit + 1, true)])
  for axis in [self, other] {
    for span in axis.spans {
      boundaries[span.first] = true
      boundaries[span.last + 1] = true
    }
  }
  let points = boundaries.keys().to_array()
  points.sort()
  let changed : Array[(Int32, Int32)] = []
  let mut a = 0
  let mut b = 0
  for index in 0..<(points.length() - 1) {
    let first = points[index]
    let last = points[index + 1] - 1
    while a < self.spans.length() && self.spans[a].last < first {
      a += 1
    }
    while b < other.spans.length() && other.spans[b].last < first {
      b += 1
    }
    let old = self.spans
      .get(a)
      .filter(span => span.first <= first)
      .map(span => span.size)
      .unwrap_or(self.default_size)
    let new = other.spans
      .get(b)
      .filter(span => span.first <= first)
      .map(span => span.size)
      .unwrap_or(other.default_size)
    if old != new {
      if changed.last() is Some((start, end)) && end + 1 == first {
        changed[changed.length() - 1] = (start, last)
      } else {
        changed.push((first, last))
      }
    }
  }
  changed
}

///|
fn Axis::position(self : Axis, index : Int32) -> Double {
  let before = index - 1
  let mut position = before.to_double() * self.default_size
  for span in self.spans {
    if span.first > before {
      break
    }
    position += (before.min(span.last) - span.first + 1).to_double() *
      (span.size - self.default_size)
  }
  position
}

///|
fn Axis::locate(self : Axis, point : Double) -> Int32 {
  for low = 1, high = self.limit + 1; low < high; {
    let middle = low + (high - low) / 2
    if self.position(middle) + self.size(middle) <= point {
      continue middle + 1, high
    } else {
      continue low, middle
    }
  } nobreak {
    low.min(self.limit)
  }
}

///|
fn Axis::last_before(self : Axis, point : Double) -> Int32 {
  let index = self.locate(point)
  if self.position(index) == point {
    self.neighbor(index, false).unwrap_or(1)
  } else {
    index
  }
}

///|
fn Axis::neighbor(self : Axis, index : Int32, after : Bool) -> Int32? {
  let mut next = index + (if after { 1 } else { -1 })
  while next >= 1 && next <= self.limit && self.size(next) == 0 {
    if self.spans
      .iter()
      .find_first(span => span.first <= next && next <= span.last)
      is Some(span) {
      next = if after { span.last + 1 } else { span.first - 1 }
    } else {
      next = self.spans
        .iter()
        .filter(span => {
          span.size > 0 &&
          (if after { span.first > next } else { span.last < next })
        })
        .map(span => if after { span.first } else { span.last })
        .fold(init=if after { self.limit + 1 } else { 0 }, (a, b) => {
          if after {
            a.min(b)
          } else {
            a.max(b)
          }
        })
    }
  }
  if next >= 1 && next <= self.limit {
    Some(next)
  } else {
    None
  }
}

///|
fn Axis::visible(
  self : Axis,
  first : Int32,
  last : Int32,
  limit~ : Int32 = 4096,
) -> Array[Int32] raise @failure.Failure {
  let result : Array[Int32] = []
  let mut index = first
  while index <= last {
    if self.size(index) > 0 {
      result.push(index)
      index += 1
    } else if self.spans
      .iter()
      .find_first(span => {
        span.first <= index && index <= span.last && span.size == 0
      })
      is Some(span) {
      index = span.last + 1
    } else if self.default_size == 0 {
      index = self.spans
        .iter()
        .filter(span => span.first > index && span.size > 0)
        .map(span => span.first)
        .fold(init=last + 1, (a, b) => a.min(b))
    } else {
      index += 1
    }
    guard result.length() <= limit else {
      @failure.reject("limit-exceeded", "Visible axis exceeds budget")
    }
  }
  result
}

///|
fn Dimensions::resolved(
  self : Dimensions,
  digit_width : Double,
  formulas : Bool,
) -> Dimensions {
  // OOXML character width to pixels (maximum digit width), then pixels to points.
  let convert = fn(width : Double) {
    if width == 0 {
      0.0
    } else {
      ((256.0 * width + (128.0 / digit_width).floor()) / 256 * digit_width).floor() *
      0.75 *
      (if formulas { 2 } else { 1 })
    }
  }
  let default_size = match self.base_column_width {
    Some(base) => {
      let model = ((base * digit_width + 5) / digit_width * 256).floor() / 256
      let pixels = convert(model) / (0.75 * (if formulas { 2 } else { 1 }))
      (pixels / 8).ceil() * 8 * 0.75 * (if formulas { 2 } else { 1 })
    }
    None => convert(self.columns.default_size)
  }
  {
    ..self,
    rows: self.rows,
    columns: {
      ..self.columns,
      default_size,
      spans: self.columns.spans.map(span => {
        ..span,
        size: convert(span.size),
      }),
    },
  }
}

///|
fn dimensions_with_row_heights(
  dims : Dimensions,
  heights : Map[Int32, Double],
) -> Dimensions {
  if heights.is_empty() {
    return dims
  }
  let spans : Array[AxisSpan] = []
  for span in dims.rows.spans {
    let mut cur = span.first
    for r in span.first..<=span.last {
      if heights.contains(r) {
        if r > cur {
          spans.push({ first: cur, last: r - 1, size: span.size, })
        }
        cur = r + 1
      }
    }
    if cur <= span.last {
      spans.push({ first: cur, last: span.last, size: span.size, })
    }
  }
  for r, h in heights {
    spans.push({ first: r, last: r, size: h, })
  }
  spans.sort_by((a, b) => a.first.compare(b.first))
  { ..dims, rows: { ..dims.rows, spans, }, }
}

///|
fn Sheet::used(self : Sheet) -> Range {
  let mut top = self.cells.used.map(range => range.top).unwrap_or(WorksheetRows)
  let mut left = self.cells.used
    .map(range => range.left)
    .unwrap_or(WorksheetColumns)
  let mut bottom = self.cells.used.map(range => range.bottom).unwrap_or(1)
  let mut right = self.cells.used.map(range => range.right).unwrap_or(1)
  for merge in self.merges {
    top = top.min(merge.top)
    left = left.min(merge.left)
    bottom = bottom.max(merge.bottom)
    right = right.max(merge.right)
  }
  for item in self.sparklines.items {
    top = top.min(item.cell.row)
    left = left.min(item.cell.column)
    bottom = bottom.max(item.cell.row)
    right = right.max(item.cell.column)
  }
  { top: top.min(bottom), left: left.min(right), bottom, right, }
}
