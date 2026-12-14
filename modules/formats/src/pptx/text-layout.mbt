///|
fn presentation_line_height(
  line : @layout.Line,
  text_height : Double,
  spacing : @layout.LineSpacing,
) -> Double {
  match spacing {
    Auto(_) =>
      if line.drawings.is_empty() && line.runs.all(run => run.rise == 0) {
        text_height
      } else {
        line.height.max(text_height)
      }
    _ => line.height
  }
}

///|
fn measure_text(
  object : Object,
  geometry : Geometry,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  scale : Double,
  missing_glyphs~ : Bool = false,
) -> (Array[@layout.Line], Double) raise @failure.Failure {
  let lines : Array[@layout.Line] = []
  let mut top = object.body.top
  let mut previous_after = 0.0
  let mut offset = 0
  let width = text_column_width(object.body, geometry.width)
  for index, paragraph in object.paragraphs {
    // Native document drawing hides empty list markers while retaining their measured advance.
    let show_marker = paragraph.runs.any(run => !run.text.is_empty())
    let flow = object.paragraph_flow(index, scale)
    let spacing = flow.line
    // Native text rectangles add 0.01 mm before aligning hanging RTL lists.
    let layout_width = if width < 14400 &&
      flow.marker is Some({ suffix: "presentation-rtl", .. }) {
      (width + 0.01 * 72 / 25.4).min(14400)
    } else {
      width
    }
    let measured = probe.paragraph_lines(
      flow,
      profile,
      layout_width,
      object.body.wrap,
      baseLevel=if paragraph.rtl { 1 } else { 0 },
      ligatures=false,
      missingGlyphs=missing_glyphs,
    )
    if index > 0 || object.body.firstLastSpacing {
      let (ascent, descent) = presentation_text_metrics(
        measured[0],
        flow,
        probe,
        profile,
      )
      // Native paragraphs merge adjacent gaps; percentages use natural text height.
      top += (paragraph.before.points(
        presentation_line_height(measured[0], ascent + descent, Auto(240)),
      ) -
      previous_after).max(0)
    }
    for line in measured {
      let left = line.x + object.body.left
      // Native presentations normalize each font before combining line extents.
      let (ascent, descent) = presentation_text_metrics(
        line, flow, probe, profile,
      )
      let height = presentation_line_height(line, ascent + descent, spacing)
      let advance = match spacing {
        Auto(value) => height * value / 240
        _ => line.height
      }
      // Native expanded automatic lines reserve at least three quarters for ascent.
      let natural_baseline = match line.runs.get(0) {
        Some(run) => run.baseline + run.rise
        None =>
          line.marker
          .get(0)
          .map(run => run.baseline + run.rise)
          .unwrap_or(line.height * 0.8)
      }
      let automatic_baseline = if line.drawings.is_empty() &&
        line.runs.all(run => run.rise == 0) &&
        line.marker.all(run => run.rise == 0) {
        ascent * height / (ascent + descent)
      } else {
        natural_baseline * height / line.height
      }
      let baseline_shift = if spacing is Exact(_) {
        presentation_exact_baseline(line, flow, probe, profile) -
        natural_baseline
      } else {
        // Negative automatic line gaps shift the whole baseline.
        let baseline = if advance > height {
          automatic_baseline.max(advance * 0.75)
        } else {
          automatic_baseline + (advance - height).min(0)
        }
        baseline - natural_baseline * height / line.height
      }
      lines.push({
        ..line,
        start: line.start + offset,
        end: line.end + offset,
        x: left,
        y: top,
        height: advance,
        areaX: object.body.left,
        areaWidth: width,
        runs: line.runs.map(run => {
          ..run,
          start: run.start + offset,
          x: run.x + left,
          baseline: run.baseline * height / line.height + top + baseline_shift,
        }),
        markerText: if show_marker {
          line.markerText
        } else {
          ""
        },
        marker: line.marker
        .filter(_ => show_marker)
        .map(run => {
          ..run,
          start: run.start + offset,
          x: run.x + left,
          baseline: run.baseline * height / line.height + top + baseline_shift,
        }),
        markerImage: if show_marker {
          line.markerImage.map(image => {
            ..image,
            x: image.x + left,
            y: (image.y + image.height) * height / line.height -
            image.height +
            top +
            baseline_shift,
          })
        } else {
          None
        },
        drawings: line.drawings.map(drawing => {
          ..drawing,
          start: drawing.start + offset,
          x: drawing.x + left,
          y: drawing.y + top + baseline_shift,
        }),
        carets: line.carets.map(caret => {
          ..caret,
          offset: caret.offset + offset,
        }),
      })
      top += advance
    }
    if index + 1 < object.paragraphs.length() || object.body.firstLastSpacing {
      let (ascent, descent) = presentation_text_metrics(
        measured.last().unwrap(),
        flow,
        probe,
        profile,
      )
      previous_after = paragraph.after.points(
        presentation_line_height(
          measured.last().unwrap(),
          ascent + descent,
          Auto(240),
        ),
      )
      top += previous_after
    }
    offset += paragraph.runs
      .iter()
      .fold(init=0, (sum, run) => sum + run.text.length()) +
      1
  }
  text_columns(lines, object, geometry, top + object.body.bottom)
}

///|
const FixedFrameOverflow : String = "Text exceeds the fixed frame"

///|
fn fit_text(
  object : Object,
  geometry : Geometry,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  recalculate~ : Bool = false,
  missing_glyphs~ : Bool = false,
) -> (Array[@layout.Line], Double, String, @layout.Matrix) raise @failure.Failure {
  if object.paragraphs.is_empty() {
    return ([], 1, "", @layout.Matrix::identity())
  }
  let (body, geometry, direction) = object.text_plane(geometry)
  let object = {
    ..object,
    body: if recalculate {
      { ..body, fontScale: Some(1), lineSpaceReduction: 0, }
    } else {
      body
    },
  }
  let mut scale = if object.body.fit == "shrink" {
    object.body.fontScale.unwrap_or(1)
  } else {
    1.0
  }
  let mut measured = measure_text(
    object,
    geometry,
    probe,
    profile,
    scale,
    missing_glyphs~,
  ) catch {
    @failure.Failure(code="layout-overflow", ..) if object.body.fit == "shrink" =>
      ([], geometry.height + 1)
    @failure.Failure(code="layout-overflow", ..) =>
      measure_text(
        { ..object, body: { ..object.body, wrap: false, }, },
        geometry,
        probe,
        profile,
        scale,
        missing_glyphs~,
      )
    error => raise error
  }
  let fits = fn(result : (Array[@layout.Line], Double)) {
    result.1 <= geometry.height &&
    result.0.all(line => line.content_width() <= line.areaWidth + 0.01)
  }
  if object.body.fit == "shrink" && recalculate && !fits(measured) {
    // ONLYOFFICE Shape.checkExtentsByDocContent tries five-percent font steps
    // and reduces inherited line spacing by one fifth of the font reduction.
    let minimum = if placeholder(object.source)
      .map(value => ["title", "ctrTitle"].contains(value.0))
      .unwrap_or(false) {
      90
    } else {
      25
    }
    for percent = 95; percent >= minimum; percent = percent - 5 {
      let trial = percent.to_double() / 100
      let candidate = {
        ..object,
        body: { ..object.body, lineSpaceReduction: 0.2 * (1 - trial), },
      }
      let result = measure_text(
        candidate,
        geometry,
        probe,
        profile,
        trial,
        missing_glyphs~,
      ) catch {
        @failure.Failure(code="layout-overflow", ..) =>
          ([], geometry.height + 1)
        error => raise error
      }
      scale = trial
      measured = result
      if fits(measured) {
        break
      }
    }
  }
  // An empty unbulleted paragraph reserves a caret without visible document text.
  let blank = object.paragraphs.length() == 1 &&
    object.paragraphs[0].bullet.is_empty() &&
    object.text().is_empty()
  let diagnostic = if (!blank && measured.1 > geometry.height + 0.01) ||
    measured.0.any(line => line.content_width() > line.areaWidth + 0.01) {
    FixedFrameOverflow
  } else {
    ""
  }
  let free = geometry.height - measured.1
  let dy = match object.body.anchor {
    "ctr" => free / 2
    "b" => free
    _ => 0.0
  }
  (
    measured.0.map(line => {
      ..line,
      y: line.y + dy,
      runs: line.runs.map(run => { ..run, baseline: run.baseline + dy, }),
      marker: line.marker.map(run => { ..run, baseline: run.baseline + dy, }),
      markerImage: line.markerImage.map(image => { ..image, y: image.y + dy, }),
      drawings: line.drawings.map(drawing => { ..drawing, y: drawing.y + dy, }),
    }),
    scale,
    diagnostic,
    direction.then(body.text_rotation(geometry.width, measured.1, dy)),
  )
}

///|
fn report_missing_glyphs(
  object : String,
  lines : Array[@layout.Line],
  diagnostics : Array[String],
  approximations : Set[String]?,
) -> Unit {
  if lines.any(line => {
      line.runs.any(run => run.glyphs.any(glyph => glyph.id == 0U)) ||
      line.marker.any(run => run.glyphs.any(glyph => glyph.id == 0U))
    }) {
    let message = object + ":Missing characters use the font's .notdef metrics"
    if !diagnostics.contains(message) {
      diagnostics.push(message)
    }
    if approximations is Some(messages) {
      messages.insert(message)
    }
  }
}
