///|
priv struct Bookmark {
  key : String
  name : String
  start : Int32
  end : Int32
  selection : Selection?
  reason : String
}

///|
impl ToJson for Bookmark with fn to_json(self) {
  {
    "name": self.name,
    "reason": self.reason,
    "selection": self.selection.map(s => s.to_json()).unwrap_or(Json::null()),
  }
}

///|
fn WordTree::next_bookmark_key(
  self : WordTree,
) -> String raise @failure.Failure {
  let used : Map[String, Bool] = Map([])
  for id in self.order {
    if self.is_bookmark(id) {
      let key = self.nodes[id].attribute("id", uri=word_uri).unwrap_or("")
      used[key] = true
      let number = @string.parse_int(key) catch { _ => -1 }
      if number >= 0 {
        used[number.to_string()] = true
      }
    }
  }
  for i in 0..<16384 {
    if !used.contains(i.to_string()) {
      return i.to_string()
    }
  }
  @failure.reject("limit-exceeded", "Bookmark identities exhausted")
}

///|
fn check_bookmark_name(name : String) -> Unit raise @failure.Failure {
  guard @layout.valid_bookmark_name(name) else {
    @failure.reject(
      "invalid-operation", "Bookmark names require 1–40 UTF-16 units, start with a letter or underscore, and may also contain decimal digits and combining marks",
    )
  }
}

///|
fn WordTree::is_bookmark(self : WordTree, id : Int32) -> Bool {
  let node = self.nodes[id]
  node.uri == word_uri && ["bookmarkStart", "bookmarkEnd"].contains(node.name)
}

///|
fn WordTree::check_bookmark_marker(
  self : WordTree,
  id : Int32,
) -> Unit raise @failure.Failure {
  let node = self.nodes[id]
  let key = node.attribute("id", uri=word_uri).unwrap_or("")
  let number = @string.parse_int(key) catch { _ => -1 }
  let start = node.name == "bookmarkStart"
  guard self.is_bookmark(id) &&
    number >= 0 &&
    key == number.to_string() &&
    node.attributes.all(a => {
      a.uri == word_uri && (a.name == "id" || (start && a.name == "name"))
    }) &&
    (!start || !node.attribute("name", uri=word_uri).unwrap_or("").is_empty()) &&
    self.children[id].is_empty() &&
    node.text.trim().is_empty() else {
    @failure.reject(
      "protected-content", "Extended or incomplete bookmark markers require editing support",
    )
  }
}

///|
fn WordTree::inline_marker_positions(self : WordTree) -> Map[Int32, Position] {
  let atoms = Map::from_array(docx_texts(self).map(t => (t.id, t.paragraph)))
  let offsets : Map[Int32, Int32] = Map([])
  let positions : Map[Int32, Position] = Map([])
  for id in self.order {
    let node = self.nodes[id]
    if atoms.get(id) is Some(p) {
      offsets[p] = offsets.get(p).unwrap_or(0) + inline_text(node).length()
    }
    if !self.is_bookmark(id) && !self.is_comment_marker(id) {
      continue
    }
    let mut p = node.parent
    while p >= 0 &&
          self.nodes[p].uri == word_uri &&
          ["r", "hyperlink"].contains(self.nodes[p].name) {
      p = self.nodes[p].parent
    }
    if p >= 0 && self.nodes[p].uri == word_uri && self.nodes[p].name == "p" {
      positions[id] = {
        paragraph: p,
        offset: offsets.get(p).unwrap_or(0),
        affinity: "after",
        bidiLevel: None,
        frameStart: None,
      }
    }
  }
  positions
}

///|
fn WordTree::bookmarks(self : WordTree) -> Array[Bookmark] {
  if !self.has_bookmark_markers {
    return []
  }
  let positions = self.inline_marker_positions()
  let starts : Map[String, Array[Int32]] = Map([])
  let ends : Map[String, Array[Int32]] = Map([])
  let names : Map[String, Int32] = Map([])
  for id in self.order {
    if !self.is_bookmark(id) {
      continue
    }
    let node = self.nodes[id]
    let key = node.attribute("id", uri=word_uri).unwrap_or("")
    let map = if node.name == "bookmarkStart" { starts } else { ends }
    if !map.contains(key) {
      map[key] = []
    }
    map[key].push(id)
    if node.name == "bookmarkStart" {
      let name = @layout.bookmark_name_key(
        node.attribute("name", uri=word_uri).unwrap_or(""),
      )
      names[name] = names.get(name).unwrap_or(0) + 1
    }
  }
  let result : Array[Bookmark] = []
  let checked : Map[(Int32, Bool), String] = Map([])
  for id in self.order {
    let node = self.nodes[id]
    if node.uri != word_uri || node.name != "bookmarkStart" {
      continue
    }
    let key = node.attribute("id", uri=word_uri).unwrap_or("")
    let name = node.attribute("name", uri=word_uri).unwrap_or("")
    let end = ends.get(key).bind(items => items.get(0)).unwrap_or(-1)
    let reason = try {
      self.check_bookmark_marker(id)
      guard starts[key].length() == 1 &&
        ends.get(key).map(v => v.length()) == Some(1) &&
        names[@layout.bookmark_name_key(name)] == 1 &&
        end >= 0 &&
        self.nodes[end].start >= node.end else {
        @failure.reject(
          "protected-content", "Bookmark names and paired identities must be unique and ordered",
        )
      }
      self.check_bookmark_marker(end)
      guard positions.contains(id) && positions.contains(end) else {
        @failure.reject(
          "protected-content", "Bookmark is inside a protected container",
        )
      }
      // A leading point anchor stays outside field codes and has unambiguous logical positions.
      let prefix = positions[id].paragraph == positions[end].paragraph &&
        positions[id].offset == 0 &&
        positions[end].offset == 0 &&
        node.parent == positions[id].paragraph &&
        self.nodes[end].parent == node.parent &&
        self.children[node.parent].all(child => {
          self.is_bookmark(child) ||
          self.nodes[child].name == "pPr" ||
          self.nodes[child].start >= self.nodes[end].end
        })
      for p in [positions[id].paragraph, positions[end].paragraph] {
        let check = (p, prefix)
        if !checked.contains(check) {
          checked[check] = try {
            self.check_editable_paragraph(
              p,
              part="",
              pictures=true,
              fields=true,
              complexFields=prefix,
              notes=true,
            )
            ""
          } catch {
            @failure.Failure(message~, ..) => message
          }
        }
        if !checked[check].is_empty() {
          @failure.reject("protected-content", checked[check])
        }
      }
      ""
    } catch {
      @failure.Failure(message~, ..) => message
    }
    result.push({
      key,
      name,
      start: id,
      end,
      selection: if reason.is_empty() {
        Some({ anchor: positions[id], focus: positions[end], })
      } else {
        None
      },
      reason,
    })
  }
  result
}

///|
fn WordTree::bookmark_targets(self : WordTree) -> Map[String, Bool] {
  if !self.order.any(id => self.is_bookmark(id)) {
    return Map([])
  }
  Map::from_array(
    self
    .bookmarks()
    .filter(b => b.reason.is_empty())
    .map(b => (@layout.bookmark_name_key(b.name), true)),
  )
}

///|
fn check_bookmark_integrity(
  original : @xml.Document,
  candidate : @xml.Document,
  before : WordTree,
) -> Unit raise @failure.Failure {
  if !before.has_bookmark_markers ||
    (before.has_alternate && !before.order.any(id => before.is_bookmark(id))) {
    return
  }
  let after = WordTree::new(candidate)
  let catalog = Map::from_array(after.bookmarks().map(b => (b.key, b)))
  let known : Map[Int32, Bool] = Map([])
  for b in before.bookmarks() {
    if !b.reason.is_empty() {
      continue
    }
    guard catalog.get(b.key) is Some(next) &&
      next.reason.is_empty() &&
      next.name == b.name else {
      @failure.reject(
        "protected-content", "This structural edit would remove or break a bookmark",
      )
    }
    known[b.start] = true
    known[b.end] = true
  }
  let remaining : Map[String, Int32] = Map([])
  for id in after.order {
    if after.is_bookmark(id) {
      let n = after.nodes[id]
      let raw = candidate.source()[n.start:n.end].to_owned()
      remaining[raw] = remaining.get(raw).unwrap_or(0) + 1
    }
  }
  for id in before.order {
    if before.is_bookmark(id) && !known.contains(id) {
      let n = before.nodes[id]
      let raw = original.source()[n.start:n.end].to_owned()
      guard remaining.get(raw).unwrap_or(0) > 0 else {
        @failure.reject(
          "protected-content", "Unknown bookmark markup must be preserved",
        )
      }
      remaining[raw] = remaining[raw] - 1
    }
  }
}

///|
/// Lists body and cell bookmarks without changing selection or history.
pub fn Session::bookmarks(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let items = WordTree::new(self.document()).bookmark_catalog()
  { "revision": revision, "items": items }
}

///|
fn WordTree::bookmark_catalog(
  self : WordTree,
) -> Array[Bookmark] raise @failure.Failure {
  let items = self.bookmarks()
  guard items.length() <= 4096 else {
    @failure.reject("limit-exceeded", "Bookmark catalog exceeds budget")
  }
  items
}
