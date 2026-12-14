///|
fn diagram_template_geometry(
  frame : Geometry,
  item : DiagramPlacement,
) -> Geometry raise @failure.Failure {
  geometry_in_parent(
    frame.width * item.x,
    frame.height * item.y,
    frame.width * item.width,
    frame.height * item.height,
    0,
    false,
    false,
    frame.matrix,
  )
}

///|
fn diagram_template_links(
  items : Array[DiagramPlacement],
  kind : String,
) -> Array[(Int32, Int32)] {
  match kind {
    "hierarchy" => {
      let indices : Map[String, Int32] = Map([])
      for i, item in items {
        indices[item.node.key] = i
      }
      let result : Array[(Int32, Int32)] = []
      for i, item in items {
        if indices.get(item.parent) is Some(parent) {
          result.push((parent, i))
        }
      }
      result
    }
    "process" | "snake" | "steps" | "cycle" => {
      let count = items.length()
      let edges = if kind == "cycle" && count > 2 { count } else { count - 1 }
      [
        for i in 0..<edges => (i, (i + 1) % count)
      ]
    }
    _ => []
  }
}

///|
fn diagram_template_link(
  frame : Geometry,
  a : DiagramPlacement,
  b : DiagramPlacement,
) -> (ConnectorEnd, ConnectorEnd) {
  let dx = b.x + b.width / 2 - a.x - a.width / 2
  let dy = b.y + b.height / 2 - a.y - a.height / 2
  fn edge(item : DiagramPlacement, sign : Double) -> ConnectorEnd {
    let step = (if dx == 0 { 1.0e9 } else { item.width / (2 * dx.abs()) }).min(
      if dy == 0 {
        1.0e9
      } else {
        item.height / (2 * dy.abs())
      },
    )
    {
      x: (item.x + item.width / 2 + sign * step * dx) * frame.width,
      y: (item.y + item.height / 2 + sign * step * dy) * frame.height,
      target: "",
      site: 0,
    }
  }
  (edge(a, 1), edge(b, -1))
}

///|
fn diagram_template_node_markup(
  frame : Geometry,
  kind : String,
  item : DiagramPlacement,
  id : String,
  style : String,
) -> String raise @failure.Failure {
  let base = object_markup(
    id,
    diagram_template_preset(kind, item),
    frame.width * item.x,
    frame.height * item.y,
    frame.width * item.width,
    frame.height * item.height,
    "",
  )
  base
  .replace(
    old="<a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill>",
    new="<a:solidFill><a:schemeClr val=\"accent1\"/></a:solidFill>",
  )
  .replace(
    old="<a:ln w=\"12700\"><a:solidFill><a:srgbClr val=\"000000\"/></a:solidFill></a:ln>",
    new="",
  )
  .replace(
    old=object_text_markup(""),
    new=style + diagram_template_text(item.node),
  )
}

///|
fn read_diagram_template(
  opc : @opc.Package,
  cache : SourceCache,
  frame : Object,
  data : Ref,
  root : Ref,
  theme : Theme,
  master : Tree,
  defaults : Ref?,
  parts : Map[String, @xml.Document],
  page_number : String,
  date_time : DateTime?,
  media : Map[String, Bytes],
) -> Array[Object] raise @failure.Failure {
  let layout = diagram_part(opc, cache, data, "lo", "diagramLayout", parts)
  let kind = diagram_template(layout)
  guard !kind.is_empty() else {
    @failure.reject(
      "unsupported-style", "SmartArt requires another native layout algorithm",
    )
  }
  let styles = diagram_part(opc, cache, data, "qs", "diagramQuickStyle", parts)
  let colors = diagram_part(opc, cache, data, "cs", "diagramColors", parts)
  let items = diagram_template_placements(
    diagram_content(root),
    kind,
    diagram_org_chart_branches(layout, root),
  )
  guard !items.is_empty() else {
    @failure.reject("unsupported-style", "SmartArt has no content nodes")
  }
  let frame_geometry = frame.geometry.unwrap()
  let reason = "Native SmartArt layout approximation"
  let (fill, alpha) = root
    .child("bg", uri=diagram_uri)
    .map(bg => fill_rgba(theme, [bg]))
    .unwrap_or(("", 1.0))
  let output : Array[Object] = [
    {
      ..frame,
      kind: "diagram",
      geometry_missing: false,
      diagnostic: reason,
      approximate: true,
      read_only: reason,
      text_reason: reason,
      fill,
      fill_alpha: alpha,
      stroke: "",
      gradient: None,
    },
  ]
  fn read_markup(
    markup : String,
    matrix : @layout.Matrix,
  ) -> Object raise @failure.Failure {
    let document = @xml.Document::parse(
      @utf8.encode(markup),
      root.tree.part,
      128,
      1048576,
    )
    let tree = Tree::new(root.tree.part, document)
    read_object(
      opc,
      cache,
      theme,
      [{ tree, node: document.nodes()[0], }],
      master,
      defaults,
      matrix,
      reason,
      parts,
      page_number,
      date_time,
      media,
      ancestor_hidden=frame.hidden,
    )
  }
  for (a, b) in diagram_template_links(items, kind) {
    let (start, end) = diagram_template_link(frame_geometry, items[a], items[b])
    let markup = connector_markup("1", "straight", start, end).replace(
      old="<a:srgbClr val=\"000000\"/>",
      new="<a:schemeClr val=\"accent1\"/>",
    )
    let connector = read_markup(markup, frame_geometry.matrix)
    output.push({
      ..connector,
      id: frame.id +
      "/native-link-" +
      items[a].node.key +
      "/" +
      items[b].node.key,
      parent: frame.id,
    })
  }
  let mut text_units = 0
  for index, item in items {
    let g = diagram_template_geometry(frame_geometry, item)
    let style = diagram_template_style(styles, colors, root, item.node)
    let markup = diagram_template_node_markup(
      frame_geometry,
      kind,
      item,
      (index + 1).to_string(),
      style,
    )
    let object = read_markup(markup, @layout.Matrix::identity())
    text_units += object.text().length()
    guard text_units <= DiagramTextUnits else {
      @failure.reject("limit-exceeded", "SmartArt text exceeds content budget")
    }
    output.push({
      ..object,
      id: frame.id + "/native-" + item.node.key,
      parent: frame.id,
      geometry: Some(g),
      diagram_font: Some(Layout(5, 16, 0.2)),
    })
  }
  output
}
