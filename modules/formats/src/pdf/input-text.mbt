///|
fn show_text(
  context : ContentContext,
  state : GraphicsState,
  op : @content.PdfContentOp,
  source : String,
  depth : Int32,
  resources : @syntax.PdfObject,
  uncolored : Bool,
) -> GraphicsState raise {
  guard state.font is Some(font) else {
    @failure.reject("unsupported-pdf", "PDF text has no font resource")
  }
  if font.cid && font.cmap is None {
    let strings = match op {
      Op_Tj(bytes) | Op_quote(bytes) | Op_double_quote(_, _, bytes) => [bytes]
      Op_TJ(PdfArray(items)) =>
        items.filter_map(item => {
          match item {
            PdfString(bytes) => Some(bytes)
            _ => None
          }
        })
      _ => []
    }
    guard strings.all(bytes => bytes.length() % 2 == 0) else {
      @failure.reject(
        "invalid-pdf", "Identity CMap text requires complete two-byte codes",
      )
    }
  }
  let text_state = state.text.content_apply_text_state_op(op)
  let mode = text_state.rendering_mode
  let stroked = text_stroked(mode)
  guard text_state.font_size.abs() <= 14400 && mode >= 0 && mode <= 3 else {
    @failure.reject(
      "unsupported-pdf", "PDF text clipping, rendering mode, or size is unsupported",
    )
  }
  let result = font.text_op(state.text, geometry_matrix(state.matrix), op)
  // Hidden optional text still advances the text matrix (ISO 32000-1, 8.11.3.1).
  if !context.visible() {
    return { ..state, text: result.text_state, }
  }
  guard mode == 1 ||
    mode == 3 ||
    !(state.fillSpace is PatternColor(_)) ||
    font.font is PdfFontSimple({ fonttype: PdfType3(_), .. }) else {
    @failure.reject("unsupported-pdf", "Pattern text requires glyph clipping")
  }
  let extractionGroup = context.extraction
    .map(data => data.glyphs.length())
    .unwrap_or(0)
  for index, glyph in result.glyphs {
    @pdfcore.sdk_check(1)
    let box = glyph.bounding_box
    let quad = [box.x0, box.y0, box.x1, box.y1, box.x2, box.y2, box.x3, box.y3]
    let metrics = font.font.content_extra_metrics()
    let quad = if metrics.0 < metrics.1 {
      [quad[2], quad[3], quad[0], quad[1], quad[6], quad[7], quad[4], quad[5]]
    } else {
      quad
    }
    guard quad.all(value => {
      !value.is_nan() && !value.is_inf() && value.abs() <= 1000000000
    }) else {
      @failure.reject("limit-exceeded", "PDF text geometry exceeds budget")
    }
    let mapped = font.unicode(glyph.charcode)
    let actual = context.marked.any(mark => mark.replacement is Some(_))
    let value = mapped.unwrap_or("\u{fffc}")
    if !actual && mapped is None {
      if context.textComplete {
        context.diagnostics.push(
          "PDF source Unicode mapping is incomplete: " + font.family,
        )
      }
      context.textComplete = false
    }
    if !actual {
      separate_text(context, quad, value)
    }
    let start = context.units
    if !actual {
      context.append(value)
    }
    let text_matrix = matrix(glyph.text_matrix)
    let font_matrix : @layout.Matrix = {
      a: text_state.font_size * text_state.horizontal_scaling,
      b: 0,
      c: 0,
      d: text_state.font_size,
      e: 0,
      f: text_state.rise,
    }
    let transform = state.matrix.then(text_matrix).then(font_matrix)
    context.spans.push({
      start,
      end: context.units,
      text: if actual {
        ""
      } else {
        value
      },
      quad,
      horizontalEm: (transform.a * transform.a + transform.b * transform.b).sqrt(),
      source: "\{source}:\{index}",
      mapped: mapped is Some(_) || actual,
      invisible: text_state.rendering_mode == 3,
      cropVisible: crop_intersects(context.page, quad),
    })
    if font.font is PdfFontStandard(_) &&
      [9, 10, 13].contains(glyph.charcode) &&
      mapped is Some("\r" | "\n" | "\t") {
      continue
    }
    let extracted = context.extracted_glyph(
      state,
      font,
      text_state,
      mapped,
      quad,
      transform,
      glyph.pvx,
      glyph.pvy,
      depth,
      extractionGroup,
    )
    if text_state.rendering_mode == 3 || text_state.font_size == 0 {
      continue
    }
    if font.font is PdfFontSimple({ fonttype: PdfType3(data), .. }) {
      draw_type3_glyph(
        context,
        data,
        glyph.charcode,
        font.font.sdk_glyph_name(glyph.charcode),
        transform,
        state,
        resources,
        source,
        depth,
        uncolored,
      )
    } else if font.cff is Some(_) || font.cff2 is Some(_) {
      let code = font.cid_code(glyph.charcode)
      let offset : @layout.Matrix = {
        a: 1,
        b: 0,
        c: 0,
        d: 1,
        e: glyph.pvx,
        f: -glyph.pvy,
      }
      let name = font.font.sdk_glyph_name(glyph.charcode)
      let gid = if font.cff2 is Some(_) || font.cffByGid {
        Some(font.cid_gid(glyph.charcode))
      } else {
        None
      }
      let outline = if font.cff2 is Some(cff) {
        cff.outline(gid.unwrap())
      } else {
        font.cff.unwrap().outline(code, name, glyph?=gid)
      }
      let glyph_key = gid.unwrap_or(-1)
      draw_font_outline(
        context,
        "pdf-native:\{font.font.embedded_fontfile_number().unwrap()}:\{code}:\{name}:\{glyph_key}",
        outline,
        glyph.width,
        transform.then(offset),
        text_matrix.then(font_matrix).then(offset),
        state,
        value,
      )
    } else if font.type1 is Some(type1) {
      draw_font_outline(
        context,
        "pdf-native:\{font.font.embedded_fontfile_number().unwrap()}:\{glyph.charcode}:\{font.font.sdk_glyph_name(glyph.charcode)}",
        type1.outline(font.font.sdk_glyph_name(glyph.charcode)),
        glyph.width,
        transform,
        text_matrix.then(font_matrix),
        state,
        value,
      )
    } else if font.index is Some(font_index) {
      let outline = match font.glyphs.get(glyph.charcode) {
        Some(Some(outline)) => outline
        Some(None) => {
          context.displayComplete = false
          continue
        }
        None =>
          font.source_glyph(context.probe, font_index, glyph.charcode) catch {
            @failure.Failure(
              code="missing-glyph"
              | "unsupported-font",
              message~,
              ..
            ) => {
              context.displayComplete = false
              font.glyphs[glyph.charcode] = None
              context.diagnostics.push(message)
              continue
            }
            error => raise error
          }
      }
      let ink = glyph_ink_quad(
        context.probe,
        font_index,
        outline.2,
        transform.then({ a: 1, b: 0, c: 0, d: -1, e: 0, f: 0, }),
        glyph.pvx,
        -glyph.pvy,
      )
      let visible = if ink.is_empty() &&
        value.iter().all(c => c.is_whitespace()) {
        let (x, y) = transform.point(glyph.pvx, -glyph.pvy)
        let (r, t) = transform.point(glyph.pvx + glyph.width, -glyph.pvy)
        crop_intersects(context.page, [x, y, r, t])
      } else {
        crop_intersects(context.page, ink)
      }
      let span_index = context.spans.length() - 1
      context.spans[span_index] = {
        ..context.spans[span_index],
        cropVisible: visible,
      }
      if stroked {
        let path = context.strokeGlyphs.get_or_init((font_index, outline.2), () => {
          let path = context.probe.source_glyph_path(font_index, outline.2)
          @pdfcore.sdk_check(path.length())
          @pdfcore.sdk_decoded(path.length() * 56)
          path
        })
        let scale = 1.0 / outline.1.to_double()
        let placement = text_matrix
          .then(font_matrix)
          .then({ a: scale, b: 0, c: 0, d: scale, e: glyph.pvx, f: -glyph.pvy, })
        draw_stroked_glyph(context, path, placement, state)
        continue
      }
      check_style(state.style, 0)
      context.commands.push(@layout.Style(state.style))
      context.scope(@layout.Transform(transform))
      context.extracted_glyph_draw(extracted, outline.2)
      let bounds = context.probe.font_info()[font_index].bbox
      context.commands.push(
        @layout.Glyphs(0, 0, state.fill, [
          {
            outline: outline.0,
            upem: outline.1,
            fontBounds: Some((bounds[0], bounds[1], bounds[2], bounds[3])),
            strokeWidth: 0,
            x: glyph.pvx,
            y: -glyph.pvy,
            scaleX: 1.0 / outline.1.to_double(),
            scaleY: 1.0 / outline.1.to_double(),
          },
        ]),
      )
      context.restore()
    } else {
      context.displayComplete = false
    }
  }
  { ..state, text: result.text_state, }
}

///|
fn finish_marked(context : ContentContext) -> Unit raise @failure.Failure {
  guard context.marked.pop() is Some(mark) else {
    @failure.reject("invalid-pdf", "PDF marked content stack underflow")
  }
  if mark.visible &&
    mark.replacement is Some(replacement) &&
    !context.marked.any(parent => parent.replacement is Some(_)) {
    context.extracted_mark(mark.glyph, replacement)
    let spans = context.spans[mark.span:].to_owned()
    while context.spans.length() > mark.span {
      ignore(context.spans.pop())
    }
    while context.chunks.length() > mark.chunk {
      ignore(context.chunks.pop())
    }
    context.units = mark.offset
    if !spans.is_empty() {
      separate_text(context, spans[0].quad, replacement)
    }
    let offset = context.units
    context.append(replacement)
    for index, span in spans {
      context.spans.push({
        ..span,
        start: offset,
        end: context.units,
        text: if index == 0 {
          replacement
        } else {
          ""
        },
        mapped: true,
        source: "ActualText:" + span.source,
      })
    }
  }
}

///|
fn separate_text(
  context : ContentContext,
  quad : Array[Double],
  value : String,
) -> Unit raise @failure.Failure {
  if context.spans.is_empty() {
    return
  }
  let previous = context.spans[context.spans.length() - 1]
  let q = previous.quad
  let dx = q[6] - q[0]
  let dy = q[7] - q[1]
  let length = (dx * dx + dy * dy).sqrt()
  let last = context.chunks.last().unwrap_or("")
  if length > 0 &&
    !last.has_suffix(" ") &&
    !last.has_suffix("\n") &&
    !value.has_prefix(" ") {
    let px = quad[0] - q[6]
    let py = quad[1] - q[7]
    let height = ((q[2] - q[0]) * (q[2] - q[0]) + (q[3] - q[1]) * (q[3] - q[1])).sqrt()
    let across = (px * dx + py * dy) / length
    let vertical = (px * dy - py * dx).abs() / length
    if vertical > height.max(1) * 0.5 {
      context.append("\n")
    } else if across > height.min(previous.horizontalEm).max(1) * 0.15 {
      context.append(" ")
    }
  }
}
