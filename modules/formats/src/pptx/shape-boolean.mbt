///|
fn Object::boolean_path(
  self : Object,
) -> Array[@layout.PathSegment] raise @failure.Failure {
  let g = self.geometry.unwrap()
  let matrix = self.source.parent_matrix().inverse().then(g.matrix)
  self
  .shape_path(g)
  .map(segment => {
    match segment {
      @layout.Move(x, y) => {
        let (x, y) = matrix.point(x, y)
        @layout.Move(x, y)
      }
      @layout.Line(x, y) => {
        let (x, y) = matrix.point(x, y)
        @layout.Line(x, y)
      }
      @layout.Cubic(a, b, c, d, x, y) => {
        let (a, b) = matrix.point(a, b)
        let (c, d) = matrix.point(c, d)
        let (x, y) = matrix.point(x, y)
        @layout.Cubic(a, b, c, d, x, y)
      }
      @layout.Close => @layout.Close
    }
  })
}

///|
fn boolean_shape_markup(
  first : Object,
  path : Array[@layout.PathSegment],
  identity : String?,
) -> String raise @failure.Failure {
  let mut left = 1.0e30
  let mut top = 1.0e30
  let mut right = -1.0e30
  let mut bottom = -1.0e30
  for segment in path {
    if segment is (@layout.Move(x, y) | @layout.Line(x, y)) {
      left = left.min(x)
      top = top.min(y)
      right = right.max(x)
      bottom = bottom.max(y)
    }
  }
  let x = (left * 12700).floor().to_int64()
  let y = (top * 12700).floor().to_int64()
  let w = ((right * 12700).ceil().to_int64() - x).max(1)
  let h = ((bottom * 12700).ceil().to_int64() - y).max(1)
  guard w <= 182880000L &&
    h <= 182880000L &&
    x.abs() <= 182880000L &&
    y.abs() <= 182880000L else {
    @failure.reject(
      "invalid-transform", "Shape boolean result exceeds the native coordinate range",
    )
  }
  let transform = "<a:xfrm xmlns:a=\"\{drawing_uri}\"><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{w}\" cy=\"\{h}\"/></a:xfrm>"
  let geometry = StringBuilder()
  geometry <+
    "<a:custGeom xmlns:a=\"\{drawing_uri}\"><a:rect l=\"l\" t=\"t\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"\{w}\" h=\"\{h}\">"
  for segment in path {
    match segment {
      @layout.Move(px, py) | @layout.Line(px, py) => {
        let tag = if segment is @layout.Move(_, _) { "moveTo" } else { "lnTo" }
        let px = (px * 12700).round().to_int64() - x
        let py = (py * 12700).round().to_int64() - y
        geometry <+ "<a:\{tag}><a:pt x=\"\{px}\" y=\"\{py}\"/></a:\{tag}>"
      }
      @layout.Close => geometry <+ "<a:close/>"
      @layout.Cubic(_, _, _, _, _, _) =>
        abort("Expected polygonal shape boolean output")
    }
  }
  geometry <+ "</a:path></a:pathLst></a:custGeom>"
  let properties = first.source.child("spPr", uri=presentation_uri).unwrap()
  let outline = properties.child(
    if first.preset == "custom" {
      "custGeom"
    } else {
      "prstGeom"
    },
  )
  let changes = [
    paint_child_change(
      properties,
      properties.child("xfrm").map(value => value.node),
      transform,
      ["prstGeom", "custGeom"],
    ),
    paint_child_change(
      properties,
      outline.map(value => value.node),
      geometry.to_string(),
      [],
    ),
  ]
  if identity is Some(id) {
    let nv = first.source.child("nvSpPr", uri=presentation_uri).unwrap()
    changes.push({
      node: first.source.node.id,
      offset: nv.node.start - first.source.node.start,
      length: nv.node.end - nv.node.start,
      xml: "<p:nvSpPr xmlns:p=\"\{presentation_uri}\"><p:cNvPr id=\"\{id}\" name=\"Fragment \{id}\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr>",
    })
    if first.source.child("txBody", uri=presentation_uri) is Some(text) {
      changes.push({
        node: first.source.node.id,
        offset: text.node.start - first.source.node.start,
        length: text.node.end - text.node.start,
        xml: "",
      })
    }
  }
  let (edited, _) = first.source.tree.document.edit_source(changes)
  first.source.tree.standalone_markup(edited, first.source.node.id)
}

///|
fn Session::merge_shapes(
  self : Session,
  operation : @layout.PathBoolean,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  let slide = self.current()
  let objects = self.transform_objects(action="delete")
  guard objects.length() >= 2 && objects.length() <= 32 else {
    @failure.reject(
      "invalid-operation", "Select 2 through 32 shapes in one group",
    )
  }
  let parent = slide.tree.nodes[objects[0].source.node.parent]
  let ids = Set([])
  for object in objects {
    let reason = self.appearance_reason(object)
    guard reason.is_empty() else {
      @failure.reject("protected-content", reason)
    }
    guard object.source.node.name == "sp" &&
      object.source.node.parent == parent.id &&
      object.source.tree.part == slide.tree.part &&
      object.diagnostic.is_empty() &&
      !line_shape(object.preset) &&
      !object.hidden &&
      !(object.custom is Some({ fill: false, .. })) &&
      placeholder_node(object.source) is None else {
      @failure.reject(
        "protected-content", "Shape merge requires editable closed shapes",
      )
    }
    let locks = object.source
      .child("nvSpPr", uri=presentation_uri)
      .bind(nv => nv.child("cNvSpPr", uri=presentation_uri))
      .bind(nv => nv.child("spLocks"))
    if locks is Some(locks) &&
      ["noChangeShapeType", "noMove", "noResize"].any(key => {
        flag(locks.node, key)
      }) {
      @failure.reject("protected-content", "Shape geometry is locked")
    }
    ids.insert(object.id.split("#").last().unwrap().to_owned())
  }
  for (_, value) in slide.tree.shape_references() {
    if ids.contains(source_identity(value)) {
      @failure.reject(
        "protected-content", "Remove shape references before merging",
      )
    }
  }
  let first = objects[0]
  let results = @layout.path_boolean(
    objects.map(object => object.boolean_path()),
    operation,
  )
  let selected : Array[String] = []
  let markup = StringBuilder()
  let reserved = if results.length() > 1 {
    self.reserved_object_identities()
  } else {
    Map([])
  }
  let mut next = self.object_sequence
  for i, path in results {
    let identity = if i == 0 {
      selected.push(first.id)
      None
    } else {
      while reserved.contains(next.to_string()) {
        next += 1
      }
      guard next <= 4294967295L else {
        @failure.reject("limit-exceeded", "Object identities exhausted")
      }
      let id = next.to_string()
      selected.push(slide.tree.part + "#" + id)
      next += 1
      Some(id)
    }
    markup.write_string(boolean_shape_markup(first, path, identity))
  }
  let changes : Array[@xml.SourceChange] = objects.map(object => {
    let node = object.source.node
    {
      node: parent.id,
      offset: node.start - parent.start,
      length: node.end - node.start,
      xml: if object.id == first.id {
        markup.to_string()
      } else {
        ""
      },
    }
  })
  guard !selected.is_empty() ||
    first.parent.is_empty() ||
    slide.objects.any(object => {
      object.parent == first.parent &&
      !objects.any(item => item.id == object.id)
    }) else {
    @failure.reject(
      "protected-content", "The operation would leave the group empty",
    )
  }
  let (candidate, edit) = self.prepare(slide, changes)
  for id in selected {
    let object = candidate.object(id)
    guard !object.missing_drawable() else {
      @failure.reject("unsupported-geometry", object.diagnostic)
    }
  }
  let selection = {
    ..self.selection,
    object: selected.get(0).unwrap_or(""),
    objects: selected,
    mode: "object",
    anchor: 0,
    focus: 0,
  }
  self.commit(candidate, edit, selection, probe~, profile~)
  self.object_sequence = next
  self.query()
}
