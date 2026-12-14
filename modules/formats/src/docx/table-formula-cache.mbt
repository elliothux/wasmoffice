///|
fn formula_instruction_node(node : @xml.Node) -> Bool {
  guard node.uri == word_uri else { return false }
  match node.name {
    "instrText" => node.text.trim().has_prefix("=")
    "fldSimple" =>
      node.attribute("instr", uri=word_uri).unwrap_or("").trim().has_prefix("=")
    _ => false
  }
}

///|
fn Session::table_formula_caches(
  self : Session,
  document : @xml.Document,
) -> (@xml.Document, @xml.Edit?) raise @failure.Failure {
  let nodes = document.nodes()
  let has_formula = match self.main_story {
    Some(story) if story.has_formulas => true
    Some(story) => {
      let (start, end) = document
        .stable_subtree_range(story.document)
        .unwrap_or((0, nodes.length()))
      nodes[start:end].any(formula_instruction_node)
    }
    None => nodes.any(formula_instruction_node)
  }
  guard has_formula else { return (document, None) }
  let changes : Map[Int32, String] = Map([])
  let tree = self.tree_for(document)
  let flow = self.flow_from(document)
  for table in flow.tables {
    ignore(
      table.map_paragraphs(paragraph => {
        let mut formula = false
        for span in paragraph.spans {
          if span.field.has_prefix("TABLEFORMULA:") {
            formula = true
            if tree.nodes[span.node].text != span.text {
              changes[span.node] = span.text
            }
          }
        }
        if formula {
          let fields = tree.running_fields(paragraph.id) catch { _ => Map([]) }
          for id, code in fields {
            if code == "TABLEFORMULA-RESULT" && !tree.nodes[id].text.is_empty() {
              changes[id] = ""
            }
          }
        }
        paragraph
      }),
    )
  }
  if changes.is_empty() {
    (document, None)
  } else {
    let (updated, step) = document.edit_text(changes)
    (updated, Some(step))
  }
}
