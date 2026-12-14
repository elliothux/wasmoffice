///|
priv struct MainStoryTree {
  document : @xml.Document
  tree : WordTree
  plain : Bool
  has_formulas : Bool
  has_bindings : Bool
  text_edit : (@xml.Document, Set[Int32])?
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
      | "pageBreakBefore"
      | "spacing"
      | "r"
      | "rPr"
      | "rFonts"
      | "sz"
      | "szCs"
      | "t"
      | "sectPr"
      | "pgSz"
      | "pgMar"
      | "cols"
      | "docGrid")
    })
  {
    document,
    tree: WordTree::new(document),
    plain,
    has_formulas: !plain && document.nodes().any(formula_instruction_node),
    has_bindings: !plain &&
    document
    .nodes()
    .any(node => node.uri == word_uri && node.name == "dataBinding"),
    text_edit: None,
  }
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
  let paragraphs : Set[Int32] = Set([])
  let mut attach = true
  let (start, end) = document
    .stable_subtree_range(self.document)
    .unwrap_or((0, after.length()))
  for i in start..<end {
    let node = after[i]
    let old = before[i]
    if physical_equal(node, old) {
      continue
    }
    guard node.id == old.id &&
      node.parent == old.parent &&
      node.qualified == old.qualified &&
      node.uri == old.uri &&
      node.namespaces == old.namespaces else {
      return None
    }
    let unchanged = node.empty == old.empty &&
      node.text == old.text &&
      node.attributes.length() == old.attributes.length() &&
      (for index, attribute in node.attributes {
        let previous = old.attributes[index]
        if attribute.uri != previous.uri ||
          attribute.name != previous.name ||
          attribute.value != previous.value {
          break false
        }
      } nobreak {
        true
      })
    if !unchanged {
      guard node.name == "t" else { return None }
      let parent = self.tree.nodes
        .get(node.parent)
        .bind(run => {
          if run.name == "r" {
            self.tree.nodes.get(run.parent)
          } else {
            None
          }
        })
      if parent is Some(paragraph) && paragraph.name == "p" {
        paragraphs.insert(paragraph.id)
      } else {
        attach = false
      }
    }
  }
  Some({
    document,
    tree: {
      ..self.tree,
      nodes: { ..self.tree.nodes, document, },
      source: { document, },
    },
    plain: true,
    has_formulas: false,
    has_bindings: false,
    text_edit: if attach {
      Some((self.document, paragraphs))
    } else {
      None
    },
  })
}
