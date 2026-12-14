///|
let presentation_uri = "http://schemas.openxmlformats.org/presentationml/2006/main"

///|
let drawing_uri = "http://schemas.openxmlformats.org/drawingml/2006/main"

///|
let relationship_uri = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

///|
/// Metadata from immutable original parts. Edited XML and media take precedence.
priv struct SourceCache {
  trees : Map[String, Tree]
  tiff_sizes : Map[String, (Int32, Int32)?]
  mut table_styles : Map[String, Ref]?
  mut table_style_link : (String, String?)?
  mut pending_tiff : String?
}

///|
fn SourceCache::new() -> SourceCache {
  {
    trees: Map([]),
    tiff_sizes: Map([]),
    table_styles: None,
    table_style_link: None,
    pending_tiff: None,
  }
}

///|
priv struct Tree {
  part : String
  document : @xml.Document
  nodes : TreeNodes
  children : TreeChildren
  ambiguous_ids : Map[Int32, String]
  mut size_checked : Bool
  mut shape_references : Array[(@xml.Node, String)]?
}

///|
fn Tree::new(
  part : String,
  document : @xml.Document,
  diagram~ : Bool = false,
) -> Tree {
  let nodes : TreeNodes = { document, diagram, }
  {
    part,
    document,
    nodes,
    children: { nodes, cache: Map([]), },
    ambiguous_ids: Map([]),
    size_checked: false,
    shape_references: None,
  }
}

///|
priv struct TreeNodes {
  document : @xml.Document
  diagram : Bool
}

///|
fn TreeNodes::normalize(self : TreeNodes, node : @xml.Node) -> @xml.Node {
  if self.diagram && node.uri == diagram_drawing_uri {
    { ..node, uri: presentation_uri, }
  } else {
    node
  }
}

///|
fn TreeNodes::get(self : TreeNodes, id : Int32) -> @xml.Node? {
  self.document.find_node(id).map(node => self.normalize(node))
}

///|
#alias("_[_]")
fn TreeNodes::at(self : TreeNodes, id : Int32) -> @xml.Node {
  self.get(id).unwrap()
}

///|
priv struct TreeChildren {
  nodes : TreeNodes
  cache : Map[Int32, Array[@xml.Node]]
}

///|
fn TreeChildren::get(self : TreeChildren, id : Int32) -> Array[@xml.Node]? {
  let nodes = self.cache.get_or_init(id, () => {
    let nodes = if id == -1 {
      [self.nodes.document.nodes()[0]]
    } else {
      self.nodes.document.children(id) catch {
        _ => []
      }
    }
    if self.nodes.diagram {
      nodes.map(node => self.nodes.normalize(node))
    } else {
      nodes
    }
  })
  if nodes.is_empty() {
    None
  } else {
    Some(nodes)
  }
}

///|
#alias("_[_]")
fn TreeChildren::at(self : TreeChildren, id : Int32) -> Array[@xml.Node] {
  self.get(id).unwrap()
}

///|
fn Tree::shape_references(self : Tree) -> Array[(@xml.Node, String)] {
  if self.shape_references is Some(references) {
    return references
  }
  let references = []
  for node in self.document.nodes() {
    for attribute in node.attributes {
      if attribute.name is ("spid" | "spId" | "shapeId" | "shapeIdRef") ||
        (node.name is ("stCxn" | "endCxn") && attribute.name == "id") {
        references.push((node, attribute.value))
      }
    }
  }
  self.shape_references = Some(references)
  references
}

///|
fn Tree::all(
  self : Tree,
  parent : Int32,
  name : String,
  uri~ : String = drawing_uri,
) -> Array[@xml.Node] {
  self.children
  .get(parent)
  .unwrap_or([])
  .filter(node => node.name == name && node.uri == uri)
}

///|
fn Tree::one(
  self : Tree,
  parent : Int32,
  name : String,
  uri~ : String = drawing_uri,
) -> @xml.Node? raise @failure.Failure {
  let mut found = None
  for node in self.children.get(parent).unwrap_or([]) {
    if node.name == name && node.uri == uri {
      guard found is None else {
        @failure.reject("malformed-pptx", "Duplicate " + name, part=self.part)
      }
      found = Some(node)
    }
  }
  found
}

///|
fn Tree::required(
  self : Tree,
  parent : Int32,
  name : String,
  uri~ : String = drawing_uri,
) -> @xml.Node raise @failure.Failure {
  self
  .one(parent, name, uri~)
  .unwrap_or_error(
    @failure.Failure(
      code="malformed-pptx",
      part=self.part,
      offset=-1,
      message="Missing " + name,
    ),
  )
}

///|
fn Tree::root(
  self : Tree,
  name : String,
  uri~ : String = presentation_uri,
) -> @xml.Node raise @failure.Failure {
  let root = self.document.nodes()[0]
  guard root.name == name && root.uri == uri else {
    @failure.reject(
      "unsupported-pptx",
      "Expected Transitional " + name,
      part=self.part,
    )
  }
  root
}

///|
fn number(
  value : String,
  low : Double,
  high : Double,
) -> Double raise @failure.Failure {
  let parsed = @string.parse_double(value) catch {
    _ =>
      @failure.reject("malformed-pptx", "Invalid numeric attribute: " + value)
  }
  guard !parsed.is_nan() &&
    !parsed.is_inf() &&
    parsed == parsed.floor() &&
    parsed >= low &&
    parsed <= high else {
    @failure.reject(
      "malformed-pptx",
      "Numeric attribute \{parsed} outside bounds \{low} through \{high}",
    )
  }
  parsed
}

///|
fn flag(
  node : @xml.Node,
  key : String,
  default~ : Bool = false,
) -> Bool raise @failure.Failure {
  match node.attribute(key) {
    None => default
    Some("1" | "true") => true
    Some("0" | "false") => false
    _ => @failure.reject("malformed-pptx", "Invalid boolean attribute")
  }
}

///|
fn relation(
  opc : @opc.Package,
  owner : String,
  kind : String,
  parts~ : Map[String, @xml.Document] = Map([]),
) -> String? raise @failure.Failure {
  if parts.get(relationship_part(owner)) is Some(document) {
    let root = document.nodes()[0]
    let links = document
      .nodes()
      .filter(node => {
        node.parent == root.id &&
        node.attribute("Type") == Some(relationship_uri + "/" + kind)
      })
    guard links.length() <= 1 else {
      @failure.reject(
        "malformed-pptx",
        "Invalid " + kind + " relationship",
        part=owner,
      )
    }
    return links
      .get(0)
      .map(link => {
        guard [None, Some("Internal")].contains(link.attribute("TargetMode")) &&
          link.attribute("Target") is Some(target) else {
          @failure.reject(
            "malformed-pptx",
            "Invalid " + kind + " relationship",
            part=owner,
          )
        }
        @opc.resolve_target(owner, target)
      })
  }
  let links = opc
    .relationships_for(owner)
    .iter()
    .filter(rel => rel.kind == relationship_uri + "/" + kind)
    .collect()
  guard links.length() <= 1 && links.all(link => !link.external) else {
    @failure.reject(
      "malformed-pptx",
      "Invalid " + kind + " relationship",
      part=owner,
    )
  }
  links.get(0).map(link => link.target)
}

///|
fn load_tree(
  opc : @opc.Package,
  cache : SourceCache,
  part : String,
  parts~ : Map[String, @xml.Document] = Map([]),
) -> Tree raise @failure.Failure {
  if parts.get(part) is Some(document) {
    return Tree::new(part, document)
  }
  if cache.trees.get(part) is Some(tree) {
    return tree
  }
  guard cache.trees.length() < 2048 else {
    @failure.reject("limit-exceeded", "PPTX dependency count exceeds budget")
  }
  let tree = Tree::new(part, opc.xml(part))
  let ids : Map[String, Int32] = Map([])
  let alternate_ids : Set[Int32] = Set([])
  let slide_tree = tree.document
    .nodes()
    .get(0)
    .map(root => {
      root.uri == presentation_uri &&
      ["sld", "sldLayout", "sldMaster"].contains(root.name)
    })
    .unwrap_or(false)
  for node in tree.document.nodes() {
    if node.uri == TransitionMarkupUri && node.name == "AlternateContent" {
      let source : Ref = { tree, node, }
      if source.chart_ex_alternate() is Some((_, fallback)) {
        let identity = tree.required(
          tree.required(fallback.id, "nvPicPr", uri=presentation_uri).id,
          "cNvPr",
          uri=presentation_uri,
        )
        alternate_ids.insert(identity.id)
      }
    }
    if node.uri == presentation_uri && node.name == "cNvPr" {
      if alternate_ids.contains(node.id) {
        continue
      }
      let id = source_identity(node.attribute("id").unwrap_or(""))
      if ids.get(id) is Some(first) {
        guard slide_tree else {
          @failure.reject("malformed-pptx", "Duplicate object identity", part~)
        }
        tree.ambiguous_ids[first] = "\{id}~\{first}"
        tree.ambiguous_ids[node.id] = "\{id}~\{node.id}"
      } else {
        ids[id] = node.id
      }
    }
  }
  cache.trees[part] = tree
  tree
}

///|
fn Tree::shape_identity(
  self : Tree,
  node : @xml.Node,
) -> String raise @failure.Failure {
  self.ambiguous_ids
  .get(node.id)
  .unwrap_or_else(() => source_identity(node.attribute("id").unwrap_or("")))
}

///|
fn source_identity(value : String) -> String raise @failure.Failure {
  guard !value.is_empty() && value.iter().all(ch => ch >= '0' && ch <= '9') else {
    @failure.reject("malformed-pptx", "Invalid numeric identity")
  }
  number(value, 0, 4294967295).to_int64().to_string()
}

///|
priv struct Ref {
  tree : Tree
  node : @xml.Node
}

///|
fn Ref::child(
  self : Ref,
  name : String,
  uri~ : String = drawing_uri,
) -> Ref? raise @failure.Failure {
  self.tree
  .one(self.node.id, name, uri~)
  .map(node => { tree: self.tree, node, })
}

///|
fn children(
  chain : Array[Ref],
  name : String,
  uri~ : String = drawing_uri,
) -> Array[Ref] raise @failure.Failure {
  let result : Array[Ref] = []
  for item in chain {
    if item.child(name, uri~) is Some(child) {
      result.push(child)
    }
  }
  result
}

///|
fn attribute(chain : Array[Ref], key : String) -> String? {
  chain.iter().filter_map(item => item.node.attribute(key)).next()
}

///|
fn insertion(node : @xml.Node, xml : String) -> @xml.SourceChange {
  if node.empty {
    {
      node: node.id,
      offset: node.opening_end - node.start - 2,
      length: 2,
      xml: ">\{xml}</\{node.qualified}>",
    }
  } else {
    { node: node.id, offset: node.closing_start - node.start, length: 0, xml, }
  }
}

///|
fn shape_tree(tree : Tree) -> @xml.Node raise @failure.Failure {
  let root = tree.document.nodes()[0]
  tree.required(
    tree.required(root.id, "cSld", uri=presentation_uri).id,
    "spTree",
    uri=presentation_uri,
  )
}
