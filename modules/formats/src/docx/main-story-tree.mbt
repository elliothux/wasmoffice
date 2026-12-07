///|
priv struct MainStoryTree {
  document : @xml.Document
  tree : WordTree
  plain : Bool
}

///|
fn MainStoryTree::read(document : @xml.Document) -> MainStoryTree {
  let plain = document
    .nodes()
    .iter()
    .all(node => {
      node.uri == word_uri &&
      node.name
      is ("document"
      | "body"
      | "p"
      | "pPr"
      | "r"
      | "rPr"
      | "t"
      | "sectPr"
      | "pgSz"
      | "pgMar"
      | "cols"
      | "docGrid")
    })
  { document, tree: WordTree::new(document), plain, }
}

///|
fn Session::tree_for(self : Session, document : @xml.Document) -> WordTree {
  if self.main_story is Some(story) && physical_equal(story.document, document) {
    story.tree
  } else {
    WordTree::new(document)
  }
}

///|
fn MainStoryTree::rebase_text(
  self : MainStoryTree,
  document : @xml.Document,
) -> MainStoryTree? {
  let before = self.document.nodes()
  let after = document.nodes()
  guard self.plain && before.length() == after.length() else { return None }
  let nodes : Map[Int32, @xml.Node] = Map([])
  for i, node in after {
    let old = before[i]
    guard node.id == old.id &&
      node.parent == old.parent &&
      node.qualified == old.qualified &&
      node.uri == old.uri &&
      node.namespaces == old.namespaces else {
      return None
    }
    if node.name != "t" {
      guard node.empty == old.empty &&
        node.text == old.text &&
        node.attributes.length() == old.attributes.length() else {
        return None
      }
      for index, attribute in node.attributes {
        let previous = old.attributes[index]
        guard attribute.uri == previous.uri &&
          attribute.name == previous.name &&
          attribute.value == previous.value else {
          return None
        }
      }
    }
    nodes[node.id] = node
  }
  Some({
    document,
    tree: { ..self.tree, nodes, source: document.source(), },
    plain: true,
  })
}
