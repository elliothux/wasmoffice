///|
fn imported_section_markup(
  page : @layout.PageSetup,
  columns : @layout.Columns,
) -> String {
  fn twips(points : Double) -> Int32 {
    (points * 20).round().to_int()
  }
  let children = columns.custom
    .map(column => {
      "<w:col w:w=\"\{twips(column.width)}\" w:space=\"\{twips(column.gap)}\"/>"
    })
    .join("")
  "<w:sectPr xmlns:w=\"\{word_uri}\"><w:type w:val=\"continuous\"/><w:pgSz w:w=\"\{twips(page.width)}\" w:h=\"\{twips(page.height)}\"/><w:pgMar w:top=\"\{twips(page.top)}\" w:right=\"\{twips(page.right)}\" w:bottom=\"\{twips(page.bottom)}\" w:left=\"\{twips(page.left)}\" w:header=\"0\" w:footer=\"0\" w:gutter=\"0\"/><w:cols w:num=\"\{columns.count}\" w:space=\"\{twips(columns.gap)}\" w:equalWidth=\"\{if columns.custom.is_empty() { 1 } else { 0 }}\">\{children}</w:cols></w:sectPr>"
}

///|
fn Session::content_sections(
  self : Session,
  ends : Array[(Int32, @layout.Columns)],
  breaks : Array[Int32],
  page : @layout.PageSetup,
  body_count : Int32,
) -> Unit raise @failure.Failure {
  let document = self.document()
  let tree = WordTree::new(document)
  let body = tree.child(0, "body").unwrap()
  let blocks = tree.children[body].filter(id => tree.nodes[id].name != "sectPr")
  guard blocks.length() == body_count &&
    tree.child(body, "sectPr") is Some(last_section) else {
    @failure.reject(
      "conversion-unavailable", "Imported Word section boundaries could not be located",
    )
  }
  let changes : Array[@xml.SourceChange] = []
  fn marker(index : Int32) -> Int32 raise @failure.Failure {
    let paragraph = blocks[index]
    guard tree.nodes[paragraph].name == "p" &&
      fragment_paragraph_length(tree, paragraph) == 0 else {
      @failure.reject(
        "conversion-unavailable", "Imported Word boundary is not an empty paragraph",
      )
    }
    paragraph
  }
  for index in breaks {
    changes.push(
      section_insertion(
        tree,
        marker(index),
        "<w:r xmlns:w=\"\{word_uri}\"><w:rPr><w:sz w:val=\"2\"/></w:rPr><w:br w:type=\"column\"/></w:r>",
      ),
    )
  }
  let mut last_columns = @layout.Columns::new()
  for (index, columns) in ends {
    ignore(columns.width(page))
    let paragraph = marker(index)
    if index == body_count - 1 {
      last_columns = columns
    } else {
      changes.push(
        tree.paragraph_section_change(
          paragraph,
          imported_section_markup(page, columns),
        ),
      )
    }
  }
  let node = tree.nodes[last_section]
  changes.push({
    node: body,
    offset: node.start - tree.nodes[body].start,
    length: node.end - node.start,
    xml: imported_section_markup(page, last_columns),
  })
  let (candidate, step) = document.edit_source(changes)
  self.commit_edit(
    {
      xml: [step],
      parts: Map([]),
      created: Map([]),
      created_media: Map([]),
      before: self.selection,
      after: self.selection,
      paragraphs: [],
      bytes: edit_bytes(step),
    },
    candidate,
  )
}
