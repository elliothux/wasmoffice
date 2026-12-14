///|
let word_2010_uri = "http://schemas.microsoft.com/office/word/2010/wordml"

///|
priv struct ContentControl {
  node : Int32
  properties : Int32?
  content : Int32
  kind : String
  settings : Int32?
  lock : String
  placeholder : Int32?
}

///|
fn ContentControl::can_fill(self : ContentControl) -> Bool {
  self.lock == "unlocked" || self.lock == "sdtLocked"
}

///|
fn WordTree::control_ancestors_allow_fill(self : WordTree, id : Int32) -> Bool {
  for parent = self.nodes[id].parent
      parent >= 0
      parent = self.nodes[parent].parent {
    if self.content_control(parent) is Some(control) && !control.can_fill() {
      return false
    }
  }
  true
}

///|
fn WordTree::can_remove_control(
  self : WordTree,
  control : ContentControl,
) -> Bool {
  (control.lock == "unlocked" || control.lock == "contentLocked") &&
  self.control_ancestors_allow_fill(control.node)
}

///|
fn WordTree::control_multiline(
  self : WordTree,
  control : ContentControl,
) -> Bool {
  control.kind == "richText" ||
  (
    control.kind == "text" &&
    control.settings
    .map(id => {
      ["1", "true", "on"].contains(
        self.nodes[id].attribute("multiLine", uri=word_uri).unwrap_or("0"),
      )
    })
    .unwrap_or(false)
  )
}

///|
fn WordTree::content_control(self : WordTree, id : Int32) -> ContentControl? {
  guard self.nodes.get(id) is Some(node) &&
    node.uri == word_uri &&
    node.name == "sdt" &&
    self.children[id].filter(child => {
      self.nodes[child].uri == word_uri &&
      self.nodes[child].name == "sdtContent"
    })
    is [content] else {
    return None
  }
  let properties = self.child(id, "sdtPr")
  let types = properties
    .map(p => {
      self.children[p].filter(child => {
        let node = self.nodes[child]
        (node.uri == word_2010_uri && node.name == "checkbox") ||
        (
          node.uri == word_uri &&
          [
            "text", "richText", "dropDownList", "comboBox", "date", "picture", "citation",
            "bibliography", "docPartObj", "docPartList", "equation", "group",
          ].contains(node.name)
        )
      })
    })
    .unwrap_or([])
  let (kind, settings) = match types {
    [] => ("richText", None)
    [kind] if [
        "text", "richText", "dropDownList", "comboBox", "date", "checkbox",
      ].contains(self.nodes[kind].name) => (self.nodes[kind].name, Some(kind))
    _ => return None
  }
  if properties is Some(id) &&
    self.children[id].any(child => {
      let node = self.nodes[child]
      node.uri != word_uri &&
      node.name != "checkbox" &&
      ["repeatingSection", "repeatingSectionItem", "entityPicker"].contains(
        node.name,
      )
    }) {
    return None
  }
  let lock = properties.bind(p => self.value(p, "lock")).unwrap_or("unlocked")
  let placeholder = properties
    .bind(p => self.child(p, "showingPlcHdr"))
    .filter(id => {
      !["0", "off", "false"].contains(
        self.nodes[id].attribute("val", uri=word_uri).unwrap_or("1"),
      )
    })
  Some({ node: id, properties, content, kind, settings, lock, placeholder, })
}

///|
fn WordTree::body_flow_nodes(self : WordTree, body : Int32) -> Array[Int32] {
  let blocks = []
  fn append(parent : Int32) -> Unit {
    for id in self.children[parent] {
      if self.content_control(id) is Some(control) {
        append(control.content)
      } else {
        blocks.push(id)
      }
    }
  }
  append(body)
  blocks
}

///|
fn WordTree::inline_control_content(self : WordTree, id : Int32) -> Int32? {
  if self.content_control(id) is Some(control) {
    Some(control.content)
  } else {
    Some(self.citation_content(id)) catch {
      _ => None
    }
  }
}

///|
fn WordTree::owning_control(self : WordTree, id : Int32) -> ContentControl? {
  for parent = self.nodes[id].parent
      parent >= 0
      parent = self.nodes[parent].parent {
    if self.content_control(parent) is Some(control) {
      return Some(control)
    }
  }
  None
}

///|
fn WordTree::control_paragraph(self : WordTree, paragraph : Int32) -> Bool {
  guard self.nodes.get(paragraph) is Some(node) &&
    node.name == "p" &&
    node.uri == word_uri else {
    return false
  }
  self.owning_control(paragraph) is Some(_) ||
  self.children[paragraph].any(id => self.content_control(id) is Some(_))
}
