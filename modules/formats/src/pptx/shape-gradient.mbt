///|
fn shape_gradient(
  fill : Ref,
  theme : Theme,
  placeholder : Ref?,
  report? : (String) -> Unit,
) -> BackgroundFill raise @failure.Failure {
  let (points, angle, scaled, radial) = gradient_source(fill, report?)
  guard !radial ||
    [None, Some("1"), Some("true")].contains(
      fill.node.attribute("rotWithShape"),
    ) else {
    @failure.reject(
      "unsupported-style", "Fixed-angle radial gradients are unsupported",
    )
  }
  let stops : Array[@layout.GradientStop] = points.map(point => {
    let (color, opacity) = color_rgba(theme, point.0, placeholder~)
    { position: point.1, color, opacity, }
  })
  if radial {
    Radial(stops)
  } else {
    Linear(stops, angle, scaled)
  }
}

///|
fn outline_gradient_color(
  fill : Ref,
  theme : Theme,
  placeholder : Ref?,
  lines : Array[Ref],
) -> String? raise @failure.Failure {
  let gradient = shape_gradient(fill, theme, placeholder, report=_ => ())
  let line = fill.tree.nodes[fill.node.parent]
  let fills = fill.tree.children
    .get(line.id)
    .unwrap_or([])
    .filter(node => {
      node.uri == drawing_uri &&
      ["noFill", "solidFill", "gradFill", "pattFill", "blipFill", "grpFill"].contains(
        node.name,
      )
    })
  guard fills is [_] &&
    [None, Some("sng")].contains(attribute(lines, "cmpd")) &&
    [None, Some("ctr")].contains(attribute(lines, "algn")) &&
    gradient is Linear(stops, _, _) &&
    stops.all(stop => stop.opacity == 1) else {
    return None
  }
  // ONLYOFFICE ShapeDrawer uses the first position-sorted stop as the pen color.
  Some(stops[0].color)
}

///|
fn Session::gradient_objects(
  self : Session,
  value : BackgroundFill,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let value = value.normalized()
  guard value is Linear(_, _, _) || value is Radial(_) else {
    @failure.reject(
      "invalid-operation", "Shape gradient requires gradient colors",
    )
  }
  guard self.selection.mode == "object" && !self.selection.objects.is_empty() else {
    @failure.reject(
      "invalid-operation", "Appearance editing requires selected objects",
    )
  }
  let changes = []
  for id in self.selection.objects {
    let object = self.current().object(id)
    let reason = self.paint_reason(object)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    let properties = object.source.child("spPr", uri=presentation_uri).unwrap()
    let child = paint_fill(properties)
    let use_background = flag(object.source.node, "useBgFill")
    if child is Some(node) &&
      node.name == "gradFill" &&
      object.gradient == Some(value) &&
      !use_background {
      continue
    }
    changes.push(
      paint_child_change(properties, child, value.markup(), [
        "ln", "effectLst", "effectDag", "scene3d", "sp3d", "extLst",
      ]),
    )
    if use_background {
      changes.push(attribute_change(object.source, "useBgFill", "0"))
    }
  }
  changes
}
