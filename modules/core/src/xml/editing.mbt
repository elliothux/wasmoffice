///|
priv struct SourcePatch {
  node : Int32
  offset : Int32
  after_offset : Int32
  position : Int32
  before : String
  after : String
  before_ids : Array[Int32]
  after_ids : Array[Int32]
}

///|
/// Local source fragments and node identities needed for exact undo and redo.
pub struct Edit {
  priv patches : Array[SourcePatch]
}

///|
priv struct AbsolutePatch {
  start : Int32
  end : Int32
  text : String
  index : Int32
}

///|
pub(all) struct SourceChange {
  node : Int32
  offset : Int32
  length : Int32
  xml : String
}

///|
/// Returns decoded source; Node source offsets refer to this string.
pub fn Document::source(self : Document) -> String {
  self.source_pieces.map(SourcePieces::source).unwrap_or(self.source)
}

///|
/// Escapes XML 1.0 character data without normalizing carriage returns.
pub fn escape_text(text : String) -> String raise @failure.Failure {
  guard valid_text(text) else {
    @failure.reject("invalid-operation", "Invalid XML text")
  }
  @parser.escape(text).replace(old="\r", new="&#13;")
}

///|
fn Document::find_node_index(self : Document, id : Int32) -> Int32? {
  if self.nodes.get(id) is Some(node) && node.id == id {
    Some(id)
  } else {
    self.displaced_nodes.get(id)
  }
}

///|
fn Document::node_index(
  self : Document,
  id : Int32,
) -> Int32 raise @failure.Failure {
  if self.find_node_index(id) is Some(index) {
    return index
  }
  @failure.reject(
    "invalid-operation",
    "Unknown XML node",
    part=self.part,
    offset=id,
  )
}

///|
pub fn Document::node(
  self : Document,
  id : Int32,
) -> Node raise @failure.Failure {
  self.nodes[self.node_index(id)]
}

///|
/// Finds an element by stable identity in the current document.
pub fn Document::find_node(self : Document, id : Int32) -> Node? {
  self.find_node_index(id).map(index => self.nodes[index])
}

///|
pub fn Document::bytes(self : Document) -> Bytes {
  @utf8.encode(self.canonical_source())
}

///|
/// Counts canonical serialized UTF-8 bytes without encoding the XML part.
/// ```mbt check
/// test "XML serialized size counts UTF-8 bytes" {
///   let document = @xml.Document::parse(b"<r>\xe5\xad\x97</r>", "part.xml", 8, 32)
///   assert_eq(document.serialized_size(), 10L)
/// }
/// ```
pub fn Document::serialized_size(self : Document) -> Int64 {
  if self.declaration_end > 0 {
    self.source_utf8_size -
    utf8_size(self.source_view(0, self.declaration_end)) +
    utf8_size(self.declaration)
  } else {
    self.source_utf8_size
  }
}

///|
/// Return an element and its descendants in XML source order.
/// ```mbt check
/// test "XML subtree returns descendants in source order" {
///   let document = @xml.Document::parse(
///     b"<r><x><y/></x><z/></r>", "part.xml", 8, 128,
///   )
///   assert_eq(document.subtree(1).map(node => node.name), ["x", "y"])
/// }
/// ```
pub fn Document::subtree(
  self : Document,
  id : Int32,
) -> Array[Node] raise @failure.Failure {
  let index = self.node_index(id)
  let root = self.nodes[index]
  let nodes = [root]
  for i in (index + 1)..<self.nodes.length() {
    let node = self.nodes[i]
    if node.start >= root.end {
      break
    }
    nodes.push(node)
  }
  nodes
}

///|
/// Returns immediate child elements in source order, skipping their descendants.
/// ```mbt check
/// test "XML children skip deeper descendants" {
///   let document = @xml.Document::parse(
///     b"<r><x><y/></x><z/></r>", "part.xml", 8, 128,
///   )
///   assert_eq(document.children(0).map(node => node.name), ["x", "z"])
/// }
/// ```
pub fn Document::children(
  self : Document,
  id : Int32,
) -> Array[Node] raise @failure.Failure {
  let index = self.node_index(id)
  let parent = self.nodes[index]
  let children : Array[Node] = []
  let mut i = index + 1
  while self.nodes.get(i) is Some(child) && child.start < parent.end {
    children.push(child)
    i += 1
    if self.nodes.get(i) is Some(next) && next.start < child.end {
      let mut low = i
      let mut high = self.nodes.length()
      while low < high {
        let middle = low + (high - low) / 2
        if self.nodes[middle].start < child.end {
          low = middle + 1
        } else {
          high = middle
        }
      }
      i = low
    }
  }
  children
}

///|
pub fn Document::is_original(self : Document) -> Bool {
  if self.source_pieces is Some(source) {
    return source.length == self.origin.length() &&
      source.pieces.all(piece => {
        piece.text == self.origin[piece.start:piece.start + piece.text.length()]
      })
  }
  self.canonical_source() == self.origin
}

///|
fn Document::canonical_source(self : Document) -> String {
  let source = self.source()
  if self.declaration_end > 0 &&
    source[:self.declaration_end] != self.declaration {
    self.declaration + source[self.declaration_end:].to_owned()
  } else {
    source
  }
}

///|
/// Counts every retained UTF-16 source fragment, including escapes and markup.
pub fn Edit::payload_bytes(self : Edit) -> Int64 {
  self.patches
  .iter()
  .fold(init=0L, (bytes, patch) => {
    bytes +
    (patch.before.length().to_int64() + patch.after.length().to_int64()) * 2
  })
}

///|
/// Combine consecutive insertions in the same XML node without losing node identities.
pub fn Edit::join_insert(self : Edit, next : Edit) -> Edit? {
  guard self.patches is [a] &&
    next.patches is [b] &&
    a.node == b.node &&
    a.before.is_empty() &&
    b.before.is_empty() &&
    a.after_ids.is_empty() &&
    b.after_ids.is_empty() &&
    a.before_ids.is_empty() &&
    b.before_ids.is_empty() &&
    b.offset == a.after_offset + a.after.length() &&
    b.after_offset == b.offset else {
    return None
  }
  Some({ patches: [{ ..a, after: a.after + b.after, }], })
}

///|
fn Document::source_patch(
  self : Document,
  id : Int32,
  start : Int32,
  end : Int32,
  text : String,
) -> SourcePatch raise @failure.Failure {
  let node = self.node(id)
  guard start > node.start &&
    start < node.end &&
    end >= start &&
    end <= node.end &&
    self.valid_source_boundary(start) &&
    self.valid_source_boundary(end) else {
    @failure.reject(
      "invalid-operation",
      "XML patch leaves its node",
      part=self.part,
    )
  }
  {
    node: id,
    offset: start - node.start,
    after_offset: 0,
    position: start,
    before: self.source_view(start, end).to_owned(),
    after: text,
    before_ids: [],
    after_ids: [],
  }
}

///|
fn Document::source_patches(
  self : Document,
  changes : Array[SourceChange],
) -> Array[SourcePatch] raise @failure.Failure {
  changes.map(change => {
    let node = self.node(change.node)
    guard change.offset >= 0 &&
      change.length >= 0 &&
      valid_text(change.xml) &&
      change.offset <= node.end - node.start &&
      change.length <= node.end - node.start - change.offset else {
      @failure.reject(
        "invalid-operation",
        "Invalid XML source range",
        part=self.part,
      )
    }
    let start = node.start + change.offset
    self.source_patch(change.node, start, start + change.length, change.xml)
  })
}

///|
/// Edits node-local source ranges atomically, validating the complete resulting XML.
pub fn Document::edit_source(
  self : Document,
  changes : Array[SourceChange],
  defer_source~ : Bool = false,
) -> (Document, Edit) raise @failure.Failure {
  self.prepare_edit(
    self.source_patches(changes),
    forward=true,
    record=true,
    defer_source~,
  )
}

///|
pub fn Document::apply(
  self : Document,
  edit : Edit,
  forward~ : Bool,
) -> Document raise @failure.Failure {
  self.prepare_edit(edit.patches, forward~, record=false).0
}

///|
fn Document::prepare_edit(
  self : Document,
  patches : Array[SourcePatch],
  forward~ : Bool,
  record~ : Bool,
  defer_source~ : Bool = false,
) -> (Document, Edit) raise @failure.Failure {
  let absolute : Array[AbsolutePatch] = []
  for index, patch in patches {
    let node = self.node(patch.node)
    let before = if forward { patch.before } else { patch.after }
    let after = if forward { patch.after } else { patch.before }
    let offset = if forward { patch.offset } else { patch.after_offset }
    guard offset > 0 &&
      offset < node.end - node.start &&
      before.length() <= node.end - node.start - offset else {
      @failure.reject(
        "invalid-operation",
        "XML patch leaves its current node",
        part=self.part,
      )
    }
    let start = node.start + offset
    let end = start + before.length()
    guard self.source_view(start, end) == before else {
      @failure.reject(
        "invalid-operation",
        "XML source patch is stale",
        part=self.part,
        offset=start,
      )
    }
    absolute.push({ start, end, text: after, index, })
  }
  if self.declaration_end > 0 &&
    self.source_view(0, self.declaration_end) != self.declaration {
    absolute.push({
      start: 0,
      end: self.declaration_end,
      text: self.declaration,
      index: -1,
    })
  }
  absolute.sort_by((a, b) => {
    if a.start == b.start {
      if a.end != b.end {
        a.end.compare(b.end)
      } else if !forward && a.index >= 0 && b.index >= 0 {
        // Adjacent deletions collapse to one offset; undo restores source order.
        patches[a.index].position.compare(patches[b.index].position)
      } else {
        a.index.compare(b.index)
      }
    } else {
      a.start.compare(b.start)
    }
  })
  let units = absolute
    .iter()
    .fold(init=self.source_length().to_int64(), (units, patch) => {
      units +
      patch.text.length().to_int64() -
      (patch.end - patch.start).to_int64()
    })
  guard units >= 0 && units <= self.byte_limit.to_int64() else {
    @failure.reject(
      "limit-exceeded",
      "XML source patch budget exceeded",
      part=self.part,
    )
  }
  let output = StringBuilder()
  let pieces : SourcePieces = { pieces: [], length: 0, flat: None, }
  let append : (StringView) -> Unit = if defer_source &&
    absolute.length() <= 128 {
    text => pieces.append(text)
  } else {
    text => output.write_view(text)
  }
  let inserted : Array[(Int32, Int32, Int32)] = []
  let patch_positions = Array::make(patches.length(), 0)
  let mut cursor = 0
  let mut shift = 0
  let mut source_utf8_size = self.source_utf8_size
  for patch in absolute {
    guard patch.start >= cursor else {
      @failure.reject(
        "invalid-operation",
        "Overlapping XML replacements",
        part=self.part,
      )
    }
    self.append_source(cursor, patch.start, append)
    append(patch.text[:])
    if patch.index >= 0 {
      patch_positions[patch.index] = patch.start + shift
    }
    inserted.push(
      (
        patch.start + shift,
        patch.start + shift + patch.text.length(),
        patch.index,
      ),
    )
    shift += patch.text.length() - (patch.end - patch.start)
    source_utf8_size += utf8_size(patch.text) -
      utf8_size(self.source_view(patch.start, patch.end))
    cursor = patch.end
  }
  self.append_source(cursor, self.source_length(), append)
  let (source, source_pieces) = if pieces.length > 0 {
    if pieces.pieces.length() <= 512 {
      ("", Some(pieces))
    } else {
      (pieces.source(), None)
    }
  } else {
    (output.to_string(), None)
  }
  guard source_utf8_size <= self.byte_limit.to_int64() else {
    @failure.reject("limit-exceeded", "XML budget exceeded", part=self.part)
  }
  let replacement = {
    ..self,
    source,
    source_pieces,
    source_utf8_size,
    stable_subtree: None,
  }
  let stable_history = record ||
    patches.all(patch => {
      patch.before_ids.is_empty() && patch.after_ids.is_empty()
    })
  let (candidate, quick_history) = self
    .subtree_parse(replacement, absolute, shift, record, stable_history)
    .unwrap_or_else(() => {
      (
        Document::parse(
          @utf8.encode(replacement.source()),
          self.part,
          self.depth_limit,
          self.byte_limit.to_int64(),
        ),
        None,
      )
    })
  if quick_history is Some(StableIds) {
    let patches = if record {
      patches.mapi((index, patch) => {
        ..patch,
        after_offset: patch_positions[index] - candidate.node(patch.node).start,
      })
    } else {
      patches
    }
    return (candidate, { patches, })
  }
  if quick_history is Some(ReplacedIds(before_ids, after_ids)) {
    let patch = patches[0]
    return (
      candidate,
      {
        patches: [
          { ..patch, after_offset: patch.offset, before_ids, after_ids, },
        ],
      },
    )
  }
  let survivors : Array[(Int32, Int32)] = []
  let before_ids = Array::makei(patches.length(), _ => [])
  let mut old_patch = 0
  let mut old_shift = 0
  for node in self.nodes {
    // The parser emits nodes in source order. Advance past each patch once.
    while absolute.get(old_patch) is Some(patch) && patch.end <= node.start {
      old_shift += patch.text.length() - (patch.end - patch.start)
      old_patch += 1
    }
    if absolute.get(old_patch) is Some(patch) && patch.start <= node.start {
      if patch.index >= 0 {
        before_ids[patch.index].push(node.id)
      }
    } else {
      survivors.push((node.start + old_shift, node.id))
    }
  }
  let after_ids = Array::makei(patches.length(), _ => [])
  let ids : Array[Int32] = []
  let used : Map[Int32, Bool] = Map([])
  let mut next_id = self.next_id
  let mut new_patch = 0
  let mut survivor = 0
  for node in candidate.nodes {
    while inserted.get(new_patch) is Some(range) && range.1 <= node.start {
      new_patch += 1
    }
    let insertion = inserted
      .get(new_patch)
      .filter(range => range.0 <= node.start && range.2 >= 0)
    while survivors.get(survivor) is Some((start, _)) && start < node.start {
      survivor += 1
    }
    let id = if survivors.get(survivor) is Some((start, id)) &&
      start == node.start {
      id
    } else if insertion is Some((_, _, index)) && !record {
      let expected = if forward {
        patches[index].after_ids
      } else {
        patches[index].before_ids
      }
      guard expected.get(after_ids[index].length()) is Some(id) else {
        @failure.reject(
          "invalid-operation",
          "XML patch node identities changed",
          part=self.part,
        )
      }
      id
    } else {
      guard next_id < 0x7fffffff else {
        @failure.reject(
          "limit-exceeded",
          "XML node identities exhausted",
          part=self.part,
        )
      }
      let id = next_id
      next_id += 1
      id
    }
    ids.push(id)
    if !record {
      guard id >= 0 && id < next_id && !used.contains(id) else {
        @failure.reject(
          "invalid-operation",
          "XML patch reuses an unrelated node identity",
          part=self.part,
        )
      }
      used[id] = true
    }
    if insertion is Some((_, _, index)) {
      after_ids[index].push(id)
    }
  }
  if !record {
    for index, patch in patches {
      let expected_before = if forward {
        patch.before_ids
      } else {
        patch.after_ids
      }
      let expected_after = if forward {
        patch.after_ids
      } else {
        patch.before_ids
      }
      guard before_ids[index] == expected_before &&
        after_ids[index] == expected_after else {
        @failure.reject(
          "invalid-operation",
          "XML patch node identities changed",
          part=self.part,
        )
      }
    }
  }
  let displaced_nodes : Map[Int32, Int32] = Map([])
  let nodes = candidate.nodes.mapi((index, node) => {
    let id = ids[index]
    if id != index {
      displaced_nodes[id] = index
    }
    let parent = if node.parent < 0 { -1 } else { ids[node.parent] }
    if node.id == id && node.parent == parent {
      node
    } else {
      { ..node, id, parent, }
    }
  })
  let candidate = {
    ..candidate,
    nodes,
    displaced_nodes,
    origin: self.origin,
    next_id,
  }
  let edit = if record {
    {
      patches: patches.mapi((index, patch) => {
        let node = candidate.node(patch.node)
        {
          ..patch,
          after_offset: patch_positions[index] - node.start,
          before_ids: before_ids[index],
          after_ids: after_ids[index],
        }
      }),
    }
  } else {
    { patches, }
  }
  (candidate, edit)
}
