///|
priv enum ShapeMask {
  Outer
  Inner(Double, Double)
  Soft
  SoftPicture(String, @layout.Border, @layout.Border)
}

///|
priv struct ShapeReflection {
  distance : Double
  direction : Double
  start : Double
  end : Double
  start_position : Double
  end_position : Double
}

///|
priv struct GraphicEffects {
  glow : OuterShadow?
  inner : OuterShadow?
  soft : OuterShadow?
  reflection : ShapeReflection?
}

///|
fn graphic_effect_node(
  list : Ref,
  name : String,
  keys : Array[String],
) -> Ref? raise @failure.Failure {
  let nodes = custom_geometry_children(list).filter(child => {
    child.node.name == name
  })
  guard nodes.length() <= 1 else {
    @failure.reject("unsupported-style", "Duplicate shape effect: " + name)
  }
  let node = nodes.get(0)
  if node is Some(node) {
    guard node.node.uri == drawing_uri &&
      node.node.text.trim().is_empty() &&
      node.node.attributes.all(a => a.uri.is_empty() && keys.contains(a.name)) &&
      !source_xml(node).contains("<!--") &&
      !source_xml(node).contains("<?") else {
      @failure.reject("unsupported-style", "Extended shape effect: " + name)
    }
  }
  node
}

///|
fn graphic_effect_length(
  source : Ref,
  name : String,
) -> Double raise @failure.Failure {
  number(source.node.attribute(name).unwrap_or("0"), 0, 1625600) / 12700
}

///|
fn graphic_effect_shadow(
  theme : Theme,
  source : Ref,
  radius : String,
  placeholder : Ref?,
  inner~ : Bool = false,
) -> OuterShadow? raise @failure.Failure {
  if inner {
    background_color_markup(source)
  }
  let (color, alpha) = color_rgba(theme, source, placeholder~)
  let blur = number(source.node.attribute(radius).unwrap_or("0"), 0, 2147483647) /
    12700
  let distance = if inner {
    number(source.node.attribute("dist").unwrap_or("0"), 0, 2147483647) / 12700
  } else {
    0.0
  }
  let angle = if inner {
    number(source.node.attribute("dir").unwrap_or("0"), 0, 21599999) / 60000
  } else {
    0.0
  }
  // Larger native effects stay in the source without allocating a raster mask.
  if blur > 128 || distance > 128 {
    return None
  }
  Some({
    color,
    alpha,
    blur,
    distance,
    direction: angle,
    rotate: true,
    alignment: "b",
    image: None,
  })
}

///|
fn graphic_reflection(source : Ref) -> ShapeReflection raise @failure.Failure {
  let node = source.node
  guard custom_geometry_children(source).is_empty() &&
    ["0", "100000"].contains(node.attribute("sx").unwrap_or("100000")) &&
    node.attribute("sy").unwrap_or("-100000") == "-100000" &&
    node.attribute("kx").unwrap_or("0") == "0" &&
    node.attribute("ky").unwrap_or("0") == "0" &&
    node.attribute("algn").unwrap_or("b") == "b" else {
    @failure.reject(
      "unsupported-style", "Reflection requires vertical mirroring along the lower edge",
    )
  }
  fn percent(
    name : String,
    fallback : String,
  ) -> Double raise @failure.Failure {
    number(node.attribute(name).unwrap_or(fallback), 0, 100000) / 100000
  }
  let start = percent("stPos", "0")
  let end = percent("endPos", "100000")
  guard start < end else {
    @failure.reject("unsupported-style", "Invalid reflection fade range")
  }
  {
    distance: graphic_effect_length(source, "dist"),
    direction: number(node.attribute("dir").unwrap_or("5400000"), 0, 21599999) /
    60000,
    start: percent("stA", "100000"),
    end: percent("endA", "0"),
    start_position: start,
    end_position: end,
  }
}

///|
fn read_graphic_effects(
  theme : Theme,
  chain : Array[Ref],
  properties : Array[Ref],
) -> GraphicEffects? raise @failure.Failure {
  let mut placeholder : Ref? = None
  let mut effects = None
  for item in properties {
    if graphic_effect_node(item, "effectLst", []) is Some(list) {
      effects = Some(list)
      break
    }
  }
  if effects is None &&
    style_reference(theme, chain, "effect") is Some((style, color)) {
    effects = graphic_effect_node(style, "effectLst", [])
    placeholder = Some(color)
  }
  guard effects is Some(list) else { return None }
  let glow = graphic_effect_node(list, "glow", ["rad"]).bind(item => {
    graphic_effect_shadow(theme, item, "rad", placeholder)
  })
  let inner = graphic_effect_node(list, "innerShdw", ["blurRad", "dist", "dir"]).bind(item => {
      graphic_effect_shadow(theme, item, "blurRad", placeholder, inner=true)
    },
  )
  let soft = graphic_effect_node(list, "softEdge", ["rad"]).map(item => {
    guard custom_geometry_children(item).is_empty() else {
      @failure.reject(
        "unsupported-style", "Extended shape soft edge is protected",
      )
    }
    {
      color: "",
      alpha: 1.0,
      blur: graphic_effect_length(item, "rad"),
      distance: 0.0,
      direction: 0.0,
      rotate: true,
      alignment: "b",
      image: None,
    }
  })
  let reflection = graphic_effect_node(list, "reflection", [
    "blurRad", "stA", "stPos", "endA", "endPos", "dist", "dir", "fadeDir", "sx",
    "sy", "kx", "ky", "algn", "rotWithShape",
  ]).map(graphic_reflection)
  if glow is None && inner is None && soft is None && reflection is None {
    None
  } else {
    Some({ glow, inner, soft, reflection, })
  }
}

///|
fn Object::with_effect_images(self : Object) -> Object raise @failure.Failure {
  let object = self.with_shadow_image()
  guard !object.geometry_missing &&
    object.geometry is Some(g) &&
    object.effects is Some(effects) &&
    !line_shape(object.preset) &&
    (object.kind == "shape" || object.kind == "image") else {
    return object
  }
  guard effects.glow is Some(_) ||
    effects.inner is Some(_) ||
    effects.soft is Some(_) else {
    return object
  }
  let path = object.shape_path(g)
  if path.is_empty() {
    return object
  }
  let alpha = if object.image is Some(_) {
    object.opacity
  } else {
    object.fill_alpha
  }
  let glow = effects.glow.map(effect => {
    make_shadow_image(effect, path, alpha, Outer)
  })
  let inner = effects.inner.map(effect => {
    guard object.has_fill() else { return effect }
    let angle = effect.direction * @math.PI / 180
    let mask = Inner(
      effect.distance * @math.cos(angle),
      effect.distance * @math.sin(angle),
    )
    make_shadow_image(effect, path, alpha, mask)
  })
  let soft = effects.soft.bind(effect => {
    if effect.blur > 0 &&
      object.can_soften_picture() &&
      object.image is Some(key) {
      let (bounds, _) = object.image_paint_frame(g)
      let placement = stretched_image(
        key,
        bounds.width,
        bounds.height,
        object.crop,
        object.insets,
        object.opacity,
      )
      let clip : @layout.Border = {
        x: bounds.x + bounds.width * object.insets[0],
        y: bounds.y + bounds.height * object.insets[1],
        width: bounds.width * (1 - object.insets[0] - object.insets[2]),
        height: bounds.height * (1 - object.insets[1] - object.insets[3]),
      }
      for command in placement {
        if command is @layout.Image(picture, opacity) {
          let frame : @layout.Border = {
            x: bounds.x + picture.x,
            y: bounds.y + picture.y,
            width: picture.width,
            height: picture.height,
          }
          break Some(
            make_shadow_image(
              { ..effect, color: "000000", },
              path,
              opacity,
              SoftPicture(key, frame, clip),
            ),
          )
        }
      } nobreak {
        Some(effect)
      }
    } else if effect.blur > 0 && object.can_soften_edges() {
      Some(
        make_shadow_image(
          { ..effect, color: object.fill, },
          path,
          object.fill_alpha,
          Soft,
        ),
      )
    } else {
      Some(effect)
    }
  })
  { ..object, effects: Some({ ..effects, glow, inner, soft, }), }
}

///|
fn GraphicEffects::masks(self : GraphicEffects) -> Array[OuterShadow] {
  [self.glow, self.inner, self.soft].filter_map(item => item)
}

///|
fn Object::paint_reflection(
  self : Object,
  g : Geometry,
  tile_sizes : Map[String, (Int32, Int32)],
  output : Array[@layout.PositionedPrimitive],
) -> Unit raise @failure.Failure {
  guard self.effects.bind(effects => effects.reflection) is Some(reflection) &&
    g.width > 0 &&
    g.height > 0 &&
    ["shape", "image"].contains(self.kind) &&
    !line_shape(self.preset) &&
    (self.has_fill() || self.image is Some(_)) else {
    return
  }
  let path = self.shape_path(g)
  guard !path.is_empty() && path.length() <= 512 else { return }
  let radians = reflection.direction * @math.PI / 180
  output.push(
    Transform({
      ..@layout.Matrix::identity(),
      d: -1,
      e: reflection.distance * @math.cos(radians),
      f: 2 * g.height + reflection.distance * @math.sin(radians),
    }),
  )
  output.push(ClipPath(path, false))
  let style = self.path_style()
  let image = if self.image is Some(_) {
    self
    .soft_picture_primitive(g)
    .map(command => [command])
    .unwrap_or_else(() => self.image_primitives(g, tile_sizes))
  } else {
    []
  }
  for strip in 0..<16 {
    let offset = (strip.to_double() + 0.5) / 16
    let fade = ((offset - reflection.start_position) /
    (reflection.end_position - reflection.start_position)).clamp(min=0, max=1)
    let alpha = reflection.start + fade * (reflection.end - reflection.start)
    if alpha == 0 {
      continue
    }
    output.push(
      Clip({
        x: 0,
        y: (15 - strip).to_double() * g.height / 16,
        width: g.width,
        height: g.height / 16,
      }),
    )
    if self.image is Some(_) {
      for command in image {
        if command is @layout.Image(placed, opacity) {
          output.push(Image(placed, opacity * alpha))
        } else {
          output.push(command)
        }
      }
    } else {
      let color = if self.fill.is_empty() {
        match self.gradient {
          Some(Linear(stops, _, _) | Radial(stops)) => stops[0].color
          _ => ""
        }
      } else {
        self.fill
      }
      output.push(
        Path(path, color, "", 0, {
          ..style,
          fillAlpha: style.fillAlpha * alpha,
        }),
      )
    }
    output.push(Restore)
  }
  output.append([Restore, Restore])
}
