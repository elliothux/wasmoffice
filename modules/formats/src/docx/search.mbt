///|
pub const SearchMatchLimit : Int32 = 1000

///|
pub(all) struct FindOptions {
  matchCase : Bool
  wholeWord : Bool
}

///|
pub fn FindOptions::new(
  matchCase~ : Bool = false,
  wholeWord~ : Bool = false,
) -> FindOptions {
  { matchCase, wholeWord, }
}

///|
priv struct SearchGroup {
  paragraphs : Array[Int32]
  starts : Array[Int32]
  text : String
}

///|
#derive(ToJson)
priv struct SearchMatch {
  selection : Selection
  snippet : String
  reason : String
}

///|
#derive(ToJson)
priv struct SearchResult {
  revision : Int32
  truncated : Bool
  matches : Array[SearchMatch]
}

///|
fn SearchGroup::position(
  self : SearchGroup,
  offset : Int32,
  affinity : String,
) -> Position {
  let index = self.index(offset)
  {
    paragraph: self.paragraphs[index],
    offset: offset - self.starts[index],
    affinity,
    bidiLevel: None,
    frameStart: None,
  }
}

///|
fn SearchGroup::index(self : SearchGroup, offset : Int32) -> Int32 {
  let index = match self.starts.binary_search(offset) {
    Ok(index) => index
    Err(index) => index - 1
  }
  index
}

///|
fn Session::search_groups(
  self : Session,
  tree : WordTree,
) -> Array[SearchGroup] raise @failure.Failure {
  let by_paragraph : Map[Int32, StringBuilder] = Map([])
  let fields = Map::from_array(
    docx_texts(tree)
    .filter(item => {
      ["fldSimple", "oMath", "oMathPara"].contains(tree.nodes[item.id].name) ||
      note_reference(tree.nodes[item.id])
    })
    .map(item => (item.id, item.paragraph)),
  )
  for id in tree.order {
    let node = tree.nodes[id]
    if fields.get(id) is Some(paragraph) {
      by_paragraph
      .get_or_init(paragraph, () => StringBuilder())
      .write_string("\ufffc")
      continue
    }
    let inside_field = for ancestor = node.parent
                           ancestor >= 0
                           ancestor = tree.nodes[ancestor].parent {
      if fields.contains(ancestor) {
        break true
      }
    } nobreak {
      false
    }
    if inside_field {
      continue
    }
    if node.uri != word_uri ||
      !["t", "tab", "br", "cr", "drawing"].contains(node.name) {
      continue
    }
    // Tab-stop definitions are paragraph properties, not logical text.
    if node.name == "tab" &&
      node.parent >= 0 &&
      tree.nodes[node.parent].uri == word_uri &&
      tree.nodes[node.parent].name == "tabs" {
      continue
    }
    let paragraph = for ancestor = node.parent
                        ancestor >= 0
                        ancestor = tree.nodes[ancestor].parent {
      let parent = tree.nodes[ancestor]
      if parent.uri == word_uri && parent.name == "p" {
        break Some(ancestor)
      }
    } nobreak {
      None
    }
    if paragraph is Some(paragraph) {
      let out = by_paragraph.get(paragraph).unwrap_or(StringBuilder())
      out.write_string(
        match node.name {
          "t" => node.text
          "tab" => "\t"
          "drawing" => "\ufffc"
          "br" => inline_text(node).replace_all(old="\u2028", new="\n")
          _ => "\n"
        },
      )
      by_paragraph[paragraph] = out
    }
  }
  let body = tree.child(0, "body").unwrap()
  let groups : Array[SearchGroup] = []
  let mut paragraphs : Array[Int32] = []
  let mut starts : Array[Int32] = []
  let mut content = StringBuilder()
  let mut length = 0
  let mut parent = -1
  let mut previous = -1
  let cursors : Map[Int32, Int32] = Map([])
  let box_paragraphs = tree.order.filter(id => {
    tree.text_box_drawing(id) is Some(_)
  })
  // Nested text stories must not interrupt adjacent body paragraph groups.
  for
    id in tree.order.filter(id => tree.text_box_drawing(id) is None) +
    box_paragraphs {
    let node = tree.nodes[id]
    if node.uri != word_uri || node.name != "p" {
      continue
    }
    let in_body = for ancestor = id
                      ancestor >= 0
                      ancestor = tree.nodes[ancestor].parent {
      if ancestor == body {
        break true
      }
    } nobreak {
      false
    }
    if !in_body {
      continue
    }
    let siblings = tree.children[node.parent]
    let mut index = cursors.get(node.parent).unwrap_or(0)
    while siblings[index] != id {
      index += 1
    }
    cursors[node.parent] = index + 1
    let adjacent = parent == node.parent &&
      index > 0 &&
      siblings[index - 1] == previous
    if !adjacent && !paragraphs.is_empty() {
      groups.push({ paragraphs, starts, text: content.to_string(), })
      paragraphs = []
      starts = []
      content = StringBuilder()
      length = 0
    }
    if !paragraphs.is_empty() {
      content.write_char('\n')
      length += 1
    }
    let text = by_paragraph.get(id).map(out => out.to_string()).unwrap_or("")
    starts.push(length)
    paragraphs.push(id)
    content.write_string(text)
    length += text.length()
    guard length.to_int64() <= self.opc.budget.entry_bytes else {
      @failure.reject("limit-exceeded", "Search text exceeds budget")
    }
    parent = node.parent
    previous = id
  }
  if !paragraphs.is_empty() {
    groups.push({ paragraphs, starts, text: content.to_string(), })
  }
  groups
}

///|
fn Session::find_matches(
  self : Session,
  text : String,
  options : FindOptions,
) -> SearchResult raise @failure.Failure {
  guard !text.is_empty() &&
    text.length() <= TextCommandUnits &&
    @xml.valid_text(
      text.replace_all(old="\u000b", new="").replace_all(old="\u000c", new=""),
    ) else {
    @failure.reject(
      "invalid-operation", "Search requires bounded nonempty literal text",
    )
  }
  let pattern = @layout.LiteralPattern::new(
    text,
    match_case=options.matchCase,
    whole_word=options.wholeWord,
  )
  let document = self.document()
  let tree = WordTree::new(document)
  let styles = try self.styles([]) catch {
    error => Err(error)
  } noraise {
    value => Ok(value)
  }
  let note_refs = try {
    match styles {
      Ok(styles) => self.layout_notes(tree, styles, "ffffff").0
      Err(error) => raise error
    }
  } catch {
    error => Err(error)
  } noraise {
    value => Ok(value)
  }
  let reasons : Map[Int32, String] = Map([])
  let matches : Array[SearchMatch] = []
  for group in self.search_groups(tree) {
    for (start, end) in pattern.matches(group.text) {
      if matches.length() == SearchMatchLimit {
        return { revision: self.revision, truncated: true, matches, }
      }
      let selection = {
        anchor: group.position(start, "after"),
        focus: group.position(end, "before"),
      }
      let mut reason = ""
      for index in group.index(start)..<=group.index(end) {
        let id = group.paragraphs[index]
        let value = match reasons.get(id) {
          Some(value) => value
          None => {
            let value = try {
              tree.check_editable_paragraph(
                id,
                part=self.main,
                pictures=true,
                fields=true,
                math=true,
                notes=true,
              )
              self.check_native_drawings(tree, id)
              tree.check_structure_paragraph(
                id,
                running=true,
                sectionBoundary=true,
              )
              let styles = match styles {
                Ok(styles) => styles
                Err(error) => raise error
              }
              let note_refs = if tree
                .descendants(id)
                .any(child => note_reference(tree.nodes[child])) {
                match note_refs {
                  Ok(value) => value
                  Err(error) => raise error
                }
              } else {
                Map([])
              }
              self.paragraph(tree, styles, id, [], note_refs~).readOnlyReason
            } catch {
              @failure.Failure(message~, ..) => message
            }
            reasons[id] = value
            value
          }
        }
        if !value.is_empty() {
          reason = value
          break
        }
      }
      let snippet = group.text[(start - 16).max(0):(end + 32)
      .min(start + 80)
      .min(group.text.length())].to_owned()
      matches.push({ selection, snippet, reason, })
    }
  }
  { revision: self.revision, truncated: false, matches, }
}

///|
/// Finds nonoverlapping literal matches in body paragraph/cell order, bound to revision.
pub fn Session::find(
  self : Session,
  revision : Int32,
  text : String,
  options : FindOptions,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  ToJson::to_json(self.find_matches(text, options))
}
