///|
/// OOXML Worksheet Table (`xl/tables/table*.xml`) discovery and parsing for
/// structured reference resolution in `CalcWorkbook`.

///|
const TABLE_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/table"

///|
fn strip_dollar_chars(raw : String) -> String {
  let out = StringBuilder()
  for i in 0..<raw.length() {
    if raw[i] != '$' {
      match raw.get_char(i) {
        Some(ch) => out.write_char(ch)
        None => ()
      }
    }
  }
  out.to_string()
}

///|
fn parse_table_ref_rect(raw : String) -> (Int32, Int32, Int32, Int32)? {
  let cleaned = strip_dollar_chars(raw.trim().to_owned())
  parse_a1_rect(cleaned)
}

///|
fn parse_table_xml(
  doc : @xml.XmlDocument,
  sheet_name : String,
  supported : Array[String],
) -> @formula.TableDef? raise @base.CoreError {
  let root = doc.root()
  if root.local_name != "table" ||
    root.canonical_namespace_uri() != SPREADSHEETML_NS {
    return None
  }
  let name = match root.attribute("name") {
    Some(n) if !n.trim().is_empty() => n.trim().to_owned()
    _ =>
      match root.attribute("displayName") {
        Some(dn) if !dn.trim().is_empty() => dn.trim().to_owned()
        _ => return None
      }
  }
  guard root.attribute("ref") is Some(ref_raw) else { return None }
  guard parse_table_ref_rect(ref_raw) is Some((r1, c1, r2, c2)) else {
    return None
  }
  let header_row_count = match root.attribute("headerRowCount") {
    Some(raw) => parse_non_neg_int_opt(Some(raw)).unwrap_or(1)
    None => 1
  }
  let totals_row_count = match root.attribute("totalsRowCount") {
    Some(raw) => parse_non_neg_int_opt(Some(raw)).unwrap_or(0)
    None => 0
  }
  let columns : Array[String] = []
  if find_effective_child(doc, root.id, "tableColumns", supported)
    is Some(tcs_id) {
    for cid in @xml.effective_children(doc, tcs_id, supported) {
      let cnode = doc.node(cid).unwrap()
      if cnode.canonical_namespace_uri() == SPREADSHEETML_NS &&
        cnode.local_name == "tableColumn" {
        columns.push(cnode.attribute("name").unwrap_or(""))
      }
    }
  }
  if columns.is_empty() {
    return None
  }
  Some(@formula.TableDef::{
    name,
    sheet_name,
    r1,
    c1,
    r2,
    c2,
    header_row_count,
    totals_row_count,
    columns: ReadOnlyArray::from_array(columns),
  })
}

///|
fn XlsxContainer::discover_tables_for_sheet(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
  supported : Array[String],
) -> Array[@formula.TableDef] raise @base.CoreError {
  let out : Array[@formula.TableDef] = []
  let rels = self.opc.relationships_for(sheet_state.part_path) catch {
    _ => return out
  }
  for rel in rels {
    if rel.external || rel.canonical_kind != TABLE_REL {
      continue
    }
    if !self.opc.has_part(rel.target) {
      continue
    }
    let table_doc = self.opc.read_xml(rel.target)
    if parse_table_xml(table_doc, sheet_state.name, supported) is Some(td) {
      out.push(td)
    }
  }
  out
}
