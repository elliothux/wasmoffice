///|
fn WordTree::review_joins_next(
  self : WordTree,
  paragraph : Int32,
  next : Int32,
  hidden : String,
) -> Bool {
  guard self.paragraph_revision(paragraph) is Some(mark) &&
    self.nodes[mark].name == hidden &&
    self.nodes[next].uri == word_uri &&
    self.nodes[next].name == "p" else {
    return false
  }
  ignore(
    self.check_paragraph_revision(mark) catch {
      @failure.Failure(..) => return false
    },
  )
  for id in [paragraph, next] {
    if self.field_spans.contains(id) ||
      self
      .child(id, "pPr")
      .map(props => {
        self
        .descendants(props)
        .any(child => {
          let node = self.nodes[child]
          node.uri == word_uri && ["sectPr", "framePr"].contains(node.name)
        })
      })
      .unwrap_or(false) {
      return false
    }
  }
  true
}

///|
fn WordTree::join_review_paragraphs(
  self : WordTree,
  source : WordTree,
  hidden : String,
  removed : Set[Int32],
) -> Unit {
  let root : Map[Int32, Int32] = Map([])
  let parents : Set[Int32] = Set([])
  for id in source.order {
    let node = source.nodes[id]
    if node.uri != word_uri || node.name != "p" || removed.contains(id) {
      continue
    }
    guard source.paragraph_revision(id) is Some(mark) &&
      source.nodes[mark].name == hidden else {
      continue
    }
    let next = source.revision_next_paragraph(id) catch {
      @failure.Failure(..) => continue
    }
    guard !removed.contains(next) && source.review_joins_next(id, next, hidden) else {
      continue
    }
    let first = root.get(id).unwrap_or(id)
    if id == first {
      self.children[first] = self.children[first].copy()
    }
    root[next] = first
    self.review_ends[first] = next
    for child in self.children[next] {
      let item = self.nodes[child]
      if item.uri == word_uri && item.name == "pPr" {
        continue
      }
      self.children[first].push(child)
      self.nodes.overrides[child] = { ..item, parent: first, }
      self.review_run_origins[child] = next
    }
    for paragraph in [id, next] {
      if source.paragraph_revision(paragraph) is Some(mark) &&
        !removed.contains(mark) {
        if (try {
            ignore(source.check_paragraph_revision(mark))
            true
          } catch {
            @failure.Failure(..) => false
          }) {
          let properties = self.nodes[mark].parent
          self.children[properties] = self.children[properties].filter(child => {
            child != mark
          })
          removed.insert(mark)
        }
      }
    }
    parents.insert(node.parent)
  }
  for parent in parents {
    self.children[parent] = self.children[parent].filter(id => {
      !root.contains(id)
    })
  }
  for id, _ in root {
    removed.insert(id)
  }
}

///|
fn WordTree::review_run_origin(
  self : WordTree,
  paragraph : Int32,
  run : Int32,
) -> Int32? {
  guard self.review_ends.contains(paragraph) else { return None }
  for id = run; id >= 0 && id != paragraph; id = self.nodes[id].parent {
    if self.review_run_origins.get(id) is Some(origin) {
      return Some(origin)
    }
  }
  None
}

///|
fn WordTree::review_join_start(
  self : WordTree,
  paragraph : Int32,
  hidden : String,
) -> Int32 {
  guard self.nodes.get(paragraph) is Some(node) &&
    self.children.get(node.parent) is Some(siblings) &&
    siblings.search(paragraph) is Some(index) else {
    return paragraph
  }
  for i = index
      i > 0 && self.review_joins_next(siblings[i - 1], siblings[i], hidden)
      i = i - 1 {
    ()
  } nobreak {
    siblings[i]
  }
}

///|
fn WordTree::review_join_members(
  self : WordTree,
  first : Int32,
  hidden : String,
) -> Array[Int32] {
  let members = [first]
  guard self.nodes.contains(first) &&
    self.paragraph_revision(first) is Some(mark) &&
    self.nodes[mark].name == hidden &&
    self.children.get(self.nodes[first].parent) is Some(siblings) &&
    siblings.search(first) is Some(index) else {
    return members
  }
  for i in (index + 1)..<siblings.length() {
    guard self.review_joins_next(siblings[i - 1], siblings[i], hidden) else {
      break
    }
    members.push(siblings[i])
  }
  members
}
