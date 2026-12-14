///|
let diagram_drawing_relationship = "http://schemas.microsoft.com/office/2007/relationships/diagramDrawing"

///|
fn DiagramEditSource::structure_reason(
  self : DiagramEditSource,
) -> String raise @failure.Failure {
  let model = self.model
  let source = source_xml(model)
  if source.contains("<!--") || source.contains("<?") {
    return "SmartArt model contains protected source markup"
  }
  if self.nodes.any(item => {
      let node = item.0.source
      custom_geometry_children(node).any(child => {
        child.node.uri != diagram_uri ||
        !["prSet", "spPr", "t"].contains(child.node.name)
      })
    }) {
    return "SmartArt model contains protected point markup"
  }
  let points = model.child("ptLst", uri=diagram_uri).unwrap()
  if custom_geometry_children(points).any(point => {
      guard point.node.attribute("type") == Some("pres") &&
        point.child("prSet", uri=diagram_uri) is Some(props) &&
        props.child("presLayoutVars", uri=diagram_uri) is Some(_) &&
        props.node.attribute("presAssocID") is Some(content) else {
        return false
      }
      self.presentation.get(content).unwrap_or([]) !=
      [point.node.attribute("modelId").unwrap()] ||
      self.association_counts.get(point.node.attribute("modelId").unwrap()) !=
      Some(1)
    }) {
    return "SmartArt branch overrides span a complex presentation graph"
  }
  if self.drawing is Some(drawing) {
    let root = Ref::{ tree: drawing, node: drawing.document.nodes()[0], }
    let xml = source_xml(root)
    if xml.contains("<!--") ||
      xml.contains("<?") ||
      drawing.document
      .nodes()
      .any(node => {
        (
          node.uri == diagram_drawing_uri &&
          ["pic", "grpSp", "extLst"].contains(node.name)
        ) ||
        (
          node.uri == drawing_uri &&
          ["blip", "fld", "hlinkClick", "hlinkMouseOver"].contains(node.name)
        )
      }) {
      return "SmartArt cache contains protected objects or relationships"
    }
  }
  ""
}

///|
fn diagram_branch_end(
  nodes : Array[(DiagramNode, String, Int32)],
  index : Int32,
) -> Int32 {
  for end = index + 1; end < nodes.length(); end = end + 1 {
    if nodes[end].2 <= nodes[index].2 {
      break end
    }
  } nobreak {
    nodes.length()
  }
}

///|
fn diagram_structure_nodes(
  nodes : Array[(DiagramNode, String, Int32)],
  node : String,
  action : String,
  new_node : DiagramNode?,
  hierarchy : Bool,
) -> Array[(DiagramNode, String, Int32)] raise @failure.Failure {
  guard nodes.search_by(item => item.0.key == node) is Some(index) else {
    @failure.reject("invalid-operation", "Unknown SmartArt node")
  }
  let (_, parent, depth) = nodes[index]
  let end = diagram_branch_end(nodes, index)
  if action == "delete" {
    guard end - index < nodes.length() else {
      @failure.reject("invalid-operation", "Keep at least one SmartArt node")
    }
    return [..nodes[:index], ..nodes[end:]]
  }
  if new_node is Some(new_node) {
    guard nodes.length() < 127 else {
      @failure.reject("limit-exceeded", "SmartArt content exceeds node budget")
    }
    let child = action == "addChild"
    guard !child || (hierarchy && depth < 31) else {
      @failure.reject(
        "invalid-operation", "This SmartArt layout cannot add a child here",
      )
    }
    let item = if child {
      (new_node, node, depth + 1)
    } else {
      (new_node, parent, depth)
    }
    return [..nodes[:end], item, ..nodes[end:]]
  }
  let previous = for i = index - 1; i >= 0; i = i - 1 {
    if nodes[i].2 <= depth {
      break if nodes[i].1 == parent { Some(i) } else { None }
    }
  } nobreak {
    None
  }
  match action {
    "moveEarlier" if previous is Some(other) =>
      [..nodes[:other], ..nodes[index:end], ..nodes[other:index], ..nodes[end:]]
    "moveLater" if nodes.get(end) is Some((_, next_parent, _)) &&
      next_parent == parent => {
      let after = diagram_branch_end(nodes, end)
      [..nodes[:index], ..nodes[end:after], ..nodes[index:end], ..nodes[after:]]
    }
    "demote" if hierarchy && previous is Some(other) && nodes[end - 1].2 < 31 => {
      guard nodes[index:end].iter().all(item => item.2 < 31) else {
        @failure.reject("limit-exceeded", "SmartArt exceeds depth budget")
      }
      let branch = nodes[index:end]
        .iter()
        .mapi((i, item) => {
          (item.0, if i == 0 { nodes[other].0.key } else { item.1 }, item.2 + 1)
        })
        .collect()
      [..nodes[:index], ..branch, ..nodes[end:]]
    }
    "promote" if hierarchy &&
      nodes.search_by(item => item.0.key == parent) is Some(other) => {
      let after = diagram_branch_end(nodes, other)
      let branch = nodes[index:end]
        .iter()
        .mapi((i, item) => {
          (item.0, if i == 0 { nodes[other].1 } else { item.1 }, item.2 - 1)
        })
        .collect()
      [..nodes[:index], ..nodes[end:after], ..branch, ..nodes[after:]]
    }
    _ => @failure.reject("invalid-operation", "SmartArt node cannot move here")
  }
}

///|
fn diagram_structure_model(
  source : DiagramEditSource,
  node : String,
  action : String,
  text : String,
) -> (@xml.Document, @xml.Edit, Map[String, String]) raise @failure.Failure {
  let model = source.model
  let points = model.diagram_child("ptLst")
  let connections = model.diagram_child("cxnLst")
  let document = model.tree
    .all(points.node.id, "pt", uri=diagram_uri)
    .iter()
    .find_first(point => point.attribute("type") == Some("doc"))
    .unwrap()
  let root = document.attribute("modelId").unwrap()
  let used = Set([])
  let original_presentation : Map[String, Ref] = Map([])
  for item in model.tree.document.nodes() {
    if item.attribute("modelId") is Some(key) {
      used.insert(key)
      if item.parent == points.node.id && item.attribute("type") == Some("pres") {
        original_presentation[key] = { tree: model.tree, node: item, }
      }
    }
  }
  let mut sequence = 1
  fn next_identity() -> String {
    while used.contains(sequence.to_string()) {
      sequence += 1
    }
    let id = sequence.to_string()
    used.insert(id)
    sequence += 1
    id
  }
  let new_node = if !["addSibling", "addChild"].contains(action) {
    None
  } else {
    let id = next_identity()
    let label = @xml.escape_text(text)
    let xml = "<dgm:pt xmlns:dgm=\"\{diagram_uri}\" xmlns:a=\"\{drawing_uri}\" modelId=\"\{id}\"><dgm:prSet/><dgm:spPr/><dgm:t><a:bodyPr/><a:lstStyle/><a:p><a:r><a:t xml:space=\"preserve\">\{label}</a:t></a:r></a:p></dgm:t></dgm:pt>"
    let parsed = @xml.Document::parse(
      @utf8.encode(xml),
      model.tree.part,
      32,
      65536,
    )
    let tree = Tree::new(model.tree.part, parsed)
    Some({
      source: { tree, node: parsed.nodes()[0], },
      key: id,
      kind: "node",
      children: [],
    })
  }
  let nodes = diagram_structure_nodes(
    source.nodes,
    node,
    action,
    new_node,
    source.kind == "hierarchy",
  )
  let model_points = StringBuilder()
  let model_edges = StringBuilder()
  let doc : Ref = { tree: model.tree, node: document, }
  model_points.write_string(diagram_markup(doc))
  let original_edges : Map[(String, String), String] = Map([])
  for edge in model.tree.all(connections.node.id, "cxn", uri=diagram_uri) {
    if edge.attribute("modelId") is Some(id) {
      let kind = edge.attribute("type").unwrap_or("parOf")
      original_edges[(kind, edge.attribute("destId").unwrap())] = id
    }
  }
  let layout = source.layout.root("layoutDef", uri=diagram_uri)
  let layout_id = xml_attribute(layout.attribute("uniqueId").unwrap())
  let pres : Map[String, String] = Map([])
  let order : Map[String, Int32] = Map([])
  for index, pair in [(doc, ""), ..nodes.map(item => (item.0.source, item.1))] {
    let (item, parent) = pair
    let key = item.node.attribute("modelId").unwrap()
    let parent = if parent.is_empty() { root } else { parent }
    if index != 0 {
      model_points.write_string(diagram_markup(item))
      let edge = original_edges
        .get(("parOf", key))
        .unwrap_or_else(next_identity)
      let sibling = order.get(parent).unwrap_or(0)
      order[parent] = sibling + 1
      let edge = xml_attribute(edge)
      let escaped_key = xml_attribute(key)
      let parent_id = xml_attribute(parent)
      model_edges <+
        "<dgm:cxn modelId=\"\{edge}\" srcId=\"\{parent_id}\" destId=\"\{escaped_key}\" srcOrd=\"\{sibling}\" destOrd=\"0\"/>"
    }
    let id = source.presentation
      .get(key)
      .bind(ids => {
        if ids is [existing] &&
          source.association_counts.get(existing) == Some(1) {
          Some(existing)
        } else {
          None
        }
      })
      .unwrap_or_else(next_identity)
    pres[key] = id
    let association = xml_attribute(
      original_edges.get(("presOf", id)).unwrap_or_else(next_identity),
    )
    let presentation_edge = xml_attribute(
      original_edges.get(("presParOf", id)).unwrap_or_else(next_identity),
    )
    let original = original_presentation
      .get(id)
      .filter(point => {
        point
        .child("prSet", uri=diagram_uri)
        .bind(properties => properties.node.attribute("presAssocID")) ==
        Some(key)
      })
    let id = xml_attribute(id)
    let key = xml_attribute(key)
    let name = if index == 0 { "Name0" } else { "node" }
    let style = if index == 0 { "" } else { " presStyleLbl=\"node1\"" }
    if original is Some(point) {
      model_points.write_string(diagram_markup(point))
    } else {
      model_points <+
        "<dgm:pt modelId=\"\{id}\" type=\"pres\"><dgm:prSet presAssocID=\"\{key}\" presName=\"\{name}\"\{style}/><dgm:spPr/></dgm:pt>"
    }
    model_edges <+
      "<dgm:cxn modelId=\"\{association}\" type=\"presOf\" srcId=\"\{key}\" destId=\"\{id}\" srcOrd=\"0\" destOrd=\"0\" presId=\"\{layout_id}\"/>"
    if index != 0 {
      let parent_id = xml_attribute(pres[parent])
      let sibling = order[parent] - 1
      model_edges <+
        "<dgm:cxn modelId=\"\{presentation_edge}\" type=\"presParOf\" srcId=\"\{parent_id}\" destId=\"\{id}\" srcOrd=\"\{sibling}\" destOrd=\"0\" presId=\"\{layout_id}\"/>"
    }
  }
  fn list_markup(list : Ref, body : StringBuilder) -> @xml.SourceChange {
    let tag = list.node.name
    {
      node: model.node.id,
      offset: list.node.start - model.node.start,
      length: list.node.end - list.node.start,
      xml: "<dgm:\{tag} xmlns:dgm=\"\{diagram_uri}\">\{body}</dgm:\{tag}>",
    }
  }
  let (updated, edit) = model.tree.document.edit_source([
    list_markup(points, model_points),
    list_markup(connections, model_edges),
  ])
  (updated, edit, pres)
}

///|
fn diagram_structure_cache_markup(
  root : Ref,
  source : DiagramEditSource,
  frame : Geometry,
  styles : Tree,
  colors : Tree,
  identities : Map[String, String],
) -> String raise @failure.Failure {
  let items = diagram_template_placements(
    diagram_content(root),
    source.kind,
    diagram_org_chart_branches(source.layout, root),
  )
  let markup = StringBuilder()
  markup <+
    "<dsp:drawing xmlns:dsp=\"\{diagram_drawing_uri}\" xmlns:a=\"\{drawing_uri}\"><dsp:spTree><dsp:nvGrpSpPr><dsp:cNvPr id=\"0\" name=\"\"/><dsp:cNvGrpSpPr/></dsp:nvGrpSpPr><dsp:grpSpPr/>"
  for index, pair in diagram_template_links(items, source.kind) {
    let (a, b) = pair
    let (start, end) = diagram_template_link(frame, items[a], items[b])
    let g = connector_geometry(start, end)
    let x = (g.x * 12700).round().to_int64()
    let y = (g.y * 12700).round().to_int64()
    let w = (g.width * 12700).round().to_int64()
    let h = (g.height * 12700).round().to_int64()
    let flip_x = if g.flip_x { 1 } else { 0 }
    let flip_y = if g.flip_y { 1 } else { 0 }
    markup <+
      "<dsp:sp><dsp:nvSpPr><dsp:cNvPr id=\"\{items.length() + index + 1}\" name=\"\"/><dsp:cNvSpPr/></dsp:nvSpPr><dsp:spPr><a:xfrm flipH=\"\{flip_x}\" flipV=\"\{flip_y}\"><a:off x=\"\{x}\" y=\"\{y}\"/><a:ext cx=\"\{w}\" cy=\"\{h}\"/></a:xfrm><a:prstGeom prst=\"line\"><a:avLst/></a:prstGeom><a:noFill/><a:ln w=\"12700\"><a:solidFill><a:schemeClr val=\"accent1\"/></a:solidFill></a:ln></dsp:spPr></dsp:sp>"
  }
  for index, item in items {
    let style = diagram_template_style(styles, colors, source.model, item.node)
    let shape = diagram_template_node_markup(
      frame,
      source.kind,
      item,
      (index + 1).to_string(),
      style,
    )
    let model_id = xml_attribute(identities[item.node.key])
    let source_ns = " xmlns:p=\"\{presentation_uri}\""
    let dsp = shape
      .replace(old="<p:sp" + source_ns, new="<dsp:sp modelId=\"\{model_id}\"")
      .replace(old="<p:nvPr/>", new="")
      .replace_all(old="<p:", new="<dsp:")
      .replace_all(old="</p:", new="</dsp:")
    markup.write_string(dsp)
  }
  markup <+ "</dsp:spTree></dsp:drawing>"
  markup.to_string()
}

///|
fn Session::diagram_create_cache(
  self : Session,
  source : DiagramEditSource,
  updated : @xml.Document,
  parts : Map[String, @xml.Document],
  created : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
) -> (String, @xml.Document) raise @failure.Failure {
  let model = source.model.tree.part
  let rels = relationship_part(model)
  let used_links = self
    .relationships()
    .filter(link => link.owner == model || link.owner == source.data.tree.part)
  let mut sequence = 1
  let mut part = "ppt/diagrams/wasmoffice-drawing1.xml"
  let mut link = "wasmofficeDrawing1"
  while self.chart_part_document(part, parts) is Some(_) ||
        used_links.any(item => item.id == link) {
    sequence += 1
    part = "ppt/diagrams/wasmoffice-drawing\{sequence}.xml"
    link = "wasmofficeDrawing\{sequence}"
  }
  self.append_chart_xml(
    rels,
    "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{link}\" Type=\"\{diagram_drawing_relationship}\" Target=\"/\{part}\"/>",
    parts,
    created,
    edits,
  )
  self.append_chart_xml(
    "[Content_Types].xml",
    "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{part}\" ContentType=\"application/vnd.ms-office.drawingml.diagramDrawing+xml\"/>",
    parts,
    created,
    edits,
  )
  let tree = Tree::new(model, updated)
  let root = tree.root("dataModel", uri=diagram_uri)
  let extension = "<a:ext xmlns:a=\"\{drawing_uri}\" uri=\"\{diagram_drawing_uri}\"><dsp:dataModelExt xmlns:dsp=\"\{diagram_drawing_uri}\" relId=\"\{link}\" minVer=\"\{diagram_uri}\"/></a:ext>"
  let change = if tree.one(root.id, "extLst", uri=diagram_uri) is Some(list) {
    insertion(list, extension)
  } else {
    insertion(
      root,
      "<dgm:extLst xmlns:dgm=\"\{diagram_uri}\">\{extension}</dgm:extLst>",
    )
  }
  let (next, edit) = updated.edit_source([change])
  edits.push((model, edit))
  (part, next)
}

///|
fn Session::edit_diagram_structure(
  self : Session,
  slide : Slide,
  node : String,
  action : String,
  text : String,
  probe : @layout.TextProbe,
  profile : Map[String, String],
) -> Json raise @failure.Failure {
  guard self.selection.mode == "object" &&
    self.selection.objects is [object_id] &&
    !node.is_empty() &&
    node.length() <= 128 &&
    text.length() <= DiagramLabelUnits &&
    @xml.valid_text(text) &&
    !text.contains("\r") &&
    !text.contains("\n") else {
    @failure.reject(
      "invalid-operation", "Select one SmartArt node and supply a valid label",
    )
  }
  let frame = slide.object(object_id)
  let source = self.diagram_edit_source(frame, self.relationships())
  let reason = source.structure_reason()
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let styles = diagram_part(
    self.opc,
    self.cache,
    source.data,
    "qs",
    "diagramQuickStyle",
    self.parts,
  )
  let colors = diagram_part(
    self.opc,
    self.cache,
    source.data,
    "cs",
    "diagramColors",
    self.parts,
  )
  let model = source.model.tree.part
  let (updated, edit, identities) = diagram_structure_model(
    source, node, action, text,
  )
  let parts = self.parts.copy()
  let created : Map[String, @xml.Document] = Map([])
  let edits = [(model, edit)]
  let (drawing, updated) = match source.drawing {
    Some(drawing) => (drawing.part, updated)
    None => self.diagram_create_cache(source, updated, parts, created, edits)
  }
  parts[model] = updated
  let tree = Tree::new(model, updated)
  let root : Ref = { tree, node: tree.root("dataModel", uri=diagram_uri), }
  let markup = diagram_structure_cache_markup(
    root,
    source,
    frame.geometry.unwrap(),
    styles,
    colors,
    identities,
  )
  self.store_chart_xml(drawing, markup, parts, created, edits)
  let candidate = read_slide(
    self.opc,
    self.main,
    self.cache,
    slide.tree,
    index=self.source_index(slide.tree.part),
    parts~,
    date_time=self.date_time,
    media=self.media,
  )
  guard candidate.object(object_id).kind == "diagram" &&
    candidate.objects.any(item => item.parent == object_id) else {
    @failure.reject(
      "unsupported-style", "SmartArt cache could not be refreshed",
    )
  }
  self.commit_page(
    candidate,
    edits,
    self.selection,
    parts~,
    created_parts=created,
    probe~,
    profile~,
  )
  self.query()
}
