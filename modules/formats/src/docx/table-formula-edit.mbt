///|
fn Session::table_formula_target(
  self : Session,
  tree : WordTree,
  selection : Selection,
) -> (Int32, Int32?) raise @failure.Failure {
  let paragraph = selection.focus.paragraph
  guard selection.anchor.paragraph == paragraph &&
    tree.nodes.get(paragraph) is Some(node) &&
    node.name == "p" &&
    node.uri == word_uri &&
    tree.nodes.get(node.parent) is Some(cell) &&
    cell.name == "tc" &&
    cell.uri == word_uri else {
    @failure.reject("invalid-position", "Select one table cell paragraph")
  }
  tree.check_editable_paragraph(paragraph, part=self.main, fields=true)
  let formulas = tree.children[paragraph].filter(id => {
    formula_instruction_node(tree.nodes[id])
  })
  let existing = self
    .selected_body_page_field(tree, selection)
    .filter(id => formulas.contains(id))
  match (existing, formulas) {
    (Some(_), _) => (paragraph, existing)
    (None, []) => (paragraph, None)
    (None, [id]) => (paragraph, Some(id))
    _ =>
      @failure.reject("invalid-position", "Select the table formula to update")
  }
}

///|
/// Reads the selected cell's formula instruction or explains why it cannot be edited.
pub fn Session::table_formula(
  self : Session,
  revision : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let tree = self.tree_for(self.document())
  let result = try {
    guard self.selection is Some(selection) else {
      @failure.reject("invalid-position", "Select one table cell paragraph")
    }
    let (_, id) = self.table_formula_target(tree, selection)
    (id.bind(id => tree.nodes[id].attribute("instr", uri=word_uri)), "")
  } catch {
    @failure.Failure(message~, ..) => (None, message)
  }
  {
    "revision": revision,
    "instruction": result.0.map(value => Json(value)).unwrap_or(Json::null()),
    "reason": result.1,
  }
}

///|
/// Inserts a formula at a cell caret or updates the selected cell's existing formula.
pub fn Session::set_table_formula(
  self : Session,
  revision : Int32,
  input : String,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let instruction = input.trim().to_owned()
  guard instruction.length() > 1 &&
    instruction.length() <= 256 &&
    instruction.has_prefix("=") &&
    @xml.valid_text(instruction) &&
    !instruction.iter().any(ch => ch < ' ' && ch != '\t') else {
    @failure.reject(
      "invalid-operation", "Table formulas require an expression beginning with =",
    )
  }
  guard self.selection is Some(selection) else {
    @failure.reject("invalid-position", "Select one table cell paragraph")
  }
  let original = self.document()
  let tree = self.tree_for(original)
  let (paragraph, field) = self.table_formula_target(tree, selection)
  let (candidate, steps, after) = if field is Some(id) {
    if tree.nodes[id].attribute("instr", uri=word_uri) == Some(instruction) {
      let (updated, step) = self.table_formula_caches(original)
      guard step is Some(step) else { return self.edit_state() }
      (updated, [step], selection.without_visual_hints())
    } else {
      let change = comment_attribute_change(
        tree,
        id,
        word_uri,
        "instr",
        property_attribute(instruction),
      )
      let (document, step) = original.edit_source([change])
      (document, [step], selection.without_visual_hints())
    }
  } else {
    guard selection.anchor.offset == selection.focus.offset else {
      @failure.reject(
        "invalid-position", "Place the caret where the formula should be inserted",
      )
    }
    let position = selection.focus
    let change = self.body_field_source(original, position, instruction, "0")
    let (document, step) = original.edit_source([change])
    let focus = {
      ..position,
      offset: position.offset + 1,
      affinity: "before",
      bidiLevel: None,
      frameStart: None,
    }
    (document, [step], { anchor: focus, focus, })
  }
  self.commit_edit(
    {
      xml: steps,
      parts: Map([]),
      created: Map([]),
      created_media: Map([]),
      before: self.selection,
      after: Some(after),
      paragraphs: [paragraph],
      bytes: edit_bytes(steps[0]),
    },
    candidate,
  )
  self.edit_result([paragraph])
}
