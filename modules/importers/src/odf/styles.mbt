///|
priv struct OdfStyle {
  parent : String?
  bold : Bool?
  italic : Bool?
  underline : Bool?
  strike : Bool?
  size_pt : Double?
  color : String?
  font : String?
  fill : String?
  align : String?
  data_style : String?
  col_width_pt : Double?
  row_height_pt : Double?
}

///|
fn OdfStyle::empty() -> OdfStyle {
  {
    parent: None,
    bold: None,
    italic: None,
    underline: None,
    strike: None,
    size_pt: None,
    color: None,
    font: None,
    fill: None,
    align: None,
    data_style: None,
    col_width_pt: None,
    row_height_pt: None,
  }
}

///|
priv struct OdfStyleSheet {
  styles : Map[String, OdfStyle]
  list_ordered : Map[String, Bool]
  data_formats : Map[String, String]
}

///|
fn OdfStyleSheet::new() -> OdfStyleSheet {
  { styles: Map([]), list_ordered: Map([]), data_formats: Map([]), }
}

///|
fn parse_odf_align(raw : String) -> String? {
  match raw.trim(chars=" \t\r\n").to_owned().to_lower() {
    "start" | "left" => Some("left")
    "end" | "right" => Some("right")
    "center" => Some("center")
    "justify" => Some("both")
    _ => None
  }
}

///|
fn parse_data_style_format(doc : @xml.Document, node : @xml.Node) -> String {
  match node.name {
    "percentage-style" => "0.00%"
    "currency-style" => {
      let mut sym = ""
      for child in @common.xml_children(doc, node.id) {
        if child.name == "currency-symbol" {
          let s = @common.xml_collect_text(doc, child)
          if !s.is_empty() {
            sym = s
          }
        }
      }
      if sym.is_empty() {
        "#,##0.00"
      } else {
        "\"\{sym}\"#,##0.00"
      }
    }
    "date-style" => "yyyy-mm-dd"
    "time-style" => "hh:mm:ss"
    "text-style" => "@"
    "number-style" => {
      let mut decimals = 0
      let mut grouping = false
      for child in @common.xml_children(doc, node.id) {
        if child.name == "number" {
          decimals = @common.xml_attr(child, "decimal-places")
            .bind(@common.parse_int_safe)
            .unwrap_or(0)
            .max(0)
            .min(8)
          grouping = @common.xml_attr(child, "grouping") == Some("true")
        }
      }
      let base = if grouping { "#,##0" } else { "0" }
      if decimals == 0 {
        base
      } else {
        base + "." + "0".repeat(decimals)
      }
    }
    _ => "General"
  }
}

///|
fn OdfStyleSheet::ingest(
  self : OdfStyleSheet,
  doc : @xml.Document,
  collector : @common.ImportCollector,
  part : String,
) -> Unit {
  let nodes = doc.nodes()
  for node in nodes {
    match node.name {
      "page-layout" | "master-page" =>
        if @common.xml_attr(node, "name") is Some(name) {
          collector.loss(
            "degraded-page-style",
            "\{part} \{node.name}:\{name}",
            "word/document.xml",
            "ODF page layout/master style approximated by target defaults",
            severity="info",
          )
        }
      "list-style" =>
        if @common.xml_attr(node, "name") is Some(name) {
          let is_num = @common.xml_children(doc, node.id)
            .iter()
            .any(c => c.name == "list-level-style-number")
          self.list_ordered[name] = is_num
        }
      "number-style"
      | "currency-style"
      | "percentage-style"
      | "date-style"
      | "time-style"
      | "text-style" =>
        if @common.xml_attr(node, "name") is Some(name) {
          self.data_formats[name] = parse_data_style_format(doc, node)
        }
      "style" => {
        guard @common.xml_attr(node, "name") is Some(name) else { continue }
        let mut st = OdfStyle::empty()
        st = {
          ..st,
          parent: @common.xml_attr(node, "parent-style-name"),
          data_style: @common.xml_attr(node, "data-style-name"),
        }
        for child in @common.xml_children(doc, node.id) {
          match child.name {
            "text-properties" => {
              if @common.xml_attr(child, "font-weight") is Some(w) {
                st = {
                  ..st,
                  bold: Some(
                    w == "bold" || w == "700" || w == "800" || w == "900",
                  ),
                }
              }
              if @common.xml_attr(child, "font-style") is Some(fs) {
                st = { ..st, italic: Some(fs == "italic" || fs == "oblique"), }
              }
              if @common.xml_attr(child, "text-underline-style") is Some(u) {
                st = { ..st, underline: Some(u != "none"), }
              }
              if @common.xml_attr(child, "text-line-through-style") is Some(s) {
                st = { ..st, strike: Some(s != "none"), }
              }
              if @common.xml_attr(child, "font-size") is Some(sz) {
                if @common.parse_length_pt(sz) is Some(pt) {
                  st = { ..st, size_pt: Some(pt), }
                }
              }
              if @common.xml_attr(child, "color") is Some(c) {
                if @common.normalize_hex_color(c) is Some(hex) {
                  st = { ..st, color: Some(hex), }
                }
              }
              if @common.xml_attr(child, "font-name") is Some(fn_name) {
                st = { ..st, font: Some(fn_name), }
              }
            }
            "paragraph-properties" =>
              if @common.xml_attr(child, "text-align") is Some(al) {
                if parse_odf_align(al) is Some(jc) {
                  st = { ..st, align: Some(jc), }
                }
              }
            "table-cell-properties" | "graphic-properties" => {
              if @common.xml_attr(child, "background-color") is Some(bg) &&
                bg != "transparent" {
                if @common.normalize_hex_color(bg) is Some(hex) {
                  st = { ..st, fill: Some(hex), }
                }
              }
              if @common.xml_attr(child, "fill-color") is Some(fc) {
                if @common.normalize_hex_color(fc) is Some(hex) {
                  st = { ..st, fill: Some(hex), }
                }
              }
            }
            "table-column-properties" =>
              if @common.xml_attr(child, "column-width") is Some(cw) {
                if @common.parse_length_pt(cw) is Some(pt) {
                  st = { ..st, col_width_pt: Some(pt), }
                }
              }
            "table-row-properties" =>
              if @common.xml_attr(child, "row-height") is Some(rh) {
                if @common.parse_length_pt(rh) is Some(pt) {
                  st = { ..st, row_height_pt: Some(pt), }
                }
              }
            _ => ()
          }
        }
        self.styles[name] = st
      }
      _ => ()
    }
  }
}

///|
fn[T] first_opt(primary : T?, fallback : T?) -> T? {
  match primary {
    Some(_) => primary
    None => fallback
  }
}

///|
/// Resolves style inheritance with cycle protection up to 16 parent hops.
fn OdfStyleSheet::resolve(self : OdfStyleSheet, name : String?) -> OdfStyle {
  let mut result = OdfStyle::empty()
  let seen : Set[String] = Set([])
  let mut cur = name
  for _ in 0..<16 {
    guard cur is Some(n) && !seen.contains(n) else { break }
    seen.insert(n)
    guard self.styles.get(n) is Some(st) else { break }
    result = {
      parent: None,
      bold: first_opt(result.bold, st.bold),
      italic: first_opt(result.italic, st.italic),
      underline: first_opt(result.underline, st.underline),
      strike: first_opt(result.strike, st.strike),
      size_pt: first_opt(result.size_pt, st.size_pt),
      color: first_opt(result.color, st.color),
      font: first_opt(result.font, st.font),
      fill: first_opt(result.fill, st.fill),
      align: first_opt(result.align, st.align),
      data_style: first_opt(result.data_style, st.data_style),
      col_width_pt: first_opt(result.col_width_pt, st.col_width_pt),
      row_height_pt: first_opt(result.row_height_pt, st.row_height_pt),
    }
    cur = st.parent
  }
  result
}
