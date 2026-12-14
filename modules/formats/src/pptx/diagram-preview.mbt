///|
let diagram_uri = "http://schemas.openxmlformats.org/drawingml/2006/diagram"

///|
let diagram_drawing_uri = "http://schemas.microsoft.com/office/drawing/2008/diagram"

///|
fn read_diagram_native(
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
  read_diagram_org_chart(
    opc, cache, frame, data, root, theme, master, defaults, parts, page_number, date_time,
    media,
  ) catch {
    @failure.Failure(code="unsupported-style", ..) =>
      read_diagram_template(
        opc, cache, frame, data, root, theme, master, defaults, parts, page_number,
        date_time, media,
      )
    error => raise error
  }
}

///|
fn diagram_view(source : Tree) -> Tree {
  // Cached shapes share PresentationML semantics; the view keeps the original XML.
  Tree::new(source.part, source.document, diagram=true)
}

///|
fn diagram_model(
  opc : @opc.Package,
  cache : SourceCache,
  data : Ref,
  parts : Map[String, @xml.Document],
) -> Ref raise @failure.Failure {
  let model = diagram_part(opc, cache, data, "dm", "diagramData", parts)
  { tree: model, node: model.root("dataModel", uri=diagram_uri), }
}

///|
fn diagram_drawing_part(
  opc : @opc.Package,
  slide : String,
  root : Ref,
  parts : Map[String, @xml.Document],
) -> String? raise @failure.Failure {
  let extensions = root
    .child("extLst", uri=diagram_uri)
    .map(list => {
      root.tree
      .all(list.node.id, "ext")
      .filter(n => n.attribute("uri") == Some(diagram_drawing_uri))
    })
    .unwrap_or([])
  if extensions.is_empty() {
    return None
  }
  guard extensions is [node] else {
    @failure.reject("unsupported-style", "Ambiguous SmartArt drawing extension")
  }
  let extension : Ref = { tree: root.tree, node, }
  let drawing_link = extension
    .child("dataModelExt", uri=diagram_drawing_uri)
    .bind(n => n.node.attribute("relId"))
    .unwrap_or("")
  let kind = diagram_drawing_relationship
  let from_slide = relationship_target(opc, slide, drawing_link, kind, parts)
  let from_model = relationship_target(
    opc,
    root.tree.part,
    drawing_link,
    kind,
    parts,
  )
  guard !(from_slide is Some(a) && from_model is Some(b) && a != b) else {
    @failure.reject("malformed-pptx", "Ambiguous SmartArt drawing relationship")
  }
  match (from_slide, from_model) {
    (Some(part), _) | (_, Some(part)) => Some(part)
    _ =>
      @failure.reject(
        "unsupported-style", "Missing internal SmartArt drawing relationship",
      )
  }
}

///|
fn diagram_text_frame(
  source : Ref,
  parent : @layout.Matrix,
) -> ((Double, Double, Double, Double)?, Geometry?) raise @failure.Failure {
  if source.child("txXfrm", uri=presentation_uri) is Some(text) {
    let shape = source
      .child("spPr", uri=presentation_uri)
      .bind(p => p.child("xfrm"))
      .unwrap_or_error(
        @failure.Failure(
          code="unsupported-style",
          message="Cached SmartArt text has no shape transform",
          part=source.tree.part,
          offset=-1,
        ),
      )
    guard text.node.attributes.all(a => {
        a.uri.is_empty() &&
        (
          a.name == "rot" ||
          (
            ["flipH", "flipV"].contains(a.name) &&
            ["0", "1", "false", "true"].contains(a.value)
          )
        )
      }) &&
      text.tree.children
      .get(text.node.id)
      .unwrap_or([])
      .all(n => n.uri == drawing_uri && ["off", "ext"].contains(n.name)) else {
      @failure.reject(
        "unsupported-style", "Cached SmartArt text transform requires support",
      )
    }
    let frames = [text, shape].map(frame => {
      [("off", "x"), ("off", "y"), ("ext", "cx"), ("ext", "cy")].map(item => {
        number(
          frame.child(item.0).bind(p => p.node.attribute(item.1)).unwrap_or(""),
          if item.0 == "ext" {
            0
          } else {
            -182880000
          },
          182880000,
        )
      })
    })
    let a = frames[0]
    let b = frames[1]
    let angle = number(
        text.node.attribute("rot").unwrap_or("0"),
        -21600000,
        21600000,
      ) /
      60000
    let shape_angle = number(
        shape.node.attribute("rot").unwrap_or("0"),
        -21600000,
        21600000,
      ) /
      60000
    let flip_x = flag(text.node, "flipH")
    let flip_y = flag(text.node, "flipV")
    if b[2] == 0 || b[3] == 0 {
      guard a == b &&
        angle == shape_angle &&
        flip_x == flag(shape.node, "flipH") &&
        flip_y == flag(shape.node, "flipV") else {
        @failure.reject(
          "unsupported-style", "Cached text requires a nonzero shape frame",
        )
      }
      return (None, None)
    }
    if angle != shape_angle ||
      flip_x != flag(shape.node, "flipH") ||
      flip_y != flag(shape.node, "flipV") {
      let frame = geometry_in_parent(
        a[0] / 12700,
        a[1] / 12700,
        a[2] / 12700,
        a[3] / 12700,
        angle,
        flip_x,
        flip_y,
        parent,
      )
      return (None, Some(frame))
    }
    return (
      Some(
        (
          (a[0] - b[0]) / b[2],
          (a[1] - b[1]) / b[3],
          (a[0] - b[0] + a[2]) / b[2],
          (a[1] - b[1] + a[3]) / b[3],
        ),
      ),
      None,
    )
  }
  (None, None)
}

///|
fn diagram_drawing_matrix(
  source : Ref,
  parent : @layout.Matrix,
) -> @layout.Matrix raise @failure.Failure {
  guard source.child("grpSpPr", uri=presentation_uri) is Some(group) else {
    return parent
  }
  let members = source.tree.children.get(group.node.id).unwrap_or([])
  guard group.node.attributes.is_empty() && group.node.text.trim().is_empty() else {
    @failure.reject(
      "unsupported-style", "Unsupported cached SmartArt root properties",
    )
  }
  if members.is_empty() {
    return parent
  }
  guard members is [transform] &&
    transform.uri == drawing_uri &&
    transform.name == "xfrm" &&
    transform.text.trim().is_empty() &&
    transform.attributes.all(a => {
      a.uri.is_empty() && ["rot", "flipH", "flipV"].contains(a.name)
    }) &&
    source.tree.children
    .get(transform.id)
    .unwrap_or([])
    .all(node => {
      node.uri == drawing_uri &&
      ["off", "ext", "chOff", "chExt"].contains(node.name) &&
      node.text.trim().is_empty() &&
      source.tree.children.get(node.id).unwrap_or([]).is_empty() &&
      node.attributes.all(a => {
        a.uri.is_empty() &&
        (if ["off", "chOff"].contains(node.name) {
          ["x", "y"]
        } else {
          ["cx", "cy"]
        }).contains(a.name)
      })
    }) else {
    @failure.reject(
      "unsupported-style", "Unsupported cached SmartArt root transform",
    )
  }
  ignore(flag(transform, "flipH"))
  ignore(flag(transform, "flipV"))
  guard geometry([source], parent, true) is Some(bounds) else {
    @failure.reject("malformed-pptx", "Missing cached SmartArt root geometry")
  }
  group_matrix(source, bounds)
}

///|
fn read_diagram_preview(
  opc : @opc.Package,
  cache : SourceCache,
  frame : Object,
  theme : Theme,
  master : Tree,
  defaults : Ref?,
  parts : Map[String, @xml.Document],
  page_number : String,
  date_time : DateTime?,
  media : Map[String, Bytes],
) -> Array[Object]? raise @failure.Failure {
  if frame.source.node.name != "graphicFrame" {
    return None
  }
  let data = frame.source.child("graphic").bind(g => g.child("graphicData"))
  guard data is Some(data) && data.node.attribute("uri") == Some(diagram_uri) else {
    return None
  }
  guard frame.shadow.map(s => s.alpha == 0).unwrap_or(true) &&
    frame.geometry is Some(geometry) &&
    frame.diagnostic == "Unsupported object geometry: graphicFrame/rect" else {
    @failure.reject("unsupported-style", "Unsupported SmartArt frame")
  }
  let reason = "Native SmartArt cached drawing is read-only"
  let root = diagram_model(opc, cache, data, parts)
  guard diagram_drawing_part(opc, frame.source.tree.part, root, parts)
    is Some(drawing_part) else {
    return Some(
      read_diagram_native(
        opc, cache, frame, data, root, theme, master, defaults, parts, page_number,
        date_time, media,
      ),
    )
  }
  let drawing = load_tree(opc, cache, drawing_part, parts~)
  let drawing_root = drawing.root("drawing", uri=diagram_drawing_uri)
  let tree = diagram_view(drawing)
  let shapes = tree.required(drawing_root.id, "spTree", uri=presentation_uri)
  let matrix = diagram_drawing_matrix({ tree, node: shapes, }, geometry.matrix)
  let items = tree.children
    .get(shapes.id)
    .unwrap_or([])
    .filter(n => !["nvGrpSpPr", "grpSpPr"].contains(n.name))
  if items.is_empty() {
    return Some(
      read_diagram_native(
        opc, cache, frame, data, root, theme, master, defaults, parts, page_number,
        date_time, media,
      ),
    )
  }
  let (background, alpha) = root
    .child("bg", uri=diagram_uri)
    .map(bg => fill_rgba(theme, [bg]))
    .unwrap_or(("", 1.0))
  let output : Array[Object] = [
    {
      ..frame,
      kind: "diagram",
      geometry_missing: false,
      diagnostic: "",
      approximate: false,
      read_only: reason,
      text_reason: reason,
      fill: background,
      fill_alpha: alpha,
      stroke: "",
      gradient: None,
    },
  ]
  let fonts = cached_diagram_fonts(opc, cache, data, root, parts)
  for node in items {
    guard output.length() < 4096 else {
      @failure.reject(
        "limit-exceeded", "SmartArt cached drawing exceeds object budget",
      )
    }
    guard node.uri == presentation_uri &&
      ["sp", "pic", "cxnSp"].contains(node.name) else {
      @failure.reject("unsupported-style", "Unsupported cached SmartArt object")
    }
    let source : Ref = { tree, node, }
    let (text_rect, diagram_text_frame) = diagram_text_frame(source, matrix)
    let object = read_object(
      opc,
      cache,
      theme,
      [source],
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
    output.push({
      ..object,
      id: frame.id + "/cache-" + node.id.to_string(),
      parent: frame.id,
      text_rect,
      diagram_text_frame,
      diagnostic: if diagram_text_frame is Some(_) &&
        object.diagnostic.is_empty() {
        "Cached SmartArt text orientation uses the stored frame"
      } else {
        object.diagnostic
      },
      approximate: object.approximate ||
      (diagram_text_frame is Some(_) && object.diagnostic.is_empty()),
      diagram_font: if object.diagnostic.is_empty() && !object.text().is_empty() {
        fonts.get(source.node.attribute("modelId").unwrap_or(""))
      } else {
        None
      },
      read_only: reason,
      text_reason: reason,
    })
  }
  Some(output)
}
