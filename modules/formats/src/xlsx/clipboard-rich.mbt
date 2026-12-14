///|
fn rich_run_attributes(name : String) -> Array[String] {
  if name == "color" {
    ["rgb", "theme", "indexed", "tint", "auto"]
  } else {
    ["val"]
  }
}

///|
fn CopiedCell::validate_rich(
  self : CopiedCell,
  runs : Array[CopiedRichRun],
) -> Int64 raise @failure.Failure {
  guard self.value is Text(text) &&
    self.formula is None &&
    !runs.is_empty() &&
    runs.length() <= 4096 else {
    @failure.reject(
      "invalid-operation", "Copied rich runs require a bounded plain text cell",
    )
  }
  let combined = StringBuilder()
  let mut units = 0L
  for run in runs {
    guard run.text.length().to_int64() + units <=
      CellFragmentTextUnits.to_int64() &&
      @xml.valid_text(run.text) else {
      @failure.reject("invalid-operation", "Invalid copied rich run text")
    }
    combined.write_string(run.text)
    units += run.text.length().to_int64()
    guard run.properties.length() <= rich_run_properties.length() else {
      @failure.reject("invalid-operation", "Invalid copied rich run properties")
    }
    for name, attrs in run.properties {
      let allowed = rich_run_attributes(name)
      guard rich_run_properties.contains(name) &&
        attrs.length() <= allowed.length() else {
        @failure.reject(
          "invalid-operation", "Invalid copied rich font property",
        )
      }
      let seen : Map[String, Bool] = Map([])
      for (key, value) in attrs {
        guard allowed.contains(key) &&
          !seen.contains(key) &&
          value.length() <= CellTextUnits &&
          @xml.valid_text(value) else {
          @failure.reject(
            "invalid-operation", "Invalid copied rich font attribute",
          )
        }
        seen[key] = true
        units += (key.length() + value.length()).to_int64()
      }
    }
    guard units <= CellFragmentTextUnits.to_int64() else {
      @failure.reject("limit-exceeded", "Copied rich text exceeds budget")
    }
  }
  guard combined.to_string() == text else {
    @failure.reject(
      "invalid-operation", "Copied rich runs must match the cell value",
    )
  }
  units
}

///|
fn Sheet::check_rich_cell(
  self : Sheet,
  tree : Tree,
  key : String,
) -> Unit raise @failure.Failure {
  let node = tree.nodes[self.cells[key].node]
  guard node.attributes.all(attr => {
      attr.uri.is_empty() && ["r", "s", "t"].contains(attr.name)
    }) &&
    tree.children
    .get(node.id)
    .unwrap_or([])
    .all(child => {
      child.uri == spreadsheet_uri && ["v", "is"].contains(child.name)
    }) else {
    @failure.reject(
      "protected-content", "Rich text cell has unsupported cell metadata",
    )
  }
}

///|
fn Session::clipboard_rich_runs(
  self : Session,
  sheet : Sheet,
  range : Range,
) -> Map[String, Array[CopiedRichRun]] raise @failure.Failure {
  let addresses = sheet.cells
    .values()
    .filter_map(cell => {
      if cell.read_only == rich_cell_reason && range.contains(cell.address) {
        Some(cell.address)
      } else {
        None
      }
    })
    .to_array()
  let runs : Map[String, Array[CopiedRichRun]] = Map([])
  if addresses.is_empty() {
    return runs
  }
  let work = self.formula_work()
  let sources = self.rich_text_sources(sheet, addresses, work)
  let worksheet = Tree::new(sheet.document)
  for address in addresses {
    let key = address.name()
    sheet.check_rich_cell(worksheet, key)
    let (tree, root) = sources[key]
    let items = read_editable_rich_runs(tree, root, work)
    guard items.map(item => item.text).join("") ==
      sheet.cells[key].value.display() else {
      @failure.reject(
        "protected-content", "Rich text contains unsupported string properties",
      )
    }
    runs[key] = items
  }
  runs
}

///|
fn Sheet::clipboard_rich_fragments(
  self : Sheet,
  updates : Map[String, CellContent],
  styles : Map[String, Int32],
  original : Map[String, Array[CopiedRichRun]],
  pasted : Map[String, Array[CopiedRichRun]],
  mode : String,
) -> Map[String, String] raise @failure.Failure {
  let fragments : Map[String, String] = Map([])
  if original.is_empty() && pasted.is_empty() {
    return fragments
  }
  let tree = Tree::new(self.document)
  for key, value in updates {
    if original.contains(key) || pasted.contains(key) {
      let rich = if mode == "format" {
        original.get(key)
      } else {
        pasted.get(key)
      }
      fragments[key] = self.cell_xml(
        tree,
        Address::parse(key),
        value,
        style=styles.get(key),
        rich~,
      )
    }
  }
  fragments
}
