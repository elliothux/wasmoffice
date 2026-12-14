///|
#derive(Eq, Debug)
pub(all) enum BackgroundFill {
  Solid(String)
  Linear(Array[@layout.GradientStop], Double, Bool)
  Radial(Array[@layout.GradientStop])
  Picture(String, Array[Double], Double, ImageTile?, Array[Double])
}

///|
pub extend BackgroundFill with Eq::{equal, not_equal}

///|
pub extend BackgroundFill with Debug::{to_repr}

///|
pub extend BackgroundFill with ToJson::{to_json}

///|
pub impl ToJson for BackgroundFill with fn to_json(self) {
  match self {
    Picture(key, crop, opacity, tile, insets) =>
      {
        "kind": "image",
        "key": key,
        "crop": Json(crop),
        "insets": Json(insets),
        "opacity": opacity,
        "mode": if tile is Some(_) {
          "tile"
        } else {
          "stretch"
        },
      }
    Solid(color) => { "kind": "solid", "color": Json(color) }
    Linear(stops, angle, scaled) =>
      {
        "kind": "linear",
        "stops": stops,
        "angle": Json(angle),
        "scaled": Json(scaled),
      }
    Radial(stops) => { "kind": "radial", "stops": stops }
  }
}

///|
fn BackgroundFill::normalized(
  self : BackgroundFill,
) -> BackgroundFill raise @failure.Failure {
  let colors = match self {
    Picture(_, _, _, _, _) =>
      @failure.reject("invalid-operation", "Use the background image operation")
    Solid(color) => [color]
    Linear(stops, _, _) | Radial(stops) => stops.map(stop => stop.color)
  }
  guard colors.all(c => {
    c.length() == 6 && c.iter().all(c => c.is_ascii_hexdigit())
  }) else {
    @failure.reject(
      "invalid-operation", "Background colors require six hexadecimal digits",
    )
  }
  match self {
    Picture(_, _, _, _, _) => abort("Image background already rejected")
    Solid(color) => Solid(color.to_lower())
    Radial(stops) => {
      @layout.validate_gradient_stops(stops) catch {
        @failure.Failure(message~, ..) =>
          @failure.reject("invalid-operation", message)
      }
      Radial(
        stops.map(stop => {
          position: (stop.position * 100000).round() / 100000,
          color: stop.color.to_lower(),
          opacity: (stop.opacity * 100000).round() / 100000,
        }),
      )
    }
    Linear(stops, angle, scaled) => {
      @layout.validate_gradient_stops(stops) catch {
        @failure.Failure(message~, ..) =>
          @failure.reject("invalid-operation", message)
      }
      guard !angle.is_nan() && !angle.is_inf() && angle >= 0 && angle <= 360 else {
        @failure.reject(
          "invalid-operation", "Background angle must be 0..360 degrees",
        )
      }
      Linear(
        stops.map(stop => {
          position: (stop.position * 100000).round() / 100000,
          color: stop.color.to_lower(),
          opacity: (stop.opacity * 100000).round() / 100000,
        }),
        (angle * 60000).round() % 21600000 / 60000,
        scaled,
      )
    }
  }
}

///|
fn background_color_markup(reference : Ref) -> Unit raise @failure.Failure {
  let children = reference.tree.children.get(reference.node.id).unwrap_or([])
  guard children is [color] &&
    color.uri == drawing_uri &&
    (if color.name == "scrgbClr" {
      linear_rgb_markup(color)
    } else {
      ["srgbClr", "schemeClr", "sysClr", "prstClr"].contains(color.name) &&
      color.text.trim().is_empty() &&
      color.attribute("val") is Some(_) &&
      color.attributes.all(a => {
        a.uri.is_empty() &&
        (a.name == "val" || (color.name == "sysClr" && a.name == "lastClr"))
      })
    }) else {
    @failure.reject("unsupported-style", "Unsupported gradient color")
  }
  guard reference.tree.children
    .get(color.id)
    .unwrap_or([])
    .all(node => {
      node.uri == drawing_uri &&
      (if ["gamma", "invGamma"].contains(node.name) {
        node.attributes.is_empty()
      } else {
        [
          "tint", "shade", "lumMod", "lumOff", "hueOff", "hueMod", "satMod", "satOff",
          "alpha", "alphaMod", "alphaOff",
        ].contains(node.name) &&
        node.attributes.length() == 1 &&
        node.attribute("val") is Some(_)
      }) &&
      node.text.trim().is_empty() &&
      reference.tree.children.get(node.id).unwrap_or([]).is_empty()
    }) else {
    @failure.reject("unsupported-style", "Unsupported gradient color transform")
  }
}

///|
fn gradient_source(
  fill : Ref,
  report? : (String) -> Unit,
) -> (Array[(Ref, Double)], Double, Bool, Bool) raise @failure.Failure {
  guard fill.node.text.trim().is_empty() &&
    fill.node.attributes.all(a => {
      a.uri.is_empty() &&
      (
        (
          a.name == "rotWithShape" &&
          ["0", "1", "true", "false"].contains(a.value)
        ) ||
        (a.name == "flip" && a.value == "none")
      )
    }) &&
    !source_xml(fill).contains("<!--") &&
    !source_xml(fill).contains("<?") else {
    @failure.reject(
      "unsupported-style", "Unsupported gradient background markup",
    )
  }
  let children = fill.tree.children.get(fill.node.id).unwrap_or([])
  guard children is [stops, ..] &&
    stops.name == "gsLst" &&
    children.all(n => n.uri == drawing_uri && n.text.trim().is_empty()) else {
    @failure.reject(
      "unsupported-style", "Background requires supported gradient stops",
    )
  }
  let (direction, tile) = match children[1:] {
    [] => (None, None)
    [line] if ["lin", "path"].contains(line.name) => (Some(line), None)
    [tile] if tile.name == "tileRect" => (None, Some(tile))
    [line, tile] if ["lin", "path"].contains(line.name) &&
      tile.name == "tileRect" => (Some(line), Some(tile))
    _ =>
      @failure.reject(
        "unsupported-style", "Unsupported gradient background markup",
      )
  }
  let points = fill.tree.children.get(stops.id).unwrap_or([])
  guard stops.attributes.is_empty() &&
    points.length() >= 2 &&
    points.length() <= @layout.GradientStopCount &&
    points.all(n => {
      n.uri == drawing_uri &&
      n.name == "gs" &&
      n.text.trim().is_empty() &&
      n.attributes.length() == 1
    }) else {
    @failure.reject(
      "unsupported-style", "Gradient requires 2..32 supported stops",
    )
  }
  let positions : Array[(Ref, Double)] = []
  for point in points {
    let position = number(point.attribute("pos").unwrap_or(""), 0, 100000)
    guard position.floor() == position else {
      @failure.reject(
        "unsupported-style", "Gradient stop positions must use whole thousandths of a percent",
      )
    }
    let reference = { tree: fill.tree, node: point, }
    background_color_markup(reference)
    let offset = position / 100000
    let mut at = positions.length()
    // Most files are ordered. Keep equal-position colors in their source order.
    while at > 0 && positions[at - 1].1 > offset {
      at -= 1
    }
    positions.insert(at, (reference, offset))
  }
  let radial = direction is Some({ name: "path", .. })
  if direction is Some(line) && radial {
    let path = line.attribute("path").unwrap_or("")
    guard line.attributes.length() == 1 &&
      ["circle", "rect", "shape"].contains(path) else {
      @failure.reject("unsupported-style", "Unsupported gradient path")
    }
    let targets = fill.tree.children.get(line.id).unwrap_or([])
    let has_area = if targets is [target] && target.name == "fillToRect" {
      guard gradient_rectangle(fill.tree, target, 0, 100000)
        is [left, top, right, bottom] else {
        abort("Gradient rectangle has four sides")
      }
      let horizontal = left + right
      let vertical = top + bottom
      let point = horizontal == 100000 && vertical == 100000
      guard point || (horizontal < 100000 && vertical < 100000) else {
        @failure.reject("unsupported-style", "Radial gradients require a point")
      }
      !point
    } else if !targets.is_empty() {
      @failure.reject("unsupported-style", "Unsupported radial gradient target")
    } else {
      false
    }
    // ONLYOFFICE paints path gradients in the shape bounds.
    if path != "circle" || has_area {
      guard report is Some(report) else {
        @failure.reject(
          "protected-content",
          if path != "circle" {
            "Non-circular path gradients are protected"
          } else {
            "Native radial gradient targets are protected"
          },
        )
      }
      report("Path gradient uses centered circular interpolation")
    }
  } else if direction is Some(line) {
    guard fill.tree.children.get(line.id).unwrap_or([]).is_empty() &&
      line.attributes.all(a => {
        a.uri.is_empty() && ["ang", "scaled"].contains(a.name)
      }) &&
      [None, Some("0"), Some("1"), Some("true"), Some("false")].contains(
        line.attribute("scaled"),
      ) else {
      @failure.reject("unsupported-style", "Unsupported gradient angle markup")
    }
  }
  if tile is Some(tile) {
    let sides = gradient_rectangle(fill.tree, tile, -2147483648, 2147483647)
    guard (if radial {
      sides[0] + sides[2] < 100000 && sides[1] + sides[3] < 100000
    } else {
      sides.all(side => side == 0)
    }) else {
      @failure.reject(
        "unsupported-style", "Unsupported gradient tile rectangle",
      )
    }
  }
  if direction is Some(line) {
    (
      positions,
      number(line.attribute("ang").unwrap_or("0"), 0, 21599999) / 60000,
      flag(line, "scaled", default=true),
      radial,
    )
  } else {
    (positions, 0, false, false)
  }
}

///|
fn gradient_rectangle(
  tree : Tree,
  node : @xml.Node,
  low : Double,
  high : Double,
) -> Array[Double] raise @failure.Failure {
  guard node.uri == drawing_uri &&
    node.text.trim().is_empty() &&
    tree.children.get(node.id).unwrap_or([]).is_empty() &&
    node.attributes.all(a => {
      a.uri.is_empty() && ["l", "t", "r", "b"].contains(a.name)
    }) else {
    @failure.reject(
      "unsupported-style", "Unsupported gradient rectangle markup",
    )
  }
  ["l", "t", "r", "b"].map(side => {
    number(node.attribute(side).unwrap_or("0"), low, high)
  })
}

///|
fn read_background_fill(
  theme : Theme,
  properties : Ref,
  opc~ : @opc.Package,
  cache~ : SourceCache,
  parts~ : Map[String, @xml.Document],
  media~ : Map[String, Bytes],
  placeholder~ : Ref? = None,
  report~ : (String) -> Unit,
) -> BackgroundFill raise @failure.Failure {
  let image = if properties.node.name == "blipFill" {
    Some(properties)
  } else {
    properties.child("blipFill")
  }
  if image is Some(image) {
    if image.node.id != properties.node.id {
      background_image_properties(properties, image) catch {
        @failure.Failure(code="unsupported-style", message~, ..) =>
          report(message)
        error => raise error
      }
    }
    let (key, crop, opacity, tile, insets) = read_shape_image(
      opc,
      cache,
      image,
      parts,
      media,
      background=true,
      effects=(theme, report),
    )
    return Picture(key, crop, opacity, tile, insets)
  }
  if properties.node.name == "gradFill" {
    let (points, angle, scaled, radial) = gradient_source(properties, report~)
    let stops : Array[@layout.GradientStop] = points.map(point => {
      let (color, opacity) = color_rgba(theme, point.0, placeholder~)
      { position: point.1, color, opacity, }
    })
    return if radial { Radial(stops) } else { Linear(stops, angle, scaled) }
  }
  if properties.child("gradFill") is Some(fill) {
    guard properties.tree.children
      .get(properties.node.id)
      .unwrap_or([])
      .all(node => {
        node.id == fill.node.id ||
        (
          node.uri == drawing_uri &&
          node.name == "effectLst" &&
          node.attributes.is_empty() &&
          node.text.trim().is_empty() &&
          properties.tree.children.get(node.id).unwrap_or([]).is_empty()
        )
      }) else {
      @failure.reject("unsupported-style", "Ambiguous gradient background")
    }
    return read_background_fill(
      theme,
      fill,
      opc~,
      cache~,
      parts~,
      media~,
      placeholder~,
      report~,
    )
  }
  let rgba = if properties.node.name == "solidFill" {
    color_rgba(theme, properties, placeholder~)
  } else {
    fill_rgba(theme, [properties])
  }
  let value = color_over_white(rgba)
  if rgba.1 != 1 && !rgba.0.is_empty() {
    report("Transparent background color is approximated over white")
  }
  Solid(if value.is_empty() { "ffffff" } else { value })
}

///|
fn BackgroundFill::markup(self : BackgroundFill) -> String {
  match self {
    Picture(_, _, _, _, _) => abort("Image backgrounds require a relationship")
    Solid(color) => paint_markup(Some(color))
    Radial(stops) =>
      gradient_markup(
        stops, "<a:path path=\"circle\"><a:fillToRect l=\"50000\" t=\"50000\" r=\"50000\" b=\"50000\"/></a:path>",
      )
    Linear(stops, angle, scaled) =>
      gradient_markup(
        stops,
        "<a:lin ang=\"\{(angle*60000).round().to_int()}\" scaled=\"\{if scaled {"1"} else {"0"}}\"/>",
      )
  }
}

///|
fn gradient_markup(
  stops : Array[@layout.GradientStop],
  geometry : String,
) -> String {
  let markup = stops
    .map(stop => {
      let color = if stop.opacity == 1 {
        "<a:srgbClr val=\"\{stop.color}\"/>"
      } else {
        "<a:srgbClr val=\"\{stop.color}\"><a:alpha val=\"\{(stop.opacity*100000).round().to_int()}\"/></a:srgbClr>"
      }
      "<a:gs pos=\"\{(stop.position*100000).round().to_int()}\">\{color}</a:gs>"
    })
    .join("")
  "<a:gradFill xmlns:a=\"\{drawing_uri}\"><a:gsLst>\{markup}</a:gsLst>\{geometry}</a:gradFill>"
}

///|
fn BackgroundFill::paint(
  self : BackgroundFill,
  width : Double,
  height : Double,
  tile_sizes~ : Map[String, (Int32, Int32)] = Map([]),
  world~ : @layout.Matrix? = None,
) -> Array[@layout.PositionedPrimitive] {
  if self is Radial(stops) {
    return [RadialGradientRectangle({ x: 0, y: 0, width, height, }, stops)]
  }
  if self is Picture(key, crop, opacity, tile, insets) {
    let result : Array[@layout.PositionedPrimitive] = [
      Rectangle({ x: 0, y: 0, width, height, color: "ffffff", }),
      Clip({ x: 0, y: 0, width, height, }),
    ]
    if tile is Some(tile) {
      result.append(tile.paint(key, opacity, width, height, tile_sizes[key]))
    } else {
      result.append(stretched_image(key, width, height, crop, insets, opacity))
    }
    result.push(Restore)
    return result
  }
  guard self is Linear(stops, angle, scaled) else {
    guard self is Solid(color) else { abort("Invalid background") }
    return [Rectangle({ x: 0, y: 0, width, height, color, })]
  }
  let quadrant = (angle / 90).floor().to_int()
  let delta = angle - quadrant.to_double() * 90
  let half = @math.PI / 2
  let (frame_width, frame_height) = match world {
    Some(m) =>
      (
        m.a.abs() * width + m.c.abs() * height,
        m.b.abs() * width + m.d.abs() * height,
      )
    None => (width, height)
  }
  let radians = if scaled {
    let bend = if quadrant % 2 == 0 {
      @math.atan2(frame_width, frame_height)
    } else {
      @math.atan2(frame_height, frame_width)
    }
    quadrant.to_double() * half +
    (if delta <= 45 {
      bend * delta / 45
    } else {
      bend + (half - bend) * (delta - 45) / 45
    })
  } else {
    angle * @math.PI / 180
  }
  let radians = match world {
    Some(m) => {
      let x = @math.cos(radians)
      let y = @math.sin(radians)
      @math.atan2(m.c * x + m.d * y, m.a * x + m.b * y)
    }
    None => radians
  }
  let x = @math.cos(radians)
  let y = @math.sin(radians)
  let xs = [0.0, width * x, height * y, width * x + height * y]
  let ys = [0.0, -width * y, height * x, -width * y + height * x]
  let left = xs.fold(init=0.0, (a, b) => a.min(b))
  let top = ys.fold(init=0.0, (a, b) => a.min(b))
  [
    Transform({ a: x, b: y, c: -y, d: x, e: 0, f: 0, }),
    GradientRectangle(
      {
        x: left,
        y: top,
        width: xs.fold(init=0.0, (a, b) => a.max(b)) - left,
        height: ys.fold(init=0.0, (a, b) => a.max(b)) - top,
      },
      stops,
    ),
    Restore,
  ]
}
