///|
let control_store_properties = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/customXmlProps"

///|
let control_store_uri = "http://schemas.openxmlformats.org/officeDocument/2006/customXml"

///|
priv struct ControlStoreTarget {
  part : String
  node : Int32
}

///|
fn WordTree::control_binding(
  self : WordTree,
  control : ContentControl,
) -> Int32? {
  control.properties.bind(id => self.child(id, "dataBinding"))
}

///|
fn control_binding_name(
  step : StringView,
  namespaces : ReadOnlyArray[(String, String)],
) -> (String, String, Int32)? {
  let index = step.find("[")
  let name = step[:index.unwrap_or(step.length())]
  let position = if index is Some(index) {
    guard step.has_suffix("]") && index + 2 < step.length() else { return None }
    let ordinal = step[index + 1:step.length() - 1]
    guard ordinal.iter().all(Char::is_ascii_digit) else { return None }
    @string.parse_int(ordinal) catch {
      _ => return None
    }
  } else {
    1
  }
  guard position > 0 && !name.is_empty() else { return None }
  if name.split(":").to_array() is [prefix, local_name] {
    namespaces
    .iter()
    .find_first(mapping => mapping.0[:] == prefix)
    .map(mapping => (mapping.1, local_name.to_owned(), position))
  } else {
    Some(("", name.to_owned(), position))
  }
}

///|
fn bound_control_leaf(
  document : @xml.Document,
  path : String,
  mappings : String,
) -> Int32? raise @failure.Failure {
  guard path.length() <= 4096 &&
    mappings.length() <= 8192 &&
    path.has_prefix("/") else {
    return None
  }
  let source = @utf8.encode("<namespaces " + mappings + "/>")
  let scope = @xml.Document::parse(source, document.part(), 2, 32768) catch {
    _ => return None
  }
  guard scope.nodes() is [root] &&
    root.name == "namespaces" &&
    root.attributes.is_empty() &&
    root.empty else {
    return None
  }
  let steps = path[1:].split("/").to_array()
  guard !steps.is_empty() && steps.length() <= 32 else { return None }
  if steps.last() is Some("text()" | "text()[1]") {
    ignore(steps.pop())
  }
  let mut choices = [document.nodes()[0]]
  let mut selected = None
  for step in steps {
    guard control_binding_name(step, root.namespaces)
      is Some((uri, name, position)) else {
      return None
    }
    selected = choices
      .iter()
      .filter(node => node.name == name && node.uri == uri)
      .drop(position - 1)
      .next()
    guard selected is Some(node) else { return None }
    choices = document.children(node.id)
  }
  guard choices.is_empty() &&
    selected is Some(node) &&
    (
      node.empty ||
      !document.source_view(node.opening_end, node.closing_start).contains("<")
    ) else {
    return None
  }
  Some(node.id)
}

///|
fn Session::control_stores(
  self : Session,
) -> Map[String, String?] raise @failure.Failure {
  let relations = self.relationships()
  let items : Set[String] = Set([])
  for relationship in relations {
    if !relationship.external &&
      relationship.owner == self.main &&
      relationship.kind == custom_xml_relationship {
      items.insert(relationship.target)
    }
  }
  let stores = Map([])
  for relationship in relations {
    if relationship.external ||
      relationship.kind != control_store_properties ||
      !items.contains(relationship.owner) {
      continue
    }
    let properties = self.part_xml(relationship.target) catch { _ => continue }
    let root = properties.nodes()[0]
    if root.uri == control_store_uri &&
      root.name == "datastoreItem" &&
      root.attribute("itemID", uri=control_store_uri) is Some(id) {
      let id = id.to_upper()
      stores[id] = if stores.contains(id) {
        None
      } else {
        Some(relationship.owner)
      }
    }
  }
  stores
}

///|
fn Session::control_store_target(
  self : Session,
  tree : WordTree,
  control : ContentControl,
  binding : Int32,
  stores : Map[String, String?],
  parts : Map[String, @xml.Document],
) -> ControlStoreTarget? raise @failure.Failure {
  let node = tree.nodes[binding]
  guard control.kind == "text" &&
    node.attribute("storeItemID", uri=word_uri) is Some(store) &&
    node.attribute("xpath", uri=word_uri) is Some(path) &&
    stores.get(store.to_upper()) is Some(Some(part)) else {
    return None
  }
  let document = parts.get(part).unwrap_or_else(() => self.part_xml(part))
  let mappings = node.attribute("prefixMappings", uri=word_uri).unwrap_or("")
  bound_control_leaf(document, path, mappings).map(node => { part, node, })
}

///|
fn replace_control_store_text(
  document : @xml.Document,
  id : Int32,
  text : String,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let node = document.node(id)
  let text = @xml.escape_text(text.replace_all(old="\u2028", new="\n"))
  document.edit_source([
    if node.empty {
      {
        node: id,
        offset: node.opening_end - node.start - 2,
        length: 2,
        xml: ">" + text + "</" + node.qualified + ">",
      }
    } else {
      {
        node: id,
        offset: node.opening_end - node.start,
        length: node.closing_start - node.opening_end,
        xml: text,
      }
    },
  ])
}
