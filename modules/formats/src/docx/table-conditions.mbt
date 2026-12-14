///|
priv struct TableConditions {
  source : WordTree
  layers : Map[String, Array[Int32]]
  look : Array[Bool]
  row_band : Int32
  column_band : Int32
  rows : Int32
}

///|
let table_condition_names : ReadOnlyArray[String] = [
  "firstRow", "lastRow", "firstCol", "lastCol", "band1Vert", "band2Vert", "band1Horz",
  "band2Horz", "nwCell", "neCell", "swCell", "seCell",
]

///|
let table_condition_attributes : ReadOnlyArray[String] = [
  "firstRow", "lastRow", "firstColumn", "lastColumn", "oddVBand", "evenVBand", "oddHBand",
  "evenHBand", "firstRowFirstColumn", "firstRowLastColumn", "lastRowFirstColumn",
  "lastRowLastColumn",
]

///|
let table_condition_priority : ReadOnlyArray[Int32] = [
  6, 7, 4, 5, 3, 2, 1, 0, 11, 10, 9, 8,
]

///|
fn Styles::table_key(self : Styles, tree : WordTree, table : Int32) -> String? {
  match tree.child(table, "tblPr").bind(p => tree.value(p, "tblStyle")) {
    Some(key) => Some(key)
    None => self.default_table
  }
}

///|
fn table_conditions(
  tree : WordTree,
  styles : Styles,
  id : Int32,
  diagnostics : Array[String],
) -> TableConditions? raise @failure.Failure {
  guard styles.table_key(tree, id) is Some(key) && styles.tree is Some(source) else {
    return None
  }
  let layers : Map[String, Array[Int32]] = Map([])
  let props : Array[(WordTree, Int32)] = []
  for style in styles.chain(key, diagnostics) {
    for layer in source.table_children(style, "tblStylePr") {
      let node = source.nodes[layer]
      let name = node.attribute("type", uri=word_uri).unwrap_or("")
      guard (name == "wholeTable" || table_condition_names.contains(name)) &&
        node.attributes.all(a => a.uri == word_uri && a.name == "type") &&
        node.text.trim().is_empty() &&
        source.children[layer].all(child => {
          let item = source.nodes[child]
          item.uri == word_uri &&
          ["tblPr", "trPr", "tcPr", "pPr", "rPr"].contains(item.name)
        }) else {
        @failure.reject("invalid-style", "Unknown conditional table style")
      }
      for child in source.children[layer] {
        source.diagnose_properties(child, styles.part, diagnostics)
      }
      layers.get_or_init(name, () => []).push(layer)
    }
    if source.child(style, "tblPr") is Some(p) {
      props.push((source, p))
    }
  }
  if tree.child(id, "tblPr") is Some(p) {
    props.push((tree, p))
  }
  let look = [false, false, false, false, true, true]
  let mut row_band = 1
  let mut column_band = 1
  for (owner, p) in props {
    if owner.child(p, "tblLook") is Some(look_id) {
      let node = owner.nodes[look_id]
      if node.attribute("val", uri=word_uri) is Some(value) {
        let value = @string.parse_int(value, radix=16) catch {
          _ => @failure.reject("invalid-style", "Invalid table look mask")
        }
        for i, bit in [32, 64, 128, 256, 512, 1024] {
          look[i] = ((value & bit) != 0) != (i >= 4)
        }
      }
      for
        i, name in [
          "firstRow", "lastRow", "firstColumn", "lastColumn", "noHBand", "noVBand",
        ] {
        if node.attribute(name, uri=word_uri) is Some(value) {
          look[i] = ["1", "true", "on"].contains(value) != (i >= 4)
        }
      }
    }
    row_band = owner
      .number(p, "tblStyleRowBandSize", "val")
      .map(n => n.to_int().max(1))
      .unwrap_or(row_band)
    column_band = owner
      .number(p, "tblStyleColBandSize", "val")
      .map(n => n.to_int().max(1))
      .unwrap_or(column_band)
  }
  if layers.is_empty() {
    None
  } else {
    Some({
      source,
      layers,
      look,
      row_band,
      column_band,
      rows: tree.table_children(id, "tr").length(),
    })
  }
}

///|
fn WordTree::condition_flags(
  self : WordTree,
  parent : Int32,
  property : String,
  flags : Array[Bool],
) -> Unit {
  if self.child(parent, property).bind(p => self.child(p, "cnfStyle"))
    is Some(id) {
    let node = self.nodes[id]
    let value = node.attribute("val", uri=word_uri).unwrap_or("")
    if value.length() == 12 && value.iter().all(ch => ch == '0' || ch == '1') {
      for i in 0..<12 {
        flags[i] = flags[i] || value[i] == '1'
      }
    }
    for i, key in table_condition_attributes {
      if node.attribute(key, uri=word_uri) is Some(value) {
        flags[i] = ["1", "true", "on"].contains(value)
      }
    }
  }
}

///|
fn TableConditions::row_flags(
  self : TableConditions,
  tree : WordTree,
  row : Int32,
  index : Int32,
  header : Bool,
) -> Array[Bool] {
  let flags = Array::make(12, false)
  flags[0] = self.look[0] && (index == 0 || header)
  flags[1] = self.look[1] && index == self.rows - 1
  if self.look[4] {
    let band = if self.look[0] { index - 1 } else { index }
    flags[if band >= 0 && band / self.row_band % 2 == 0 { 6 } else { 7 }] = true
  }
  tree.condition_flags(row, "trPr", flags)
  flags
}

///|
fn TableConditions::cell_flags(
  self : TableConditions,
  tree : WordTree,
  row : Array[Bool],
  cell : Int32,
  r : Int32,
  c : Int32,
  last : Bool,
) -> Array[Bool] {
  let flags = row.copy()
  flags[2] = flags[2] || (self.look[2] && c == 0)
  flags[3] = flags[3] || (self.look[3] && last)
  if self.look[5] {
    let band = if self.look[2] && self.layers.contains("firstCol") {
      c - 1
    } else {
      c
    }
    flags[if band >= 0 && band / self.column_band % 2 == 0 { 4 } else { 5 }] = true
  }
  flags[8] = flags[8] || (r == 0 && c == 0)
  flags[9] = flags[9] || (r == 0 && last)
  flags[10] = flags[10] || (r == self.rows - 1 && c == 0)
  flags[11] = flags[11] || (r == self.rows - 1 && last)
  tree.condition_flags(cell, "tcPr", flags)
  flags
}

///|
fn TableConditions::active(
  self : TableConditions,
  flags : Array[Bool],
) -> Array[Int32] {
  let result = self.layers.get("wholeTable").unwrap_or([]).copy()
  for condition in table_condition_priority {
    if flags[condition] &&
      self.layers.get(table_condition_names[condition]) is Some(items) {
      result.append(items)
    }
  }
  result
}

///|
fn TableConditions::text_styles(
  self : TableConditions,
  layers : Array[Int32],
  styles : Styles,
) -> Styles raise @failure.Failure {
  let mut p = styles.paragraph
  let mut r = styles.defaults
  for layer in layers {
    if self.source.child(layer, "pPr") is Some(id) {
      p = paragraph_properties(self.source, id, p)
    }
    if self.source.child(layer, "rPr") is Some(id) {
      r = run_properties(self.source, id, r, styles.themes, inherited=true)
    }
  }
  { ..styles, paragraph: p, defaults: r, }
}
