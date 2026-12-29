///|
pub(all) enum TableEdit {
  RowBefore
  RowAfter
  DeleteRow
  ColumnBefore
  ColumnAfter
  DeleteColumn
  MergeCells(Int32, Int32)
  UnmergeCell
  SplitCell(Int32, Int32)
  SplitTable
  PasteCells(String)
  PasteCellFragment(String)
  AutoFit(String)
  TableWidth(Double)
  ColumnWidth(Int32, Double)
  RowHeight(Double, String)
  CellFill(String?, String?)
  CellVerticalAlign(String?)
  CellMargins(@layout.CellMargins?)
  TableMargins(@layout.CellMargins?)
  TableAlign(String)
  HeaderRows(Int32)
  RowSplit(Bool)
  TableBorders(Map[String, TableBorderStyle?])
  CellBorders(Map[String, TableBorderStyle?])
}

///|
priv struct TableChanges {
  items : Array[@xml.SourceChange]
  mut bytes : Int32
  limit : Int32
}

///|
fn TableChanges::push(
  self : TableChanges,
  change : @xml.SourceChange,
) -> Unit raise @failure.Failure {
  guard change.xml.length() <= self.limit - self.bytes else {
    @failure.reject("limit-exceeded", "Table source exceeds history budget")
  }
  self.bytes += change.xml.length()
  self.items.push(change)
}

///|
fn WordTree::table_children(
  self : WordTree,
  parent : Int32,
  name : String,
) -> Array[Int32] {
  self.children[parent].filter(id => {
    self.nodes[id].uri == word_uri && self.nodes[id].name == name
  })
}

///|
fn table_position(paragraph : Int32) -> Position {
  {
    paragraph,
    offset: 0,
    affinity: "after",
    bidiLevel: None,
    frameStart: None,
  }
}

///|
fn WordTree::table_cell_properties(
  self : WordTree,
  document : @xml.Document,
  cell : Int32,
  width : Int32,
  review~ : Bool = false,
) -> String raise @failure.Failure {
  let fields = ["<od:tcW od:type=\"dxa\" od:w=\"\{width}\"/>"]
  if self.child(cell, "tcPr") is Some(props) {
    let node = self.nodes[props]
    let source = document.source()[node.start:node.end]
    guard node.attributes.is_empty() &&
      node.text.trim().is_empty() &&
      !source.contains("<!--") &&
      !source.contains("<?") else {
      @failure.reject("protected-content", "Unknown cell property markup")
    }
    for id in self.children[props] {
      if self.nodes[id].name == "tcPrChange" {
        guard review else {
          @failure.reject(
            "protected-content", "Review cell formatting before changing its grid",
          )
        }
        ignore(self.check_cell_property_revision(id))
        continue
      }
      if !["tcW", "gridSpan", "vMerge"].contains(self.nodes[id].name) {
        fields.push(self.standalone_markup(document, id))
      }
    }
  }
  "<od:tcPr xmlns:od=\"\{word_uri}\">\{fields.join("")}</od:tcPr>"
}

///|
fn Session::empty_table_cell(
  self : Session,
  tree : WordTree,
  cell : Int32,
  width : Int32,
  fields~ : Bool = false,
  math~ : Bool = false,
  notes~ : Bool = false,
  review~ : Bool = false,
) -> String raise @failure.Failure {
  let p = tree.child(cell, "p").unwrap()
  let reviewed = review && tree.has_review_markup(p)
  let parts = if reviewed {
    tree.review_text_parts(p)
  } else {
    tree.check_editable_paragraph(p, part=self.main, fields~, math~, notes~)
    tree.check_structure_paragraph(p, running=fields)
    []
  }
  let original = self.document()
  let nested = if reviewed {
    let mark = tree
      .child(p, "pPr")
      .map(props => {
        formatted_properties(tree, original, props, "rPr", Map([]), nested={
          "ins": "",
          "del": "",
          "rPrChange": "",
        })
      })
      .unwrap_or("")
    { "rPr": mark, "pPrChange": "" }
  } else {
    Map([])
  }
  let paragraph = formatted_properties(
    tree,
    original,
    p,
    "pPr",
    ParagraphFormat::new(pageBreakBefore=Set(false)).properties(),
    nested~,
  )
  let reference = tree
    .child(p, "r")
    .bind(run => {
      let content = tree.children[run].filter(id => tree.nodes[id].name != "rPr")
      if notes &&
        content.length() == 1 &&
        note_reference(tree.nodes[content[0]]) {
        Some(content[0])
      } else {
        None
      }
    })
  let run = if reviewed {
    let run = parts
      .iter()
      .find_first(part => part.kind != "del")
      .map(part => part.run)
      .unwrap_or_else(() => tree.child(p, "pPr").unwrap_or(p))
    formatted_properties(tree, original, run, "rPr", Map([]), nested={
      "rPrChange": "",
      "ins": "",
      "del": "",
    })
  } else if reference is Some(id) {
    tree.note_input_properties(original, id)
  } else {
    tree
    .child(p, "r")
    .bind(id => tree.child(id, "rPr"))
    .map(id => tree.standalone_markup(original, id))
    .unwrap_or(tree.empty_run_properties(original, p))
  }
  let bindings = tree.namespace_bindings(p)
  bindings["od"] = word_uri
  let out = StringBuilder()
  out.write_string("<od:tc")
  for prefix, uri in bindings {
    let name = if prefix.is_empty() { "xmlns" } else { "xmlns:" + prefix }
    out.write_string(" \{name}=\"\{property_attribute(uri)}\"")
  }
  let properties = tree.table_cell_properties(
    self.document(),
    cell,
    width,
    review~,
  )
  out.write_string(
    ">\{properties}<od:p>\{paragraph}<od:r>\{run}<od:t/></od:r></od:p></od:tc>",
  )
  out.to_string()
}

///|
fn table_remove(tree : WordTree, id : Int32) -> @xml.SourceChange {
  let node = tree.nodes[id]
  {
    node: node.parent,
    offset: node.start - tree.nodes[node.parent].start,
    length: node.end - node.start,
    xml: "",
  }
}

///|
/// Edits supported selected cells, rows or columns in a single source history.
pub fn Session::edit_table(
  self : Session,
  revision : Int32,
  selection : Selection,
  change : TableEdit,
  probe? : @layout.TextProbe,
  images? : @layout.Images,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  match change {
    PasteCellFragment(fragment) =>
      return self.paste_table_fragment(
        revision, selection, fragment, probe, images,
      )
    PasteCells(text) =>
      return self.paste_table_cells(revision, selection, text, probe, images)
    ColumnBefore | ColumnAfter =>
      return self.insert_table_column(
        selection,
        change is ColumnBefore,
        probe,
        images,
      )
    RowBefore | RowAfter | DeleteRow =>
      return self.edit_table_rows(revision, selection, change, probe~, images~)
    AutoFit(mode) =>
      return self.fit_table(revision, selection, mode, probe, images)
    TableBorders(value) | CellBorders(value) =>
      return self.set_table_borders(
        revision,
        selection,
        value,
        whole_table=change is TableBorders(_),
      )
    HeaderRows(count) =>
      return self.change_table_property(
        revision,
        selection,
        "tblHeader",
        None,
        header_rows=Some(count),
      )
    RowSplit(value) =>
      return self.change_table_property(
        revision,
        selection,
        "cantSplit",
        Some(Map([("val", Some(if value { "0" } else { "1" }))])),
        whole_row=true,
      )
    MergeCells(rows, columns) =>
      return self.merge_table_cells(revision, selection, rows, columns)
    UnmergeCell =>
      return self.unmerge_table_cells(revision, selection, probe, images)
    SplitCell(rows, columns) =>
      return self.split_table_cell(
        revision, selection, rows, columns, probe, images,
      )
    SplitTable => return self.split_table(revision, selection)
    TableWidth(value) =>
      return self.size_table(
        revision,
        selection,
        value,
        width=true,
        probe?,
        images?,
      )
    ColumnWidth(column, value) =>
      return self.size_table(
        revision,
        selection,
        value,
        width=true,
        column=Some(column),
        probe?,
        images?,
      )
    RowHeight(value, rule) =>
      return self.size_table(
        revision,
        selection,
        value,
        width=false,
        rule~,
        probe?,
        images?,
      )
    CellFill(color, theme) =>
      return self.fill_table_cell(revision, selection, color, theme)
    CellMargins(value) =>
      return self.set_table_margins(revision, selection, value)
    TableMargins(value) =>
      return self.set_table_margins(
        revision,
        selection,
        value,
        whole_table=true,
      )
    TableAlign(value) => {
      guard ["left", "center", "right"].contains(value) else {
        @failure.reject("invalid-operation", "Invalid table alignment")
      }
      return self.change_table_property(
        revision,
        selection,
        "jc",
        Some(Map([("val", Some(value))])),
        whole_table=true,
      )
    }
    CellVerticalAlign(value) => {
      if value is Some(align) && !["top", "center", "bottom"].contains(align) {
        @failure.reject("invalid-operation", "Invalid cell vertical alignment")
      }
      return self.change_table_property(
        revision,
        selection,
        "vAlign",
        value.map(align => Map([("val", Some(align))])),
      )
    }
    DeleteColumn => self.delete_table_column(selection, probe, images)
  }
}
