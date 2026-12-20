///|
fn relationship_part(owner : String) -> String {
  let segments = owner.split("/").map(segment => segment.to_owned()).to_array()
  let leaf = segments.pop().unwrap()
  segments.push("_rels")
  segments.push(leaf + ".rels")
  segments.join("/")
}

///|
fn slide_layout(
  opc : @opc.Package,
  owner : String,
  parts : Map[String, @xml.Document],
) -> String? raise @failure.Failure {
  let layout = relation(opc, owner, "slideLayout", parts~)
  guard layout is Some(_) || !parts.contains(relationship_part(owner)) else {
    @failure.reject(
      "malformed-pptx",
      "Invalid slide layout relationship",
      part=owner,
    )
  }
  layout
}

///|
fn relationship_target(
  opc : @opc.Package,
  owner : String,
  id : String,
  kind : String,
  parts : Map[String, @xml.Document],
) -> String? raise @failure.Failure {
  if parts.get(relationship_part(owner)) is Some(document) {
    let root = document.nodes()[0]
    let links = document
      .nodes()
      .filter(node => node.parent == root.id && node.attribute("Id") == Some(id))
    guard links is [link] &&
      link.attribute("Type") == Some(kind) &&
      [None, Some("Internal")].contains(link.attribute("TargetMode")) &&
      link.attribute("Target") is Some(target) else {
      return None
    }
    return Some(@opc.resolve_target(owner, target))
  }
  opc
  .relationships_for(owner)
  .iter()
  .find_first(rel => rel.id == id && rel.kind == kind && !rel.external)
  .map(rel => rel.target)
}

///|
fn Session::replacements(
  self : Session,
  main : Tree,
  slides : Array[Slide],
  parts : Map[String, @xml.Document],
  media~ : Map[String, Bytes] = self.media,
) -> Map[String, Bytes] {
  Map::from_iter(
    self
    .part_updates(main, slides, parts, media)
    .iter()
    .map(pair => (pair.0, pair.1.bytes())),
  )
}

///|
fn Session::part_updates(
  self : Session,
  main : Tree,
  slides : Array[Slide],
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
) -> Map[String, @opc.PartUpdate] {
  let replacements : Map[String, @opc.PartUpdate] = Map([])
  // Restoring created resources must preserve the saved ZIP order across undo/redo.
  let names = parts.keys().to_array()
  names.append(media.keys().to_array())
  names.sort()
  for part in names {
    if media.get(part) is Some(bytes) {
      replacements[part] = RawPart(bytes)
      continue
    }
    let document = parts[part]
    if !document.is_original() || !self.opc.names.contains(part.to_lower()) {
      replacements[part] = XmlPart(document)
    }
  }
  if !main.document.is_original() {
    replacements[main.part] = XmlPart(main.document)
  }
  for slide in slides {
    if !slide.tree.document.is_original() ||
      !self.opc.names.contains(slide.tree.part.to_lower()) {
      replacements[slide.tree.part] = XmlPart(slide.tree.document)
    }
  }
  replacements
}

///|
fn image_content_type(
  opc : @opc.Package,
  part : String,
  parts : Map[String, @xml.Document],
) -> String? raise @failure.Failure {
  if parts.get("[Content_Types].xml") is Some(document) {
    for node in document.nodes() {
      if node.name == "Override" &&
        node.attribute("PartName") == Some("/" + part) {
        return node.attribute("ContentType")
      }
    }
  }
  opc.content_type(part)
}

///|
priv struct RelationshipSnapshot {
  main : Tree
  slides : Array[String]
  parts : Map[String, @xml.Document]
  media : Map[String, Bytes]
  removed : Array[String]
  links : ReadOnlyArray[@opc.Relationship]
  mut masters : ReadOnlyArray[(Tree, String)]?
  mut layouts : ReadOnlyArray[LayoutChoice]?
  mut size_design_checked : Bool
}

///|
fn[T] same_part_values(
  snapshot : Map[String, T],
  current : Map[String, T],
) -> Bool {
  snapshot.length() == current.length() &&
  snapshot
  .iter()
  .all(pair => {
    current
    .get(pair.0)
    .map(value => physical_equal(value, pair.1))
    .unwrap_or(false)
  })
}

///|
fn Session::relationships(
  self : Session,
  parts~ : Map[String, @xml.Document] = self.parts,
) -> ReadOnlyArray[@opc.Relationship] raise @failure.Failure {
  self.relationship_source(parts).links
}

///|
fn Session::relationship_source(
  self : Session,
  parts : Map[String, @xml.Document],
) -> RelationshipSnapshot raise @failure.Failure {
  self.check()
  // Staged copies can change package parts before the committed revision advances.
  if self.relationship_snapshot is Some(snapshot) &&
    physical_equal(snapshot.main, self.main) &&
    snapshot.slides.length() == self.slides.length() &&
    snapshot.slides
    .iter2()
    .iter()
    .all(pair => pair.1 == self.slides[pair.0].tree.part) &&
    same_part_values(snapshot.parts, parts) &&
    same_part_values(snapshot.media, self.media) &&
    snapshot.removed == self.removed {
    return snapshot
  }
  let links = self.opc.relationships(
    replacements=self.replacements(self.main, self.slides, parts),
    removed=self.removed,
    declared=self.external_media.keys().to_array(),
  )
  let snapshot : RelationshipSnapshot = {
    main: self.main,
    slides: self.slides.map(slide => slide.tree.part),
    parts: parts.copy(),
    media: self.media.copy(),
    removed: self.removed.copy(),
    links,
    masters: None,
    layouts: None,
    size_design_checked: false,
  }
  self.relationship_snapshot = Some(snapshot)
  snapshot
}
