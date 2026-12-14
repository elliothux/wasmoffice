///|
fn presentation_shapes(
  page : Page,
  scale : Double,
  dx : Double,
  dy : Double,
) -> Array[@pptx.ContentShape] {
  let result : Array[@pptx.ContentShape] = []
  for index, path in page.paths {
    if page.tables.any(table => table.paths.contains(index)) ||
      path_loss(path) != "" {
      continue
    }
    let points : Array[Double] = []
    for segment in path.path {
      match segment {
        Move(x, y) | Line(x, y) => points.append([x, y])
        Cubic(a, b, c, d, e, f) => points.append([a, b, c, d, e, f])
        Close => ()
      }
    }
    if points.is_empty() {
      continue
    }
    let (x, y, r, b) = @pdf.read_bounds(points)
    let segments = path.path.map(segment => {
      match segment {
        Move(a, b) => @layout.Move((a - x) * scale, (b - y) * scale)
        Line(a, b) => @layout.Line((a - x) * scale, (b - y) * scale)
        Cubic(a, b, c, d, e, f) =>
          @layout.Cubic(
            (a - x) * scale,
            (b - y) * scale,
            (c - x) * scale,
            (d - y) * scale,
            (e - x) * scale,
            (f - y) * scale,
          )
        Close => @layout.Close
      }
    })
    result.push({
      order: path.primitive,
      x: dx + x * scale,
      y: dy + y * scale,
      width: ((r - x) * scale).max(0.1),
      height: ((b - y) * scale).max(0.1),
      fill: path.fill,
      stroke: path.stroke,
      thickness: path.width * scale,
      path: segments,
      style: path.style,
    })
  }
  result
}

///|
fn path_loss(path : @pdf.PdfExtractedPath) -> String {
  if path.clipped {
    "path-clip"
  } else if path.style.blend != Normal {
    "path-blend"
  } else if path.style.evenOdd {
    "path-even-odd"
  } else if !path.style.dash.is_empty() {
    "path-dash"
  } else if path.path.length() > 2048 {
    "path-complexity"
  } else {
    ""
  }
}

///|
fn write_pptx(
  pages : Array[Page],
  budget : @archive.Budget,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> (Bytes, Array[PageMap]) raise @failure.Failure {
  let slides : Array[@pptx.ContentSlide] = []
  let width = pages[0].width
  let height = pages[0].height
  for page in pages {
    let scale = (width / page.width).min(height / page.height)
    let dx = (width - page.width * scale) / 2
    let dy = (height - page.height * scale) / 2
    let texts : Array[@pptx.ContentText] = []
    for line in page.lines {
      let style = line.runs[0]
      let angle = line.rotation * 3.141592653589793 / 180
      let centerX = line.x +
        @math.cos(angle) * line.width / 2 -
        @math.sin(angle) * line.height / 2
      let centerY = line.y +
        @math.sin(angle) * line.width / 2 +
        @math.cos(angle) * line.height / 2
      texts.push({
        order: line.primitive,
        text: @pdf.read_line_text(line),
        font: style.font,
        size: style.size * scale,
        color: style.color,
        bold: style.bold,
        italic: style.italic,
        x: dx + (centerX - line.width / 2) * scale,
        y: dy + (centerY - line.height / 2) * scale,
        width: line.width * scale + 0.5,
        height: line.height * scale + 0.5,
        rotation: line.rotation,
      })
    }
    let pictures = page.images.map(image => {
      let (x, y, w, h, rotation) = cropped_image_box(image)
      let picture : @pptx.ContentPicture = {
        order: image.primitive,
        bytes: image_bytes(image),
        x: dx + x * scale,
        y: dy + y * scale,
        width: w * scale,
        height: h * scale,
        rotation,
        crop: image.crop,
      }
      picture
    })
    let tables = page.tables.map(table => {
      let cells = table.cells.map(cell => {
        let style = cell.lines
          .iter()
          .filter_map(line => line.runs.get(0))
          .next()
          .unwrap_or({
            text: "",
            font: "Arial",
            identity: "",
            size: 11,
            color: "000000",
            bold: false,
            italic: false,
          })
        let value : @pptx.ContentTableCell = {
          row: cell.row,
          column: cell.column,
          rowSpan: cell.rowSpan,
          columnSpan: cell.columnSpan,
          text: cell.lines.map(@pdf.read_line_text).join("\n"),
          font: style.font,
          size: style.size * scale,
          color: style.color,
          bold: style.bold,
          italic: style.italic,
          fill: cell.fill,
        }
        value
      })
      let value : @pptx.ContentTable = {
        order: table.paths
        .iter()
        .map(index => page.paths[index].primitive)
        .fold(init=2147483647, (first, next) => first.min(next)),
        x: dx + table.xs[0] * scale,
        y: dy + table.ys[0] * scale,
        widths: Array::makei(table.xs.length() - 1, index => {
          (table.xs[index + 1] - table.xs[index]) * scale
        }),
        heights: Array::makei(table.ys.length() - 1, index => {
          (table.ys[index + 1] - table.ys[index]) * scale
        }),
        cells,
      }
      value
    })
    slides.push({
      texts,
      pictures,
      shapes: presentation_shapes(page, scale, dx, dy),
      tables,
    })
  }
  let target = @pptx.Session::create_content(
    slides, width, height, budget, probe, profile,
  )
  defer target.close()
  guard target.query() is { "revision": Number(revision, ..), .. } else {
    abort("Expected native presentation revision")
  }
  (
    target.save(revision.to_int()),
    Array::makei(pages.length(), index => {
      source: pages[index].source,
      target: index + 1,
    }),
  )
}
