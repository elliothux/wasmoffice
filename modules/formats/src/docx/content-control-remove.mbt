///|
/// Removes a native control while retaining its contents and named XML bindings.
pub fn Session::remove_content_control(
  self : Session,
  revision : Int32,
  id : Int32,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  let document = self.document()
  let tree = self.tree_for(document)
  guard tree.content_control(id) is Some(control) else {
    @failure.reject("invalid-operation", "Unknown content control")
  }
  guard tree.can_remove_control(control) else {
    @failure.reject("protected-content", "Content control cannot be removed")
  }
  let node = tree.nodes[id]
  let parent = tree.nodes[node.parent]
  let content = tree.nodes[control.content]
  let paragraphs = tree.control_paragraphs(control)
  let source = document.source()
  let changes : Array[@xml.SourceChange] = []
  fn change(start : Int32, end : Int32, xml : String) -> Unit {
    changes.push({
      node: parent.id,
      offset: start - parent.start,
      length: end - start,
      xml,
    })
  }
  if content.empty {
    change(node.start, node.end, "")
  } else {
    change(node.start, content.opening_end, "")
    change(content.closing_start, node.end, "")
    for id in tree.children[content.id] {
      let child = tree.nodes[id]
      let at = child.opening_end - (if child.empty { 2 } else { 1 })
      let declarations = tree.namespace_additions(id, parent.id)
      if !declarations.is_empty() {
        change(at, at, declarations)
      }
    }
  }
  guard !source[node.start:content.opening_end].contains("<!--") &&
    !source[node.start:content.opening_end].contains("<?") &&
    !source[content.closing_start:node.end].contains("<!--") &&
    !source[content.closing_start:node.end].contains("<?") else {
    @failure.reject(
      "protected-content", "Content control has opaque wrapper markup",
    )
  }
  let (candidate, step) = document.edit_source(changes)
  let edit : Edit = {
    xml: [step],
    parts: Map([]),
    created: Map([]),
    created_media: Map([]),
    before: self.selection,
    after: self.selection.map(range => range.without_visual_hints()),
    paragraphs,
    bytes: edit_bytes(step),
  }
  self.commit_edit(edit, candidate)
  self.edit_result(paragraphs)
}
