///|
fn Session::cache_edits(
  self : Session,
  sheets : Array[Sheet],
  calculation : Calculation,
  style_count~ : Int32 = self.styles.length(),
  allowed_cells~ : Set[(Int32, Address)]? = None,
  max_payload_bytes~ : Int64? = None,
) -> Array[(String, @xml.Edit)] raise @failure.Failure {
  let updates : Map[Int32, Map[String, CellContent]] = Map([])
  let dynamic : Map[Int32, Map[String, Range]] = Map([])
  for (index, address), value in calculation.values {
    if allowed_cells is Some(allowed) && !allowed.contains((index, address)) {
      continue
    }
    let key = address.name()
    let cell = sheets[index].cells.get(key)
    let formula = cell.bind(cell => cell.formula)
    let stored = cell.bind(cell => cell.dynamic_range)
    let legacy = cell.bind(cell => cell.legacy_array_range) is Some(_)
    let spill = calculation.spills.arrays
      .get((index, address))
      .map(array => array.footprint(address))
    let target = if legacy {
      None
    } else if spill is None &&
      formula is Some(_) &&
      (
        stored is Some(_) ||
        calculation.spills.watches.contains((index, address))
      ) {
      Some(address.singleton())
    } else {
      spill
    }
    if value == cell.map(c => c.value).unwrap_or(Blank) && target == stored {
      continue
    }
    if !updates.contains(index) {
      updates[index] = Map([])
    }
    updates[index][key] = {
      value,
      formula,
      keep_shared: target is None && stored is None,
    }
    if target is Some(target) {
      if !dynamic.contains(index) {
        dynamic[index] = Map([])
      }
      dynamic[index][key] = target
    }
  }
  let edits : Array[(String, @xml.Edit)] = []
  let mut remaining = max_payload_bytes
  for index, cells in updates {
    let sheet = sheets[index]
    let fragments = Map([])
    if dynamic.get(index) is Some(ranges) {
      let tree = Tree::new(sheet.document)
      for key, range in ranges {
        fragments[key] = sheet.cell_xml(
          tree,
          Address::parse(key),
          cells[key],
          dynamic=Some(range),
          metadata_index=self.dynamic_metadata.index,
        )
      }
    }
    let (document, edit) = sheet.prepare(
      cells,
      fragments~,
      max_payload_bytes=remaining,
    )
    if remaining is Some(rem) {
      let next_rem = rem - edit.payload_bytes()
      guard next_rem >= 0L else {
        @failure.reject(
          "limit-exceeded", "Materialized history edit exceeds history payload budget",
        )
      }
      remaining = Some(next_rem)
    }
    sheets[index] = sheet.read_cell_updates(
      document,
      cells,
      self.strings,
      style_count,
    )
    edits.push((sheet.id, edit))
  }
  edits
}

///|
fn Sheet::expand_shared_updates(
  self : Sheet,
  updates : Map[String, CellContent],
) -> Unit {
  let groups : Map[Int32, Bool] = Map([])
  for key in updates.keys() {
    if self.cells.get(key).bind(cell => cell.group) is Some(group) {
      groups[group] = true
    }
  }
  if groups.is_empty() {
    return
  }
  for key, cell in self.cells {
    if cell.group is Some(group) &&
      groups.contains(group) &&
      !updates.contains(key) {
      updates[key] = {
        value: cell.value,
        formula: cell.formula,
        keep_shared: false,
      }
    }
  }
}
