///|
fn routed_connector(preset : String) -> Bool {
  preset.has_prefix("bentConnector") || curved_connector(preset)
}

///|
fn Object::connector_obstacle(self : Object, part : String) -> Bool {
  !self.hidden &&
  self.source.tree.part == part &&
  self.geometry is Some(_) &&
  ["sp", "pic", "graphicFrame"].contains(self.source.node.name) &&
  !line_shape(self.preset)
}

///|
fn Slide::connector_normal(
  self : Slide,
  end : ConnectorEnd,
  space : @layout.Matrix,
) -> (Double, Double)? raise @failure.Failure {
  guard self.find_object(end.target) is Some(object) &&
    object.geometry is Some(g) else {
    return None
  }
  let sites = object.local_connection_sites()
  guard sites.get(end.site) is Some((x, y)) else { return None }
  let angle = object.custom.bind(custom => {
    custom.resolve(g.width, g.height).site_angles
    .get(end.site)
    .map(angle => angle * @math.PI / 10800000)
  })
  let direction = match angle {
    Some(angle) => (@math.cos(angle), @math.sin(angle))
    None => (x - g.width / 2, y - g.height / 2)
  }
  let matrix = space.then(g.matrix)
  let dx = matrix.a * direction.0 + matrix.c * direction.1
  let dy = matrix.b * direction.0 + matrix.d * direction.1
  let length = (dx * dx + dy * dy).sqrt()
  if length > 0.000001 {
    Some((dx / length, dy / length))
  } else {
    None
  }
}

///|
fn route_normal_cost(
  points : Array[(Double, Double)],
  normal : (Double, Double)?,
  reverse : Bool,
) -> Double {
  guard normal is Some((nx, ny)) else { return 0 }
  let last = points.length() - 1
  let (x, y) = points[if reverse { last } else { 0 }]
  for i in 1..<=last {
    let (u, v) = points[if reverse { last - i } else { i }]
    let (dx, dy) = (u - x, v - y)
    let length = (dx * dx + dy * dy).sqrt()
    if length > 0.0001 {
      return (1.0 - (dx * nx + dy * ny) / length).clamp(min=0, max=2)
    }
  }
  0
}

///|
fn connector_box(
  g : Geometry,
  matrix : @layout.Matrix,
  padding : Double,
) -> @layout.Border {
  let corners = [
    matrix.point(0, 0),
    matrix.point(g.width, 0),
    matrix.point(0, g.height),
    matrix.point(g.width, g.height),
  ]
  let (x, y) = corners[0]
  let (left, top, right, bottom) = corners.fold(init=(x, y, x, y), (b, p) => {
    (b.0.min(p.0), b.1.min(p.1), b.2.max(p.0), b.3.max(p.1))
  })
  {
    x: left - padding,
    y: top - padding,
    width: right - left + 2 * padding,
    height: bottom - top + 2 * padding,
  }
}

///|
fn connector_crosses(
  a : (Double, Double),
  b : (Double, Double),
  box : @layout.Border,
) -> Bool {
  let mut first = 0.0
  let mut last = 1.0
  for
    (start, delta, lo, hi) in [
      (a.0, b.0 - a.0, box.x, box.x + box.width),
      (a.1, b.1 - a.1, box.y, box.y + box.height),
    ] {
    if delta.abs() < 0.0000001 {
      if start <= lo || start >= hi {
        return false
      }
    } else {
      let low = (lo - start) / delta
      let high = (hi - start) / delta
      first = first.max(low.min(high))
      last = last.min(low.max(high))
    }
  }
  first < last
}

///|
fn Object::connector_route_points(
  self : Object,
  g : Geometry,
) -> Array[(Double, Double)] {
  let points = self.line_points().map(p => (p.0 * g.width, p.1 * g.height))
  if !curved_connector(self.preset) {
    return points
  }
  let flattened = [points[0]]
  for i = 0; i + 3 < points.length(); i = i + 3 {
    for j in 1..<=12 {
      let t = j.to_double() / 12
      let u = 1.0 - t
      let a = u * u * u
      let b = 3.0 * u * u * t
      let c = 3.0 * u * t * t
      let d = t * t * t
      flattened.push(
        (
          a * points[i].0 +
          b * points[i + 1].0 +
          c * points[i + 2].0 +
          d * points[i + 3].0,
          a * points[i].1 +
          b * points[i + 1].1 +
          c * points[i + 2].1 +
          d * points[i + 3].1,
        ),
      )
    }
  }
  flattened
}

///|
fn connector_route_clear(
  points : Array[(Double, Double)],
  obstacles : Array[@layout.Border],
) -> Bool {
  for i in 1..<points.length() {
    if obstacles.any(box => connector_crosses(points[i - 1], points[i], box)) {
      return false
    }
  }
  true
}

///|
fn Slide::route_connector(
  self : Slide,
  object : Object,
  start : ConnectorEnd,
  end : ConnectorEnd,
) -> Object raise @failure.Failure {
  guard routed_connector(object.preset) &&
    object.geometry is Some(g) &&
    g.width >= 1 &&
    g.height >= 1 else {
    return object
  }
  let locks = object.source
    .child("nvCxnSpPr", uri=presentation_uri)
    .bind(nv => nv.child("cNvCxnSpPr", uri=presentation_uri))
    .bind(nv => nv.child("cxnSpLocks", uri=drawing_uri))
  if locks is Some(locks) &&
    ["noEditPoints", "noAdjustHandles", "noChangeShapeType"].any(name => {
      flag(locks.node, name)
    }) {
    return object
  }
  let space = g.matrix.inverse()
  let obstacles : Array[@layout.Border] = []
  for candidate in self.objects {
    if !candidate.connector_obstacle(object.source.tree.part) ||
      candidate.id == start.target ||
      candidate.id == end.target {
      continue
    }
    let frame = candidate.geometry.unwrap()
    let box = connector_box(
      frame,
      space.then(frame.matrix),
      4 + object.line_width / 2,
    )
    if box.x + box.width > 0 &&
      box.y + box.height > 0 &&
      box.x < g.width &&
      box.y < g.height {
      guard obstacles.length() < 32 else { return object }
      obstacles.push(box)
    }
  }
  if obstacles.is_empty() ||
    connector_route_clear(object.connector_route_points(g), obstacles) {
    return object
  }
  // Keep a valid OOXML preset and quantize candidates before checking clearance.
  let curved = curved_connector(object.preset)
  let start_normal = self.connector_normal(start, space)
  let end_normal = self.connector_normal(end, space)
  let scale = g.width + g.height
  let values = [0.5, 0.25, 0.75, 0.0, 1.0, 0.125, 0.875, 0.375, 0.625]
  let three = if curved { "curvedConnector3" } else { "bentConnector3" }
  let four = if curved { "curvedConnector4" } else { "bentConnector4" }
  let five = if curved { "curvedConnector5" } else { "bentConnector5" }
  let mut best = object
  let mut distance = 1.0e30
  fn route_score(points : Array[(Double, Double)]) -> Double {
    let length = for i = 1, sum = 0.0; i < points.length(); {
      let dx = points[i].0 - points[i - 1].0
      let dy = points[i].1 - points[i - 1].1
      continue i + 1, sum + (dx * dx + dy * dy).sqrt()
    } nobreak {
      sum
    }
    length +
    scale *
    (
      route_normal_cost(points, start_normal, false) +
      route_normal_cost(points, end_normal, true)
    )
  }
  let consider = fn(preset : String, adjustments : (Double, Double, Double)) {
    let route = {
      ..object,
      preset,
      adjustments,
      polyline: preset_polyline(preset, adjustments),
    }
    let points = route.connector_route_points(g)
    let score = route_score(points)
    if score + 0.0001 < distance && connector_route_clear(points, obstacles) {
      distance = score
      best = route
    }
  }
  if object.preset == three {
    for x in values {
      consider(three, (x, 0.5, 0.0))
    }
  } else if object.preset == four {
    for x in values {
      for y in values {
        consider(four, (x, y, 0.0))
      }
    }
  }
  // A three-segment route can add a bend if all its same-preset candidates collide.
  if object.preset == five || (object.preset == three && distance == 1.0e30) {
    for first in values {
      for last in values {
        if first <= last {
          for y in values {
            consider(five, (first, y, last))
          }
        }
      }
    }
  }
  best
}

///|
fn Object::connector_route_change(
  self : Object,
) -> @xml.SourceChange? raise @failure.Failure {
  guard self.source.child("spPr", uri=presentation_uri) is Some(properties) &&
    properties.child("prstGeom") is Some(original) else {
    return None
  }
  let previous = original.node.attribute("prst").unwrap_or("")
  let xml = source_xml(original)
  guard !xml.contains("<!--") &&
    !xml.contains("<?") &&
    original.node.text.trim().is_empty() &&
    original.node.attributes.all(a => a.uri.is_empty() && a.name == "prst") &&
    custom_geometry_children(original).length() <= 1 &&
    custom_geometry_children(original).all(list => {
      list.node.name == "avLst" &&
      list.node.uri == drawing_uri &&
      list.node.attributes.is_empty() &&
      list.node.text.trim().is_empty() &&
      custom_geometry_children(list).all(guide => {
        guide.node.name == "gd" &&
        guide.node.uri == drawing_uri &&
        guide.node.text.trim().is_empty() &&
        guide.node.attributes.all(a => {
          a.uri.is_empty() && ["name", "fmla"].contains(a.name)
        }) &&
        custom_geometry_children(guide).is_empty()
      })
    }) else {
    return None
  }
  let values = read_shape_adjustments(Some(original), previous) catch {
    _ => return None
  }
  if previous == self.preset && values == self.adjustments {
    return None
  }
  let (x, y, end) = self.adjustments
  let guides = if self.preset.has_suffix("5") { [x, y, end] } else { [x] }
  let markup = StringBuilder()
  markup <+
    "<a:prstGeom xmlns:a=\"\{drawing_uri}\" prst=\"\{self.preset}\"><a:avLst>"
  for i, value in guides {
    markup <+
      "<a:gd name=\"adj\{i + 1}\" fmla=\"val \{(value * 100000).round().to_int()}\"/>"
  }
  markup.write_string("</a:avLst></a:prstGeom>")
  Some(
    paint_child_change(properties, Some(original.node), markup.to_string(), []),
  )
}

///|
fn Slide::changed_connector_obstacles(self : Slide, before : Slide) -> Bool {
  for (current, previous) in [(self, before), (before, self)] {
    for object in current.objects {
      if !object.connector_obstacle(self.tree.part) {
        continue
      }
      let old = previous.find_object(object.id)
      if old
        .map(item => {
          !item.connector_obstacle(self.tree.part) ||
          item.geometry
          .map(g => connector_frame_changed(g, object.geometry.unwrap()))
          .unwrap_or(true)
        })
        .unwrap_or(true) {
        return true
      }
    }
  }
  false
}
