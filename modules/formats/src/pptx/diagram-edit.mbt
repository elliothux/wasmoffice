///|
priv struct DiagramEditSource {
  model : Ref
  data : Ref
  layout : Tree
  kind : String
  nodes : Array[(DiagramNode, String, Int32)]
  drawing : Tree?
  presentation : Map[String, Array[String]]
  association_counts : Map[String, Int32]
}

///|
fn Session::diagram_edit_source(
  self : Session,
  object : Object,
  links : ReadOnlyArray[@opc.Relationship],
) -> DiagramEditSource raise @failure.Failure {
  guard object.kind == "diagram" &&
    self.selection.slide == object.source.tree.part &&
    object.source.node.name == "graphicFrame" else {
    @failure.reject("protected-content", "Select a local native SmartArt frame")
  }
  guard !object.source.tree.document
    .nodes()
    .any(node => {
      node.start >= object.source.node.start &&
      node.end <= object.source.node.end &&
      node.name.has_suffix("Locks") &&
      ["noSelect", "noDrilldown", "noTextEdit"].any(name => flag(node, name))
    }) else {
    @failure.reject("protected-content", "SmartArt text editing is locked")
  }
  let data = object.source
    .child("graphic")
    .bind(graphic => graphic.child("graphicData"))
    .unwrap()
  let layout = diagram_part(
    self.opc,
    self.cache,
    data,
    "lo",
    "diagramLayout",
    self.parts,
  )
  let kind = diagram_template(layout)
  guard !kind.is_empty() else {
    @failure.reject(
      "protected-content", "This SmartArt layout is supported as a cached preview",
    )
  }
  let model = diagram_model(self.opc, self.cache, data, self.parts)
  let drawing = diagram_drawing_part(
    self.opc,
    object.source.tree.part,
    model,
    self.parts,
  ).map(part => load_tree(self.opc, self.cache, part, parts=self.parts))
  let paths = [
    model.tree.part,
    ..drawing.map(tree => [tree.part]).unwrap_or([]),
  ]
  guard paths.all(part => {
    links.filter(link => !link.external && link.target == part).length() == 1
  }) else {
    @failure.reject(
      "protected-content", "Shared SmartArt data and drawings require an independent copy",
    )
  }
  let nodes = diagram_forest(diagram_content(model))
  let connection_list = model.diagram_child("cxnLst")
  let presentation : Map[String, Array[String]] = Map([])
  let association_counts : Map[String, Int32] = Map([])
  for node in model.tree.all(connection_list.node.id, "cxn", uri=diagram_uri) {
    if node.attribute("type") == Some("presOf") {
      let source = node.attribute("srcId").unwrap()
      let target = node.attribute("destId").unwrap()
      presentation.get_or_init(source, () => []).push(target)
      association_counts[target] = association_counts.get(target).unwrap_or(0) +
        1
    }
  }
  {
    model,
    data,
    layout,
    kind,
    nodes,
    drawing,
    presentation,
    association_counts,
  }
}

///|
fn diagram_plain_paragraph(body : Ref) -> (Ref, Ref?) raise @failure.Failure {
  let paragraphs = body.tree.all(body.node.id, "p", uri=drawing_uri)
  guard paragraphs is [node] else {
    @failure.reject(
      "protected-content", "SmartArt text editing requires a single paragraph",
    )
  }
  let paragraph : Ref = { tree: body.tree, node, }
  let children = custom_geometry_children(paragraph)
  let markup = source_xml(paragraph)
  guard !markup.contains("<!--") &&
    !markup.contains("<?") &&
    children.all(child => {
      child.node.uri == drawing_uri &&
      ["pPr", "r", "endParaRPr"].contains(child.node.name)
    }) else {
    @failure.reject(
      "protected-content", "SmartArt text contains a protected field or extension",
    )
  }
  let runs = children.filter(child => child.node.name == "r")
  match runs {
    [] => (paragraph, None)
    [run] => {
      guard custom_geometry_children(run).all(child => {
          child.node.uri == drawing_uri &&
          ["rPr", "t"].contains(child.node.name)
        }) &&
        run.child("t", uri=drawing_uri) is Some(text) &&
        custom_geometry_children(text).is_empty() else {
        @failure.reject(
          "protected-content", "SmartArt text contains protected run markup",
        )
      }
      (paragraph, Some(text))
    }
    _ =>
      @failure.reject(
        "protected-content", "SmartArt text with multiple styled runs is read-only",
      )
  }
}

///|
fn DiagramEditSource::text_targets(
  self : DiagramEditSource,
  node : DiagramNode,
) -> Array[(Ref, Ref?)] raise @failure.Failure {
  let target = diagram_plain_paragraph(node.source.diagram_child("t"))
  let targets = [target]
  if self.drawing is Some(drawing) {
    let ids = self.presentation.get(node.key).unwrap_or([])
    let shapes = drawing.document
      .nodes()
      .filter(shape => {
        shape.uri == diagram_drawing_uri &&
        shape.name == "sp" &&
        ids.contains(shape.attribute("modelId").unwrap_or(""))
      })
    for shape in shapes {
      let source : Ref = { tree: drawing, node: shape, }
      if source.child("txBody", uri=diagram_drawing_uri) is Some(body) {
        guard self.association_counts.get(shape.attribute("modelId").unwrap()) ==
          Some(1) else {
          @failure.reject(
            "protected-content", "This SmartArt drawing label combines multiple content nodes",
          )
        }
        let candidate = diagram_plain_paragraph(body)
        if candidate.1.map(text => text.node.text).unwrap_or("") ==
          target.1.map(text => text.node.text).unwrap_or("") {
          targets.push(candidate)
        } else {
          @failure.reject(
            "protected-content", "SmartArt model and drawing text disagree",
          )
        }
      }
    }
    guard targets.length() >= 2 else {
      @failure.reject(
        "protected-content", "SmartArt cache has no matching editable label",
      )
    }
  }
  targets
}

///|
fn Session::diagram_query(
  self : Session,
  object : Object,
  links : ReadOnlyArray[@opc.Relationship],
) -> Json {
  if object.kind != "diagram" {
    return Json::null()
  }
  try {
    let source = self.diagram_edit_source(object, links)
    let nodes : Array[Json] = source.nodes.map(item => {
      let (node, parent, depth) = item
      let text = node.source
        .child("t", uri=diagram_uri)
        .map(body => {
          body.tree
          .all(body.node.id, "p", uri=drawing_uri)
          .map(p => {
            body.tree
            .all(p.id, "r", uri=drawing_uri)
            .map(r => {
              body.tree
              .one(r.id, "t", uri=drawing_uri)
              .map(t => t.text)
              .unwrap_or("")
            })
            .join("")
          })
          .join("\n")
        })
        .unwrap_or("")
      let reason = try {
        ignore(source.text_targets(node))
        ""
      } catch {
        @failure.Failure(message~, ..) => message
      }
      {
        "id": node.key,
        "parent": parent,
        "depth": depth,
        "text": text,
        "reason": reason,
      }
    })
    {
      "nodes": nodes,
      "reason": "",
      "structureReason": source.structure_reason(),
      "hierarchy": source.kind == "hierarchy",
    }
  } catch {
    @failure.Failure(message~, ..) =>
      {
        "nodes": Json::array([]),
        "reason": message,
        "structureReason": message,
        "hierarchy": false,
      }
  }
}

///|
fn diagram_text_change(
  paragraph : Ref,
  text : Ref?,
  value : String,
) -> @xml.SourceChange raise @failure.Failure {
  let escaped = @xml.escape_text(value)
  match text {
    Some(text) => {
      let tag = text.node.qualified
      let run : Ref = {
        tree: text.tree,
        node: text.tree.nodes[text.node.parent],
      }
      let xml = text.tree.document.source_view(
        text.node.start,
        text.node.opening_end,
      )
      let end = if text.node.empty {
        xml.length() - 2
      } else {
        xml.length() - 1
      }
      let opening = xml[:end].to_owned()
      let space = if text.node.attributes.any(attr => {
          attr.name == "space" &&
          attr.uri == "http://www.w3.org/XML/1998/namespace"
        }) {
        ""
      } else {
        " xml:space=\"preserve\""
      }
      paint_child_change(
        run,
        Some(text.node),
        "\{opening}\{space}>\{escaped}</\{tag}>",
        [],
      )
    }
    None =>
      paint_child_change(
        paragraph,
        None,
        "<a:r xmlns:a=\"\{drawing_uri}\"><a:t xml:space=\"preserve\">\{escaped}</a:t></a:r>",
        ["endParaRPr"],
      )
  }
}

///|
fn Session::edit_diagram_text(
  self : Session,
  slide : Slide,
  id : String,
  content : String,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  guard self.selection.mode == "object" &&
    self.selection.objects is [object_id] &&
    id.length() <= 128 &&
    content.length() <= DiagramLabelUnits &&
    @xml.valid_text(content) &&
    !content.contains("\n") &&
    !content.contains("\r") else {
    @failure.reject(
      "invalid-operation", "Select one native SmartArt frame and supply a valid label",
    )
  }
  let frame = slide.object(object_id)
  let source = self.diagram_edit_source(frame, self.relationships())
  let node = source.nodes
    .iter()
    .find_first(item => item.0.key == id)
    .map(item => item.0)
    .unwrap_or_else(() => {
      @failure.reject("invalid-operation", "Unknown SmartArt node")
    })
  let targets = source.text_targets(node)
  let original = targets[0].1.map(text => text.node.text).unwrap_or("")
  if original == content {
    return self.query()
  }
  let changes : Map[String, Array[@xml.SourceChange]] = Map([])
  let documents : Map[String, @xml.Document] = Map([])
  for (paragraph, text) in targets {
    documents[paragraph.tree.part] = paragraph.tree.document
    changes
    .get_or_init(paragraph.tree.part, () => [])
    .push(diagram_text_change(paragraph, text, content))
  }
  let parts = self.parts.copy()
  let edits : Array[(String, @xml.Edit)] = []
  for part, pending in changes {
    let (document, edit) = documents[part].edit_source(pending)
    parts[part] = document
    edits.push((part, edit))
  }
  let updated = read_slide(
    self.opc,
    self.main,
    self.cache,
    slide.tree,
    index=self.source_index(slide.tree.part),
    parts~,
    date_time=self.date_time,
    media=self.media,
  )
  guard updated.object(object_id).kind == "diagram" else {
    @failure.reject(
      "unsupported-style", "SmartArt drawing could not be refreshed",
    )
  }
  self.commit_page(updated, edits, self.selection, parts~, probe~, profile~)
  self.query()
}
