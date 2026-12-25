///|
priv struct Cell {
  address : Address
  node : Int32
  style : Int32
  value : Value
  formula : String?
  group : Int32?
  shared : Int32?
  read_only : String
  calculation_supported : Bool
  dynamic_range : Range?
  legacy_array_range : Range?
}

///|
fn Cell::array_range(self : Cell) -> Range? {
  match self.dynamic_range {
    Some(_) as range => range
    None => self.legacy_array_range
  }
}

///|
priv struct Sheet {
  id : String
  name : String
  state : String
  document : @xml.Document
  cells : CellGrid
  text_units : Int32
  has_validation_markup : Bool
  has_hyperlink_markup : Bool
  has_conditional_markup : Bool
  has_reference_markup : Bool
  highest_cell_style : Int32
  cell_columns : Map[Int32, Array[Int32]]
  rows : Map[Int32, Int32]
  merges : Array[Range]
  locked : Bool
  protection_reason : String
  data : Int32
  dimensions : Dimensions
  row_styles : Map[Int32, Int32]
  column_styles : Array[(Int32, Int32, Int32)]
  frozen : Frozen
  view : ViewSettings
  zoom_scale : Int32
  sparklines : Sparklines
  deferred : Bool
  sparse_edits : @sorted_map.SortedMap[(Int32, Int32), SparseCellEdit]
  sparse_cache_edits : @sorted_map.SortedMap[(Int32, Int32), Value]
  sparse_audit : SparseAudit?
}

///|
fn phonetic_defaults(tree : Tree, node : @xml.Node, font_count : Int32) -> Bool {
  // Worksheet defaults alone do not create phonetic text or affect printed cell geometry.
  node.name == "phoneticPr" &&
  tree.all(tree.document.nodes()[0].id, "phoneticPr").length() == 1 &&
  valid_phonetic_properties(tree, node, font_count)
}

///|
fn valid_phonetic_properties(
  tree : Tree,
  node : @xml.Node,
  font_count : Int32,
) -> Bool {
  guard node.uri == tree.spreadsheet &&
    tree.children.get(node.id).unwrap_or([]).is_empty() &&
    node.text.trim().is_empty() &&
    node.attributes.all(a => {
      a.uri.is_empty() && ["fontId", "type", "alignment"].contains(a.name)
    }) &&
    [
      "noConversion", "halfwidthKatakana", "fullwidthKatakana", "hiragana", "Hiragana",
    ].contains(node.attribute("type").unwrap_or("fullwidthKatakana")) &&
    ["noControl", "left", "center", "distributed"].contains(
      node.attribute("alignment").unwrap_or("left"),
    ) &&
    font_count > 0 &&
    node.attribute("fontId") is Some(font) else {
    return false
  }
  try {
    ignore(natural(font, font_count - 1))
    true
  } catch {
    _ => false
  }
}

///|
fn Sheet::read(
  id : String,
  name : String,
  state : String,
  document : @xml.Document,
  strings : Array[(String, Bool)],
  style_count : Int32,
  tree~ : Tree = Tree::new(document),
  dynamic_indices~ : Set[String]? = None,
  initial_row~ : Int32 = 0,
  known_shared~ : Map[Int32, (Address, Range, String)] = Map([]),
  partial_window~ : Bool = false,
) -> Sheet raise @failure.Failure {
  if tree.sheet_root().name == "chartsheet" {
    return read_chart_sheet(id, name, state, tree)
  }
  let root = tree.root("worksheet")
  let data = tree
    .one(root.id, "sheetData")
    .unwrap_or_error(
      @failure.Failure(
        code="malformed-xlsx",
        message="Missing sheetData",
        part=id,
        offset=-1,
      ),
    )
  let locked = tree
    .one(root.id, "sheetProtection")
    .map(node => {
      let value = node.attribute("sheet").unwrap_or("0")
      guard ["0", "1", "true", "false"].contains(value) else {
        @failure.reject(
          "malformed-xlsx",
          "Invalid worksheet protection flag",
          part=id,
        )
      }
      value == "1" || value == "true"
    })
    .unwrap_or(false)
  let cells : Map[String, Cell] = Map([])
  let mut text_units = 0
  let mut highest_cell_style = 0
  let cell_columns : Map[Int32, Array[Int32]] = Map([])
  let rows : Map[Int32, Int32] = Map([])
  let row_styles : Map[Int32, Int32] = Map([])
  let column_styles : Array[(Int32, Int32, Int32)] = []
  if tree.one(root.id, "cols") is Some(cols) {
    for column in tree.all(cols.id, "col") {
      if column.attribute("style") is Some(style) {
        let first = natural(
          column.attribute("min").unwrap_or(""),
          WorksheetColumns,
        )
        let last = natural(
          column.attribute("max").unwrap_or(""),
          WorksheetColumns,
        )
        guard first > 0 && last >= first else {
          @failure.reject("malformed-xlsx", "Invalid styled column bounds")
        }
        column_styles.push((first, last, natural(style, style_count - 1)))
      }
    }
    column_styles.sort_by((a, b) => a.0.compare(b.0))
    for i in 1..<column_styles.length() {
      guard column_styles[i - 1].1 < column_styles[i].0 else {
        @failure.reject("malformed-xlsx", "Overlapping styled columns")
      }
    }
  }
  let mut previous_row = initial_row
  for row in tree.all(data.id, "row") {
    guard rows.length() < 100000 else {
      @failure.reject(
        "limit-exceeded",
        "Worksheet row count exceeds budget",
        part=id,
      )
    }
    let row_index = natural(
      row.attribute("r").unwrap_or((previous_row + 1).to_string()),
      WorksheetRows,
    )
    guard row_index > 0 && !rows.contains(row_index) else {
      @failure.reject("malformed-xlsx", "Duplicate or invalid row", part=id)
    }
    rows[row_index] = row.id
    if row.attribute("s") is Some(style) {
      row_styles[row_index] = natural(style, style_count - 1)
    }
    previous_row = row_index
    let columns : Array[Int32] = []
    let mut previous_column = 0
    for node in tree.all(row.id, "c") {
      let address = match node.attribute("r") {
        Some(value) => Address::parse(value)
        None => { row: row_index, column: previous_column + 1, }
      }
      let key = address.name()
      guard address.row == row_index && !cells.contains(key) else {
        @failure.reject(
          "malformed-xlsx",
          "Duplicate cell or mismatched row",
          part=id,
        )
      }
      previous_column = address.column
      columns.push(address.column)
      let style = node
        .attribute("s")
        .map(value => natural(value, style_count - 1))
        .unwrap_or_else(() => {
          row_styles
          .get(row_index)
          .unwrap_or(column_style(column_styles, address.column))
        })
      let cell = tree.read_cell(
        id,
        node,
        address,
        style,
        strings,
        dynamic_indices~,
      )
      text_units += cell.text_units()
      highest_cell_style = highest_cell_style.max(style)
      cells[key] = cell
      guard cells.length() <= 100000 else {
        @failure.reject(
          "limit-exceeded",
          "Worksheet cell budget exceeded",
          part=id,
        )
      }
    }
    if !columns.is_empty() {
      columns.sort()
      cell_columns[row_index] = columns
    }
  }
  let merges : Array[Range] = []
  if tree.one(root.id, "mergeCells") is Some(parent) {
    for node in tree.all(parent.id, "mergeCell") {
      let range = Range::parse(node.attribute("ref").unwrap_or(""))
      guard merges.length() < 1024 &&
        !merges.any(existing => existing.intersects(range)) else {
        @failure.reject(
          "malformed-xlsx",
          "Overlapping or excessive merged cells",
          part=id,
        )
      }
      merges.push(range)
    }
  }
  let primary = primary_view(tree)
  let protection_reason = sheet_protection_reason(tree, root.id)
  let dimensions = read_dimensions(tree, root, data, initial_row~)
  let frozen = read_frozen(tree)
  let view = read_view(primary)
  let zoom_scale = view_zoom_scale(primary)
  let sparklines = read_sparklines(tree, name, merges)
  expand_shared(cells, id, tree, known_shared~, partial_window~)
  let mut has_validation_markup = false
  let mut has_hyperlink_markup = false
  let mut has_conditional_markup = false
  let mut has_reference_markup = false
  for node in document.nodes() {
    match node.name {
      "dataValidation" | "dataValidations" => has_validation_markup = true
      "hyperlink" | "hyperlinks" => has_hyperlink_markup = true
      "conditionalFormatting" | "extLst" => has_conditional_markup = true
      _ => ()
    }
    has_reference_markup = has_reference_markup ||
      tree.reference_problem(node) is Some(_)
  }
  {
    id,
    name,
    state,
    document,
    cells: CellGrid::from_cells(cells),
    text_units,
    has_validation_markup,
    has_hyperlink_markup,
    has_conditional_markup,
    has_reference_markup,
    highest_cell_style,
    cell_columns,
    rows,
    merges,
    locked,
    protection_reason,
    data: data.id,
    dimensions,
    row_styles,
    column_styles,
    frozen,
    view,
    zoom_scale,
    sparklines,
    deferred: false,
    sparse_edits: @sorted_map.SortedMap([]),
    sparse_cache_edits: @sorted_map.SortedMap([]),
    sparse_audit: None,
  }
}

///|
fn Tree::read_cell(
  tree : Tree,
  id : String,
  node : @xml.Node,
  address : Address,
  style : Int32,
  strings : Array[(String, Bool)],
  dynamic_indices~ : Set[String]? = None,
) -> Cell raise @failure.Failure {
  let kind = node.attribute("t").unwrap_or("n")
  let raw = tree.one(node.id, "v").map(node => node.text)
  let mut rich = false
  let mut shared : Int32? = None
  let value = match kind {
    "n" => raw.map(value => Value::Number(number(value))).unwrap_or(Blank)
    "b" =>
      match raw {
        Some("1") => Boolean(true)
        Some("0") => Boolean(false)
        _ => @failure.reject("malformed-xlsx", "Invalid boolean cell", part=id)
      }
    "e" => {
      guard raw is Some(error) &&
        [
          "#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A", "#GETTING_DATA",
          "#SPILL!", "#CALC!",
        ].contains(error) else {
        @failure.reject("malformed-xlsx", "Invalid cell error", part=id)
      }
      Error(error)
    }
    "s" =>
      match raw {
        None | Some("") => Blank
        Some(index) => {
          let index = natural(index, strings.length() - 1)
          shared = Some(index)
          let (text, is_rich) = strings[index]
          rich = is_rich
          Text(text)
        }
      }
    "inlineStr" => {
      let inline = tree
        .one(node.id, "is")
        .unwrap_or_error(
          @failure.Failure(
            code="malformed-xlsx",
            message="Missing inline string",
            part=id,
            offset=-1,
          ),
        )
      let (text, is_rich) = tree.text(inline.id)
      rich = is_rich
      Text(text)
    }
    "str" =>
      raw
      .map(value => {
        guard value.length() <= MaxEncodedCellTextUnits else {
          @failure.reject("limit-exceeded", "Cell string exceeds budget")
        }
        let decoded = decode_text(value)
        guard decoded.length() <= 32767 else {
          @failure.reject("limit-exceeded", "Cell string exceeds budget")
        }
        Value::Text(decoded)
      })
      .unwrap_or(Blank)
    _ => raw.map(value => Value::Text(value)).unwrap_or(Blank)
  }
  let formula_node = tree.one(node.id, "f")
  let formula = formula_node.map(node => node.text)
  let dynamic = node
    .attribute("cm")
    .map(index => {
      dynamic_indices.map(indices => indices.contains(index)).unwrap_or(true)
    })
    .unwrap_or(false)
  let legacy = node.attribute("cm") is None &&
    formula_node
    .map(f => {
      f.attributes.all(attr => {
        attr.uri == "" &&
        (
          ["t", "ref"].contains(attr.name) ||
          (
            ["aca", "ca"].contains(attr.name) &&
            ["0", "1", "false", "true"].contains(attr.value)
          )
        )
      })
    })
    .unwrap_or(false)
  let array_range = if (dynamic || legacy) &&
    formula_node is Some(f) &&
    f.attribute("t") == Some("array") {
    let range = Range::parse(f.attribute("ref").unwrap_or(""))
    guard (range.top, range.left) == (address.row, address.column) else {
      @failure.reject("malformed-xlsx", "Invalid array formula anchor", part=id)
    }
    Some(range)
  } else {
    None
  }
  let dynamic_range = if dynamic { array_range } else { None }
  let legacy_array_range = if legacy { array_range } else { None }
  let group = if formula_node is Some(node) &&
    node.attribute("t") == Some("shared") {
    Some(natural(node.attribute("si").unwrap_or(""), 2147483647))
  } else {
    None
  }
  let unknown = tree.children
    .get(node.id)
    .unwrap_or([])
    .any(child => {
      child.uri != tree.spreadsheet ||
      !["f", "v", "is", "extLst"].contains(child.name)
    }) ||
    node.attributes
    .iter()
    .any(attribute => {
      attribute.uri != "" ||
      (
        !["r", "s", "t"].contains(attribute.name) &&
        !(attribute.name == "cm" && dynamic_range is Some(_))
      )
    })
  let read_only = if rich {
    rich_cell_reason
  } else if legacy_array_range is Some(_) {
    "Fixed array formula cell is read-only"
  } else if formula_node is Some(node) &&
    dynamic_range is None &&
    !["normal", "shared"].contains(node.attribute("t").unwrap_or("normal")) {
    "Unsupported formula group"
  } else if unknown || !["n", "b", "e", "s", "inlineStr", "str"].contains(kind) {
    "Unsupported cell editing semantics"
  } else {
    ""
  }
  {
    address,
    node: node.id,
    style,
    value,
    formula,
    group,
    shared,
    read_only,
    dynamic_range,
    legacy_array_range,
    calculation_supported: ["n", "b", "e", "s", "inlineStr", "str"].contains(
      kind,
    ),
  }
}

///|
fn Cell::text_units(self : Cell) -> Int32 {
  match self.value {
    Text(text) => text.length()
    _ => 0
  }
}

///|
fn Sheet::query_cell(
  self : Sheet,
  address : Address,
  reason : String,
  calculated : Value?,
  calculation_reason~ : String,
  hide_formula~ : Bool,
  spill? : QuerySpill,
  cell_override~ : Cell? = None,
  style_override~ : Int32? = None,
  udf_cache_state~ : String? = None,
) -> QueryCell raise @failure.Failure {
  let key = address.name()
  let cell = match cell_override {
    Some(_) => cell_override
    None => self.cells.get(key)
  }
  let value = cell.map(cell => cell.value).unwrap_or(Blank)
  let formula = cell.bind(cell => cell.formula)
  let hide_formula = self.locked && hide_formula && formula is Some(_)
  let cell_reason = cell.map(cell => cell.read_only).unwrap_or("")
  {
    address: key,
    row: address.row,
    column: address.column,
    style: style_override.unwrap_or(self.style_at(address)),
    value,
    input: if spill is Some({ shadow: true, .. }) {
      calculated.unwrap_or(value).display()
    } else if hide_formula {
      ""
    } else {
      formula
      .map(source => "=" + source)
      .unwrap_or(
        match value {
          Text(text) => "'" + text
          _ => value.display()
        },
      )
    },
    formula: { value: if hide_formula { None } else { formula }, },
    cached: { value: if formula is Some(_) { Some(value) } else { None }, },
    calculated: { value: calculated, },
    calculation: if calculated is Some(_) {
      "calculated"
    } else if formula is Some(_) {
      if value == Blank {
        "uncalculated"
      } else {
        "imported-cache"
      }
    } else {
      "value"
    },
    calculationReason: if formula is Some(_) && calculated is None {
      calculation_reason
    } else {
      ""
    },
    display: if formula is Some(_) && value == Blank && calculated is None {
      "Not calculated"
    } else {
      calculated.unwrap_or(value).display()
    },
    readOnlyReason: if !reason.is_empty() {
      reason
    } else {
      cell_reason
    },
    richText: reason == rich_cell_reason && cell_reason == rich_cell_reason,
    spill: { value: spill, },
    udfCacheState: { value: udf_cache_state, },
  }
}
