///|
priv struct TextPaint {
  fill : BackgroundFill?
  fixed_gradient : Bool
  outline : (String, Double, Double)?
  glow : OuterShadow?
  inner : OuterShadow?
  soft : Double
  reflection : ShapeReflection?
}

///|
fn unpainted_text_outline(nodes : Array[Ref]) -> Bool {
  nodes.is_empty() ||
  (nodes is [{ node: { name: "noFill", uri, .. }, .. }] && uri == drawing_uri)
}

///|
fn read_text_outline(
  theme : Theme,
  line : Ref,
) -> (String, Double, Double)? raise @failure.Failure {
  let nodes = custom_geometry_children(line)
  let source = source_xml(line)
  guard line.node.text.trim().is_empty() &&
    !source.contains("<!--") &&
    !source.contains("<?") else {
    @failure.reject("unsupported-text", "Unsupported text effect: ln")
  }
  if unpainted_text_outline(nodes) {
    guard line.node.attributes.all(a => {
        !nodes.is_empty() && a.uri.is_empty() && a.name == "w"
      }) &&
      nodes.all(item => {
        item.node.attributes.is_empty() &&
        item.node.text.trim().is_empty() &&
        custom_geometry_children(item).is_empty()
      }) else {
      @failure.reject("unsupported-text", "Unsupported text effect: ln")
    }
    ignore(number(line.node.attribute("w").unwrap_or("0"), 0, 1625600))
    return None
  }
  guard line.node.attributes.all(a => {
      a.uri.is_empty() && ["w", "cap", "cmpd", "algn"].contains(a.name)
    }) &&
    nodes.all(item => {
      item.node.uri == drawing_uri &&
      ["solidFill", "prstDash", "miter", "round", "bevel"].contains(
        item.node.name,
      )
    }) &&
    line.child("solidFill", uri=drawing_uri) is Some(fill) else {
    @failure.reject("unsupported-text", "Unsupported text effect: ln")
  }
  let (color, alpha) = color_rgba(theme, fill)
  let width = number(line.node.attribute("w").unwrap_or("12700"), 0, 1625600) /
    12700
  if width == 0 || color.is_empty() || alpha == 0 {
    None
  } else {
    Some((color, width, alpha))
  }
}

///|
fn read_text_paint(
  theme : Theme,
  sources : Array[Ref],
  opc : @opc.Package,
  cache : SourceCache,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
) -> TextPaint? raise @failure.Failure {
  let mut fixed_gradient = false
  let fill = for source in sources {
    if paint_fill(source, check_fixed_gradient=false) is Some(node) {
      let fill : Ref = { tree: source.tree, node, }
      break match node.name {
        "noFill" => Some(BackgroundFill::Solid(""))
        "gradFill" => {
          fixed_gradient = !flag(node, "rotWithShape", default=true)
          Some(shape_gradient(fill, theme, None))
        }
        "blipFill" => {
          let (key, crop, opacity, tile, insets) = read_shape_image(
            opc, cache, fill, parts, media,
          )
          guard tile is None else {
            @failure.reject(
              "unsupported-text", "Tiled image text fills require support",
            )
          }
          Some(BackgroundFill::Picture(key, crop, opacity, None, insets))
        }
        _ => None
      }
    }
  } nobreak {
    None
  }
  let outline = children(sources, "ln")
    .get(0)
    .bind(item => read_text_outline(theme, item))
  let effects = children(sources, "effectLst").get(0)
  let glow = effects
    .bind(item => graphic_effect_node(item, "glow", ["rad"]))
    .bind(item => graphic_effect_shadow(theme, item, "rad", None))
  let inner = effects
    .bind(item => {
      graphic_effect_node(item, "innerShdw", ["blurRad", "dist", "dir"])
    })
    .bind(item => {
      graphic_effect_shadow(theme, item, "blurRad", None, inner=true)
    })
  let soft = effects
    .bind(item => graphic_effect_node(item, "softEdge", ["rad"]))
    .map(item => {
      guard custom_geometry_children(item).is_empty() else {
        @failure.reject(
          "unsupported-text", "Extended text soft edge is protected",
        )
      }
      graphic_effect_length(item, "rad")
    })
    .unwrap_or(0.0)
  let reflection = effects
    .bind(item => {
      graphic_effect_node(item, "reflection", [
        "blurRad", "stA", "stPos", "endA", "endPos", "dist", "dir", "fadeDir", "sx",
        "sy", "kx", "ky", "algn", "rotWithShape",
      ])
    })
    .map(graphic_reflection)
  if fill is None &&
    outline is None &&
    glow is None &&
    inner is None &&
    soft == 0 &&
    reflection is None {
    None
  } else {
    Some({ fill, fixed_gradient, outline, glow, inner, soft, reflection, })
  }
}

///|
fn mapped_paint_path(
  path : Array[@layout.PathSegment],
  matrix : @layout.Matrix,
) -> Array[@layout.PathSegment] {
  path.map(segment => {
    match segment {
      @layout.Move(x, y) => {
        let (x, y) = matrix.point(x, y)
        Move(x, y)
      }
      @layout.Line(x, y) => {
        let (x, y) = matrix.point(x, y)
        Line(x, y)
      }
      @layout.Cubic(a, b, c, d, x, y) => {
        let (a, b) = matrix.point(a, b)
        let (c, d) = matrix.point(c, d)
        let (x, y) = matrix.point(x, y)
        Cubic(a, b, c, d, x, y)
      }
      @layout.Close => Close
    }
  })
}

///|
fn text_glyph_path(
  probe : @layout.TextProbe,
  run : @layout.PositionedRun,
  glyphs : Array[@layout.Glyph],
) -> Array[@layout.PathSegment] raise @failure.Failure {
  let path : Array[@layout.PathSegment] = []
  for glyph in glyphs {
    if glyph.outline.is_empty() {
      continue
    }
    let segments = probe.source_glyph_path(glyph.font, glyph.id)
    guard segments.length() <= 4096 - path.length() else { return [] }
    path.append(
      mapped_paint_path(segments, {
        a: glyph.scale,
        b: 0,
        c: 0,
        d: -glyph.scale,
        e: run.x + glyph.x,
        f: run.baseline + glyph.y,
      }),
    )
  }
  path
}

///|
fn text_mask_paint(
  effect : OuterShadow,
  path : Array[@layout.PathSegment],
  output : Array[@layout.PositionedPrimitive],
) -> Unit {
  let angle = effect.direction * @math.PI / 180
  let dx = effect.distance * @math.cos(angle)
  let dy = effect.distance * @math.sin(angle)
  // Integrate five equal intervals of the triangle kernel, correcting the
  // spacing so the samples retain its variance.
  let offset = effect.blur / 6.72.sqrt()
  let taps = if offset == 0 {
    [(0.0, 1.0)]
  } else {
    [
      (-2 * offset, 0.08),
      (-offset, 0.24),
      (0.0, 0.36),
      (offset, 0.24),
      (2 * offset, 0.08),
    ]
  }
  for (x, x_weight) in taps {
    for (y, y_weight) in taps {
      let x = x + dx
      let y = y + dy
      let translated = x != 0 || y != 0
      if translated {
        output.push(Transform({ ..@layout.Matrix::identity(), e: x, f: y, }))
      }
      let alpha = 1.0 - @math.pow(1.0 - effect.alpha, x_weight * y_weight)
      output.push(
        Path(path, effect.color, "", 0, {
          ..@layout.PathStyle::solid(),
          fillAlpha: alpha,
        }),
      )
      if translated {
        output.push(Restore)
      }
    }
  }
}

///|
fn text_inner_shadow(
  effect : OuterShadow,
  path : Array[@layout.PathSegment],
  bounds : @layout.Border,
  output : Array[@layout.PositionedPrimitive],
) -> Unit {
  guard effect.alpha > 0 && path.length() <= 4091 else { return }
  let angle = effect.direction * @math.PI / 180
  let dx = effect.distance * @math.cos(angle)
  let dy = effect.distance * @math.sin(angle)
  let margin = effect.distance + effect.blur * 2 + 1
  let left = bounds.x - margin
  let top = bounds.y - margin
  let right = bounds.x + bounds.width + margin
  let bottom = bounds.y + bounds.height + margin
  let outside : Array[@layout.PathSegment] = [
    Move(left, top),
    Line(right, top),
    Line(right, bottom),
    Line(left, bottom),
    Close,
    ..path,
  ]
  let style = @layout.PathStyle::solid()
  output.push(ClipPath(path, false))
  output.push(Transform({ ..@layout.Matrix::identity(), e: dx, f: dy, }))
  if effect.blur > 0 {
    for layer = 4; layer >= 1; layer = layer - 1 {
      output.push(
        Path(path, "", effect.color, effect.blur * layer.to_double() / 2, {
          ..style,
          join: 1,
          strokeAlpha: effect.alpha / 6,
        }),
      )
    }
  }
  output.push(
    Path(outside, effect.color, "", 0, {
      ..style,
      evenOdd: true,
      fillAlpha: effect.alpha,
    }),
  )
  output.append([Restore, Restore])
}

///|
fn paint_text_outline_run(
  run : @layout.PositionedRun,
  glyphs : Array[@layout.Glyph],
  paint : TextPaint,
  probe : @layout.TextProbe,
  output : Array[@layout.PositionedPrimitive],
  matrix : @layout.Matrix,
) -> Bool raise @failure.Failure {
  let path = text_glyph_path(probe, run, glyphs)
  if path.is_empty() {
    return false
  }
  let bounds = shadow_bounds(path, 0)
  let style = @layout.PathStyle::solid()
  if paint.glow is Some(effect) && effect.alpha > 0 {
    text_mask_paint(effect, path, output)
  }
  if paint.reflection is Some(reflection) {
    let y = bounds.y + bounds.height
    let angle = reflection.direction * @math.PI / 180
    output.push(
      Transform({
        ..@layout.Matrix::identity(),
        d: -1,
        e: reflection.distance * @math.cos(angle),
        f: y * 2 + reflection.distance * @math.sin(angle),
      }),
    )
    for i in 0..<8 {
      let point = (i.to_double() + 0.5) / 8
      let fade = ((point - reflection.start_position) /
      (reflection.end_position - reflection.start_position)).clamp(min=0, max=1)
      let alpha = reflection.start + fade * (reflection.end - reflection.start)
      output.push(
        Clip({
          ..bounds,
          y: bounds.y + (7 - i).to_double() * bounds.height / 8,
          height: bounds.height / 8,
        }),
      )
      output.push(Path(path, run.color, "", 0, { ..style, fillAlpha: alpha, }))
      output.push(Restore)
    }
    output.push(Restore)
  }
  match paint.fill {
    Some(Solid(color)) if color.is_empty() => ()
    Some(Solid(color)) => output.push(Path(path, color, "", 0, style))
    Some(fill) => {
      output.push(ClipPath(path, false))
      output.push(
        Transform({ ..@layout.Matrix::identity(), e: bounds.x, f: bounds.y, }),
      )
      if fill is Picture(key, crop, opacity, _, insets) {
        output.append(
          stretched_image(
            key,
            bounds.width,
            bounds.height,
            crop,
            insets,
            opacity,
          ),
        )
      } else {
        output.append(
          fill.paint(
            bounds.width,
            bounds.height,
            world=if paint.fixed_gradient { Some(matrix) } else { None },
          ),
        )
      }
      output.append([Restore, Restore])
    }
    None if paint.soft > 0 => {
      let radius = paint.soft.min(bounds.height / 2)
      for layer = 4; layer >= 1; layer = layer - 1 {
        output.push(
          Path(path, "", run.color, radius * layer.to_double() / 2, {
            ..style,
            strokeAlpha: 0.12,
            join: 1,
          }),
        )
      }
      output.push(Path(path, run.color, "", 0, { ..style, fillAlpha: 0.85, }))
    }
    None => output.push(Text({ text: run.text, runs: [{ ..run, glyphs, }], }))
  }
  if paint.inner is Some(inner) && !(paint.fill is Some(Solid(""))) {
    text_inner_shadow(inner, path, bounds, output)
  }
  if paint.outline is Some((color, width, alpha)) {
    output.push(Path(path, "", color, width, { ..style, strokeAlpha: alpha, }))
  }
  true
}

///|
const TextEffectPathBudget : Int32 = 262144

///|
fn paint_text_effects(
  object : Object,
  line : @layout.Line,
  commands : Array[@layout.PositionedPrimitive],
  probe : @layout.TextProbe,
  budget : Int32,
  matrix : @layout.Matrix,
) -> (Array[@layout.PositionedPrimitive], Int32, Bool) raise @failure.Failure {
  guard line.vertical is None &&
    object.paragraphs.get(line.paragraph) is Some(paragraph) else {
    return (commands, 0, true)
  }
  let paints : Map[Int32, TextPaint] = Map([])
  for run in paragraph.runs {
    if run.paint is Some(paint) && run.source is Some(source) {
      paints[source.node.id] = paint
    }
  }
  guard !paints.is_empty() else { return (commands, 0, true) }
  let index = for i = commands.length() - 1; i >= 0; i = i - 1 {
    if commands[i] is @layout.Text(_) {
      break Some(i)
    }
  } nobreak {
    None
  }
  guard index is Some(index) &&
    commands[index] is @layout.Text(text) &&
    text.runs.length() == line.marker.length() + line.runs.length() else {
    return (commands, 0, true)
  }
  let output = commands[:index].to_owned()
  let used = Ref(0)
  let complete = Ref(true)
  for i, positioned in text.runs {
    if i < line.marker.length() {
      output.push(Text({ text: positioned.text, runs: [positioned], }))
      continue
    }
    let run = line.runs[i - line.marker.length()]
    let mut previous = -1
    let mut group : Array[@layout.Glyph] = []
    fn flush(
      glyphs : Array[@layout.Glyph],
      owner : Int32,
    ) -> Unit raise @failure.Failure {
      guard !glyphs.is_empty() else { return }
      let start = output.length()
      if paints
        .get(owner)
        .map(paint => {
          paint_text_outline_run(
            positioned, glyphs, paint, probe, output, matrix,
          )
        })
        .unwrap_or(false) {
        let work = output[start:]
          .iter()
          .fold(init=0, (work, command) => {
            match command {
              @layout.Path(path, _, _, _, _) | @layout.ClipPath(path, _) =>
                work + path.length()
              _ => work
            }
          })
        if work <= budget - used.val {
          used.val += work
          return
        }
        output.truncate(start)
        complete.val = false
      }
      output.push(
        Text({ text: positioned.text, runs: [{ ..positioned, glyphs, }], }),
      )
    }
    for glyph in positioned.glyphs {
      let owner = run.sources
        .iter()
        .find_first(source => {
          glyph.cluster >= source.offset &&
          glyph.cluster < source.offset + source.end - source.start
        })
        .map(source => source.node)
        .unwrap_or(-1)
      if owner != previous {
        flush(group, previous)
        group = []
        previous = owner
      }
      group.push(glyph)
    }
    flush(group, previous)
  }
  output.append(commands[index + 1:].to_owned())
  (output, used.val, complete.val)
}
