///|
let dynamic_metadata_type : String = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheetMetadata+xml"

///|
priv struct DynamicMetadata {
  indices : Set[String]
  index : String
  replacement : (String, Bytes)?
}

///|
fn append_metadata_record(
  document : @xml.Document,
  name : String,
  record : String,
  bucket~ : String = "",
  before~ : Array[String],
) -> @xml.Document raise @failure.Failure {
  let tree = Tree::new(document)
  let root = tree.root("metadata")
  if tree
    .all(root.id, name)
    .iter()
    .find_first(node => {
      bucket.is_empty() || node.attribute("name") == Some(bucket)
    })
    is Some(parent) {
    let count = tree.children
      .get(parent.id)
      .unwrap_or([])
      .iter()
      .filter(child => child.uri == root.uri)
      .count()
    let changes = metadata_changes(parent, [("count", (count + 1).to_string())])
    changes.push(insertion(parent, record))
    return document.edit_source(changes).0
  }
  let prefix = root.qualified[:root.qualified.length() - "metadata".length()].to_owned()
  let attribute = if bucket.is_empty() {
    ""
  } else {
    " name=\"" + bucket + "\""
  }
  let element = "<\{prefix}\{name}\{attribute} count=\"1\">\{record}</\{prefix}\{name}>"
  let change : @xml.SourceChange = if tree.children
    .get(root.id)
    .unwrap_or([])
    .iter()
    .find_first(node => node.uri == root.uri && before.contains(node.name))
    is Some(next) {
    { node: root.id, offset: next.start - root.start, length: 0, xml: element, }
  } else {
    insertion(root, element)
  }
  document.edit_source([change]).0
}

///|
fn read_dynamic_metadata(
  opc : @opc.Package,
  relationships : ReadOnlyArray[@opc.Relationship],
  main : String,
  relationship : String,
) -> DynamicMetadata raise @failure.Failure {
  let links = relationships
    .iter()
    .filter(rel => {
      rel.owner == main && rel.kind == relationship + "sheetMetadata"
    })
    .to_array()
  let indices : Set[String] = Set([])
  if links.is_empty() {
    return { indices, index: "1", replacement: None, }
  }
  guard links is [link] &&
    !link.external &&
    opc.content_type(link.target) == Some(dynamic_metadata_type) else {
    @failure.reject("malformed-xlsx", "Invalid workbook metadata relationship")
  }
  let document = opc.xml(link.target)
  let tree = Tree::new(document)
  let root = tree.root("metadata")
  let types = tree
    .one(root.id, "metadataTypes")
    .map(node => tree.all(node.id, "metadataType"))
    .unwrap_or([])
  let mut type_index = 0
  for i, meta_type in types {
    if meta_type.attribute("name") == Some("XLDAPR") {
      type_index = i + 1
    }
  }
  let future = tree
    .all(root.id, "futureMetadata")
    .iter()
    .find_first(node => node.attribute("name") == Some("XLDAPR"))
    .map(node => tree.all(node.id, "bk"))
    .unwrap_or([])
  let dynamic_future : Set[String] = Set([])
  let mut future_index = ""
  for i, block in future {
    let dynamic = tree
      .all(block.id, "extLst")
      .iter()
      .any(exts => {
        tree
        .all(exts.id, "ext")
        .iter()
        .any(ext => {
          tree.children
          .get(ext.id)
          .unwrap_or([])
          .iter()
          .any(node => {
            node.name == "dynamicArrayProperties" &&
            node.uri ==
            "http://schemas.microsoft.com/office/spreadsheetml/2017/dynamicarray" &&
            ["1", "true"].contains(node.attribute("fDynamic").unwrap_or(""))
          })
        })
      })
    if dynamic {
      future_index = i.to_string()
      dynamic_future.insert(future_index)
    }
  }
  let blocks = tree
    .one(root.id, "cellMetadata")
    .map(node => tree.all(node.id, "bk"))
    .unwrap_or([])
  let mut index = ""
  for i, block in blocks {
    let records = tree.all(block.id, "rc")
    if type_index > 0 &&
      records
      .iter()
      .any(record => {
        record.attribute("t") == Some(type_index.to_string()) &&
        dynamic_future.contains(record.attribute("v").unwrap_or(""))
      }) {
      let entry = (i + 1).to_string()
      indices.insert(entry)
      if records.length() == 1 && index.is_empty() {
        index = entry
      }
    }
  }
  if !index.is_empty() {
    return { indices, index, replacement: None, }
  }
  let p = root.qualified[:root.qualified.length() - "metadata".length()].to_owned()
  let mut next = document
  if type_index == 0 {
    type_index = types.length() + 1
    next = append_metadata_record(
      next,
      "metadataTypes",
      "<\{p}metadataType name=\"XLDAPR\" minSupportedVersion=\"120000\" copy=\"1\" pasteAll=\"1\" pasteValues=\"1\" merge=\"1\" splitFirst=\"1\" rowColShift=\"1\" clearFormats=\"1\" clearComments=\"1\" assign=\"1\" coerce=\"1\" cellMeta=\"1\"/>",
      before=["futureMetadata", "cellMetadata", "valueMetadata", "extLst"],
    )
  }
  if future_index.is_empty() {
    future_index = future.length().to_string()
    next = append_metadata_record(
      next,
      "futureMetadata",
      "<\{p}bk><\{p}extLst><\{p}ext uri=\"{bdbb8cdc-fa1e-496e-a857-3c3f30c029c3}\"><xda:dynamicArrayProperties xmlns:xda=\"http://schemas.microsoft.com/office/spreadsheetml/2017/dynamicarray\" fDynamic=\"1\" fCollapsed=\"0\"/></\{p}ext></\{p}extLst></\{p}bk>",
      bucket="XLDAPR",
      before=["cellMetadata", "valueMetadata", "extLst"],
    )
  }
  next = append_metadata_record(
    next,
    "cellMetadata",
    "<\{p}bk><\{p}rc t=\"\{type_index}\" v=\"\{future_index}\"/></\{p}bk>",
    before=["valueMetadata", "extLst"],
  )
  {
    indices,
    index: (blocks.length() + 1).to_string(),
    replacement: Some((link.target, next.bytes())),
  }
}

///|
fn Session::save_dynamic_metadata(
  self : Session,
  replacements : Map[String, Bytes],
) -> Unit raise @failure.Failure {
  guard self.sheets.any(sheet => {
    sheet.cells.values().any(cell => cell.dynamic_range is Some(_))
  }) else {
    return
  }
  let relationships = self.relationships()
  if relationships
    .iter()
    .any(rel => {
      rel.owner == self.main && rel.kind == relationship_uri + "sheetMetadata"
    }) {
    if self.dynamic_metadata.replacement is Some((part, bytes)) &&
      self.sheets.any(sheet => {
        let tree = Tree::new(sheet.document)
        sheet.cells
        .values()
        .any(cell => {
          cell.dynamic_range is Some(_) &&
          tree.nodes[cell.node].attribute("cm") ==
          Some(self.dynamic_metadata.index)
        })
      }) {
      replacements[part] = bytes
    }
    return
  }
  let segments = self.main.split("/").map(part => part.to_owned()).to_array()
  ignore(segments.pop())
  let prefix = if segments.is_empty() { "" } else { segments.join("/") + "/" }
  let mut part = prefix + "metadata.xml"
  let mut id = "wasmofficeMetadata"
  for i in 1..<=self.budget.entries {
    if !self.opc.names.contains(part.to_lower()) &&
      !self.parts.contains(part) &&
      !relationships.iter().any(rel => rel.owner == self.main && rel.id == id) {
      break
    }
    part = prefix + "metadata" + i.to_string() + ".xml"
    id = "wasmofficeMetadata" + i.to_string()
  }
  guard !self.opc.names.contains(part.to_lower()) &&
    !self.parts.contains(part) &&
    !relationships.iter().any(rel => rel.owner == self.main && rel.id == id) else {
    @failure.reject(
      "limit-exceeded", "Workbook metadata identity budget exceeded",
    )
  }
  for
    (path, markup) in [
      (
        workbook_relations(self.main),
        "<r:Relationship xmlns:r=\"http://schemas.openxmlformats.org/package/2006/relationships\" Id=\"\{id}\" Type=\"\{relationship_uri}sheetMetadata\" Target=\"/\{escaped_attribute(part)}\"/>",
      ),
      (
        "[Content_Types].xml",
        "<ct:Override xmlns:ct=\"http://schemas.openxmlformats.org/package/2006/content-types\" PartName=\"/\{escaped_attribute(part)}\" ContentType=\"\{dynamic_metadata_type}\"/>",
      ),
    ] {
    let document = if replacements.get(path) is Some(bytes) {
      @xml.Document::parse(
        bytes,
        path,
        self.budget.xml_depth,
        self.budget.entry_bytes,
      )
    } else {
      self.part_xml(path)
    }
    replacements[path] = document.edit_source([
      insertion(document.nodes()[0], markup),
    ]).0.bytes()
  }
  replacements[part] = dynamic_metadata_xml
}

///|
let dynamic_metadata_xml : Bytes = b"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><metadata xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:xda=\"http://schemas.microsoft.com/office/spreadsheetml/2017/dynamicarray\"><metadataTypes count=\"1\"><metadataType name=\"XLDAPR\" minSupportedVersion=\"120000\" copy=\"1\" pasteAll=\"1\" pasteValues=\"1\" merge=\"1\" splitFirst=\"1\" rowColShift=\"1\" clearFormats=\"1\" clearComments=\"1\" assign=\"1\" coerce=\"1\" cellMeta=\"1\"/></metadataTypes><futureMetadata name=\"XLDAPR\" count=\"1\"><bk><extLst><ext uri=\"{bdbb8cdc-fa1e-496e-a857-3c3f30c029c3}\"><xda:dynamicArrayProperties fDynamic=\"1\" fCollapsed=\"0\"/></ext></extLst></bk></futureMetadata><cellMetadata count=\"1\"><bk><rc t=\"1\" v=\"0\"/></bk></cellMetadata></metadata>"
