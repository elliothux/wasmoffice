///|
fn positioned_alpha(
  states : Map[String, (String, @syntax.PdfObject)],
  fill : Double,
  stroke : Double,
) -> String {
  let key = "\{fill}:\{stroke}"
  let state = states
    .get(key)
    .unwrap_or_else(() => {
      let state = (
        "A\{states.length()}",
        dict([
          ("Type", tag("ExtGState")),
          ("ca", @syntax.PdfReal(fill)),
          ("CA", @syntax.PdfReal(stroke)),
        ]),
      )
      states[key] = state
      state
    })
  state.0
}

///|
fn positioned_path(
  path : Array[@layout.PathSegment],
  height : Double,
) -> Array[@content.PdfContentOp] {
  path.map(segment => {
    match segment {
      Move(x, y) => @content.Op_m(x, height - y)
      Line(x, y) => @content.Op_l(x, height - y)
      Cubic(x1, y1, x2, y2, x, y) =>
        @content.Op_c(x1, height - y1, x2, height - y2, x, height - y)
      Close => @content.Op_h
    }
  })
}

///|
pub(all) struct PdfTextGroup {
  page : Int32
  start : Int32
  end : Int32
  text : String
}

///|
fn actual_text(text : String) -> @content.PdfContentOp {
  @content.Op_BDC(
    name("Span"),
    dict([
      (
        "ActualText",
        @syntax.PdfString(
          utf16_bytes(
            text
            .replace_all(old="\u000b", new="")
            .replace_all(old="\u000c", new=""),
          ),
        ),
      ),
    ]),
  )
}

///|
/// Export the exact preview glyph positions. PDF has no text layout authority.
/// Image smoothing applies to both the RGB image and its alpha mask.
pub fn write(
  layout : @layout.PositionedDocument,
  probe : @layout.TextProbe,
  images : @layout.Images,
  output_limit : Int32,
  clean_fonts~ : Bool = false,
  text_groups~ : Array[PdfTextGroup] = [],
  image_smoothing~ : Bool = true,
  white_transparent_rgb~ : Bool = false,
  encoded_images? : Map[(String, Bool), PdfEncodedImage],
) -> Bytes raise @failure.Failure {
  guard !layout.pages.is_empty() &&
    output_limit > 0 &&
    output_limit <= @layout.ExportBytes else {
    @failure.reject(
      "invalid-budget", "Invalid PDF output budget or empty layout",
    )
  }
  let fonts = collect_fonts(layout)
  let sources : Map[Int32, Bytes] = Map([])
  for index, _ in fonts {
    sources[index] = probe.font_bytes(index)
  }
  try {
    let document = @pdflite.pdf_document_empty()
    document.set_version(1, 4)
    let resources : Array[(String, @syntax.PdfObject)] = []
    for index, subset in fonts {
      resources.push(
        (
          "F\{index}",
          @syntax.PdfIndirect(
            install_font(
              document,
              subset,
              sources[index],
              index,
              layout.fonts[index],
              clean_fonts~,
              probe~,
              subset.cids.map(cid => {
                probe.glyph_width(index, cid.glyph.reinterpret_as_uint())
              }),
            ),
          ),
        ),
      )
    }
    let pages : Array[@page.PdfPage] = []
    let installed_images : Map[(String, Bool), (String, @syntax.PdfObject)] = Map([],
    )
    let gradients : Map[String, (String, @syntax.PdfObject)] = Map([])
    let gradient_masks : Map[String, @syntax.PdfObject] = Map([])
    let patterns : Map[String, (String, @syntax.PdfObject)] = Map([])
    let mut content_bytes = 0
    for pageIndex, frame in layout.pages {
      let groups = text_groups.filter(group => group.page == pageIndex)
      let starts : Map[Int32, PdfTextGroup] = Map([])
      let ends : Map[Int32, Bool] = Map([])
      let mut lastEnd = 0
      for group in groups {
        guard group.start >= lastEnd &&
          group.end > group.start &&
          group.end <= frame.primitives.length() else {
          @failure.reject(
            "invalid-drawing", "PDF semantic text groups must be ordered disjoint primitive ranges",
          )
        }
        starts[group.start] = group
        ends[group.end] = true
        lastEnd = group.end
      }
      let mut grouped = false
      let ops : Array[@content.PdfContentOp] = []
      let image_objects : Array[(String, @syntax.PdfObject)] = []
      let shading_objects : Map[String, @syntax.PdfObject] = Map([])
      let alpha_states : Map[String, (String, @syntax.PdfObject)] = Map([])
      let pattern_objects : Map[String, @syntax.PdfObject] = Map([])
      let matrices : Array[@layout.Matrix] = []
      let mut world = @layout.Matrix::identity()
      let mut scopes = 0
      for primitiveIndex, primitive in frame.primitives {
        if ends.contains(primitiveIndex) {
          ops.push(@content.Op_EMC)
          grouped = false
        }
        if starts.get(primitiveIndex) is Some(group) {
          ops.push(actual_text(group.text))
          grouped = true
        }
        match primitive {
          PixelCenters | IntegerScreenGlyphs | SceneBoundary(_) => ()
          CachedDrawing(_, _) =>
            @failure.reject(
              "unsupported-drawing", "Screen drawing requires a vector source",
            )
          PatternRectangle(rect, period, mask, zero, one, ..) => {
            @layout.validate_pattern(rect, period, mask, zero, one)
            ignore(world.inverse())
            let key = Json([
                period,
                world.a,
                world.b,
                world.c,
                world.d,
                world.e,
                world.f,
                frame.height,
              ]).stringify() +
              zero +
              one +
              mask
              .iter()
              .map(byte => byte.to_int().to_string(radix=16).pad_start(2, '0'))
              .join("")
            let (id, object) = patterns
              .get(key)
              .unwrap_or_else(() => {
                guard patterns.length() < 4096 else {
                  @failure.reject("limit-exceeded", "PDF patterns exceed 4096")
                }
                let entry = (
                  "P\{patterns.length()}",
                  positioned_pattern(
                    document,
                    period,
                    mask,
                    zero,
                    one,
                    world,
                    frame.height,
                  ),
                )
                patterns[key] = entry
                entry
              })
            pattern_objects[id] = object
            ops.append([
              @content.Op_q,
              @content.Op_cs(name("Pattern")),
              @content.Op_scnName(name(id), []),
              @content.Op_re(
                rect.x,
                frame.height - rect.y - rect.height,
                rect.width,
                rect.height,
              ),
              @content.Op_f,
              @content.Op_Q,
            ])
          }
          GradientRectangle(rect, stops)
          | RadialGradientRectangle(rect, stops) => {
            @layout.validate_gradient(rect, stops)
            if rect.width == 0 || rect.height == 0 {
              continue
            }
            let radial = primitive is RadialGradientRectangle(_, _)
            let side = rect.width.max(rect.height)
            let area : @layout.Border = if radial {
              {
                x: rect.x + (rect.width - side) / 2,
                y: rect.y + (rect.height - side) / 2,
                width: side,
                height: side,
              }
            } else {
              rect
            }
            let inner = if radial {
              @layout.RADIAL_GRADIENT_INNER_RADIUS / side
            } else {
              0.0
            }
            let key = radial.to_string() +
              inner.to_string() +
              Json(stops).stringify()
            let entry = gradients
              .get(key)
              .unwrap_or_else(() => {
                guard gradients.length() < 4096 else {
                  @failure.reject("limit-exceeded", "PDF gradients exceed 4096")
                }
                let entry = (
                  "G\{gradients.length()}",
                  @syntax.PdfIndirect(
                    document.add_object(
                      gradient_shading(stops, inner~, radial~),
                    ),
                  ),
                )
                gradients[key] = entry
                entry
              })
            shading_objects[entry.0] = entry.1
            ops.push(@content.Op_q)
            ops.push(
              @content.Op_cm({
                a: area.width,
                b: 0,
                c: 0,
                d: area.height,
                e: area.x,
                f: frame.height - area.y - area.height,
              }),
            )
            ops.push(
              @content.Op_re(
                (rect.x - area.x) / area.width,
                (area.height - rect.y + area.y - rect.height) / area.height,
                rect.width / area.width,
                rect.height / area.height,
              ),
            )
            ops.push(@content.Op_W)
            ops.push(@content.Op_n)
            if stops.any(stop => stop.opacity != 1) {
              let mask = gradient_masks
                .get(key)
                .unwrap_or_else(() => {
                  let mask = gradient_mask(document, stops, inner~, radial~)
                  gradient_masks[key] = mask
                  mask
                })
              let state = "M" + entry.0
              alpha_states[state] = (state, mask)
              ops.push(@content.Op_gs(name(state)))
            }
            ops.push(@content.Op_sh(name(entry.0)))
            ops.push(@content.Op_Q)
          }
          Transform(matrix) => {
            matrices.push(world)
            world = world.then(matrix)
            ops.push(@content.Op_q)
            scopes += 1
            // Conjugate the top-left coordinate transform by the PDF page flip.
            ops.push(
              @content.Op_cm({
                a: matrix.a,
                b: -matrix.b,
                c: -matrix.c,
                d: matrix.d,
                e: matrix.c * frame.height + matrix.e,
                f: frame.height * (1 - matrix.d) - matrix.f,
              }),
            )
          }
          Clip(clip) | ImageFrame(clip) => {
            matrices.push(world)
            ops.push(@content.Op_q)
            scopes += 1
            ops.push(
              @content.Op_re(
                clip.x,
                frame.height - clip.y - clip.height,
                clip.width,
                clip.height,
              ),
            )
            ops.push(@content.Op_W)
            ops.push(@content.Op_n)
          }
          Restore => {
            guard scopes > 0 else {
              @failure.reject("invalid-drawing", "Unbalanced PDF scope")
            }
            scopes -= 1
            world = matrices.pop().unwrap()
            ops.push(@content.Op_Q)
          }
          ClipPath(path, even_odd) => {
            matrices.push(world)
            ops.push(@content.Op_q)
            scopes += 1
            ops.append(positioned_path(path, frame.height))
            ops.push(if even_odd { @content.Op_Wstar } else { @content.Op_W })
            ops.push(@content.Op_n)
          }
          Path(_, _, _, _, _) | TextRule(_, _, _) => {
            let (path, fill, stroke, width, pen) = match primitive {
              Path(path, fill, stroke, width, pen) =>
                (path, fill, stroke, width, pen)
              TextRule(path, color, width) =>
                (path, "", color, width, @layout.PathStyle::solid())
              _ => abort("Expected a positioned stroke path")
            }
            pen.validate()
            ops.push(@content.Op_q)
            if pen.fillAlpha != 1 || pen.strokeAlpha != 1 {
              ops.push(
                @content.Op_gs(
                  name(
                    positioned_alpha(
                      alpha_states,
                      pen.fillAlpha,
                      pen.strokeAlpha,
                    ),
                  ),
                ),
              )
            }
            ops.push(@content.Op_d(pen.dash, 0))
            ops.push(@content.Op_J(pen.cap))
            ops.push(@content.Op_j(pen.join))
            ops.push(@content.Op_M(pen.miter))
            if !fill.is_empty() {
              ops.push(
                @content.Op_rg(
                  channel(fill, 0),
                  channel(fill, 2),
                  channel(fill, 4),
                ),
              )
            }
            if !stroke.is_empty() {
              ops.push(
                @content.Op_RG(
                  channel(stroke, 0),
                  channel(stroke, 2),
                  channel(stroke, 4),
                ),
              )
              ops.push(@content.Op_w(width))
            }
            ops.append(positioned_path(path, frame.height))
            if !fill.is_empty() && !stroke.is_empty() {
              ops.push(
                if pen.evenOdd {
                  @content.Op_Bstar
                } else {
                  @content.Op_B
                },
              )
            } else if !fill.is_empty() {
              ops.push(
                if pen.evenOdd {
                  @content.Op_fstar
                } else {
                  @content.Op_f
                },
              )
            } else if !stroke.is_empty() {
              ops.push(@content.Op_S)
            } else {
              ops.push(@content.Op_n)
            }
            ops.push(@content.Op_Q)
          }
          Rectangle(fill) => {
            ops.push(
              @content.Op_rg(
                channel(fill.color, 0),
                channel(fill.color, 2),
                channel(fill.color, 4),
              ),
            )
            ops.push(
              @content.Op_re(
                fill.x,
                frame.height - fill.y - fill.height,
                fill.width,
                fill.height,
              ),
            )
            ops.push(@content.Op_f)
          }
          Stroke(rect, color, width)
          | FractionalScreenStroke(rect, color, width) => {
            ops.push(@content.Op_w(width))
            ops.push(
              @content.Op_RG(
                channel(color, 0),
                channel(color, 2),
                channel(color, 4),
              ),
            )
            ops.push(
              @content.Op_re(
                rect.x,
                frame.height - rect.y - rect.height,
                rect.width,
                rect.height,
              ),
            )
            ops.push(@content.Op_S)
          }
          Image(image, opacity) => {
            guard !opacity.is_nan() &&
              !opacity.is_inf() &&
              opacity >= 0 &&
              opacity <= 1 else {
              @failure.reject(
                "invalid-drawing", "Invalid positioned image opacity",
              )
            }
            let white = white_transparent_rgb && image.interpolate is None
            let key = (image.key, white)
            let entry = if installed_images.get(key) is Some(entry) {
              entry
            } else {
              let encoded = match encoded_images {
                Some(preencoded) if preencoded.get(key) is Some(item) => item
                _ =>
                  encode_image_for_pdf(
                    images.get(image.key),
                    output_limit,
                    white_transparent_rgb=white,
                  )
              }
              let id = "I\{installed_images.length()}"
              let common : Array[(String, @syntax.PdfObject)] = [
                ("Type", tag("XObject")),
                ("Subtype", tag("Image")),
                ("Width", @syntax.PdfInteger(encoded.width)),
                ("Height", @syntax.PdfInteger(encoded.height)),
                ("BitsPerComponent", @syntax.PdfInteger(8)),
                ("Interpolate", @syntax.PdfBoolean(image_smoothing)),
                ("Filter", tag("FlateDecode")),
              ]
              let rgb_fields : Array[(String, @syntax.PdfObject)] = common +
                [("ColorSpace", tag("DeviceRGB"))]
              if encoded.alpha_flate is Some(alpha_bytes) {
                let mask = document.add_object(
                  stream(
                    alpha_bytes,
                    common + [("ColorSpace", tag("DeviceGray"))],
                  ),
                )
                rgb_fields.push(("SMask", @syntax.PdfIndirect(mask)))
              }
              let object = document.add_object(
                stream(encoded.rgb_flate, rgb_fields),
              )
              let entry = (id, @syntax.PdfIndirect(object))
              installed_images[key] = entry
              entry
            }
            if !image_objects.iter().any(item => item.0 == entry.0) {
              image_objects.push(entry)
            }
            ops.push(@content.Op_q)
            if opacity != 1 {
              ops.push(
                @content.Op_gs(name(positioned_alpha(alpha_states, opacity, 1))),
              )
            }
            ops.push(
              @content.Op_cm({
                a: image.width,
                b: 0,
                c: 0,
                d: image.height,
                e: image.x,
                f: frame.height - image.y - image.height,
              }),
            )
            ops.push(@content.Op_Do(name(entry.0)))
            ops.push(@content.Op_Q)
          }
          Text(line) => {
            if line.text.is_empty() &&
              line.runs.all(run => run.glyphs.is_empty()) {
              continue
            }
            if !grouped {
              ops.push(actual_text(line.text))
            }
            for run in line.runs {
              let color = run.color
              ops.push(
                @content.Op_rg(
                  channel(color, 0),
                  channel(color, 2),
                  channel(color, 4),
                ),
              )
              for index, glyph in run.glyphs {
                guard !glyph.strokeWidth.is_nan() &&
                  !glyph.strokeWidth.is_inf() &&
                  glyph.strokeWidth >= 0 &&
                  (
                    glyph.strokeWidth <= 1024 ||
                    (glyph.scale > 0 && glyph.strokeWidth * glyph.scale <= 32)
                  ) else {
                  @failure.reject(
                    "invalid-drawing", "Invalid glyph outline stroke width",
                  )
                }
                let subset = fonts[glyph.font]
                let cid = subset.codes[cid_key(
                    glyph.id.reinterpret_as_int(),
                    glyph_text(run, index),
                  )]
                let invisible = glyph.outline.is_empty()
                if glyph.strokeWidth > 0 || invisible {
                  ops.push(@content.Op_q)
                }
                if glyph.strokeWidth > 0 {
                  ops.push(@content.Op_w(glyph.strokeWidth * glyph.scale))
                  ops.push(
                    @content.Op_RG(
                      channel(color, 0),
                      channel(color, 2),
                      channel(color, 4),
                    ),
                  )
                }
                ops.push(@content.Op_BT)
                if invisible {
                  ops.push(@content.Op_Tr(3))
                } else if glyph.strokeWidth > 0 {
                  ops.push(@content.Op_Tr(2))
                }
                ops.push(
                  @content.Op_Tf(
                    name("F\{glyph.font}"),
                    glyph.scale * layout.fonts[glyph.font].upem.to_double(),
                  ),
                )
                ops.push(
                  @content.Op_Tm({
                    a: 1,
                    b: 0,
                    c: 0,
                    d: 1,
                    e: run.x + glyph.x,
                    f: frame.height - run.baseline - glyph.y,
                  }),
                )
                ops.push(
                  @content.Op_Tj(
                    Bytes::from_array([
                      (cid >> 8).to_byte(),
                      (cid & 255).to_byte(),
                    ]),
                  ),
                )
                ops.push(@content.Op_ET)
                if glyph.strokeWidth > 0 || invisible {
                  ops.push(@content.Op_Q)
                }
              }
            }
            if !grouped {
              ops.push(@content.Op_EMC)
            }
          }
        }
      }
      if grouped {
        ops.push(@content.Op_EMC)
      }
      guard scopes == 0 else {
        @failure.reject("invalid-drawing", "Unclosed PDF scope")
      }
      let bytes = @pdflite.pdf_content_bytes_of_ops(ops)
      content_bytes += bytes.length()
      guard content_bytes <= output_limit else {
        @failure.reject("limit-exceeded", "PDF content exceeds output budget")
      }
      let page_resources = [
        ("Font", dict(resources)),
        ("XObject", dict(image_objects)),
      ]
      if !alpha_states.is_empty() {
        page_resources.push(
          ("ExtGState", dict(alpha_states.values().to_array())),
        )
      }
      if !shading_objects.is_empty() {
        page_resources.push(("Shading", dict(shading_objects.to_array())))
      }
      if !pattern_objects.is_empty() {
        page_resources.push(("Pattern", dict(pattern_objects.to_array())))
      }
      pages.push({
        content: [stream(bytes, [])],
        mediabox: @syntax.PdfArray([
          @syntax.PdfInteger(0),
          @syntax.PdfInteger(0),
          @syntax.PdfReal(frame.width),
          @syntax.PdfReal(frame.height),
        ]),
        resources: dict(page_resources),
        rotate: @page.Rotate0,
        rest: dict([]),
      })
    }
    ignore(document.add_root(document.add_pagetree(pages), []))
    install_links(document, layout, output_limit)
    // Preflight payload bytes; the final check includes xref and trailer overhead.
    let mut estimate = 0
    document.iter_objects((_, object) => {
      estimate += @pdflite.pdf_write_object(object).length()
      guard estimate <= output_limit else {
        @failure.reject("limit-exceeded", "PDF objects exceed output budget")
      }
    })
    let bytes = @pdflite.pdf_write_document(document)
    guard bytes.length() <= output_limit else {
      @failure.reject("limit-exceeded", "PDF output exceeds budget")
    }
    bytes
  } catch {
    @failure.Failure(..) as error => raise error
    error => @failure.reject("pdf-export-failed", error.to_string())
  }
}
