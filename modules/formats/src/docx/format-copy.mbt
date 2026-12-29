///|
fn Selection::without_visual_hints(self : Selection) -> Selection {
  {
    anchor: { ..self.anchor, bidiLevel: None, frameStart: None, },
    focus: { ..self.focus, bidiLevel: None, frameStart: None, },
  }
}

///|
/// Captures uniform effective properties; mixed properties are omitted.
pub fn Session::capture_format(
  self : Session,
  revision : Int32,
  selection : Selection,
) -> Json raise @failure.Failure {
  let result = self.formatting_query(revision, selection)
  guard result.reason.is_empty() else {
    @failure.reject("protected-content", result.reason)
  }
  fn uniform(fields : Map[String, FormatSummary]) -> Map[String, Json] {
    let values : Map[String, Json] = Map([])
    for key, field in fields {
      if key != "style" && field is FormatUniform(value) {
        values[key] = value
      }
    }
    values
  }
  {
    "character": uniform(result.character),
    "paragraph": uniform(result.paragraph),
  }
}

///|
/// Applies both property groups atomically as one history entry.
pub fn Session::apply_format(
  self : Session,
  revision : Int32,
  selection : Selection,
  character : CharacterFormat,
  paragraph : ParagraphFormat,
  probe? : @layout.TextProbe,
  images? : @layout.Images,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  character.validate()
  if character.style is Set(key) {
    self.styles([]).validate_style(key, "character")
  }
  let paragraph_empty = paragraph.properties().is_empty() &&
    paragraph.tabs is Keep
  let document = self.document()
  let range = self.formatting_range(
    document,
    selection,
    whole_cells=true,
    fields=true,
    notes=true,
    math=character.math_font_patch(),
  )
  let collapsed = range.start.paragraph == range.end.paragraph &&
    range.start.offset == range.end.offset
  let pending = if self.selection == Some(selection) {
    self.typing_format
  } else {
    None
  }
  let mut candidate = document
  let edits : Array[@xml.Edit] = []
  if !collapsed &&
    self.format_character_document(candidate, selection, character, fields=true)
    is Some((updated, edit)) {
    candidate = updated
    edits.push(edit)
  }
  if !paragraph_empty &&
    self.format_paragraph_document(candidate, selection, paragraph, fields=true)
    is Some((updated, edit)) {
    candidate = updated
    edits.push(edit)
  }
  let mut bytes = 0
  for edit in edits {
    let count = edit_bytes(edit)
    guard count <= history_byte_limit - bytes else {
      @failure.reject("limit-exceeded", "Copied format history budget exceeded")
    }
    bytes += count
  }
  let selection = if edits.is_empty() {
    selection
  } else {
    selection.without_visual_hints()
  }
  if !edits.is_empty() {
    if self.tracking_context is Some(_) {
      ignore(WordTree::new(candidate).revision_entries())
    }
    let tree = WordTree::new(document)
    let math_affected = !range.math_roots(tree).is_empty() ||
      (
        !paragraph_empty &&
        docx_texts(tree).any(item => {
          tree.nodes[item.id].uri == math_uri &&
          range.paragraphs.contains(item.paragraph)
        })
      )
    if math_affected {
      guard probe is Some(probe) else {
        @failure.reject(
          "protected-content", "Formula formatting requires a text probe and font profile",
        )
      }
      let layout = @layout.paginate(
        probe,
        self.flow_from(candidate),
        images.unwrap_or_else(() => @layout.Images::new()),
      )
      guard layout.diagnostics.is_empty() else {
        @failure.reject(
          "unsupported-layout", "Formula formatting requires a complete layout",
        )
      }
    }
    self.commit_edit(
      {
        xml: edits,
        parts: Map([]),
        created: Map([]),
        created_media: Map([]),
        before: self.selection,
        after: Some(selection),
        paragraphs: range.paragraphs,
        bytes,
      },
      candidate,
      tracking_edit=true,
    )
  }
  if collapsed && !character.properties().is_empty() {
    self.typing_format = Some(
      pending.unwrap_or(CharacterFormat::new()).merge(character),
    )
    self.selection = Some(selection)
    self.typing_text = None
    self.input_group = None
  } else if character.properties().is_empty() {
    self.typing_format = pending
  }
  self.edit_result(range.paragraphs)
}
