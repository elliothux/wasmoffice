///|
priv struct StoryFieldFrame {
  first : Int32
  markers : Array[Int32]
  mut has_separator : Bool
}

///|
priv struct FieldStory {
  paragraphs : Array[Int32]
  active : Array[StoryFieldFrame]
  mut overflow : Int32
}

///|
fn WordTree::field_story(self : WordTree, id : Int32) -> (Int32, Int32)? {
  let mut paragraph = if self.nodes[id].name == "p" { id } else { -1 }
  for ancestor = self.nodes[id].parent
      ancestor >= 0
      ancestor = self.nodes[ancestor].parent {
    let node = self.nodes[ancestor]
    if node.uri != word_uri {
      continue
    }
    if revision_element(node.name) {
      return None
    }
    if node.name == "p" && paragraph < 0 {
      paragraph = ancestor
    }
    if ["body", "hdr", "ftr", "footnote", "endnote", "tc", "txbxContent"].contains(
        node.name,
      ) {
      return if paragraph < 0 { None } else { Some((ancestor, paragraph)) }
    }
  }
  None
}

///|
fn WordTree::story_field_markers(
  self : WordTree,
  markers : Array[Int32],
) -> (Set[Int32], Set[Int32]) {
  let spanning : Set[Int32] = Set([])
  let protected_paragraphs : Set[Int32] = Set([])
  guard !markers.is_empty() else { return (spanning, protected_paragraphs) }
  let stories : Map[Int32, FieldStory] = Map([])
  let positions : Map[Int32, Int32] = Map([])
  for id in self.order {
    let node = self.nodes[id]
    if node.uri == word_uri &&
      node.name == "p" &&
      self.field_story(id) is Some((story, _)) {
      let state = stories.get_or_init(story, () => {
        paragraphs: [],
        active: [],
        overflow: 0,
      })
      positions[id] = state.paragraphs.length()
      state.paragraphs.push(id)
    }
  }
  fn protect(state : FieldStory, first : Int32, last : Int32) -> Unit {
    if last > first {
      for paragraph in state.paragraphs[first:last + 1] {
        protected_paragraphs.insert(paragraph)
      }
    }
  }
  let included = if self.has_alternate {
    Some(Set::from_array(self.order))
  } else {
    None
  }
  for id in markers {
    guard !(included is Some(nodes) && !nodes.contains(id)) &&
      self.field_story(id) is Some((story, paragraph)) &&
      positions.get(paragraph) is Some(index) else {
      continue
    }
    let state = stories[story]
    let stack = state.active
    let node = self.nodes[id]
    if state.overflow > 0 {
      match node.attribute("fldCharType", uri=word_uri) {
        Some("begin") => state.overflow += 1
        Some("end") => state.overflow -= 1
        _ => ()
      }
      continue
    }
    match
      (node.name, node.attribute("fldCharType", uri=word_uri), stack.last()) {
      ("fldChar", Some("begin"), _) if stack.length() < 16 =>
        stack.push({ first: index, markers: [id], has_separator: false, })
      ("fldChar", Some("begin"), _) => state.overflow = 1
      ("fldChar", Some("separate"), Some(field)) if !field.has_separator => {
        field.has_separator = true
        field.markers.push(id)
      }
      ("instrText", _, Some(field)) if !field.has_separator =>
        field.markers.push(id)
      ("fldChar", Some("end"), Some(field)) => {
        ignore(stack.pop())
        field.markers.push(id)
        protect(state, field.first, index)
        if index != field.first {
          for marker in field.markers {
            spanning.insert(marker)
          }
        }
      }
      _ => {
        if stack.get(0) is Some(field) {
          protect(state, field.first, index)
        }
        stack.clear()
      }
    }
  }
  for state in stories.values() {
    if state.active.get(0) is Some(field) {
      protect(state, field.first, state.paragraphs.length() - 1)
    }
  }
  (spanning, protected_paragraphs)
}
