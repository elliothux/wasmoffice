///|
/// XML helpers for calculation-mode workbook `<calcPr>`, chart `<c:numRef>` /
/// `<c:numCache>` patching, and shared-string planning.

///|
fn normalize_formula_with_eq(expr : String) -> String {
  "=" + strip_leading_eq_formula(expr)
}

///|
fn calc_values_equal(a : @store.CellValue, b : @store.CellValue) -> Bool {
  match (a, b) {
    (Empty, Empty) => true
    (Number(x), Number(y)) =>
      if x.is_nan() && y.is_nan() {
        true
      } else if x == 0.0 && y == 0.0 {
        true
      } else {
        x.reinterpret_as_uint64() == y.reinterpret_as_uint64()
      }
    (Text(x), Text(y)) => x == y
    (Bool(x), Bool(y)) => x == y
    (Error(x), Error(y)) => x == y
    _ => false
  }
}

///|
fn find_chart_child(
  doc : @xml.XmlDocument,
  parent_id : Int32,
  local_name : String,
  supported : Array[String],
) -> Int32? raise @base.CoreError {
  for cid in @xml.effective_children(doc, parent_id, supported) {
    let child = doc.node(cid).unwrap()
    if child.local_name == local_name &&
      child.canonical_namespace_uri() == CHART_NS {
      return Some(cid)
    }
  }
  None
}

///|
fn parse_workbook_calc_meta(
  doc : @xml.XmlDocument,
  supported : Array[String],
) -> (@formula.CalcMode, @formula.DateSystem, Bool) raise @base.CoreError {
  let root = doc.root()
  let date_system = match
    find_effective_child(doc, root.id, "workbookPr", supported) {
    Some(id) =>
      if is_xml_bool_true(doc.node(id).unwrap().attribute("date1904")) {
        @formula.DateSystem::Date1904
      } else {
        @formula.DateSystem::Date1900
      }
    None => @formula.DateSystem::Date1900
  }
  let (calc_mode, full_calc) = match
    find_effective_child(doc, root.id, "calcPr", supported) {
    Some(id) => {
      let node = doc.node(id).unwrap()
      let mode = match node.attribute("calcMode") {
        Some("manual") => @formula.CalcMode::Manual
        _ => @formula.CalcMode::Automatic
      }
      (mode, is_xml_bool_true(node.attribute("fullCalcOnLoad")))
    }
    None => (@formula.CalcMode::Automatic, false)
  }
  (calc_mode, date_system, full_calc)
}

///|
fn parse_workbook_defined_names(
  doc : @xml.XmlDocument,
  supported : Array[String],
) -> Array[@formula.DefinedNameDef] raise @base.CoreError {
  let out : Array[@formula.DefinedNameDef] = []
  let root = doc.root()
  guard find_effective_child(doc, root.id, "definedNames", supported)
    is Some(dn_parent) else {
    return out
  }
  let raw_sheet_names : Array[String] = []
  if find_effective_child(doc, root.id, "sheets", supported) is Some(sheets_id) {
    for cid in @xml.effective_children(doc, sheets_id, supported) {
      let snode = doc.node(cid).unwrap()
      if snode.canonical_namespace_uri() == SPREADSHEETML_NS &&
        snode.local_name == "sheet" {
        raw_sheet_names.push(snode.attribute("name").unwrap_or(""))
      }
    }
  }
  for cid in @xml.effective_children(doc, dn_parent, supported) {
    let node = doc.node(cid).unwrap()
    if node.canonical_namespace_uri() != SPREADSHEETML_NS ||
      node.local_name != "definedName" {
      continue
    }
    let name = node.attribute("name").unwrap_or("").trim().to_owned()
    let formula_text = node.text.trim().to_owned()
    if name.is_empty() || formula_text.is_empty() {
      continue
    }
    let local_sheet_id = match node.attribute("localSheetId") {
      Some(raw) => parse_non_neg_int_opt(Some(raw))
      None => None
    }
    let local_sheet_name = match local_sheet_id {
      Some(li) if li >= 0 && li < raw_sheet_names.length() => {
        let s = raw_sheet_names[li]
        if s.is_empty() {
          None
        } else {
          Some(s)
        }
      }
      _ => None
    }
    out.push(
      @formula.DefinedNameDef::new(
        name~,
        formula_text~,
        local_sheet_id~,
        local_sheet_name~,
      ),
    )
  }
  out
}

///|
fn parse_chart_ref_range(
  expr : String,
) -> (String, Int32, Int32, Int32, Int32)? {
  let fc = @store.FormulaCell::from_xml(
    expr~,
    raw_f_xml="",
    cached_value=@store.CellValue::Empty,
  )
  if fc.conservative_volatile_or_unresolved || fc.refs.length() != 1 {
    return None
  }
  match fc.refs[0] {
    Range(sheet=Some(sheet_name), start~, end~) =>
      Some(
        (
          sheet_name,
          start.row.min(end.row),
          start.col.min(end.col),
          start.row.max(end.row),
          start.col.max(end.col),
        ),
      )
    Cell(sheet=Some(sheet_name), coord~) =>
      Some((sheet_name, coord.row, coord.col, coord.row, coord.col))
    _ => None
  }
}

///|

///|
const CHART_STR_REF_INDEX_BASE : Int32 = 1000000

///|
fn split_chart_sheet_prefix(orig_formula : String) -> (String, String) {
  if orig_formula.is_empty() {
    return ("", "")
  }
  if orig_formula[0] == '\'' {
    let mut i = 1
    let len = orig_formula.length()
    while i < len {
      if orig_formula[i] == '\'' {
        if i + 1 < len && orig_formula[i + 1] == '\'' {
          i += 2
          continue
        }
        if i + 1 < len && orig_formula[i + 1] == '!' {
          return (
            orig_formula[:i + 2].to_owned(),
            orig_formula[i + 2:].to_owned(),
          )
        }
        break
      }
      i += 1
    }
    return ("", orig_formula)
  }
  match orig_formula.find("!") {
    Some(bang) =>
      (orig_formula[:bang + 1].to_owned(), orig_formula[bang + 1:].to_owned())
    None => ("", orig_formula)
  }
}

///|
fn sheet_name_needs_quotes(name : String) -> Bool {
  if name.is_empty() {
    return true
  }
  for i in 0..<name.length() {
    let ch = name[i]
    let ok = (ch >= 'A' && ch <= 'Z') ||
      (ch >= 'a' && ch <= 'z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_'
    if !ok {
      return true
    }
  }
  false
}

///|
fn parse_ref_abs_flags(tok : StringView) -> (Bool, Bool) {
  let trimmed = tok.trim()
  if trimmed.is_empty() {
    return (true, true)
  }
  let mut i = 0
  let len = trimmed.length()
  let abs_col = if trimmed[i] == '$' {
    i += 1
    true
  } else {
    false
  }
  while i < len &&
        (
          (trimmed[i] >= 'A' && trimmed[i] <= 'Z') ||
          (trimmed[i] >= 'a' && trimmed[i] <= 'z')
        ) {
    i += 1
  }
  let abs_row = i < len && trimmed[i] == '$'
  (abs_col, abs_row)
}

///|
fn format_ref_endpoint(
  row : Int32,
  col : Int32,
  abs_col : Bool,
  abs_row : Bool,
) -> String raise @base.CoreError {
  let a1 = @store.CellCoord::new(row=1, col~).to_a1()
  let col_letters = a1[:a1.length() - 1].to_owned()
  let cp = if abs_col { "$" } else { "" }
  let rp = if abs_row { "$" } else { "" }
  "\{cp}\{col_letters}\{rp}\{row}"
}

///|
/// Format a shifted chart range formula preserving the original sheet prefix quoting
/// and `$` absolute markers on start/end columns and rows.
fn format_shifted_chart_ref(
  orig_formula : String,
  orig_sheet : String,
  sheet_name : String,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> String raise @base.CoreError {
  let (orig_prefix, rest) = split_chart_sheet_prefix(orig_formula)
  let sheet_prefix = if sheet_name != orig_sheet {
    @store.format_sheet_ref_prefix(sheet_name)
  } else if !orig_prefix.is_empty() {
    orig_prefix
  } else if sheet_name_needs_quotes(sheet_name) {
    quote_sheet_prefix(sheet_name)
  } else {
    "\{sheet_name}!"
  }
  let (has_colon, abs_c1, abs_r1, abs_c2, abs_r2) = match rest.find(":") {
    Some(colon) => {
      let (ac1, ar1) = parse_ref_abs_flags(rest[:colon])
      let (ac2, ar2) = parse_ref_abs_flags(rest[colon + 1:])
      (true, ac1, ar1, ac2, ar2)
    }
    None => {
      let (ac1, ar1) = parse_ref_abs_flags(rest[:])
      (false, ac1, ar1, ac1, ar1)
    }
  }
  let start_ref = format_ref_endpoint(r1, c1, abs_c1, abs_r1)
  if has_colon || r1 != r2 || c1 != c2 {
    let end_ref = format_ref_endpoint(r2, c2, abs_c2, abs_r2)
    "\{sheet_prefix}\{start_ref}:\{end_ref}"
  } else {
    "\{sheet_prefix}\{start_ref}"
  }
}

///|
fn format_invalidated_chart_ref(orig_formula : String) -> String {
  let (orig_prefix, _) = split_chart_sheet_prefix(orig_formula)
  if orig_prefix.is_empty() {
    "#REF!"
  } else {
    "\{orig_prefix}#REF!"
  }
}

///|
fn discover_chart_refs_in_doc(
  doc : @xml.XmlDocument,
  chart_part : String,
  supported : Array[String],
  calc_wb : @formula.CalcWorkbook,
  out_num : Array[ChartSeriesRef],
  out_str : Array[ChartSeriesRef],
) -> Unit raise @base.CoreError {
  let mut num_index = 0
  let mut str_index = CHART_STR_REF_INDEX_BASE
  for node in doc.nodes() {
    if node.canonical_namespace_uri() != CHART_NS {
      continue
    }
    let is_str = node.local_name == "strRef"
    if !is_str && node.local_name != "numRef" {
      continue
    }
    guard find_chart_child(doc, node.id, "f", supported) is Some(f_id) else {
      continue
    }
    let expr = doc.node(f_id).unwrap().text.trim().to_owned()
    if expr.is_empty() {
      continue
    }
    guard parse_chart_ref_range(expr) is Some((sheet_name, r1, c1, r2, c2)) else {
      continue
    }
    let idx = if is_str {
      let cur = str_index
      str_index += 1
      cur
    } else {
      let cur = num_index
      num_index += 1
      cur
    }
    calc_wb.register_chart_series(@formula.ChartSeriesBinding::{
      chart_part,
      series_index: idx,
      sheet_name,
      range_r1: r1,
      range_c1: c1,
      range_r2: r2,
      range_c2: c2,
    })
    let entry = ChartSeriesRef::{
      chart_part,
      series_index: idx,
      sheet_name,
      range_r1: r1,
      range_c1: c1,
      range_r2: r2,
      range_c2: c2,
      formula_text: expr,
      num_ref_node_id: node.id,
      initial_values: ReadOnlyArray::from_array([]),
    }
    if is_str {
      out_str.push(entry)
    } else {
      out_num.push(entry)
    }
  }
}

///|
fn is_after_calc_pr_element(doc : @xml.XmlDocument, node_id : Int32) -> Bool {
  let node = doc.node(node_id).unwrap()
  if node_contains_extlst(doc, node_id) {
    return true
  }
  if node.canonical_namespace_uri() != SPREADSHEETML_NS {
    return false
  }
  match node.local_name {
    "oleSize"
    | "customWorkbookViews"
    | "pivotCaches"
    | "smartTagPr"
    | "smartTagTypes"
    | "webPublishing"
    | "fileRecoveryPr"
    | "webPublishObjects"
    | "extLst" => true
    _ => false
  }
}

///|
fn patch_workbook_calc_pr(
  doc : @xml.XmlDocument,
  supported : Array[String],
  need_full_calc_on_load : Bool,
  clear_full_calc_on_load : Bool,
) -> Bytes? raise @base.CoreError {
  let root = doc.root()
  let patches : Array[@xml.XmlPatch] = []
  match find_effective_child(doc, root.id, "calcPr", supported) {
    Some(calc_pr_id) => {
      let node = doc.node(calc_pr_id).unwrap()
      match node.find_attribute("fullCalcOnLoad") {
        Some(attr) =>
          if need_full_calc_on_load {
            if !is_xml_bool_true(Some(attr.value)) {
              patches.push(
                @xml.XmlPatch::new(
                  start=attr.value_start,
                  end=attr.value_end,
                  replacement="1",
                ),
              )
            }
          } else if (
              clear_full_calc_on_load || is_xml_bool_true(Some(attr.value))
            ) &&
            attr.value != "0" {
            patches.push(
              @xml.XmlPatch::new(
                start=attr.value_start,
                end=attr.value_end,
                replacement="0",
              ),
            )
          }
        None =>
          if need_full_calc_on_load || clear_full_calc_on_load {
            let val = if need_full_calc_on_load { "1" } else { "0" }
            let offset = node.raw_start + 1 + node.qualified_name.length()
            patches.push(
              @xml.XmlPatch::new(
                start=offset,
                end=offset,
                replacement=" fullCalcOnLoad=\"\{val}\"",
              ),
            )
          }
      }
    }
    None =>
      if need_full_calc_on_load || clear_full_calc_on_load {
        let val = if need_full_calc_on_load { "1" } else { "0" }
        let (wb_prefix, wb_xmlns) = doc.resolve_tag_context(
          root.id,
          SPREADSHEETML_NS,
          preferred_ns_uri=root.namespace_uri,
        )
        let frag = "<\{wb_prefix}calcPr\{wb_xmlns} fullCalcOnLoad=\"\{val}\"/>"
        doc.verify_fragment_semantic(
          root.id,
          frag,
          expected_canonical_ns=SPREADSHEETML_NS,
        )
        let mut anchor = root.closing_start
        for cid in root.children {
          if is_after_calc_pr_element(doc, cid) {
            anchor = doc.node(cid).unwrap().raw_start
            break
          }
        }
        patches.push(
          @xml.XmlPatch::new(start=anchor, end=anchor, replacement=frag),
        )
      }
  }
  if patches.is_empty() {
    return None
  }
  if utf8_decl_patch(doc) is Some(p) {
    patches.push(p)
  }
  Some(@utf8.encode(@xml.apply_text_patches(doc.source(), patches)))
}

///|
fn build_num_cache_xml(
  doc : @xml.XmlDocument,
  num_ref_id : Int32,
  existing_cache_id : Int32?,
  values : ReadOnlyArray[@store.CellValue],
  supported : Array[String],
) -> String raise @base.CoreError {
  let root = doc.root()
  let (prefix, xmlns_attr) = doc.resolve_tag_context(
    num_ref_id,
    CHART_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  let out = StringBuilder()
  out.write_string("<\{prefix}numCache\{xmlns_attr}>")
  if existing_cache_id is Some(cache_id) {
    if find_chart_child(doc, cache_id, "formatCode", supported) is Some(fc_id) {
      out.write_view(doc.raw_slice(fc_id))
    }
  }
  out.write_string("<\{prefix}ptCount val=\"\{values.length()}\"/>")
  for i in 0..<values.length() {
    match values[i] {
      Number(n) if !n.is_nan() && !n.is_inf() => {
        let num_str = if n == 0.0 { "0" } else { n.to_string() }
        out.write_string(
          "<\{prefix}pt idx=\"\{i}\"><\{prefix}v>\{num_str}</\{prefix}v></\{prefix}pt>",
        )
      }
      _ => ()
    }
  }
  out.write_string("</\{prefix}numCache>")
  let frag = out.to_string()
  doc.verify_fragment_semantic(num_ref_id, frag, expected_canonical_ns=CHART_NS)
  frag
}

///|
fn build_str_cache_xml(
  doc : @xml.XmlDocument,
  str_ref_id : Int32,
  values : ReadOnlyArray[@store.CellValue],
  supported : Array[String],
) -> String raise @base.CoreError {
  ignore(supported)
  let root = doc.root()
  let (prefix, xmlns_attr) = doc.resolve_tag_context(
    str_ref_id,
    CHART_NS,
    preferred_ns_uri=root.namespace_uri,
  )
  let out = StringBuilder()
  out.write_string("<\{prefix}strCache\{xmlns_attr}>")
  out.write_string("<\{prefix}ptCount val=\"\{values.length()}\"/>")
  for i in 0..<values.length() {
    let text_opt : String? = match values[i] {
      Text(s) => Some(s)
      Number(n) if !n.is_nan() && !n.is_inf() =>
        Some(if n == 0.0 { "0" } else { n.to_string() })
      Bool(b) => Some(if b { "TRUE" } else { "FALSE" })
      Error(e) => Some(e)
      _ => None
    }
    if text_opt is Some(s) {
      let escaped = @xml.escape_xml_text(escape_xstring(s))
      out.write_string(
        "<\{prefix}pt idx=\"\{i}\"><\{prefix}v>\{escaped}</\{prefix}v></\{prefix}pt>",
      )
    }
  }
  out.write_string("</\{prefix}strCache>")
  let frag = out.to_string()
  doc.verify_fragment_semantic(str_ref_id, frag, expected_canonical_ns=CHART_NS)
  frag
}

///|
fn chart_values_equal(
  a : ReadOnlyArray[@store.CellValue],
  b : ReadOnlyArray[@store.CellValue],
) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if !calc_values_equal(a[i], b[i]) {
      return false
    }
  }
  true
}

///|

///|
/// Parse an A1 rectangle with coordinate bounds enforced by `CellCoord::parse_a1`.
/// Callers must pass the returned bounds through `@formula.checked_rect_area` and
/// `@formula.DynamicArrayBudget::check_area` before any allocation or iteration.
fn parse_a1_rect(ref_str : String) -> (Int32, Int32, Int32, Int32)? {
  let trimmed = ref_str.trim().to_owned()
  if trimmed.is_empty() {
    return None
  }
  match trimmed.find(":") {
    Some(colon) => {
      let a = Some(
        @store.CellCoord::parse_a1(trimmed[:colon].trim().to_owned()),
      ) catch {
        _ => None
      }
      let b = Some(
        @store.CellCoord::parse_a1(trimmed[colon + 1:].trim().to_owned()),
      ) catch {
        _ => None
      }
      match (a, b) {
        (Some(c1), Some(c2)) =>
          Some(
            (
              c1.row.min(c2.row),
              c1.col.min(c2.col),
              c1.row.max(c2.row),
              c1.col.max(c2.col),
            ),
          )
        _ => None
      }
    }
    None => {
      let a = Some(@store.CellCoord::parse_a1(trimmed)) catch { _ => None }
      match a {
        Some(c) => Some((c.row, c.col, c.row, c.col))
        None => None
      }
    }
  }
}

///|
fn format_a1_rect(
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
) -> String raise @base.CoreError {
  let start = @store.CellCoord::new(row=r1, col=c1).to_a1()
  let end = @store.CellCoord::new(row=r2, col=c2).to_a1()
  if r1 == r2 && c1 == c2 {
    start
  } else {
    "\{start}:\{end}"
  }
}

///|
fn range_overlaps_coords(
  sheet_name : String,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  coords_by_sheet : Map[String, Array[@store.CellCoord]],
) -> Bool {
  let mut hit = false
  coords_by_sheet.each((sname, coords) => {
    if hit || !@store.eq_sheet_name(sname, sheet_name) {
      return
    }
    for coord in coords {
      if coord.row >= r1 &&
        coord.row <= r2 &&
        coord.col >= c1 &&
        coord.col <= c2 {
        hit = true
        return
      }
    }
  })
  hit
}

///|
fn range_overlaps_dirty(
  sheet_name : String,
  r1 : Int32,
  c1 : Int32,
  r2 : Int32,
  c2 : Int32,
  dirty_values : Map[(String, @store.CellCoord), @store.CellValue],
  dirty_formulas_by_sheet : Map[String, Array[@store.CellCoord]],
) -> Bool {
  let mut hit = false
  dirty_values.each((k, _) => {
    if hit {
      return
    }
    if @store.eq_sheet_name(k.0, sheet_name) &&
      k.1.row >= r1 &&
      k.1.row <= r2 &&
      k.1.col >= c1 &&
      k.1.col <= c2 {
      hit = true
    }
  })
  if hit {
    return true
  }
  range_overlaps_coords(sheet_name, r1, c1, r2, c2, dirty_formulas_by_sheet)
}

///|
fn patch_chart_part_xml(
  doc : @xml.XmlDocument,
  refs : Array[ChartSeriesRef],
  calc_wb : @formula.CalcWorkbook,
  is_manual : Bool,
  dirty_values : Map[(String, @store.CellCoord), @store.CellValue],
  dirty_formulas_by_sheet : Map[String, Array[@store.CellCoord]],
  ext_recalc_by_sheet : Map[String, Array[@store.CellCoord]],
  supported : Array[String],
) -> Bytes? raise @base.CoreError {
  let patches : Array[@xml.XmlPatch] = []
  let mut any_overlap = false
  for cr in refs {
    let invalidated = calc_wb.is_chart_series_invalidated(
      cr.chart_part,
      cr.series_index,
    )
    if invalidated {
      any_overlap = true
      break
    }
    let (eff_sheet, eff_r1, eff_c1, eff_r2, eff_c2, shifted) = match
      calc_wb.chart_binding(cr.chart_part, cr.series_index) {
      Some(b) =>
        (
          b.sheet_name,
          b.range_r1,
          b.range_c1,
          b.range_r2,
          b.range_c2,
          b.sheet_name != cr.sheet_name ||
          b.range_r1 != cr.range_r1 ||
          b.range_c1 != cr.range_c1 ||
          b.range_r2 != cr.range_r2 ||
          b.range_c2 != cr.range_c2,
        )
      None =>
        (
          cr.sheet_name,
          cr.range_r1,
          cr.range_c1,
          cr.range_r2,
          cr.range_c2,
          false,
        )
    }
    if shifted ||
      range_overlaps_dirty(
        eff_sheet, eff_r1, eff_c1, eff_r2, eff_c2, dirty_values, dirty_formulas_by_sheet,
      ) {
      any_overlap = true
      break
    }
  }
  for cr in refs {
    let is_str_ref = cr.series_index >= CHART_STR_REF_INDEX_BASE
    let cache_tag = if is_str_ref { "strCache" } else { "numCache" }
    let f_id_opt = find_chart_child(doc, cr.num_ref_node_id, "f", supported)
    let existing_cache = find_chart_child(
      doc,
      cr.num_ref_node_id,
      cache_tag,
      supported,
    )
    let invalidated = calc_wb.is_chart_series_invalidated(
      cr.chart_part,
      cr.series_index,
    )
    if invalidated {
      if f_id_opt is Some(f_id) {
        let f_node = doc.node(f_id).unwrap()
        let sheet_still_exists = match
          calc_wb.chart_binding(cr.chart_part, cr.series_index) {
          Some(b) => calc_wb.sheet_grid(b.sheet_name) is Some(_)
          None => calc_wb.sheet_grid(cr.sheet_name) is Some(_)
        }
        let inv_text = if sheet_still_exists {
          format_invalidated_chart_ref(cr.formula_text)
        } else {
          "#REF!"
        }
        if !f_node.empty && f_node.text != inv_text {
          patches.push(doc.replace_element_text_patch(f_id, inv_text))
        }
      }
      if existing_cache is Some(cache_id) {
        let cache_node = doc.node(cache_id).unwrap()
        patches.push(
          @xml.XmlPatch::new(
            start=cache_node.raw_start,
            end=cache_node.raw_end,
            replacement="",
          ),
        )
      }
      continue
    }
    let (eff_sheet, eff_r1, eff_c1, eff_r2, eff_c2, range_shifted) = match
      calc_wb.chart_binding(cr.chart_part, cr.series_index) {
      Some(b) =>
        (
          b.sheet_name,
          b.range_r1,
          b.range_c1,
          b.range_r2,
          b.range_c2,
          b.sheet_name != cr.sheet_name ||
          b.range_r1 != cr.range_r1 ||
          b.range_c1 != cr.range_c1 ||
          b.range_r2 != cr.range_r2 ||
          b.range_c2 != cr.range_c2,
        )
      None =>
        (
          cr.sheet_name,
          cr.range_r1,
          cr.range_c1,
          cr.range_r2,
          cr.range_c2,
          false,
        )
    }
    if range_shifted {
      if f_id_opt is Some(f_id) {
        let f_node = doc.node(f_id).unwrap()
        if !f_node.empty {
          let next_formula = format_shifted_chart_ref(
            cr.formula_text,
            cr.sheet_name,
            eff_sheet,
            eff_r1,
            eff_c1,
            eff_r2,
            eff_c2,
          )
          patches.push(doc.replace_element_text_patch(f_id, next_formula))
        }
      }
    }
    let overlaps_ext = range_overlaps_coords(
      eff_sheet, eff_r1, eff_c1, eff_r2, eff_c2, ext_recalc_by_sheet,
    )
    let overlaps_dirty = range_overlaps_dirty(
      eff_sheet, eff_r1, eff_c1, eff_r2, eff_c2, dirty_values, dirty_formulas_by_sheet,
    )
    let omit_manual = is_manual &&
      (range_shifted || overlaps_dirty || !any_overlap)
    if overlaps_ext || omit_manual {
      if existing_cache is Some(cache_id) {
        let cache_node = doc.node(cache_id).unwrap()
        patches.push(
          @xml.XmlPatch::new(
            start=cache_node.raw_start,
            end=cache_node.raw_end,
            replacement="",
          ),
        )
      }
    } else {
      let next_vals = calc_wb.evaluate_chart_series(
        cr.chart_part,
        cr.series_index,
      )
      if existing_cache is None ||
        range_shifted ||
        !chart_values_equal(next_vals, cr.initial_values) {
        let cache_xml = if is_str_ref {
          build_str_cache_xml(doc, cr.num_ref_node_id, next_vals, supported)
        } else {
          build_num_cache_xml(
            doc,
            cr.num_ref_node_id,
            existing_cache,
            next_vals,
            supported,
          )
        }
        match existing_cache {
          Some(cache_id) => {
            let cache_node = doc.node(cache_id).unwrap()
            patches.push(
              @xml.XmlPatch::new(
                start=cache_node.raw_start,
                end=cache_node.raw_end,
                replacement=cache_xml,
              ),
            )
          }
          None => {
            guard f_id_opt is Some(f_id) else { continue }
            let f_node = doc.node(f_id).unwrap()
            patches.push(
              @xml.XmlPatch::new(
                start=f_node.raw_end,
                end=f_node.raw_end,
                replacement=cache_xml,
              ),
            )
          }
        }
      }
    }
  }
  if patches.is_empty() {
    return None
  }
  if utf8_decl_patch(doc) is Some(p) {
    patches.push(p)
  }
  Some(@utf8.encode(@xml.apply_text_patches(doc.source(), patches)))
}

///|
fn collect_calc_sst_for_record(
  rec : @store.CellRecord,
  is_formula : Bool,
  planned_index : Map[String, Int32],
  ensure_sst : () -> ParsedSharedStrings raise @base.CoreError,
  base_sst_len : Array[Int32],
  planned_new_strings : Array[String],
) -> Unit raise @base.CoreError {
  if is_formula {
    return
  }
  match rec.value {
    @store.CellValue::Text(s) if rec.shared_string_index is None =>
      if !planned_index.contains(s) {
        let parsed_sst = ensure_sst()
        if base_sst_len[0] == 0 {
          base_sst_len[0] = parsed_sst.entries.length()
        }
        match parsed_sst.plain_text_index.get(s) {
          Some(existing_idx) => planned_index[s] = existing_idx
          None => {
            planned_index[s] = base_sst_len[0] + planned_new_strings.length()
            planned_new_strings.push(s)
          }
        }
      }
    _ => ()
  }
}
