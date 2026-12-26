///|
fn Session::part_xml(
  self : Session,
  name : String,
) -> @xml.Document raise @failure.Failure {
  ignore(self.document())
  if name == self.main {
    return self.document()
  }
  match self.parts.get(name) {
    Some(document) => document
    None => self.opc.xml(name)
  }
}

///|
fn Session::replacements(
  self : Session,
  document : @xml.Document,
  parts : Map[String, @xml.Document],
  media~ : Map[String, Bytes] = self.media,
) -> Map[String, Bytes] {
  Map::from_iter(
    self
    .part_updates(document, parts, media)
    .iter()
    .map(pair => (pair.0, pair.1.bytes())),
  )
}

///|
fn Session::part_updates(
  self : Session,
  document : @xml.Document,
  parts : Map[String, @xml.Document],
  media : Map[String, Bytes],
) -> Map[String, @opc.PartUpdate] {
  let replacements : Map[String, @opc.PartUpdate] = Map([])
  for name, bytes in media {
    replacements[name] = RawPart(bytes)
  }
  for name, document in parts {
    if !document.is_original() || !self.opc.names.contains(name.to_lower()) {
      replacements[name] = XmlPart(document)
    }
  }
  if !document.is_original() {
    replacements[self.main] = XmlPart(document)
  }
  replacements
}

///|
fn Session::relationships(
  self : Session,
) -> ReadOnlyArray[@opc.Relationship] raise @failure.Failure {
  ignore(self.document())
  let replacements = self.media.copy()
  for name, document in self.parts {
    let added = !self.opc.names.contains(name.to_lower())
    if added ||
      (
        !document.is_original() &&
        (name.to_lower().has_suffix(".rels") || name == "[Content_Types].xml")
      ) {
      replacements[name] = document.bytes()
    }
  }
  self.opc.relationships(replacements~, removed=self.removed)
}

///|
fn append_part_xml(
  document : @xml.Document,
  markup : String,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let root = document.nodes()[0]
  let change : @xml.SourceChange = if root.empty {
    {
      node: root.id,
      offset: root.opening_end - root.start - 2,
      length: 1,
      xml: ">" + markup + "</" + root.qualified,
    }
  } else {
    {
      node: root.id,
      offset: root.closing_start - root.start,
      length: 0,
      xml: markup,
    }
  }
  document.edit_source([change])
}

///|
fn xml_part_edit_bytes(
  edits : Map[String, Array[@xml.Edit]],
  created : Map[String, @xml.Document],
) -> Int32 raise @failure.Failure {
  let mut bytes = 0
  for _, steps in edits {
    for edit in steps {
      let count = edit_bytes(edit)
      guard count <= history_byte_limit - bytes else {
        @failure.reject(
          "limit-exceeded", "XML part edit exceeds history budget",
        )
      }
      bytes += count
    }
  }
  for _, document in created {
    let count = document.source().length() * 2
    guard count <= history_byte_limit - bytes else {
      @failure.reject("limit-exceeded", "XML part edit exceeds history budget")
    }
    bytes += count
  }
  bytes
}

///|
fn Session::ensure_relationship_type(
  self : Session,
  path : String,
  parts : Map[String, @xml.Document],
  edits : Map[String, Array[@xml.Edit]],
) -> Unit raise @failure.Failure {
  let kind = "application/vnd.openxmlformats-package.relationships+xml"
  if self.opc.content_type(path) == Some(kind) {
    return
  }
  let types = self.opc.names["[content_types].xml"]
  let original = parts.get(types).unwrap_or_else(() => self.part_xml(types))
  // A new relationship part is already covered by the package's rels default.
  // Package.content_type only indexes parts that existed when it was opened.
  let nodes = original.nodes()
  if !nodes.any(node => {
      node.name == "Override" &&
      node.attribute("PartName").map(name => name.to_lower()) ==
      Some("/" + path.to_lower())
    }) &&
    nodes.any(node => {
      node.name == "Default" &&
      node.attribute("Extension").map(name => name.to_lower()) == Some("rels") &&
      node.attribute("ContentType") == Some(kind)
    }) {
    return
  }
  let (document, edit) = append_part_xml(
    original,
    "<Override xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{property_attribute(path)}\" ContentType=\"\{kind}\"/>",
  )
  parts[types] = document
  edits.get_or_init(types, () => []).push(edit)
}
