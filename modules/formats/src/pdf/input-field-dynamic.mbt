///|
fn widget_normal(
  document : @pdflite.PdfDocument,
  widget : @syntax.PdfObject,
) -> @syntax.PdfObject raise @failure.Failure {
  get(document, get(document, widget, "AP"), "N")
}

///|
fn missing_button_export(
  document : @pdflite.PdfDocument,
  widget : @syntax.PdfObject,
  kind : String,
  value : @syntax.PdfObject,
) -> String raise @failure.Failure {
  let state = get(document, widget, "AS")
  if state is PdfNameObject(name) && !is_name(state, "Off") {
    return @utf8.decode_lossy(name.bytes())[1:].to_owned()
  }
  if kind == "checkbox" {
    if value is PdfNameObject(name) && !is_name(value, "Off") {
      return @utf8.decode_lossy(name.bytes())[1:].to_owned()
    }
    if value == @syntax.PdfNull || is_name(value, "Off") {
      return "Yes"
    }
  }
  ""
}

///|
fn dynamic_button_appearance(
  document : @pdflite.PdfDocument,
  field : FormField,
  widget : @syntax.PdfObject,
  on : Bool,
) -> @syntax.PdfObject raise {
  let (width, height, border, background, color) = widget_appearance_box(
    document, widget,
  )
  guard width > 0 && height > 0 && border < width.min(height) else {
    @failure.reject(
      "protected-content", "Button appearance geometry is unsupported",
    )
  }
  button_appearance_stream(
    width,
    height,
    on,
    field.kind == "radio",
    if color.is_empty() {
      "000000"
    } else {
      color
    },
    background,
    border,
  )
}

///|
fn PdfTransaction::set_button_appearance(
  self : PdfTransaction,
  field : FormField,
  number : Int32,
  state : String,
) -> Unit raise {
  let document = self.session.document
  let mut widget = self.object(number).with_entry(pdf_name("AS"), tag(state))
  if field.needAppearances && widget_normal(document, widget) == @syntax.PdfNull {
    guard field.exportStates.get(number) is Some(export_state) else {
      @failure.reject(
        "protected-content", "PDF button export state is unavailable",
      )
    }
    let off = self.add(
      dynamic_button_appearance(document, field, widget, false),
    )
    let on = self.add(dynamic_button_appearance(document, field, widget, true))
    let normal = dict([("Off", off), (export_state, on)])
    let ap = get(document, widget, "AP")
    let ap = if ap == @syntax.PdfNull { dict([]) } else { ap }
    widget = widget.with_entry(
      pdf_name("AP"),
      ap.with_entry(pdf_name("N"), normal),
    )
  }
  self.objects[number] = widget
}

///|
fn field_display_rows(
  field : FormField,
  text : String,
) -> Array[(String, Bool)] {
  if field.kind == "list" {
    let values = match field.value {
      Array(values) => values
      _ => []
    }
    let first = for index, option in field.options {
      if values.contains(Json(option.0)) {
        break index
      }
    } nobreak {
      0
    }
    return field.options[first:].map(option => {
      (option.1, values.contains(Json(option.0)))
    })
  }
  text
  .replace_all(old="\r\n", new="\n")
  .replace_all(old="\r", new="\n")
  .split("\n")
  .map(line => (line.to_owned(), false))
  .collect()
}

///|
fn field_width(
  font : SourceFont,
  state : @pdflite.PdfContentTextState,
  bytes : Bytes,
) -> Double raise {
  font.text_op(
    state,
    @geometry.transform_identity_matrix,
    @content.Op_Tj(bytes),
  ).text_state.text_matrix.e
}

///|
fn dynamic_variable_appearance(
  document : @pdflite.PdfDocument,
  field : FormField,
  widget : @syntax.PdfObject,
  page : SourcePage,
  text : String,
  probe : @layout.TextProbe,
  supplied : @layout.TextProbe,
  profile : Map[String, String],
  strict~ : Bool = false,
) -> @syntax.PdfObject raise {
  let (width, height, border, background, border_color) = widget_appearance_box(
    document, widget,
  )
  let pad = border + 2
  let inner_width = width - 2 * pad
  let inner_height = height - 2 * pad
  guard inner_width > 0 && inner_height > 0 && field.kind != "unsupported" else {
    @failure.reject(
      "protected-content", "PDF widget has no supported text area",
    )
  }
  let appearance = get(document, widget, "DA")
  let field = if appearance is PdfString(_) {
    let attributes = field.attributes.copy()
    attributes["DA"] = appearance
    { ..field, attributes, }
  } else {
    field
  }
  let (font_name, requested, color, alignment) = field_default_appearance(field)
  let resources = field_resources(document, page)
  let font = font_resource(
    document,
    resources,
    font_name,
    probe,
    supplied,
    profile,
    [],
  )
  guard !font.font.is_identity_v() &&
    !(font.cmap is Some({ vertical: true, .. })) else {
    @failure.reject(
      "protected-content", "Vertical widget default appearances are unsupported",
    )
  }
  let state = { ..@pdflite.pdf_content_initial_text_state(), font_size: 1, }
  let list = field.kind == "list"
  let rows = field_display_rows(field, text)
  let visible_rows = if list {
    rows[:((inner_height / 4).to_int() + 1).min(rows.length())].to_owned()
  } else {
    rows
  }
  let reverse = font.reverse_codes(visible_rows.map(row => row.0).join(""))
  let ops : Array[@content.PdfContentOp] = [@content.Op_q]
  if !background.is_empty() {
    ops.append([
      field_fill(background),
      @content.Op_re(0, 0, width, height),
      @content.Op_f,
    ])
  }
  if border > 0 && !border_color.is_empty() {
    ops.append([
      @content.Op_RG(
        channel(border_color, 0),
        channel(border_color, 2),
        channel(border_color, 4),
      ),
      @content.Op_w(border),
      @content.Op_re(border / 2, border / 2, width - border, height - border),
      @content.Op_S,
    ])
  }
  ops.append([
    @content.Op_re(pad, pad, inner_width, inner_height),
    @content.Op_W,
    @content.Op_n,
  ])
  let measured : Array[(Array[ReflowGlyph], Double, Bool)] = []
  for (line, selected) in visible_rows {
    let glyphs : Array[ReflowGlyph] = []
    let mut advance = 0.0
    for ch in line {
      guard reverse.get(ch) is Some(Some((code, bytes))) else {
        @failure.reject(
          "invalid-text", "PDF field value cannot be encoded in its default font",
        )
      }
      if font.index is Some(index) {
        ignore(font.source_glyph(probe, index, code))
      }
      let length = field_width(font, state, bytes)
      glyphs.push({ char: ch, bytes, advance: length, })
      advance += length
    }
    measured.push((glyphs, advance, selected))
  }
  let line_width = measured.fold(init=0.0, (acc, row) => acc.max(row.1))
  let wrap = field.multiline && !list
  let (ascent, descent) = font.font.content_extra_metrics()
  let ascent = if ascent > 0 { ascent / 1000 } else { 0.8 }
  let descent = if descent < 0 { -descent / 1000 } else { 0.2 }
  let em_height = ascent + descent
  let size = if requested > 0 {
    requested
  } else if list || wrap {
    12.0.min(inner_height / em_height)
  } else {
    (inner_height / em_height).min(
      if line_width > 0 {
        inner_width / line_width
      } else {
        12
      },
    )
  }
  guard size > 0.01 && size <= 14400 else {
    @failure.reject(
      "invalid-text", "PDF widget font size is outside the appearance budget",
    )
  }
  let row_height = size * em_height.max(1.2)
  let lines : Array[(Bytes, Bool)] = []
  for (glyphs, advance, selected) in measured {
    if list && lines.length().to_double() * row_height >= inner_height {
      break
    }
    if wrap && advance * size > inner_width {
      for bytes in source_wrapped_lines(glyphs, inner_width / size, TextUnits) {
        lines.push((bytes, selected))
      }
    } else {
      let encoded : Array[Byte] = []
      for glyph in glyphs {
        for byte in glyph.bytes {
          encoded.push(byte)
        }
      }
      lines.push((Bytes::from_array(encoded[:]), selected))
    }
  }
  if strict && !list {
    guard (lines.length() - 1).max(0).to_double() * row_height +
      em_height * size <=
      inner_height + 0.001 else {
      @failure.reject(
        "text-overflow", "PDF field value exceeds its original height",
      )
    }
  }
  for index, (bytes, selected) in lines {
    @pdfcore.sdk_check(1)
    let advance = field_width(font, state, bytes) * size
    guard !strict || list || advance <= inner_width + 0.001 else {
      @failure.reject(
        "text-overflow", "PDF field value exceeds its original width",
      )
    }
    let spare = (inner_width - advance).max(0)
    let x = pad +
      (if alignment == 2 {
        spare
      } else if alignment == 1 {
        spare / 2
      } else {
        0
      })
    let y = if list || wrap {
      height - pad - ascent * size - index.to_double() * row_height
    } else {
      pad + (inner_height - em_height * size) / 2 + descent * size
    }
    if selected {
      ops.append([
        field_fill("BDD7EE"),
        @content.Op_re(pad, y - descent * size, inner_width, row_height),
        @content.Op_f,
      ])
    }
    ops.append([
      field_fill(color),
      @content.Op_BT,
      @content.Op_Tf(font_name, size),
      @content.Op_Td(x, y),
      @content.Op_Tj(bytes),
      @content.Op_ET,
    ])
  }
  ops.push(@content.Op_Q)
  appearance_stream(
    @pdflite.pdf_content_bytes_of_ops(ops),
    width,
    height,
    resources,
  )
}

///|
fn field_fill(color : String) -> @content.PdfContentOp {
  @content.Op_rg(channel(color, 0), channel(color, 2), channel(color, 4))
}

///|
fn ContentContext::dynamic_widget(
  self : ContentContext,
  reference : @syntax.PdfObject,
  widget : @syntax.PdfObject,
  fields : Array[FormField],
) -> @syntax.PdfObject raise {
  guard reference is PdfIndirect(id) else { return @syntax.PdfNull }
  let document = self.session.document
  for field in fields {
    @pdfcore.sdk_check(field.widgets.length() + 1)
    guard field.needAppearances &&
      (field.reason.is_empty() || field.reason == "Read-only PDF field") &&
      field.widgets.any(item => item.0 == id) else {
      continue
    }
    if field.kind == "checkbox" || field.kind == "radio" {
      let on = (field.kind == "checkbox" && field.value is True) ||
        (
          field.kind == "radio" &&
          field.exportStates.get(id).map(value => Json(value)) ==
          Some(field.value)
        )
      return dynamic_button_appearance(document, field, widget, on)
    }
    let text = match field.value {
      String(text) => text
      _ => ""
    }
    let text = if field.kind == "choice" {
      for option in field.options {
        if option.0 == text {
          break option.1
        }
      } nobreak {
        ""
      }
    } else {
      text
    }
    return dynamic_variable_appearance(
      document,
      field,
      widget,
      self.page,
      text,
      self.probe,
      self.supplied,
      self.profile,
    )
  }
  @syntax.PdfNull
}
