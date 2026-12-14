///|
fn paint_slide(
  slide : Slide,
  width : Double,
  height : Double,
  probe : @layout.TextProbe,
  profile : Map[String, String],
  tile_sizes : Map[String, (Int32, Int32)],
  parts~ : Array[(String, Array[@layout.PositionedPrimitive])]? = None,
  cache~ : PaintReuse? = None,
  missing_glyphs~ : Bool = false,
  render_approximations? : Set[String],
) -> (@layout.PositionedPage, Array[TextGeometry], Array[String]) raise @failure.Failure {
  let primitives : Array[@layout.PositionedPrimitive] = []
  if slide.background is Linear(stops, _, _) &&
    stops.any(stop => stop.opacity != 1) {
    primitives.push(Rectangle({ x: 0, y: 0, width, height, color: "ffffff", }))
  }
  primitives.append(slide.background.paint(width, height, tile_sizes~))
  if parts is Some(parts) {
    parts.push(("", primitives.copy()))
  } else {
    primitives.insert(0, SceneBoundary("background"))
  }
  let texts : Array[TextGeometry] = []
  let fonts = probe.font_info()
  let diagnostics = slide.diagnostics.copy()
  let mut units = 0
  let mut effect_units = 0
  let visible = slide.objects.filter(object => !object.hidden)
  if cache is Some(cache) {
    cache.next = Array::make(visible.length(), None)
  }
  for index, object in fit_diagram_text(visible, probe, profile) {
    if object.kind == "group" {
      continue
    }
    guard object.geometry is Some(geometry) else { continue }
    let start = primitives.length()
    let text_start = texts.length()
    let diagnostic_start = diagnostics.length()
    let initial_units = units
    let initial_effect_units = effect_units
    let mut complete_effects = true
    if cache is Some(cache) &&
      cache.previous.get(index) is Some(Some(fragment)) &&
      (
        (
          slide.reused_objects.get(object.source.node.id) is Some(old) &&
          physical_equal(old, fragment.object) &&
          physical_equal(old.geometry, object.geometry) &&
          old.diagnostic == object.diagnostic &&
          !managed_adjustments_changed(old, object) &&
          old.source.tree.part == object.source.tree.part
        ) ||
        fragment.matches(object, geometry)
      ) &&
      fragment.units <= 262144 - units &&
      fragment.effect_units <= TextEffectPathBudget - effect_units {
      primitives.append(fragment.primitives)
      texts.append(fragment.texts)
      diagnostics.append(fragment.diagnostics)
      if render_approximations is Some(messages) {
        for message in fragment.approximations {
          messages.insert(message)
        }
      }
      units += fragment.units
      effect_units += fragment.effect_units
      cache.next[index] = Some({ ..fragment, object, })
      cache.sources.push(fragment.primitives)
      cache.reused += 1
      continue
    }
    let table_preview = object.table_preview(
      geometry,
      probe,
      profile,
      missing_glyphs~,
    )
    let (object, geometry) = if table_preview is Some((table, bounds)) {
      ({ ..object, table: Some(table), geometry: Some(bounds), }, bounds)
    } else {
      (object, geometry)
    }
    if parts is None {
      let source = object.source.tree.part
      let key = if source == slide.tree.part {
        "object:" + object.id
      } else {
        "master:" + source + ":" + object.id
      }
      primitives.push(SceneBoundary(key))
    }
    primitives.push(Transform(geometry.matrix))
    let effects = object.effects
    object.paint_reflection(geometry, tile_sizes, primitives)
    if object.shadow_primitive(geometry) is Some(shadow) {
      primitives.push(shadow)
    }
    if effects.bind(e => e.glow).bind(effect => effect.primitive(geometry))
      is Some(glow) {
      primitives.push(glow)
    }
    if object.missing_drawable() {
      primitives.push(
        Rectangle({
          x: 0,
          y: 0,
          width: geometry.width,
          height: geometry.height,
          color: "eeeeee",
        }),
      )
      primitives.push(
        Stroke(
          { x: 0, y: 0, width: geometry.width, height: geometry.height, },
          "bb4444",
          1,
        ),
      )
    } else if object.chart is Some(chart) {
      let commands = chart.paint(
        geometry.width,
        geometry.height,
        probe,
        profile,
      )
      for command in commands {
        if command is @layout.Text(text) {
          units += text.runs.fold(init=0, (sum, run) => {
            sum + run.glyphs.length()
          })
        }
      }
      guard units <= 262144 else {
        @failure.reject("limit-exceeded", "Slide glyphs exceed budget")
      }
      primitives.append(commands)
    } else if object.table is Some(_) {
      let transforms = Map([])
      let (commands, lines, warnings, glyphs) = object.paint_table(
        probe,
        profile,
        transforms~,
        missing_glyphs~,
        render_approximations?,
      )
      primitives.append(commands)
      texts.push({
        object: object.id,
        matrix: geometry.matrix,
        lines,
        transforms,
        table_preview,
      })
      diagnostics.append(warnings)
      units += glyphs
      guard units <= 262144 else {
        @failure.reject("limit-exceeded", "Slide glyphs exceed budget")
      }
    } else {
      if object.projection is Some(scene) {
        primitives.push(Transform(scene.matrix(geometry)))
        object.paint_projection(geometry, scene, primitives, false)
      }
      if !object.polyline.is_empty() || curved_connector(object.preset) {
        primitives.push(
          Path(
            object.line_path(geometry),
            "",
            object.stroke,
            object.line_width,
            { ..object.path_style(), fillAlpha: 1, },
          ),
        )
        primitives.append(object.draw_line_ends(geometry))
      } else if object.metafile is Some(file) && !empty_image_crop(object.crop) {
        units += file.commands.fold(init=0, (sum, command) => {
          let work = match command {
            @layout.Vector(path, _, _, _, _, _) => path.length() * 3
            @layout.Label(text) => text.text.length()
            _ => 0
          }
          sum + work
        })
        guard units <= 262144 else {
          @failure.reject(
            "limit-exceeded", "Slide metafile drawing exceeds budget",
          )
        }
        primitives.append(
          positioned_picture_metafile(file, object, geometry, probe, profile),
        )
      } else if ["image", "ole"].contains(object.kind) &&
        object.image is Some(_) {
        let stroke = !object.stroke.is_empty() &&
          !(object.custom is Some({ stroke: false, .. }))
        let outline = if stroke || object.preset != "rect" {
          object.shape_path(geometry)
        } else {
          []
        }
        units += outline.length() * 3
        guard units <= 262144 else {
          @failure.reject(
            "limit-exceeded", "Slide geometry exceeds drawing budget",
          )
        }
        if object.preset == "rect" {
          primitives.push(
            Clip({ x: 0, y: 0, width: geometry.width, height: geometry.height, }),
          )
        } else {
          primitives.push(ClipPath(outline, false))
        }
        if !empty_image_crop(object.crop) {
          if object.soft_picture_primitive(geometry) is Some(soft) {
            primitives.push(soft)
          } else {
            primitives.append(object.image_primitives(geometry, tile_sizes))
          }
        }
        primitives.push(Restore)
        if stroke {
          primitives.push(
            Path(
              object.shape_path(geometry, stroke=true),
              "",
              object.stroke,
              object.line_width,
              object.path_style(),
            ),
          )
        }
      } else if effects
        .bind(e => e.soft)
        .bind(effect => effect.primitive(geometry))
        is Some(soft) {
        primitives.push(soft)
      } else if object.has_fill() || !object.stroke.is_empty() {
        let style = object.path_style()
        if object.custom is Some(custom) {
          let frame = custom.resolve(geometry.width, geometry.height)
          units += frame.paths.fold(init=0, (sum, path) => {
            sum + path.segments.length() * 3
          })
          guard units <= 262144 else {
            @failure.reject(
              "limit-exceeded", "Slide geometry exceeds drawing budget",
            )
          }
          object.paint_custom_paths(
            geometry,
            frame.paths,
            tile_sizes,
            primitives,
          )
        } else if curved_arrow_shape(object.preset) {
          let arrow = curved_arrow(
            object.preset,
            geometry.width,
            geometry.height,
            object.adjustments,
          )
          units += (
              arrow.main_path.length() +
              arrow.shade_path.length() +
              arrow.outline.length()
            ) *
            3
          guard units <= 262144 else {
            @failure.reject(
              "limit-exceeded", "Slide geometry exceeds drawing budget",
            )
          }
          if object.has_fill() {
            object.paint_shape_path(
              geometry,
              arrow.main_path,
              tile_sizes,
              primitives,
              style,
              fill=true,
              stroke="",
            )
            object.paint_shape_path(
              geometry,
              arrow.shade_path,
              tile_sizes,
              primitives,
              style,
              fill=true,
              stroke="",
              shade="darkenLess",
            )
          }
          if !object.stroke.is_empty() {
            primitives.push(
              Path(arrow.outline, "", object.stroke, object.line_width, style),
            )
          }
        } else {
          let path = object.shape_path(geometry)
          units += path.length() * 3
          guard units <= 262144 else {
            @failure.reject(
              "limit-exceeded", "Slide geometry exceeds drawing budget",
            )
          }
          let stroke = object.stroke
          let split_stroke = !stroke.is_empty() &&
            !bracket_defaults(object.preset).is_empty()
          object.paint_shape_path(
            geometry,
            path,
            tile_sizes,
            primitives,
            style,
            fill=object.has_fill(),
            stroke=if split_stroke { "" } else { stroke },
          )
          if split_stroke {
            let outline = object.shape_path(geometry, stroke=true)
            units += outline.length() * 3
            guard units <= 262144 else {
              @failure.reject(
                "limit-exceeded", "Slide geometry exceeds drawing budget",
              )
            }
            primitives.push(Path(outline, "", stroke, object.line_width, style))
          }
        }
        primitives.append(object.draw_line_ends(geometry))
      }
      if effects.bind(e => e.inner).bind(effect => effect.primitive(geometry))
        is Some(inner) {
        primitives.push(inner)
      }
      if object.projection is Some(scene) {
        object.paint_projection(geometry, scene, primitives, true)
        primitives.push(Restore)
      }
      let (lines, _, diagnostic, rotation) = fit_text(
        object,
        geometry,
        probe,
        profile,
        missing_glyphs~,
      ) catch {
        @failure.Failure(code="layout-overflow", message~, ..) =>
          ([], 1.0, message, @layout.Matrix::identity())
        error => raise error
      }
      if missing_glyphs {
        report_missing_glyphs(
          object.id,
          lines,
          diagnostics,
          render_approximations,
        )
      }
      // Imported text may overflow its frame; report only geometry we could not build.
      if !diagnostic.is_empty() && lines.is_empty() {
        diagnostics.push(object.id + ":" + diagnostic)
        primitives.push(
          Stroke(
            { x: 0, y: 0, width: geometry.width, height: geometry.height, },
            "bb4444",
            1,
          ),
        )
      }
      let (_, frame, _) = object.text_plane(geometry)
      let text_matrix = geometry.matrix.then(rotation)
      texts.push({
        object: object.id,
        matrix: text_matrix,
        lines,
        transforms: Map([]),
        table_preview: None,
      })
      if !lines.is_empty() {
        let (clip_matrix, clip) = object.text_clip(geometry)
        let clipped = object.body.clipHorizontal || object.body.clipVertical
        if clipped {
          let inverse = geometry.matrix.then(clip_matrix).inverse()
          let corners = [
            (0.0, 0.0),
            (width, 0.0),
            (0.0, height),
            (width, height),
          ].map(p => inverse.point(p.0, p.1))
          let left = corners
            .iter()
            .map(p => p.0)
            .fold(init=corners[0].0, (a, b) => a.min(b))
          let top = corners
            .iter()
            .map(p => p.1)
            .fold(init=corners[0].1, (a, b) => a.min(b))
          let right = corners
            .iter()
            .map(p => p.0)
            .fold(init=corners[0].0, (a, b) => a.max(b))
          let bottom = corners
            .iter()
            .map(p => p.1)
            .fold(init=corners[0].1, (a, b) => a.max(b))
          primitives.push(Transform(clip_matrix))
          // An unclipped axis spans the whole slide, including transformed groups.
          primitives.push(
            Clip({
              x: if object.body.clipHorizontal {
                clip.x
              } else {
                left
              },
              y: if object.body.clipVertical {
                clip.y
              } else {
                top
              },
              width: if object.body.clipHorizontal {
                clip.width
              } else {
                right - left
              },
              height: if object.body.clipVertical {
                clip.height
              } else {
                bottom - top
              },
            }),
          )
          primitives.push(Transform(clip_matrix.inverse().then(rotation)))
        } else {
          primitives.push(Transform(rotation))
        }
        for line in presentation_bold_pens(lines) {
          if object.body.columns > 1 {
            primitives.push(
              Clip({
                x: line.areaX,
                y: 0,
                width: line.areaWidth,
                height: frame.height,
              }),
            )
          }
          // DrawingML overflow is controlled by the text frame rather than line spacing.
          let commands = presentation_line_primitives(
            { ..line, clip: false, },
            fonts,
            frame.width,
            probe,
          )
          for command in commands {
            if command is @layout.Text(text) {
              units += text.runs.fold(init=0, (sum, run) => {
                sum + run.glyphs.length()
              })
            }
          }
          let (paint, effects_work, complete) = paint_text_effects(
            object,
            line,
            commands,
            probe,
            TextEffectPathBudget - effect_units,
            text_matrix,
          )
          primitives.append(paint)
          effect_units += effects_work
          complete_effects = complete_effects && complete
          if object.body.columns > 1 {
            primitives.push(Restore)
          }
          guard units <= 262144 else {
            @failure.reject("limit-exceeded", "Slide glyphs exceed budget")
          }
        }
        primitives.push(Restore)
        if clipped {
          primitives.push(Restore)
          primitives.push(Restore)
        }
      }
    }
    primitives.push(Restore)
    if parts is Some(parts) {
      parts.push((object.id, primitives[start:].to_owned()))
    }
    if cache is Some(cache) && object.cacheable_paint() && complete_effects {
      let object_diagnostics = diagnostics[diagnostic_start:].to_owned()
      let fragment : PaintFragment = {
        object,
        primitives: primitives[start:].to_owned(),
        texts: texts[text_start:].to_owned(),
        diagnostics: object_diagnostics,
        approximations: if render_approximations is Some(messages) {
          object_diagnostics.filter(message => messages.contains(message))
        } else {
          []
        },
        units: units - initial_units,
        effect_units: effect_units - initial_effect_units,
      }
      cache.next[index] = Some(fragment)
      cache.sources.push(fragment.primitives)
    }
  }
  ({ width, height, primitives, }, texts, diagnostics)
}
