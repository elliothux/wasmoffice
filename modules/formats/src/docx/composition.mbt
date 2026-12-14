///|
priv struct Composition {
  id : Int32
  selection : Selection
  prepared : PreparedEdit?
}

///|
/// Requires an open session with no pending composition before persistence or editing.
pub fn Session::check_idle(self : Session) -> Unit raise @failure.Failure {
  ignore(self.document())
  guard self.composition is None && self.drawing_gesture is None else {
    @failure.reject(
      "busy", "Complete or cancel composition or drawing gesture before this operation",
    )
  }
}

///|
fn Session::display_document(
  self : Session,
) -> @xml.Document raise @failure.Failure {
  let original = self.document()
  if self.drawing_gesture is Some({ prepared: Some(prepared), .. }) {
    return prepared.document
  }
  match self.composition {
    Some({ prepared: Some(prepared), .. }) => prepared.document
    _ => original
  }
}

///|
fn Session::check_composition(
  self : Session,
  revision : Int32,
  id : Int32,
) -> Composition raise @failure.Failure {
  self.check_revision_value(revision)
  guard self.composition is Some(composition) && composition.id == id else {
    @failure.reject(
      "stale-composition", "Composition id does not match current session",
    )
  }
  composition
}

///|
fn Session::prepare_composition(
  self : Session,
  composition : Composition,
  text : String,
) -> PreparedEdit? raise @failure.Failure {
  guard !text.contains("\n") else {
    @failure.reject("invalid-operation", "Composition must not contain LF")
  }
  if text.is_empty() {
    return None
  }
  self.prepare_range(composition.selection, text)
}

///|
/// Begins one tentative replacement at the current selection without changing history.
pub fn Session::begin_composition(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_document_protection()
  guard self.selection is Some(selection) else {
    @failure.reject("invalid-operation", "Composition requires a selection")
  }
  let tree = WordTree::new(self.document())
  if tree.selected_control_range(selection) is Some(range) {
    self.check_control_typing(tree, range)
    self.check_position(selection.anchor)
    self.check_position(selection.focus)
  } else if tree.control_paragraph(selection.anchor.paragraph) {
    self.check_adjacent_control_input(tree, selection)
  } else if selection.anchor.paragraph == selection.focus.paragraph &&
    tree.has_review_markup(selection.anchor.paragraph) {
    self.check_position(selection.anchor)
    self.check_position(selection.focus)
  } else if self.table_cell_range(
      tree,
      selection,
      pictures=true,
      fields=true,
      math=true,
      notes=true,
    )
    is None {
    ignore(
      self.paragraph_range_in(
        self.document(),
        tree,
        selection,
        structural=selection.anchor.paragraph != selection.focus.paragraph,
        sectionBoundary=true,
        fields=true,
        math=true,
        tables=true,
        notes=true,
      ),
    )
  }
  guard self.composition_id < 0x7fffffff else {
    @failure.reject("limit-exceeded", "Composition identity exhausted")
  }
  self.composition_id += 1
  self.composition = Some({
    id: self.composition_id,
    selection,
    prepared: None,
  })
  self.input_group = None
  self.typing_text = None
  self.vertical_x = None
  self.navigation_layout = -1
  self.edit_state()
}

///|
/// Replaces the current preview from the original range; failed updates keep the last preview.
pub fn Session::update_composition(
  self : Session,
  revision : Int32,
  id : Int32,
  text : String,
) -> Json raise @failure.Failure {
  let composition = self.check_composition(revision, id)
  let prepared = self
    .prepare_composition(composition, text)
    .map(candidate => {
      let (edit, document, parts) = self.sync_control_bindings(
        candidate.edit,
        candidate.document,
        self.parts,
      )
      let (parts, _, bytes) = self.note_transition(document, parts)
      guard bytes <= history_byte_limit - edit.bytes else {
        @failure.reject(
          "limit-exceeded", "Note composition exceeds history budget",
        )
      }
      self.opc.validate_part_updates(
        self.part_updates(document, parts, self.media),
      )
      if document
        .nodes()
        .any(node => node.uri == word_shape_uri && node.name == "txbx") {
        ignore(self.flow_from(document))
      }
      { ..candidate, edit, document, }
    })
  let affected = composition.prepared
    .map(edit => edit.edit.paragraphs.copy())
    .unwrap_or([])
  if prepared is Some(candidate) {
    for paragraph in candidate.edit.paragraphs {
      if !affected.contains(paragraph) {
        affected.push(paragraph)
      }
    }
  }
  self.composition = Some({ ..composition, prepared, })
  self.edit_result(affected)
}

///|
/// Commits authoritative final text as at most one edit; empty text cancels.
pub fn Session::commit_composition(
  self : Session,
  revision : Int32,
  id : Int32,
  text : String,
) -> Json raise @failure.Failure {
  let composition = self.check_composition(revision, id)
  let prepared = self.prepare_composition(composition, text)
  let affected = composition.prepared
    .map(edit => edit.edit.paragraphs.copy())
    .unwrap_or([])
  if prepared is Some(prepared) {
    if prepared.edit.bytes == 0 {
      self.composition = None
      return self.select(revision, prepared.edit.after.unwrap())
    }
    self.commit_edit(prepared.edit, prepared.document, tracking_edit=true)
    self.typing_text = prepared.typing_text
    for paragraph in self.history.last().unwrap().edit.paragraphs {
      if !affected.contains(paragraph) {
        affected.push(paragraph)
      }
    }
  }
  self.composition = None
  self.edit_result(affected)
}

///|
/// Discards the tentative document and retains committed selection, revision and history.
pub fn Session::cancel_composition(
  self : Session,
  revision : Int32,
  id : Int32,
) -> Json raise @failure.Failure {
  let composition = self.check_composition(revision, id)
  self.composition = None
  self.edit_result(
    composition.prepared.map(edit => edit.edit.paragraphs).unwrap_or([]),
  )
}
