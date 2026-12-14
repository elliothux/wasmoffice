///|
fn check_external_hyperlink(target : String) -> Unit raise @failure.Failure {
  guard target.length() <= 2048 else {
    @failure.reject(
      "invalid-operation", "Hyperlink address exceeds 2048 UTF-16 units",
    )
  }
  let lower = target.to_lower()
  let prefix = if lower.has_prefix("https://") {
    8
  } else if lower.has_prefix("http://") {
    7
  } else if lower.has_prefix("mailto:") {
    7
  } else {
    0
  }
  guard prefix > 0 &&
    target.length() > prefix &&
    @xml.valid_text(target) &&
    target
    .iter()
    .all(c => {
      !c.is_whitespace() && c.to_int() > 32 && c.to_int() != 127 && c != '\\'
    }) else {
    @failure.reject(
      "invalid-operation", "Hyperlink requires a bounded HTTP, HTTPS or mailto address",
    )
  }
}

///|
fn hyperlink_properties(object : Object) -> Ref raise @failure.Failure {
  let kind = if object.source.node.name == "cxnSp" {
    "nvCxnSpPr"
  } else if object.source.node.name == "graphicFrame" {
    "nvGraphicFramePr"
  } else {
    match object.kind {
      "image" => "nvPicPr"
      "group" => "nvGrpSpPr"
      _ => "nvSpPr"
    }
  }
  object.source
  .child(kind, uri=presentation_uri)
  .bind(nv => nv.child("cNvPr", uri=presentation_uri))
  .unwrap_or_error(
    @failure.Failure(
      code="protected-content",
      part=object.source.tree.part,
      offset=-1,
      message="Missing object hyperlink properties",
    ),
  )
}

///|
fn hyperlink_color_metadata(
  source : Ref,
  children : Array[@xml.Node],
) -> String? {
  let tree = source.tree
  guard children is [list] &&
    list.uri == drawing_uri &&
    list.name == "extLst" &&
    list.attributes.is_empty() &&
    list.text.trim().is_empty() &&
    tree.children.get(list.id).unwrap_or([]) is [extension] &&
    extension.uri == drawing_uri &&
    extension.name == "ext" &&
    extension.text.trim().is_empty() &&
    extension.attributes.length() == 1 &&
    extension.attribute("uri") == Some("{A12FA001-AC4F-418D-AE19-62706E023703}") &&
    tree.children.get(extension.id).unwrap_or([]) is [color] else {
    return None
  }
  guard color.uri ==
    "http://schemas.microsoft.com/office/drawing/2018/hyperlinkcolor" &&
    color.name == "hlinkClr" &&
    color.attributes.length() == 1 &&
    color.attribute("val") is Some("tx" | "hlink") &&
    color.text.trim().is_empty() &&
    tree.children.get(color.id).unwrap_or([]).is_empty() else {
    return None
  }
  color.attribute("val")
}

///|
fn hyperlink_node(
  properties : Ref,
  hover~ : Bool = false,
  read_color_metadata~ : Bool = false,
) -> @xml.Node? raise @failure.Failure {
  let node = properties.child(
    if hover {
      "hlinkMouseOver"
    } else {
      "hlinkClick"
    },
  )
  guard node is Some(source) else { return None }
  let raw = source.tree.document.source()[source.node.start:source.node.end]
  let children = source.tree.children.get(source.node.id).unwrap_or([])
  guard source.node.attributes.all(a => {
      (a.uri == relationship_uri && a.name == "id") ||
      (
        a.uri.is_empty() &&
        ["action", "tooltip", "tgtFrame", "history", "highlightClick", "endSnd"].contains(
          a.name,
        )
      )
    }) &&
    (
      children.is_empty() ||
      (
        read_color_metadata &&
        hyperlink_color_metadata(source, children) is Some(_)
      )
    ) &&
    source.node.text.is_empty() &&
    !raw.contains("<!--") &&
    !raw.contains("<?") else {
    @failure.reject(
      "protected-content", "Extended hyperlink actions are protected",
    )
  }
  for name in ["history", "highlightClick", "endSnd"] {
    ignore(flag(source.node, name))
  }
  Some(source.node)
}

///|
fn Session::read_hyperlink(
  self : Session,
  object : Object,
  links : ReadOnlyArray[@opc.Relationship],
) -> (String, String)? raise @failure.Failure {
  self.read_hyperlink_at(
    Some(hyperlink_properties(object)),
    object.source.tree.part,
    links,
  )
}

///|
const UnresolvedStaticHyperlink : String = "Unresolved hyperlink relationship"

///|
fn Session::read_hyperlink_at(
  self : Session,
  properties : Ref?,
  owner : String,
  links : ReadOnlyArray[@opc.Relationship],
  hover~ : Bool = false,
  read_color_metadata~ : Bool = false,
) -> (String, String)? raise @failure.Failure {
  guard properties is Some(properties) &&
    hyperlink_node(properties, hover~, read_color_metadata~) is Some(node) else {
    return None
  }
  let id = node.attribute("id", uri=relationship_uri).unwrap_or("")
  let action = node.attribute("action").unwrap_or("")
  if id.is_empty() && action == "ppaction://noaction" {
    return None
  }
  if action.has_prefix("ppaction://hlinkshowjump?jump=") {
    let target = action["ppaction://hlinkshowjump?jump=".length():].to_owned()
    guard navigation_action(target) else {
      @failure.reject("protected-content", "Unsupported navigation action")
    }
    return Some(("action", target))
  }
  guard links.iter().find_first(link => link.owner == owner && link.id == id)
    is Some(link) else {
    let reason = if action.is_empty() || action == "ppaction://hlinksldjump" {
      UnresolvedStaticHyperlink
    } else {
      "Unsupported hyperlink target or action"
    }
    @failure.reject("protected-content", reason)
  }
  if link.external &&
    link.kind == relationship_uri + "/hyperlink" &&
    action.is_empty() {
    check_external_hyperlink(link.target)
    Some(("external", link.target))
  } else if !link.external &&
    [relationship_uri + "/slide", relationship_uri + "/hyperlink"].contains(
      link.kind,
    ) &&
    action == "ppaction://hlinksldjump" &&
    self.slides.any(slide => slide.tree.part == link.target) {
    Some(("slide", link.target))
  } else {
    @failure.reject(
      "protected-content", "Unsupported hyperlink target or action",
    )
  }
}

///|
fn Session::hyperlink_query(
  self : Session,
  object : Object,
  links : ReadOnlyArray[@opc.Relationship],
) -> Json {
  try {
    let value = self.read_hyperlink(object, links)
    {
      "value": value
      .map(pair => {
        let result : Json = { "kind": pair.0, "target": pair.1 }
        result
      })
      .unwrap_or(Json::null()),
      "reason": self.object_edit_reason(object, "hyperlink"),
    }
  } catch {
    @failure.Failure(message~, ..) =>
      { "value": Json::null(), "reason": Json(message) }
  }
}

///|
fn Session::set_object_hyperlink(
  self : Session,
  kind : String,
  target : String,
) -> Json raise @failure.Failure {
  guard self.selection.mode == "object" && self.selection.objects is [id] else {
    @failure.reject(
      "invalid-operation", "Hyperlink editing requires one selected object",
    )
  }
  self.check_hyperlink_target(kind, target)
  let original = self.current()
  let object = original.object(id)
  let reason = self.object_edit_reason(object, "hyperlink")
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  let links = self.relationships()
  let value = self.read_hyperlink(object, links)
  let next = if kind == "none" { None } else { Some((kind, target)) }
  if value == next {
    return self.query()
  }
  let properties = hyperlink_properties(object)
  let node = hyperlink_node(properties)
  let parts = self.parts.copy()
  let created : Map[String, @xml.Document] = Map([])
  let edits : Array[(String, @xml.Edit)] = []
  let relation = if kind == "none" || kind == "action" {
    ""
  } else {
    self.hyperlink_relationship(
      original.tree.part,
      kind,
      target,
      links,
      parts,
      created,
      edits,
    )
  }
  let markup = hyperlink_markup(node, kind, relation, target~)
  let (document, edit) = original.tree.document.edit_source([
    paint_child_change(properties, node, markup, ["hlinkMouseOver", "extLst"]),
  ])
  let candidate = read_slide(
    self.opc,
    self.main,
    self.cache,
    Tree::new(original.tree.part, document),
    index=self.source_index(original.tree.part),
    date_time=self.date_time,
    parts~,
    media=self.media,
  )
  edits.push((original.tree.part, edit))
  self.commit_page(
    candidate,
    edits,
    self.selection,
    parts~,
    created_parts=created,
  )
  self.query()
}

///|
fn Session::check_hyperlink_target(
  self : Session,
  kind : String,
  target : String,
) -> Unit raise @failure.Failure {
  guard ["none", "external", "slide", "action"].contains(kind) &&
    (kind != "none" || target.is_empty()) else {
    @failure.reject("invalid-operation", "Invalid hyperlink kind")
  }
  if kind == "external" {
    check_external_hyperlink(target)
  }
  if kind == "slide" {
    ignore(self.index(target))
  }
  if kind == "action" && !navigation_action(target) {
    @failure.reject("invalid-operation", "Unknown slide navigation action")
  }
}

///|
fn Session::hyperlink_relationship(
  self : Session,
  owner : String,
  kind : String,
  target : String,
  links : ReadOnlyArray[@opc.Relationship],
  parts : Map[String, @xml.Document],
  created : Map[String, @xml.Document],
  edits : Array[(String, @xml.Edit)],
) -> String raise @failure.Failure {
  let external = kind == "external"
  let relation_kind = relationship_uri +
    (if external { "/hyperlink" } else { "/slide" })
  let path = relationship_part(owner)
  let present = self.parts.contains(path) ||
    self.opc.names.contains(path.to_lower())
  let source = parts
    .get(path)
    .unwrap_or_else(() => {
      if present {
        self.part_document(path)
      } else {
        @xml.Document::parse(
          b"<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"/>",
          path,
          self.budget.xml_depth,
          self.budget.entry_bytes,
        )
      }
    })
  let destination = if external { target } else { "/" + target }
  let existing = links
    .iter()
    .find_first(link => {
      link.owner == owner &&
      link.kind == relation_kind &&
      link.external == external &&
      link.target == target
    })
  let relation = if existing is Some(link) {
    link.id
  } else if source
    .nodes()
    .iter()
    .find_first(node => {
      node.name == "Relationship" &&
      node.attribute("Type") == Some(relation_kind) &&
      node.attribute("Target") == Some(destination) &&
      (node.attribute("TargetMode") == Some("External")) == external
    })
    is Some(node) {
    node.attribute("Id").unwrap()
  } else {
    let mut sequence = 1
    let ids : Set[String] = Set(
      source.nodes().filter_map(node => node.attribute("Id")),
    )
    while ids.contains("odLink\{sequence}") {
      sequence += 1
      guard sequence <= 16384 else {
        @failure.reject("limit-exceeded", "Hyperlink identities exhausted")
      }
    }
    let id = "odLink\{sequence}"
    let mode = if external { " TargetMode=\"External\"" } else { "" }
    let (document, edit) = source.edit_source([
      insertion(
        source.nodes()[0],
        "<Relationship xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{id}\" Type=\"\{relation_kind}\" Target=\"\{xml_attribute(destination)}\"\{mode}/>",
      ),
    ])
    parts[path] = document
    if present {
      edits.push((path, edit))
    } else {
      created[path] = document
    }
    id
  }
  relation
}

///|
fn hyperlink_markup(
  node : @xml.Node?,
  kind : String,
  relation : String,
  target~ : String,
  hover~ : Bool = false,
) -> String raise @failure.Failure {
  if kind == "none" {
    return ""
  }
  let metadata = StringBuilder()
  if node is Some(node) {
    for attribute in node.attributes {
      if attribute.uri.is_empty() && attribute.name != "action" {
        metadata.write_string(
          " \{attribute.name}=\"\{xml_attribute(attribute.value)}\"",
        )
      }
    }
  }
  let action = if kind == "external" {
    ""
  } else if kind == "action" {
    " action=\"ppaction://hlinkshowjump?jump=\{target}\""
  } else {
    " action=\"ppaction://hlinksldjump\""
  }
  let name = if hover { "hlinkMouseOver" } else { "hlinkClick" }
  "<a:\{name} xmlns:a=\"\{drawing_uri}\" xmlns:r=\"\{relationship_uri}\" r:id=\"\{relation}\"\{action}\{metadata.to_string()}/>"
}

///|
fn navigation_action(target : String) -> Bool {
  [
    "firstslide", "lastslide", "nextslide", "previousslide", "lastslideviewed", "endshow",
  ].contains(target)
}

///|
/// Follows the selected internal link in the editor without changing revision or source history.
pub fn Session::follow_hyperlink(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_idle()
  guard self.selection.objects is [id] else {
    @failure.reject(
      "invalid-operation", "Select one linked object or text range",
    )
  }
  let object = self.current().object(id)
  let links = self.relationships()
  let value = if self.selection.mode == "text" {
    let values = text_hyperlink_spans(object, self.selection).map(span => {
      self.read_hyperlink_at(span.properties(), object.source.tree.part, links)
    })
    let value = values.get(0).unwrap_or(None)
    guard values.all(other => other == value) else {
      @failure.reject(
        "invalid-operation", "Selected text contains different links",
      )
    }
    value
  } else {
    self.read_hyperlink(object, links)
  }
  guard value is Some((kind, target)) else {
    @failure.reject("invalid-operation", "Selection has no internal link")
  }
  let index = self.index(self.selection.slide)
  let destination = if kind == "slide" {
    self.index(target)
  } else if kind == "action" {
    match target {
      "firstslide" => 0
      "lastslide" => self.slides.length() - 1
      "nextslide" => (index + 1).min(self.slides.length() - 1)
      "previousslide" => (index - 1).max(0)
      "lastslideviewed" | "endshow" =>
        @failure.reject(
          "invalid-operation", "This navigation action requires a slideshow",
        )
      _ =>
        @failure.reject("invalid-operation", "Unknown slide navigation action")
    }
  } else {
    @failure.reject(
      "invalid-operation", "External links require explicit host navigation",
    )
  }
  if destination == index {
    let result = self.query()
    (self.source_checkpoint)()
    result
  } else {
    self.select(
      revision,
      self.slides[destination].tree.part,
      "",
      "object",
      0,
      0,
    )
  }
}
