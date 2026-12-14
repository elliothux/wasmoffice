///|
priv enum PaneView {
  Grid
  Split(SplitPane)
  Unsupported
}

///|
priv struct Frozen {
  rows : Int32
  columns : Int32
  edit_reason : String
  view : PaneView
}

///|
fn primary_view(tree : Tree) -> @xml.Node? raise @failure.Failure {
  let views = tree
    .one(tree.root("worksheet").id, "sheetViews")
    .map(views => {
      tree
      .all(views.id, "sheetView")
      .filter(view => view.attribute("workbookViewId").unwrap_or("0") == "0")
    })
    .unwrap_or([])
  guard views.length() <= 1 else {
    @failure.reject("malformed-xlsx", "Duplicate primary worksheet view")
  }
  views.get(0)
}

///|
fn read_frozen(tree : Tree) -> Frozen raise @failure.Failure {
  let empty : Frozen = { rows: 0, columns: 0, edit_reason: "", view: Grid, }
  guard primary_view(tree) is Some(view) else { return empty }
  let mut reason = ""
  if view.attributes.any(attribute => {
      !attribute.uri.is_empty() ||
      ![
        "windowProtection", "showFormulas", "showGridLines", "showRowColHeaders",
        "showZeros", "rightToLeft", "tabSelected", "showRuler", "showOutlineSymbols",
        "defaultGridColor", "showWhiteSpace", "view", "topLeftCell", "colorId", "zoomScale",
        "zoomScaleNormal", "zoomScaleSheetLayoutView", "zoomScalePageLayoutView",
        "workbookViewId",
      ].contains(attribute.name)
    }) ||
    !view.text.trim().is_empty() {
    reason = "Unknown view metadata requires pane editing support"
  }
  if flag(view, "windowProtection") ||
    view.attribute("view").unwrap_or("normal") != "normal" {
    reason = "Worksheet view requires an unprotected normal view"
  }
  for child in tree.children.get(view.id).unwrap_or([]) {
    let allowed = if child.name == "pane" {
      ["xSplit", "ySplit", "topLeftCell", "activePane", "state"]
    } else if child.name == "selection" {
      ["pane", "activeCell", "activeCellId", "sqref"]
    } else {
      []
    }
    if child.uri != spreadsheet_uri ||
      allowed.is_empty() ||
      child.attributes.any(attribute => {
        !attribute.uri.is_empty() || !allowed.contains(attribute.name)
      }) ||
      !tree.children.get(child.id).unwrap_or([]).is_empty() ||
      !child.text.trim().is_empty() {
      reason = "Unknown view metadata requires pane editing support"
    }
  }
  guard tree.one(view.id, "pane") is Some(pane) else {
    return { ..empty, edit_reason: reason, }
  }
  match pane.attribute("state").unwrap_or("split") {
    "split" =>
      return {
        ..empty,
        edit_reason: reason,
        view: Split(read_split(view, pane)),
      }
    "frozen" | "frozenSplit" => ()
    _ =>
      return {
        ..empty,
        edit_reason: "Unsupported worksheet pane state",
        view: Unsupported,
      }
  }
  let rows = number(pane.attribute("ySplit").unwrap_or("0"))
  let columns = number(pane.attribute("xSplit").unwrap_or("0"))
  guard rows >= 0 &&
    rows < WorksheetRows.to_double() &&
    rows == rows.floor() &&
    columns >= 0 &&
    columns < WorksheetColumns.to_double() &&
    columns == columns.floor() else {
    @failure.reject("malformed-xlsx", "Invalid frozen row or column count")
  }
  {
    rows: rows.to_int(),
    columns: columns.to_int(),
    edit_reason: reason,
    view: Grid,
  }
}

///|
fn Session::freeze_reason(
  self : Session,
  sheet : Sheet,
  require_calculation~ : Bool = true,
) -> String {
  if !self.read_only.is_empty() &&
    (
      require_calculation ||
      self.workbook.nodes()[0].uri == strict_spreadsheet_uri
    ) {
    return self.read_only
  }
  if !sheet.frozen.edit_reason.is_empty() {
    return sheet.frozen.edit_reason
  }
  try {
    let tree = Tree::new(self.workbook)
    if tree
      .one(tree.root("workbook").id, "workbookProtection")
      .map(node => flag(node, "lockWindows"))
      .unwrap_or(false) {
      "Workbook windows are protected"
    } else {
      ""
    }
  } catch {
    @failure.Failure(message~, ..) => message
  }
}

///|
fn Session::freeze(
  self : Session,
  sheet : String,
  rows : Int32,
  columns : Int32,
) -> Json raise @failure.Failure {
  guard rows >= 0 &&
    rows < WorksheetRows &&
    columns >= 0 &&
    columns < WorksheetColumns else {
    @failure.reject("invalid-operation", "Invalid frozen row or column count")
  }
  let index = self.sheet_index(sheet)
  let current = self.sheets[index]
  let reason = self.freeze_reason(current)
  guard reason.is_empty() else { @failure.reject("protected-content", reason) }
  if current.frozen.view is Grid &&
    current.frozen.rows == rows &&
    current.frozen.columns == columns {
    return self.query()
  }
  let tree = Tree::new(current.document)
  let previous = primary_view(tree).bind(view => {
    let selections = tree.all(view.id, "selection")
    let active = tree
      .one(view.id, "pane")
      .bind(pane => pane.attribute("activePane"))
      .unwrap_or("topLeft")
    let selected = selections
      .iter()
      .find_first(selection => {
        selection.attribute("pane").unwrap_or("topLeft") == active
      })
    if selected is Some(_) {
      selected
    } else {
      selections.get(0)
    }
  })
  let (range, active_id) = if self.selection.0 == sheet {
    let ranges = self.selected_areas()
    (
      ranges.map(Range::name).join(" "),
      if ranges.length() > 1 {
        Some((ranges.length() - 1).to_string())
      } else {
        None
      },
    )
  } else {
    (
      previous.bind(node => node.attribute("sqref")).unwrap_or("A1"),
      previous.bind(node => node.attribute("activeCellId")),
    )
  }
  let active_attr = active_id
    .map(id => " activeCellId=\"\{escaped_attribute(id)}\"")
    .unwrap_or("")
  let focus = if self.selection.0 == sheet {
    self.focus
  } else {
    Address::parse(
      previous.bind(node => node.attribute("activeCell")).unwrap_or("A1"),
    )
  }
  let pane = if rows > 0 && columns > 0 {
    if focus.row <= rows {
      if focus.column <= columns {
        "topLeft"
      } else {
        "topRight"
      }
    } else if focus.column <= columns {
      "bottomLeft"
    } else {
      "bottomRight"
    }
  } else if rows > 0 && focus.row > rows {
    "bottomLeft"
  } else if columns > 0 && focus.column > columns {
    "topRight"
  } else {
    "topLeft"
  }
  let origin : Address = { row: rows + 1, column: columns + 1, }
  let markup = (if rows > 0 || columns > 0 {
      "<od:pane xmlns:od=\"\{spreadsheet_uri}\" state=\"frozen\" xSplit=\"\{columns}\" ySplit=\"\{rows}\" topLeftCell=\"\{origin.name()}\" activePane=\"\{pane}\"/>"
    } else {
      ""
    }) +
    "<od:selection xmlns:od=\"\{spreadsheet_uri}\" pane=\"\{pane}\" activeCell=\"\{focus.name()}\"\{active_attr} sqref=\"\{escaped_attribute(range)}\"/>"
  self.commit_view(index, [replace_pane_view(tree, markup)])
}

///|
fn replace_pane_view(
  tree : Tree,
  markup : String,
) -> @xml.SourceChange raise @failure.Failure {
  if primary_view(tree) is Some(view) {
    if view.empty {
      insertion(view, markup)
    } else {
      let gaps = StringBuilder()
      let mut cursor = view.opening_end
      for child in tree.children.get(view.id).unwrap_or([]) {
        gaps.write_view(tree.document.source()[cursor:child.start])
        cursor = child.end
      }
      gaps.write_view(tree.document.source()[cursor:view.closing_start])
      {
        node: view.id,
        offset: view.opening_end - view.start,
        length: view.closing_start - view.opening_end,
        xml: markup + gaps.to_string(),
      }
    }
  } else {
    insert_primary_view(
      tree,
      "<od:sheetView xmlns:od=\"\{spreadsheet_uri}\" workbookViewId=\"0\">\{markup}</od:sheetView>",
    )
  }
}
