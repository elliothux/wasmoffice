///|
fn Session::output_plan(
  self : Session,
) -> (Map[String, Bytes], Array[String]) raise @failure.Failure {
  self.check()
  let replacements = self.replacements(self.sheets, self.workbook, self.parts)
  let mut modified = !self.removed.is_empty()
  let mut shared_count = 0
  for sheet in self.sheets {
    if sheet.deferred || self.sheet_blocks_partial(sheet.id) {
      continue
    }
    if !self.opc.names.contains(sheet.id.to_lower()) {
      modified = modified || !sheet.cells.is_empty()
    } else if !sheet.is_chart() && !sheet.document.is_original() {
      let original = Tree::new(self.opc.xml(sheet.id))
      let data = original
        .one(original.root("worksheet").id, "sheetData")
        .unwrap()
      if cell_sources(original, data.id) !=
        cell_sources(Tree::new(sheet.document), sheet.data) {
        modified = true
      }
    }
    for cell in sheet.cells.values() {
      if cell.shared is Some(_) {
        shared_count += 1
      }
    }
  }
  if modified && self.strings_part is Some(part) {
    let document = self.opc.xml(part)
    let root = document.nodes()[0]
    replacements[part] = metadata_attributes(document, root, [
      ("count", shared_count.to_string()),
      ("uniqueCount", self.strings.length().to_string()),
    ]).bytes()
  }
  let removed = [
    ..self.removed,
    ..if modified {
      self.save_metadata(replacements)
    } else {
      []
    },
  ]
  if modified {
    self.save_dynamic_metadata(replacements)
  }
  (replacements, removed)
}
