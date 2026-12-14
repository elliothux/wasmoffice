///|
fn word_runs(
  lines : Array[@pdf.PdfReadLine],
  separator~ : String = "\n",
) -> Array[@docx.ContentRun] {
  let result : Array[@docx.ContentRun] = []
  for index, line in lines {
    for runIndex, run in line.runs {
      result.push({
        text: (if index > 0 && runIndex == 0 { separator } else { "" }) +
        run.text,
        font: run.font,
        size: run.size,
        color: run.color,
        bold: run.bold,
        italic: run.italic,
      })
    }
  }
  result
}

///|
fn write_docx(
  pages : Array[Page],
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  warnings : Array[String],
) -> (Bytes, Array[PageMap]) raise @failure.Failure {
  let blocks : Array[@docx.ContentBlock] = []
  for pageIndex, page in pages {
    let ordered : Array[WordBlock] = []
    for index, line in page.lines {
      ordered.push({
        x: line.x,
        y: line.y,
        right: line.x + line.width,
        bottom: line.y + line.height,
        kind: 0,
        index,
      })
    }
    for index, table in page.tables {
      ordered.push({
        x: table.xs[0],
        y: table.ys[0],
        right: table.xs.last().unwrap(),
        bottom: table.ys.last().unwrap(),
        kind: 1,
        index,
      })
    }
    for index, image in page.images {
      let (x, y, right, bottom) = @pdf.read_bounds(image.quad)
      ordered.push({ x, y, right, bottom, kind: 2, index, })
    }
    ordered.sort_by((a, b) => {
      if (a.y - b.y).abs() < 0.01 {
        a.x.compare(b.x)
      } else {
        a.y.compare(b.y)
      }
    })
    let mut first = pageIndex > 0
    fn emit(item : WordBlock) -> Unit raise @failure.Failure {
      let { kind, index, .. } = item
      if kind == 0 {
        let line = page.lines[index]
        if line.rotation.abs() > 0.01 {
          @pdf.read_warning(
            warnings,
            "Page \{pageIndex+1}: rotated text was reflowed as ordinary paragraphs",
          )
        }
        blocks.push(@docx.ParagraphBlock(word_runs([line]), first))
      } else if kind == 1 {
        let table = page.tables[index]
        let widths = Array::makei(table.xs.length() - 1, column => {
          table.xs[column + 1] - table.xs[column]
        })
        let cells = table.cells.map(cell => {
          (
            {
              row: cell.row,
              column: cell.column,
              rowSpan: cell.rowSpan,
              columnSpan: cell.columnSpan,
              runs: word_runs(cell.lines),
              fill: cell.fill,
            } : @docx.ContentCell)
        })
        blocks.push(
          @docx.TableBlock(widths, table.ys.length() - 1, cells, first),
        )
      } else {
        let image = page.images[index]
        let (_, _, width, height, rotation) = image_box(image)
        guard image.rgba.length() > 0 else {
          @failure.reject(
            "conversion-unavailable", "DOCX image conversion requires decoded source pixels",
          )
        }
        if rotation.abs() > 0.01 {
          @pdf.read_warning(
            warnings,
            "Page \{pageIndex+1}: rotated pictures were placed as unrotated inline images",
          )
        }
        let fit = (pages[0].width / width).min(1)
        blocks.push(
          @docx.PictureBlock(
            image_bytes(image),
            image.pixelWidth,
            image.pixelHeight,
            image.rgba,
            width * fit,
            height * fit,
            first,
          ),
        )
      }
      first = false
    }
    fn emit_column(items : Array[WordBlock]) -> Unit raise @failure.Failure {
      for start = 0; start < items.length(); {
        let item = items[start]
        if item.kind != 0 || page.lines[item.index].rotation.abs() >= 0.01 {
          emit(item)
          continue start + 1
        }
        let line = page.lines[item.index]
        let size = line.runs[0].size
        let mut end = start + 1
        while end < items.length() {
          let previous = items[end - 1]
          let next = items[end]
          if next.kind != 0 ||
            (next.x - item.x).abs() > size * 0.35 ||
            next.y - previous.y < size * 0.6 ||
            next.y - previous.bottom > size * 0.6 {
            break
          }
          let next_line = page.lines[next.index]
          if (next_line.runs[0].size - size).abs() > 0.25 ||
            next_line.rotation.abs() >= 0.01 {
            break
          }
          end += 1
        }
        blocks.push(
          @docx.ParagraphBlock(
            word_runs(
              items[start:end]
              .iter()
              .map(item => page.lines[item.index])
              .to_array(),
              separator=" ",
            ),
            first,
          ),
        )
        first = false
        continue end
      }
    }
    if word_columns(page) is Some(columns) {
      let full = @layout.Columns::new()
      let native = columns.layout(page, (pages[0].width * 20).round() / 20)
      let mut last_full = blocks.length()
      for start = 0; start < ordered.length(); {
        if columns.side(ordered[start], page) < 0 {
          emit(ordered[start])
          continue start + 1
        }
        let mut end = start
        let items : Array[Array[WordBlock]] = Array::makei(native.count, _ => [])
        while end < ordered.length() {
          let column = columns.side(ordered[end], page)
          if column < 0 {
            break
          }
          items[column].push(ordered[end])
          end += 1
        }
        if items.iter().all(column => !column.is_empty()) {
          if blocks.length() > last_full || (start == 0 && blocks.length() > 0) {
            blocks.push(@docx.SectionEnd(full))
          }
          for index, column in items {
            if index > 0 {
              blocks.push(@docx.ColumnBreak)
            }
            emit_column(column)
          }
          blocks.push(@docx.SectionEnd(native))
          last_full = blocks.length()
        } else {
          for item in ordered[start:end] {
            emit(item)
          }
        }
        continue end
      }
    } else {
      for item in ordered {
        emit(item)
      }
    }
    if ordered.is_empty() {
      blocks.push(@docx.ParagraphBlock([], first))
    }
  }
  let (target, mapping) = @docx.Session::create_content(
    blocks,
    {
      width: (pages[0].width * 20).round() / 20,
      height: (pages[0].height * 20).round() / 20,
      top: 0,
      right: 0,
      bottom: 0,
      left: 0,
    },
    budget,
    probe,
    profile,
  )
  defer target.close()
  guard mapping.length() == pages.length() else {
    @failure.reject(
      "conversion-unavailable", "Native Word page mapping could not be established",
    )
  }
  (
    target.save(),
    Array::makei(pages.length(), index => {
      source: pages[index].source,
      target: mapping[index],
    }),
  )
}
