///|
#derive(@json.FromJson, ToJson)
pub(all) struct PdfMeasureScale {
  unitsPerPoint : Double
  unit : String
}

///|
#derive(@json.FromJson, ToJson)
pub(all) struct PdfAnnotationAppearance {
  textSize : Double?
  fill : String?
  startCap : String?
  endCap : String?
  measure : PdfMeasureScale?
}

///|
fn line_cap(value : @syntax.PdfObject) -> String {
  for kind in ["None", "OpenArrow", "ClosedArrow"] {
    if is_name(value, kind) {
      break kind
    }
  } nobreak {
    ""
  }
}

///|
fn line_caps(object : @syntax.PdfObject) -> (String, String) {
  match raw(object, "LE") {
    PdfNull => ("None", "None")
    PdfArray([start, end]) => (line_cap(start), line_cap(end))
    _ => ("", "")
  }
}

///|
fn annotation_measure(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
) -> PdfMeasureScale? raise @failure.Failure {
  let measure = get(document, object, "Measure")
  if measure == @syntax.PdfNull {
    return None
  }
  guard is_name(raw(measure, "Subtype"), "RL") &&
    get(document, measure, "X") is PdfArray([axis]) &&
    get(document, measure, "D") is PdfArray([distance]) &&
    number(get(document, distance, "C")) == 1 else {
    @failure.reject("protected-content", "Unsupported PDF measurement scale")
  }
  let unit = pdf_text_string(get(document, distance, "U"))
  let unitsPerPoint = number(get(document, axis, "C"))
  Some({ unit, unitsPerPoint, })
}

///|
fn annotation_measure_object(
  scale : PdfMeasureScale,
) -> @syntax.PdfObject raise @failure.Failure {
  guard scale.unitsPerPoint >= 0.000000001 &&
    scale.unitsPerPoint <= 1000000 &&
    !scale.unit.is_empty() &&
    scale.unit.length() <= 12 &&
    scale.unit.iter().all(ch => ch is ('a'..<='z' | 'A'..<='Z' | '%')) else {
    @failure.reject(
      "invalid-operation", "Invalid PDF measurement unit or scale",
    )
  }
  fn format(factor : Double) -> @syntax.PdfObject {
    @syntax.PdfArray([
      dict([
        ("Type", tag("NumberFormat")),
        ("U", pdf_string(scale.unit)),
        ("C", @syntax.PdfReal(factor)),
      ]),
    ])
  }
  dict([
    ("Type", tag("Measure")),
    ("Subtype", tag("RL")),
    ("R", pdf_string("1 pt = \{scale.unitsPerPoint} \{scale.unit}")),
    ("X", format(scale.unitsPerPoint)),
    ("D", format(1)),
  ])
}

///|
fn annotation_distance(
  object : @syntax.PdfObject,
) -> Double raise @failure.Failure {
  guard raw(object, "L") is PdfArray([a, b, c, d]) else {
    @failure.reject("invalid-pdf", "Measurement requires line coordinates")
  }
  let dx = number(c) - number(a)
  let dy = number(d) - number(b)
  (dx * dx + dy * dy).sqrt()
}

///|
fn extended_annotation(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
  options : PdfAnnotationAppearance?,
) -> @syntax.PdfObject raise {
  let mut object = object
  if is_name(raw(object, "Subtype"), "Line") {
    if options is Some(options) {
      let (start, end) = line_caps(object)
      let start = options.startCap.unwrap_or(start)
      let end = options.endCap.unwrap_or(end)
      guard !line_cap(tag(start)).is_empty() && !line_cap(tag(end)).is_empty() else {
        @failure.reject("invalid-operation", "Unsupported line ending")
      }
      object = object.with_entry(
        pdf_name("LE"),
        @syntax.PdfArray([tag(start), tag(end)]),
      )
      if options.measure is Some(scale) {
        object = object.with_entry(
          pdf_name("Measure"),
          annotation_measure_object(scale),
        )
      }
    }
    if annotation_measure(document, object) is Some(scale) {
      let value = (annotation_distance(object) * scale.unitsPerPoint * 100).round() /
        100
      object = object.with_entry(
        pdf_name("Contents"),
        pdf_string("\{value} \{scale.unit}"),
      )
    }
  }
  if is_name(raw(object, "Subtype"), "FreeText") {
    let old_size = free_text_size(object)
    let size = options.bind(options => options.textSize).unwrap_or(old_size)
    guard size >= 4 && size <= 288 else {
      @failure.reject("invalid-operation", "Invalid FreeText font size")
    }
    let (r, g, b) = annotation_rgb(object, "C")
    object = object
      .with_entry(
        pdf_name("DA"),
        @syntax.PdfString(
          @pdflite.pdf_content_bytes_of_ops([
            @content.Op_Tf(pdf_name("Helv"), size),
            @content.Op_rg(r, g, b),
          ]),
        ),
      )
      .with_entry(pdf_name("DR"), annotation_font_resources())
    if options.bind(options => options.fill) is Some(fill) {
      guard fill.is_empty() ||
        (
          fill.length() == 6 &&
          fill
          .iter()
          .all(ch => "0123456789abcdefABCDEF".contains(ch.to_string()))
        ) else {
        @failure.reject("invalid-operation", "Invalid FreeText fill color")
      }
      object = object.with_entry(
        pdf_name("IC"),
        @syntax.PdfArray(
          if fill.is_empty() {
            []
          } else {
            [0, 2, 4].map(i => @syntax.PdfReal(channel(fill, i)))
          },
        ),
      )
    }
  }
  object
}

///|
fn free_text_size(object : @syntax.PdfObject) -> Double raise {
  if raw(object, "DA") is PdfString(da) {
    for op in @pdflite.pdf_parse_content_ops_from_view(da) {
      if op is Op_Tf(_, size) {
        return size
      }
    }
  }
  12
}

///|
fn annotation_rgb(
  object : @syntax.PdfObject,
  key : String,
) -> (Double, Double, Double) raise @failure.Failure {
  guard raw(object, key) is PdfArray([r, g, b]) else {
    @failure.reject("protected-content", "Annotation requires RGB colors")
  }
  (number(r), number(g), number(b))
}

///|
fn annotation_font_resources() -> @syntax.PdfObject {
  dict([
    (
      "Font",
      dict([
        (
          "Helv",
          dict([
            ("Type", tag("Font")),
            ("Subtype", tag("Type1")),
            ("BaseFont", tag("Helvetica")),
            ("Encoding", tag("WinAnsiEncoding")),
          ]),
        ),
      ]),
    ),
  ])
}

///|
fn annotation_appearance_options(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
) -> PdfAnnotationAppearance? raise {
  if is_name(raw(object, "Subtype"), "FreeText") {
    let fill = match raw(object, "IC") {
      PdfArray([r, g, b]) => rgb([number(r), number(g), number(b)])
      _ => ""
    }
    Some({
      textSize: Some(free_text_size(object)),
      fill: Some(fill),
      startCap: None,
      endCap: None,
      measure: None,
    })
  } else if is_name(raw(object, "Subtype"), "Line") {
    let (start, end) = line_caps(object)
    Some({
      textSize: None,
      fill: None,
      startCap: Some(start),
      endCap: Some(end),
      measure: annotation_measure(document, object),
    })
  } else {
    None
  }
}

///|
fn annotation_standard_text(
  text : String,
  size : Double,
) -> Array[ReflowGlyph] raise {
  let font : @pdflite.PdfFont = PdfFontStandard({
    font: PdfHelvetica,
    encoding: PdfWinAnsiEncoding,
  })
  let codes : Map[Char, Byte?] = Map([])
  for code in 32..<256 {
    if source_unicode(font, code) is Some(value) &&
      value.iter().count() == 1 &&
      value.get_char(0) is Some(ch) {
      if !codes.contains(ch) {
        codes[ch] = Some(code.to_byte())
      }
    }
  }
  let state = { ..@pdflite.pdf_content_initial_text_state(), font_size: size, }
  let result : Array[ReflowGlyph] = []
  for char in text {
    if char == '\n' {
      result.push({ char, bytes: b"", advance: 0, })
      continue
    }
    guard codes.get(char) is Some(Some(byte)) else {
      @failure.reject(
        "invalid-text", "Annotation text is outside the PDF Helvetica encoding",
      )
    }
    let bytes = Bytes::make(1, byte)
    let layout = state.content_apply_text_op(
      font,
      @geometry.transform_identity_matrix,
      @content.Op_Tj(bytes),
    )
    result.push({ char, bytes, advance: layout.text_state.text_matrix.e, })
  }
  result
}

///|
fn append_free_text(
  object : @syntax.PdfObject,
  ops : Array[@content.PdfContentOp],
  width : Double,
  height : Double,
  border : Double,
) -> Unit raise {
  let inset = border / 2
  if raw(object, "IC") is PdfArray([_, _, _]) {
    let (r, g, b) = annotation_rgb(object, "IC")
    ops.append([
      @content.Op_rg(r, g, b),
      @content.Op_re(inset, inset, width - border, height - border),
      @content.Op_f,
    ])
  }
  if border > 0 {
    ops.append([
      @content.Op_re(inset, inset, width - border, height - border),
      @content.Op_S,
    ])
  }
  let pad = border + 2
  let size = free_text_size(object)
  let text = pdf_text_string(raw(object, "Contents"))
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  let glyphs = annotation_standard_text(text, size)
  let lines = source_wrapped_lines(
    glyphs,
    width - 2 * pad,
    ((height - 2 * pad) / (size * 1.2)).to_int(),
  )
  let (r, g, b) = annotation_rgb(object, "C")
  ops.push(@content.Op_rg(r, g, b))
  for index, line in lines {
    ops.append([
      @content.Op_BT,
      @content.Op_Tf(pdf_name("Helv"), size),
      @content.Op_Td(pad, height - pad - size - index.to_double() * size * 1.2),
      @content.Op_Tj(line),
      @content.Op_ET,
    ])
  }
}

///|
fn append_line_cap(
  ops : Array[@content.PdfContentOp],
  cap : String,
  x : Double,
  y : Double,
  angle : Double,
  size : Double,
) -> Unit {
  if cap == "None" {
    return
  }
  ops.append([
    @content.Op_m(
      x - @math.cos(angle - 0.45) * size,
      y - @math.sin(angle - 0.45) * size,
    ),
    @content.Op_l(x, y),
    @content.Op_l(
      x - @math.cos(angle + 0.45) * size,
      y - @math.sin(angle + 0.45) * size,
    ),
  ])
  if cap == "ClosedArrow" {
    ops.push(@content.Op_h)
  }
}
