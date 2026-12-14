///|
fn custom_coordinate(
  text : String,
  guides : Map[String, Double],
  scale : Double?,
) -> Double raise @failure.Failure {
  let value = match (guides.get(text), scale) {
    (Some(value), scale) => value * scale.unwrap_or(1)
    (None, scale) =>
      @layout.drawingml_guide_value(text, guides) * scale.unwrap_or(1.0 / 36000)
  }
  let value = value * 36000 / 12700
  guard !value.is_nan() && value.abs() <= 1.0e9 else {
    @failure.reject("limit-exceeded", "Custom path coordinate exceeds budget")
  }
  value
}

///|
fn custom_path_segments(
  path : Ref,
  width : Double,
  height : Double,
  guides : Map[String, Double],
) -> Array[@layout.PathSegment] raise @failure.Failure {
  let scale = fn(key : String, dimension : Double) raise @failure.Failure {
    path.node
    .attribute(key)
    .map(text => {
      let extent = number(text, 0, 2147483647)
      if extent > 0 {
        Some(dimension * 12700 / 36000 / extent)
      } else {
        None
      }
    })
    .unwrap_or(None)
  }
  let sx = scale("w", width)
  let sy = scale("h", height)
  let point = fn(node : @xml.Node) raise @failure.Failure {
    (
      custom_coordinate(node.attribute("x").unwrap_or(""), guides, sx),
      custom_coordinate(node.attribute("y").unwrap_or(""), guides, sy),
    )
  }
  let commands = custom_geometry_children(path)
  guard commands.length() <= 4097 else {
    @failure.reject(
      "limit-exceeded", "Custom path command count exceeds budget",
    )
  }
  let result : Array[@layout.PathSegment] = []
  let mut current = (0.0, 0.0)
  let mut first = current
  for command in commands {
    let children = custom_geometry_children(command)
    match command.node.name {
      "moveTo" | "lnTo" => {
        current = point(children[0].node)
        if command.node.name == "moveTo" {
          first = current
          result.push(Move(current.0, current.1))
        } else {
          result.push(Line(current.0, current.1))
        }
      }
      "quadBezTo" => {
        let control = point(children[0].node)
        let end = point(children[1].node)
        result.push(
          Cubic(
            (current.0 + 2 * control.0) / 3,
            (current.1 + 2 * control.1) / 3,
            (end.0 + 2 * control.0) / 3,
            (end.1 + 2 * control.1) / 3,
            end.0,
            end.1,
          ),
        )
        current = end
      }
      "cubicBezTo" => {
        let a = point(children[0].node)
        let b = point(children[1].node)
        current = point(children[2].node)
        result.push(Cubic(a.0, a.1, b.0, b.1, current.0, current.1))
      }
      "arcTo" => {
        let attribute = key => command.node.attribute(key).unwrap_or("")
        let rx = custom_coordinate(attribute("wR"), guides, sx)
        let ry = custom_coordinate(attribute("hR"), guides, sy)
        let start = @layout.drawingml_guide_value(attribute("stAng"), guides)
        let sweep = @layout.drawingml_guide_value(attribute("swAng"), guides)
        guard start.abs() <= 2147483648 && sweep.abs() <= 21600000 else {
          @failure.reject("limit-exceeded", "Custom arc angle exceeds budget")
        }
        let arc = custom_arc(
          current,
          rx,
          ry,
          start,
          sweep,
          sx.unwrap_or(1),
          sy.unwrap_or(1),
        )
        result.append(arc)
        if arc.last() is Some(Cubic(_, _, _, _, x, y)) {
          current = (x, y)
        }
      }
      "close" => {
        result.push(Close)
        current = first
      }
      _ =>
        @failure.reject(
          "unsupported-geometry", "Unsupported custom path command",
        )
    }
    guard result.length() <= 4097 else {
      @failure.reject("limit-exceeded", "Expanded custom path exceeds budget")
    }
  }
  result
}
