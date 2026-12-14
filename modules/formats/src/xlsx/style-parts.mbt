///|
fn Session::styles_part(
  self : Session,
  parts : Map[String, @xml.Document],
) -> String? raise @failure.Failure {
  let document = parts
    .get(workbook_relations(self.main))
    .unwrap_or_else(() => self.opc.xml(workbook_relations(self.main)))
  let root = document.nodes()[0]
  let links = document
    .nodes()
    .filter(node => {
      node.parent == root.id &&
      node.attribute("Type") == Some(relationship_uri + "styles")
    })
  guard links.length() <= 1 else {
    @failure.reject("malformed-xlsx", "Multiple style owners")
  }
  guard links.get(0) is Some(link) else { return None }
  guard link.attribute("TargetMode") != Some("External") else {
    @failure.reject("malformed-xlsx", "External cell styles")
  }
  Some(@opc.resolve_target(self.main, link.attribute("Target").unwrap_or("")))
}

///|
fn Session::styles_from_parts(
  self : Session,
  parts : Map[String, @xml.Document],
) -> Array[CellStyle] raise @failure.Failure {
  guard self.styles_part(parts) is Some(part) else { return [default_style()] }
  read_styles(
    Tree::new(parts.get(part).unwrap_or_else(() => self.opc.xml(part))),
    self.theme,
  )
}

///|
fn Session::differential_font_formats(
  self : Session,
  parts : Map[String, @xml.Document],
) -> Array[CellFormat] raise @failure.Failure {
  guard self.styles_part(parts) is Some(part) else { return [] }
  let tree = Tree::new(parts.get(part).unwrap_or_else(() => self.opc.xml(part)))
  let root = tree.root("styleSheet")
  guard tree.one(root.id, "dxfs") is Some(dxfs) else { return [] }
  let formats : Array[CellFormat] = []
  for node in tree.all(dxfs.id, "dxf") {
    guard tree.one(node.id, "font") is Some(_) else { continue }
    let format = conditional_style(tree, node, self.theme) catch {
      _ => continue
    }
    if format.family is Some(_) ||
      format.bold is Some(_) ||
      format.italic is Some(_) {
      formats.push(format)
    }
  }
  formats
}
