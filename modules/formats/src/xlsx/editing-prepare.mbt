///|
fn Sheet::prepare(
  self : Sheet,
  updates : Map[String, CellContent],
  styles~ : Map[String, Int32] = Map([]),
  preserve_values~ : Bool = false,
  fragments~ : Map[String, String] = Map([]),
  deletions~ : Set[String] = Set([]),
  row_deletions~ : Set[Int32] = Set([]),
  dimension_ref~ : String? = None,
  max_payload_bytes~ : Int64? = None,
) -> (@xml.Document, @xml.Edit) raise @failure.Failure {
  let mut est_payload = 0L
  fn check_payload(add : Int64) -> Unit raise @failure.Failure {
    est_payload += add
    if max_payload_bytes is Some(limit) && est_payload > limit {
      @failure.reject(
        "limit-exceeded", "Materialized history edit exceeds history payload budget",
      )
    }
  }
  guard !self.is_chart() else {
    @failure.reject("protected-content", "Chart sheets have no cells")
  }
  let tree = if deletions.is_empty() &&
    row_deletions.is_empty() &&
    dimension_ref is None {
    self
    .cell_edit_tree(self.document, updates)
    .map(scope => scope.0)
    .unwrap_or_else(() => Tree::new(self.document))
  } else {
    Tree::new(self.document)
  }
  fn markup(
    address : Address,
    value : CellContent,
  ) -> String raise @failure.Failure {
    let name = address.name()
    fragments
    .get(name)
    .unwrap_or_else(() => {
      self.cell_xml(tree, address, value, style=styles.get(name))
    })
  }
  let changes : Array[@xml.SourceChange] = []
  let pending : Map[Int32, Array[(Address, CellContent)]] = Map([])
  for name, value in updates {
    let address = Address::parse(name)
    if self.cells.get(name) is Some(cell) {
      let node = tree.nodes[cell.node]
      if preserve_values && styles.get(name) is Some(style) {
        let meta = metadata_changes(node, [("s", style.to_string())])
        for m in meta {
          check_payload((m.length + m.xml.length()).to_int64() * 2L)
        }
        changes.append(meta)
        continue
      }
      let row = tree.nodes[node.parent]
      check_payload((node.end - node.start).to_int64() * 2L)
      let xml = markup(address, value)
      check_payload(xml.length().to_int64() * 2L)
      changes.push({
        node: row.id,
        offset: node.start - row.start,
        length: node.end - node.start,
        xml,
      })
    } else if value.value != Blank ||
      value.formula is Some(_) ||
      styles.contains(name) {
      if pending.get(address.row) is Some(items) {
        items.push((address, value))
      } else {
        pending[address.row] = [(address, value)]
      }
    }
  }
  let full_row_deletions : Set[Int32] = Set([])
  for r in row_deletions {
    if self.rows.get(r) is Some(row_id) {
      let has_write = pending.contains(r) ||
        updates.keys().any(k => Address::parse(k).row == r)
      let all_deleted = self.cell_columns
        .get(r)
        .unwrap_or([])
        .iter()
        .all(c => deletions.contains(Address::{ row: r, column: c, }.name()))
      if !has_write && all_deleted {
        full_row_deletions.insert(r)
        let data_node = tree.nodes[self.data]
        let row_node = tree.nodes[row_id]
        check_payload((row_node.end - row_node.start).to_int64() * 2L)
        changes.push({
          node: data_node.id,
          offset: row_node.start - data_node.start,
          length: row_node.end - row_node.start,
          xml: "",
        })
      }
    }
  }
  for name in deletions {
    if full_row_deletions.contains(Address::parse(name).row) {
      continue
    }
    if self.cells.get(name) is Some(cell) {
      let node = tree.nodes[cell.node]
      let row = tree.nodes[node.parent]
      check_payload((node.end - node.start).to_int64() * 2L)
      changes.push({
        node: row.id,
        offset: node.start - row.start,
        length: node.end - node.start,
        xml: "",
      })
    }
  }
  if dimension_ref is Some(ref_str) {
    if tree.one(tree.sheet_root().id, "dimension") is Some(dim_node) {
      let meta = metadata_changes(dim_node, [("ref", ref_str)])
      for m in meta {
        check_payload((m.length + m.xml.length()).to_int64() * 2L)
      }
      changes.append(meta)
    }
  }
  // Combine insertions at the same source offset into one XML patch.
  let insertions : Map[(Int32, Int32), String] = Map([])
  let row_numbers = pending.keys().collect()
  row_numbers.sort()
  for row_number in row_numbers {
    let items = pending[row_number]
    items.sort_by((a, b) => a.0.column.compare(b.0.column))
    if self.rows.get(row_number) is Some(row_id) {
      let row = tree.nodes[row_id]
      for (address, value) in items {
        let next = self.cell_columns
          .get(row_number)
          .unwrap_or([])
          .iter()
          .find_first(column => column > address.column)
          .map(column => {
            tree.nodes[self.cells.at_address({ row: row_number, column, }).node]
          })
        let fallback_offset = if row.empty {
          row.opening_end - row.start - 2
        } else {
          tree
          .one(row_id, "extLst")
          .map(ext => ext.start - row.start)
          .unwrap_or(row.closing_start - row.start)
        }
        let offset = next
          .map(node => node.start - row.start)
          .unwrap_or(fallback_offset)
        let key = (row_id, offset)
        let cell_xml = markup(address, value)
        check_payload(cell_xml.length().to_int64() * 2L)
        insertions[key] = insertions.get(key).unwrap_or("") + cell_xml
      }
    } else {
      let data = tree.nodes[self.data]
      let prefix = data.qualified[:data.qualified.length() - 9].to_owned()
      let content = items.map(item => markup(item.0, item.1)).join("")
      let row = "<\{prefix}row r=\"\{row_number}\">\{content}</\{prefix}row>"
      check_payload(row.length().to_int64() * 2L)
      let next = tree
        .all(self.data, "row")
        .iter()
        .find_first(node => {
          natural(node.attribute("r").unwrap_or("0"), WorksheetRows) >
          row_number
        })
      let offset = next
        .map(node => node.start - data.start)
        .unwrap_or(
          if data.empty {
            data.opening_end - data.start - 2
          } else {
            data.closing_start - data.start
          },
        )
      let key = (self.data, offset)
      insertions[key] = insertions.get(key).unwrap_or("") + row
    }
  }
  for (id, offset), content in insertions {
    let node = tree.nodes[id]
    if node.empty {
      check_payload((node.qualified.length() + 6).to_int64() * 2L)
      changes.push(insertion(node, content))
    } else {
      changes.push({ node: id, offset, length: 0, xml: content, })
    }
  }
  self.document.edit_source(
    changes,
    defer_source=styles.is_empty() &&
      !preserve_values &&
      pending.is_empty() &&
      fragments.is_empty() &&
      !changes.is_empty(),
  )
}
