///|
const MaxOdsRowRepeat : Int32 = 1024

///|
const MaxOdsColRepeat : Int32 = 256

///|
const MaxOdsRows : Int32 = 65536

///|
const MaxOdsCols : Int32 = 1024

///|
fn ods_cell_value(
  doc : @xml.Document,
  cell : @xml.Node,
  sheet_name : String,
  row : Int32,
  col : Int32,
  collector : @common.ImportCollector,
) -> @common.XlsxCellKind {
  let display_parts : Array[String] = []
  for child in @common.xml_children(doc, cell.id) {
    if child.name == "p" {
      display_parts.push(@common.xml_collect_text(doc, child))
    }
  }
  let display_text = display_parts.join("\n")
  let vtype = @common.xml_attr(cell, "value-type").unwrap_or("")
  let num_val = @common.xml_attr(cell, "value").bind(@common.parse_double_safe)
  let str_val = @common.xml_attr(cell, "string-value")
  let bool_val = @common.xml_attr(cell, "boolean-value").map(v => v == "true")
  let date_val = @common.xml_attr(cell, "date-value")
  let ref_loc = "\{sheet_name}!\{@common.xlsx_cell_ref(row, col)}"
  if @common.xml_attr(cell, "formula") is Some(raw_formula) {
    let (expr, warnings) = convert_openformula(raw_formula)
    for w in warnings {
      collector.loss("formula-conversion", ref_loc, "xl/worksheets", w)
    }
    collector.warn(
      "unverified-formula", ref_loc, "Imported formula retains cached value only; recalculation not yet verified",
    )
    return Formula(
      expr~,
      cached_num=if vtype == "float" ||
        vtype == "currency" ||
        vtype == "percentage" {
        num_val
      } else {
        None
      },
      cached_str=if vtype == "string" {
        match str_val {
          Some(s) => Some(s)
          None =>
            if display_text.is_empty() {
              None
            } else {
              Some(display_text)
            }
        }
      } else {
        None
      },
      cached_bool=if vtype == "boolean" { bool_val } else { None },
      cached_err=if display_text.has_prefix("Err:") ||
        display_text.has_prefix("#") {
        Some(display_text)
      } else {
        None
      },
    )
  }
  match vtype {
    "float" | "currency" | "percentage" =>
      match num_val {
        Some(n) => Number(n)
        None => Text(display_text)
      }
    "boolean" => Bool(bool_val.unwrap_or(false))
    "date" | "time" => Text(date_val.unwrap_or(display_text))
    "string" => Text(str_val.unwrap_or(display_text))
    "" => if display_text.is_empty() { Empty } else { Text(display_text) }
    _ => Text(display_text)
  }
}

///|
fn is_ods_cell_empty(doc : @xml.Document, cell : @xml.Node) -> Bool {
  @common.xml_attr(cell, "formula") is None &&
  @common.xml_attr(cell, "value-type") is None &&
  @common.xml_children(doc, cell.id).is_empty()
}

///|
fn is_ods_row_empty(doc : @xml.Document, row_node : @xml.Node) -> Bool {
  for c in @common.xml_children(doc, row_node.id) {
    if c.name == "table-cell" && !is_ods_cell_empty(doc, c) {
      return false
    }
  }
  true
}

///|
/// Converts an ODS or OTS spreadsheet archive into a valid XLSX package.
pub fn import_ods(
  bytes : Bytes,
  budget~ : @common.ImportBudget = @common.ImportBudget::default(),
) -> @common.ImportResult raise @failure.Failure {
  let collector = @common.ImportCollector::new()
  let zip = @common.SafeZip::open(bytes, budget)
  defer zip.close()
  let is_template = read_odf_manifest(
    zip, "application/vnd.oasis.opendocument.spreadsheet", "application/vnd.oasis.opendocument.spreadsheet-template",
    collector,
  )
  let styles = OdfStyleSheet::new()
  if zip.read_xml_ci("styles.xml") is Some(style_doc) {
    styles.ingest(style_doc, collector, "styles.xml")
  }
  guard zip.read_xml_ci("content.xml") is Some(content_doc) else {
    @failure.reject("malformed-package", "ODS archive missing content.xml")
  }
  styles.ingest(content_doc, collector, "content.xml")
  let builder = @common.XlsxBuilder::new()
  let mut sheet_count = 0
  for node in content_doc.nodes() {
    if node.name == "spreadsheet" &&
      node.parent >= 0 &&
      content_doc.nodes()[node.parent].name == "body" {
      for tbl in @common.xml_children(content_doc, node.id) {
        if tbl.name != "table" {
          continue
        }
        sheet_count += 1
        let sheet_name = @common.xml_attr(tbl, "name").unwrap_or(
          "Sheet\{sheet_count}",
        )
        let sheet = builder.add_sheet(sheet_name)
        let mut row_idx = 0
        let mut col_idx_hdr = 0
        for child in @common.xml_children(content_doc, tbl.id) {
          if child.name == "table-column" {
            let rep = @common.xml_attr(child, "number-columns-repeated")
              .bind(@common.parse_int_safe)
              .unwrap_or(1)
              .max(1)
              .min(MaxOdsColRepeat)
            let st = styles.resolve(@common.xml_attr(child, "style-name"))
            if st.col_width_pt is Some(pt) {
              let chars = (pt / 5.25).max(4.0).min(255.0)
              for k in 0..<rep {
                if col_idx_hdr + k < MaxOdsCols {
                  sheet.set_col_width(col_idx_hdr + k, chars)
                }
              }
            }
            col_idx_hdr += rep
            continue
          }
          let row_nodes = if child.name == "table-header-rows" {
            @common.xml_children(content_doc, child.id)
          } else if child.name == "table-row" {
            [child]
          } else {
            []
          }
          for rnode in row_nodes {
            if rnode.name != "table-row" {
              continue
            }
            budget.charge_steps(1, part="content.xml")
            let raw_rrep = @common.xml_attr(rnode, "number-rows-repeated")
              .bind(@common.parse_int_safe)
              .unwrap_or(1)
              .max(1)
            if is_ods_row_empty(content_doc, rnode) {
              row_idx += raw_rrep.min(MaxOdsRows - row_idx).max(0)
              continue
            }
            let rrep = if raw_rrep > MaxOdsRowRepeat {
              collector.loss(
                "row-repeat-clamped",
                "\{sheet_name} row \{row_idx + 1}",
                "xl/worksheets/sheet\{sheet_count}.xml",
                "Clamped repeated ODS rows from \{raw_rrep} to \{MaxOdsRowRepeat}",
              )
              MaxOdsRowRepeat
            } else {
              raw_rrep
            }
            let r_style = styles.resolve(@common.xml_attr(rnode, "style-name"))
            for _ in 0..<rrep {
              if row_idx >= MaxOdsRows {
                collector.loss(
                  "row-limit-reached",
                  sheet_name,
                  "xl/worksheets/sheet\{sheet_count}.xml",
                  "Stopped expanding rows at \{MaxOdsRows}",
                )
                break
              }
              if r_style.row_height_pt is Some(ht) {
                sheet.set_row_height(row_idx, ht)
              }
              let mut col_idx = 0
              for cnode in @common.xml_children(content_doc, rnode.id) {
                if cnode.name != "table-cell" &&
                  cnode.name != "covered-table-cell" {
                  continue
                }
                let raw_crep = @common.xml_attr(
                    cnode, "number-columns-repeated",
                  )
                  .bind(@common.parse_int_safe)
                  .unwrap_or(1)
                  .max(1)
                if cnode.name == "covered-table-cell" ||
                  is_ods_cell_empty(content_doc, cnode) {
                  col_idx += raw_crep.min(MaxOdsCols - col_idx).max(0)
                  continue
                }
                let crep = if raw_crep > MaxOdsColRepeat {
                  collector.loss(
                    "col-repeat-clamped",
                    "\{sheet_name}!\{@common.xlsx_cell_ref(row_idx, col_idx)}",
                    "xl/worksheets/sheet\{sheet_count}.xml",
                    "Clamped repeated ODS columns from \{raw_crep} to \{MaxOdsColRepeat}",
                  )
                  MaxOdsColRepeat
                } else {
                  raw_crep
                }
                let st = styles.resolve(@common.xml_attr(cnode, "style-name"))
                let vtype = @common.xml_attr(cnode, "value-type").unwrap_or("")
                let num_fmt = match
                  st.data_style.bind(ds => styles.data_formats.get(ds)) {
                  Some(code) => Some(code)
                  None =>
                    match vtype {
                      "percentage" => Some("0.00%")
                      "currency" => Some("#,##0.00")
                      "date" => Some("yyyy-mm-dd")
                      _ => None
                    }
                }
                let rspan = @common.xml_attr(cnode, "number-rows-spanned")
                  .bind(@common.parse_int_safe)
                  .unwrap_or(1)
                  .max(1)
                let cspan = @common.xml_attr(cnode, "number-columns-spanned")
                  .bind(@common.parse_int_safe)
                  .unwrap_or(1)
                  .max(1)
                let kind = ods_cell_value(
                  content_doc, cnode, sheet_name, row_idx, col_idx, collector,
                )
                for k in 0..<crep {
                  if col_idx >= MaxOdsCols {
                    collector.loss(
                      "col-limit-reached",
                      sheet_name,
                      "xl/worksheets/sheet\{sheet_count}.xml",
                      "Stopped expanding columns at \{MaxOdsCols}",
                    )
                    break
                  }
                  budget.charge_objects(1, part="content.xml")
                  sheet.set_cell(
                    row_idx,
                    col_idx,
                    kind,
                    num_fmt?,
                    bold=st.bold.unwrap_or(false),
                    italic=st.italic.unwrap_or(false),
                    fill?=st.fill,
                    color?=st.color,
                  )
                  if k == 0 && (rspan > 1 || cspan > 1) {
                    sheet.add_merge(
                      row_idx,
                      col_idx,
                      (row_idx + rspan - 1).min(MaxOdsRows - 1),
                      (col_idx + cspan - 1).min(MaxOdsCols - 1),
                    )
                  }
                  col_idx += 1
                }
              }
              row_idx += 1
            }
          }
        }
      }
      break
    }
  }
  if sheet_count == 0 {
    @failure.reject(
      "malformed-package", "ODS content.xml contains no spreadsheet tables",
    )
  }
  if is_template {
    collector.info(
      "template-source", "mimetype", "Imported OTS template; save-as produces a new XLSX workbook",
    )
  }
  let out = builder.build(budget)
  collector.finish("xlsx", out, template=is_template)
}
