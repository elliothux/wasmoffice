///|
/// Compact parse-time summary of row metadata and cell-level extensions/metadata
/// enabling O(1) structural edit policy checks with zero post-parse DOM scan.

///|
const AC_NS : String = "http://schemas.microsoft.com/office/spreadsheetml/2009/9/ac"

///|
priv struct StructuralSheetSummary {
  max_meta_row : Int32
  meta_row_detail : String
  max_cell_ext_row : Int32
  max_cell_ext_col : Int32
  cell_ext_row_detail : String
  cell_ext_col_detail : String
}

///|
fn StructuralSheetSummary::empty() -> StructuralSheetSummary {
  StructuralSheetSummary::{
    max_meta_row: 0,
    meta_row_detail: "",
    max_cell_ext_row: 0,
    max_cell_ext_col: 0,
    cell_ext_row_detail: "",
    cell_ext_col_detail: "",
  }
}

///|
fn record_row_meta_flag(
  summary : Ref[StructuralSheetSummary],
  row_num : Int32,
  detail : String,
) -> Unit {
  let cur = summary.val
  if row_num >= cur.max_meta_row {
    summary.val = StructuralSheetSummary::{
      max_meta_row: row_num,
      meta_row_detail: detail,
      max_cell_ext_row: cur.max_cell_ext_row,
      max_cell_ext_col: cur.max_cell_ext_col,
      cell_ext_row_detail: cur.cell_ext_row_detail,
      cell_ext_col_detail: cur.cell_ext_col_detail,
    }
  }
}

///|
fn record_cell_ext_flag(
  summary : Ref[StructuralSheetSummary],
  row_num : Int32,
  col_num : Int32,
  detail : String,
) -> Unit {
  let cur = summary.val
  let upd_row = row_num >= cur.max_cell_ext_row
  let upd_col = col_num >= cur.max_cell_ext_col
  if upd_row || upd_col {
    summary.val = StructuralSheetSummary::{
      max_meta_row: cur.max_meta_row,
      meta_row_detail: cur.meta_row_detail,
      max_cell_ext_row: if upd_row {
        row_num
      } else {
        cur.max_cell_ext_row
      },
      max_cell_ext_col: if upd_col {
        col_num
      } else {
        cur.max_cell_ext_col
      },
      cell_ext_row_detail: if upd_row {
        detail
      } else {
        cur.cell_ext_row_detail
      },
      cell_ext_col_detail: if upd_col {
        detail
      } else {
        cur.cell_ext_col_detail
      },
    }
  }
}

///|
fn is_allowed_formula_attr(local_name : String) -> Bool {
  match local_name {
    "t"
    | "ref"
    | "si"
    | "aca"
    | "dt2D"
    | "dtr"
    | "del1"
    | "del2"
    | "r1"
    | "r2"
    | "ca"
    | "bx" => true
    _ => false
  }
}

///|
fn inspect_row_for_structural_summary(
  doc : @xml.XmlDocument,
  row_node : @xml.XmlNode,
  row_num : Int32,
  sheet_name : String,
  summary : Ref[StructuralSheetSummary],
) -> Unit {
  if row_num < 1 {
    record_row_meta_flag(
      summary,
      @store.MAX_ROW,
      "sheet \{sheet_name} has <row> with invalid r attribute",
    )
    return
  }
  for attr in row_node.attributes {
    if attr.namespace_uri.is_empty() {
      match attr.local_name {
        "r" | "spans" => ()
        "hidden"
        | "customHeight"
        | "customFormat"
        | "collapsed"
        | "thickTop"
        | "thickBot"
        | "ph" =>
          if !is_xml_bool_false(Some(attr.value.trim().to_owned())) {
            record_row_meta_flag(
              summary,
              row_num,
              "sheet \{sheet_name} row \{row_num} has \{attr.local_name}=\{attr.value}",
            )
          }
        "outlineLevel" =>
          if attr.value.trim().to_owned() != "0" {
            record_row_meta_flag(
              summary,
              row_num,
              "sheet \{sheet_name} row \{row_num} has outlineLevel=\{attr.value}",
            )
          }
        "ht" | "s" =>
          if !attr.value.trim().is_empty() {
            record_row_meta_flag(
              summary,
              row_num,
              "sheet \{sheet_name} row \{row_num} has \{attr.local_name} attribute",
            )
          }
        other =>
          record_row_meta_flag(
            summary,
            row_num,
            "sheet \{sheet_name} row \{row_num} has unknown attribute \{other}",
          )
      }
    } else if attr.namespace_uri == AC_NS && attr.local_name == "dyDescent" {
      ()
    } else {
      record_row_meta_flag(
        summary,
        row_num,
        "sheet \{sheet_name} row \{row_num} has vendor attribute \{attr.qualified_name}",
      )
    }
  }
  for cid in row_node.children {
    let child = doc.node(cid).unwrap()
    if child.canonical_namespace_uri() != SPREADSHEETML_NS ||
      child.local_name != "c" {
      record_row_meta_flag(
        summary,
        row_num,
        "sheet \{sheet_name} row \{row_num} contains <\{child.qualified_name}>",
      )
    }
  }
}

///|
fn inspect_inline_str_child(
  doc : @xml.XmlDocument,
  is_node : @xml.XmlNode,
  coord : @store.CellCoord,
  sheet_name : String,
  summary : Ref[StructuralSheetSummary],
) -> Unit {
  if !is_node.attributes.is_empty() {
    record_cell_ext_flag(
      summary,
      coord.row,
      coord.col,
      "sheet \{sheet_name} cell \{coord.to_a1()} <is> has attributes",
    )
  }
  for icid in is_node.children {
    let inode = doc.node(icid).unwrap()
    if inode.canonical_namespace_uri() != SPREADSHEETML_NS {
      record_cell_ext_flag(
        summary,
        coord.row,
        coord.col,
        "sheet \{sheet_name} cell \{coord.to_a1()} <is> contains <\{inode.qualified_name}>",
      )
      continue
    }
    match inode.local_name {
      "t" => {
        if !inode.children.is_empty() {
          record_cell_ext_flag(
            summary,
            coord.row,
            coord.col,
            "sheet \{sheet_name} cell \{coord.to_a1()} <is><t> has child elements",
          )
        }
        for attr in inode.attributes {
          if attr.local_name != "space" || attr.namespace_uri != XML_NS {
            record_cell_ext_flag(
              summary,
              coord.row,
              coord.col,
              "sheet \{sheet_name} cell \{coord.to_a1()} <is><t> has attribute \{attr.qualified_name}",
            )
          }
        }
      }
      "r" => {
        if !inode.attributes.is_empty() {
          record_cell_ext_flag(
            summary,
            coord.row,
            coord.col,
            "sheet \{sheet_name} cell \{coord.to_a1()} <is><r> has attributes",
          )
        }
        for rcid in inode.children {
          let rnode = doc.node(rcid).unwrap()
          if rnode.canonical_namespace_uri() != SPREADSHEETML_NS ||
            (rnode.local_name != "t" && rnode.local_name != "rPr") {
            record_cell_ext_flag(
              summary,
              coord.row,
              coord.col,
              "sheet \{sheet_name} cell \{coord.to_a1()} <is><r> contains <\{rnode.qualified_name}>",
            )
          }
        }
      }
      other =>
        record_cell_ext_flag(
          summary,
          coord.row,
          coord.col,
          "sheet \{sheet_name} cell \{coord.to_a1()} <is> contains <\{other}>",
        )
    }
  }
}

///|
fn inspect_cell_for_structural_summary(
  doc : @xml.XmlDocument,
  c_node : @xml.XmlNode,
  coord : @store.CellCoord,
  sheet_name : String,
  summary : Ref[StructuralSheetSummary],
) -> Unit {
  for attr in c_node.attributes {
    if attr.namespace_uri.is_empty() {
      match attr.local_name {
        "r" | "s" | "t" => ()
        "ph" =>
          if !is_xml_bool_false(Some(attr.value.trim().to_owned())) {
            record_cell_ext_flag(
              summary,
              coord.row,
              coord.col,
              "sheet \{sheet_name} cell \{coord.to_a1()} has ph=\{attr.value}",
            )
          }
        "cm" | "vm" => {
          let trimmed = attr.value.trim().to_owned()
          if !trimmed.is_empty() && trimmed != "0" {
            record_cell_ext_flag(
              summary,
              coord.row,
              coord.col,
              "sheet \{sheet_name} cell \{coord.to_a1()} has \{attr.local_name}=\{attr.value}",
            )
          }
        }
        other =>
          record_cell_ext_flag(
            summary,
            coord.row,
            coord.col,
            "sheet \{sheet_name} cell \{coord.to_a1()} has unknown attribute \{other}",
          )
      }
    } else {
      record_cell_ext_flag(
        summary,
        coord.row,
        coord.col,
        "sheet \{sheet_name} cell \{coord.to_a1()} has vendor attribute \{attr.qualified_name}",
      )
    }
  }
  for cid in c_node.children {
    let child = doc.node(cid).unwrap()
    if child.canonical_namespace_uri() != SPREADSHEETML_NS {
      record_cell_ext_flag(
        summary,
        coord.row,
        coord.col,
        "sheet \{sheet_name} cell \{coord.to_a1()} contains <\{child.qualified_name}>",
      )
      continue
    }
    match child.local_name {
      "v" =>
        if !child.attributes.is_empty() || !child.children.is_empty() {
          record_cell_ext_flag(
            summary,
            coord.row,
            coord.col,
            "sheet \{sheet_name} cell \{coord.to_a1()} <v> has unexpected attributes or children",
          )
        }
      "f" => {
        if child.attribute("t") == Some("dataTable") {
          record_cell_ext_flag(
            summary,
            coord.row,
            coord.col,
            "sheet \{sheet_name} cell \{coord.to_a1()} <f> has t=dataTable",
          )
        }
        if !child.children.is_empty() {
          record_cell_ext_flag(
            summary,
            coord.row,
            coord.col,
            "sheet \{sheet_name} cell \{coord.to_a1()} <f> has child elements",
          )
        }
        for fattr in child.attributes {
          if !fattr.namespace_uri.is_empty() ||
            !is_allowed_formula_attr(fattr.local_name) {
            record_cell_ext_flag(
              summary,
              coord.row,
              coord.col,
              "sheet \{sheet_name} cell \{coord.to_a1()} <f> has unsupported attribute \{fattr.qualified_name}",
            )
          }
        }
      }
      "is" => inspect_inline_str_child(doc, child, coord, sheet_name, summary)
      other =>
        record_cell_ext_flag(
          summary,
          coord.row,
          coord.col,
          "sheet \{sheet_name} cell \{coord.to_a1()} contains <\{other}>",
        )
    }
  }
}
