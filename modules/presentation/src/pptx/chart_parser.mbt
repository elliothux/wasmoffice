///|
/// Shared chart XML helpers and lightweight cache parser reading directly from
/// `ppt/charts/chartN.xml` and `ppt/charts/_rels/chartN.xml.rels` with ZERO
/// spreadsheet instantiation.

///|
pub const CHART_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/chart"

///|
const MAX_CHART_CACHE_SLOTS : Int32 = 100000

///|
/// Return whether `node` is an element named `local_name` in the DrawingML chart namespace.
pub fn is_chart_el(node : @xml.XmlNode, local_name : String) -> Bool {
  is_c(node, local_name)
}

///|
/// Return the node ID of the first child of `parent_id` matching `(CHART_NS, local_name)`.
pub fn first_chart_child(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  local_name : String,
) -> Int32? {
  first_child(doc, parent_id, C_NS, local_name)
}

///|
/// Parse `<c:ptCount>` and sorted `(idx, value_text)` entries from a `<c:numCache>`,
/// `<c:strCache>`, `<c:numLit>`, or `<c:strLit>` node.
pub fn parse_chart_indexed_points(
  doc : @xml.XmlDocument,
  cache_node_id : Int32,
) -> (Int32, Array[(Int32, String)]) raise @base.CoreError {
  let nodes = doc.nodes()
  let mut pt_count = 0
  if first_child(doc, cache_node_id, C_NS, "ptCount") is Some(pc_id) {
    if nodes[pc_id].attribute("val") is Some(raw) &&
      parse_i32_str(raw) is Some(v) &&
      v > 0 {
      guard v <= MAX_CHART_CACHE_SLOTS else {
        raise @base.BudgetExceeded(
          kind="chart_cache_slots",
          actual=v,
          limit=MAX_CHART_CACHE_SLOTS,
        )
      }
      pt_count = v
    }
  }
  let pts : Array[(Int32, String)] = []
  let mut fallback_idx = 0
  for cid in nodes[cache_node_id].children {
    let pt = nodes[cid]
    if !is_c(pt, "pt") {
      continue
    }
    let idx = match pt.attribute("idx") {
      Some(raw) => parse_i32_str(raw).unwrap_or(fallback_idx)
      None => fallback_idx
    }
    guard idx >= 0 && idx < MAX_CHART_CACHE_SLOTS else {
      raise @base.BudgetExceeded(
        kind="chart_cache_slots",
        actual=if idx < 0 { 0 } else { idx + 1 },
        limit=MAX_CHART_CACHE_SLOTS,
      )
    }
    fallback_idx = idx + 1
    if fallback_idx > pt_count {
      pt_count = fallback_idx
    }
    let text = match first_child(doc, cid, C_NS, "v") {
      Some(v_id) => nodes[v_id].text
      None => ""
    }
    pts.push((idx, text))
  }
  pts.sort_by((a, b) => a.0.compare(b.0))
  (pt_count, pts)
}

///|
/// Convert indexed chart points into a positional array preserving sparse gaps as `None`.
pub fn chart_points_to_positional_strings(
  pt_count : Int32,
  pts : Array[(Int32, String)],
) -> ReadOnlyArray[String?] {
  let out : Array[String?] = Array(capacity=pt_count)
  for _ in 0..<pt_count {
    out.push(None)
  }
  for pair in pts {
    if pair.0 >= 0 && pair.0 < out.length() {
      out[pair.0] = Some(pair.1)
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Convert indexed chart points into a positional numeric array preserving sparse gaps as `None`.
pub fn chart_points_to_positional_doubles(
  pt_count : Int32,
  pts : Array[(Int32, String)],
) -> ReadOnlyArray[Double?] {
  let out : Array[Double?] = Array(capacity=pt_count)
  for _ in 0..<pt_count {
    out.push(None)
  }
  for pair in pts {
    if pair.0 >= 0 && pair.0 < out.length() {
      match parse_double_str(pair.1) {
        Some(n) if !n.is_nan() && !n.is_inf() => out[pair.0] = Some(n)
        _ => out[pair.0] = None
      }
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
/// Extract cached chart title text from `<c:title>` (supporting `<c:rich>` and `<c:strRef>`).
pub fn parse_chart_title_text(
  doc : @xml.XmlDocument,
  chart_id : Int32,
) -> String raise @base.CoreError {
  guard first_child(doc, chart_id, C_NS, "title") is Some(title_id) else {
    return ""
  }
  let nodes = doc.nodes()
  if first_child(doc, title_id, C_NS, "tx") is Some(tx_id) {
    if first_child(doc, tx_id, C_NS, "rich") is Some(rich_id) {
      let buf = StringBuilder()
      for pid in nodes[rich_id].children {
        if is_a(nodes[pid], "p") {
          for rid in nodes[pid].children {
            if is_a(nodes[rid], "r") {
              if first_child(doc, rid, A_NS, "t") is Some(tid) {
                buf.write_string(nodes[tid].text)
              }
            }
          }
        }
      }
      return buf.to_string()
    }
    if first_child(doc, tx_id, C_NS, "strRef") is Some(str_ref_id) {
      if first_child(doc, str_ref_id, C_NS, "strCache") is Some(cache_id) {
        let (_, pts) = parse_chart_indexed_points(doc, cache_id)
        if !pts.is_empty() {
          return pts[0].1
        }
      }
    }
  }
  ""
}

///|
/// Extract cached series name text from `<c:ser><c:tx>`.
pub fn parse_chart_series_name(
  doc : @xml.XmlDocument,
  ser_id : Int32,
) -> String raise @base.CoreError {
  guard first_child(doc, ser_id, C_NS, "tx") is Some(tx_id) else { return "" }
  let nodes = doc.nodes()
  if first_child(doc, tx_id, C_NS, "v") is Some(v_id) {
    return nodes[v_id].text
  }
  if first_child(doc, tx_id, C_NS, "strRef") is Some(sr_id) {
    if first_child(doc, sr_id, C_NS, "strCache") is Some(cache_id) {
      let (_, pts) = parse_chart_indexed_points(doc, cache_id)
      if !pts.is_empty() {
        return pts[0].1
      }
    }
  }
  ""
}

///|
/// Extract positional category labels from `<c:ser><c:cat>`.
pub fn parse_chart_series_categories(
  doc : @xml.XmlDocument,
  ser_id : Int32,
) -> ReadOnlyArray[String?] raise @base.CoreError {
  guard first_child(doc, ser_id, C_NS, "cat") is Some(cat_id) else {
    return ReadOnlyArray::from_array([])
  }
  let cache_opt = match first_child(doc, cat_id, C_NS, "strRef") {
    Some(sr) => first_child(doc, sr, C_NS, "strCache")
    None =>
      match first_child(doc, cat_id, C_NS, "strLit") {
        Some(sl) => Some(sl)
        None =>
          match first_child(doc, cat_id, C_NS, "numRef") {
            Some(nr) => first_child(doc, nr, C_NS, "numCache")
            None => first_child(doc, cat_id, C_NS, "numLit")
          }
      }
  }
  match cache_opt {
    Some(cache_id) => {
      let (pt_count, pts) = parse_chart_indexed_points(doc, cache_id)
      chart_points_to_positional_strings(pt_count, pts)
    }
    None => ReadOnlyArray::from_array([])
  }
}

///|
/// Extract formula reference and positional numeric cache from `<c:ser><c:{val_tag}>`
/// (e.g. `"val"`, `"xVal"`, or `"yVal"`).
pub fn parse_chart_series_values(
  doc : @xml.XmlDocument,
  ser_id : Int32,
  val_tag : String,
) -> (String, ReadOnlyArray[Double?]) raise @base.CoreError {
  guard first_child(doc, ser_id, C_NS, val_tag) is Some(val_id) else {
    return ("", ReadOnlyArray::from_array([]))
  }
  let nodes = doc.nodes()
  let mut formula_ref = ""
  let cache_opt = match first_child(doc, val_id, C_NS, "numRef") {
    Some(nr_id) => {
      if first_child(doc, nr_id, C_NS, "f") is Some(f_id) {
        formula_ref = nodes[f_id].text
      }
      first_child(doc, nr_id, C_NS, "numCache")
    }
    None => first_child(doc, val_id, C_NS, "numLit")
  }
  match cache_opt {
    Some(cache_id) => {
      let (pt_count, pts) = parse_chart_indexed_points(doc, cache_id)
      (formula_ref, chart_points_to_positional_doubles(pt_count, pts))
    }
    None => (formula_ref, ReadOnlyArray::from_array([]))
  }
}

///|
/// Map a supported DrawingML plot chart element to its canonical short type name.
pub fn detect_chart_plot_type(node : @xml.XmlNode) -> String? {
  if node.canonical_namespace_uri() != C_NS {
    return None
  }
  match node.local_name {
    "barChart" | "bar3DChart" => Some("bar")
    "lineChart" | "line3DChart" => Some("line")
    "pieChart" | "pie3DChart" => Some("pie")
    "areaChart" | "area3DChart" => Some("area")
    "scatterChart" => Some("scatter")
    _ => None
  }
}

///|
/// Return whether `node` is any ECMA-376 chart plot element under `<c:plotArea>`.
pub fn is_chart_plot_element(node : @xml.XmlNode) -> Bool {
  node.canonical_namespace_uri() == C_NS && node.local_name.has_suffix("Chart")
}

///|
/// Return all supported plot chart children under `<c:plotArea>` in document order.
pub fn find_all_plot_chart_nodes(
  doc : @xml.XmlDocument,
  plot_area_id : Int32,
) -> Array[(Int32, String)] {
  let nodes = doc.nodes()
  let out : Array[(Int32, String)] = []
  for cid in nodes[plot_area_id].children {
    if detect_chart_plot_type(nodes[cid]) is Some(plot_type) {
      out.push((cid, plot_type))
    }
  }
  out
}

///|
/// Return all unsupported plot chart children under `<c:plotArea>` in document order.
pub fn find_unsupported_plot_chart_nodes(
  doc : @xml.XmlDocument,
  plot_area_id : Int32,
) -> Array[Int32] {
  let nodes = doc.nodes()
  let out : Array[Int32] = []
  for cid in nodes[plot_area_id].children {
    let child = nodes[cid]
    if is_chart_plot_element(child) && detect_chart_plot_type(child) is None {
      out.push(cid)
    }
  }
  out
}

///|
fn parse_chart_meta(
  opc : @opc.OpcPackage,
  chart_part : String,
) -> (String?, Bool, @model.ChartCacheData?) raise @base.CoreError {
  guard opc.has_part(chart_part) else { return (None, false, None) }
  let chart_doc = opc.read_xml(chart_part)
  let chart_rels = opc.relationships_for(chart_part)
  let mut external_link = false
  let mut embedded_xlsx_part : String? = None
  for rel in chart_rels {
    if rel.external {
      external_link = true
    } else if embedded_xlsx_part is None &&
      (
        rel.canonical_kind == PACKAGE_REL ||
        rel.canonical_kind == OLE_OBJECT_REL ||
        is_xlsx_target(rel.target)
      ) {
      embedded_xlsx_part = Some(rel.target)
    }
  }
  let root = chart_doc.root()
  if first_child(chart_doc, root.id, C_NS, "externalData") is Some(ext_id) {
    let ext_node = chart_doc.nodes()[ext_id]
    if attr_ooxml(ext_node, "id", R_NS) is Some(rid) {
      match find_rel_by_id(chart_rels, rid) {
        Some(rel) =>
          if rel.external {
            external_link = true
            embedded_xlsx_part = None
          } else {
            embedded_xlsx_part = Some(rel.target)
          }
        None => ()
      }
    }
  }
  guard first_child(chart_doc, root.id, C_NS, "chart") is Some(chart_id) else {
    return (embedded_xlsx_part, external_link, None)
  }
  let title = parse_chart_title_text(chart_doc, chart_id)
  guard first_child(chart_doc, chart_id, C_NS, "plotArea") is Some(plot_id) else {
    return (embedded_xlsx_part, external_link, None)
  }
  let plot_nodes = find_all_plot_chart_nodes(chart_doc, plot_id)
  if plot_nodes.is_empty() {
    return (embedded_xlsx_part, external_link, None)
  }
  let chart_type = plot_nodes[0].1
  let nodes = chart_doc.nodes()
  let mut categories : ReadOnlyArray[String?] = ReadOnlyArray::from_array([])
  let series : Array[@model.ChartSeriesCache] = []
  for pair in plot_nodes {
    let (plot_chart_id, plot_type) = pair
    for cid in nodes[plot_chart_id].children {
      if !is_c(nodes[cid], "ser") {
        continue
      }
      let name = parse_chart_series_name(chart_doc, cid)
      let color = match first_child(chart_doc, cid, C_NS, "spPr") {
        Some(sp_pr_id) => parse_solid_fill(chart_doc, sp_pr_id)
        None => None
      }
      if plot_type == "scatter" {
        let (_, x_values) = parse_chart_series_values(chart_doc, cid, "xVal")
        let (formula_ref, values) = parse_chart_series_values(
          chart_doc, cid, "yVal",
        )
        series.push(@model.ChartSeriesCache::{
          name,
          formula_ref,
          plot_type,
          values,
          x_values,
          color,
        })
      } else {
        if categories.is_empty() {
          categories = parse_chart_series_categories(chart_doc, cid)
        }
        let (formula_ref, values) = parse_chart_series_values(
          chart_doc, cid, "val",
        )
        series.push(@model.ChartSeriesCache::{
          name,
          formula_ref,
          plot_type,
          values,
          x_values: ReadOnlyArray::from_array([]),
          color,
        })
      }
    }
  }
  let cache = @model.ChartCacheData::{
    title,
    chart_type,
    categories,
    series: ReadOnlyArray::from_array(series),
  }
  (embedded_xlsx_part, external_link, Some(cache))
}
