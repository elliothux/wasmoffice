///|
fn WordTree::control_text(self : WordTree, range : ControlRange) -> String {
  range.texts.map(item => inline_text(self.nodes[item.id])).join("")
}

///|
fn shift_bound_selection(
  selection : Selection?,
  range : ControlRange,
  length : Int32,
) -> Selection? {
  fn shift(position : Position) -> Position {
    if position.paragraph != range.paragraph || position.offset <= range.start {
      position
    } else {
      let offset = if position.offset >= range.end {
        position.offset + length - (range.end - range.start)
      } else {
        range.start
      }
      { ..position, offset, bidiLevel: None, frameStart: None, }
    }
  }
  selection.map(selection => {
    anchor: shift(selection.anchor),
    focus: shift(selection.focus),
  })
}

///|
fn Session::sync_control_bindings(
  self : Session,
  edit : Edit,
  candidate : @xml.Document,
  parts : Map[String, @xml.Document],
) -> (Edit, @xml.Document, Map[String, @xml.Document]) raise @failure.Failure {
  guard self.main_story is Some(story) && story.has_bindings else {
    return (edit, candidate, parts)
  }
  let stores = self.control_stores()
  let next = self.tree_for(candidate)
  let changed : Map[(String, Int32), String] = Map([])
  let peers : Array[(Int32, Int32, (String, Int32))] = []
  let previous_parts : Map[String, @xml.Document] = Map([])
  for id in next.order {
    guard next.content_control(id) is Some(control) &&
      next.control_binding(control) is Some(binding) else {
      continue
    }
    guard peers.length() < 4096 else {
      @failure.reject(
        "limit-exceeded", "Too many content controls bound to custom XML",
      )
    }
    let paragraphs = next.control_paragraphs(control)
    let previous = story.tree.content_control(id)
    let target = self.control_store_target(
      next, control, binding, stores, parts,
    )
    guard paragraphs is [paragraph] else { continue }
    let range = next.control_range(control, paragraph)
    let text = next.control_text(range)
    let old_text = previous.bind(previous => {
      if story.tree.control_paragraphs(previous) is [paragraph] {
        Some(
          story.tree.control_text(story.tree.control_range(previous, paragraph)),
        )
      } else {
        None
      }
    })
    let edited = old_text is Some(old) &&
      (
        old != text ||
        (
          previous.bind(item => item.placeholder) is Some(_) &&
          control.placeholder is None
        )
      )
    guard target is Some(target) else {
      if edited {
        @failure.reject(
          "protected-content", "Content control has an unsupported custom XML binding",
        )
      }
      continue
    }
    let key = (target.part, target.node)
    peers.push((id, paragraph, key))
    let previous_part = previous_parts.get_or_init(target.part, () => {
      self.part_xml(target.part)
    })
    let data = parts.get(target.part).unwrap_or(previous_part).node(target.node).text
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\n", new="\u2028")
    let prior_data = previous_part.node(target.node).text
      .replace_all(old="\r\n", new="\n")
      .replace_all(old="\n", new="\u2028")
    let value = if edited {
      guard prior_data == data || text == data else {
        @failure.reject(
          "protected-content", "Content control and custom XML changes disagree",
        )
      }
      text
    } else if data != prior_data {
      data
    } else {
      continue
    }
    guard !changed.contains(key) || changed[key] == value else {
      @failure.reject(
        "protected-content", "Two edits set different values for the same custom XML text node",
      )
    }
    changed[key] = value
  }
  guard !changed.is_empty() else { return (edit, candidate, parts) }
  let parts = parts.copy()
  let part_edits = edit.parts.map((_, steps) => steps.copy())
  let mut bytes = edit.bytes
  for key, value in changed {
    let (part, node) = key
    let original = parts.get(part).unwrap_or(previous_parts[part])
    if original.node(node).text == value.replace_all(old="\u2028", new="\n") {
      continue
    }
    let (document, delta) = replace_control_store_text(original, node, value)
    let size = edit_bytes(delta)
    guard size <= history_byte_limit - bytes else {
      @failure.reject(
        "limit-exceeded", "Bound content control history exceeds budget",
      )
    }
    bytes += size
    parts[part] = document
    part_edits.get_or_init(part, () => []).push(delta)
  }
  let mut document = candidate
  let mut after = edit.after
  let steps = edit.xml.copy()
  let affected = edit.paragraphs.copy()
  for (id, paragraph, key) in peers {
    guard changed.get(key) is Some(value) else { continue }
    let tree = self.tree_for(document)
    let control = tree.content_control(id).unwrap()
    let range = tree.control_range(control, paragraph)
    if tree.control_text(range) == value && control.placeholder is None {
      continue
    }
    let view = { ..self, document: Some(document), }
    let prepared = view.prepare_control_input(
      tree,
      range,
      range.start,
      range.end,
      value,
      binding=true,
    )
    guard prepared.edit.bytes <= history_byte_limit - bytes else {
      @failure.reject(
        "limit-exceeded", "Bound content control history exceeds budget",
      )
    }
    bytes += prepared.edit.bytes
    after = shift_bound_selection(after, range, value.length())
    document = prepared.document
    steps.append(prepared.edit.xml)
    if !affected.contains(paragraph) {
      affected.push(paragraph)
    }
  }
  (
    {
      ..edit,
      xml: steps,
      parts: part_edits,
      after,
      paragraphs: affected,
      bytes,
    },
    document,
    parts,
  )
}

///|
/// Changes the custom XML text node and refreshes every control bound to it atomically.
pub fn Session::set_bound_control_data(
  self : Session,
  revision : Int32,
  id : Int32,
  value : String,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let document = self.document()
  let tree = self.tree_for(document)
  guard value.length() <= TextCommandUnits &&
    tree.content_control(id) is Some(control) &&
    tree.control_paragraphs(control) is [_] &&
    tree.control_binding(control) is Some(binding) &&
    self.control_store_target(
      tree,
      control,
      binding,
      self.control_stores(),
      self.parts,
    )
    is Some(target) else {
    @failure.reject(
      "protected-content", "Select a supported custom XML text binding",
    )
  }
  let original = self.part_xml(target.part)
  if original.node(target.node).text == value {
    return self.edit_state()
  }
  let (updated, delta) = replace_control_store_text(
    original,
    target.node,
    value,
  )
  let parts = self.parts.copy()
  parts[target.part] = updated
  self.commit_edit(
    {
      xml: [],
      parts: Map([(target.part, [delta])]),
      created: Map([]),
      created_media: Map([]),
      before: self.selection,
      after: self.selection,
      paragraphs: [],
      bytes: edit_bytes(delta),
    },
    document,
    parts~,
  )
  self.edit_state()
}
