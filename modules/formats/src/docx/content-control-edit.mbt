///|
priv struct ControlRange {
  control : ContentControl
  paragraph : Int32
  start : Int32
  end : Int32
  texts : Array[TextNode]
}

///|
fn WordTree::control_range(
  self : WordTree,
  control : ContentControl,
  paragraph : Int32,
) -> ControlRange {
  let content = self.nodes[control.content]
  let texts = []
  let mut start = 0
  let mut length = 0
  for text in self.paragraph_texts(paragraph) {
    let node = self.nodes[text.id]
    if node.end <= content.start {
      start += inline_text(node).length()
    } else if node.start >= content.start && node.end <= content.end {
      texts.push(text)
      length += inline_text(node).length()
    }
  }
  { control, paragraph, start, end: start + length, texts, }
}

///|
fn WordTree::controls_in_paragraph(
  self : WordTree,
  paragraph : Int32,
) -> Array[ContentControl] {
  let items = []
  if self.owning_control(paragraph) is Some(control) {
    items.push(control)
  }
  for id in self.descendants(paragraph) {
    if self.content_control(id) is Some(control) {
      items.push(control)
    }
  }
  items
}

///|
fn WordTree::selected_control_range(
  self : WordTree,
  selection : Selection,
) -> ControlRange? {
  let paragraph = selection.anchor.paragraph
  guard paragraph == selection.focus.paragraph &&
    self.control_paragraph(paragraph) else {
    return None
  }
  let start = selection.anchor.offset.min(selection.focus.offset)
  let end = selection.anchor.offset.max(selection.focus.offset)
  let items = self.controls_in_paragraph(paragraph)
  for index = items.length() - 1; index >= 0; index = index - 1 {
    let range = self.control_range(items[index], paragraph)
    if start >= range.start &&
      end <= range.end &&
      (
        start < end ||
        range.start == range.end ||
        (start > range.start && start < range.end) ||
        (start == range.start && selection.anchor.affinity == "after") ||
        (start == range.end && selection.anchor.affinity == "before")
      ) {
      return Some(range)
    }
  }
  None
}

///|
fn Session::check_adjacent_control_input(
  self : Session,
  tree : WordTree,
  selection : Selection,
) -> Unit raise @failure.Failure {
  self.check_document_protection()
  let paragraph = selection.anchor.paragraph
  guard paragraph == selection.focus.paragraph &&
    !tree.has_review_markup(paragraph) &&
    tree.owning_control(paragraph) is None else {
    @failure.reject(
      "protected-content", "Editing crosses a content control boundary",
    )
  }
  self.check_position(selection.anchor)
  self.check_position(selection.focus)
  let start = selection.anchor.offset.min(selection.focus.offset)
  let end = selection.anchor.offset.max(selection.focus.offset)
  for control in tree.controls_in_paragraph(paragraph) {
    let range = tree.control_range(control, paragraph)
    if start < range.end && range.start < end {
      @failure.reject(
        "protected-content", "Editing crosses a content control boundary",
      )
    }
  }
}

///|
fn WordTree::check_control_input(
  self : WordTree,
  range : ControlRange,
  binding~ : Bool = false,
) -> Unit raise @failure.Failure {
  let control = range.control
  if !binding &&
    (!control.can_fill() || !self.control_ancestors_allow_fill(control.node)) {
    @failure.reject("protected-content", "Content control contents are locked")
  }
  guard !self.has_review_markup(range.paragraph) &&
    !self.field_spans.contains(range.paragraph) &&
    range.texts.all(text => {
      let node = self.nodes[text.id]
      self.owning_control(node.id).map(control => control.node) ==
      Some(control.node) &&
      (
        node.name == "t" ||
        (
          ["br", "cr", "tab"].contains(node.name) &&
          !has_region_break(inline_text(node))
        )
      ) &&
      self.children[node.id].is_empty() &&
      !self.source[node.start:node.end].contains("<!--") &&
      !self.source[node.start:node.end].contains("<?")
    }) else {
    @failure.reject(
      "protected-content", "Content control contains protected markup",
    )
  }
}

///|
fn Session::check_control_typing(
  self : Session,
  tree : WordTree,
  range : ControlRange,
) -> Unit raise @failure.Failure {
  guard ["text", "richText", "comboBox"].contains(range.control.kind) else {
    @failure.reject("protected-content", "Use the content control value picker")
  }
  guard self.tracking_context is None else {
    @failure.reject(
      "protected-content", "Content control input requires revision recording to be off",
    )
  }
  tree.check_control_input(range)
}

///|
fn Session::prepare_control_input(
  self : Session,
  tree : WordTree,
  range : ControlRange,
  start : Int32,
  end : Int32,
  text : String,
  source~ : Array[@xml.SourceChange] = [],
  binding~ : Bool = false,
  native~ : Bool = false,
  checkbox_font? : String,
) -> PreparedEdit raise @failure.Failure {
  tree.check_control_input(range, binding~)
  guard self.tracking_context is None else {
    @failure.reject(
      "protected-content", "Content control input requires revision recording to be off",
    )
  }
  let multiline = tree.control_multiline(range.control)
  guard text.length() <= TextCommandUnits &&
    valid_inline_input(text) &&
    !has_region_break(text) &&
    (multiline || !text.iter().any(ch => ['\n', '\u2028', '\t'].contains(ch))) else {
    @failure.reject("invalid-operation", "Invalid content control input")
  }
  let text = text.replace_all(old="\n", new="\u2028")
  let paragraph_text = tree
    .paragraph_texts(range.paragraph)
    .map(node => inline_text(tree.nodes[node.id]))
    .join("")
  let (start, end) = if range.control.placeholder is Some(_) {
    (range.start, range.end)
  } else {
    (start, end)
  }
  let boundaries = @layout.grapheme_boundaries(paragraph_text)
  guard boundaries.binary_search(start) is Ok(_) &&
    boundaries.binary_search(end) is Ok(_) else {
    @failure.reject(
      "invalid-position", "Content control input splits a grapheme",
    )
  }
  let mut insertion = range.texts.last().map(node => node.id)
  let mut offset = range.start
  for node in range.texts {
    let length = inline_text(tree.nodes[node.id]).length()
    if start < offset + length {
      insertion = Some(node.id)
      break
    }
    offset += length
  }
  let changes = Map([])
  offset = range.start
  for node in range.texts {
    let original = inline_text(tree.nodes[node.id])
    let length = original.length()
    let left = (start - offset).clamp(min=0, max=length)
    let right = (end - offset).clamp(min=0, max=length)
    let replacement = original[:left].to_owned() +
      (if insertion == Some(node.id) { text } else { "" }) +
      original[right:].to_owned()
    if replacement != original {
      changes[node.id] = replacement
    }
    offset += length
  }
  let source = source.copy()
  if checkbox_font is Some(font) && insertion is Some(id) {
    let run = tree.nodes[id].parent
    if tree.checkbox_font_change(self.document(), run, font) is Some(change) {
      source.push(change)
    }
  }
  if native &&
    range.control.kind == "comboBox" &&
    range.control.settings is Some(settings) {
    let previous = paragraph_text[range.start:range.end]
    let current = paragraph_text[range.start:start].to_owned() +
      text +
      paragraph_text[end:range.end].to_owned()
    if current[:] != previous || range.control.placeholder is Some(_) {
      let value = tree
        .control_choices(range.control)
        .iter()
        .find_first(pair => pair.1 == current)
        .map(pair => pair.0)
        .unwrap_or(current)
      source.push(
        comment_attribute_change(
          tree,
          settings,
          word_uri,
          "lastValue",
          property_attribute(value),
        ),
      )
    }
  }
  if range.control.placeholder is Some(placeholder) {
    let node = tree.nodes[placeholder]
    let parent = tree.nodes[node.parent]
    source.push({
      node: parent.id,
      offset: node.start - parent.start,
      length: node.end - node.start,
      xml: "",
    })
  }
  if insertion is None && !text.is_empty() {
    let content = tree.nodes[range.control.content]
    let target = if tree.nodes[range.paragraph].parent == content.id {
      tree.nodes[range.paragraph]
    } else {
      content
    }
    let properties = if checkbox_font is Some(font) {
      let fonts = tree.checkbox_font_properties(self.document(), font)
      "<od:rPr>\{fonts}</od:rPr>"
    } else {
      ""
    }
    let markup = "<od:r xmlns:od=\"\{word_uri}\">" +
      properties +
      inline_markup(text, @archive.fit_budget_i32(self.opc.budget.entry_bytes)) +
      "</od:r>"
    source.push(
      if target.empty {
        {
          node: target.id,
          offset: target.opening_end - target.start - 2,
          length: 2,
          xml: ">" + markup + "</" + target.qualified + ">",
        }
      } else {
        {
          node: target.id,
          offset: target.closing_start - target.start,
          length: 0,
          xml: markup,
        }
      },
    )
  }
  let updated = paragraph_text[:start].to_owned() +
    text +
    paragraph_text[end:].to_owned()
  let caret = @layout.grapheme_boundaries(updated)
    .iter()
    .find_first(offset => offset >= start + text.length())
    .unwrap()
  let position : Position = {
    paragraph: range.paragraph,
    offset: caret,
    affinity: "before",
    bidiLevel: None,
    frameStart: None,
  }
  self.prepare_text(
    changes,
    Some({ anchor: position, focus: position, }),
    range.paragraph,
    source~,
    control=range.control,
    tree~,
  )
}

///|
fn WordTree::control_choices(
  self : WordTree,
  control : ContentControl,
) -> Array[(String, String)] {
  guard control.settings is Some(settings) &&
    ["dropDownList", "comboBox"].contains(control.kind) else {
    return []
  }
  self.children[settings].filter_map(id => {
    let item = self.nodes[id]
    guard item.uri == word_uri &&
      item.name == "listItem" &&
      item.attribute("value", uri=word_uri) is Some(value) else {
      return None
    }
    Some((value, item.attribute("displayText", uri=word_uri).unwrap_or(value)))
  })
}

///|
fn WordTree::control_checked(self : WordTree, control : ContentControl) -> Bool {
  control.settings
  .bind(id => self.drawing_child(id, "checked", uri=word_2010_uri))
  .map(id => {
    ["1", "true", "on"].contains(
      self.nodes[id].attribute("val", uri=word_2010_uri).unwrap_or("1"),
    )
  })
  .unwrap_or(false)
}

///|
/// Lists the body content controls at their source ranges for the current revision.
pub fn Session::content_controls(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let tree = self.tree_for(self.document())
  let body = tree.child(0, "body").unwrap()
  let items = []
  for id in tree.descendants(body) {
    if tree.content_control(id) is Some(control) {
      guard items.length() < 4096 else {
        @failure.reject(
          "limit-exceeded", "Content-control catalog exceeds 4096 entries",
        )
      }
      let paragraphs = tree.control_paragraphs(control)
      let ranges = paragraphs.map(paragraph => {
        let range = tree.control_range(control, paragraph)
        Json({ "paragraph": paragraph, "start": range.start, "end": range.end })
      })
      let item : Json = {
        "id": id,
        "kind": control.kind,
        "title": control.properties
        .bind(p => tree.value(p, "alias"))
        .unwrap_or(""),
        "tag": control.properties.bind(p => tree.value(p, "tag")).unwrap_or(""),
        "lock": control.lock,
        "canFill": control.can_fill() && tree.control_ancestors_allow_fill(id),
        "canRemove": tree.can_remove_control(control),
        "placeholder": control.placeholder is Some(_),
        "choices": tree
        .control_choices(control)
        .map(pair => Json({ "value": pair.0, "label": pair.1 })),
        "checked": tree.control_checked(control),
        "multiline": tree.control_multiline(control),
        "selectedValue": control.settings
        .bind(p => tree.nodes[p].attribute("lastValue", uri=word_uri))
        .unwrap_or(""),
        "text": paragraphs
        .map(paragraph => {
          tree.control_range(control, paragraph).texts
          .map(text => inline_text(tree.nodes[text.id]))
          .join("")
        })
        .join("\n"),
        "date": control.settings
        .bind(p => tree.nodes[p].attribute("fullDate", uri=word_uri))
        .unwrap_or(""),
        "ranges": ranges,
      }
      items.push(item)
    }
  }
  { "revision": revision, "items": items }
}

///|
fn WordTree::control_paragraphs(
  self : WordTree,
  control : ContentControl,
) -> Array[Int32] {
  let parent = self.nodes[control.node].parent
  if self.nodes[parent].uri == word_uri && self.nodes[parent].name == "p" {
    [parent]
  } else {
    self
    .descendants(control.content)
    .filter(id => {
      let node = self.nodes[id]
      node.uri == word_uri && node.name == "p"
    })
  }
}

///|
/// Changes a native control value and its displayed result in one undoable edit.
pub fn Session::set_content_control(
  self : Session,
  revision : Int32,
  id : Int32,
  value : String,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let tree = self.tree_for(self.document())
  guard tree.content_control(id) is Some(control) &&
    tree.control_paragraphs(control) is [paragraph] else {
    @failure.reject(
      "protected-content", "This control has no single editable paragraph",
    )
  }
  let range = tree.control_range(control, paragraph)
  let source = []
  let text = match control.kind {
    "dropDownList" | "comboBox" =>
      match
        tree.control_choices(control).iter().find_first(pair => pair.0 == value) {
        Some((choice, label)) => {
          source.push(
            comment_attribute_change(
              tree,
              control.settings.unwrap(),
              word_uri,
              "lastValue",
              property_attribute(choice),
            ),
          )
          label
        }
        None if control.kind == "comboBox" => {
          source.push(
            comment_attribute_change(
              tree,
              control.settings.unwrap(),
              word_uri,
              "lastValue",
              property_attribute(value),
            ),
          )
          value
        }
        None =>
          @failure.reject("invalid-operation", "Unknown content control choice")
      }
    "checkbox" => tree.control_checkbox_text(control, value, source)
    "date" => tree.control_date_text(control, value, source)
    _ => value
  }
  let prepared = self.prepare_control_input(
    tree,
    range,
    range.start,
    range.end,
    text,
    source~,
    checkbox_font?=tree.control_checkbox_font(control, value == "true"),
  )
  self.commit_edit(prepared.edit, prepared.document)
  self.edit_result(prepared.edit.paragraphs)
}
