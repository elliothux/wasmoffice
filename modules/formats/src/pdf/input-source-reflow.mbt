///|
priv struct ReflowGlyph {
  char : Char
  bytes : Bytes
  advance : Double
}

///|
fn source_wrapped_lines(
  glyphs : Array[ReflowGlyph],
  width : Double,
  max_lines : Int32,
) -> Array[Bytes] raise @failure.Failure {
  let lines : Array[Bytes] = []
  for start = 0; start < glyphs.length(); {
    guard lines.length() < max_lines else {
      @failure.reject(
        "text-overflow", "Replacement exceeds the source line count",
      )
    }
    let mut end = start
    let mut last_space = start
    let mut length = 0.0
    while end < glyphs.length() && glyphs[end].char != '\n' {
      let glyph = glyphs[end]
      if length + glyph.advance > width + 0.000001 {
        if last_space > start {
          end = last_space
        }
        break
      }
      if glyph.char == ' ' {
        last_space = end
      }
      length += glyph.advance
      end += 1
    }
    guard end > start || glyphs[start].char == '\n' else {
      @failure.reject(
        "text-overflow", "Source glyph exceeds the original line width",
      )
    }
    let bytes : Array[Byte] = []
    for glyph in glyphs[start:end] {
      for byte in glyph.bytes {
        bytes.push(byte)
      }
    }
    lines.push(Bytes::from_array(bytes[:]))
    if end < glyphs.length() && glyphs[end].char is ('\n' | ' ') {
      continue end + 1
    }
    continue end
  }
  lines
}

///|
fn checked_source_reflow_ops(
  target : PdfSourceObject,
  run : PdfSourceTextRun,
  page : SourcePage,
  placement : PdfPlacement,
  text : String,
  probe : @layout.TextProbe,
) -> Array[@content.PdfContentOp] raise {
  check_pdf_text(text)
  let font = run.font
  guard font.index is Some(font_index) &&
    !font.substituted &&
    !font.font.is_identity_v() &&
    !(font.cmap is Some({ vertical: true, .. })) else {
    @failure.reject(
      "protected-content", "Reflow requires a supported horizontal source font",
    )
  }
  let before = target.before
  let baseline = matrix(before.text_matrix)
  let screen = target.matrix.then(baseline)
  let box = source_placement_matrix(placement).inverse()
  let to_box = box.then(screen)
  guard to_box.a > 0 && to_box.b.abs() < 0.000001 && to_box.c.abs() < 0.000001 else {
    @failure.reject(
      "protected-content", "Skewed source text cannot be reflowed",
    )
  }
  let width = (placement.width - to_box.e) / to_box.a
  let text = text
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  let reverse = font.reverse_codes(text)
  let glyphs : Array[ReflowGlyph] = []
  for char in text {
    if char == '\n' {
      glyphs.push({ char, bytes: b"", advance: 0, })
      continue
    }
    guard reverse.get(char) is Some(Some((code, bytes))) &&
      (!font.cid || font.cid_gid(code) != 0) else {
      @failure.reject(
        "invalid-text",
        "Original PDF font has no unique code for U+\{char.to_int().to_string(radix=16)}",
      )
    }
    ignore(font.source_glyph(probe, font_index, code))
    let layout = font.text_op(
      before,
      geometry_matrix(target.matrix),
      @content.Op_Tj(bytes),
    )
    guard layout.glyphs is [glyph] &&
      glyph.charcode == code &&
      glyph.advance_x > 0 &&
      glyph.advance_y.abs() < 0.000001 else {
      @failure.reject(
        "invalid-text", "Replacement has an unsupported source glyph advance",
      )
    }
    glyphs.push({ char, bytes, advance: glyph.advance_x, })
  }
  let lines = source_wrapped_lines(glyphs, width, run.lineCount)
  let ops : Array[@content.PdfContentOp] = []
  let font_matrix : @layout.Matrix = {
    a: before.font_size * before.horizontal_scaling,
    b: 0,
    c: 0,
    d: -before.font_size,
    e: 0,
    f: before.rise,
  }
  for index, bytes in lines {
    let (e, f) = baseline.point(0, index.to_double() * run.lineStep)
    let line = geometry_matrix({ ..baseline, e, f, })
    let state = { ..before, text_matrix: line, line_matrix: line, }
    let show = @content.Op_Tj(bytes)
    let layout = font.text_op(state, geometry_matrix(target.matrix), show)
    for glyph in layout.glyphs {
      let (_, _, gid) = font.source_glyph(probe, font_index, glyph.charcode)
      let transform = target.matrix
        .then(matrix(glyph.text_matrix))
        .then(font_matrix)
      let ink = glyph_ink_quad(
        probe,
        font_index,
        gid,
        transform,
        glyph.pvx,
        -glyph.pvy,
      )
      let quad = glyph.bounding_box
      let corners = ink +
        [quad.x0, quad.y0, quad.x1, quad.y1, quad.x2, quad.y2, quad.x3, quad.y3]
      for i in 0..<(corners.length() / 2) {
        let x = corners[i * 2]
        let y = corners[i * 2 + 1]
        let (u, v) = box.point(x, y)
        guard u >= -0.01 &&
          u <= placement.width + 0.01 &&
          v >= -0.01 &&
          v <= placement.height + 0.01 &&
          x >= 0 &&
          x <= page.width &&
          y >= 0 &&
          y <= page.height else {
          @failure.reject(
            "text-overflow", "Replacement leaves the original PDF text block",
          )
        }
      }
    }
    ops.push(@content.Op_Tm(line))
    ops.push(show)
  }
  // Tm resets both PDF text matrices. Restore both even when the replacement uses fewer lines.
  ops.append(source_restore_ops(target.after))
  ops
}

///|
fn PdfTransaction::reflow_source_text(
  self : PdfTransaction,
  page : SourcePage,
  target : PdfSourceObject,
  run : PdfSourceTextRun,
  spec : PdfTextSpec,
  probe : @layout.TextProbe,
) -> Unit raise {
  let placement = source_placement(self.session, target)
  let requested = spec.placement
  guard [
      requested.x - placement.x,
      requested.y - placement.y,
      requested.width - placement.width,
      requested.height - placement.height,
      requested.rotation - placement.rotation,
    ].all(delta => delta.abs() < 0.000001) &&
    spec.font == target.font &&
    (spec.size - source_font_size(self.session, target)).abs() < 0.000001 &&
    spec.color == target.color else {
    @failure.reject(
      "protected-content", "Source reflow keeps its original position, font, size, and color",
    )
  }
  source_check_clips(self.session, target, placement)
  let ops = checked_source_reflow_ops(
    target,
    run,
    page,
    placement,
    spec.text,
    probe,
  )
  self.rewrite_source(
    page,
    target,
    @pdflite.pdf_content_bytes_of_ops(ops),
    target.location.unwrap().resources,
  )
}
