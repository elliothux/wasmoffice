///|
fn Sheet::cell_edit_tree(
  self : Sheet,
  document : @xml.Document,
  updates : Map[String, CellContent],
) -> (Tree, Map[Int32, Int32])? raise @failure.Failure {
  let rows : Map[Int32, Int32] = Map([])
  for key in updates.keys() {
    guard self.cells.get(key) is Some(cell) && cell.group is None else {
      return None
    }
    rows[cell.address.row] = self.rows[cell.address.row]
  }
  let nodes = []
  for _, id in rows {
    nodes.append(document.subtree(id))
  }
  Some((Tree::new(document, subset=Some(nodes)), rows))
}

///|
fn Sheet::read_cell_updates(
  self : Sheet,
  document : @xml.Document,
  updates : Map[String, CellContent],
  strings : Array[(String, Bool)],
  style_count : Int32,
  cells_only~ : Bool = true,
) -> Sheet raise @failure.Failure {
  if cells_only &&
    self.cell_edit_tree(document, updates) is Some((tree, rows)) &&
    self.parse_cell_updates(tree, rows, updates, strings) is Some(sheet) {
    return sheet
  }
  Sheet::read(self.id, self.name, self.state, document, strings, style_count)
}

///|
fn Sheet::parse_cell_updates(
  self : Sheet,
  tree : Tree,
  rows : Map[Int32, Int32],
  updates : Map[String, CellContent],
  strings : Array[(String, Bool)],
) -> Sheet? raise @failure.Failure {
  let modified : Map[String, Cell] = Map([])
  let mut text_units = self.text_units
  for row, id in rows {
    let mut column = 0
    for node in tree.all(id, "c") {
      let address = node
        .attribute("r")
        .map(Address::parse)
        .unwrap_or({ row, column: column + 1, })
      column = address.column
      let key = address.name()
      if updates.contains(key) {
        let old = self.cells[key]
        let cell = tree.read_cell(self.id, node, address, old.style, strings)
        guard cell.group is None else { return None }
        modified[key] = cell
        text_units += cell.text_units() - old.text_units()
      }
    }
  }
  guard modified.length() == updates.length() else { return None }
  let cells = self.cells.replace_existing(modified)
  // The cell writer retains unknown children and only emits standard cell payloads.
  Some({ ..self, document: tree.document, cells, text_units, })
}
