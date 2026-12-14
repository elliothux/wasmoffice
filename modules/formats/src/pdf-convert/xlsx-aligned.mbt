///|
fn align_row(
  left : Array[@pdf.PdfReadLine],
  right : Array[@pdf.PdfReadLine],
) -> Bool {
  left.length() == right.length() &&
  Array::makei(left.length(), index => {
    let a = left[index]
    let b = right[index]
    (a.x - b.x).abs() <= 3 ||
    (
      table_number(@pdf.read_line_text(a)) is Some(_) &&
      table_number(@pdf.read_line_text(b)) is Some(_) &&
      (a.x + a.width - b.x - b.width).abs() <= 3
    )
  }).all(value => value)
}

///|
fn aligned_grid(
  rows : ArrayView[Array[@pdf.PdfReadLine]],
) -> @pdf.PdfReadTable? {
  let columns = rows[0].length()
  guard rows.length() >= 3 &&
    rows.length() <= 256 &&
    rows.length() * columns <= 4096 &&
    rows
    .iter()
    .filter(row => {
      row[1:]
      .iter()
      .any(line => table_number(@pdf.read_line_text(line)) is Some(_))
    })
    .count() >=
    2 else {
    return None
  }
  let left = Array::makei(columns, column => {
    rows.iter().fold(init=rows[0][column].x, (x, row) => x.min(row[column].x))
  })
  let right = Array::makei(columns, column => {
    rows
    .iter()
    .fold(init=left[column], (x, row) => {
      x.max(row[column].x + row[column].width)
    })
  })
  let xs = [left[0] - 1]
  for column in 1..<columns {
    guard left[column] - right[column - 1] > 3 else { return None }
    xs.push((left[column] + right[column - 1]) / 2)
  }
  xs.push(right[columns - 1] + 1)
  let top = rows
    .iter()
    .map(row => row.iter().fold(init=row[0].y, (y, line) => y.min(line.y)))
    .to_array()
  let bottom = rows
    .iter()
    .map(row => {
      row.iter().fold(init=row[0].y, (y, line) => y.max(line.y + line.height))
    })
    .to_array()
  let ys = [top[0] - 1]
  for row in 1..<top.length() {
    guard top[row] > top[row - 1] else { return None }
    ys.push(((top[row] + bottom[row - 1]) / 2).min(top[row]))
  }
  ys.push(bottom[bottom.length() - 1] + 1)
  let cells : Array[@pdf.PdfReadCell] = []
  for row, lines in rows {
    for column, line in lines {
      cells.push({
        row,
        column,
        rowSpan: 1,
        columnSpan: 1,
        lines: [line],
        fill: "",
      })
    }
  }
  Some({ xs, ys, cells, paths: [], })
}

///|
fn aligned_tables(lines : Array[@pdf.PdfReadLine]) -> Array[@pdf.PdfReadTable] {
  let rows : Array[Array[@pdf.PdfReadLine]] = []
  for line in lines {
    if line.rotation.abs() > 0.01 {
      continue
    }
    if rows.last() is Some(row) && (line.y - row[0].y).abs() <= 2 {
      row.push(line)
    } else {
      rows.push([line])
    }
  }
  for row in rows {
    row.sort_by((a, b) => a.x.compare(b.x))
  }
  let result : Array[@pdf.PdfReadTable] = []
  for start = 0; start < rows.length(); {
    let first = rows[start]
    if first.length() < 2 || first.length() > 63 {
      continue start + 1
    }
    let mut end = start + 1
    while end < rows.length() {
      let previous = rows[end - 1][0]
      let next = rows[end][0]
      if next.y - previous.y > (previous.height * 2.5).max(24) ||
        !align_row(first, rows[end]) {
        break
      }
      end += 1
    }
    if aligned_grid(rows[start:end]) is Some(table) {
      result.push(table)
      continue end
    }
    continue start + 1
  }
  result
}
