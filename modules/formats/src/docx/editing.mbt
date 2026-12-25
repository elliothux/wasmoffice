///|
let history_entry_limit = 100

///|
let history_byte_limit = 4194304

///|
fn Edit::media_bytes(self : Edit) -> Int64 {
  self.created_media
  .values()
  .fold(init=0L, (sum, bytes) => sum + bytes.length().to_int64())
}

///|
pub const TextCommandUnits : Int32 = 65536

///|
#derive(Eq)
pub(all) struct Position {
  paragraph : Int32
  offset : Int32
  affinity : String
  bidiLevel : Int32?
  frameStart : Int32?
}

///|
pub impl ToJson for Position with fn to_json(self) -> Json {
  let fields = {
    "paragraph": Json(self.paragraph),
    "offset": Json(self.offset),
    "affinity": Json(self.affinity),
  }
  if self.bidiLevel is Some(level) {
    fields["bidiLevel"] = Json(level)
  }
  if self.frameStart is Some(start) {
    fields["frameStart"] = Json(start)
  }
  Json::object(fields)
}

///|
pub extend Position with Eq::{equal, not_equal}

///|
pub extend Position with ToJson::{to_json}

///|
#derive(Eq, ToJson)
pub(all) struct Selection {
  anchor : Position
  focus : Position
}

///|
pub extend Selection with Eq::{equal, not_equal}

///|
pub extend Selection with ToJson::{to_json}

///|
priv struct Edit {
  xml : Array[@xml.Edit]
  parts : Map[String, Array[@xml.Edit]]
  created : Map[String, @xml.Document]
  created_media : Map[String, Bytes]
  before : Selection?
  after : Selection?
  paragraphs : Array[Int32]
  bytes : Int32
}

///|
priv struct HistoryEdit {
  edit : Edit
  removed_parts : Map[String, @xml.Document]
  removed_media : Map[String, Bytes]
  before_removed : Array[String]
  after_removed : Array[String]
  before_content_revision : Int32
  after_content_revision : Int32
}

///|
priv struct PreparedEdit {
  edit : Edit
  document : @xml.Document
  typing_text : Int32?
  join_group : Bool
}

///|
fn Session::editable_texts(
  self : Session,
  paragraph : Int32,
  notes~ : Bool = false,
  inlineControls~ : Bool = false,
  tree~ : WordTree = self.tree_for(self.document()),
) -> Array[TextNode] raise @failure.Failure {
  if tree.has_review_markup(paragraph) {
    ignore(tree.review_text_parts(paragraph))
  } else {
    tree.check_editable_paragraph(
      paragraph,
      part=self.main,
      pictures=true,
      fields=true,
      math=true,
      notes~,
      inlineControls~,
    )
  }
  self.check_native_drawings(tree, paragraph)
  tree.paragraph_texts(paragraph)
}

///|
fn validate_position(
  position : Position,
  boundaries : Array[Int32],
) -> Unit raise @failure.Failure {
  if position.frameStart is Some(start) &&
    (start <= position.offset || boundaries.binary_search(start) is Err(_)) {
    @failure.reject("invalid-position", "Invalid preferred frame boundary")
  }
  if position.bidiLevel is Some(level) && (level < 0 || level > 126) {
    @failure.reject("invalid-position", "Invalid cursor direction level")
  }
  guard (position.affinity == "before" || position.affinity == "after") &&
    boundaries.binary_search(position.offset) is Ok(_) else {
    @failure.reject(
      "invalid-position", "Position must be an extended grapheme boundary",
    )
  }
}

///|
fn Session::check_revision(
  self : Session,
  revision : Int32,
) -> Unit raise @failure.Failure {
  self.check_revision_value(revision)
  self.check_idle()
}

///|
fn Session::check_revision_value(
  self : Session,
  revision : Int32,
) -> Unit raise @failure.Failure {
  ignore(self.document())
  guard self.revision == revision else {
    @failure.reject("stale-revision", "Revision does not match current session")
  }
}

///|
pub struct EditState {
  priv revision : Int32
  priv contentRevision : Int32
  priv readOnlyReason : String
  priv defaultTabStop : Double
  formatting : FormattingQuery?
  priv selection : Json
  priv canUndo : Bool
  priv canRedo : Bool
  priv affectedParagraphs : Array[Int32]
  priv historyBytes : Int32
  priv historyEntries : Int32
  priv historyEntryLimit : Int32
  priv historyByteLimit : Int32
  priv commandLimit : Int32
  priv compositionId : Json
  priv drawingGestureId : Json
}

///|
pub impl ToJson for EditState with fn to_json(self) {
  {
    "revision": self.revision,
    "contentRevision": self.contentRevision,
    "readOnlyReason": self.readOnlyReason,
    "defaultTabStop": self.defaultTabStop,
    "formatting": self.formatting
    .map(format => Json(format))
    .unwrap_or(Json::null()),
    "selection": self.selection,
    "canUndo": self.canUndo,
    "canRedo": self.canRedo,
    "affectedParagraphs": self.affectedParagraphs,
    "historyBytes": self.historyBytes,
    "historyEntries": self.historyEntries,
    "historyEntryLimit": self.historyEntryLimit,
    "historyByteLimit": self.historyByteLimit,
    "commandLimit": self.commandLimit,
    "compositionId": self.compositionId,
    "drawingGestureId": self.drawingGestureId,
  }
}

///|
pub extend EditState with ToJson::{to_json}

///|
fn Session::edit_snapshot(
  self : Session,
  affected : Array[Int32],
) -> EditState raise @failure.Failure {
  ignore(self.document())
  let current = match (self.composition, self.drawing_gesture) {
    (Some({ prepared: Some(prepared), .. }), _)
    | (_, Some({ prepared: Some(prepared), .. })) => prepared.edit.after
    _ => self.selection
  }
  {
    revision: self.revision,
    contentRevision: self.content_revision,
    readOnlyReason: if self.encrypted_source is Some(_) {
      encrypted_docx_reason
    } else {
      ""
    },
    defaultTabStop: self.default_tab(),
    formatting: if self.composition is None &&
      self.drawing_gesture is None &&
      self.selection is Some(selection) {
      Some(self.formatting_query(self.revision, selection))
    } else {
      None
    },
    selection: match current {
      None => Json::null()
      Some(selection) => selection.to_json()
    },
    canUndo: !self.history.is_empty(),
    canRedo: !self.redo.is_empty(),
    affectedParagraphs: affected,
    historyBytes: self.history_bytes,
    historyEntries: self.history.length() + self.redo.length(),
    historyEntryLimit: history_entry_limit,
    historyByteLimit: history_byte_limit,
    commandLimit: TextCommandUnits,
    compositionId: self.composition
    .map(composition => Json(composition.id))
    .unwrap_or(Json::null()),
    drawingGestureId: self.drawing_gesture
    .map(gesture => Json(gesture.id))
    .unwrap_or(Json::null()),
  }
}

///|
fn Session::edit_result(
  self : Session,
  affected : Array[Int32],
) -> Json raise @failure.Failure {
  Json(self.edit_snapshot(affected))
}

///|
pub fn Session::edit_state(self : Session) -> Json raise @failure.Failure {
  self.edit_result([])
}

///|
pub fn Session::select(
  self : Session,
  revision : Int32,
  selection : Selection,
) -> Json raise @failure.Failure {
  Json(self.select_state(revision, selection))
}

///|
fn Session::select_state(
  self : Session,
  revision : Int32,
  selection : Selection,
) -> EditState raise @failure.Failure {
  self.check_revision(revision)
  for position in [selection.anchor, selection.focus] {
    self.check_position(position)
  }
  let tree = self.tree_for(self.display_document())
  guard tree.text_box_drawing(selection.anchor.paragraph) ==
    tree.text_box_drawing(selection.focus.paragraph) else {
    @failure.reject("protected-content", "Selection crosses text box stories")
  }
  self.selection = Some(selection)
  self.input_group = None
  self.typing_text = None
  self.typing_format = None
  self.vertical_x = None
  self.navigation_layout = -1
  self.edit_snapshot([])
}

///|
/// Validates a logical editing position without changing selection or revision.
pub fn Session::check_position(
  self : Session,
  position : Position,
) -> Unit raise @failure.Failure {
  self.check_position_in(self.display_document(), position)
}

///|
fn Session::check_position_in(
  self : Session,
  document : @xml.Document,
  position : Position,
  check_graphemes~ : Bool = true,
) -> Unit raise @failure.Failure {
  let tree = self.tree_for(document)
  if tree.has_review_markup(position.paragraph) {
    ignore(tree.review_text_parts(position.paragraph))
  } else if tree.control_paragraph(position.paragraph) {
    // Selection is allowed even when the control locks its contents.
    ()
  } else if tree.nodes.contains(position.paragraph) &&
    tree.nodes[position.paragraph].name == "p" &&
    tree
    .descendants(position.paragraph)
    .any(id => note_reference(tree.nodes[id])) {
    // A retained caret does not grant range mutation access to note references.
    self.check_note_paragraph(document, position.paragraph)
  } else {
    tree.check_editable_paragraph(
      position.paragraph,
      part=self.main,
      pictures=true,
      fields=true,
      math=true,
    )
  }
  self.check_native_drawings(tree, position.paragraph)
  let nodes = tree.nodes
  let texts = tree.paragraph_texts(position.paragraph)
  let text = texts.map(node => inline_text(nodes[node.id])).join("")
  validate_position(position, editing_boundaries(text, check_graphemes))
}

///|
fn editing_boundaries(text : String, graphemes : Bool) -> Array[Int32] {
  if graphemes {
    return @layout.grapheme_boundaries(text)
  }
  let result : Array[Int32] = []
  for offset, _ in text.iter2() {
    result.push(offset)
  }
  result.push(text.length())
  result
}

///|
/// Replaces a logical range atomically; LF separators create ordinary paragraphs.
/// A positive input group joins continuous ordinary input at the confirmed caret.
pub fn Session::replace_range(
  self : Session,
  revision : Int32,
  selection : Selection,
  text : String,
  input_group~ : Int32? = None,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let prepared = self.prepare_range(selection, text, input_group~)
  if prepared is Some(prepared) {
    if prepared.edit.bytes == 0 {
      return self.select(revision, prepared.edit.after.unwrap())
    }
    self.commit_edit(
      prepared.edit,
      prepared.document,
      input_group~,
      join_group=prepared.join_group,
      tracking_edit=true,
    )
    self.typing_text = prepared.typing_text
    self.edit_result(prepared.edit.paragraphs)
  } else {
    if input_group is None {
      self.input_group = None
    }
    self.edit_state()
  }
}

///|
fn Session::prepare_range(
  self : Session,
  selection : Selection,
  text : String,
  input_group~ : Int32? = None,
  check_graphemes~ : Bool = true,
) -> PreparedEdit? raise @failure.Failure {
  let tree = self.tree_for(self.document())
  if tree.selected_control_range(selection) is Some(range) {
    self.check_control_typing(tree, range)
    return Some(
      self.prepare_control_input(
        tree,
        range,
        selection.anchor.offset.min(selection.focus.offset),
        selection.anchor.offset.max(selection.focus.offset),
        text,
        native=true,
      ),
    )
  }
  if self.tracking_context is Some(_) ||
    tree.has_review_markup(selection.anchor.paragraph) ||
    tree.has_review_markup(selection.focus.paragraph) {
    let context = self.tracking_context.unwrap_or(("", ""))
    if input_group is Some(group) {
      guard group > 0 &&
        !text.is_empty() &&
        !text.contains("\n") &&
        !text.contains("\u2028") &&
        !text.contains("\t") &&
        !has_region_break(text) else {
        @failure.reject(
          "invalid-operation", "Input group requires ordinary input and a positive id",
        )
      }
    }
    return self.prepare_review_range(
      selection,
      text,
      context.0,
      context.1,
      track=self.tracking_context is Some(_),
    )
  }
  let prepared = self.prepare_plain_range(
    selection,
    text,
    input_group~,
    check_graphemes~,
    notes=true,
    tree~,
  )
  if self.typing_format is Some(patch) &&
    self.selection == Some(selection) &&
    selection.anchor.paragraph == selection.focus.paragraph &&
    selection.anchor.offset == selection.focus.offset &&
    !text.is_empty() &&
    prepared is Some(prepared) {
    return Some(self.prepare_formatted_input(selection, prepared, patch))
  }
  prepared
}

///|
fn edit_bytes(edit : @xml.Edit) -> Int32 raise @failure.Failure {
  let bytes = edit.payload_bytes()
  guard bytes <= history_byte_limit.to_int64() else {
    @failure.reject("limit-exceeded", "Single edit exceeds history byte budget")
  }
  bytes.to_int()
}

///|
fn Session::commit_text(
  self : Session,
  changes : Map[Int32, String],
  after : Selection?,
  paragraph : Int32,
  input_group~ : Int32? = None,
  join_group~ : Bool = false,
) -> Unit raise @failure.Failure {
  let prepared = self.prepare_text(changes, after, paragraph)
  self.commit_edit(prepared.edit, prepared.document, input_group~, join_group~)
}

///|
fn Session::prepare_text(
  self : Session,
  changes : Map[Int32, String],
  after : Selection?,
  paragraph : Int32,
  source~ : Array[@xml.SourceChange] = [],
  object_offsets~ : Map[Int32, Int32] = Map([]),
  notes~ : Bool = false,
  control? : ContentControl,
  tree? : WordTree,
) -> PreparedEdit raise @failure.Failure {
  let document = self.document()
  let (candidate, xml) = self.edit_inline_text(
    document,
    changes,
    source~,
    object_offsets~,
    notes~,
    control?,
    tree=tree.unwrap_or_else(() => self.tree_for(document)),
  )
  {
    edit: {
      xml: [xml],
      parts: Map([]),
      created: Map([]),
      created_media: Map([]),
      before: self.selection,
      after,
      paragraphs: [paragraph],
      bytes: edit_bytes(xml),
    },
    document: candidate,
    typing_text: None,
    join_group: false,
  }
}

///|
fn Session::commit_edit(
  self : Session,
  edit : Edit,
  candidate : @xml.Document,
  input_group~ : Int32? = None,
  join_group~ : Bool = false,
  parts~ : Map[String, @xml.Document] = self.parts,
  media~ : Map[String, Bytes] = self.media,
  removed_parts~ : Map[String, @xml.Document] = Map([]),
  removed_media~ : Map[String, Bytes] = Map([]),
  bookmark_edit~ : Bool = false,
  comment_edit~ : Bool = false,
  protection_edit~ : Bool = false,
  tracking_edit~ : Bool = false,
) -> Unit raise @failure.Failure {
  guard self.tracking_context is None ||
    tracking_edit ||
    comment_edit ||
    protection_edit else {
    @failure.reject(
      "protected-content", "This operation requires revision recording support; turn recording off first",
    )
  }
  if !protection_edit {
    self.check_document_protection()
  }
  let before_removed = self.removed.copy()
  let after_removed = self.removed.filter(name => {
    !parts.contains(name) && !media.contains(name)
  })
  for name, _ in removed_parts {
    if self.opc.names.contains(name.to_lower()) && !after_removed.contains(name) {
      after_removed.push(name)
    }
  }
  for name, _ in removed_media {
    if self.opc.names.contains(name.to_lower()) && !after_removed.contains(name) {
      after_removed.push(name)
    }
  }
  let staged = { ..self, removed: after_removed, }
  let (edit, candidate, parts) = staged.sync_control_bindings(
    edit, candidate, parts,
  )
  let (candidate, formula_edit) = self.table_formula_caches(candidate)
  let edit = if formula_edit is Some(step) {
    { ..edit, xml: [..edit.xml, step], bytes: edit.bytes + edit_bytes(step), }
  } else {
    edit
  }
  let (parts, note_edits, note_bytes) = staged.note_transition(candidate, parts)
  guard note_bytes <= history_byte_limit - edit.bytes else {
    @failure.reject("limit-exceeded", "Note input exceeds history budget")
  }
  let combined = edit.parts.copy()
  for part, steps in note_edits {
    combined.get_or_init(part, () => []).append(steps)
  }
  let edit = { ..edit, parts: combined, bytes: edit.bytes + note_bytes, }
  let original = self.document()
  let tree = self.tree_for(original)
  if !bookmark_edit {
    check_bookmark_integrity(original, candidate, tree)
  }
  if !comment_edit {
    check_comment_integrity(original, candidate, tree)
  }
  let previous = if join_group &&
    edit.parts.is_empty() &&
    edit.created.is_empty() &&
    edit.created_media.is_empty() &&
    removed_parts.is_empty() &&
    removed_media.is_empty() &&
    before_removed == after_removed &&
    input_group is Some(_) &&
    self.input_group == input_group &&
    self.redo.is_empty() {
    self.history
    .last()
    .filter(entry => {
      let old = entry.edit
      old.parts.is_empty() &&
      old.created.is_empty() &&
      old.created_media.is_empty() &&
      entry.removed_parts.is_empty() &&
      entry.removed_media.is_empty() &&
      entry.before_removed == entry.after_removed &&
      old.after == edit.before &&
      old.bytes <= history_byte_limit - edit.bytes
    })
  } else {
    None
  }
  let before_content_revision = previous
    .map(entry => entry.before_content_revision)
    .unwrap_or(self.content_revision)
  self.accept_document(
    candidate,
    edit.after,
    parts~,
    media~,
    removed=after_removed,
  )
  for old in self.redo {
    self.history_bytes -= old.edit.bytes
  }
  self.redo.clear()
  let edit = if previous is Some(entry) {
    let old = entry.edit
    ignore(self.history.pop())
    self.history_bytes -= old.bytes
    old.xml.append(edit.xml)
    let paragraphs = old.paragraphs.copy()
    for paragraph in edit.paragraphs {
      if !paragraphs.contains(paragraph) {
        paragraphs.push(paragraph)
      }
    }
    {
      ..edit,
      xml: old.xml,
      before: old.before,
      paragraphs,
      bytes: old.bytes + edit.bytes,
    }
  } else {
    edit
  }
  let mut media_bytes = self.history.fold(init=edit.media_bytes(), (sum, entry) => {
    sum + entry.edit.media_bytes()
  })
  while !self.history.is_empty() &&
        (
          self.history.length() >= history_entry_limit ||
          self.history_bytes > history_byte_limit - edit.bytes ||
          media_bytes > ImageInputBytes.to_int64()
        ) {
    let oldest = self.history.remove(0).edit
    self.history_bytes -= oldest.bytes
    media_bytes -= oldest.media_bytes()
  }
  self.history.push({
    edit,
    removed_parts,
    removed_media,
    before_removed,
    after_removed,
    before_content_revision,
    after_content_revision: self.content_revision,
  })
  self.history_bytes += edit.bytes
  self.input_group = input_group
}

///|
fn Session::apply_edit(
  self : Session,
  entry : HistoryEdit,
  forward~ : Bool,
) -> Unit raise @failure.Failure {
  let edit = entry.edit
  let original_parts = self.parts
  let mut candidate = self.document()
  // shortcut: Replay reparses XML per step; compact patches during P4 latency work.
  for index in 0..<edit.xml.length() {
    let step = if forward { index } else { edit.xml.length() - 1 - index }
    candidate = candidate.apply(edit.xml[step], forward~)
  }
  let parts = self.parts.copy()
  let media = self.media.copy()
  if !forward {
    for name, doc in entry.removed_parts {
      parts[name] = doc
    }
    for name, bytes in entry.removed_media {
      media[name] = bytes
    }
  }
  for name, steps in edit.parts {
    let mut document = self.part_xml(name)
    for index in 0..<steps.length() {
      let step = if forward { index } else { steps.length() - 1 - index }
      document = document.apply(steps[step], forward~)
    }
    parts[name] = document
  }
  for name, document in edit.created {
    guard !self.opc.names.contains(name.to_lower()) else {
      @failure.reject(
        "invalid-operation", "History cannot replace an original part",
      )
    }
    if forward {
      guard !parts.contains(name) else {
        @failure.reject(
          "invalid-operation", "Created history part already exists",
        )
      }
      parts[name] = document
    } else {
      guard parts.get(name) is Some(current) &&
        current.source() == document.source() else {
        @failure.reject("invalid-operation", "Created history part has changed")
      }
      parts.remove(name)
    }
  }
  for name, bytes in edit.created_media {
    if forward {
      guard !media.contains(name) && !self.opc.names.contains(name.to_lower()) else {
        @failure.reject("invalid-operation", "Created image already exists")
      }
      media[name] = bytes
    } else {
      guard media.get(name) == Some(bytes) else {
        @failure.reject("invalid-operation", "Created image has changed")
      }
      media.remove(name)
    }
  }
  if forward {
    for name, _ in entry.removed_parts {
      parts.remove(name)
    }
    for name, _ in entry.removed_media {
      media.remove(name)
    }
  }
  self.accept_document(
    candidate,
    if forward {
      edit.after
    } else {
      edit.before
    },
    parts~,
    media~,
    removed=if forward {
      entry.after_removed.copy()
    } else {
      entry.before_removed.copy()
    },
    content_revision=if forward {
      entry.after_content_revision
    } else {
      entry.before_content_revision
    },
  )
  if !forward {
    // Retain identity allocation after later edits were undone, for their next redo.
    for name, _ in edit.created {
      edit.created[name] = original_parts[name]
    }
  }
}

///|
fn Session::accept_document(
  self : Session,
  candidate : @xml.Document,
  selection : Selection?,
  parts~ : Map[String, @xml.Document] = self.parts,
  media~ : Map[String, Bytes] = self.media,
  removed~ : Array[String] = self.removed,
  content_revision~ : Int32 = self.revision + 1,
) -> Unit raise @failure.Failure {
  self.check_encrypted_edit()
  guard self.revision < 0x7fffffff else {
    @failure.reject("limit-exceeded", "Revision exhausted")
  }
  self.opc.validate_part_updates(
    self.part_updates(candidate, parts, media),
    removed~,
  )
  let reused = self.main_story.bind(story => {
    if physical_equal(story.document, self.document()) {
      story.rebase_text(candidate)
    } else {
      None
    }
  })
  if reused is None &&
    candidate
    .nodes()
    .any(node => node.uri == word_shape_uri && node.name == "txbx") {
    ignore(
      { ..self, document: Some(candidate), parts, media, removed, }.flow_from(
        candidate,
      ),
    )
  }
  ignore(
    { ..self, document: Some(candidate), parts, media, removed, }.default_tab(),
  )
  let story = reused.unwrap_or_else(() => MainStoryTree::read(candidate))
  let texts = if reused is Some(_) {
    self.texts
  } else {
    docx_texts(story.tree)
  }
  self.document = Some(candidate)
  self.main_story = Some(story)
  self.parts = parts
  self.media = media
  self.removed = removed
  self.texts = texts
  self.selection = selection
  self.typing_text = None
  self.typing_format = None
  self.input_group = None
  self.vertical_x = None
  self.navigation_layout = -1
  self.revision += 1
  self.content_revision = content_revision
  self.extracted_blocks_cache = None
}

///|
pub fn Session::undo_edit(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard self.history.last() is Some(edit) else {
    self.input_group = None
    return self.edit_state()
  }
  self.apply_edit(edit, forward=false)
  ignore(self.history.pop())
  self.redo.push(edit)
  self.edit_result(edit.edit.paragraphs)
}

///|
pub fn Session::redo_edit(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  guard self.redo.last() is Some(edit) else {
    self.input_group = None
    return self.edit_state()
  }
  self.apply_edit(edit, forward=true)
  ignore(self.redo.pop())
  self.history.push(edit)
  self.edit_result(edit.edit.paragraphs)
}
