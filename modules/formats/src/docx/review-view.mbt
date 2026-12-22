///|
fn review_hidden_name(mode : String) -> String {
  match mode {
    "original" => "ins"
    "simpleMarkup" | "noMarkup" => "del"
    _ => ""
  }
}

///|
fn WordTree::review_projection(self : WordTree, mode : String) -> WordTree {
  let hidden = review_hidden_name(mode)
  if hidden.is_empty() {
    return self
  }
  let children = self.children.copy()
  let overrides = self.nodes.overrides.copy()
  let removed : Set[Int32] = Set([])
  fn detach(parent : Int32, id : Int32) -> Unit {
    children[parent] = children[parent].filter(child => child != id)
    for child in self.descendants(id) {
      removed.insert(child)
    }
  }
  for id in self.order {
    let node = self.nodes[id]
    if node.uri != word_uri || removed.contains(id) {
      continue
    }
    if node.name == hidden && self.is_row_revision(id) {
      let row = self.nodes[self.nodes[node.parent].parent]
      detach(row.parent, row.id)
      if !children[row.parent].any(child => {
          self.nodes[child].name == "tr" && self.nodes[child].uri == word_uri
        }) {
        detach(self.nodes[row.parent].parent, row.parent)
      }
    } else if self.is_row_revision(id) {
      detach(node.parent, id)
    } else if node.name == hidden &&
      self.nodes.get(node.parent) is Some(p) &&
      p.name == "p" &&
      p.uri == word_uri {
      detach(node.parent, id)
    }
  }
  for id in self.order {
    let node = self.nodes[id]
    if node.uri != word_uri ||
      removed.contains(id) ||
      !["rPrChange", "pPrChange", "trPrChange", "tcPrChange", "tblPrChange"].contains(
        node.name,
      ) {
      continue
    }
    guard self.children[id] is [previous] &&
      self.nodes[previous].uri == word_uri &&
      node.name == self.nodes[previous].name + "Change" else {
      continue
    }
    if mode == "original" {
      for sibling in children[node.parent] {
        if sibling != id {
          for child in self.descendants(sibling) {
            removed.insert(child)
          }
        }
      }
      children[node.parent] = self.children[previous]
      for child in self.children[previous] {
        overrides[child] = { ..self.nodes[child], parent: node.parent, }
      }
      removed.insert(id)
      removed.insert(previous)
    } else {
      detach(node.parent, id)
    }
  }
  let projection = {
    ..self,
    children,
    nodes: { ..self.nodes, overrides, },
    review_ends: Map([]),
    review_run_origins: Map([]),
    sections: None,
  }
  projection.join_review_paragraphs(self, hidden, removed)
  { ..projection, order: self.order.filter(id => !removed.contains(id)), }
}

///|
fn WordTree::review_text_extent(
  self : WordTree,
  paragraph : Int32,
  hidden : String,
) -> (Int32, Array[(Int32, Int32)]) {
  let ranges : Array[(Int32, Int32)] = []
  let mut offset = 0
  for text in self.paragraph_texts(paragraph) {
    let length = inline_text(self.nodes[text.id]).length()
    let parent = self.nodes[self.nodes[text.run].parent]
    if length > 0 && parent.uri == word_uri && parent.name == hidden {
      if ranges.last() is Some((start, end)) && end == offset {
        ranges[ranges.length() - 1] = (start, offset + length)
      } else {
        ranges.push((offset, offset + length))
      }
    }
    offset += length
  }
  (offset, ranges)
}

///|
fn review_to_view(offset : Int32, hidden : Array[(Int32, Int32)]) -> Int32 {
  let mut removed = 0
  for (start, end) in hidden {
    if offset <= end {
      return offset.min(start) - removed
    }
    removed += end - start
  }
  offset - removed
}

///|
fn review_to_source(
  offset : Int32,
  affinity : String,
  hidden : Array[(Int32, Int32)],
) -> Int32 {
  let mut source = offset
  for (start, end) in hidden {
    if source < start || (source == start && affinity == "before") {
      break
    }
    source += end - start
  }
  source
}

///|
/// Converts a source position to the current review layout's visible offsets.
pub fn Session::review_view_position(
  self : Session,
  position : Position,
) -> Position raise @failure.Failure {
  let hidden = review_hidden_name(self.review_mode)
  guard !hidden.is_empty() else { return position }
  let tree = self.tree_for(self.display_document())
  let paragraph = tree.review_join_start(position.paragraph, hidden)
  let mut start = 0
  if paragraph != position.paragraph {
    for source_id in tree.review_join_members(paragraph, hidden) {
      if source_id == position.paragraph {
        break
      }
      let (length, ranges) = tree.review_text_extent(source_id, hidden)
      start += review_to_view(length, ranges)
    }
  }
  let (_, ranges) = tree.review_text_extent(position.paragraph, hidden)
  let offset = start + review_to_view(position.offset, ranges)
  {
    ..position,
    paragraph,
    offset,
    frameStart: position.frameStart
    .map(frame => start + review_to_view(frame, ranges))
    .filter(start => start > offset),
  }
}

///|
/// Converts layout hits back to source coordinates before applying selections.
pub fn Session::review_source_hit(
  self : Session,
  hit : @layout.Hit,
) -> @layout.Hit raise @failure.Failure {
  let hidden = review_hidden_name(self.review_mode)
  guard !hidden.is_empty() else { return hit }
  let tree = self.tree_for(self.display_document())
  let members = tree.review_join_members(hit.paragraph, hidden)
  let mut start = 0
  let target = hit.drawingStart.unwrap_or(hit.offset)
  for i, paragraph in members {
    let (length, ranges) = tree.review_text_extent(paragraph, hidden)
    let end = start + review_to_view(length, ranges)
    if i + 1 < members.length() &&
      (target > end || (target == end && hit.affinity != "before")) {
      start = end
      continue
    }
    let offset = review_to_source(hit.offset - start, hit.affinity, ranges)
    return {
      ..hit,
      paragraph,
      offset,
      frameStart: hit.frameStart
      .map(frame => review_to_source(frame - start, "after", ranges))
      .filter(frame => {
        frame > offset && (members.length() == 1 || frame <= length)
      }),
      drawingStart: hit.drawingStart.map(drawing => {
        review_to_source(drawing - start, "after", ranges)
      }),
    }
  }
  hit
}

///|
/// Finds an appropriate caret when the selected source content is hidden.
pub fn Session::review_caret(
  self : Session,
  layout : @layout.Layout,
  position : Position,
) -> @layout.Hit raise @failure.Failure {
  let visible = self.review_view_position(position)
  layout.caret(
    visible.paragraph,
    visible.offset,
    visible.affinity,
    bidi_level?=visible.bidiLevel,
    frame_start?=visible.frameStart,
  ) catch {
    @failure.Failure(code="invalid-position", ..) as error if self.review_mode !=
      "allMarkup" => {
      let tree = self.tree_for(self.display_document())
      let current = tree.nodes[position.paragraph].start
      let mut preceding = None
      for page in layout.pages {
        for line in page.lines {
          guard !line.repeated && tree.nodes.get(line.paragraph) is Some(node) else {
            continue
          }
          if line.paragraph == visible.paragraph {
            if line.carets
              .iter()
              .find_first(caret => caret.offset >= visible.offset)
              is Some(caret) {
              return layout.caret(line.paragraph, caret.offset, "after")
            }
          } else if node.start > current {
            return layout.caret(line.paragraph, line.start, "after")
          }
          preceding = Some((line.paragraph, line.end))
        }
      }
      guard preceding is Some((paragraph, offset)) else { raise error }
      layout.caret(paragraph, offset, "before")
    }
    error => raise error
  }
}

///|
/// Adds the Simple Markup change bars to the same page geometry used for PDF.
pub fn Session::review_bars(
  self : Session,
  layout : @layout.Layout,
) -> @layout.Layout raise @failure.Failure {
  guard self.review_mode == "simpleMarkup" else { return layout }
  let tree = self.tree_for(self.display_document())
  let changed : Set[Int32] = Set([])
  let deleted_row_text : Set[Int32] = Set([])
  for id in tree.order {
    let node = tree.nodes[id]
    if node.uri != word_uri || !revision_element(node.name) {
      continue
    }
    let mut container = node.parent
    while container >= 0 {
      let parent = tree.nodes[container]
      if parent.uri == word_uri && parent.name == "p" {
        changed.insert(parent.id)
        break
      }
      if parent.uri == word_uri && ["tbl", "tr", "tc"].contains(parent.name) {
        let target = if node.name == "del" && tree.is_row_revision(id) {
          deleted_row_text
        } else {
          changed
        }
        for child in tree.descendants(parent.id) {
          if tree.nodes[child].uri == word_uri && tree.nodes[child].name == "p" {
            target.insert(child)
          }
        }
        break
      }
      container = parent.parent
    }
  }
  if changed.is_empty() && deleted_row_text.is_empty() {
    return layout
  }
  for id in changed.to_array() {
    changed.insert(tree.review_join_start(id, "del"))
  }
  let adjacent : Set[Int32] = Set([])
  if !deleted_row_text.is_empty() {
    let visible : Set[Int32] = Set([])
    for page in layout.pages {
      for line in page.lines {
        if !line.repeated {
          visible.insert(line.paragraph)
        }
      }
    }
    let mut pending = false
    let mut previous = None
    for id in tree.order {
      if deleted_row_text.contains(id) {
        pending = true
      } else if visible.contains(id) {
        if pending {
          adjacent.insert(id)
          pending = false
        }
        previous = Some(id)
      }
    }
    if pending && previous is Some(id) {
      adjacent.insert(id)
    }
  }
  {
    ..layout,
    pages: layout.pages.map(page => {
      let bars : Array[@layout.Fill] = []
      for line in page.lines {
        if !line.repeated &&
          (
            changed.contains(line.paragraph) ||
            adjacent.contains(line.paragraph)
          ) {
          adjacent.remove(line.paragraph)
          let y = line.y.max(0)
          let height = (line.y + line.height).min(page.height) - y
          if height > 0 {
            bars.push({
              x: (page.width - 8).max(0),
              y,
              width: 1.5.min(page.width),
              height,
              color: "b91c1c",
            })
          }
        }
      }
      if bars.is_empty() {
        page
      } else {
        { ..page, fills: [..page.fills, ..bars], }
      }
    }),
  }
}

///|
/// Reports the current review projection without changing source or history.
pub fn Session::review_view(
  self : Session,
  revision : Int32,
) -> String raise @failure.Failure {
  self.check_revision(revision)
  self.review_mode
}

///|
/// Selects a review projection and advances the layout revision only.
pub fn Session::set_review_view(
  self : Session,
  revision : Int32,
  mode : String,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard ["allMarkup", "simpleMarkup", "noMarkup", "original"].contains(mode) else {
    @failure.reject("invalid-operation", "Unknown review view")
  }
  if self.review_mode != mode {
    guard self.revision < 0x7fffffff else {
      @failure.reject("limit-exceeded", "Revision exhausted")
    }
    self.review_mode = mode
    self.selection = self.selection.map(selection => {
      selection.without_visual_hints()
    })
    self.revision += 1
    self.extracted_blocks_cache = None
    self.navigation_layout = -1
    self.vertical_x = None
  }
  self.edit_state()
}
