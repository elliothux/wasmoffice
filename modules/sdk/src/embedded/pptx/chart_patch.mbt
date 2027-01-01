///|
/// Surgical XML cache patching and range evaluation helpers for embedded PPTX charts.
/// Reuses shared chart XML parsing helpers from `wasmoffice/presentation/pptx`.
/// Preserves chart styling, axes, `<c:formatCode>`, relationships, and untouched elements.

///|
const MAX_CHART_SERIES_POINTS : Int64 = 100000L

///|
fn strip_leading_eq(expr : String) -> String {
  let trimmed = expr.trim().to_owned()
  if trimmed.has_prefix("=") {
    trimmed.unsafe_substring(start=1, end=trimmed.length()).trim().to_owned()
  } else {
    trimmed
  }
}

///|
fn is_ident_char(cu : UInt16) -> Bool {
  (cu >= 'A' && cu <= 'Z') ||
  (cu >= 'a' && cu <= 'z') ||
  (cu >= '0' && cu <= '9') ||
  cu == '_' ||
  cu == '.'
}

///|
fn is_external_formula_ref(expr : String) -> Bool {
  let lower = expr.to_lower()
  if lower.contains("://") ||
    lower.contains("http:") ||
    lower.contains("https:") ||
    lower.contains("file:") ||
    lower.contains("ftp:") ||
    lower.contains("data:") ||
    expr.contains("\\\\") {
    return true
  }
  // Distinguish external workbook refs (`[book.xlsx]Sheet1!A1`, `'[book.xlsx]Sheet1'!A1`)
  // from local structured table refs (`Table1[Revenue]`, `Table1[[#Data],[Revenue]]`).
  let len = expr.length()
  let mut in_quote = false
  let mut table_bracket_depth = 0
  let mut i = 0
  while i < len {
    let cu = expr[i]
    if cu == '\'' {
      if in_quote && i + 1 < len && expr[i + 1] == '\'' {
        i += 2
        continue
      }
      in_quote = !in_quote
      i += 1
      continue
    }
    if cu == '[' {
      if in_quote {
        return true
      }
      if table_bracket_depth > 0 {
        table_bracket_depth += 1
      } else if i > 0 && is_ident_char(expr[i - 1]) {
        table_bracket_depth = 1
      } else {
        return true
      }
    } else if cu == ']' && !in_quote && table_bracket_depth > 0 {
      table_bracket_depth -= 1
    }
    i += 1
  }
  false
}

///|
fn validate_chart_formulas_local(
  doc : @xml.XmlDocument,
) -> Unit raise @base.CoreError {
  for node in doc.nodes() {
    if @pptx_codec.is_chart_el(node, "f") && is_external_formula_ref(node.text) {
      raise @base.PermissionDenied(
        permission=@base.Permission::ManageResources,
        detail="external workbook formula reference is not authorized: \{node.text}",
      )
    }
  }
}

///|
fn has_non_empty_formula_descendant(
  doc : @xml.XmlDocument,
  node_id : Int32,
) -> Bool {
  let nodes = doc.nodes()
  let node = nodes[node_id]
  if @pptx_codec.is_chart_el(node, "f") && !node.text.trim().is_empty() {
    return true
  }
  for cid in node.children {
    if has_non_empty_formula_descendant(doc, cid) {
      return true
    }
  }
  false
}

///|
fn unwrap_outer_parens(expr : String) -> String {
  let trimmed = expr.trim().to_owned()
  let len = trimmed.length()
  if len < 2 || trimmed[0] != '(' || trimmed[len - 1] != ')' {
    return trimmed
  }
  let mut depth = 0
  let mut in_quote = false
  let mut i = 0
  while i < len {
    let cu = trimmed[i]
    if cu == '\'' {
      if in_quote && i + 1 < len && trimmed[i + 1] == '\'' {
        i += 2
        continue
      }
      in_quote = !in_quote
    } else if !in_quote {
      if cu == '(' {
        depth += 1
      } else if cu == ')' {
        depth -= 1
        if depth == 0 && i < len - 1 {
          return trimmed
        }
      }
    }
    i += 1
  }
  if depth == 0 && !in_quote {
    trimmed.unsafe_substring(start=1, end=len - 1).trim().to_owned()
  } else {
    trimmed
  }
}

///|
fn split_union_areas(expr : String) -> Array[String] raise @base.CoreError {
  let parts : Array[String] = []
  let mut depth = 0
  let mut in_quote = false
  let mut start = 0
  let len = expr.length()
  let mut i = 0
  while i < len {
    let cu = expr[i]
    if cu == '\'' {
      if in_quote && i + 1 < len && expr[i + 1] == '\'' {
        i += 2
        continue
      }
      in_quote = !in_quote
    } else if !in_quote {
      if cu == '(' {
        depth += 1
      } else if cu == ')' {
        depth -= 1
        if depth < 0 {
          raise @base.InvalidTarget(
            reason="unmatched ')' in chart formula reference: \{expr}",
          )
        }
      } else if cu == ',' && depth == 0 {
        parts.push(expr.unsafe_substring(start~, end=i).trim().to_owned())
        start = i + 1
      }
    }
    i += 1
  }
  guard !in_quote && depth == 0 else {
    raise @base.InvalidTarget(
      reason="unbalanced quote or parenthesis in chart formula reference: \{expr}",
    )
  }
  parts.push(expr.unsafe_substring(start~, end=len).trim().to_owned())
  parts
}

///|
fn unquote_sheet_name(
  raw : String,
  full_expr : String,
) -> String raise @base.CoreError {
  let trimmed = raw.trim().to_owned()
  let len = trimmed.length()
  guard len > 0 else {
    raise @base.InvalidTarget(
      reason="missing sheet name in chart formula reference: \{full_expr}",
    )
  }
  if trimmed[0] == '\'' {
    guard len >= 2 && trimmed[len - 1] == '\'' else {
      raise @base.InvalidTarget(
        reason="unterminated quoted sheet name in chart formula reference: \{full_expr}",
      )
    }
    let buf = StringBuilder()
    let mut i = 1
    while i < len - 1 {
      let cu = trimmed[i]
      if cu == '\'' {
        guard i + 1 < len - 1 && trimmed[i + 1] == '\'' else {
          raise @base.InvalidTarget(
            reason="invalid quote in sheet name: \{full_expr}",
          )
        }
        buf.write_char('\'')
        i += 2
      } else {
        buf.write_char(cu.to_int().unsafe_to_char())
        i += 1
      }
    }
    let name = buf.to_string()
    guard !name.is_empty() else {
      raise @base.InvalidTarget(
        reason="empty quoted sheet name in chart formula reference: \{full_expr}",
      )
    }
    return name
  }
  guard !trimmed.contains(":") && !trimmed.contains("'") else {
    raise @base.InvalidTarget(
      reason="unsupported sheet reference in chart formula: \{full_expr}",
    )
  }
  trimmed
}

///|
fn parse_single_chart_area(
  raw_area : String,
  full_expr : String,
) -> (String, Int32, Int32, Int32, Int32) raise @base.CoreError {
  let area = unwrap_outer_parens(raw_area)
  guard !area.is_empty() else {
    raise @base.InvalidTarget(
      reason="empty area in chart formula reference: \{full_expr}",
    )
  }
  let len = area.length()
  let mut in_quote = false
  let mut last_bang = -1
  let mut i = 0
  while i < len {
    let cu = area[i]
    if cu == '\'' {
      if in_quote && i + 1 < len && area[i + 1] == '\'' {
        i += 2
        continue
      }
      in_quote = !in_quote
    } else if !in_quote && cu == '!' {
      last_bang = i
    }
    i += 1
  }
  guard !in_quote && last_bang > 0 && last_bang + 1 < len else {
    raise @base.InvalidTarget(
      reason="unsupported or unresolvable chart formula reference: \{full_expr}",
    )
  }
  let sheet_name = unquote_sheet_name(
    area.unsafe_substring(start=0, end=last_bang),
    full_expr,
  )
  let ref_part = area
    .unsafe_substring(start=last_bang + 1, end=len)
    .trim()
    .to_owned()
  match ref_part.find(":") {
    Some(colon) => {
      let start_s = ref_part
        .unsafe_substring(start=0, end=colon)
        .trim()
        .to_owned()
      let end_s = ref_part
        .unsafe_substring(start=colon + 1, end=ref_part.length())
        .trim()
        .to_owned()
      guard !end_s.contains(":") else {
        raise @base.InvalidTarget(
          reason="unsupported range reference in chart formula: \{full_expr}",
        )
      }
      let c_start = @store.CellCoord::parse_a1(start_s)
      let c_end = @store.CellCoord::parse_a1(end_s)
      (
        sheet_name,
        c_start.row.min(c_end.row),
        c_start.col.min(c_end.col),
        c_start.row.max(c_end.row),
        c_start.col.max(c_end.col),
      )
    }
    None => {
      let coord = @store.CellCoord::parse_a1(ref_part)
      (sheet_name, coord.row, coord.col, coord.row, coord.col)
    }
  }
}

///|
fn parse_chart_range_refs(
  raw_expr : String,
) -> Array[(String, Int32, Int32, Int32, Int32)] raise @base.CoreError {
  let expr = strip_leading_eq(raw_expr)
  guard !expr.is_empty() else { return [] }
  if is_external_formula_ref(expr) {
    raise @base.PermissionDenied(
      permission=@base.Permission::ManageResources,
      detail="external workbook formula reference is not authorized: \{raw_expr}",
    )
  }
  let inner = unwrap_outer_parens(expr)
  let segments = split_union_areas(inner)
  let areas : Array[(String, Int32, Int32, Int32, Int32)] = Array(
    capacity=segments.length(),
  )
  for seg in segments {
    areas.push(parse_single_chart_area(seg, raw_expr))
  }
  areas
}

///|
fn read_workbook_range_values(
  xlsx : @sdk_xlsx.XlsxSession,
  raw_expr : String,
  cancel : @base.CancellationToken,
) -> Array[@store.CellValue] raise @base.CoreError {
  let areas = parse_chart_range_refs(raw_expr)
  guard !areas.is_empty() else {
    raise @base.InvalidTarget(
      reason="empty chart formula reference: \{raw_expr}",
    )
  }
  let out : Array[@store.CellValue] = []
  let mut total_points = 0L
  for area in areas {
    let (sheet_name, r1, c1, r2, c2) = area
    let (rect_area, _, _) = @formula.checked_rect_area(r1, c1, r2, c2)
    total_points += rect_area
    guard total_points <= MAX_CHART_SERIES_POINTS else {
      raise @base.BudgetExceeded(
        kind="chart_series_points",
        actual=MAX_CHART_SERIES_POINTS.to_int() + 1,
        limit=MAX_CHART_SERIES_POINTS.to_int(),
      )
    }
    let view = xlsx.effective_sheet_view(sheet_name)
    for r in r1..<=r2 {
      cancel.check()
      for c in c1..<=c2 {
        let coord = @store.CellCoord::new(row=r, col=c)
        out.push(view.cell_display(coord))
      }
    }
  }
  out
}

///|
fn format_num_value(n : Double) -> String {
  if n == 0.0 {
    "0"
  } else {
    n.to_string()
  }
}

///|
fn cell_value_to_cache_string(val : @store.CellValue) -> String? {
  match val {
    @store.Text(s) => Some(s)
    @store.Number(n) if !n.is_nan() && !n.is_inf() => Some(format_num_value(n))
    @store.Bool(b) => Some(if b { "TRUE" } else { "FALSE" })
    @store.Error(e) => Some(e)
    _ => None
  }
}

///|
fn cell_value_to_cache_double(val : @store.CellValue) -> Double? {
  match val {
    @store.Number(n) if !n.is_nan() && !n.is_inf() => Some(n)
    _ => None
  }
}

///|
fn build_num_cache_xml(
  doc : @xml.XmlDocument,
  num_ref_id : Int32,
  existing_cache_id : Int32?,
  values : Array[@store.CellValue],
) -> String raise @base.CoreError {
  let root = doc.root()
  let (prefix, xmlns_attr) = doc.resolve_tag_context(
    num_ref_id,
    @pptx_codec.CHART_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  let out = StringBuilder()
  out.write_string("<\{prefix}numCache\{xmlns_attr}>")
  if existing_cache_id is Some(cache_id) {
    if @pptx_codec.first_chart_child(doc, cache_id, "formatCode") is Some(fc_id) {
      out.write_view(doc.raw_slice(fc_id))
    }
  }
  out.write_string("<\{prefix}ptCount val=\"\{values.length()}\"/>")
  for i in 0..<values.length() {
    if cell_value_to_cache_double(values[i]) is Some(n) {
      out.write_string(
        "<\{prefix}pt idx=\"\{i}\"><\{prefix}v>\{format_num_value(n)}</\{prefix}v></\{prefix}pt>",
      )
    }
  }
  out.write_string("</\{prefix}numCache>")
  let frag = out.to_string()
  doc.verify_fragment_semantic(
    num_ref_id,
    frag,
    expected_canonical_ns=@pptx_codec.CHART_NS,
  )
  frag
}

///|
fn build_str_cache_xml(
  doc : @xml.XmlDocument,
  str_ref_id : Int32,
  values : Array[@store.CellValue],
) -> String raise @base.CoreError {
  let root = doc.root()
  let (prefix, xmlns_attr) = doc.resolve_tag_context(
    str_ref_id,
    @pptx_codec.CHART_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  let out = StringBuilder()
  out.write_string("<\{prefix}strCache\{xmlns_attr}>")
  out.write_string("<\{prefix}ptCount val=\"\{values.length()}\"/>")
  for i in 0..<values.length() {
    if cell_value_to_cache_string(values[i]) is Some(s) {
      let escaped = @xml.escape_xml_text(s)
      out.write_string(
        "<\{prefix}pt idx=\"\{i}\"><\{prefix}v>\{escaped}</\{prefix}v></\{prefix}pt>",
      )
    }
  }
  out.write_string("</\{prefix}strCache>")
  let frag = out.to_string()
  doc.verify_fragment_semantic(
    str_ref_id,
    frag,
    expected_canonical_ns=@pptx_codec.CHART_NS,
  )
  frag
}

///|
fn push_cache_patch(
  doc : @xml.XmlDocument,
  ref_id : Int32,
  existing_cache_id : Int32?,
  fragment : String,
  patches : Array[@xml.XmlPatch],
) -> Unit raise @base.CoreError {
  match existing_cache_id {
    Some(cache_id) => {
      if doc.raw_slice(cache_id) == fragment {
        return
      }
      let cache_node = doc.nodes()[cache_id]
      patches.push(
        @xml.XmlPatch::new(
          start=cache_node.raw_start,
          end=cache_node.raw_end,
          replacement=fragment,
        ),
      )
    }
    None => {
      let ref_node = doc.nodes()[ref_id]
      if ref_node.empty {
        patches.push(
          @xml.XmlPatch::new(
            start=ref_node.raw_end - 2,
            end=ref_node.raw_end,
            replacement=">\{fragment}</\{ref_node.qualified_name}>",
          ),
        )
      } else {
        patches.push(
          @xml.XmlPatch::new(
            start=ref_node.closing_start,
            end=ref_node.closing_start,
            replacement=fragment,
          ),
        )
      }
    }
  }
}

///|
fn refresh_chart_title(
  doc : @xml.XmlDocument,
  chart_id : Int32,
  xlsx : @sdk_xlsx.XlsxSession,
  patches : Array[@xml.XmlPatch],
  cancel : @base.CancellationToken,
) -> String raise @base.CoreError {
  if @pptx_codec.first_chart_child(doc, chart_id, "title") is Some(title_id) &&
    @pptx_codec.first_chart_child(doc, title_id, "tx") is Some(tx_id) &&
    @pptx_codec.first_chart_child(doc, tx_id, "strRef") is Some(sr_id) &&
    @pptx_codec.first_chart_child(doc, sr_id, "f") is Some(f_id) {
    let f_text = doc.nodes()[f_id].text
    if !f_text.trim().is_empty() {
      let vals = read_workbook_range_values(xlsx, f_text, cancel)
      let existing_cache = @pptx_codec.first_chart_child(doc, sr_id, "strCache")
      let frag = build_str_cache_xml(doc, sr_id, vals)
      push_cache_patch(doc, sr_id, existing_cache, frag, patches)
      for v in vals {
        if cell_value_to_cache_string(v) is Some(s) {
          return s
        }
      }
      return ""
    }
  }
  @pptx_codec.parse_chart_title_text(doc, chart_id)
}

///|
fn refresh_series_name(
  doc : @xml.XmlDocument,
  ser_id : Int32,
  xlsx : @sdk_xlsx.XlsxSession,
  patches : Array[@xml.XmlPatch],
  cancel : @base.CancellationToken,
) -> String raise @base.CoreError {
  if @pptx_codec.first_chart_child(doc, ser_id, "tx") is Some(tx_id) &&
    @pptx_codec.first_chart_child(doc, tx_id, "strRef") is Some(sr_id) &&
    @pptx_codec.first_chart_child(doc, sr_id, "f") is Some(f_id) {
    let f_text = doc.nodes()[f_id].text
    if !f_text.trim().is_empty() {
      let vals = read_workbook_range_values(xlsx, f_text, cancel)
      let existing_cache = @pptx_codec.first_chart_child(doc, sr_id, "strCache")
      let frag = build_str_cache_xml(doc, sr_id, vals)
      push_cache_patch(doc, sr_id, existing_cache, frag, patches)
      for v in vals {
        if cell_value_to_cache_string(v) is Some(s) {
          return s
        }
      }
      return ""
    }
  }
  @pptx_codec.parse_chart_series_name(doc, ser_id)
}

///|
fn refresh_series_categories(
  doc : @xml.XmlDocument,
  ser_id : Int32,
  xlsx : @sdk_xlsx.XlsxSession,
  patches : Array[@xml.XmlPatch],
  cancel : @base.CancellationToken,
) -> ReadOnlyArray[String?] raise @base.CoreError {
  guard @pptx_codec.first_chart_child(doc, ser_id, "cat") is Some(cat_id) else {
    return ReadOnlyArray::from_array([])
  }
  let nodes = doc.nodes()
  if @pptx_codec.first_chart_child(doc, cat_id, "strRef") is Some(sr_id) {
    let existing_cache = @pptx_codec.first_chart_child(doc, sr_id, "strCache")
    if @pptx_codec.first_chart_child(doc, sr_id, "f") is Some(f_id) {
      let f_text = nodes[f_id].text
      if !f_text.trim().is_empty() {
        let vals = read_workbook_range_values(xlsx, f_text, cancel)
        let frag = build_str_cache_xml(doc, sr_id, vals)
        push_cache_patch(doc, sr_id, existing_cache, frag, patches)
        return ReadOnlyArray::from_array(vals.map(cell_value_to_cache_string))
      }
    }
    return match existing_cache {
      Some(cid) => {
        let (pt_count, pts) = @pptx_codec.parse_chart_indexed_points(doc, cid)
        @pptx_codec.chart_points_to_positional_strings(pt_count, pts)
      }
      None => ReadOnlyArray::from_array([])
    }
  }
  if @pptx_codec.first_chart_child(doc, cat_id, "numRef") is Some(nr_id) {
    let existing_cache = @pptx_codec.first_chart_child(doc, nr_id, "numCache")
    if @pptx_codec.first_chart_child(doc, nr_id, "f") is Some(f_id) {
      let f_text = nodes[f_id].text
      if !f_text.trim().is_empty() {
        let vals = read_workbook_range_values(xlsx, f_text, cancel)
        let frag = build_num_cache_xml(doc, nr_id, existing_cache, vals)
        push_cache_patch(doc, nr_id, existing_cache, frag, patches)
        return ReadOnlyArray::from_array(
          vals.map(v => cell_value_to_cache_double(v).map(format_num_value)),
        )
      }
    }
    return match existing_cache {
      Some(cid) => {
        let (pt_count, pts) = @pptx_codec.parse_chart_indexed_points(doc, cid)
        @pptx_codec.chart_points_to_positional_strings(pt_count, pts)
      }
      None => ReadOnlyArray::from_array([])
    }
  }
  @pptx_codec.parse_chart_series_categories(doc, ser_id)
}

///|
fn refresh_series_values_tag(
  doc : @xml.XmlDocument,
  ser_id : Int32,
  val_tag : String,
  xlsx : @sdk_xlsx.XlsxSession,
  patches : Array[@xml.XmlPatch],
  cancel : @base.CancellationToken,
) -> (String, ReadOnlyArray[Double?]) raise @base.CoreError {
  guard @pptx_codec.first_chart_child(doc, ser_id, val_tag) is Some(val_id) else {
    return ("", ReadOnlyArray::from_array([]))
  }
  if @pptx_codec.first_chart_child(doc, val_id, "numRef") is Some(nr_id) {
    let existing_cache = @pptx_codec.first_chart_child(doc, nr_id, "numCache")
    let formula_ref = match @pptx_codec.first_chart_child(doc, nr_id, "f") {
      Some(f_id) => doc.nodes()[f_id].text
      None => ""
    }
    if !formula_ref.trim().is_empty() {
      let vals = read_workbook_range_values(xlsx, formula_ref, cancel)
      let frag = build_num_cache_xml(doc, nr_id, existing_cache, vals)
      push_cache_patch(doc, nr_id, existing_cache, frag, patches)
      return (
        formula_ref,
        ReadOnlyArray::from_array(vals.map(cell_value_to_cache_double)),
      )
    }
    return match existing_cache {
      Some(cid) => {
        let (pt_count, pts) = @pptx_codec.parse_chart_indexed_points(doc, cid)
        (
          formula_ref,
          @pptx_codec.chart_points_to_positional_doubles(pt_count, pts),
        )
      }
      None => (formula_ref, ReadOnlyArray::from_array([]))
    }
  }
  @pptx_codec.parse_chart_series_values(doc, ser_id, val_tag)
}

///|
fn patch_chart_from_workbook(
  chart_doc : @xml.XmlDocument,
  existing_cache : @pmodel.ChartCacheData?,
  xlsx : @sdk_xlsx.XlsxSession,
  cancel : @base.CancellationToken,
) -> (@pmodel.ChartCacheData, Bytes) raise @base.CoreError {
  let root = chart_doc.root()
  guard @pptx_codec.first_chart_child(chart_doc, root.id, "chart")
    is Some(chart_id) &&
    @pptx_codec.first_chart_child(chart_doc, chart_id, "plotArea")
    is Some(plot_id) else {
    raise @base.InvalidTarget(
      reason="chart XML does not contain a supported plot area",
    )
  }
  let nodes = chart_doc.nodes()
  for u_id in @pptx_codec.find_unsupported_plot_chart_nodes(chart_doc, plot_id) {
    if has_non_empty_formula_descendant(chart_doc, u_id) {
      raise @base.InvalidTarget(
        reason="unsupported chart plot element <\{nodes[u_id].qualified_name}> contains formula references to edited workbook",
      )
    }
  }
  let plot_nodes = @pptx_codec.find_all_plot_chart_nodes(chart_doc, plot_id)
  guard !plot_nodes.is_empty() else {
    raise @base.InvalidTarget(
      reason="chart XML does not contain a supported plot area",
    )
  }
  let chart_type = plot_nodes[0].1
  let patches : Array[@xml.XmlPatch] = []
  let title = refresh_chart_title(chart_doc, chart_id, xlsx, patches, cancel)
  let mut categories : ReadOnlyArray[String?] = ReadOnlyArray::from_array([])
  let series : Array[@pmodel.ChartSeriesCache] = []
  let mut ser_index = 0
  for pair in plot_nodes {
    let (plot_chart_id, plot_type) = pair
    for cid in nodes[plot_chart_id].children {
      if !@pptx_codec.is_chart_el(nodes[cid], "ser") {
        continue
      }
      cancel.check()
      let name = refresh_series_name(chart_doc, cid, xlsx, patches, cancel)
      let color = match existing_cache {
        Some(c) =>
          if ser_index < c.series.length() {
            c.series[ser_index].color
          } else {
            None
          }
        None => None
      }
      if plot_type == "scatter" {
        let (_, x_values) = refresh_series_values_tag(
          chart_doc, cid, "xVal", xlsx, patches, cancel,
        )
        let (formula_ref, values) = refresh_series_values_tag(
          chart_doc, cid, "yVal", xlsx, patches, cancel,
        )
        series.push(@pmodel.ChartSeriesCache::{
          name,
          formula_ref,
          plot_type,
          values,
          x_values,
          color,
        })
      } else {
        let ser_cats = refresh_series_categories(
          chart_doc, cid, xlsx, patches, cancel,
        )
        if categories.is_empty() && !ser_cats.is_empty() {
          categories = ser_cats
        }
        let (formula_ref, values) = refresh_series_values_tag(
          chart_doc, cid, "val", xlsx, patches, cancel,
        )
        series.push(@pmodel.ChartSeriesCache::{
          name,
          formula_ref,
          plot_type,
          values,
          x_values: ReadOnlyArray::from_array([]),
          color,
        })
      }
      ser_index += 1
    }
  }
  let next_cache = @pmodel.ChartCacheData::{
    title,
    chart_type,
    categories,
    series: ReadOnlyArray::from_array(series),
  }
  let patched_xml = if patches.is_empty() {
    chart_doc.source()
  } else {
    @xml.apply_text_patches(chart_doc.source(), patches)
  }
  (next_cache, @utf8.encode(patched_xml))
}
