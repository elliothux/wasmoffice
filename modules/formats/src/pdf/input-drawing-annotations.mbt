///|
pub const AnnotationCoordinates : Int32 = 32768

///|
pub const InkStrokeCount : Int32 = 4096

///|
fn drawing_annotation_kind(object : @syntax.PdfObject) -> Bool {
  ["Square", "Circle", "Line", "Ink", "FreeText"].any(kind => {
    is_name(raw(object, "Subtype"), kind)
  })
}

///|
fn drawing_annotation_appearance(
  tx : PdfTransaction,
  source : @syntax.PdfObject,
) -> @syntax.PdfObject raise {
  let document = tx.session.document
  let mut object = source
  if is_name(raw(object, "Subtype"), "Line") &&
    (
      raw(object, "LE") != @syntax.PdfArray([tag("None"), tag("OpenArrow")]) ||
      raw(object, "Measure") != @syntax.PdfNull
    ) &&
    raw(object, "L") is PdfArray([a, b, c, d]) {
    let (x, y, r, t) = rectangle(raw(object, "Rect"))
    let (a, b, c, d) = (number(a), number(b), number(c), number(d))
    let border = drawing_annotation_border(document, object)
    let (start, end) = line_caps(object)
    let measured = annotation_measure(document, object) is Some(_)
    let pad = if measured {
      20.0.max(border * 4)
    } else if start != "None" || end != "None" {
      (border * 4).max(6)
    } else {
      border / 2
    }
    // Imported line rectangles can end at the endpoints and clip the stroke.
    object = object.with_entry(
      pdf_name("Rect"),
      pdf_rectangle(
        x.min(a.min(c) - pad),
        y.min(b.min(d) - pad),
        r.max(a.max(c) + pad),
        t.max(b.max(d) + pad),
      ),
    )
  }
  let appearance = tx.add(drawing_annotation_stream(document, object))
  object.with_entry(pdf_name("AP"), dict([("N", appearance)]))
}

///|
fn drawing_annotation_stream(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
) -> @syntax.PdfObject raise {
  let (x, y, r, t) = rectangle(raw(object, "Rect"))
  let w = r - x
  let h = t - y
  let color = raw(object, "C")
  guard color is PdfArray([red, green, blue]) else {
    @failure.reject(
      "protected-content", "Drawing annotation requires RGB color",
    )
  }
  let alpha = raw(object, "CA")
  let alpha = if alpha == @syntax.PdfNull { 1.0 } else { number(alpha) }
  let border = drawing_annotation_border(document, object)
  guard alpha >= 0 &&
    alpha <= 1 &&
    border >= 0 &&
    border <= 100 &&
    [red, green, blue].all(value => number(value) >= 0 && number(value) <= 1) else {
    @failure.reject(
      "protected-content", "Drawing annotation style is unsupported",
    )
  }
  let ops : Array[@content.PdfContentOp] = [
    @content.Op_q,
    @content.Op_gs(pdf_name("GS")),
    @content.Op_RG(number(red), number(green), number(blue)),
    @content.Op_w(border),
  ]
  let free_text = is_name(raw(object, "Subtype"), "FreeText")
  let measurement = annotation_measure(document, object)
  if is_name(raw(object, "Subtype"), "Ink") {
    ops.append([@content.Op_J(1), @content.Op_j(1)])
  }
  if free_text {
    append_free_text(object, ops, w, h, border)
  } else if is_name(raw(object, "Subtype"), "Square") {
    ops.push(
      @content.Op_re(
        border / 2,
        border / 2,
        (w - border).max(0),
        (h - border).max(0),
      ),
    )
  } else if is_name(raw(object, "Subtype"), "Circle") {
    let rx = (w - border).max(0) / 2
    let ry = (h - border).max(0) / 2
    let cx = w / 2
    let cy = h / 2
    let k = 0.5522847498307936
    ops.append([
      @content.Op_m(cx + rx, cy),
      @content.Op_c(cx + rx, cy + k * ry, cx + k * rx, cy + ry, cx, cy + ry),
      @content.Op_c(cx - k * rx, cy + ry, cx - rx, cy + k * ry, cx - rx, cy),
      @content.Op_c(cx - rx, cy - k * ry, cx - k * rx, cy - ry, cx, cy - ry),
      @content.Op_c(cx + k * rx, cy - ry, cx + rx, cy - k * ry, cx + rx, cy),
      @content.Op_h,
    ])
  } else {
    let paths = if is_name(raw(object, "Subtype"), "Line") {
      [raw(object, "L")]
    } else {
      guard raw(object, "InkList") is PdfArray(paths) else {
        @failure.reject("protected-content", "Ink annotation requires strokes")
      }
      paths
    }
    for path in paths {
      guard path is PdfArray(points) &&
        points.length() >= 4 &&
        points.length() % 2 == 0 &&
        points.length() <= 32768 else {
        @failure.reject(
          "protected-content", "Annotation stroke coordinates are unsupported",
        )
      }
      ops.push(@content.Op_m(number(points[0]) - x, number(points[1]) - y))
      for i = 2; i < points.length(); i = i + 2 {
        ops.push(
          @content.Op_l(number(points[i]) - x, number(points[i + 1]) - y),
        )
      }
      if is_name(raw(object, "Subtype"), "Line") {
        let bx = number(points[0]) - x
        let by = number(points[1]) - y
        let ax = number(points[points.length() - 2]) - x
        let ay = number(points[points.length() - 1]) - y
        let angle = @math.atan2(ay - by, ax - bx)
        let length = (border * 4).max(6).min(w.min(h) / 2)
        let (start, end) = line_caps(object)
        append_line_cap(ops, start, bx, by, angle + 3.141592653589793, length)
        append_line_cap(ops, end, ax, ay, angle, length)
        if measurement is Some(_) {
          let ox = -@math.sin(angle) * 5
          let oy = @math.cos(angle) * 5
          for (px, py) in [(ax, ay), (bx, by)] {
            ops.append([
              @content.Op_m(px - ox, py - oy),
              @content.Op_l(px + ox, py + oy),
            ])
          }
          ops.push(@content.Op_S)
          let label = pdf_text_string(raw(object, "Contents"))
          let glyphs = annotation_standard_text(label, 9)
          let width = glyphs.fold(init=0.0, (width, glyph) => {
            width + glyph.advance
          })
          let lines = source_wrapped_lines(glyphs, w - 4, 1)
          let tx = ((ax + bx) / 2 - width / 2).max(2).min(w - width - 2)
          let ty = ((ay + by) / 2 + 6).max(2).min(h - 10)
          ops.append([
            @content.Op_rg(number(red), number(green), number(blue)),
            @content.Op_BT,
            @content.Op_Tf(pdf_name("Helv"), 9),
            @content.Op_Td(tx, ty),
            @content.Op_Tj(lines[0]),
            @content.Op_ET,
          ])
        }
      }
    }
  }
  if border == 0 && is_name(raw(object, "Subtype"), "Line") {
    return appearance_stream(b"", w, h, dict([]))
  }
  ops.append([@content.Op_S, @content.Op_Q])
  let style : @layout.DrawStyle = {
    ..@layout.DrawStyle::default(),
    fillAlpha: alpha,
    strokeAlpha: alpha,
  }
  let resources = appearance_style(style)
  let resources = if free_text || measurement is Some(_) {
    resources.with_entry(
      pdf_name("Font"),
      raw(annotation_font_resources(), "Font"),
    )
  } else {
    resources
  }
  appearance_stream(@pdflite.pdf_content_bytes_of_ops(ops), w, h, resources)
}

///|
fn drawing_annotation_border(
  document : @pdflite.PdfDocument,
  object : @syntax.PdfObject,
) -> Double raise @failure.Failure {
  let style = get(document, object, "BS")
  if style != @syntax.PdfNull {
    guard style is PdfDictionary(_) else {
      @failure.reject("invalid-pdf", "Invalid annotation border style")
    }
    let kind = get(document, style, "S")
    guard kind == @syntax.PdfNull || is_name(kind, "S") else {
      @failure.reject("unsupported-pdf", "Unsupported annotation border style")
    }
    let width = get(document, style, "W")
    return if width == @syntax.PdfNull { 1 } else { number(width) }
  }
  let border = get(document, object, "Border")
  if border == @syntax.PdfNull {
    return 1
  }
  guard border is PdfArray(items) &&
    (items.length() == 3 || items.length() == 4) &&
    number(items[0]) == 0 &&
    number(items[1]) == 0 &&
    (items.length() == 3 || items[3] == @syntax.PdfArray([])) else {
    @failure.reject("unsupported-pdf", "Unsupported annotation border")
  }
  number(items[2])
}

///|
fn missing_line_appearance(
  document : @pdflite.PdfDocument,
  source : @syntax.PdfObject,
) -> @syntax.PdfObject raise {
  let mut object = source
  let reason = annotation_reason(
    document,
    object.with_entry(pdf_name("F"), @syntax.PdfInteger(0)),
  )
  guard reason.is_empty() else { @failure.reject("unsupported-pdf", reason) }
  guard get(document, object, "L") is PdfArray([_, _, _, _]) else {
    @failure.reject("invalid-pdf", "Invalid line annotation coordinates")
  }
  let width = drawing_annotation_border(document, object)
  guard width >= 0 && width <= 100 else {
    @failure.reject("invalid-pdf", "Invalid annotation border width")
  }
  let (x, y, r, t) = rectangle(get(document, object, "Rect"))
  // Synthesized appearances include the stroke outside the producer's tight Rect.
  object = object.with_entry(
    pdf_name("Rect"),
    pdf_rectangle(x - width / 2, y - width / 2, r + width / 2, t + width / 2),
  )
  object.with_entry(
    pdf_name("AP"),
    dict([
      (
        "N",
        if width == 0 {
          appearance_stream(b"", r - x, t - y, dict([]))
        } else {
          drawing_annotation_stream(document, object)
        },
      ),
    ]),
  )
}

///|
pub(all) struct PdfDrawingAnnotation {
  kind : String
  placement : PdfPlacement
  points : Array[Double]
  color : String
  opacity : Double
  border : Double
  author : String
  text : String
  arrow : Bool
}

///|
pub fn PdfSession::add_drawing_annotation(
  self : PdfSession,
  revision : Int32,
  id : String,
  spec : PdfDrawingAnnotation,
  strokes~ : Array[Array[Double]] = [],
  signature~ : Bool = false,
  appearance? : PdfAnnotationAppearance,
) -> Json raise @failure.Failure {
  let tx = self.transaction(revision)
  let page = self.page(id)
  check_pdf_placement(spec.placement)
  check_pdf_text(spec.author)
  check_pdf_text(spec.text)
  guard ["Square", "Circle", "Line", "Ink", "FreeText"].contains(spec.kind) &&
    (!signature || spec.kind == "Ink") &&
    spec.placement.rotation == 0 &&
    spec.placement.x >= 0 &&
    spec.placement.y >= 0 &&
    spec.placement.x + spec.placement.width <= page.width &&
    spec.placement.y + spec.placement.height <= page.height &&
    spec.color.length() == 6 &&
    spec.color.iter().all(c => "0123456789abcdefABCDEF".contains(c.to_string())) &&
    spec.opacity >= 0 &&
    spec.opacity <= 1 &&
    spec.border >= 0 &&
    spec.border <= 100 else {
    @failure.reject(
      "invalid-operation", "Drawing annotation geometry or style is invalid",
    )
  }
  let catalog = resolve(
    self.document,
    @syntax.PdfIndirect(self.document.root()),
  )
  guard raw(catalog, "StructTreeRoot") == @syntax.PdfNull else {
    @failure.reject(
      "protected-content", "Tagged annotation structure is protected",
    )
  }
  pdf_bound(self.budget, () => {
    let inverse = page.matrix.inverse()
    let p = spec.placement
    let (x, y) = inverse.point(p.x, p.y)
    let (r, t) = inverse.point(p.x + p.width, p.y + p.height)
    let components = [0, 2, 4].map(i => @syntax.PdfReal(channel(spec.color, i)))
    let mut object = dict([
      ("Type", tag("Annot")),
      ("Subtype", tag(spec.kind)),
      ("Rect", pdf_rectangle(x.min(r), y.min(t), x.max(r), y.max(t))),
      ("C", @syntax.PdfArray(components)),
      ("CA", @syntax.PdfReal(spec.opacity)),
      ("BS", dict([("W", @syntax.PdfReal(spec.border)), ("S", tag("S"))])),
      ("Contents", pdf_string(spec.text)),
      ("T", pdf_string(spec.author)),
      ("P", @syntax.PdfIndirect(page.number)),
      ("F", @syntax.PdfInteger(4)),
      ("ODSignature", @syntax.PdfBoolean(signature)),
    ])
    if spec.kind == "Line" || spec.kind == "Ink" {
      let paths = if spec.kind == "Ink" && !strokes.is_empty() {
        strokes
      } else {
        [spec.points]
      }
      guard paths.length() <= InkStrokeCount else {
        @failure.reject("limit-exceeded", "Ink stroke count exceeds budget")
      }
      let output : Array[@syntax.PdfObject] = []
      let mut units = 0
      for path in paths {
        guard path.length() >= 4 &&
          path.length() % 2 == 0 &&
          path.length() <= AnnotationCoordinates - units &&
          (spec.kind != "Line" || path.length() == 4) else {
          @failure.reject(
            "invalid-operation", "Bounded line or ink coordinates are required",
          )
        }
        units += path.length()
        let points : Array[@syntax.PdfObject] = []
        for i = 0; i < path.length(); i = i + 2 {
          let px = path[i]
          let py = path[i + 1]
          guard px >= p.x &&
            px <= p.x + p.width &&
            py >= p.y &&
            py <= p.y + p.height else {
            @failure.reject(
              "invalid-position", "Annotation stroke must fit its rectangle",
            )
          }
          let (a, b) = inverse.point(px, py)
          points.append([@syntax.PdfReal(a), @syntax.PdfReal(b)])
        }
        output.push(@syntax.PdfArray(points))
      }
      object = if spec.kind == "Line" {
        object
        .with_entry(pdf_name("L"), output[0])
        .with_entry(
          pdf_name("LE"),
          @syntax.PdfArray([
            tag("None"),
            tag(if spec.arrow { "OpenArrow" } else { "None" }),
          ]),
        )
      } else {
        object.with_entry(pdf_name("InkList"), @syntax.PdfArray(output))
      }
    }
    let object = extended_annotation(self.document, object, appearance)
    let reference = tx.add(drawing_annotation_appearance(tx, object))
    let refs = annotation_refs(self.document, tx.object(page.number))
    guard refs.length() < PageAnnotationCount else {
      @failure.reject("limit-exceeded", "PDF annotations exceed budget")
    }
    tx.objects[page.number] = tx
      .object(page.number)
      .with_entry(pdf_name("Annots"), @syntax.PdfArray(refs + [reference]))
    tx.commit(self.current)
  })
}
