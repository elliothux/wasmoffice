///|
fn WordTree::text_box_drawing(self : WordTree, paragraph : Int32) -> Int32? {
  guard self.nodes.get(paragraph) is Some(node) &&
    self.nodes.get(node.parent) is Some(parent) &&
    parent.uri == word_uri &&
    parent.name == "txbxContent" else {
    return None
  }
  for ancestor = parent.parent
      ancestor >= 0
      ancestor = self.nodes[ancestor].parent {
    let node = self.nodes[ancestor]
    if node.uri == word_uri && node.name == "drawing" {
      return Some(ancestor)
    }
    if node.uri == word_uri && ["body", "tc", "p"].contains(node.name) {
      break
    }
  }
  None
}

///|
fn Session::check_text_box_paragraph(
  self : Session,
  tree : WordTree,
  paragraph : Int32,
) -> Unit raise @failure.Failure {
  if tree.text_box_drawing(paragraph) is Some(drawing) {
    self.check_text_box_drawing(tree, drawing)
  }
}

///|
fn Session::check_text_box_drawing(
  self : Session,
  tree : WordTree,
  drawing : Int32,
) -> Unit raise @failure.Failure {
  ignore(self.editable_shape(tree, drawing, text_edit=true))
  let (_, data) = tree.drawing_data(drawing)
  let shape = tree.children[data.id][0]
  let members = tree
    .linked_text_boxes(shape)
    .map(pair => pair.0.filter_map(shape => tree.linked_frame_drawing(shape)))
    .unwrap_or([drawing])
  guard !members.any(id => {
    tree.shape_locked(id, "noTextEdit") || tree.shape_locked(id, "noSelect")
  }) else {
    @failure.reject("protected-content", "Text box text editing is locked")
  }
}
