///|
/// Strict allowlist-based XLSX structural edit capability policy and save-time bounds guard.
/// Fails closed with `@base.UnsupportedConstruct(reason="unsupported_structural_migration: ...")`
/// for any worksheet element, row/column attribute, relationship, drawing anchor, defined name,
/// pivot cache, or chart formula reference that is not provably independent or migrated.

///|
const SPREADSHEETDRAWING_NS : String = "http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"

///|
const PRINTER_SETTINGS_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/printerSettings"

///|
const DRAWING_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing"

///|
const CHART_REL : String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/chart"

///|
fn[T] policy_reject(detail : String) -> T raise @base.CoreError {
  raise @base.UnsupportedConstruct(
    reason="unsupported_structural_migration: \{detail}",
  )
}

///|
fn parse_positive_int_opt(raw : String?) -> Int32? {
  match raw {
    None => None
    Some(s) => {
      let trimmed = s.trim().to_owned()
      if trimmed.is_empty() {
        return None
      }
      let parsed = Some(@string.parse_int(trimmed[:])) catch { _ => None }
      match parsed {
        Some(v) if v >= 1 => Some(v)
        _ => None
      }
    }
  }
}

///|
fn parse_non_neg_int_opt(raw : String?) -> Int32? {
  match raw {
    None => None
    Some(s) => {
      let trimmed = s.trim().to_owned()
      if trimmed.is_empty() {
        return None
      }
      let parsed = Some(@string.parse_int(trimmed[:])) catch { _ => None }
      match parsed {
        Some(v) if v >= 0 => Some(v)
        _ => None
      }
    }
  }
}

///|
fn is_scalar_defined_name_literal(raw : String) -> Bool {
  let expr = raw.trim().to_owned()
  if expr.is_empty() {
    return false
  }
  let upper = expr.to_upper()
  if upper == "TRUE" || upper == "FALSE" {
    return true
  }
  match upper {
    "#NULL!"
    | "#DIV/0!"
    | "#VALUE!"
    | "#REF!"
    | "#NAME?"
    | "#NUM!"
    | "#N/A"
    | "#SPILL!"
    | "#CALC!" => return true
    _ => ()
  }
  // Double-quoted string literal with properly doubled internal quotes only.
  if expr.length() >= 2 && expr[0] == '"' && expr[expr.length() - 1] == '"' {
    let mut i = 1
    let last = expr.length() - 1
    while i < last {
      if expr[i] == '"' {
        if i + 1 < last && expr[i + 1] == '"' {
          i += 2
        } else {
          return false
        }
      } else {
        i += 1
      }
    }
    return true
  }
  // Plain finite decimal/scientific numeric literal.
  let mut has_digit = false
  for i in 0..<expr.length() {
    let ch = expr[i]
    if ch >= '0' && ch <= '9' {
      has_digit = true
    } else if ch != '.' && ch != '+' && ch != '-' && ch != 'e' && ch != 'E' {
      return false
    }
  }
  if !has_digit {
    return false
  }
  let parsed = Some(@string.parse_double(expr[:])) catch { _ => None }
  match parsed {
    Some(n) => !n.is_nan() && !n.is_inf()
    None => false
  }
}

///|
fn check_sheet_views_node(
  doc : @xml.XmlDocument,
  views_id : Int32,
  supported : Array[String],
  sheet_name : String,
) -> Unit raise @base.CoreError {
  let view_children = @xml.effective_children(doc, views_id, supported) catch {
    _ => policy_reject("sheet \{sheet_name} has unreadable <sheetViews>")
  }
  for vc in view_children {
    let vnode = doc.node(vc).unwrap()
    if vnode.canonical_namespace_uri() != SPREADSHEETML_NS ||
      vnode.local_name != "sheetView" {
      continue
    }
    let inner = @xml.effective_children(doc, vc, supported) catch {
      _ => policy_reject("sheet \{sheet_name} has unreadable <sheetView>")
    }
    for ic in inner {
      let inode = doc.node(ic).unwrap()
      if inode.canonical_namespace_uri() == SPREADSHEETML_NS &&
        inode.local_name == "pane" {
        policy_reject("sheet \{sheet_name} contains <pane> inside <sheetViews>")
      }
    }
  }
}

///|
fn check_cols_node(
  doc : @xml.XmlDocument,
  cols_id : Int32,
  supported : Array[String],
  sheet_name : String,
  min_affected_col : Int32,
) -> Unit raise @base.CoreError {
  let children = @xml.effective_children(doc, cols_id, supported) catch {
    _ => policy_reject("sheet \{sheet_name} has unreadable <cols>")
  }
  for cid in children {
    let cnode = doc.node(cid).unwrap()
    if cnode.canonical_namespace_uri() != SPREADSHEETML_NS ||
      cnode.local_name != "col" {
      policy_reject(
        "sheet \{sheet_name} contains <\{cnode.qualified_name}> inside <cols>",
      )
    }
    match parse_positive_int_opt(cnode.attribute("max")) {
      Some(max_c) =>
        if max_c >= min_affected_col {
          policy_reject(
            "sheet \{sheet_name} has <col max=\"\{max_c}\"> affected by column edit at \{min_affected_col}",
          )
        }
      None =>
        policy_reject(
          "sheet \{sheet_name} has <col> with missing or invalid max attribute",
        )
    }
  }
}

///|
fn anchor_is_chart_only(doc : @xml.XmlDocument, anchor_id : Int32) -> Bool {
  let stack : Array[Int32] = [anchor_id]
  let mut has_chart = false
  while !stack.is_empty() {
    let cur = stack.pop().unwrap()
    let node = doc.node(cur).unwrap()
    let ns = node.canonical_namespace_uri()
    if ns == SPREADSHEETDRAWING_NS {
      match node.local_name {
        "pic" | "sp" | "cxnSp" | "grpSp" => return false
        _ => ()
      }
    }
    if ns == CHART_NS && node.local_name == "chart" {
      has_chart = true
    }
    for cid in node.children {
      stack.push(cid)
    }
  }
  has_chart
}

///|
fn XlsxContainer::check_drawing_part_policy(
  self : XlsxContainer,
  drawing_part : String,
  supported : Array[String],
  sheet_name : String,
) -> Unit raise @base.CoreError {
  guard self.opc.has_part(drawing_part) else {
    policy_reject("sheet \{sheet_name} drawing part missing: \{drawing_part}")
  }
  let draw_doc = self.opc.read_xml(drawing_part)
  @xml.check_document_must_understand(draw_doc, supported)
  let root = draw_doc.root()
  if root.local_name != "wsDr" ||
    root.canonical_namespace_uri() != SPREADSHEETDRAWING_NS {
    policy_reject(
      "sheet \{sheet_name} drawing root <\{root.qualified_name}> is not wsDr",
    )
  }
  let eff_children = @xml.effective_children(draw_doc, root.id, supported) catch {
    _ => policy_reject("sheet \{sheet_name} has unreadable drawing XML")
  }
  for cid in root.children {
    let cnode = draw_doc.node(cid).unwrap()
    if cnode.canonical_namespace_uri() != SPREADSHEETDRAWING_NS {
      policy_reject(
        "sheet \{sheet_name} drawing contains non-drawing element <\{cnode.qualified_name}>",
      )
    }
  }
  for cid in eff_children {
    let cnode = draw_doc.node(cid).unwrap()
    if cnode.canonical_namespace_uri() != SPREADSHEETDRAWING_NS {
      policy_reject(
        "sheet \{sheet_name} drawing contains non-drawing element <\{cnode.qualified_name}>",
      )
    }
    match cnode.local_name {
      "twoCellAnchor" | "oneCellAnchor" | "absoluteAnchor" =>
        if !anchor_is_chart_only(draw_doc, cid) {
          policy_reject(
            "sheet \{sheet_name} drawing \{drawing_part} contains non-chart anchor <\{cnode.local_name}>",
          )
        }
      _ =>
        policy_reject(
          "sheet \{sheet_name} drawing \{drawing_part} contains <\{cnode.local_name}>",
        )
    }
  }
  for drel in self.opc.relationships_for(drawing_part) {
    if drel.external || drel.canonical_kind != CHART_REL {
      policy_reject(
        "sheet \{sheet_name} drawing \{drawing_part} has relationship \{drel.canonical_kind}",
      )
    }
  }
}

///|
fn XlsxContainer::check_sheet_rels_policy(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
  supported : Array[String],
) -> Map[String, Bool] raise @base.CoreError {
  let drawing_rel_ids : Map[String, Bool] = Map([])
  for rel in self.opc.relationships_for(sheet_state.part_path) {
    if rel.external {
      policy_reject(
        "sheet \{sheet_state.name} has external relationship \{rel.canonical_kind}",
      )
    }
    match rel.canonical_kind {
      PRINTER_SETTINGS_REL => ()
      DRAWING_REL => {
        self.check_drawing_part_policy(rel.target, supported, sheet_state.name)
        drawing_rel_ids[rel.id] = true
      }
      _ =>
        policy_reject(
          "sheet \{sheet_state.name} has unmigrated relationship \{rel.canonical_kind}",
        )
    }
  }
  drawing_rel_ids
}

///|
fn ref_sheet_opt(r : @store.FormulaRef) -> String? {
  match r {
    Cell(sheet~, ..) => sheet
    Range(sheet~, ..) => sheet
    Cols(sheet~, ..) => sheet
    Rows(sheet~, ..) => sheet
  }
}

///|
fn XlsxContainer::check_workbook_policy(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
  sheet_index : Int32,
  supported : Array[String],
) -> Unit raise @base.CoreError {
  let wb_doc = self.opc.read_xml(self.workbook_path)
  let wb_root = wb_doc.root()
  if find_effective_child(wb_doc, wb_root.id, "definedNames", supported)
    is Some(dn_parent) {
    let mut wb_sheet_index = sheet_index
    if find_effective_child(wb_doc, wb_root.id, "sheets", supported)
      is Some(sheets_id) {
      let sheet_children = @xml.effective_children(wb_doc, sheets_id, supported) catch {
        _ => policy_reject("unreadable <sheets> in workbook.xml")
      }
      let mut idx = 0
      for scid in sheet_children {
        let snode = wb_doc.node(scid).unwrap()
        if snode.canonical_namespace_uri() != SPREADSHEETML_NS ||
          snode.local_name != "sheet" {
          continue
        }
        if snode.attribute("name") is Some(name) &&
          @store.eq_sheet_name(name, sheet_state.name) {
          wb_sheet_index = idx
          break
        }
        idx += 1
      }
    }
    let dn_children = @xml.effective_children(wb_doc, dn_parent, supported) catch {
      _ => policy_reject("unreadable <definedNames> in workbook.xml")
    }
    for cid in dn_children {
      let node = wb_doc.node(cid).unwrap()
      if node.canonical_namespace_uri() != SPREADSHEETML_NS ||
        node.local_name != "definedName" {
        continue
      }
      let dn_name = node.attribute("name").unwrap_or("")
      let expr = node.text.trim().to_owned()
      if is_scalar_defined_name_literal(expr) {
        continue
      }
      let local_sid_attr = node.attribute("localSheetId")
      let local_sid = match local_sid_attr {
        None => None
        Some(_) =>
          match parse_non_neg_int_opt(local_sid_attr) {
            Some(v) => Some(v)
            None => policy_reject("definedName(\{dn_name})")
          }
      }
      let fc = @store.FormulaCell::from_xml(
        expr~,
        raw_f_xml="",
        cached_value=@store.CellValue::Empty,
      )
      if fc.conservative_volatile_or_unresolved || fc.refs.is_empty() {
        policy_reject("definedName(\{dn_name})")
      }
      let can_migrate = match @formula.parse_formula(expr) {
        Ok(_) => @formula.classify_formula(expr) is Computable
        Err(_) => false
      }
      for r in fc.refs {
        match ref_sheet_opt(r) {
          Some(ref_sheet) =>
            if @store.eq_sheet_name(ref_sheet, sheet_state.name) && !can_migrate {
              policy_reject("definedName(\{dn_name})")
            }
          None =>
            if (local_sid is None || local_sid == Some(wb_sheet_index)) &&
              !can_migrate {
              policy_reject("definedName(\{dn_name})")
            }
        }
      }
    }
  }
  if find_effective_child(wb_doc, wb_root.id, "pivotCaches", supported)
    is Some(_) {
    let pivot_entries : Array[@store.DerivedDependency] = []
    let mut found_part = false
    for part in self.opc.part_names() {
      if is_pivot_cache_def_part(self.opc, part) {
        found_part = true
        scan_pivot_cache_part(self.opc, part, supported, pivot_entries)
      }
    }
    if !found_part {
      policy_reject("pivotCaches without pivotCacheDefinition part")
    }
    for entry in pivot_entries {
      let mut hits = entry.conservative_unresolved ||
        @store.eq_sheet_name(entry.source_sheet, sheet_state.name)
      if !hits {
        for r in entry.refs {
          if ref_sheet_opt(r) is Some(rs) &&
            @store.eq_sheet_name(rs, sheet_state.name) {
            hits = true
            break
          }
        }
      }
      if hits {
        policy_reject("pivotCache affects sheet \{sheet_state.name}")
      }
    }
  }
}

///|
fn XlsxContainer::check_chart_parts_policy(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
  supported : Array[String],
) -> Unit raise @base.CoreError {
  for part in self.opc.part_names() {
    if !is_chart_part(self.opc, part) {
      continue
    }
    let chart_doc = self.opc.read_xml(part)
    let nodes = chart_doc.nodes()
    for node in nodes {
      let ns = node.canonical_namespace_uri()
      if ns == CHART_NS &&
        (
          node.local_name == "multiLvlStrRef" ||
          node.local_name == "externalData"
        ) {
        policy_reject("unmigrated_chart_ref(\{part})")
      }
      if ns == CHART_NS &&
        (node.local_name == "numRef" || node.local_name == "strRef") {
        if find_chart_child(chart_doc, node.id, "f", supported) is Some(f_id) {
          let expr = chart_doc.node(f_id).unwrap().text.trim().to_owned()
          if !expr.is_empty() &&
            parse_chart_ref_range(expr) is None &&
            !expr.contains("#REF!") {
            policy_reject("unmigrated_chart_ref(\{part})")
          }
        }
      }
      if node.local_name == "formula" && ns.contains("chart") {
        let expr = node.text.trim().to_owned()
        if !expr.is_empty() &&
          parse_chart_ref_range(expr) is None &&
          !expr.contains("#REF!") {
          policy_reject("unmigrated_chart_ref(\{part})")
        }
        if parse_chart_ref_range(expr) is Some((sn, _, _, _, _)) &&
          @store.eq_sheet_name(sn, sheet_state.name) {
          policy_reject("unmigrated_chart_ref(\{part})")
        }
      }
      if ns == CHART_NS && node.local_name == "f" {
        let parent_ok = match chart_doc.node(node.parent) {
          Some(pnode) =>
            pnode.canonical_namespace_uri() == CHART_NS &&
            (pnode.local_name == "numRef" || pnode.local_name == "strRef")
          None => false
        }
        if !parent_ok {
          let expr = node.text.trim().to_owned()
          if !expr.is_empty() &&
            !expr.contains("#REF!") &&
            (
              parse_chart_ref_range(expr) is None ||
              (
                parse_chart_ref_range(expr) is Some((sn, _, _, _, _)) &&
                @store.eq_sheet_name(sn, sheet_state.name)
              )
            ) {
            policy_reject("unmigrated_chart_ref(\{part})")
          }
        }
      }
    }
  }
}

///|
/// Enforce the 5-layer strict allowlist structural edit policy before mutating `sheet_state`.
/// Fails closed with `@base.UnsupportedConstruct(reason="unsupported_structural_migration: ...")`.
pub fn XlsxContainer::check_structural_edit_policy(
  self : XlsxContainer,
  sheet_state : @store.SheetState,
  sheet_index : Int32,
  axis_op : @store.SheetAxisOp,
) -> Unit raise @base.CoreError {
  guard self.parsed_sheets.get(sheet_state.part_path) is Some(parsed) else {
    policy_reject("worksheet XML not loaded: \{sheet_state.part_path}")
  }
  let (is_row_op, min_pos) = match axis_op {
    InsertRows(at~, ..) | DeleteRows(at~, ..) => (true, at.max(1))
    MoveRows(from~, to~, ..) => (true, from.min(to).max(1))
    InsertCols(at~, ..) | DeleteCols(at~, ..) => (false, at.max(1))
    MoveCols(from~, to~, ..) => (false, from.min(to).max(1))
  }
  let supported = supported_ooxml_uris()
  let doc = parsed.doc
  let root = doc.root()
  if root.local_name != "worksheet" ||
    root.canonical_namespace_uri() != SPREADSHEETML_NS {
    policy_reject(
      "sheet \{sheet_state.name} has invalid root <\{root.qualified_name}>",
    )
  }
  // Layer 1: strict raw + effective child allowlist on CT_Worksheet.
  for raw_cid in root.children {
    let raw_node = doc.node(raw_cid).unwrap()
    if raw_node.canonical_namespace_uri() != SPREADSHEETML_NS {
      policy_reject(
        "sheet \{sheet_state.name} contains non-SpreadsheetML element <\{raw_node.qualified_name}>",
      )
    }
  }
  let eff_children = @xml.effective_children(doc, root.id, supported) catch {
    _ =>
      policy_reject(
        "sheet \{sheet_state.name} has unreadable worksheet children",
      )
  }
  // Layer 3: validate worksheet relationships and drawing anchor transforms before mutating.
  let drawing_rel_ids = self.check_sheet_rels_policy(sheet_state, supported)
  self.check_drawing_anchors_for_op(sheet_state, axis_op)
  // Layer 2: O(1) parse-time row metadata and cell-level metadata/extension check.
  let summary = parsed.structural_summary
  if is_row_op {
    if summary.max_meta_row >= min_pos {
      policy_reject(summary.meta_row_detail)
    }
    if summary.max_cell_ext_row >= min_pos {
      policy_reject(summary.cell_ext_row_detail)
    }
  } else if summary.max_cell_ext_col >= min_pos {
    policy_reject(summary.cell_ext_col_detail)
  }
  for cid in eff_children {
    let node = doc.node(cid).unwrap()
    if node.canonical_namespace_uri() != SPREADSHEETML_NS {
      policy_reject(
        "sheet \{sheet_state.name} contains non-SpreadsheetML element <\{node.qualified_name}>",
      )
    }
    match node.local_name {
      "sheetPr" =>
        if node.attribute("syncRef") is Some(_) {
          policy_reject("sheet \{sheet_state.name} <sheetPr> has syncRef")
        }
      "dimension" => ()
      "sheetViews" =>
        check_sheet_views_node(doc, cid, supported, sheet_state.name)
      "sheetFormatPr" => ()
      "cols" =>
        if !is_row_op {
          check_cols_node(doc, cid, supported, sheet_state.name, min_pos)
        }
      "sheetData" => ()
      "sheetCalcPr"
      | "sheetProtection"
      | "mergeCells"
      | "phoneticPr"
      | "printOptions"
      | "pageMargins"
      | "pageSetup"
      | "headerFooter" => ()
      "drawing" =>
        match find_attr_canonical_ns(node, "id", REL_NS) {
          Some(rid) if drawing_rel_ids.contains(rid) => ()
          _ =>
            policy_reject(
              "sheet \{sheet_state.name} <drawing> has unresolved or unverified relationship",
            )
        }
      other => policy_reject("sheet \{sheet_state.name} contains <\{other}>")
    }
  }
  // Layer 4: workbook-level definedNames, pivotCaches, and chart reference completeness.
  self.check_workbook_policy(sheet_state, sheet_index, supported)
  self.check_chart_parts_policy(sheet_state, supported)
}

///|
/// Verify no live cell or merge range exceeds Excel bounds before writing XML bytes.
fn verify_sheet_save_bounds(
  sheet : @store.SheetState,
  extra_grid : @store.SheetGrid?,
) -> Unit raise @base.CoreError {
  if sheet.structural_grid_opt() is Some(g) {
    if @store.LiveSpanCursor::has_any_beyond_bounds(
        g,
        @store.MAX_ROW,
        @store.MAX_COL,
      ) {
      raise @base.ResourceViolation(
        reason="save_integrity_overflow: sheet \{sheet.name} has cells beyond MAX_ROW/MAX_COL",
        resource=None,
      )
    }
  }
  if extra_grid is Some(g) {
    if @store.LiveSpanCursor::has_any_beyond_bounds(
        g,
        @store.MAX_ROW,
        @store.MAX_COL,
      ) {
      raise @base.ResourceViolation(
        reason="save_integrity_overflow: calc grid for \{sheet.name} has cells beyond MAX_ROW/MAX_COL",
        resource=None,
      )
    }
  }
  for mr in sheet.merge_ranges() {
    if mr.start.row < 1 ||
      mr.start.row > mr.end.row ||
      mr.end.row > @store.MAX_ROW ||
      mr.start.col < 1 ||
      mr.start.col > mr.end.col ||
      mr.end.col > @store.MAX_COL {
      raise @base.ResourceViolation(
        reason="save_integrity_overflow: sheet \{sheet.name} has out-of-bounds merge range \{mr.to_ref()}",
        resource=None,
      )
    }
  }
}
