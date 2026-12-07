///|
fn interpret(
  context : ContentContext,
  bytes : Bytes,
  resources : @syntax.PdfObject,
  identity : String,
  initial : GraphicsState,
  depth : Int32,
  origin~ : PdfSourceOrigin? = None,
  type3~ : Bool = false,
  uncolored~ : Bool = false,
) -> Unit raise {
  guard depth < 32 else {
    @failure.reject("limit-exceeded", "PDF Form depth exceeds budget")
  }
  let document = context.session.document
  let (ops, ranges) = if context.collectSource && origin is Some(_) {
    @pdflite.pdf_parse_content_ops_with_ranges(bytes)
  } else {
    (@pdflite.pdf_parse_content_ops_from_view(bytes), None)
  }
  let glyph_uncolored = if type3 {
    guard ops.get(0) is Some(Op_d0(_, _) | Op_d1(_, _, _, _, _, _)) else {
      @failure.reject(
        "invalid-pdf", "Type 3 glyph requires an initial width operator",
      )
    }
    ops.get(0) is Some(Op_d1(_, _, _, _, _, _))
  } else {
    false
  }
  let uncolored = uncolored || glyph_uncolored
  let stack : Array[GraphicsState] = []
  let mut state = initial
  let path : Array[@layout.PathSegment] = []
  let mut point = (0.0, 0.0)
  let mut start = point
  let mut clip : Bool? = None
  let mut compatibility = 0
  let marked_start = context.marked.length()
  let source_start = context.sources.length()
  let mut textDepth = 0
  for op_index, op in ops {
    let location = source_location(origin, ranges, op_index, resources)
    if op is Op_BT {
      textDepth += 1
    }
    if op is Op_ET {
      textDepth -= 1
    }
    @pdfcore.sdk_check(1)
    if uncolored &&
      op
      is (Op_g(_)
      | Op_G(_)
      | Op_rg(_, _, _)
      | Op_RG(_, _, _)
      | Op_k(_, _, _, _)
      | Op_K(_, _, _, _)
      | Op_cs(_)
      | Op_CS(_)
      | Op_sc(_)
      | Op_SC(_)
      | Op_scn(_)
      | Op_SCN(_)
      | Op_scnName(_, _)
      | Op_SCNName(_, _)) {
      @failure.reject("invalid-pdf", "Uncolored PDF program cannot set a color")
    }
    guard context.commands.length() + context.spans.length() + path.length() <=
      1048576 else {
      @failure.reject("limit-exceeded", "PDF drawing payload exceeds budget")
    }
    match op {
      Op_d0(wx, wy) | Op_d1(wx, wy, _, _, _, _) => {
        guard type3 && op_index == 0 && wy == 0 else {
          @failure.reject("invalid-pdf", "Invalid Type 3 width operator")
        }
        ignore(number(@syntax.PdfReal(wx)))
        if op is Op_d1(_, _, x, y, r, t) {
          ignore(
            rectangle(
              @syntax.PdfArray([
                @syntax.PdfReal(x),
                @syntax.PdfReal(y),
                @syntax.PdfReal(r),
                @syntax.PdfReal(t),
              ]),
            ),
          )
        }
      }
      Op_q => {
        stack.push(state)
        context.scope(@layout.Transform(@layout.Matrix::identity()))
      }
      Op_Q => {
        guard stack.pop() is Some(saved) else {
          @failure.reject("invalid-pdf", "PDF graphics stack underflow")
        }
        for _ in 0..<(state.clips - saved.clips + 1) {
          context.restore()
        }
        state = saved
      }
      Op_cm(value) => {
        state = { ..state, matrix: state.matrix.then(matrix(value)), }
        ignore(state.matrix.inverse())
      }
      Op_m(x, y) => {
        point = state.matrix.point(x, y)
        start = point
        path.push(@layout.Move(point.0, point.1))
      }
      Op_l(x, y) => {
        point = state.matrix.point(x, y)
        path.push(@layout.Line(point.0, point.1))
      }
      Op_c(x1, y1, x2, y2, x, y) => {
        let p1 = state.matrix.point(x1, y1)
        let p2 = state.matrix.point(x2, y2)
        point = state.matrix.point(x, y)
        path.push(@layout.Cubic(p1.0, p1.1, p2.0, p2.1, point.0, point.1))
      }
      Op_v(x2, y2, x, y) => {
        let p2 = state.matrix.point(x2, y2)
        let p = state.matrix.point(x, y)
        path.push(@layout.Cubic(point.0, point.1, p2.0, p2.1, p.0, p.1))
        point = p
      }
      Op_y(x1, y1, x, y) => {
        let p1 = state.matrix.point(x1, y1)
        point = state.matrix.point(x, y)
        path.push(@layout.Cubic(p1.0, p1.1, point.0, point.1, point.0, point.1))
      }
      Op_h => {
        if !path.is_empty() && !(path.last() is Some(@layout.Close)) {
          path.push(@layout.Close)
        }
        point = start
      }
      Op_re(x, y, w, h) => {
        let points = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)].map(p => {
          state.matrix.point(p.0, p.1)
        })
        start = points[0]
        point = start
        path.push(@layout.Move(start.0, start.1))
        for p in points[1:] {
          path.push(@layout.Line(p.0, p.1))
        }
        path.push(@layout.Close)
      }
      Op_W => clip = Some(false)
      Op_Wstar => clip = Some(true)
      Op_n
      | Op_S
      | Op_s
      | Op_f
      | Op_F
      | Op_fstar
      | Op_B
      | Op_Bstar
      | Op_b
      | Op_bstar => {
        if op is (Op_s | Op_b | Op_bstar) &&
          !path.is_empty() &&
          !(path.last() is Some(@layout.Close)) {
          path.push(@layout.Close)
        }
        if context.visible() && !path.is_empty() && op != @content.Op_n {
          context.paint_path(path, state, op, initial.matrix, depth)
        }
        if clip is Some(even_odd) {
          context.scope(@layout.ClipPath(path.copy(), even_odd))
          state = { ..state, clips: state.clips + 1, }
        }
        clip = None
        path.clear()
      }
      Op_w(width) => state = { ..state, width, }
      Op_J(cap) => state = { ..state, style: { ..state.style, cap, }, }
      Op_j(join) => state = { ..state, style: { ..state.style, join, }, }
      Op_M(miter) => state = { ..state, style: { ..state.style, miter, }, }
      Op_d(dash, offset) =>
        state = {
          ..state,
          style: { ..state.style, dash, dashOffset: offset, },
        }
      Op_g(v) => {
        let space = context.color_space(resources, tag("DeviceGray"))
        state = {
          ..state,
          fill: space.color([v]),
          fillSpace: space,
          fillPattern: None,
        }
      }
      Op_G(v) => {
        let space = context.color_space(resources, tag("DeviceGray"))
        state = { ..state, stroke: space.color([v]), strokeSpace: space, }
      }
      Op_rg(r, g, b) => {
        let space = context.color_space(resources, tag("DeviceRGB"))
        state = {
          ..state,
          fill: space.color([r, g, b]),
          fillSpace: space,
          fillPattern: None,
        }
      }
      Op_RG(r, g, b) => {
        let space = context.color_space(resources, tag("DeviceRGB"))
        state = { ..state, stroke: space.color([r, g, b]), strokeSpace: space, }
      }
      Op_k(c, m, y, k) => {
        let space = context.color_space(resources, tag("DeviceCMYK"))
        state = {
          ..state,
          fill: space.color([c, m, y, k]),
          fillSpace: space,
          fillPattern: None,
        }
      }
      Op_K(c, m, y, k) => {
        let space = context.color_space(resources, tag("DeviceCMYK"))
        state = {
          ..state,
          stroke: space.color([c, m, y, k]),
          strokeSpace: space,
        }
      }
      Op_cs(name) => {
        let space = context.color_space(resources, @syntax.PdfNameObject(name))
        state = {
          ..state,
          fillSpace: space,
          fill: space.initial_color(),
          fillPattern: None,
        }
      }
      Op_CS(name) => {
        let space = context.color_space(resources, @syntax.PdfNameObject(name))
        state = { ..state, strokeSpace: space, stroke: space.initial_color(), }
      }
      Op_sc(values) | Op_scn(values) =>
        state = { ..state, fill: state.fillSpace.color(values), }
      Op_SC(values) | Op_SCN(values) =>
        state = { ..state, stroke: state.strokeSpace.color(values), }
      Op_scnName(name, values) => {
        let (pattern, color) = context.pattern_color(
          resources,
          name,
          state.fillSpace,
          values,
        )
        state = { ..state, fill: color, fillPattern: Some(pattern), }
      }
      Op_SCNName(name, values) => {
        let (_, color) = context.pattern_color(
          resources,
          name,
          state.strokeSpace,
          values,
        )
        state = { ..state, stroke: color, }
      }
      Op_gs(name) => state = ext_state(document, resources, name, state)
      Op_Tf(name, _) => {
        let fonts = get(document, resources, "Font")
        let value = raw(fonts, @utf8.decode_lossy(name.bytes())[1:].to_owned())
        let key = match value {
          PdfIndirect(id) => "\{id}"
          _ => identity + @utf8.decode_lossy(name.bytes())
        }
        let font = match context.fonts.get(key) {
          Some(font) => font
          None => {
            let font = font_resource(
              document,
              resources,
              name,
              context.probe,
              context.supplied,
              context.profile,
              context.diagnostics,
            )
            context.fonts[key] = font
            font
          }
        }
        state = {
          ..state,
          font: Some(font),
          text: state.text.content_apply_text_state_op(op),
        }
      }
      Op_Tj(_) | Op_TJ(_) | Op_quote(_) | Op_double_quote(_, _, _) => {
        let start = context.spans.length()
        let command_start = context.commands.length()
        let previous = state
        state = show_text(
          context,
          state,
          op,
          "\{identity}:\{op_index}",
          depth,
          resources,
          uncolored,
        )
        // Type 3 programs inherit the mask and apply it to their own painting operators.
        if !(previous.font
          is Some({ font: PdfFontSimple({ fonttype: PdfType3(_), .. }), .. })) {
          context.apply_mask(previous, command_start, depth)
        }
        if context.collectSource &&
          context.spans.length() > start &&
          !(origin is Some({ owned: true, .. })) &&
          !(location is Some({ owned: true, .. })) {
          guard context.sources.length() < 4096 else {
            @failure.reject(
              "limit-exceeded", "PDF editable objects exceed budget",
            )
          }
          let fontIndex = match previous.font {
            Some(font) => font.index
            None => None
          }
          let font = previous.font.map(font => font.family).unwrap_or("")
          context.sources.push({
            id: source_identity(
              context.page.id,
              context.session.revision,
              location,
              identity,
              op_index,
            ),
            kind: "text",
            location,
            reference: @syntax.PdfNull,
            matrix: previous.matrix,
            before: previous.text,
            after: state.text,
            spans: context.spans[start:].to_owned(),
            font,
            fontIndex,
            color: previous.fill,
            reason: if textDepth != 1 {
              "Text object boundaries are protected"
            } else if !context.marked.is_empty() {
              "Marked text requires synchronized replacement data"
            } else if previous.softMask is Some(_) {
              "Soft-masked source text requires explicit reconstruction"
            } else if previous.clips > 0 {
              "Clipped text requires explicit reconstruction"
            } else if previous.text.rendering_mode != 0 {
              "Invisible or non-fill PDF text is protected"
            } else if previous.font
              .map(font => font.font.is_identity_v())
              .unwrap_or(false) {
              "Vertical source text requires explicit reconstruction"
            } else if fontIndex is None {
              "An embeddable source font is required"
            } else {
              ""
            },
            op,
          })
        }
      }
      Op_BT
      | Op_ET
      | Op_Tc(_)
      | Op_Tw(_)
      | Op_Tz(_)
      | Op_TL(_)
      | Op_Tr(_)
      | Op_Ts(_)
      | Op_Td(_, _)
      | Op_TD(_, _)
      | Op_Tm(_)
      | Op_Tstar =>
        state = { ..state, text: state.text.content_apply_text_state_op(op), }
      Op_sh(name) => {
        guard !uncolored else {
          @failure.reject(
            "invalid-pdf", "Uncolored Type 3 glyph cannot use shading",
          )
        }
        if context.visible() {
          let command_start = context.commands.length()
          context.axial_shading(resources, name, state)
          context.apply_mask(state, command_start, depth)
        }
      }
      Op_Do(name) => {
        let xobjects = get(document, resources, "XObject")
        let reference = raw(
          xobjects,
          @utf8.decode_lossy(name.bytes())[1:].to_owned(),
        )
        let key = match reference {
          PdfIndirect(id) => "pdf-image-\{id}"
          _ => identity + @utf8.decode_lossy(name.bytes())
        }
        let object = resolve(document, reference)
        if !context.visible() || !context.optional_visible(raw(object, "OC")) {
          continue
        }
        let command_start = context.commands.length()
        if is_name(raw(object, "Subtype"), "Image") {
          guard !uncolored ||
            raw(object, "ImageMask") == @syntax.PdfBoolean(true) else {
            @failure.reject(
              "invalid-pdf", "Uncolored PDF program requires an image mask",
            )
          }
          let available = try {
            add_image(context, object, key, resources)
            true
          } catch {
            @failure.Failure(
              code="unsupported-pdf"
              | "invalid-pdf"
              | "invalid-image"
              | "limit-exceeded",
              message~,
              ..
            ) => {
              context.displayComplete = false
              context.diagnostics.push(message)
              false
            }
            error => raise error
          }
          guard raw(object, "Interpolate") == @syntax.PdfNull ||
            raw(object, "Interpolate") is PdfBoolean(_) else {
            @failure.reject(
              "invalid-pdf", "Invalid PDF image interpolation flag",
            )
          }
          context.commands.push(@layout.Style(state.style))
          context.scope(
            @layout.Transform(
              state.matrix.then({ a: 1, b: 0, c: 0, d: -1, e: 0, f: 1, }),
            ),
          )
          if available {
            context.extracted_image(reference, key, state, depth)
          }
          context.commands.push(
            @layout.Image(
              {
                key,
                interpolate: Some(
                  raw(object, "Interpolate") == @syntax.PdfBoolean(true),
                ),
                x: 0,
                y: 0,
                width: 1,
                height: 1,
              },
              crop=None,
              preserve_pixels=false,
            ),
          )
          context.restore()
          if context.collectSource &&
            !(origin is Some({ owned: true, .. })) &&
            !(location is Some({ owned: true, .. })) {
            guard context.sources.length() < 4096 else {
              @failure.reject(
                "limit-exceeded", "PDF source objects exceed budget",
              )
            }
            context.sources.push({
              id: source_identity(
                context.page.id,
                context.session.revision,
                location,
                identity,
                op_index,
              ),
              kind: "image",
              location,
              reference,
              matrix: state.matrix,
              before: state.text,
              after: state.text,
              spans: [],
              font: "",
              fontIndex: None,
              color: "",
              reason: if state.softMask is Some(_) {
                "Soft-masked source images require explicit reconstruction"
              } else if state.clips > 0 {
                "Clipped source images require explicit reconstruction"
              } else {
                ""
              },
              op,
            })
          }
          context.apply_mask(state, command_start, depth)
        } else {
          guard is_name(raw(object, "Subtype"), "Form") &&
            !context.forms.contains(key) else {
            @failure.reject(
              "unsupported-pdf", "Unsupported or cyclic PDF XObject",
            )
          }
          let own_resources = get(document, object, "Resources")
          let form_resources = if own_resources == @syntax.PdfNull {
            resources
          } else {
            own_resources
          }
          let formBytes = stream_bytes(document, object)
          if formBytes.is_empty() &&
            is_name(
              get(document, get(document, object, "Group"), "S"),
              "Transparency",
            ) {
            continue
          }
          let group = transparency_group(context, object, form_resources)
          let nonneutral = group == Some(false) &&
            (
              state.style.fillAlpha != 1 ||
              state.style.strokeAlpha != 1 ||
              state.style.blend != Normal ||
              state.softMask is Some(_)
            )
          let form_matrix = pdf_object_matrix(get(document, object, "Matrix"))
          let form_state = {
            ..state,
            matrix: state.matrix.then(form_matrix),
            clips: 0,
            style: if group is Some(_) {
              { ..state.style, fillAlpha: 1, strokeAlpha: 1, blend: Normal, }
            } else {
              state.style
            },
            softMask: if group is Some(_) {
              None
            } else {
              state.softMask
            },
          }
          guard visible_form_bbox(
              context.page,
              get(document, object, "BBox"),
              form_state.matrix,
            )
            is Some((x, y, r, t)) else {
            continue
          }
          let bbox : Array[@layout.PathSegment] = [
            @layout.Move(x, y),
            @layout.Line(r, y),
            @layout.Line(r, t),
            @layout.Line(x, t),
            @layout.Close,
          ]
          context.scope(
            @layout.ClipPath(path_in(bbox, form_state.matrix), false),
          )
          context.forms[key] = true
          defer context.forms.remove(key)
          let taggedText = is_name(raw(object, "ODKind"), "Text")
          let taggedImage = is_name(raw(object, "ODKind"), "Image")
          let owned = origin is Some({ owned: true, .. }) ||
            location is Some({ owned: true, .. })
          let child = match reference {
            PdfIndirect(number) => number
            _ => 0
          }
          let sourceOrigin : PdfSourceOrigin = match location {
            Some(location) if child > 0 => {
              let path = location.path.copy()
              path.push({
                number: location.number,
                start: location.start,
                end: location.end,
                resources,
                child,
                clip: form_state.matrix,
              })
              {
                segments: [],
                number: child,
                rootIndex: location.rootIndex,
                path,
                owned: owned || taggedText || taggedImage,
              }
            }
            _ =>
              {
                segments: [],
                number: 0,
                rootIndex: 0,
                path: [],
                owned: owned || taggedText || taggedImage,
              }
          }
          let spanStart = context.spans.length()
          let collect = context.collectSource
          context.collectSource = collect && group is None
          errdefer {
            context.collectSource = collect
          }
          if context.extraction is Some(data) {
            data.formScopes.push(simple_image_form(formBytes))
          }
          defer (if context.extraction is Some(data) {
            ignore(data.formScopes.pop())
          })
          interpret(
            context,
            formBytes,
            form_resources,
            "\{identity}/do\{op_index}:\{key}",
            form_state,
            depth + 1,
            origin=Some(sourceOrigin),
            uncolored~,
          )
          context.collectSource = collect
          context.forms.remove(key)
          context.restore()
          if group == Some(true) || nonneutral {
            context.isolate_form(
              command_start,
              state,
              normal=nonneutral,
              box={ x, y, width: r - x, height: t - y, },
              matrix=form_state.matrix,
            )
          }
          if group is Some(_) {
            context.apply_mask(state, command_start, depth)
          }
          if context.collectSource &&
            group is None &&
            !owned &&
            (taggedText || taggedImage) {
            guard context.sources.length() < 4096 else {
              @failure.reject(
                "limit-exceeded", "PDF source objects exceed budget",
              )
            }
            let fontIndex = match
              get(
                document,
                if own_resources == @syntax.PdfNull {
                  resources
                } else {
                  own_resources
                },
                "Font",
              ) {
              PdfDictionary([(_, PdfIndirect(font))]) =>
                context.fonts
                .get(font.to_string())
                .map(font => font.index)
                .unwrap_or(None)
              _ => None
            }
            context.sources.push({
              id: source_identity(
                context.page.id,
                context.session.revision,
                location,
                identity,
                op_index,
              ),
              kind: if taggedText {
                "text-form"
              } else {
                "image-form"
              },
              location,
              reference,
              matrix: form_state.matrix,
              before: state.text,
              after: state.text,
              spans: context.spans[spanStart:].to_owned(),
              font: if taggedText {
                pdf_text_string(raw(object, "ODFont"))
              } else {
                ""
              },
              fontIndex,
              color: if taggedText {
                pdf_text_string(raw(object, "ODColor"))
              } else {
                ""
              },
              reason: if state.clips > 0 {
                "Clipped source objects require explicit reconstruction"
              } else {
                ""
              },
              op,
            })
          }
        }
      }
      Op_BMC(tag) => {
        guard tag != pdf_name("OC") else {
          @failure.reject(
            "invalid-pdf", "Optional content requires a property dictionary",
          )
        }
        context.begin_marked(true, None)
      }
      Op_BDC(tag, properties) => {
        let properties = if properties is PdfNameObject(name) {
          raw(
            get(document, resources, "Properties"),
            @utf8.decode_lossy(name.bytes())[1:].to_owned(),
          )
        } else {
          properties
        }
        guard tag != pdf_name("OC") || properties != @syntax.PdfNull else {
          @failure.reject("invalid-pdf", "Missing optional content property")
        }
        let visible = context.optional_visible(
          if tag == pdf_name("OC") {
            properties
          } else {
            raw(resolve(document, properties), "OC")
          },
        )
        let actual = get(document, properties, "ActualText")
        context.begin_marked(
          visible,
          if actual == @syntax.PdfNull {
            None
          } else {
            Some(pdf_text_string(actual))
          },
        )
      }
      Op_EMC => {
        guard context.marked.length() > marked_start else {
          @failure.reject("invalid-pdf", "PDF marked content stack underflow")
        }
        finish_marked(context)
      }
      Op_InlineImage(_, _, _) =>
        if context.visible() && !context.searchOnly {
          context.displayComplete = false
          if !context.diagnostics.contains("Unsupported PDF inline image") {
            context.diagnostics.push("Unsupported PDF inline image")
          }
        }
      Op_MP(_) | Op_DP(_, _) | Op_ri(_) | Op_i(_) => ()
      Op_BX => compatibility += 1
      Op_EX => {
        guard compatibility > 0 else {
          @failure.reject("invalid-pdf", "PDF compatibility stack underflow")
        }
        compatibility -= 1
      }
      Op_Unknown(_) if compatibility > 0 => ()
      _ =>
        @failure.reject("unsupported-pdf", "Unsupported PDF content operator")
    }
  }
  guard compatibility == 0 else {
    @failure.reject("invalid-pdf", "Unclosed PDF compatibility section")
  }
  let unclosed_marks = context.marked.length() > marked_start
  if !stack.is_empty() || unclosed_marks {
    guard context.extraction is None &&
      context.marked[marked_start:]
      .iter()
      .all(mark => mark.visible && mark.replacement is None) else {
      @failure.reject("invalid-pdf", "Unbalanced PDF content state")
    }
    for index in source_start..<context.sources.length() {
      let source = context.sources[index]
      if source.reason.is_empty() {
        context.sources[index] = {
          ..source,
          reason: "Source PDF content required state recovery",
        }
      }
    }
    if unclosed_marks {
      context.diagnostics.push("Recovered unclosed PDF marked content")
      context.marked.truncate(marked_start)
    }
    if !stack.is_empty() {
      context.diagnostics.push("Recovered unclosed PDF graphics state")
      while stack.pop() is Some(saved) {
        for _ in 0..<(state.clips - saved.clips + 1) {
          context.restore()
        }
        state = saved
      }
    }
  }
  for _ in initial.clips..<state.clips {
    context.restore()
  }
}

///|
fn pdf_object_matrix(
  object : @syntax.PdfObject,
) -> @layout.Matrix raise @failure.Failure {
  if object == @syntax.PdfNull {
    return @layout.Matrix::identity()
  }
  guard object is PdfArray([a, b, c, d, e, f]) else {
    @failure.reject("invalid-pdf", "Invalid PDF matrix")
  }
  let result : @layout.Matrix = {
    a: number(a),
    b: number(b),
    c: number(c),
    d: number(d),
    e: number(e),
    f: number(f),
  }
  ignore(result.inverse())
  result
}
