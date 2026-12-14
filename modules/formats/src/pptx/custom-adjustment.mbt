///|
fn Object::managed_adjustment_source(
  self : Object,
) -> Ref? raise @failure.Failure {
  self.source
  .child("spPr", uri=presentation_uri)
  .bind(properties => {
    properties.child(
      if self.preset == "custom" {
        "custGeom"
      } else {
        "prstGeom"
      },
    )
  })
}

///|
fn Object::managed_adjustment_handles(
  self : Object,
) -> Array[CustomHandle] raise @failure.Failure {
  guard self.geometry is Some(g) && self.custom is Some(custom) else {
    return []
  }
  custom.resolve(g.width, g.height).handles.filter(handle => {
    handle.first is Some(_) || handle.second is Some(_)
  })
}

///|
fn positioned_handle(
  source : Ref,
  guides : Map[String, Double],
) -> (Double, Double) raise @failure.Failure {
  let node = source.child("pos").unwrap().node
  (custom_position(node, "x", guides), custom_position(node, "y", guides))
}

///|
fn CustomGeometry::move_handle(
  self : CustomGeometry,
  g : Geometry,
  index : Int32,
  delta : (Double, Double),
) -> CustomGeometry raise @failure.Failure {
  let frame = self.resolve(g.width, g.height)
  let adjustable = frame.handles
    .mapi((i, handle) => (i, handle))
    .filter(pair => pair.1.first is Some(_) || pair.1.second is Some(_))
  guard adjustable.get(index) is Some((source_index, handle)) else {
    @failure.reject("invalid-transform", "Select a shape adjustment handle")
  }
  let source_handle = custom_geometry_children(
      self.source.child("ahLst").unwrap(),
    )[source_index]
  let axes : Array[CustomHandleAxis] = []
  if handle.first is Some(axis) {
    axes.push(axis)
  }
  if handle.second is Some(axis) && axes.all(other => other.guide != axis.guide) {
    axes.push(axis)
  }
  let target = (handle.x + delta.0, handle.y + delta.1)
  let values = self.overrides.copy()
  let updated = { ..self, overrides: values, cached: None, }
  let mut point = (handle.x, handle.y)
  for _ in 0..<12 {
    let (dx, dy) = (target.0 - point.0, target.1 - point.1)
    if dx * dx + dy * dy < 0.000001 {
      break
    }
    let derivatives = axes.map(axis => {
      let saved = values.get(axis.guide)
      let value = saved.unwrap_or(frame.adjustments[axis.guide])
      let step = (value.abs() * 0.0001).clamp(min=1, max=1000)
      let probe = if value + step <= axis.max {
        value + step
      } else {
        value - step
      }
      values[axis.guide] = probe
      let (guides, _) = updated.guides(g.width, g.height)
      let position = positioned_handle(source_handle, guides)
      if saved is Some(previous) {
        values[axis.guide] = previous
      } else {
        values.remove(axis.guide)
      }
      (
        (position.0 - point.0) / (probe - value),
        (position.1 - point.1) / (probe - value),
      )
    })
    let (ax, ay) = derivatives[0]
    let (bx, by) = derivatives.get(1).unwrap_or((0.0, 0.0))
    let det = ax * by - ay * bx
    let projection = fn(x : Double, y : Double) {
      let norm = x * x + y * y
      if norm > 1.0e-20 {
        (dx * x + dy * y) / norm
      } else {
        0.0
      }
    }
    let increments = if det.abs() > 1.0e-16 {
      [(dx * by - dy * bx) / det, (ax * dy - ay * dx) / det]
    } else {
      [projection(ax, ay), projection(bx, by)]
    }
    let mut changed = false
    for i, axis in axes {
      let value = values
        .get(axis.guide)
        .unwrap_or(frame.adjustments[axis.guide])
      let step = if handle.polar &&
        handle.second.map(axis => axis.guide) == Some(axis.guide) {
        increments[i].clamp(min=-5400000, max=5400000)
      } else {
        increments[i]
      }
      let min = axis.min.ceil().max(-2147483648)
      let max = axis.max.floor().min(2147483647)
      if min <= max {
        let next = (value + step).clamp(min~, max~).round()
        if next != value {
          values[axis.guide] = next
          changed = true
        }
      }
    }
    if !changed {
      break
    }
    let (guides, _) = updated.guides(g.width, g.height)
    point = positioned_handle(source_handle, guides)
  }
  updated
}

///|
fn Object::managed_adjustment_changes(
  self : Object,
  before : CustomGeometry,
  after : CustomGeometry,
) -> Array[@xml.SourceChange] raise @failure.Failure {
  let changes = []
  let added = StringBuilder()
  let geometry = self.managed_adjustment_source().unwrap()
  let list = geometry.child("avLst")
  for name, value in after.overrides {
    if before.overrides.get(name) == Some(value) {
      continue
    }
    let formula = "val \{value.to_int64()}"
    let guide = list.bind(list => {
      custom_geometry_children(list)
      .iter()
      .find_first(child => child.node.attribute("name") == Some(name))
    })
    if guide is Some(guide) {
      changes.push(attribute_change(guide, "fmla", formula))
    } else {
      let escaped = xml_attribute(name)
      added <+
        "<a:gd xmlns:a=\"\{drawing_uri}\" name=\"\{escaped}\" fmla=\"\{formula}\"/>"
    }
  }
  let markup = added.to_string()
  if !markup.is_empty() {
    if list is Some(list) {
      changes.push(insertion(list.node, markup))
    } else {
      changes.push(
        paint_child_change(
          geometry,
          None,
          "<a:avLst xmlns:a=\"\{drawing_uri}\">\{markup}</a:avLst>",
          ["gdLst", "ahLst", "cxnLst", "rect", "pathLst"],
        ),
      )
    }
  }
  changes
}
