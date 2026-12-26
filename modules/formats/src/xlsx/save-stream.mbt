///|
fn Session::output_plan_stream(
  self : Session,
) -> (
  Map[String, Bytes],
  Array[String],
  Map[String, @archive.StreamReplacement],
) raise @failure.Failure {
  self.check()
  if self.save_compare_cache.0 != self.revision {
    self.save_compare_cache = (self.revision, Map([]))
  }
  let replacements = self.replacements(self.sheets, self.workbook, self.parts)
  let streamed : Map[String, @archive.StreamReplacement] = Map([])
  let mut modified = !self.removed.is_empty()
  let mut shared_count = 0
  let mut sparse_shared_refs = 0
  let mut sparse_shared_delta = 0
  let mut has_sparse_edit = false
  for sheet in self.sheets {
    if self.is_sparse_sheet(sheet.id) {
      if sheet.has_sparse_changes() {
        let (writes, bounds) = sheet.sparse_write_list()
        let merger = SheetMergeStream::new(
          self.opc,
          sheet.id,
          writes,
          dimension_bounds=bounds,
        )
        streamed[sheet.id] = merger.replacement()
        sparse_shared_delta += sheet.sparse_shared_delta()
        if self.row_blocks is Some(blocks) && blocks.part == sheet.id {
          sparse_shared_refs += blocks.scan_state.shared_refs
        }
        has_sparse_edit = true
        modified = true
      }
      continue
    }
    if sheet.deferred || self.sheet_blocks_partial(sheet.id) {
      continue
    }
    if !self.opc.names.contains(sheet.id.to_lower()) {
      modified = modified || !sheet.cells.is_empty()
    } else if !sheet.is_chart() &&
      self.materialized_sparse_sheets.contains(sheet.id) {
      modified = true
    } else if !sheet.is_chart() && !sheet.document.is_original() {
      let differs = match self.save_compare_cache.1.get(sheet.id) {
        Some(cached) => cached
        None => {
          let original = Tree::new(self.read_opc_xml_resumable(sheet.id))
          let data = original
            .one(original.root("worksheet").id, "sheetData")
            .unwrap()
          let changed = cell_sources(original, data.id) !=
            cell_sources(Tree::new(sheet.document), sheet.data)
          self.save_compare_cache.1[sheet.id] = changed
          changed
        }
      }
      if differs {
        modified = true
      }
    }
    for cell in sheet.cells.values() {
      if cell.shared is Some(_) {
        shared_count += 1
      }
    }
  }
  if self.udf_apply_save_policy(replacements) {
    modified = true
  }
  if modified && self.strings_part is Some(part) {
    let document = self.read_opc_xml_resumable(part)
    let root = document.nodes()[0]
    let attrs : Array[(String, String)] = []
    if root.attribute("count") is Some(_) {
      let next_count = if has_sparse_edit {
        (shared_count + sparse_shared_refs + sparse_shared_delta).max(0)
      } else {
        shared_count
      }
      attrs.push(("count", next_count.to_string()))
    }
    attrs.push(("uniqueCount", self.strings.length().to_string()))
    replacements[part] = metadata_attributes(document, root, attrs).bytes()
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
  (replacements, removed, streamed)
}
