///|
fn utf8_size(source : StringView) -> Int64 {
  source
  .iter()
  .fold(init=0L, (size, char) => {
    let value = char.to_int()
    size +
    (if value < 0x80 {
      1L
    } else if value < 0x800 {
      2L
    } else if value < 0x10000 {
      3L
    } else {
      4L
    })
  })
}

///|
fn Node::shift_source(self : Node, shift : Int32) -> Node {
  if shift == 0 {
    return self
  }
  {
    ..self,
    start: self.start + shift,
    opening_end: self.opening_end + shift,
    closing_start: self.closing_start + shift,
    end: self.end + shift,
    attributes: self.attributes.map(attribute => {
      ..attribute,
      start: attribute.start + shift,
      end: attribute.end + shift,
    }),
  }
}

///|
fn shifted_spans(
  spans : Array[(Int32, Int32)],
  after : Int32,
  shift : Int32,
) -> Array[(Int32, Int32)] {
  if shift == 0 || !spans.iter().any(span => span.0 >= after) {
    return spans
  }
  spans.map(span => {
    if span.0 >= after {
      (span.0 + shift, span.1 + shift)
    } else {
      span
    }
  })
}

///|
fn Document::enclosing_edit_nodes(
  self : Document,
  first : AbsolutePatch,
  last : AbsolutePatch,
) -> Array[Int32] {
  let mut low = 0
  let mut high = self.nodes.length()
  while low < high {
    let middle = (low + high) / 2
    if self.nodes[middle].start <= first.start {
      low = middle + 1
    } else {
      high = middle
    }
  }
  let indices : Array[Int32] = []
  let mut index = low - 1
  while index >= 0 {
    let node = self.nodes[index]
    if node.end >= last.end &&
      (
        first.start < last.end ||
        (node.start < first.start && first.start < node.end)
      ) {
      indices.push(index)
    }
    index = if node.parent < 0 {
      -1
    } else {
      self.node_index(node.parent) catch {
        _ => return []
      }
    }
  }
  indices
}

///|
priv enum SubtreeHistory {
  StableIds
  ReplacedIds(Array[Int32], Array[Int32])
}

///|
fn Document::subtree_parse(
  self : Document,
  replacement : Document,
  absolute : Array[AbsolutePatch],
  shift : Int32,
  record : Bool,
  stable_history : Bool,
) -> (Document, SubtreeHistory?)? {
  // The full parser removes a leading UTF-8 BOM before assigning offsets.
  guard replacement.source_view(0, 1) != "\uFEFF" else { return None }
  guard absolute is [first, ..] && first.index >= 0 else { return None }
  let last = absolute.last().unwrap()
  let ancestors = self.enclosing_edit_nodes(first, last)
  guard ancestors is [index, _, ..] else { return None }
  let original = self.nodes[index]
  let end = original.end + shift
  guard end > original.start else { return None }

  let bindings : Map[String, String] = Map([])
  for i = ancestors.length() - 1; i >= 1; i = i - 1 {
    for (prefix, uri) in self.nodes[ancestors[i]].namespaces {
      bindings[prefix] = uri
    }
  }
  let wrapper = StringBuilder()
  wrapper.write_string("<edit")
  for prefix, uri in bindings {
    let name = if prefix.is_empty() { "xmlns" } else { "xmlns:" + prefix }
    let escaped = (escape_text(uri) catch { _ => return None })
      .replace_all(old="\"", new="&quot;")
      .replace_all(old="\t", new="&#9;")
      .replace_all(old="\n", new="&#10;")
    wrapper <+ " \{name}=\"\{escaped}\""
  }
  wrapper.write_char('>')
  let prefix = wrapper.to_string()
  wrapper.write_view(replacement.source_view(original.start, end))
  wrapper.write_string("</edit>")
  let fragment = Document::parse(
    @utf8.encode(wrapper.to_string()),
    self.part,
    self.depth_limit - ancestors.length() + 2,
    self.byte_limit.to_int64(),
  ) catch {
    // The full parser owns error ordering and source offsets.
    _ => return None
  }
  guard fragment.nodes.get(1) is Some(root) &&
    root.start == prefix.length() &&
    root.end == prefix.length() + end - original.start else {
    return None
  }
  let local_shift = original.start - prefix.length()
  if stable_history &&
    absolute.all(patch => {
      patch.start > original.start && patch.end < original.end
    }) &&
    self.update_stable_subtree(
      replacement, index, fragment, local_shift, absolute, shift,
    )
    is Some(document) {
    return Some((document, Some(StableIds)))
  }
  if record &&
    shift == 0 &&
    absolute.length() == 1 &&
    first.start == original.start &&
    first.end == original.end &&
    self.replace_equal_subtree(replacement, index, fragment, local_shift)
    is Some(result) {
    return Some(result)
  }

  let nodes : Array[Node] = []
  let spans : Array[Array[(Int32, Int32)]] = []
  let parents : Array[Int32] = []
  fn append(node : Node, text_spans : Array[(Int32, Int32)]) -> Unit {
    while parents.last() is Some(parent) && nodes[parent].end <= node.start {
      ignore(parents.pop())
    }
    let parent = parents.last().unwrap_or(-1)
    if !node.empty {
      parents.push(nodes.length())
    }
    nodes.push(if node.parent == parent { node } else { { ..node, parent, } })
    spans.push(text_spans)
  }

  for i in 0..<index {
    let node = self.nodes[i]
    if node.end >= original.end {
      append(
        {
          ..node,
          closing_start: node.closing_start + shift,
          end: node.end + shift,
        },
        shifted_spans(self.text_spans[i], original.end, shift),
      )
    } else {
      append(node, self.text_spans[i])
    }
  }
  for i in 1..<fragment.nodes.length() {
    append(
      fragment.nodes[i].shift_source(local_shift),
      shifted_spans(fragment.text_spans[i], 0, local_shift),
    )
  }
  for i = index + 1; i < self.nodes.length(); i = i + 1 {
    let node = self.nodes[i]
    if node.start >= original.end {
      append(
        node.shift_source(shift),
        shifted_spans(self.text_spans[i], original.end, shift),
      )
    }
  }
  Some(
    (
      {
        ..replacement,
        nodes: ReadOnlyArray::from_array(nodes),
        text_spans: spans,
      },
      None,
    ),
  )
}

///|
fn Document::update_stable_subtree(
  self : Document,
  replacement : Document,
  index : Int32,
  fragment : Document,
  shift : Int32,
  patches : Array[AbsolutePatch],
  total_shift : Int32,
) -> Document? {
  let count = fragment.nodes.length() - 1
  let end = self.nodes[index].end
  guard self.nodes.get(index + count - 1) is Some(last) &&
    last.start < end &&
    self.nodes.get(index + count).map(node => node.start >= end).unwrap_or(true) else {
    return None
  }
  let mut patch_index = 0
  let mut shifted = 0
  for i in 0..<count {
    let start = self.nodes[index + i].start
    while patches.get(patch_index) is Some(patch) && patch.end <= start {
      shifted += patch.text.length() - (patch.end - patch.start)
      patch_index += 1
    }
    // Any replacement covering an opening offset must use the history remap.
    guard fragment.nodes[i + 1].start + shift == start + shifted &&
      !(patches.get(patch_index) is Some(patch) && patch.start <= start) else {
      return None
    }
  }
  let nodes = self.nodes[:].to_owned()
  let spans = self.text_spans.copy()
  for i in 0..<count {
    let old = self.nodes[index + i]
    let new = fragment.nodes[i + 1].shift_source(shift)
    let parent = if i == 0 {
      old.parent
    } else {
      self.nodes[index + new.parent - 1].id
    }
    nodes[index + i] = { ..new, id: old.id, parent, }
    spans[index + i] = shifted_spans(fragment.text_spans[i + 1], 0, shift)
  }
  if total_shift != 0 {
    let mut parent = self.nodes[index].parent
    while parent >= 0 {
      let i = self.node_index(parent) catch { _ => return None }
      let node = nodes[i]
      nodes[i] = {
        ..node,
        closing_start: node.closing_start + total_shift,
        end: node.end + total_shift,
      }
      spans[i] = shifted_spans(spans[i], end, total_shift)
      parent = node.parent
    }
    for i in (index + count)..<nodes.length() {
      nodes[i] = nodes[i].shift_source(total_shift)
      spans[i] = shifted_spans(spans[i], end, total_shift)
    }
  }
  Some({
    ..replacement,
    nodes: ReadOnlyArray::from_array(nodes),
    stable_subtree: Some((self.nodes, index, index + count)),
    text_spans: spans,
  })
}

///|
fn Document::replace_equal_subtree(
  self : Document,
  replacement : Document,
  index : Int32,
  fragment : Document,
  shift : Int32,
) -> (Document, SubtreeHistory?)? {
  let count = fragment.nodes.length() - 1
  let end = self.nodes[index].end
  guard self.nodes.get(index + count - 1) is Some(last) &&
    last.start < end &&
    self.nodes.get(index + count).map(node => node.start >= end).unwrap_or(true) &&
    count <= 0x7fffffff - self.next_id else {
    return None
  }
  let nodes = self.nodes[:].to_owned()
  let spans = self.text_spans.copy()
  let displaced = self.displaced_nodes.copy()
  let before : Array[Int32] = []
  let after : Array[Int32] = []
  for i in 0..<count {
    let old = nodes[index + i]
    let new = fragment.nodes[i + 1].shift_source(shift)
    let id = self.next_id + i
    let parent = if i == 0 { old.parent } else { self.next_id + new.parent - 1 }
    before.push(old.id)
    after.push(id)
    displaced.remove(old.id)
    displaced[id] = index + i
    nodes[index + i] = { ..new, id, parent, }
    spans[index + i] = shifted_spans(fragment.text_spans[i + 1], 0, shift)
  }
  Some(
    (
      {
        ..replacement,
        nodes: ReadOnlyArray::from_array(nodes),
        text_spans: spans,
        displaced_nodes: displaced,
        next_id: self.next_id + count,
      },
      Some(ReplacedIds(before, after)),
    ),
  )
}
