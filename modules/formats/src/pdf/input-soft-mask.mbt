///|
fn read_soft_mask(
  context : ContentContext,
  object : @syntax.PdfObject,
  resources : @syntax.PdfObject,
  state : GraphicsState,
) -> SoftMask? raise {
  let document = context.session.document
  if is_name(object, "None") {
    return None
  }
  let kind = get(document, object, "Type")
  let subtype = get(document, object, "S")
  let luminosity = is_name(subtype, "Luminosity")
  guard kind == @syntax.PdfNull || is_name(kind, "Mask") else {
    @failure.reject("invalid-pdf", "Invalid PDF soft mask type")
  }
  guard object is PdfDictionary(entries) &&
    entries.all(entry => {
      ["/Type", "/S", "/G", "/TR", "/BC"].contains(
        @utf8.decode_lossy(entry.0.bytes()),
      )
    }) &&
    (luminosity || is_name(subtype, "Alpha")) else {
    @failure.reject("unsupported-pdf", "Unsupported PDF soft mask")
  }
  let group = raw(object, "G")
  let form = resolve(document, group)
  guard group is PdfIndirect(_) && form is PdfStreamObject(_) else {
    @failure.reject("invalid-pdf", "PDF soft mask requires a Form stream")
  }
  let transfer = get(document, object, "TR")
  let transfer = if transfer == @syntax.PdfNull ||
    is_name(transfer, "Identity") ||
    is_name(transfer, "Default") {
    ""
  } else {
    let function = pdf_input_function(document, transfer, 1, 1)
    @pdfcore.sdk_decoded(512)
    let samples = StringBuilder()
    for byte in 0..<256 {
      let value = function.eval([byte.to_double() / 255])[0]
      samples.write_char(
        (value.max(0).min(1) * 255).round().to_int().to_char().unwrap(),
      )
    }
    samples.to_string()
  }
  let value = get(document, object, "BC")
  let backdrop = if luminosity || value != @syntax.PdfNull {
    let own = get(document, form, "Resources")
    let space = get(document, get(document, form, "Group"), "CS")
    let space = if space == @syntax.PdfNull {
      GrayColor
    } else {
      context.color_space(
        if own == @syntax.PdfNull {
          resources
        } else {
          own
        },
        space,
      )
    }
    if value == @syntax.PdfNull {
      space.color(Array::make(space.components(), 0))
    } else {
      guard value is PdfArray(values) else {
        @failure.reject("invalid-pdf", "Invalid PDF mask backdrop")
      }
      space.color(values.map(value => number(resolve(document, value))))
    }
  } else {
    ""
  }
  Some({
    group,
    resources,
    state: { ..state, softMask: None, },
    luminosity,
    backdrop: if luminosity {
      backdrop
    } else {
      ""
    },
    transfer,
  })
}

///|
fn ContentContext::soft_mask_commands(
  self : ContentContext,
  mask : SoftMask,
  depth : Int32,
) -> Array[@layout.DrawCommand] raise {
  let document = self.session.document
  guard mask.group is PdfIndirect(id) else {
    abort("Soft mask stream is indirect")
  }
  let key = "pdf-image-\{id}"
  guard !self.forms.contains(key) else {
    @failure.reject("invalid-pdf", "Cyclic PDF soft mask")
  }
  self.forms[key] = true
  defer self.forms.remove(key)
  let object = resolve(document, mask.group)
  guard is_name(get(document, object, "Subtype"), "Form") &&
    [@syntax.PdfNull, @syntax.PdfInteger(1)].contains(
      get(document, object, "FormType"),
    ) else {
    @failure.reject("invalid-pdf", "Invalid PDF soft mask Form")
  }
  let own = get(document, object, "Resources")
  let resources = if own == @syntax.PdfNull { mask.resources } else { own }
  guard transparency_group(self, object, resources, alpha=true) is Some(_) else {
    @failure.reject(
      "invalid-pdf", "PDF soft mask requires a transparency group",
    )
  }
  let state = {
    ..mask.state,
    matrix: mask.state.matrix.then(
      pdf_object_matrix(get(document, object, "Matrix")),
    ),
    style: { ..mask.state.style, fillAlpha: 1, strokeAlpha: 1, blend: Normal, },
    clips: 0,
  }
  let child : ContentContext = {
    ..self,
    extraction: None,
    sources: [],
    collectSource: false,
    commands: [],
    diagnostics: [],
    spans: [],
    chunks: [],
    units: 0,
    textComplete: true,
    displayComplete: true,
    marked: [],
    nesting: 0,
  }
  guard visible_form_bbox(
      self.page,
      get(document, object, "BBox"),
      state.matrix,
    )
    is Some((x, y, r, t)) else {
    return []
  }
  child.scope(
    @layout.ClipPath(
      path_in(
        [
          @layout.Move(x, y),
          @layout.Line(r, y),
          @layout.Line(r, t),
          @layout.Line(x, t),
          @layout.Close,
        ],
        state.matrix,
      ),
      false,
    ),
  )
  interpret(
    child,
    stream_bytes(document, mask.group),
    resources,
    "soft-mask:\{id}",
    state,
    depth + 1,
  )
  child.restore()
  guard child.displayComplete else {
    @failure.reject("unsupported-pdf", "PDF soft mask content is incomplete")
  }
  self.diagnostics.append(child.diagnostics)
  child.commands
}

///|
fn ContentContext::apply_mask(
  self : ContentContext,
  state : GraphicsState,
  start : Int32,
  depth : Int32,
) -> Unit raise {
  guard state.softMask is Some(mask) && self.commands.length() > start else {
    return
  }
  let mask_commands = self.soft_mask_commands(mask, depth)
  let commands = self.commands[start:].to_owned()
  input_layer_budget(mask_commands, 2)
  input_layer_budget(commands, 1)
  self.commands.truncate(start)
  self.commands.push(@layout.Style(state.style))
  self.commands.push(
    @layout.Mask(
      mask_commands,
      commands,
      luminosity=mask.luminosity,
      backdrop=mask.backdrop,
      transfer=mask.transfer,
    ),
  )
}
